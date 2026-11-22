#!/bin/zsh
# Re-load a preserved run's bitstream (same layout, no rebuild) and capture
# again, optionally sending serial commands first:
#   gowin/tools/board_capture.sh RUN_DIR NAME [seconds] [command ...]
#   e.g. board_capture.sh gowin/runs/2026...-single t51 30 "T 03D4 FF18" R
# Writes RUN_DIR/telemetry-NAME.txt and RUN_DIR/trace-NAME.txt.
set -e
ROOT=${0:A:h:h:h}
RUN=${1:A}; NAME=${2:?name}; SECS=${3:-20}
shift 3 2>/dev/null || shift $#
PY=${PY:-python3}
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
( cd $GOWIN/Programmer/bin && ./programmer_cli --device GW2AR-18C --run 2 --fsFile $RUN/nano20k.fs ) \
	| tr '\r' '\n' | grep -v Programing > $RUN/load-$NAME.txt
sleep 2
cmds=()
for c in "$@"; do cmds+=(--cmd "$c"); done
$PY $ROOT/gowin/tools/board_trace.py $cmds --seconds $SECS --save $RUN/trace-$NAME.txt > $RUN/telemetry-$NAME.txt 2>&1 || true
tail -4 $RUN/telemetry-$NAME.txt
