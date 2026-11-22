#!/bin/zsh
set -e
ROOT=${0:A:h:h:h:h}
T=$(mktemp -d)
iverilog -g2012 -o $T/tb $ROOT/gowin/sim/fail_report/tb_fail_report.v $ROOT/gowin/rtl/gw_fail_report.v $ROOT/gowin/rtl/gw_wbcheck.v
for mode in 0 1 2 3 4 5 6; do vvp $T/tb +MODE=$mode; done
