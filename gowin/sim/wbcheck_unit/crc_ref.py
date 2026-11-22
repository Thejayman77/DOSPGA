#!/usr/bin/env python3
"""Independent CRC reference for gw_wbcheck: CRC-32/MPEG-2 (poly 0x04C11DB7,
init 0xFFFFFFFF, MSB first, no reflection, no final XOR).
  crc_ref.py --selftest      check against the catalogue value for "123456789"
  crc_ref.py OUT.txt         recompute case 0's CRCs from its printed W/R beats
                             and compare with the hardware's CRC lines"""
import re, sys

def crc_bits(c, value, nbits):
	for i in range(nbits - 1, -1, -1):
		fb = ((c >> 31) ^ (value >> i)) & 1
		c = ((c << 1) & 0xFFFFFFFF) ^ (0x04C11DB7 if fb else 0)
	return c

if sys.argv[1] == "--selftest":
	c = 0xFFFFFFFF
	for b in b"123456789": c = crc_bits(c, b, 8)
	assert c == 0x0376E6E7, hex(c)	# CRC-32/MPEG-2 check value
	print("crc_ref selftest OK (CRC-32/MPEG-2 of '123456789' = 0376e6e7)")
	sys.exit(0)

txt = open(sys.argv[1]).read()
ok = True
for kind in "WR":
	beats = [int(v, 16) for n, v in re.findall(r"^%s beat (\d+): ([0-9a-f]{8})$" % kind, txt, re.M)]
	idx = [int(n) for n, v in re.findall(r"^%s beat (\d+): ([0-9a-f]{8})$" % kind, txt, re.M)]
	hw = re.findall(r"^CRC %s line [0-9a-f]+: ([0-9a-f]{8})$" % kind, txt, re.M)
	if idx != list(range(16)) or len(hw) != 1:
		print("crc_ref: %s: beats %s, %d CRC lines (expected 0..15 and 1)" % (kind, idx, len(hw))); ok = False; continue
	c = 0xFFFFFFFF
	for b in beats: c = crc_bits(c, b, 32)
	distinct = len(set(beats)) == 16
	print("crc_ref %s: 16 beats (%s), reference %08x, hardware %s %s" % (kind, "all distinct" if distinct else "NOT distinct", c, hw[0], "OK" if int(hw[0], 16) == c else "MISMATCH"))
	ok &= int(hw[0], 16) == c and distinct
sys.exit(0 if ok else 1)
