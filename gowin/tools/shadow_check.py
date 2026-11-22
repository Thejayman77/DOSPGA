#!/usr/bin/env python3
"""Memory-consistency check on a bus log: every byte the CPU reads back must
equal the byte it last wrote to that address.

  shadow_check.py LOG [max_report]

LOG holds BUS lines (or board trace E lines, board_trace.py --save) ("BUS t aaaaaa dddddddd", as tb_nano20k.v +BUSLOG and
tb_gate.v print them; t = entry type, bus_trace.v format). Writes (type C-F)
update a shadow copy of the bytes in their mask; reads (type 8-B) compare all
four bytes of the returned 32-bit word against the shadow, for bytes the CPU
has written. Addresses are CPU addresses before the segment map, so the
shadow is cleared on any OUT to ports 80h-8Fh (the BIOS's memory-map
registers). Prints each mismatch: entry number, address, written vs read.
"""
import re
import sys

# anchored: tb_nano20k.v's frozen-recorder replay lines ("TRACE nnn ...")
# contain "E nnn ..." and must not be read as live entries
ENT = re.compile(r"^(?:BUS|E [0-9A-F]{3}) ([0-9a-fA-F]) ([0-9a-fA-F]{6}) ([0-9a-fA-F]{8})")


def main():
    lim = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    shadow = {}		# byte address -> (value, entry number of the write)
    n = bad = reads = 0
    for line in open(sys.argv[1], errors="replace"):
        m = ENT.search(line)
        if not m:
            continue
        n += 1
        t = int(m.group(1), 16)
        a = int(m.group(2), 16)
        d = int(m.group(3), 16)
        if t & 0xC == 0xC:			# memory write
            wm, addr = a >> 20 & 0xF, a & 0xFFFFC
            for k in range(4):
                if wm >> k & 1:
                    shadow[addr + k] = (d >> 8 * k & 0xFF, n)
        elif t & 0xC == 0x8:			# memory read
            reads += 1
            addr = a & 0xFFFFC
            for k in range(4):
                if addr + k in shadow:
                    v, wn = shadow[addr + k]
                    got = d >> 8 * k & 0xFF
                    if got != v:
                        bad += 1
                        if bad <= lim:
                            print("MISMATCH at entry %d: byte %05X read %02X, last written %02X at entry %d"
                                  % (n, addr + k, got, v, wn))
        elif t == 6 and 0x80 <= (a & 0xFFFF) <= 0x8F:	# memory map changed
            shadow.clear()
    print("%d entries, %d reads checked, %d mismatched bytes" % (n, reads, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
