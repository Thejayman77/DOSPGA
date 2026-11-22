#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Frozen reference, rather than comparing against a moving HEAD.
git show 88d9cd3:gowin/usb/rtl/usb_hub_probe.v | sed 's/module usb_hub_probe #/module usb_hub_probe_old #/' > "$tmp/old.v"
iverilog -g2012 -s tb -o "$tmp/test" gowin/usb/sim/tb_poll_timers.v "$tmp/old.v" gowin/usb/rtl/usb_hub_probe.v gowin/usb/rtl/usb_keyboard_merge.v
vvp "$tmp/test"
