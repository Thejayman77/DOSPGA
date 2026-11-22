; One-shot direct USB test: only middle sector of an identified scratch file.
; Run before USB disk drivers. All three original sectors must match exactly.
.186
USB_WRITES equ 1
USB_BYTE_PIO equ 1
USB_TX_VERIFY equ 1
USB_TX_TRACE equ 1
.model tiny
.code
org 100h
start:
 cld
 sti
 push cs
 pop ds
 push cs
 pop es
 call usb_msc_init
 jc failed
 mov test_stage,1
IFDEF USB_PIN_TRACE
 call pin_capability
 jc failed
ENDIF
IFDEF USB_TRANSACTION_TRACE
 ; Refuse unsupported FPGA before even starting scratch-sector preflight.
 mov word ptr cmd,3
 mov word ptr cmd+2,0
IFDEF USB_RESPONSE_TRACE
 mov word ptr cmd+4,72
ELSE
 mov word ptr cmd+4,66
ENDIF
 mov word ptr cmd+6,4352h
 call submit
 jc failed
ENDIF
 mov ax,10
 mov cx,8
 call new_cdb
 mov byte ptr cdb,25h
 call scsi
 jc failed
 mov si,offset data_buf
 call be32
 cmp ax,TARGET_LAST_LO
 jne mismatch
 cmp dx,TARGET_LAST_HI
 jne mismatch
 mov si,offset data_buf+4
 call be32
 cmp ax,512
 jne mismatch
 test dx,dx
 jnz mismatch
IFDEF USB_PREREAD_MBR
 ; Late-insertion comparison: one complete MBR read before preparing WRITE.
 mov test_stage,8
 mov read_lba,0
 mov read_lba+2,0
 call read_sector
 jc failed
ENDIF
IFNDEF USB_RAW_TRIAL
IFDEF USB_AB_TEST
 cmp ab_history,0
 je ab_before_guards
 mov test_stage,3
 call write_preflight
 jc failed
 call write_sync_or_through
 jc failed
ab_before_guards:
ENDIF
 mov test_stage,2
 mov expected_ptr,offset original
 call check_three
 jc failed
IFDEF USB_AB_TEST
 cmp ab_history,0
 jne ab_after_preflight
ENDIF
 mov test_stage,3
 call write_preflight
 jc failed
 call write_sync_or_through
 jc failed
IFDEF USB_AB_TEST
ab_after_preflight:
ENDIF
ENDIF
 ; No intervening USB operations may alter the outgoing payload.
 mov si,offset replacement
 mov di,offset data_buf
 mov cx,256
 rep movsw
 mov test_stage,7
 mov si,offset replacement
 mov di,offset data_buf
 mov cx,256
 repe cmpsw
 jne mismatch
 mov read_lba,TARGET_LO
 mov read_lba+2,TARGET_HI
 add read_lba,1
 adc read_lba+2,0
 mov test_stage,4
IFDEF USB_PIN_TRACE
 call pin_arm_capture
 jc failed
ENDIF
IFDEF USB_PACKET_LOG
 mov log_active,1
ENDIF
 call write_sector
IFDEF USB_PACKET_LOG
 mov log_active,0
ENDIF
 jc failed
IFDEF USB_RAW_TRIAL
 mov test_stage,6
 call read_sector
 jc failed
 mov si,offset replacement
 mov di,offset data_buf
 mov cx,256
 repe cmpsw
 jne mismatch
ELSE
 mov test_stage,5
 call write_sync_or_through
 jc failed
 mov test_stage,6
 mov expected_ptr,offset final_image
 call check_three
 jc failed
ENDIF
 mov dx,offset pass_msg
 call puts
IFDEF USB_PACKET_LOG
 call log_dump
ENDIF
IFDEF USB_AB_TEST
 call ab_dump
ENDIF
 mov ax,4c00h
 int 21h
mismatch:
 mov result_hi,0ff31h
failed:
IFDEF USB_PACKET_LOG
 call log_probe
ENDIF
 mov dx,offset fail_msg
 call puts
 xor ax,ax
 mov al,test_stage
 call hexword
 mov ax,result_hi
 call hexword
 xor ax,ax
 mov al,bot_phase
 call hexword
 mov ax,data_received
 call hexword
 mov dx,offset sense_msg
 call puts
 xor ax,ax
 mov al,sense_valid
 call hexword
 xor ax,ax
 mov al,sense_key
 call hexword
 xor ax,ax
 mov al,sense_asc
 call hexword
 xor ax,ax
 mov al,sense_ascq
 call hexword
 mov dx,offset tx_msg
 call puts
 mov ax,tx_expected
 call hexword
 mov ax,tx_observed
 call hexword
 mov dx,offset nl
 call puts
IFDEF USB_PACKET_LOG
 call log_dump
ENDIF
IFDEF USB_AB_TEST
 call ab_dump
 cmp result_hi,0ff50h
 je ab_fatal
 ; Only post-WRITE outcomes may proceed, after reset and guard verification.
 cmp test_stage,4
 jb ab_fatal
 cmp test_stage,6
 ja ab_fatal
 call reset_transport
 jc ab_fatal
 call ab_check_guards
 jc ab_fatal
 mov dx,offset ab_recovered
 call puts
 mov ax,4c01h
 int 21h
ab_fatal:
 mov dx,offset ab_aborted
 call puts
 mov ax,result_hi
 call hexword
 mov ax,4c02h
 int 21h
ELSE
 mov ax,4c01h
 int 21h
ENDIF
check_three:
 mov read_lba,TARGET_LO
 mov read_lba+2,TARGET_HI
 mov sectors_left,3
check_next:
 call read_sector
 jc check_done
 mov si,expected_ptr
 mov di,offset data_buf
 mov cx,256
 repe cmpsw
 jne check_bad
 add expected_ptr,512
 add read_lba,1
 adc read_lba+2,0
 dec sectors_left
 jnz check_next
 clc
check_done: ret
check_bad:
 mov result_hi,0ff31h
 stc
 ret
puts:
 mov ah,9
 int 21h
 ret
hexword:
 pusha
 mov bx,ax
 mov cx,4
hex_digit:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe hex_emit
 add dl,7
hex_emit:
 mov ah,2
 int 21h
 loop hex_digit
 mov dl,' '
 mov ah,2
 int 21h
 popa
 ret
test_stage db 0
expected_ptr dw 0
sectors_left db 0
IFDEF USB_RAW_TRIAL
pass_msg db 'PASS: direct USB WRITE completed and 512-byte readback matches.',13,10,'$'
ELSE
pass_msg db 'PASS: one scratch sector written; data and both guards verified.',13,10,'$'
ENDIF
fail_msg db 'STOP stage/status/phase/bytes: $'
tx_msg db 13,10,'TX CRC expected/observed: $'
sense_msg db 13,10,'sense valid/key/ASC/ASCQ: $'
nl db 13,10,'$'
include UOUTCFG.inc
IFDEF USB_PREFIX_PACKET
 include usbmsc_prefix.inc
ENDIF
IFDEF USB_AB_TEST
include usbmsc_ab.inc
ENDIF
include usbmsc_init.inc
include usbmsc_scsi.inc
include usbmsc_packets.inc
include usbmsc_data.inc
IFDEF USB_PACKET_LOG
 include usbmsc_log.inc
IFDEF USB_PIN_TRACE
include usbmsc_pintrace.inc
ENDIF
ENDIF
end start
