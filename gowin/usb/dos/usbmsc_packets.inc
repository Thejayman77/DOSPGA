; Shared transport fragment. DS=ES=data segment, DF clear on entry.
; Caller supplies initialization, exclusive mailbox ownership and error policy.
; No DOS calls; packet deadlines require running BIOS timer interrupts.
IFDEF USB_BIOS
 USB_BYTE_PIO equ 1
ENDIF
; Receive a data/CSW transfer; short packet terminates it. DS:DI destination.
receive:
 mov received,0
recv_next:
 xor cx,cx
 mov cl,inmps
 cmp cx,remaining
 jbe in_count
 mov cx,remaining
in_count:
 mov packet_len,cx
 mov operation,1
 mov al,inep
 mov endpoint,al
 mov al,inmps
 mov mps,al
 mov al,intoggle
 mov toggle,al
 call bulk_packet
 jc recv_done
 xor intoggle,1
 mov cx,actual
 add received,cx
 sub remaining,cx
 call getbuf
 mov ax,actual
 cmp ax,packet_len
 jb recv_ok
 cmp remaining,0
 jne recv_next
recv_ok: clc
recv_done: ret

; Preserve payload pointer and DATA toggle on NAK/duplicate or transient wire errors.
; CRC/response-timeout retries are bounded independently of the NAK deadline.
bulk_packet:
IFDEF USB_TX_PACE
 ; Diagnostic only: wait two BIOS tick transitions before each OUT packet.
 ; This changes spacing, not payload, toggles, retries, or completion policy.
 cmp operation,2
 jne tx_pace_done
 pusha
 call read_write_tick
 mov bx,ax
 mov di,2
tx_pace_wait:
 call read_write_tick
 cmp ax,bx
 je tx_pace_wait
 mov bx,ax
 dec di
 jnz tx_pace_wait
 popa
tx_pace_done:
ENDIF
IFDEF USB_TX_TRACE
 call tx_crc_expected
ENDIF
IFDEF USB_TX_VERIFY
 cmp tx_verify_failed,0
 je tx_verify_ok
 mov result_hi,0ff40h
 stc
 ret
tx_verify_ok:
ENDIF
 mov packet_errors,0
 push si
 push di
IFDEF USB_WRITES
 call read_write_tick
 mov retry_tick,ax
 mov retry_high,cx
ELSE
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 mov retry_tick,ax
 push ds
 pop es
ENDIF
bulk_retry:
IFDEF USB_WRITES
 call check_bot_deadline
 jc bulk_error
ENDIF
 mov ax,base
 xor bx,bx
 mov bl,operation
 or ax,bx
 mov bl,endpoint
 shl bx,9
 or ax,bx
 xor bx,bx
 mov bl,toggle
 shl bx,13
 or ax,bx
 mov cmd,ax
 xor ax,ax
 mov al,mps
 shr ax,2
 mov cmd+2,ax
 mov ax,packet_len
 mov cmd+4,ax
IFDEF USB_PACKET_LOG
 call log_begin
ENDIF
 call submit
IFDEF USB_PACKET_LOG
 call log_end
ENDIF
 jnc bulk_flags
 cmp result_hi,0019h
IFDEF USB_WRITES
 jne bulk_check_crc
 ; WRITE completion can be silent while media programming is busy. Poll only
 ; the same CSW IN packet until the original BOT deadline; never replay WRITE.
 cmp bot_active,1
 jne bulk_wire_error
 cmp bot_phase,3
 jne bulk_wire_error
 cmp operation,1
 jne bulk_wire_error
 cmp byte ptr cdb,2ah
 jne bulk_wire_error
 jmp bulk_deadline
bulk_check_crc:
ELSE
 je bulk_wire_error
ENDIF
IFDEF USB_READ_RECOVERY
 cmp result_hi,0014h
 je bulk_wire_error
 cmp result_hi,0015h
 je bulk_wire_error
ENDIF
 cmp result_hi,0012h
 jne bulk_error
bulk_wire_error:
IFDEF USB_READ_RECOVERY
 call diag_packet_error
ENDIF
 inc packet_errors
 cmp packet_errors,3
 ja bulk_error
 jmp bulk_deadline
bulk_flags:
 test word ptr result_hi,0300h
 jz bulk_ok
bulk_deadline:
IFDEF USB_WRITES
 call read_write_tick
 sub ax,retry_tick
 test cx,cx
 jnz bulk_elapsed
 cmp retry_high,18h
 jne bulk_elapsed
 add ax,00b0h                   ; BIOS day wraps at 0018:00B0
bulk_elapsed:
ELSE
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 sub ax,retry_tick
 push ds
 pop es
ENDIF
IFDEF USB_WRITES
 cmp bot_active,1
 jne bulk_short_wait
 cmp bot_phase,3
 jne bulk_short_wait
 cmp ax,547                     ; CSW completion may take up to ~30 seconds
 jmp bulk_wait_checked
bulk_short_wait:
ENDIF
 cmp ax,73
IFDEF USB_WRITES
bulk_wait_checked:
ENDIF
 jb bulk_retry
 mov result_hi,0ff02h
IFDEF USB_READ_RECOVERY
 inc word ptr diag_deadlines
 call diag_first
ENDIF
 stc
 jmp bulk_done
bulk_error:
 stc
 jmp bulk_done
bulk_ok:
IFDEF USB_TX_TRACE
 call tx_crc_verify
 jmp bulk_done
ENDIF
 clc
