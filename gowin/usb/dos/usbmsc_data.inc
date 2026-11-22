; Shared transport fragment. DS=ES=data segment, DF clear on entry.
; Caller supplies initialization, exclusive mailbox ownership and error policy.
; No DOS calls; packet deadlines require running BIOS timer interrupts.
IFDEF USB_BIOS
USB_ZERO equ <?>
ELSE
USB_ZERO equ <0>
ENDIF
cmd dw 8 dup(USB_ZERO)
info db 10 dup(USB_ZERO)
base dw USB_ZERO
inep db USB_ZERO
outep db USB_ZERO
inmps db USB_ZERO
outmps db USB_ZERO
ctlmps db USB_ZERO
intoggle db USB_ZERO
outtoggle db USB_ZERO
operation db USB_ZERO
endpoint db USB_ZERO
mps db USB_ZERO
toggle db USB_ZERO
stage db USB_ZERO
msc_recovery_start dw USB_ZERO
msc_recovery_generation dw USB_ZERO
endpoint_status dw USB_ZERO
bot_phase db USB_ZERO
maxlun db USB_ZERO
actual dw USB_ZERO
result_hi dw USB_ZERO
remaining dw USB_ZERO
received dw USB_ZERO
packet_len dw USB_ZERO
packet_errors db USB_ZERO
retry_tick dw USB_ZERO
IFDEF USB_BIOS
wrapper db 15 dup(?)
ELSE
wrapper db 55h,53h,42h,43h,0,0,0,0,0,0,0,0,80h,0,6
ENDIF
cdb db 16 dup(USB_ZERO)
IFDEF USB_BIOS
data_buf db 4096 dup(USB_ZERO) ; up to eight sectors per BIOS READ(10)
ELSE
IFDEF USB_BLOCK_BATCH
data_buf db 4096 dup(USB_ZERO) ; DOS request batches; parser still reads one sector
ELSE
data_buf db 512 dup(USB_ZERO)
ENDIF
ENDIF
saved_sector db 512 dup(USB_ZERO)
csw db 13 dup(USB_ZERO)
saved_command db 23 dup(USB_ZERO)
attempts db USB_ZERO
csw_retry db USB_ZERO
data_received dw USB_ZERO
sense_key db USB_ZERO
sense_asc db USB_ZERO
sense_ascq db USB_ZERO
last_lba dw USB_ZERO,USB_ZERO
block_size dw USB_ZERO,USB_ZERO
read_lba dw USB_ZERO,USB_ZERO
part_no db USB_ZERO
selected db USB_ZERO
gpt_seen db USB_ZERO

IFDEF USB_WRITES
bot_active db USB_ZERO
bot_start dw USB_ZERO
bot_high dw USB_ZERO
retry_high dw USB_ZERO
submit_high dw USB_ZERO
sense_valid db USB_ZERO
mode_page db USB_ZERO
ENDIF
