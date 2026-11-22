; Shared transport fragment. DS=ES=data segment, DF clear on entry.
; Caller supplies initialization, exclusive mailbox ownership and error policy.
; No DOS calls; packet deadlines require running BIOS timer interrupts.
read_sector:
 mov ax,10
 mov cx,512
 call new_cdb
 mov byte ptr cdb,28h
 mov ax,read_lba+2
 xchg al,ah
 mov word ptr cdb+2,ax
 mov ax,read_lba
 xchg al,ah
 mov word ptr cdb+4,ax
 mov byte ptr cdb+8,1
 call scsi
 ret
; AX=CDB length, CX=expected IN bytes; clear all CDB and CBW reserved bytes.
new_cdb:
IFDEF USB_WRITES
 mov byte ptr wrapper+12,80h ; every new command defaults to IN
ENDIF
 mov byte ptr wrapper+14,al
 mov word ptr wrapper+8,cx
 mov di,offset cdb
 xor ax,ax
 mov cx,8
 rep stosw
 ret
; Up to three attempts; obtain REQUEST SENSE after a valid command-failed CSW.
scsi:
 mov attempts,3
scsi_again:
 call bot
 jnc scsi_done
 cmp result_hi,0fe01h
 je scsi_sense
 stc
 ret
scsi_sense:
 mov si,offset wrapper+8
 mov di,offset saved_command
 mov cx,23
 rep movsb
 mov ax,6
 mov cx,18
 call new_cdb
 mov byte ptr cdb,3
 mov byte ptr cdb+4,18
 call bot
 jc scsi_done
 mov al,data_buf
 and al,7fh
 cmp al,70h
 je fixed_sense
 cmp al,71h
 je fixed_sense
 cmp al,72h
 je descriptor_sense
 cmp al,73h
 je descriptor_sense
 mov result_hi,0ff21h
 stc
 ret
descriptor_sense:
 mov al,data_buf+1
 and al,15
 mov sense_key,al
 mov al,data_buf+2
 mov sense_asc,al
 mov al,data_buf+3
 mov sense_ascq,al
 jmp restore_command
fixed_sense:
 mov al,data_buf+2
 and al,15
 mov sense_key,al
 mov al,data_buf+12
 mov sense_asc,al
 mov al,data_buf+13
 mov sense_ascq,al
restore_command:
 mov si,offset saved_command
 mov di,offset wrapper+8
 mov cx,23
 rep movsb
 dec attempts
 jnz scsi_again
 mov result_hi,0fe01h
 stc
scsi_done: ret

; CBW + data IN + CSW, endpoint toggles persist across commands.
bot:
IFDEF USB_WRITES
 mov bot_active,1
 call read_write_tick
 mov bot_start,ax
 mov bot_high,cx
ENDIF
 mov bot_phase,1
 inc word ptr wrapper+4
 adc word ptr wrapper+6,0
 mov si,offset wrapper
 mov remaining,31
send_cbw:
 xor cx,cx
 mov cl,outmps
 cmp cx,remaining
 jbe out_count
 mov cx,remaining
out_count:
 mov packet_len,cx
 call putbuf
 mov operation,2
 mov al,outep
 mov endpoint,al
 mov al,outmps
 mov mps,al
 mov al,outtoggle
 mov toggle,al
 call bulk_packet
 jc bot_bad
 mov ax,actual
 cmp ax,packet_len
 jne bot_protocol
 xor outtoggle,1
 sub remaining,ax
 jnz send_cbw
IFDEF USB_CBW_WAIT_TICKS
 ; Diagnostic only: two BIOS tick transitions after WRITE CBW ACK.
 ; Depending on tick phase this is about 55-110ms, not a precise 110ms.
 ; Count transitions rather than subtracting to handle midnight rollover.
 cmp byte ptr cdb,2ah
 jne cbw_wait_done
 pusha
 call read_write_tick
 mov bx,ax
 mov dx,2
