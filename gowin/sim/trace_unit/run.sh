#!/bin/zsh
# Recorder unit test (gowin/nano20k/bus_trace.v) in Verilator.
set -e
ROOT=${0:A:h:h:h:h}
OUT=${TMPDIR:-/tmp}/trace_unit
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-BLKANDNBLK \
	--top-module tb_bus_trace --Mdir $OUT -o tb \
	$ROOT/gowin/nano20k/bus_trace.v $ROOT/gowin/sim/trace_unit/tb_bus_trace.v > $OUT.log 2>&1 || { grep %Error $OUT.log; exit 1; }
$OUT/tb | grep -v "^- "
