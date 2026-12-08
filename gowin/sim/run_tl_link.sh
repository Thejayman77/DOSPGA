#!/bin/zsh
set -e -o pipefail
HERE=${0:A:h}; ROOT=${HERE:h:h}; TL=${TANGLOADER:-$ROOT/../tangLoader}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
iverilog -g2012 -DTL_FONT_HEX=\"$TL/fabric/osd/font8x16.hex\" -s tb_tl_link -o "$TMP/test" \
 "$HERE/tb_tl_link.v" "$ROOT/gowin/rtl/gw_tl_link.v" "$TL/fabric/osd/tl_osd.v" \
 "$TL/fabric/audio/tl_audio_ctl.v" "$TL/fabric/hotkeys/tl_hotkeys.v"
vvp -n "$TMP/test"
