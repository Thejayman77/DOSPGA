#!/bin/zsh
# System simulation of the Nano 20K board top in Verilator, with every
# register starting at 0 like Gowin silicon (--x-initial 0). Uses the init
# files from the last gowin/nano20k build (run that first).
#   gowin/sim/run_nano20k_verilator.sh [sim_ns [snap_frame]]   (SLOW=1: split 54/27 MHz;
#   CMD="T 03D4 FF18": send that trace command over the serial port first;
#   PIX_PH=<ns>: pixel clock phase offset against the CPU clock
#   RAMCLR=1: keep the board's RAM-clear phase (normally skipped: the
#   model's SDRAM starts at zero)
#   MC_CHECK=1: multicycle-path check, see gowin/sim/mc_slow.v
#   MC_MODE=OLD|NEW: deterministic mc_slow (with MC_CHECK=1)
#   RAMLOG=1: print every enabled cache RAM port-B access as RAM lines
#   MC_PROBE=1: count clocks where mc_slow shows a stale value (control)
#   CC_EVENTS=1: cache coverage counters; with CC_LINES=1 also print every
#   refill / write-back start (CCL lines)
#   SPI_CHECK=1: SD SPI interface check (MISO model + timing monitor, tb_nano20k.v);
#   with SDRST=1 also reset in the middle of a bit transfer; with SDMODEL=1 an
#   SPI SDHC card that answers initialization and serves CMD17 from sdcard/work/card.img
#   (+SDFAIL=n / +SDDEAD=n in SDARGS: fault injection, see tb_nano20k.v); SDFAST=1:
#   8-clock SD bits (rtl/ddr_186.v SIM_SD_FAST) so BIOS timeouts take ~0.1 s
#   MTINJECT=1: memory-test fault injection (see tb_nano20k.v; BIOS_JSJ_MEMTEST.com)
#   WBPATH=1: P1/P2/W diagnostic; BUILD selects init files, SIM_OBJ the object folder;
#   JOBS defaults to 2. SDARGS=+WBPATH_STOP_AFTER_TWO stops after two qualified iterations.
#   WBCHECK=1: write-back -> refill checker (GW_WBCHECK; WBC report lines, tb_nano20k.v)
#   CAPINJ=W|S|R INJADDR=<hex offset in 2000:> (with WBCHECK=1): lane-2 bit-5 fault injection at
#   iteration 1 (tb_nano20k.v); INJADDR alone also traces that line's tracker entry
#   BUSLOG=1: print every bus entry after the last CPU reset as BUS lines)
set -e
ROOT=${0:A:h:h:h}
TL=${TANGLOADER:-$ROOT/../tangLoader}
B=${BUILD:-$ROOT/gowin/nano20k/build}
OBJ=${SIM_OBJ:-${TMPDIR:-/tmp}/vl_nano20k}
skip=(DE2-115Main.v sdram.v cache.v sr_font.v DAC_SRAM.v instrmem.v datamem16.v q16.v sndfifo.v fifo.v qdsp.v)
files=()
for f in $ROOT/rtl/*.v $ROOT/rtl/*.sv $ROOT/rtl/Next186/*.v; do
	(( ${skip[(Ie)${f:t}]} )) || files+=$f
done
for f in $ROOT/rtl/jtopl/hdl/jtopl*.v; do [[ $f == *jtopll* ]] || files+=$f; done
NOCLR=-DSIM_NO_RAM_CLEAR; if [[ -n $RAMCLR ]]; then NOCLR=; fi
verilator --binary --timing -j ${JOBS:-2} -O2 --x-initial 0 --x-assign 0 -Wno-fatal -Wno-lint -Wno-style \
	-Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-COMBDLY -Wno-BLKANDNBLK -Wno-TIMESCALEMOD \
	--top-module tb $NOCLR ${SLOW:+-DGW_SLOW} ${NO_S2:+-DTB_NO_S2} ${CMD:+-DTB_CMD} ${MC_CHECK:+-DMC_CHECK} ${MC_MODE:+-DMC_$MC_MODE} ${RAMLOG:+-DRAMLOG} ${MC_PROBE:+-DMC_PROBE} ${CC_EVENTS:+-DCC_EVENTS} ${SPI_CHECK:+-DSPI_CHECK} ${SDRST:+-DSPI_RST_TEST} ${SDMODEL:+-DSD_INIT_MODEL} ${SDFAST:+-DSIM_SD_FAST} ${MTINJECT:+-DMT_INJECT} ${WBCHECK:+-DGW_WBCHECK} ${WBPATH:+-DGW_WBPATH} ${CAPINJ:+-DSIM_CAPINJ} ${PIX_PH:+-DPIX_PH=$PIX_PH} -DSIM_NS=${1:-8000000} -DSNAP_FRAME=${2:-20} -I$ROOT/rtl --Mdir $OBJ -o tb \
	$TL/fabric/reset/tl_reset.v $ROOT/gowin/rtl/gw_defines.v $B/gw_init.v \
	$ROOT/gowin/rtl/gw_ram.v $ROOT/gowin/rtl/gw_cache_shadow.v $ROOT/gowin/rtl/gw_fifo.v $ROOT/gowin/rtl/gw_sdram32.v $ROOT/gowin/rtl/gw_wbpath.v $ROOT/gowin/rtl/gw_wbcheck.v $ROOT/gowin/rtl/gw_fail_report.v $ROOT/gowin/rtl/gw_memtest_writecheck.v $ROOT/gowin/rtl/gw_dvi_tx.v \
	$files $ROOT/gowin/nano20k/bus_trace.v $ROOT/gowin/nano20k/uart_dump.v $ROOT/gowin/nano20k/nano20k_top.v \
	$ROOT/gowin/sim/mc_slow.v $ROOT/gowin/sim/gowin_prims_sim.v $ROOT/gowin/sim/sdram_model.v $ROOT/gowin/sim/tb_nano20k.v
cd $ROOT/rtl && $OBJ/tb ${CMD:+"+CMD=$CMD"} ${BUSLOG:++BUSLOG} ${ZEROTAGS:++ZEROTAGS} ${CC_LINES:++CC_LINES} ${CAPINJ:+"+CAPINJ=$CAPINJ"} ${INJADDR:+"+INJADDR=$INJADDR"} ${SCREEN_AT:+"+SCREEN_AT=$SCREEN_AT"} ${=SDARGS}
