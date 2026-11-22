#!/bin/zsh
# Cache controller unit test (tb_cache.v), against the RTL and against a
# Gowin netlist of rtl/cache_controller.sv synthesised on its own.
#   gowin/sim/cache_unit/run.sh          RTL only (Verilator)
#   gowin/sim/cache_unit/run.sh netlist  RTL, then Gowin synthesis + Icarus
# Needs gowin/nano20k/build/gw_init.v (run a gowin/nano20k build first).
# CC_SRC=file: test that controller source instead of rtl/cache_controller.sv.
set -e
ROOT=${0:A:h:h:h:h}
OUT=${TMPDIR:-/tmp}/cache_unit
mkdir -p $OUT
INIT=$ROOT/gowin/nano20k/build/gw_init.v

echo "== RTL (Verilator, registers start at 0 like the silicon)"
verilator --binary --timing --x-initial 0 --x-assign 0 -Wno-fatal -Wno-lint -Wno-style \
	-Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-BLKANDNBLK -Wno-TIMESCALEMOD \
	--top-module tb_cache --Mdir $OUT/vl -o tb \
	$INIT $ROOT/gowin/rtl/gw_ram.v ${CC_SRC:-$ROOT/rtl/cache_controller.sv} $ROOT/gowin/sim/cache_unit/tb_cache.v > $OUT/vl.log 2>&1
$OUT/vl/tb | grep -v "^- "

[[ $1 == netlist ]] || exit 0
echo "== Gowin netlist (Icarus)"
IDE=${GOWIN_IDE:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE}
mkdir -p $OUT/syn && cd $OUT/syn
export DYLD_LIBRARY_PATH=$IDE/lib DYLD_FRAMEWORK_PATH=$IDE/lib
$IDE/bin/gw_sh $ROOT/gowin/sim/cache_unit/syn.tcl $ROOT > syn.log 2>&1
iverilog -g2012 -o $OUT/net.vvp -s tb_cache impl/gwsynthesis/cc.vg $IDE/simlib/gw2a/prim_sim.v \
	$ROOT/gowin/sim/cache_unit/tb_cache.v
vvp -n $OUT/net.vvp
