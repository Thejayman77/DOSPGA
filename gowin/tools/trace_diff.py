#!/usr/bin/env python3
"""Diff a board trace (board_trace.py --save) against a simulation trace
(the TRACE lines tb_nano20k.v prints), aligned on the trigger entry.
Memory entries compare on the 32-bit word address (bits 1:0 aren't part of
the bus transaction). Data compares only the bytes the CPU uses: for a
write the lanes in its mask, for a read the bytes from the address offset
up (the CPU takes a byte or word starting there; the 32-bit word's lower
bytes are whatever RAM held, which differs after a warm restart). Reports the first difference with context and says
whether it's the data or the address/type that differs.
  trace_diff.py BOARD_TRACE SIM_LOG

If SIM_LOG has BUS lines (run_nano20k_verilator.sh with BUSLOG=1: every
entry after the CPU's reset release), the board window is instead located
in that full log by matching its first 32 entries, so the board trigger
needn't happen in the simulation at all (e.g. a trigger on the board's
first wrong OUT, with a short post-trigger length to keep what led to it).
"""
import re
import sys

def load(path, pat):
    out = []
    for l in open(path):
        m = re.match(pat, l)
        if m:
            out.append((m.group(1).upper(), m.group(2).upper(), m.group(3).upper(), bool(m.group(4))))
    return out

board = load(sys.argv[1], r"E [0-9A-F]{3} ([0-9A-F]) ([0-9A-F]{6}) ([0-9A-F]{8})( \*)?")
sim = load(sys.argv[2], r"BUS ([0-9a-f]) ([0-9a-f]{6}) ([0-9a-f]{8})( \*)?")
full = bool(sim)
if not full:
    sim = load(sys.argv[2], r"TRACE\s+\d+ ([0-9a-f]) ([0-9a-f]{6}) ([0-9a-f]{8})( \*)?")
names = {"8": "mem read ", "C": "mem write", "4": "I/O read ", "6": "I/O write"}

# Memory entries carry two flags in type bits 1:0 (bus_trace mflags, from
# the board top): bit 1 = cache controller seen in a bad state since reset,
# bit 0 = the cache's CPU-side RAM port was enabled for this access. They
# are reported, not compared (the simulation records them too).
def base_type(t):
    v = int(t, 16)
    return "%X" % (v & 0xC) if v & 0x8 else t

def flags(e):
    v = int(e[0], 16)
    if not v & 0x8:
        return ""
    return (" BAD" if v & 2 else "") + (" en" if v & 1 else " noen")

def key_addr(e):
    a = int(e[1], 16)
    if base_type(e[0]) in "8C":
        a &= ~3
    return a

def data_mask(e):
    a = int(e[1], 16)
    t = base_type(e[0])
    if t == "C":
        wm = a >> 20 & 0xF
        return sum(0xFF << 8 * k for k in range(4) if wm >> k & 1)
    if t == "8":
        return (0xFFFFFFFF << 8 * (a & 3)) & 0xFFFFFFFF
    return 0xFFFFFFFF if t == "6" else 0xFFFF

def same_data(s, b):
    m = data_mask(s)
    return int(s[2], 16) & m == int(b[2], 16) & m

def desc(e):
    return "%s %s %s%s" % (names.get(base_type(e[0]), "type " + e[0]), e[1], e[2], flags(e))

def same(s, b):
    return base_type(s[0]) == base_type(b[0]) and key_addr(s) == key_addr(b) and same_data(s, b)

bt = next(i for i, e in enumerate(board) if e[3])
if full:
    K = 32
    hits = [i for i in range(len(sim) - K) if all(same(sim[i + k], board[k]) for k in range(K))]
    if not hits:
        sys.exit("the board window's first %d entries are not in the simulation log: it diverged earlier" % K)
    if len(hits) > 1:
        print("note: board window start matches %d places in the simulation; using the first" % len(hits))
    off = -hits[0]
    st = hits[0] + bt	# report positions relative to the board trigger
    print("board window starts at simulation bus entry %d" % hits[0])
else:
    st = next(i for i, e in enumerate(sim) if e[3])
    off = bt - st
n = unused = 0
for i in range(max(0, -off), len(sim)):
    j = i + off
    if not 0 <= j < len(board):
        print("board trace ends at entry %+d; all %d compared entries agree (%d differ only in unused bytes)" % (i - st, n, unused))
        sys.exit(0)
    s, b = sim[i], board[j]
    st_, bt_ = base_type(s[0]), base_type(b[0])
    if s[2] != b[2] and st_ == bt_ and key_addr(s) == key_addr(b) and same_data(s, b):
        unused += 1
    if st_ != bt_ or key_addr(s) != key_addr(b) or not same_data(s, b):
        what = "DATA differs (same type and address)" if st_ == bt_ and key_addr(s) == key_addr(b) else \
               "ADDRESS/TYPE differs (the CPU did something else)"
        print("first difference at entry %+d from the trigger, after %d matching (%d differ only in unused bytes): %s" % (i - st, n, unused, what))
        for k in range(-12, 8):
            if 0 <= i + k < len(sim) and 0 <= j + k < len(board):
                print("%s %+4d  sim: %-36s board: %s" % (">>" if k == 0 else "  ", i + k - st, desc(sim[i + k]), desc(board[j + k])))
        sys.exit(1)
    n += 1
print("all %d compared entries agree (%d differ only in unused bytes)" % (n, unused))
