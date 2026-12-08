#!/usr/bin/env python3
"""Silicon-vs-STA sweep for gowin/timing_test (load the bitstream first).

  tt_sweep.py TIMING_REPORT [--load] [m ...]   (--load: toggle load on)     (m = PLL multiplier, hex; f = 27*m/8)

For each tap (A0-A15 LUT stages, B0-B7 adders, C0-C5 LUT-RAM reads) takes
STA's worst path from the report (the period it needs = analysis period -
slack), then sets each clock over the serial port, clears the flags, waits,
and reads which taps failed. Prints, per kind of logic, STA's needed
period next to the measured outcome, and the ratio silicon/STA implied by
the boundary between passing and failing taps.
Needs pyserial.
Set DOSPGA_PORT to the debug serial port before running.
"""
import os
import re
import sys
import time

import serial

PORT = os.environ.get("DOSPGA_PORT", "").strip()
NAMES = ["A%d" % i for i in range(16)] + ["B%d" % i for i in range(8)] + ["C%d" % i for i in range(6)]


def sta_needed(path):
    """tap index -> period STA says it needs (ns)."""
    txt = open(path).read()
    sec = txt.split("<Report Command>:report_timing -setup -to [get_regs {*t1_*}]")[1]
    period = None
    need = {}
    for l in sec.splitlines():
        m = re.match(r"\s+\d+\s+(-?[\d.]+)\s+\S+\s+cap\[(\d+)\]\.t1_\d+_s\d+/D\s+\S+\s+\S+\s+([\d.]+)", l)
        if m:
            slack, tap, rel = float(m.group(1)), int(m.group(2)), float(m.group(3))
            period = rel
            need[tap] = max(need.get(tap, 0), rel - slack)
        elif need and l.startswith("<"):
            break
    return need, period


def read_status(s, secs):
    end = time.time() + secs
    buf, last = b"", None
    while time.time() < end:
        buf += s.read(512)
        while b"\n" in buf:
            raw, buf = buf.split(b"\n", 1)
            m = re.match(r"M[ *]([0-9A-F]{2})[ .]L ([01]) A ([0-9A-F]{4}) B ([0-9A-F]{2}) C ([0-9A-F]{2})",
                         raw.decode("ascii", "replace").strip())
            if m:
                last = m.groups()
    return last


def main():
    if not PORT:
        sys.exit("Set DOSPGA_PORT to the debug serial port before running.")
    need, aper = sta_needed(sys.argv[1])
    load = "--load" in sys.argv
    args = [a for a in sys.argv[2:] if a != "--load"]
    ms = [int(x, 16) for x in args] or [0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12]
    results = {}
    with serial.Serial(PORT, 115200, timeout=0.2) as s:
        s.write(b"K\r" if load else b"N\r"); s.flush()
        time.sleep(0.2)
        for m in ms:
            s.write(b"F %02X\r" % m); s.flush()
            time.sleep(1.5)				# re-lock
            s.reset_input_buffer()
            s.write(b"R\r"); s.flush()		# clear flags
            time.sleep(0.3)
            st = read_status(s, 3.0)		# ~12 reports; flags are sticky
            if not st or int(st[0], 16) != m or st[1] != "1":
                print("m=%02X: no valid report (%s)" % (m, st))
                continue
            bits = int(st[2], 16) | int(st[3], 16) << 16 | int(st[4], 16) << 24
            results[m] = bits
    print("load", "ON" if load else "off")
    print("STA analysis period %.3f ns; tap: STA-needed period, then per clock: X = failed" % aper)
    hdr = "        STA ns  " + "  ".join("%5.2f" % (27 * m / 8) for m in results)
    print(hdr + "   (MHz)")
    print("                " + "  ".join("%5.2f" % (8000 / (27 * m)) for m in results) + "   (ns)")
    for t, n in enumerate(NAMES):
        if t not in need:
            continue
        row = "  ".join("  %s  " % ("X" if results[m] >> t & 1 else ".") for m in results)
        print("%-4s  %7.3f  %s" % (n, need[t], row))
    # per kind: smallest STA-needed period among failing taps vs the clock period
    print()
    for kind, rng in (("LUT", range(0, 16)), ("adder", range(16, 24)), ("LUT-RAM", range(24, 30))):
        ratios = []
        for m, bits in results.items():
            per = 8000 / (27 * m)
            ok = [need[t] for t in rng if t in need and not bits >> t & 1]
            bad = [need[t] for t in rng if t in need and bits >> t & 1]
            if bad:		# the silicon delay of the shortest failing tap exceeds `per`
				# and of the longest passing tap is below it
                lo = per / min(bad)
                hi = per / max(ok) if ok else float("inf")
                ratios.append((27 * m / 8, lo, hi))
        print("%-8s silicon/STA delay ratio bounds per clock (MHz: >lo, <hi): %s" % (
            kind, ", ".join("%.2f: >%.2f <%.2f" % r for r in ratios) or "no failures"))


if __name__ == "__main__":
    main()
