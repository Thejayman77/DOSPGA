; Writable builds only. MODE SENSE establishes protection before modifying media.
; Failed WRITE/SYNC receives one REQUEST SENSE, never a replay of the command.
write_preflight:
 mov mode_page,3fh               ; all pages, allocation limited to header
write_mode6_command:
 mov ax,6
 mov cx,4
 call new_cdb
 mov byte ptr cdb,1ah
 mov al,mode_page
 mov byte ptr cdb+2,al
 mov byte ptr cdb+4,4
 call write_command_once
 jnc write_mode6
 call write_mode_fallback
 jc write_check_failed
 cmp mode_page,0
 je write_mode10_start
 mov mode_page,0
 jmp write_mode6_command
write_mode10_start:
 mov mode_page,3fh
write_mode10_command:
 mov ax,10
 mov cx,8
 call new_cdb
 mov byte ptr cdb,5ah
 mov al,mode_page
 mov byte ptr cdb+2,al
 mov byte ptr cdb+8,8
 call write_command_once
 jnc write_mode10_header
 call write_mode_fallback
 jc write_check_failed
 cmp mode_page,0
 je write_check_failed
 mov mode_page,0
 jmp write_mode10_command
write_mode10_header:
 cmp data_received,8
 jne write_bad_response
 cmp byte ptr data_buf,0
 jne write_mode10
 cmp byte ptr data_buf+1,6
 jb write_bad_response
write_mode10:
 mov al,data_buf+3
 jmp write_mode_wp
write_mode6:
 cmp data_received,4
 jne write_bad_response
 cmp byte ptr data_buf,3
 jb write_bad_response
 mov al,data_buf+2
write_mode_wp:
 test al,80h
 jz write_check_ok
 mov sense_valid,1
 mov sense_key,7
 mov sense_asc,27h
 mov sense_ascq,0
 stc
 ret
write_bad_response:
 mov result_hi,0ff21h
write_check_failed:
 stc
 ret
write_check_ok:
 clc
 ret

; Only a valid ILLEGAL REQUEST permits a different non-modifying query.
write_mode_fallback:
 cmp sense_valid,1
 jne write_check_failed
 cmp sense_key,5
 jne write_check_failed
 clc
 ret

write_command_once:
 mov sense_valid,0
 call bot
 jnc write_once_done
 cmp result_hi,0fe01h
 jne write_once_failed
 call write_request_sense
 jc write_once_failed
 mov result_hi,0fe01h
write_once_failed:
 stc
write_once_done:
 ret
write_request_sense:
 mov ax,6
 mov cx,18
 call new_cdb
 mov byte ptr cdb,3
 mov byte ptr cdb+4,18
 call bot
 jc write_check_failed
 cmp data_received,8
 jb write_bad_response
 mov al,data_buf
 and al,7fh
 cmp al,70h
 je write_fixed_sense
 cmp al,71h
 je write_fixed_sense
 cmp al,72h
 je write_descriptor_sense
 cmp al,73h
 jne write_bad_response
write_descriptor_sense:
 mov al,data_buf+1
 and al,15
 mov sense_key,al
 mov al,data_buf+2
 mov sense_asc,al
 mov al,data_buf+3
 mov sense_ascq,al
 jmp write_sense_valid
write_fixed_sense:
 cmp data_received,14
 jb write_bad_response
 cmp byte ptr data_buf+7,6
 jb write_bad_response
 mov al,data_buf+2
 and al,15
 mov sense_key,al
 mov al,data_buf+12
 mov sense_asc,al
 mov al,data_buf+13
 mov sense_ascq,al
write_sense_valid:
 mov sense_valid,1
 clc
 ret

; Whole BOT command budget, independent of packet count/retries. BIOS ticks
; must advance (driver enables interrupts). Preserve ES for submit's tick read.
check_bot_deadline:
 cmp bot_active,1
 jne write_check_ok
 call read_write_tick
 sub ax,bot_start
 test cx,cx
 jnz bot_elapsed
 cmp bot_high,18h
 jne bot_elapsed
 add ax,00b0h
bot_elapsed:
 cmp ax,547
 jb write_check_ok
 mov result_hi,0ff03h
 stc
 ret

; AX=low tick word,CX=high word. Atomic snapshot; restore IF and ES exactly.
read_write_tick:
 push es
 pushf
 cli
 mov ax,40h
 mov es,ax
 mov ax,es:[6ch]
 mov cx,es:[6eh]
 popf
 pop es
 ret

; A rejected flush is optional ONLY with a positively validated current
; caching page reporting WCE=0. Re-query each time, never cache this decision.
; Other sense codes and transport errors remain fatal; never replay a WRITE.
write_sync_or_through:
 call sync_cache
 jnc write_cache_ok
 cmp sense_valid,1
 jne write_cache_fail
 cmp sense_key,5
 jne write_cache_fail
 cmp sense_asc,20h
 jne write_cache_fail
 cmp sense_ascq,0
 jne write_cache_fail
 mov ax,6
 mov cx,64
 call new_cdb
 mov byte ptr cdb,1ah
 mov byte ptr cdb+1,8
 mov byte ptr cdb+2,8
 mov byte ptr cdb+4,64
 call write_command_once
 jnc write_cache6_parse
 call write_mode_fallback
 jc write_cache_fail
 mov ax,10
 mov cx,64
 call new_cdb
 mov byte ptr cdb,5ah
 mov byte ptr cdb+1,8
 mov byte ptr cdb+2,8
 mov byte ptr cdb+8,64
 call write_command_once
 jc write_cache_fail
 ; Conservative supported shape: complete 18-byte page, no descriptors.
 cmp data_received,28
 jne write_cache_bad
 cmp word ptr data_buf,1a00h
 jne write_cache_bad
 cmp word ptr data_buf+6,0
 jne write_cache_bad
 test byte ptr data_buf+3,80h
 jnz write_cache_bad
 mov si,offset data_buf+8
 jmp write_cache_page
write_cache6_parse:
 cmp data_received,24
 jne write_cache_bad
 cmp byte ptr data_buf,23
 jne write_cache_bad
 cmp byte ptr data_buf+3,0
 jne write_cache_bad
 test byte ptr data_buf+2,80h
 jnz write_cache_bad
 mov si,offset data_buf+4
write_cache_page:
 mov al,[si]
 and al,7fh                    ; PS allowed, SPF/subpages rejected
 cmp al,8
 jne write_cache_bad
 cmp byte ptr [si+1],18
 jne write_cache_bad
 test byte ptr [si+2],4         ; WCE must be explicitly clear
 jnz write_cache_bad
write_cache_ok:
 clc
 ret
write_cache_bad:
 mov result_hi,0ff21h
write_cache_fail:
 stc
 ret
