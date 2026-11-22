#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
obj=$(mktemp -d)
trap 'rm -rf "$obj"' EXIT
# Restrict initialization to byte width.
python3 -c 'from pathlib import Path; Path("'"$obj"'/init.hex").write_text("".join(f"{((i*37)^0x55)&255:02x}\n" for i in range(32)))'
iverilog -g2012 -s tb_sp -o "$obj/tb" "$root/gowin/rtl/gw_ram.v" "$root/gowin/sim/cache_sp/tb_sp.v"
cd "$obj"
vvp ./tb
if vvp ./tb +COLLIDE > collision.log 2>&1; then cat collision.log; exit 1; fi
grep 'overlapping logical ports' collision.log
