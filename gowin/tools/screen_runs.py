#!/usr/bin/env python3
"""Load one preserved nano20k debug bitstream N times and, on each load,
record the rendered text screen (S command) and the bus trace, opening the
serial port once per load (repeated opens have coincided with the BL616
bridge going silent).

  screen_runs.py RUN_DIR N [command ...]     e.g. ... 6 J "M 003F4" "W D81E" "P 3F0"

Set DOSPGA_PORT to the debug serial port before running.

Writes RUN_DIR/screen-k.txt, trace-k.txt (if the trace froze) and prints a
one-line verdict per load: CLEAN (all 25 rows received, the BIOS banner and
the "No boot device" line present, no row of '0's), INVALID (an incomplete
capture: not all 25 rows arrived) or BAD (with the first rows printed).
"""
import os
import re
import subprocess
import sys
import time

import serial

PORT = os.environ.get("DOSPGA_PORT", "").strip()
PROG = "/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/Programmer/bin"
ENTRY = re.compile(r"E ([0-9A-F]{3}) ([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{8}) ?(\*)?")


def load(fs):
    r = subprocess.run(["./programmer_cli", "--device", "GW2AR-18C", "--run", "2", "--fsFile", fs],
                       cwd=PROG, capture_output=True, text=True)
    return "Finished" in r.stdout


def main():
    if not PORT:
        sys.exit("Set DOSPGA_PORT to the debug serial port before running.")
    run, n, cmds = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
    fs = os.path.join(run, "nano20k.fs")
    for k in range(1, n + 1):
        if not load(fs):
            print("load %d: programmer failed" % k)
            continue
        time.sleep(1)
        with serial.Serial(PORT, 115200, timeout=0.3) as s:
            for c in cmds + ["R"]:
                s.write(c.encode() + b"\r"); s.flush(); time.sleep(0.05)
            raw, t = b"", time.time()
            while time.time() - t < 22:
                raw += s.read(16384)
            s.write(b"S\r"); s.flush()
            t = time.time()
            while time.time() - t < 7:
                raw += s.read(16384)
        lines = raw.decode("ascii", "replace").splitlines()
        if not lines:
            print("load %d: no serial data" % k)
            continue
        rows = {}
        for l in lines:
            m = re.match(r"G ([0-9A-F]{2}) (.{80})", l.strip("\r"))
            if m:
                rows[int(m.group(1), 16)] = m.group(2)
        scr = [rows.get(r, "?" * 80) for r in range(25)]
        open(os.path.join(run, "screen-%d.txt" % k), "w").write("\n".join(scr) + "\n")
        dumps, cur = [], None
        for l in lines:
            if l.startswith("D "):
                cur = []
            elif cur is not None and ENTRY.match(l):
                cur.append(l.strip())
                if len(cur) == 1024:
                    dumps.append(cur); cur = None
        if dumps:
            open(os.path.join(run, "trace-%d.txt" % k), "w").write("\n".join(dumps[-1]) + "\n")
        text = "\n".join(scr)
        zero_rows = [i for i, r in enumerate(scr) if r.count("0") > 40]
        if len(rows) != 25:
            verdict = "INVALID (incomplete capture)"
        elif "Next186 MiST" in text and "No boot device" in text and not zero_rows:
            verdict = "CLEAN"
        else:
            verdict = "BAD"
        ok = verdict == "CLEAN"
        print("load %d: %s  rows=%d  zero-rows=%s  trace=%s" % (
            k, verdict, len(rows), zero_rows[:5], "yes" if dumps else "no"))
        if not ok:
            for i, r in enumerate(scr[:8]):
                print("    %2d|%s|" % (i, r.rstrip()))


if __name__ == "__main__":
    main()
