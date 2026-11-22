#!/bin/zsh
# One reproducible board experiment: build the Nano 20K top, keep everything
# that identifies it, load it, and capture the board's serial telemetry.
#   gowin/tools/board_run.sh LABEL [seconds]
# CMDS="T 03D4 FF18;R" sends those serial commands before capturing.
# BUILD_ONLY=1: build and preserve, don't load.
# Environment passes through to gowin/nano20k/run.sh (SLOW, PLACE, ROUTE).
# Results go to gowin/runs/<time>-<LABEL>/ (git-ignored):
#   nano20k.fs, timing/report files, source.txt (git HEAD + status),
#   source.diff (uncommitted changes), telemetry.txt (serial capture),
#   summary.txt
# Needs pyserial in $PY (default: the scratch venv's python, else python3).
set -e
ROOT=${0:A:h:h:h}
LABEL=${1:?label}
SECS=${2:-20}
PY=${PY:-python3}
RUN=$ROOT/gowin/runs/$(date +%Y%m%d-%H%M%S)-$LABEL
mkdir -p $RUN
BUILD=$RUN/build $ROOT/gowin/nano20k/run.sh > $RUN/build.log 2>&1
P=$RUN/build/impl/pnr
cp $P/nano20k.fs $P/nano20k.tr $P/nano20k.rpt.txt $RUN/
cp $RUN/build/nano20k.tcl $RUN/build/nano20k.sdc $RUN/build/gw_init.v $RUN/
{ git -C $ROOT rev-parse HEAD; git -C $ROOT status --short; echo "env: SLOW=$SLOW PLACE=$PLACE ROUTE=$ROUTE"; } > $RUN/source.txt
git -C $ROOT diff > $RUN/source.diff
rm -rf $RUN/build
if [[ -n $BUILD_ONLY ]]; then echo "run: $RUN (built, not loaded)"; exit 0; fi
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
( cd $GOWIN/Programmer/bin && ./programmer_cli --device GW2AR-18C --run 2 --fsFile $RUN/nano20k.fs ) \
	| tr '\r' '\n' | grep -v Programing > $RUN/load.txt
cmds=()
for c in ${(s:;:)CMDS}; do cmds+=(--cmd "$c"); done
$PY $ROOT/gowin/tools/board_trace.py $cmds --seconds $SECS --save $RUN/trace.txt > $RUN/telemetry.txt 2>&1 || true
{
	echo "run: $RUN"
	sed -n '/Setup Violated/p;/Hold Violated/p' $RUN/nano20k.tr
	awk '/^2.3 Max Frequency Summary/,/^No timing/' $RUN/nano20k.tr | grep clk_cpu
	grep "I/O Register as FF" $RUN/nano20k.rpt.txt
	tail -4 $RUN/telemetry.txt
} | tee $RUN/summary.txt
