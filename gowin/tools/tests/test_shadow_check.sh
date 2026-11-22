#!/bin/zsh
# Regression case for gowin/tools/shadow_check.py: tb_nano20k.v's frozen-
# recorder replay lines ("TRACE nnn t aaaaaa dddddddd") contain "E nnn ..."
# and must not be read as live bus entries. The input writes 1234 to the
# upper half of word 0x100, has a replay line with a different value, then
# reads 1234 back: 2 entries, 1 read, 0 mismatches.
#   gowin/tools/tests/test_shadow_check.sh [checker]   (exit 0 = pass)
D=${0:A:h}
CHK=${1:-$D/../shadow_check.py}
out=$(python3 $CHK $D/shadow_check_trace_lines.txt)
if [[ $out == "2 entries, 1 reads checked, 0 mismatched bytes" ]]; then echo PASS; exit 0; fi
echo "FAIL: $out"; exit 1
