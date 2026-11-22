#!/bin/sh
# Supply a generated gw_init.v that defines GW_CACHE_SHADOW and its hex files.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
obj=$(mktemp -d)
trap 'rm -rf "$obj"' EXIT
iverilog -g2012 -s tb_shadow -o "$obj/tb" "$1" "$root/gowin/rtl/gw_ram.v" "$root/gowin/rtl/gw_cache_shadow.v" "$root/gowin/sim/cache_shadow/tb_shadow.v"
for mode in 0 1 2 3 4 5 6 7 8; do vvp "$obj/tb" +MODE=$mode; done
