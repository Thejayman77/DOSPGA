#!/usr/bin/env python3
"""Decode a cycle-mode trace (board_trace.py --save, after the K command):
one type-1 entry per CPU clock, cyc_vec = {cache gdbg_vec[23:0],
ddr_186 dbg_sdr[6:0], cache maddr[24:0]} (see rtl/cache_controller.sv and
rtl/ddr_186.v). Prints one line per clock, marking the trigger.
  cyc_decode.py TRACE [first last]   (entry range relative to the trigger)
  cyc_decode.py --data TRACE [first last]   (J mode: cache data-path vector,
                                             gdbg_dvec in rtl/cache_controller.sv)
"""
import re
import sys

FIELDS = [  # (name, width), MSB first: gdbg_vec then dbg_sdr
    ("ST", 3), ("ce", 1), ("mreq", 1), ("hit", 1), ("dirty", 1), ("flush", 1),
    ("cwd", 1), ("crd", 1), ("low", 5), ("fit", 4), ("drd", 1), ("dwr", 1),
    ("wr", 1), ("sl5", 1), ("vic", 1),
    ("ack", 2), ("crw", 1), ("rdv", 1), ("wrv", 1), ("bios", 1), ("nop", 1),
]

DFIELDS = [  # J mode, MSB first, 56 bits (gdbg_dvec in rtl/cache_controller.sv)
    ("ramq2", 8), ("q2", 8), ("fwd2", 1), ("fwd3", 1), ("din2", 8), ("we2", 1), ("we3", 1),
    ("ceB", 1), ("adb", 11), ("wm", 4), ("ST", 3), ("ce", 1), ("hit", 1), ("cwd", 1),
    ("crd", 1), ("flush", 1), ("ceA", 1), ("weA", 1), ("z", 2),
]
data = sys.argv[1] == "--data"
if data:
    del sys.argv[1]
rows = []
for l in open(sys.argv[1]):
    m = re.match(r"E ([0-9A-F]{3}) ([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{8})( \*)?", l)
    if m and m.group(2) == "1":
        rows.append((int(m.group(3) + m.group(4), 16), bool(m.group(5))))
trig = next((i for i, r in enumerate(rows) if r[1]), 0)
lo, hi = (int(sys.argv[2]), int(sys.argv[3])) if len(sys.argv) > 3 else (-trig, len(rows) - trig - 1)
for i in range(max(0, trig + lo), min(len(rows), trig + hi + 1)):
    v, t = rows[i]
    if data:
        pos, out = 56, []
        for name, w in DFIELDS:
            pos -= w
            f = v >> pos & ((1 << w) - 1)
            if name == "ST": out.append("ST=" + format(f, "03b"))
            elif name == "wm": out.append("wm=" + format(f, "04b"))
            elif name in ("din2", "q2", "ramq2"): out.append("%s=%02X" % (name, f))
            elif name == "adb": out.append("adb=%03X" % f)
            elif name in ("low", "blk"): out.append("%s=%d" % (name, f))
            elif f: out.append(name)
        print("%s%+5d  %s" % ("*" if t else " ", i - trig, " ".join(out)))
        continue
    maddr = v & ((1 << 25) - 1)
    rest = v >> 25
    pos = 31
    out = []
    for name, w in FIELDS:
        pos -= w
        f = rest >> pos & ((1 << w) - 1)
        if name == "ST":
            out.append("ST=" + format(f, "03b"))
        elif name in ("low", "ack", "fit"):
            out.append("%s=%s" % (name, format(f, "0%db" % w) if name != "low" else "%02d" % f))
        elif f:
            out.append(name)
    print("%s%+5d  addr %07X  %s" % ("*" if t else " ", i - trig, maddr, " ".join(out)))
