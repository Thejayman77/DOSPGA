#!/usr/bin/env python3
"""Convert an Altera .mif memory init file to $readmemh hex file(s).

Usage:
  mif2hex.py in.mif out.hex [--depth N]
  mif2hex.py in.mif out_prefix --lanes 4 [--depth N]
      Splits each WIDTH-bit word into 8-bit byte lanes (lane 0 = LSB) and
      writes out_prefix0.hex .. out_prefix{N-1}.hex, one byte per line.

Handles single addresses ("0012 : 7E;"), ranges ("[0000..0011] : 00;") and
multi-value lines ("0000 : 01 02 03;"). Addresses not listed are zero.
"""
import argparse
import re
import sys


def parse_mif(path):
    width = depth = None
    addr_radix = data_radix = 16
    radix = {"HEX": 16, "DEC": 10, "UNS": 10, "BIN": 2, "OCT": 8}
    words = {}
    in_content = False
    with open(path) as f:
        for raw in f:
            line = raw.split("--")[0].strip()
            if not line:
                continue
            if not in_content:
                m = re.match(r"(\w+)\s*=\s*(\w+)\s*;", line)
                if m:
                    key, val = m.group(1).upper(), m.group(2).upper()
                    if key == "WIDTH":
                        width = int(val)
                    elif key == "DEPTH":
                        depth = int(val)
                    elif key == "ADDRESS_RADIX":
                        addr_radix = radix[val]
                    elif key == "DATA_RADIX":
                        data_radix = radix[val]
                if re.match(r"CONTENT\s+BEGIN", line, re.I):
                    in_content = True
                continue
            if line.upper().startswith("END"):
                break
            m = re.match(r"(\[\s*(\w+)\s*\.\.\s*(\w+)\s*\]|\w+)\s*:\s*([^;]+);", line)
            if not m:
                sys.exit(f"{path}: cannot parse line: {raw.rstrip()}")
            vals = [int(v, data_radix) for v in m.group(4).split()]
            if m.group(2):  # range: one value repeated across it
                lo, hi = int(m.group(2), addr_radix), int(m.group(3), addr_radix)
                for a in range(lo, hi + 1):
                    words[a] = vals[0]
            else:  # single address, possibly several consecutive values
                a = int(m.group(1), addr_radix)
                for i, v in enumerate(vals):
                    words[a + i] = v
    if width is None or depth is None:
        sys.exit(f"{path}: missing WIDTH or DEPTH")
    return width, depth, words


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mif")
    ap.add_argument("out")
    ap.add_argument("--lanes", type=int, default=0)
    ap.add_argument("--depth", type=int, default=0,
                    help="truncate/pad to this many words (default: MIF DEPTH)")
    a = ap.parse_args()

    width, depth, words = parse_mif(a.mif)
    depth = a.depth or depth
    data = [words.get(i, 0) for i in range(depth)]

    if a.lanes:
        for lane in range(a.lanes):
            with open(f"{a.out}{lane}.hex", "w") as f:
                for w in data:
                    f.write(f"{(w >> (8 * lane)) & 0xFF:02X}\n")
    else:
        digits = (width + 3) // 4
        with open(a.out, "w") as f:
            for w in data:
                f.write(f"{w:0{digits}X}\n")


if __name__ == "__main__":
    main()