cbw_wait_tick:
 call read_write_tick
 cmp ax,bx
 je cbw_wait_tick
 mov bx,ax
 dec dx
 jnz cbw_wait_tick
 popa
cbw_wait_done:
ENDIF
IFDEF USB_AB_TEST
 ; Diagnostic hook only: one delay after the complete WRITE CBW.
 call ab_after_cbw
 jc bot_bad
ENDIF
 mov bot_phase,2
IFDEF USB_WRITES
 mov data_received,0
 cmp word ptr wrapper+8,0
 je data_no_transfer
 test byte ptr wrapper+12,80h
 jz send_data
ENDIF
 mov di,offset data_buf
 mov ax,word ptr wrapper+8
 mov remaining,ax
 call receive
 jnc data_complete
 cmp result_hi,001eh
 jne bot_bad
 call clear_in
 jc bot_bad
data_complete:
 mov ax,received
 mov data_received,ax
IFDEF USB_WRITES
data_no_transfer:
ENDIF
 mov csw_retry,1
get_csw:
 mov bot_phase,3
 mov di,offset csw
 mov remaining,13
 call receive
 jnc check_csw
 cmp result_hi,001eh
 jne bot_bad
 dec csw_retry
 js bot_bad
 call clear_in
 jc bot_bad
 jmp get_csw
check_csw:
 cmp received,13
 jne bot_protocol
 cmp word ptr csw,5355h
 jne bot_protocol
 cmp word ptr csw+2,5342h
 jne bot_protocol
 mov ax,word ptr wrapper+4
 cmp word ptr csw+4,ax
 jne bot_protocol
 mov ax,word ptr wrapper+6
 cmp word ptr csw+6,ax
 jne bot_protocol
 cmp word ptr csw+10,0
 jne bot_protocol
 mov ax,word ptr csw+8
 cmp ax,word ptr wrapper+8
 ja bot_protocol
 cmp byte ptr csw+12,1
 je command_failed
 cmp byte ptr csw+12,0
 jne bot_protocol
IFDEF USB_WRITES
 cmp byte ptr cdb,3              ; REQUEST SENSE may return a short response
 je bot_variable_length
 cmp byte ptr cdb,1ah
 je bot_variable_length
 cmp byte ptr cdb,5ah
 jne bot_exact_length
bot_variable_length:
 add ax,data_received
 cmp ax,word ptr wrapper+8
 jne bot_protocol
 jmp bot_success
bot_exact_length:
ENDIF
 test ax,ax
 jnz bot_protocol
 mov ax,data_received
 cmp ax,word ptr wrapper+8
 jne bot_protocol
bot_success:
IFDEF USB_WRITES
 mov bot_active,0
ENDIF
 clc
 ret
command_failed:
 mov result_hi,0fe01h
bot_bad:
IFDEF USB_WRITES
 mov bot_active,0
ENDIF
IFNDEF USB_INIT_RESET_COUNT
IFNDEF USB_INIT_SINGLE_REQUEST
 ; A valid command-failed CSW is followed by REQUEST SENSE, not reset.
 ; Other failures leave BOT uncertain. Re-enumerate, but return the original
 ; error so no caller mistakes recovery for a completed/replayed write.
 cmp result_hi,0fe01h
 je bot_return_bad
 pusha
 push result_hi
 push actual
IFNDEF USB_BIOS
 ; DOS diagnostics show the failed packet, not the recovery GET_MAX_LUN.
 xor ax,ax
 mov al,stage
 push ax
 mov si,offset cmd
 mov cx,8
bot_save_command:
 lodsw
 push ax
 loop bot_save_command
ENDIF
IFDEF USB_READ_RECOVERY
 call diag_first
 inc word ptr diag_recoveries
 mov own_recovery_ok,0
 mov ax,word ptr info+8
 mov own_recovery_from,ax
ENDIF
 call reset_transport
IFDEF USB_READ_RECOVERY
 jc read_recovery_failed
 mov ax,word ptr info+8
 mov own_recovery_to,ax
 mov own_recovery_ok,1
 mov diag_recovery_result,0
 jmp read_recovery_recorded
