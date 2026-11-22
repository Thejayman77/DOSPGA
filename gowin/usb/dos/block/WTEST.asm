; Bounded first-write check: WTEST D creates D:\USBWTEST.BIN exclusively,
; writes 70,013 deterministic bytes, closes, reopens, and verifies every byte.
; Refuses an existing pathname. Leaves the file for independent host hashing.
.186
.model tiny
.code
org 100h
start:
 cld
 push cs
 pop ds
 push cs
 pop es
 mov si,81h
skipspace:
 lodsb
 cmp al,' '
 je skipspace
 and al,0dfh
 cmp al,'D'
 jb usage
 cmp al,'Z'
 ja usage
 mov filename,al
 mov ax,2524h
 mov dx,offset critical
 int 21h
 mov ax,5b00h
 xor cx,cx
 mov dx,offset filename
 int 21h
 jc createfail
 mov handle,ax
 call reset_pattern
write_next:
 call pattern
 mov bx,handle
 mov dx,offset expected
 mov ah,40h
 push cx
 int 21h
 pop cx
 jc fail_close
 cmp ax,cx
 jne fail_close
 dec chunks
 jnz write_next
 mov bx,handle
 mov ah,3eh
 int 21h
 jc fail
 mov ax,3d00h
 mov dx,offset filename
 int 21h
 jc fail
 mov handle,ax
 call reset_pattern
read_next:
 call pattern
 mov bx,handle
 mov dx,offset actual
 mov ah,3fh
 push cx
 int 21h
 pop cx
 jc fail_close
 cmp ax,cx
 jne fail_close
 mov si,offset expected
 mov di,offset actual
 repe cmpsb
 jne fail_close
 dec chunks
 jnz read_next
 mov bx,handle
 mov dx,offset actual
 mov cx,1
 mov ah,3fh
 int 21h
 jc fail_close
 test ax,ax
 jnz fail_close
 mov bx,handle
 mov ah,3eh
 int 21h
 jc fail
 mov dx,offset good
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
reset_pattern:
 mov position,0
 mov chunks,137
 ret
pattern:
 mov cx,512
 cmp chunks,1
 jne pattern_full
 mov cx,381
pattern_full:
 push cx
 mov si,position
 mov di,offset expected
pattern_byte:
 mov dx,si
 mov al,dl
 mov bl,37
 mul bl
 add al,dh
 add al,7
 stosb
 inc si
 loop pattern_byte
 mov position,si
 pop cx
 ret
fail_close:
 mov bx,handle
 mov ah,3eh
 int 21h
fail:
 mov dx,offset bad
 jmp error
createfail:
 mov create_error,ax
 mov dx,offset nocreate
 mov ah,9
 int 21h
 mov dx,offset codes
 mov ah,9
 int 21h
 mov ax,create_error
 call hexword
 mov ax,critical_code
 call hexword
 mov dx,offset newline
 jmp error
usage:
 mov dx,offset help
error:
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
critical:
 mov cs:critical_code,di
 mov al,3
 iret
hexword:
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
 ret
create_error dw 0
critical_code dw 0ffffh
codes db 'DOS error / INT24 error (hex; FFFF means no INT24): $'
newline db 13,10,'$'
filename db 'D:\USBWTEST.BIN',0
handle dw 0
position dw 0
chunks dw 0
good db 'PASS: USBWTEST.BIN, 70013 bytes, close/reopen and exact readback.',13,10,'$'
bad db 'FAIL: write/read/close verification. Keep the file for inspection.',13,10,'$'
nocreate db 'Not created: file already exists or drive is not writable.',13,10,'$'
help db 'Usage: WTEST D  (target mounted USB letter D through Z)',13,10,'$'
expected db 512 dup(0)
actual db 512 dup(0)
end start
