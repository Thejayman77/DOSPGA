; Diagnostic only. Fixed RAM log, no DOS calls while recording.
; Each row: phase/op, toggle/endpoint, length, start tick/PIT,
; end tick/PIT, result_hi, actual. Raw PIT count is NOT microseconds.
log_active db 0
log_tx_query_status dw 0ffffh
log_count dw 0
log_dropped dw 0
log_slot dw 0ffffh
log_cbw db 32 dup(0)
log_rows dw 32*9 dup(0)
IFDEF USB_TRANSACTION_TRACE
IFDEF USB_RESPONSE_TRACE
LOG_TRACE_WORDS equ 7
ELSE
LOG_TRACE_WORDS equ 6
ENDIF
LOG_TRACE_ROW_BYTES equ (LOG_TRACE_WORDS+1)*2
log_trace_rows dw 32*(LOG_TRACE_WORDS+1) dup(0)
log_trace_command dw 4 dup(0)
; Called inside log_end's saved flags/registers, after result/timestamps saved.
log_transaction:
 cmp operation,2
 jne log_transaction_done
 mov dx,0270h
 in ax,dx
 test ax,1
 jz log_transaction_idle
 mov ax,log_count
 dec ax
 mov bx,LOG_TRACE_ROW_BYTES
 mul bx
 mov bx,ax
 mov log_trace_rows[bx],0ff43h
 ret
log_transaction_idle:
 mov si,offset cmd
 mov di,offset log_trace_command
 mov cx,4
 rep movsw
 push word ptr actual
 push word ptr result_hi
 mov ax,log_count
 dec ax
 mov bx,LOG_TRACE_ROW_BYTES
 mul bx
 add ax,offset log_trace_rows
 mov di,ax
 mov word ptr [di],0
 add di,2
 mov word ptr cmd,3
 mov word ptr cmd+2,0
 mov word ptr cmd+4,66
 mov word ptr cmd+6,4352h
 mov cx,LOG_TRACE_WORDS
log_transaction_word:
 push cx
 push di
 call submit
 pop di
 pop cx
 jc log_transaction_error
 mov ax,actual
 stosw
 inc word ptr cmd+4
 loop log_transaction_word
 jmp log_transaction_restore
log_transaction_error:
 ; Keep raw query status separately; don't replace the packet result.
 mov ax,log_count
 dec ax
 mov bx,LOG_TRACE_ROW_BYTES
 mul bx
 mov bx,ax
 mov ax,result_hi
 mov log_trace_rows[bx],ax
log_transaction_restore:
 pop ax
 mov result_hi,ax
 pop ax
 mov actual,ax
 mov si,offset log_trace_command
 mov di,offset cmd
 mov cx,4
 rep movsw
log_transaction_done:
 ret
ENDIF
log_probe_status dw 0ffffh
log_probe_length dw 0
log_probe_value dw 0ffffh
log_clock:
 pushf
 cli
 push es
 mov ax,40h
 mov es,ax
 mov bx,es:[6ch]
 xor al,al
 out 43h,al
 in al,40h
 mov ah,al
 in al,40h
 xchg al,ah
 pop es
 popf
 ret
log_begin:
 pushf
 pusha
 mov log_slot,0ffffh
 cmp log_active,1
 jne log_begin_done
 cmp log_count,0
 jne log_allocate
 mov si,offset wrapper
 mov di,offset log_cbw
 mov cx,31
 rep movsb
log_allocate:
 cmp log_count,32
 jb log_room
 cmp log_dropped,0ffffh
 je log_begin_done
 inc log_dropped
 jmp log_begin_done
log_room:
 mov ax,log_count
 mov bx,18
 mul bx
 add ax,offset log_rows
 mov di,ax
 mov log_slot,ax
 inc log_count
 mov al,operation
 mov ah,bot_phase
 stosw
 mov al,endpoint
 mov ah,toggle
 stosw
 mov ax,packet_len
 stosw
 call log_clock
 mov [di],bx
 mov [di+2],ax
log_begin_done:
 popa
 popf
 ret
