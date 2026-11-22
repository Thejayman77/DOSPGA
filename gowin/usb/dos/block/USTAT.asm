; USTAT D: read resident USB diagnostics through DOS block IOCTL input.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 mov si,81h
skip_space:
 lodsb
 cmp al,' '
 je skip_space
 and al,0dfh
 cmp al,'D'
 jb usage
 cmp al,'Z'
 ja usage
 sub al,'A'-1
 mov bl,al
 xor bh,bh
 mov dx,offset buffer
 mov cx,46
 mov ax,4404h
 int 21h
 jc failed
 cmp ax,46
 jne failed
 cmp word ptr buffer,5255h
 jne failed
 cmp word ptr buffer+2,3144h
 jne failed
 cmp word ptr buffer+4,46
 jne failed
 mov dx,offset diag_title
 mov ah,9
 int 21h
 mov si,offset labels
 mov di,offset buffer+8
 mov bp,19
next_value:
 lodsw
 mov dx,ax
 mov ah,9
 int 21h
 mov ax,[di]
 call hexword
 mov dx,offset newline
 mov ah,9
 int 21h
 add di,2
 dec bp
 jnz next_value
 mov ax,4c00h
 int 21h
usage:
 mov dx,offset help
 jmp error
failed:
 mov dx,offset bad
error:
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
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
 pop dx
 pop cx
 pop bx
 ret
buffer db 46 dup(0)
labels dw offset l0,offset l1,offset l2,offset l3,offset l4,offset l5
 dw offset l6,offset l7,offset l8,offset l9,offset l10,offset l11
 dw offset l12,offset l18,offset l13,offset l14,offset l15,offset l16,offset l17
l0 db 'CRC errors: $'
l1 db 'Timeout errors: $'
l2 db 'Handshake errors: $'
l3 db 'PID errors: $'
l4 db 'Packet deadlines: $'
l5 db 'Port recoveries: $'
l6 db 'Read retries: $'
l7 db 'Read recoveries passed: $'
l8 db 'Read recovery rejected: $'
l9 db 'First failure valid: $'
l10 db 'First error: $'
l11 db 'First BOT phase: $'
l12 db 'First operation: $'
l13 db 'First absolute LBA low: $'
l14 db 'First absolute LBA high: $'
l15 db 'First device generation: $'
l16 db 'First mounted generation: $'
l17 db 'Last port recovery result: $'
l18 db 'First SCSI command: $'
diag_title db 'USB driver counters (hex, since driver load; counts wrap at 65536)',13,10,'$'
newline db 13,10,'$'
help db 'Usage: USTAT D (mounted USB letter)',13,10,'$'
bad db 'USB diagnostics unavailable: use UREAD.SYS and its assigned letter.',13,10,'$'
end start
