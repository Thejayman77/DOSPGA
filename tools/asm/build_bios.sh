#!/bin/zsh
# Assemble the Next186 BIOS on the Mac with JWasm (MASM-compatible).
#   tools/asm/build_bios.sh [SRC.asm] [OUT.com]
#     default: 186Code/BIOS/BIOS_JSJ.asm -> BIOS_JSJ.com (16384 bytes), the BIOS the
#     FPGA build uses (upstream BIOS_Next186.asm + the JSJ SD patches)
#   tools/asm/build_bios.sh --check
#     assemble the unchanged source and compare with the shipped
#     186Code/BIOS/BIOS_Next186.com (MASM 6 build): must be identical except
#     the three known equivalent encodings of a reg,reg CMP (MASM 38 /r,
#     JWasm 3A /r, operands swapped in ModRM: same instruction).
# ASMDEFS="-DMEMTEST": extra assembler defines (the memory-test diagnostic BIOS).
# The BIOS names a variable "Pause", which JWasm reserves for the PAUSE
# instruction; a wrapper drops that keyword so the source is unchanged.
set -e
H=${0:A:h}; ROOT=${H:h:h}
JW=$H/bin/jwasm
[[ -x $JW ]] || { echo "no $JW: build JWasm first (tools/asm/README.md)"; exit 2; }
if [[ $1 == --check ]]; then SRC=$ROOT/186Code/BIOS/BIOS_Next186.asm; OUT=$(mktemp -d)/bios.com; CHECK=1
else SRC=${1:-$ROOT/186Code/BIOS/BIOS_JSJ.asm}; OUT=${2:-${SRC:r}.com}; fi
SRC=${SRC:A}; OUT=${OUT:A}; T=$(mktemp -d)
printf 'OPTION NOKEYWORD:<PAUSE>\ninclude %s\n' "$SRC" > $T/wrap.asm
( cd ${SRC:h} && $JW -q ${=ASMDEFS} -bin -Fo $OUT -Fl=$T/bios.lst -Fw=$T/wrap.err $T/wrap.asm > $T/jwasm.log 2>&1 ) || { cat $T/jwasm.log; echo "assembly failed"; exit 1; }
n=$(stat -f %z $OUT); [[ $n == 16384 ]] || { echo "unexpected size $n"; exit 1; }
if [[ -n $CHECK ]]; then
	diffs=$(cmp -l $OUT $ROOT/186Code/BIOS/BIOS_Next186.com | awk '{printf "%x:%s:%s ", $1-1, $2, $3}')
	want="1481:72:70 1482:374:347 1628:72:70 1629:304:340 17a5:72:70 17a6:305:350 "
	if [[ $diffs == $want ]]; then echo "CHECK OK: identical to the shipped BIOS except the 3 known equivalent CMP encodings"; exit 0; fi
	echo "CHECK FAILED: differences: $diffs"; exit 1
fi
echo "$OUT ($n bytes)"