bulk_done:
 pop di
 pop si
 ret
 ; Reset recovery uses the current device generation, never another device.
 ; Do not submit over an in-flight mailbox operation after a host deadline.
IFDEF USB_INIT_RESET_COUNT
USB_DIAGNOSTIC_RESET equ 1
ELSE
IFDEF USB_INIT_SINGLE_REQUEST
USB_DIAGNOSTIC_RESET equ 1
ENDIF
ENDIF
reset_transport:
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz reset_busy
IFDEF USB_WRITES
 mov bot_active,0
ENDIF
IFDEF USB_DIAGNOSTIC_RESET
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz reset_busy
 mov word ptr cmd+8,0
 mov word ptr cmd+12,0
 mov word ptr cmd+6,0ff21h
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 call control_zero
 jc reset_done
 mov word ptr cmd+6,0102h
 mov al,inep
 or al,80h
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc reset_done
 mov al,outep
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc reset_done
 mov intoggle,0
 mov outtoggle,0
 clc
ELSE
 ; Port reset changes generation; never send BOT RESET or replay a write.
 mov ax,word ptr info+8
 mov msc_recovery_generation,ax
 mov word ptr cmd+14,ax
 mov word ptr cmd,3
 mov word ptr cmd+2,0
 mov word ptr cmd+4,77
 mov word ptr cmd+6,4352h
 call submit
 jc reset_done
 call msc_recovery_tick
 mov msc_recovery_start,ax
msc_recovery_wait:
 call msc_recovery_tick
 sub ax,msc_recovery_start
 cmp ax,91
 jae msc_recovery_timeout
 mov word ptr cmd,3
 mov word ptr cmd+2,0
 mov word ptr cmd+4,10
 call submit
 jc reset_done
 cmp actual,10
 jne msc_recovery_timeout
 mov di,offset info
 mov cx,10
 call getbuf
 test byte ptr info,1
 jz msc_recovery_wait
 mov ax,word ptr info+8
 cmp ax,msc_recovery_generation
 je msc_recovery_wait
 call usb_msc_init
 ret
msc_recovery_timeout:
 mov result_hi,0ff51h
 stc
 ret
msc_recovery_tick:
 push es
 mov ax,40h
 mov es,ax
 mov ax,es:[6ch]
 pop es
 ret
ENDIF
reset_done:
 ret
reset_busy:
 stc
 ret
control_zero:
 mov word ptr cmd+4,0
control_command:
 mov ax,base
 mov cmd,ax
 xor ax,ax
 mov al,ctlmps
 shr ax,2
 mov cmd+2,ax
 call submit
 ret

; Submit all eight staging words. CF on error/timeout. Status flags retained.
submit:
 mov actual,0
 mov result_hi,0
 push si
 mov si,offset cmd
 mov dx,0260h
 mov cx,8
stage_words:
 lodsw
 out dx,ax
 add dx,2
 loop stage_words
 mov ax,1
 out dx,ax
IFDEF USB_WRITES
 call read_write_tick
 mov bx,ax
 mov submit_high,cx
ELSE
 mov ax,0040h
 mov es,ax
 mov bx,es:[006ch]
ENDIF
wait_command:
 in ax,dx
 test ax,1
 jnz waiting
 test ax,2
 jnz complete
waiting:
IFDEF USB_WRITES
 call check_bot_deadline
 jc submit_done
ENDIF
IFDEF USB_WRITES
 call read_write_tick
 sub ax,bx
 test cx,cx
 jnz submit_elapsed
 cmp submit_high,18h
 jne submit_elapsed
 add ax,00b0h
submit_elapsed:
ELSE
 mov ax,es:[006ch]
 sub ax,bx
ENDIF
 cmp ax,37
 jb wait_command
 mov result_hi,0ff01h
 stc
 jmp submit_done
complete:
IFDEF USB_WRITES
 call check_bot_deadline
 jc submit_done
ENDIF
 mov dx,0272h
 in ax,dx
 mov actual,ax
 add dx,2
 in ax,dx
 mov result_hi,ax
 test al,al
 jnz submit_bad
 clc
 jmp submit_done
submit_bad: stc
submit_done:
 push ds
 pop es
 pop si
 ret
; Copy CX bytes, mailbox offset zero. SI/DI advance, other registers clobbered.
putbuf:
IFDEF USB_TX_VERIFY
 push cx
 push si
 call putbuf_impl
 pop bx
 pop cx
 push si
 push di
 mov si,bx
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
verify_out_byte:
 in ax,dx
 cmp al,[si]
 je verify_out_next
 mov tx_verify_failed,1
verify_out_next:
 inc si
 loop verify_out_byte
 pop di
 pop si
 ret
putbuf_impl:
ENDIF
IFDEF USB_BYTE_PIO
 mov dx,027eh
 in ax,dx
 test ax,4000h
 jz put_legacy
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
 rep outsb
 ret
put_legacy:
ENDIF
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
putbyte:
 lodsb
 xor ah,ah
 out dx,ax
 loop putbyte
 ret
getbuf:
 jcxz get_done
IFDEF USB_BYTE_PIO
 mov dx,027eh
 in ax,dx
 test ax,4000h
 jz get_legacy
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
 rep insb
 ret
get_legacy:
ENDIF
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
getbyte:
 in ax,dx
 stosb
 loop getbyte
get_done: ret

IFDEF USB_TX_VERIFY
tx_verify_failed db 0
ENDIF

IFDEF USB_TX_TRACE
 include usbmsc_txtrace.inc
ENDIF
