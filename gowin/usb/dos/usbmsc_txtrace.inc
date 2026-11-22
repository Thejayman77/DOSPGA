; Guarded diagnostic only. Compare CPU source with actual transmitter CRC.
; Query65 reads a retained snapshot; no bus command or payload modification.
tx_expected dw 0
tx_observed dw 0
tx_command dw 4 dup(0)
tx_crc_expected:
 pusha
 cmp operation,2
 jne tx_expected_done
 sub si,packet_len
 mov bp,packet_len
 mov bx,0ffffh
tx_expected_byte:
 lodsb
 xor bl,al
 mov cx,8
tx_expected_bit:
 shr bx,1
 jnc tx_expected_no_xor
 xor bx,0a001h
tx_expected_no_xor:
 loop tx_expected_bit
 dec bp
 jnz tx_expected_byte
 mov tx_expected,bx
tx_expected_done:
 popa
 ret
tx_crc_verify:
 cmp operation,2
 je tx_verify_start
 clc
 ret
tx_verify_start:
 pusha
 push word ptr actual
 push word ptr result_hi
 mov si,offset cmd
 mov di,offset tx_command
 mov cx,4
 rep movsw
 mov word ptr cmd,3
 mov word ptr cmd+2,0
 mov word ptr cmd+4,65
 mov word ptr cmd+6,4352h
 call submit
IFDEF USB_PACKET_LOG
 push ax
 mov ax,result_hi
 mov log_tx_query_status,ax
 pop ax
ENDIF
 mov ax,actual
 mov tx_observed,ax
 ; Preserve submit failure as a diagnostic-query failure, never as a pass.
 jc tx_query_failed
 mov dx,0
 cmp ax,tx_expected
 je tx_restore
 mov dx,0ff41h
 jmp tx_restore
tx_query_failed:
 mov dx,0ff42h
tx_restore:
 mov si,offset tx_command
 mov di,offset cmd
 mov cx,4
 rep movsw
 pop ax
 mov result_hi,ax
 pop ax
 mov actual,ax
 test dx,dx
 jz tx_trace_ok
 mov result_hi,dx
 popa
 stc
 ret
tx_trace_ok:
 popa
 clc
 ret
