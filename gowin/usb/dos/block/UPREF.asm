; Non-writing production USB readiness probe. Run from C: after a fresh boot,
; BEFORE loading any USB disk driver. No WRITE command is called.
.186
USB_WRITES equ 1
USB_PREFLIGHT_PROBE equ 1
USB_BYTE_PIO equ 1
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
 mov dx,offset intro
 call puts
 call usb_msc_init
 jc init_bad
 call write_preflight
 jc mode_bad
 mov dx,offset mode_ok
 call puts
 call sync_cache
 jc sync_bad
 mov dx,offset sync_ok
 call puts
 mov ax,4c00h
 int 21h
init_bad:
 mov dx,offset init_msg
 jmp failed
mode_bad:
 mov dx,offset mode_msg
 jmp failed
sync_bad:
 mov dx,offset sync_msg
 call report_failure
 ; Non-modifying capability queries only. Missing page never means WCE=0.
 mov ax,6
 mov cx,64
 call new_cdb
 mov byte ptr cdb,1ah
 mov byte ptr cdb+1,8
 mov byte ptr cdb+2,8
 mov byte ptr cdb+4,64
 call write_command_once
 jc cache6_bad
 mov dx,offset cache6_ok
 call puts
 call dump_data
 jmp cache10_query
cache6_bad:
 mov dx,offset cache6_msg
 call report_failure
cache10_query:
 mov ax,10
 mov cx,64
 call new_cdb
 mov byte ptr cdb,5ah
 mov byte ptr cdb+1,8
 mov byte ptr cdb+2,8
 mov byte ptr cdb+8,64
 call write_command_once
 jc cache10_bad
 mov dx,offset cache10_ok
 call puts
 call dump_data
 jmp probe_exit
cache10_bad:
 mov dx,offset cache10_msg
 call report_failure
 jmp probe_exit
failed:
 call report_failure
probe_exit:
 mov ax,4c01h
 int 21h
report_failure:
 call puts
 mov ax,result_hi
 call hexword
 mov dx,offset phase_msg
 call puts
 xor ax,ax
 mov al,bot_phase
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
 call dump_data
 ret
dump_data:
 mov dx,offset data_msg
 call puts
 mov ax,data_received
 call hexword
 mov si,offset data_buf
 mov bp,16
probe_dump:
 lodsw
 call hexword
 dec bp
 jnz probe_dump
 mov dx,offset newline
 call puts
 ret
puts:
 mov ah,9
 int 21h
 ret
hexword:
 push ax
 push bx
 push cx
 push dx
 mov bx,ax
 mov cx,4
hex_digit:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe hex_out
 add dl,7
hex_out:
 mov ah,2
 int 21h
 loop hex_digit
 mov dl,' '
 mov ah,2
 int 21h
 pop dx
 pop cx
 pop bx
 pop ax
 ret
intro db 'USB cache probe v2: no sector writes. Run BEFORE a USB driver.',13,10,'$'
mode_ok db 'MODE: protection query passed (write enabled).',13,10,'$'
sync_ok db 'SYNC: synchronous cache command passed. No sector writes issued.',13,10,'$'
init_msg db 'INIT failed: status=$'
mode_msg db 'MODE failed: status=$'
sync_msg db 'SYNC failed: status=$'
phase_msg db ' phase=$'
sense_msg db ' sense(valid/key/ASC/ASCQ)=$'
cache6_ok db 'CACHE6 received (not yet validated): $'
cache10_ok db 'CACHE10 received (not yet validated): $'
cache6_msg db 'CACHE6 failed: status=$'
cache10_msg db 'CACHE10 failed: status=$'
data_msg db ' data_bytes/first32bytes(words)=$'
newline db 13,10,'$'
include usbmsc_init.inc
include usbmsc_scsi.inc
include usbmsc_packets.inc
include usbmsc_data.inc
end start
