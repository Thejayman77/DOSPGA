#!/bin/zsh
set -e
ROOT=${0:A:h:h:h:h}
T=$(mktemp -d)
for variant in baseline addrmix alternate; do
FLAGS=()
if [[ $variant == addrmix ]]; then FLAGS=(-DGW_MTADDRMIX); fi
if [[ $variant == alternate ]]; then FLAGS=(-DGW_MTADDRMIX -DGW_MTALTERNATE); fi
iverilog $FLAGS -g2012 -o $T/tb $ROOT/gowin/sim/memtest_writecheck/tb_writecheck.v $ROOT/gowin/rtl/gw_memtest_writecheck.v
for mode in 0 1 2 3 4 5; do vvp $T/tb +MODE=$mode; done
done
