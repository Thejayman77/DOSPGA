#!/usr/bin/env python3
"""Read the Nano 20K's debug telemetry (gowin/nano20k/uart_dump.v) from the
BL616 USB serial port, and compare its bus trace with a simulation's.

  board_trace.py [--port DEV] [--seconds N] [--save FILE] [--sim FILE]
                 [--cmd "T 03D4 FF18" --cmd R ...] [--screen [FILE]]

--screen asks for the rendered text screen (S command: the characters the
display's text pipeline actually shows, G lines), prints it, and with FILE
saves it.

--cmd sends command lines to the board first (gowin/nano20k/uart_dump.v,
module uart_cmd): "T pppp dddd" triggers the trace on the first OUT of dddd
to port pppp, "C nnnn" on OUT number nnnn (hex), "R" restarts the CPU. A
trigger takes effect at the next CPU reset, so end with R. Lines received
before the last command are discarded, so a dump of the old trace that was
in flight is never used.

Prints the status lines (S ...), captures the first complete 1024-entry
dump (D header + E 000..3FF), optionally saves it, and with --sim compares
it to a simulation capture: either the UART lines the testbench prints
("UART E ...") or a saved board/sim dump file. The two are aligned on the
trigger entry ('*') and the first differing entry is reported with context.
Needs pyserial.
"""
import argparse
import glob
import re
import sys
import time

ENTRY = re.compile(r"E ([0-9A-F]{3}) ([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{8}) ?(\*)?")
VIDEO = re.compile(r"V ([0-9A-F]{4}) ([0-9A-F]{3}) ([0-9A-F]{5}) ([01]) ?([0-9A-F])?")
STATUS = re.compile(r"S ([0-9A-F]) ([0-9A-F]{2}) ([0-9A-F]{4}) ([0-9A-F]{4}) ([0-9A-F]{6}) ([F-])")


def find_port():
    ports = sorted(glob.glob("/dev/cu.usbserial-*"))
    # the BL616 shows two channels; the UART is the second (higher) one
    return ports[-1] if ports else None


def parse_dump(lines):
    """Return (entries, trigger_index) from the last complete dump in lines."""
    dumps, cur = [], None
    for l in lines:
        if l.startswith("D "):
            cur = []
        elif cur is not None:
            m = ENTRY.match(l)
            if m:
                cur.append((int(m.group(1), 16), m.group(2), m.group(3), m.group(4), bool(m.group(5))))
                if len(cur) == 1024:
                    dumps.append(cur)
                    cur = None
    if not dumps:
        return None, None
    d = dumps[-1]
    trig = next((i for i, e in enumerate(d) if e[4]), None)
    return d, trig


def describe(e):
    v = int(e[1], 16)
    t = "%X" % (v & 0xC) if v & 8 else e[1]
    kind = {"8": "mem read ", "C": "mem write", "4": "I/O read ", "6": "I/O write"}.get(t, "type " + e[1])
    fl = ((" BAD" if v & 2 else "") + (" en" if v & 1 else " noen")) if v & 8 else ""
    return "%s %s %s%s" % (kind, e[2], e[3], fl)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port")
    ap.add_argument("--seconds", type=float, default=10)
    ap.add_argument("--save")
    ap.add_argument("--sim")
    ap.add_argument("--cmd", action="append", default=[])
    ap.add_argument("--screen", nargs="?", const="", default=None)
    a = ap.parse_args()

    import serial
    port = a.port or find_port()
    if not port:
        sys.exit("no /dev/cu.usbserial-* port found")
    lines = []
    last_status = None
    with serial.Serial(port, 115200, timeout=0.2) as s:
        for c in a.cmd:
            s.write(c.encode("ascii") + b"\r")
            s.flush()
            time.sleep(0.05)
        s.reset_input_buffer()
        if a.screen is not None:
            s.write(b"S\r"); s.flush()
        t_end = time.time() + a.seconds
        buf = b""
        while time.time() < t_end:
            buf += s.read(4096)
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                l = raw.decode("ascii", "replace").strip()
                lines.append(l)
                v = VIDEO.match(l)
                if v and ("V",) + v.groups()[1:] != last_status:
                    last_status = ("V",) + v.groups()[1:]
                    cs = int(v.group(5), 16) if v.group(5) else None
                    print("video:  SoC vsyncs=%d  lines/frame=%d  non-black SoC pixels/frame=%d  showing %s%s" % (
                        int(v.group(1), 16), int(v.group(2), 16), int(v.group(3), 16),
                        "SoC picture" if v.group(4) == "1" else "fallback picture",
                        "" if cs is None else "  cache STATE=%s%s" % (format(cs & 7, "03b"), " BAD-SEEN" if cs & 8 else "")))
                m = STATUS.match(l)
                if m and m.groups() != last_status:
                    last_status = m.groups()
                    st = int(m.group(1), 16)
                    print("status: locked=%d bios=%d cpu=%d fifo=%d  outs=%s  last OUT %s<-%s  addr %s  trace %s" % (
                        st >> 3 & 1, st >> 2 & 1, st >> 1 & 1, st & 1, m.group(2), m.group(3), m.group(4),
                        m.group(5), "frozen" if m.group(6) == "F" else "live"))
            d, trig = parse_dump(lines)
            if d and not a.save and not a.sim:
                break
    print("received %d lines from %s" % (len(lines), port))
    if a.screen is not None:
        rows = {}
        for l in lines:
            m = re.match(r"G ([0-9A-F]{2}) (.{80})", l)
            if m:
                rows[int(m.group(1), 16)] = m.group(2)
        txt = "\n".join(rows.get(r, "?" * 80).rstrip() for r in range(25))
        print("screen (%d of 25 rows received):" % len(rows))
        print("+" + "-" * 80 + "+")
        for r in range(25):
            print("|" + rows.get(r, "?" * 80) + "|")
        print("+" + "-" * 80 + "+")
        if a.screen:
            open(a.screen, "w").write(txt + "\n")
        if not a.save and not a.sim:
            return 0
    d, trig = parse_dump(lines)
    if not d:
        print("no complete trace dump received (is the trace frozen?)")
        return 1
    print("dump: 1024 entries, trigger at entry %s" % trig)
    if a.save:
        with open(a.save, "w") as f:
            for e in d:
                f.write("E %03X %s %s %s%s\n" % (e[0], e[1], e[2], e[3], " *" if e[4] else ""))
        print("saved to", a.save)
    if a.sim:
        sim_lines = [l.split("UART ", 1)[1] if l.startswith("UART ") else l
                     for l in open(a.sim).read().splitlines()]
        sd, strig = parse_dump(sim_lines)
        if not sd:
            sys.exit("no complete dump in " + a.sim)
        if trig is None or strig is None:
            sys.exit("trigger missing (board %s, sim %s)" % (trig, strig))
        off = trig - strig
        first = None
        for i in range(len(sd)):
            j = i + off
            if 0 <= j < len(d) and i >= strig - 16 and sd[i][1:4] != d[j][1:4]:
                first = (i, j)
                break
        if first is None:
            n = min(len(sd) - strig, len(d) - trig)
            print("board and simulation agree on all %d entries from the trigger on" % n)
            return 0
        i, j = first
        print("FIRST DIFFERENCE at %d entries after the trigger:" % (i - strig))
        for k in range(-6, 4):
            if 0 <= i + k < len(sd) and 0 <= j + k < len(d):
                mark = ">>" if k == 0 else "  "
                print("%s %+4d  sim: %-36s board: %s" % (mark, i + k - strig, describe(sd[i + k]), describe(d[j + k])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
