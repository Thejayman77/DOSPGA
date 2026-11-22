#!/bin/zsh
# Zero-delay gate-level simulation of a synthesized netlist (Verilator):
#   gowin/sim/run_gate.sh NETLIST.vg [sim_ns]      CMD="..." serial commands
# Uses Gowin's primitive models (IDE/simlib/gw2a/prim_sim.v).
set -e
ROOT=${0:A:h:h:h}
NL=${1:A}
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
OBJ=${TMPDIR:-/tmp}/vl_gate
# LUTs as assignments (one C++ class per LUT INIT value otherwise)
INL=$OBJ.inl.vg
python3 $ROOT/gowin/sim/inline_luts.py $NL $INL
verilator --binary --timing -j 10 -O1 ${THREADS:+--threads} ${THREADS} -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-UNOPTFLAT \
	-Wno-INITIALDLY -Wno-COMBDLY -Wno-BLKANDNBLK -Wno-TIMESCALEMOD -Wno-PINMISSING -Wno-IMPLICIT \
	-MAKEFLAGS "OPT_SLOW=-O0 OPT_FAST=-O2" \
	--top-module tb_gate ${2:+-DSIM_NS=$2} --Mdir $OBJ -o tb \
	$GOWIN/IDE/simlib/gw2a/prim_sim.v $INL $ROOT/gowin/sim/sdram_model.v $ROOT/gowin/sim/tb_gate.v
$OBJ/tb ${CMD:+"+CMD=$CMD"} ${BUSLOG_MS:+"+BUSLOG_MS=$BUSLOG_MS"}
