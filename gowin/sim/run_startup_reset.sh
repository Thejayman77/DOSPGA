#!/bin/zsh
set -e -o pipefail
HERE=${0:A:h}; ROOT=${HERE:h:h}; TL=${TANGLOADER:-$ROOT/../tangLoader}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 - "$ROOT/gowin/nano20k/nano20k_top.v" "$TMP/reset_under_test.vh" <<'PY'
import sys,pathlib
s=pathlib.Path(sys.argv[1]).read_text()
def section(a,b):
 i=s.index(a); return s[i:s.index(b,i)]
parts=['wire clock_ready;', section('tl_pll_qualify qualify', '`ifdef GW_USB_PROBE'),
 section('wire vrst, mrst, crst;', '// ---------------- BIOS loader'),
 section('reg [2:0] key_s =', '// ---------------- clock enables')]
# Use the actual USB readiness expression and receiving reset synchronizer.
parts += [section('wire usb_clock_ready=', '`else'),
 section('(* async_reg="true" *) reg [1:0] usb_cpu_reset_pipe', 'usb_host_probe #')]
pathlib.Path(sys.argv[2]).write_text('\n'.join(parts))
PY
iverilog -g2012 -I "$TMP" -s tb -o "$TMP/test" "$HERE/tb_startup_reset.v" "$TL/fabric/reset/tl_reset.v"
vvp "$TMP/test"
