; Read-only DOS file benchmark for a mounted USB drive. FBENCH D
; UTEST.BIN is exactly 128KiB, read eight times per request-size pass.
bits 16
cpu 186
org 100h
cld
push cs
pop ds
mov si,81h
mov cl,[80h]
xor ch,ch
arg_next:
jcxz arg_done
lodsb
dec cx
cmp al,' '
je arg_next
and al,0dfh
cmp al,'A'
jb usage
cmp al,'Z'
ja usage
mov [filename],al
arg_done:
mov dx,title
call puts
; Print the selected drive.
mov dl,[filename]
mov ah,2
int 21h
mov dx,newline
call puts
mov byte [pass],0
next_pass:
xor bx,bx
mov bl,[pass]
shl bx,1
mov ax,[sizes+bx]
mov [batch],ax
call number
mov dx,label
call puts
mov word [checksum],0
mov byte [rounds],8
call ticks
mov [started],ax
open_file:
mov dx,filename
mov ax,3d00h
int 21h
jc failed
mov [handle],ax
mov word [left],256
read_next:
mov bx,[handle]
mov cx,[batch]
mov dx,buffer
mov ah,3fh
int 21h
jc failed
cmp ax,[batch]
jne failed
mov cx,ax
shr cx,1
mov si,buffer
xor bx,bx
sum:
lodsw
add bx,ax
loop sum
add [checksum],bx
mov ax,[batch]
mov cl,9
shr ax,cl
sub [left],ax
jnz read_next
; Exact length check catches a wrong benchmark file.
mov bx,[handle]
mov dx,buffer
mov cx,1
mov ah,3fh
int 21h
jc failed
test ax,ax
jnz failed
mov bx,[handle]
mov ah,3eh
int 21h
jc failed
dec byte [rounds]
jnz open_file
call ticks
sub ax,[started]
call number
mov dx,check_label
call puts
mov ax,[checksum]
call number
mov dx,newline
call puts
cmp word [checksum],28048
jne mismatch
inc byte [pass]
cmp byte [pass],3
jb next_pass
mov dx,done
call puts
mov ax,4c00h
int 21h
usage: mov dx,usage_text
jmp error
failed: mov dx,read_error
jmp error
mismatch: mov dx,bad_sum
error:
call puts
mov ax,4c01h
int 21h
puts:
 mov ah,9
 int 21h
 ret
ticks:
 push es
 mov ax,40h
 mov es,ax
 mov ax,[es:6ch]
 pop es
 ret
number:
 pusha
 mov bx,10
 xor cx,cx
nloop:
 xor dx,dx
 div bx
 push dx
 inc cx
 test ax,ax
 jnz nloop
nprint:
 pop dx
 add dl,'0'
 mov ah,2
 int 21h
 loop nprint
 popa
 ret
title db 'DOS mounted-file read benchmark: 1MiB/pass, read-only. Drive: $'
label db ' bytes/read: ticks=$'
check_label db ' checksum=$'
newline db 13,10,'$'
done db 'PASS: all passes match UTEST.BIN (checksum 28048).',13,10,'$'
usage_text db 'Usage: FBENCH D (choose the mounted USB drive letter)',13,10,'$'
read_error db 13,10,'FAIL: open/read/close or file size; need UTEST.BIN in drive root.',13,10,'$'
bad_sum db 'FAIL: wrong data/checksum.',13,10,'$'
filename db 'D:\UTEST.BIN',0
sizes dw 512,4096,16384
handle dw 0
batch dw 0
left dw 0
checksum dw 0
started dw 0
pass db 0
rounds db 0
buffer times 16384 db 0
