#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -s tb_host_reset -I gowin/usb/vendor/host -o "$tmp/reset" gowin/usb/sim/tb_host_reset.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
vvp "$tmp/reset"
iverilog -g2012 -s tb_reg_io -o "$tmp/reg" gowin/usb/sim/tb_reg_io.v gowin/usb/rtl/usb_reg_io.v
vvp "$tmp/reg"
iverilog -g2012 -s tb_bulk_packet -o "$tmp/bulk" gowin/usb/sim/tb_bulk_packet.v gowin/usb/rtl/usb_control_transfer.v
vvp "$tmp/bulk"
iverilog -g2012 -s tb_descriptor -I gowin/usb/vendor/host -o "$tmp/descriptor" gowin/usb/sim/tb_descriptor.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
for mode in 0 1 2 3 4 5 6; do vvp "$tmp/descriptor" +MODE=$mode; done

iverilog -g2012 -s tb_keyboard -I gowin/usb/vendor/host -o "$tmp/keyboard" gowin/usb/sim/tb_keyboard.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
for mode in 0 1 2 3; do vvp "$tmp/keyboard" +MODE=$mode; done

iverilog -g2012 -DGW_USB_PROBE -s tb_keyboard_8042 -o "$tmp/key8042" gowin/usb/sim/tb_keyboard_8042.v gowin/usb/rtl/usb_report_cdc.v gowin/usb/rtl/usb_legacy_keyboard.v gowin/usb/rtl/usb_legacy_mouse.v rtl/KB_8042.v
vvp "$tmp/key8042"

iverilog -g2012 -DGW_USB_PROBE -s tb_keyboard_chain -o "$tmp/keychain" gowin/usb/sim/tb_keyboard_chain.v gowin/usb/rtl/usb_report_cdc.v gowin/usb/rtl/usb_legacy_keyboard.v gowin/usb/rtl/usb_legacy_mouse.v rtl/KB_8042.v rtl/PIC_8259.v
vvp "$tmp/keychain"

iverilog -g2012 -s tb_typematic -o "$tmp/typematic" gowin/usb/sim/tb_typematic.v gowin/usb/rtl/usb_legacy_keyboard.v
vvp "$tmp/typematic"

# Exercise non-default addressing through actual token/SET_ADDRESS packets.
iverilog -g2012 -s tb_keyboard -Ptb_keyboard.DEVICE_ADDRESS=7 -I gowin/usb/vendor/host -o "$tmp/address" gowin/usb/sim/tb_keyboard.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
vvp "$tmp/address" +MODE=0

iverilog -g2012 -s tb_hub -I gowin/usb/vendor/host -o "$tmp/hub" gowin/usb/sim/tb_hub.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
for mode in 0 1 2 3 4 5 6 7 8 9; do vvp "$tmp/hub" +MODE=$mode; done

iverilog -g2012 -s tb_keyboard_merge -o "$tmp/merge" gowin/usb/sim/tb_keyboard_merge.v gowin/usb/rtl/usb_keyboard_merge.v
vvp "$tmp/merge"

# Composite mouse + keyboard through the physical USB link; independent toggles,
# duplicate motion rejection, NAK and report backpressure, one/two receivers.
iverilog -g2012 -s tb_hub -Ptb_hub.MOUSE_ENABLE=1 -I gowin/usb/vendor/host -o "$tmp/mousehub" gowin/usb/sim/tb_hub.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
for mode in 0 5 6 11 12 13; do vvp "$tmp/mousehub" +MODE=$mode; done

iverilog -g2012 -s tb_mouse_cdc -o "$tmp/mousecdc" gowin/usb/sim/tb_mouse_cdc.v gowin/usb/rtl/usb_mouse_cdc.v
vvp "$tmp/mousecdc"
iverilog -g2012 -DGW_USB_PROBE -s tb_mouse_8042 -o "$tmp/mouse8042" gowin/usb/sim/tb_mouse_8042.v gowin/usb/rtl/usb_report_cdc.v gowin/usb/rtl/usb_legacy_keyboard.v gowin/usb/rtl/usb_legacy_mouse.v rtl/KB_8042.v
vvp "$tmp/mouse8042"
iverilog -g2012 -DGW_USB_PROBE -s tb_mouse_buttons -o "$tmp/mousebuttons" gowin/usb/sim/tb_mouse_buttons.v gowin/usb/rtl/usb_mouse_cdc.v gowin/usb/rtl/usb_legacy_keyboard.v gowin/usb/rtl/usb_legacy_mouse.v rtl/KB_8042.v
vvp "$tmp/mousebuttons"

# Sector ownership, CDC, cancellation, packet bounds and scheduler fairness.
for test in storage_mailbox storage_cpu storage_packet storage_shared storage_slot; do
  iverilog -g2012 -s tb_$test -o "$tmp/$test" gowin/usb/sim/tb_$test.v gowin/usb/rtl/*.v
  vvp "$tmp/$test"
done
iverilog -g2012 -s tb_bulk_packet -Ptb_bulk_packet.EXTERNAL_PAYLOAD=1 -o "$tmp/bulk_external" gowin/usb/sim/tb_bulk_packet.v gowin/usb/rtl/usb_control_transfer.v
vvp "$tmp/bulk_external"
# Full packet/PHY path with storage commands interleaved with both HID classes.
iverilog -g2012 -s tb_hub -Ptb_hub.MOUSE_ENABLE=1 -Ptb_hub.STORAGE=1 -I gowin/usb/vendor/host -o "$tmp/storage_phy" gowin/usb/sim/tb_hub.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
vvp "$tmp/storage_phy" +MODE=0

iverilog -g2012 -s tb_msc_descriptor -o "$tmp/msc_descriptor" gowin/usb/sim/tb_msc_descriptor.v gowin/usb/rtl/usb_msc_descriptor.v
vvp "$tmp/msc_descriptor"

iverilog -g2012 -s tb_fifo_bram -o "$tmp/fifo_bram" gowin/usb/sim/tb_fifo_bram.v gowin/usb/rtl/usbh_fifo_bram.v gowin/usb/vendor/host/usbh_fifo.v
vvp "$tmp/fifo_bram"
iverilog -g2012 -DGW_USB_STORAGE -s tb_hub -Ptb_hub.MOUSE_ENABLE=1 -Ptb_hub.STORAGE=1 -I gowin/usb/vendor/host -o "$tmp/storage_bram" gowin/usb/sim/tb_hub.v gowin/usb/rtl/*.v gowin/usb/vendor/host/*.v gowin/usb/vendor/phy/*.v
vvp "$tmp/storage_bram"
vvp "$tmp/storage_bram" +MODE=14
vvp "$tmp/storage_bram" +MODE=15
vvp "$tmp/storage_bram" +MODE=16
iverilog -g2012 -s tb_msc_equivalence -o "$tmp/msc_equivalence" gowin/usb/sim/tb_msc_equivalence.v gowin/usb/sim/reference/usb_msc_descriptor_reference.v gowin/usb/rtl/usb_msc_descriptor.v
vvp "$tmp/msc_equivalence"

iverilog -g2012 -s tb_sie_boundary -o "$tmp/sie_boundary" gowin/usb/sim/tb_sie_boundary.v gowin/usb/vendor/host/usbh_sie.v gowin/usb/vendor/host/usbh_crc*.v
vvp "$tmp/sie_boundary"
