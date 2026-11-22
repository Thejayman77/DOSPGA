; Runtime workspace in RAM below the loaded BIOS. Initialized every POST.
_TEXT ends
USB_RAM segment at 0f000h
org 8000h
usb_workspace label byte
include ../../gowin/usb/dos/usbmsc_data.inc
ub_active db ?
ub_usb_drive db ?
ub_busy db ?
ub_error db ?
ub_generation dw ?
ub_count dd ?
ub_tick dw ?
ub_left dw ?
ub_batch dw ?
ub_done dw ?
ub_buffer_off dw ?
ub_buffer_seg dw ?
ub_dap_off dw ?
ub_dap_seg dw ?
ub_dap db ?
ub_function db ?
usb_workspace_end label byte
if ($-usb_workspace) gt 01800h
 .err <USB workspace overlaps reserved font area>
endif
USB_RAM ends
_TEXT segment
