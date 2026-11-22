; Read-only BIOS USB benchmark. Boot USB first, exit installer to DOS, UBENCH.
; Reads the same first128KiB with 1/8/32 sectors per INT13 request.
; Timer reports BIOS ticks (~18.2/s); checksum must agree across all passes.
bits 16
cpu 186
org 100h
start:
 cld
 push cs
 pop ds
 mov dx,title
 call puts
 mov bx,55aah
 mov ax,4100h
 mov dl,81h
 int 13h
 jc unavailable
 cmp bx,0aa55h
 jne unavailable
 mov word [params],26
 mov si,params
 mov ah,48h
 mov dl,81h
 int 13h
 jc unavailable
 test word [params+2],4
 jz unavailable
 cmp word [params+24],512
 jne unavailable
 mov ax,ds
 mov [dap+6],ax
 mov byte [pass],0
next_pass:
 xor bx,bx
 mov bl,[pass]
 mov al,[sizes+bx]
 xor ah,ah
 mov [batch],ax
 call number
 mov dx,label
 call puts
 mov word [dap+8],0
 mov word [left],256
 mov word [checksum],0
 call ticks
 mov [started],ax
read_next:
 mov ax,[batch]
 mov [dap+2],ax
 mov si,dap
 mov ah,42h
 mov dl,81h
 int 13h
 jc failed
 mov ax,[batch]
 cmp [dap+2],ax
 jne failed
 mov cx,ax
 shl cx,8
 mov si,buffer
 xor bx,bx
sum:
 lodsw
 add bx,ax
 loop sum
 add [checksum],bx
 mov ax,[batch]
 add [dap+8],ax
 sub [left],ax
 jnz read_next
 call ticks
 sub ax,[started]
 call number
 mov dx,check_label
 call puts
 mov ax,[checksum]
 call number
 mov dx,newline
 call puts
 cmp byte [pass],0
 jne compare
 mov ax,[checksum]
 mov [expected],ax
compare:
 mov ax,[checksum]
 cmp ax,[expected]
 jne mismatch
 inc byte [pass]
 cmp byte [pass],3
 jb next_pass
 mov dx,done
 call puts
 mov ax,4c00h
 int 21h
unavailable:
 mov dx,missing
 jmp error
failed:
 mov dx,read_error
 jmp error
mismatch:
 mov dx,bad_sum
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
title db 'USB BIOS read benchmark: disk81, 128KiB per pass, read-only.',13,10,'Compare ticks (18.2 per second); lower is faster.',13,10,'$'
label db ' sectors/request: ticks=$'
check_label db ' checksum=$'
newline db 13,10,'$'
done db 'PASS: all three checksums match.',13,10,'$'
missing db 'USB BIOS disk81 unavailable. Boot USB with SD present first.',13,10,'$'
read_error db 13,10,'FAIL: BIOS read failed or was incomplete.',13,10,'$'
bad_sum db 'FAIL: checksum mismatch.',13,10,'$'
sizes db 1,8,32
pass db 0
batch dw 0
left dw 0
checksum dw 0
expected dw 0
started dw 0
params times 26 db 0
align 2
dap db 16,0
 dw 0,buffer,0
 dd 0,0
buffer times 16384 db 0
