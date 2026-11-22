#!/bin/zsh
# UART link check (gowin/sim/uart_link/tb_uart_link.v), Icarus Verilog.
#   run.sh         full run: 15 simulated s, ~9 min; dumps and status lines
#                  through a lone CR and "T 00E0 0E6F" / "P 020" / "R"
#   run.sh short   gap-checker self test, ~2 min: 3 s control (must not see a
#                  gap) and 3 s with TX forced idle (must detect it)
# Exits non-zero unless every run prints PASS.
set -e
H=${0:A:h}; ROOT=${H:h:h:h}
T=$(mktemp -d)
run() {	# name, defines...
	local n=$1; shift
	iverilog -g2012 "$@" -o $T/$n $H/tb_uart_link.v $ROOT/gowin/nano20k/uart_dump.v
	vvp -n $T/$n > $T/$n.txt 2>&1
	grep -v "TX:" $T/$n.txt
	grep -q "^PASS" $T/$n.txt
}
if [[ $1 == short ]]; then
	run ctl -DTB_SHORT -DPH=1.0e9 -DGAP=1.0e9 &
	p1=$!
	run neg -DTB_SHORT -DTB_STALL -DPH=1.0e9 -DGAP=1.0e9 &
	p2=$!
	wait $p1; r1=$?; wait $p2; r2=$?
	(( r1 == 0 && r2 == 0 )) || { echo "uart_link short: FAIL"; exit 1; }
	echo "uart_link short: PASS"
else
	run full || { echo "uart_link: FAIL"; exit 1; }
	echo "uart_link: PASS"
fi
