#!/bin/zsh
# Clock sweep of a preserved nano20k debug run (dynamic PLL build):
#   gowin/tools/freq_sweep.sh RUN_DIR [m ...]     (m hex, f = 27*m/8 MHz)
# For each m: reload the bitstream, set the clock (F), restart, wait 30 s,
# and report the final status: PASS = cache never in a bad state and the
# CPU in the BIOS's RS232 wait loop (F000:D788-D79C, where a boot with no
# boot device ends up), with text on screen. Debug builds clear low RAM at
# load, so each point starts from the same memory.
ROOT=${0:A:h:h:h}
RUN=${1:A}; shift
PY=${PY:-python3}
for m in ${@:-0B 0C 0D 0E 0F}; do
	PY=$PY zsh $ROOT/gowin/tools/board_capture.sh $RUN sweep-$m 30 "F $m" R > /dev/null 2>&1
	t=$RUN/telemetry-sweep-$m.txt
	st=$(grep "^status" $t | tail -1); vd=$(grep "^video" $t | tail -1)
	mhz=$(python3 -c "print('%.3f' % (27*int('$m',16)/8))")
	# PASS: no bad cache state, the BIOS got to its last OUT before the RS232
	# wait (OUT 0001<-F000), text on screen. Not the status address: it's the
	# BIU's bus address sampled once a frame, and in the wait loop that is
	# either the fetch address (F000:D788-D79C) or, when the prefetch queue is
	# full, the core's data address (e.g. 0F7D00), whichever the sampling
	# phase catches. (Checked with a Z-trigger trace 19 s in: both kinds of
	# run are in the loop.)
	if [[ $vd != *BAD-SEEN* && $st == *"last OUT 0001<-F000"* && $vd != *"pixels/frame=0 "* ]]; then r=PASS; else r=FAIL; fi
	echo "$mhz MHz  $r   ${st#status: }   ${vd#video:  }"
done
