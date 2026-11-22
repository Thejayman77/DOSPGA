; Diagnostic build only: first write failure, BIOS teletype, no DOS re-entry.
; Preserve machine state and all transport fields. No retries or USB operations.
write_stage db 0
write_reported db 0
write_diagnostic:
 pushf
 pusha
 push ds
 push es
 cmp write_reported,0
 jne wd_done
 mov write_reported,1
 mov si,offset wd_head
 call wd_puts
 xor ax,ax
 mov al,write_stage
 call wd_hex
 mov ax,result_hi
 call wd_hex
 xor ax,ax
 mov al,bot_phase
 call wd_hex
 xor ax,ax
 mov al,cdb
 call wd_hex
 mov ax,data_received
 call wd_hex
 mov si,offset wd_sense
 call wd_puts
 xor ax,ax
 mov al,sense_valid
 call wd_hex
 xor ax,ax
 mov al,sense_key
 call wd_hex
 xor ax,ax
 mov al,sense_asc
 call wd_hex
 xor ax,ax
 mov al,sense_ascq
 call wd_hex
 mov si,offset wd_lba
 call wd_puts
 mov ax,req_lba+2
 call wd_hex
 mov ax,req_lba
 call wd_hex
 mov ax,req_done
 call wd_hex
 mov si,offset wd_data
 call wd_puts
 mov si,offset data_buf
 mov cx,16
wd_dump:
 lodsw
 call wd_hex
 loop wd_dump
 mov si,offset wd_nl
 call wd_puts
wd_done:
 pop es
 pop ds
 popa
 popf
 ret
wd_puts:
 lodsb
 test al,al
 jz wd_return
 call wd_char
 jmp wd_puts
wd_return: ret
wd_hex:
 pusha
 mov dx,ax
 mov cx,4
wd_digit:
 rol dx,4
 mov al,dl
 and al,15
 add al,'0'
 cmp al,'9'
 jbe wd_emit
 add al,7
wd_emit:
 call wd_char
 loop wd_digit
 mov al,' '
 call wd_char
 popa
 ret
wd_char:
 pusha
 push ds
 push es
 mov ah,0eh
 mov bx,7
 int 10h
 pop es
 pop ds
 popa
 ret
wd_head db 13,10,'UWRITE stage/status/phase/cdb/bytes: ',0
wd_sense db 13,10,'sense valid/key/ASC/ASCQ: ',0
wd_lba db 13,10,'LBA hi/lo, completed sectors: ',0
wd_data db 13,10,'buffer first 16 words: ',0
wd_nl db 13,10,0
