#!/bin/zsh
# Return-address regression check on the board (the 0-filled-screen fault):
# load a bitstream, capture the bus trace at the cursor update just before
# the BIOS prints the HD size (trigger "T 03D4 450F"), then check that the
# int 10h return address D81E pushed by dispAX reads back as D81E and that
# the window has no mismatched byte (gowin/tools/retaddr_check.py).
#   gowin/tools/retaddr_check.sh BITSTREAM.fs OUTDIR      exit 0 = PASS
# Writes OUTDIR/load.txt, telemetry.txt, trace.txt, check.txt.
# PY: a python with pyserial (default python3).
set -e
ROOT=${0:A:h:h:h}
FS=${1:?bitstream}; OUT=${2:?output dir}
FS=${FS:A}; mkdir -p $OUT; OUT=${OUT:A}
PY=${PY:-python3}
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
( cd $GOWIN/Programmer/bin && ./programmer_cli --device GW2AR-18C --run 2 --fsFile $FS ) \
	| tr '\r' '\n' | grep -v Programing > $OUT/load.txt
grep -q Finished $OUT/load.txt || { echo "load failed: see $OUT/load.txt"; exit 2; }
$PY $ROOT/gowin/tools/board_trace.py --cmd "T 03D4 450F" --cmd R --seconds 20 --save $OUT/trace.txt \
	> $OUT/telemetry.txt 2>&1 || true
python3 $ROOT/gowin/tools/retaddr_check.py $OUT/trace.txt | tee $OUT/check.txt
[[ $(tail -1 $OUT/check.txt) == PASS ]]
