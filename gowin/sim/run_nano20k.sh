#!/bin/zsh
# System simulation of the Nano 20K board top in Icarus Verilog.
# Icarus starts uninitialised registers at X (the silicon starts at 0), so
# the CPU stalls on X here; use run_nano20k_verilator.sh to boot. This one
# is a compile/X-propagation check.
# Uses the init files from the last gowin/nano20k build (run that first).
#   gowin/sim/run_nano20k.sh [sim_ns]
set -e
ROOT=${0:A:h:h:h}
TL=${TANGLOADER:-$ROOT/../tangLoader}
B=$ROOT/gowin/nano20k/build
OUT=${TMPDIR:-/tmp}/tb_nano20k.vvp
skip=(DE2-115Main.v sdram.v cache.v sr_font.v DAC_SRAM.v instrmem.v datamem16.v q16.v sndfifo.v fifo.v qdsp.v)
files=()
for f in $ROOT/rtl/*.v $ROOT/rtl/*.sv $ROOT/rtl/Next186/*.v; do
	(( ${skip[(Ie)${f:t}]} )) || files+=$f
done
for f in $ROOT/rtl/jtopl/hdl/jtopl*.v; do [[ $f == *jtopll* ]] || files+=$f; done
iverilog -DSIM_NO_RAM_CLEAR -g2012 -o $OUT -s tb -I $ROOT/rtl ${1:+-DSIM_NS=$1} \
	$TL/fabric/reset/tl_reset.v $ROOT/gowin/rtl/gw_defines.v $B/gw_init.v \
	$ROOT/gowin/rtl/gw_ram.v $ROOT/gowin/rtl/gw_fifo.v $ROOT/gowin/rtl/gw_sdram32.v $ROOT/gowin/rtl/gw_dvi_tx.v \
	$files $ROOT/gowin/nano20k/bus_trace.v $ROOT/gowin/nano20k/uart_dump.v $ROOT/gowin/nano20k/nano20k_top.v \
	$ROOT/gowin/sim/gowin_prims_sim.v $ROOT/gowin/sim/sdram_model.v $ROOT/gowin/sim/tb_nano20k.v
cd $ROOT/rtl && vvp -n $OUT
