#!/bin/zsh
# Unit test of the write-back -> refill checker: gowin/sim/wbcheck_unit/run.sh [+TRACE]
# Also checks the testbench's CRC reference (crc_ref.py) on the standard check
# value and on case 0's printed beats. Exits non-zero unless everything passes.
set -e
H=${0:A:h}; ROOT=${H:h:h:h}
T=$(mktemp -d)
python3 $H/crc_ref.py --selftest
iverilog -g2005 -DGW_WBCHECK -o $T/tb $H/tb_wbcheck.v $ROOT/gowin/sim/sdram_model.v \
	$ROOT/gowin/rtl/gw_sdram32.v $ROOT/gowin/rtl/gw_wbcheck.v
vvp -n $T/tb +TRACE | tee $T/out.txt
python3 $H/crc_ref.py $T/out.txt
grep -q '^PASS$' $T/out.txt
# the freeze case again, closing on the completion instead of the acceptance
vvp -n $T/tb +FREEZE_CMP | tee $T/out_cmp.txt | grep -E '^(ok|FAIL) +1[2-9]|^(PASS|FAIL)'
grep -q '^PASS$' $T/out_cmp.txt