log_end:
 pushf
 pusha
 mov di,log_slot
 cmp di,0ffffh
 je log_end_done
 call log_clock
 mov [di+10],bx
 mov [di+12],ax
 mov ax,result_hi
 mov [di+14],ax
 mov ax,actual
 mov [di+16],ax
IFDEF USB_TRANSACTION_TRACE
 call log_transaction
ENDIF
log_end_done:
 popa
 popf
 ret
; Query endpoint HALT before reset or printing; never reset/replay WRITE.
; Hub address is inaccessible through the device-bound mailbox API.
log_probe:
 pushf
 pusha
 cmp test_stage,4
 jne log_probe_done
 mov dx,0270h
 in ax,dx
 test ax,1
 jz log_probe_idle
 mov log_probe_status,0ff43h ; still busy: never overwrite an in-flight command
 jmp log_probe_done
log_probe_idle:
 push word ptr result_hi
 push word ptr actual
 mov al,bot_active
 xor ah,ah
 push ax
 mov bot_active,0
 mov word ptr cmd+6,0082h
 mov word ptr cmd+8,0
 xor ax,ax
 mov al,outep
 mov word ptr cmd+10,ax
 mov word ptr cmd+12,0
 mov word ptr cmd+4,2
 call control_command
 mov ax,result_hi
 mov log_probe_status,ax
 mov ax,actual
 mov log_probe_length,ax
 jc log_probe_restore
 cmp ax,2
 jne log_probe_restore
 mov di,offset log_probe_value
 mov cx,2
 call getbuf
log_probe_restore:
 pop ax
 mov bot_active,al
 pop ax
 mov actual,ax
 pop ax
 mov result_hi,ax
log_probe_done:
 popa
 popf
 ret
log_dump:
 pusha
 mov dx,offset log_query_msg
 call puts
 mov ax,log_tx_query_status
 call hexword
 mov dx,offset log_header
 call puts
 mov si,offset log_cbw
 mov cx,31
log_dump_cbw:
 xor ax,ax
 lodsb
 call hexword
 loop log_dump_cbw
 mov dx,offset log_columns
 call puts
 mov si,offset log_rows
 mov bp,log_count
 test bp,bp
 jz log_dump_tail
log_dump_row:
 mov cx,9
log_dump_word:
 lodsw
 call hexword
 loop log_dump_word
 mov dx,offset nl
 call puts
 dec bp
 jnz log_dump_row
log_dump_tail:
IFDEF USB_TRANSACTION_TRACE
 mov dx,offset log_trace_header
 call puts
 mov si,offset log_trace_rows
 mov bp,log_count
 test bp,bp
 jz log_trace_dump_done
log_trace_dump_row:
 mov cx,LOG_TRACE_WORDS+1
log_trace_dump_word:
 lodsw
 call hexword
 loop log_trace_dump_word
 mov dx,offset nl
 call puts
 dec bp
 jnz log_trace_dump_row
log_trace_dump_done:
ENDIF
IFDEF USB_PIN_TRACE
 call pin_dump
ENDIF
 mov dx,offset log_tail
 call puts
 mov ax,log_dropped
 call hexword
 mov ax,log_probe_status
 call hexword
 mov ax,log_probe_length
 call hexword
 mov ax,log_probe_value
 call hexword
 mov dx,offset nl
 call puts
 popa
 ret
log_header db 13,10,'WRITE CBW (31 byte values):',13,10,'$'
log_query_msg db 13,10,'Raw TX query status: $'
log_columns db 13,10,'phase/op toggle/ep len startTick/PIT endTick/PIT status actual',13,10,'$'
log_tail db 'Dropped; endpoint query status/length/value: $'

IFDEF USB_TRANSACTION_TRACE
IFDEF USB_RESPONSE_TRACE
log_trace_header db 'UTMI OUT rows: queryStatus token0 token1 count crc responseFlags sequence rawResponse',13,10,'$'
ELSE
log_trace_header db 'UTMI OUT rows: queryStatus token0 token1 count crc responseFlags sequence',13,10,'$'
ENDIF
ENDIF