read_recovery_failed:
 mov ax,result_hi
 mov diag_recovery_result,ax
read_recovery_recorded:
ENDIF
IFNDEF USB_BIOS
 mov si,offset cmd+14
 mov cx,8
bot_restore_command:
 pop word ptr [si]
 sub si,2
 loop bot_restore_command
 pop ax
 mov stage,al
ENDIF
 pop actual
 pop result_hi
 popa
bot_return_bad:
ENDIF
ENDIF
 stc
 ret
bot_protocol:
 mov result_hi,0ff20h
 jmp bot_bad
IFDEF USB_WRITES
; Data OUT retries repeat only the same USB packet/toggle, never WRITE(10).
; A STALL or uncertain completion aborts the command; caller invalidates mount.
send_data:
IFDEF USB_PREFIX_PACKET
 call send_prefix_packet
 jc bot_bad
ENDIF
 mov si,offset data_buf
 mov ax,word ptr wrapper+8
 mov remaining,ax
send_data_next:
 xor cx,cx
 mov cl,outmps
 cmp cx,remaining
 jbe send_data_count
 mov cx,remaining
send_data_count:
 mov packet_len,cx
 call putbuf
 mov operation,2
 mov al,outep
 mov endpoint,al
 mov al,outmps
 mov mps,al
 mov al,outtoggle
 mov toggle,al
 call bulk_packet
 jnc send_data_acked
 cmp result_hi,001eh
 jne bot_bad
 call clear_out
 jc bot_bad
 jmp data_no_transfer
send_data_acked:
 mov ax,actual
 cmp ax,packet_len
 jne bot_protocol
 xor outtoggle,1
 add data_received,ax
 sub remaining,ax
 jnz send_data_next
 jmp data_no_transfer

; Strict synchronous completion: IMMED=0, whole logical unit, no retry.
sync_cache:
 mov ax,10
 xor cx,cx
 call new_cdb
 mov byte ptr wrapper+12,0
 mov byte ptr cdb,35h
 call write_command_once
 ret

write_sector:
 mov ax,10
 mov cx,512
 call new_cdb
 mov byte ptr wrapper+12,0
 mov byte ptr cdb,2ah
 mov ax,read_lba+2
 xchg al,ah
 mov word ptr cdb+2,ax
 mov ax,read_lba
 xchg al,ah
 mov word ptr cdb+4,ax
 mov byte ptr cdb+8,1
 call write_command_once        ; collect sense but NEVER replay WRITE
 ret
ENDIF

IFDEF USB_WRITES
 include usbmsc_write.inc
ENDIF

clear_in:
 xor ax,ax
 mov al,inep
 or al,80h
 call clear_endpoint
 jc clear_done
 mov intoggle,0
clear_done: ret

clear_out:
 xor ax,ax
 mov al,outep
 call clear_endpoint
 jc clear_out_done
 mov outtoggle,0
clear_out_done: ret

; Called only following an endpoint STALL, not as a substitute for BOT reset
; recovery. Confirm halt and clear only this endpoint, then attempt the CSW.
clear_endpoint:
 mov word ptr cmd+10,ax
 mov word ptr cmd+6,0082h
 mov word ptr cmd+8,0
 mov word ptr cmd+12,0
 mov word ptr cmd+4,2
 call control_command
 jc clear_endpoint_done
 cmp actual,2
 jne clear_endpoint_bad
 mov di,offset endpoint_status
 mov cx,2
 call getbuf
 test endpoint_status,1
 jz clear_endpoint_ok
 mov word ptr cmd+6,0102h
 call control_zero
 ret
clear_endpoint_bad:
 mov result_hi,0ff20h
 stc
 ret
clear_endpoint_ok:
 clc
clear_endpoint_done: ret

; Big-endian dword at DS:SI -> DX:AX, SI advances.
be32:
 lodsw
 xchg al,ah
 mov dx,ax
 lodsw
 xchg al,ah
 ret
