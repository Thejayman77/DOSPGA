#!/bin/zsh
set -e
ROOT=${0:A:h:h:h:h}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
iverilog -g2012 -s tb -o $T/tb $ROOT/gowin/rtl/gw_wbpath.v $ROOT/gowin/sim/wbpath/tb_wbpath.v
for mode in {0..10}; do vvp $T/tb +MODE=$mode; done
for top in tb_coverage tb_sentinels; do
 iverilog -g2012 -s $top -o $T/coverage $ROOT/gowin/rtl/gw_memtest_writecheck.v $ROOT/gowin/sim/wbpath/tb_coverage.v
 vvp $T/coverage
done
iverilog -g2012 -DGW_MTADDRMIX -DGW_MTALTERNATE -s tb_pattern -o $T/pattern $ROOT/gowin/rtl/gw_wbpath.v $ROOT/gowin/sim/wbpath/tb_pattern.v
for mode in 0 1 2 3 4 6 7 8; do vvp $T/pattern +MODE=$mode; done
if [[ -n "$1" ]]; then
 iverilog -g2012 -s tb_replay -o $T/replay $ROOT/gowin/rtl/gw_wbpath.v $ROOT/gowin/sim/wbpath/tb_replay.v
 for mode in {0..5}; do vvp $T/replay +TRACE=$1 +MODE=$mode; done
fi
