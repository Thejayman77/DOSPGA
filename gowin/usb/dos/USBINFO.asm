; 80186 read-only USB storage interface diagnostic. No disk writes/USB tokens.
; Exercises all 512 mailbox bytes, then requests the atomic descriptor snapshot.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 mov dx,027ah
 in ax,dx
 cmp ax,1
 jne missing
 mov dx,027ch
 in ax,dx
 cmp ax,512
 jne missing
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz busy_error
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
 xor bx,bx
 mov cx,512
fill:
 mov ax,bx
 xor al,0a5h
 xor ah,ah
 out dx,ax
 inc bx
 loop fill
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
 xor bx,bx
 mov cx,512
verify:
 in ax,dx
 mov si,bx
 xor si,0a5h
 and si,0ffh
 cmp ax,si
 jne buffer_error
 inc bx
 loop verify
 ; Stage operation 3, zero offset, ten-byte result. All unused bits zero.
 mov dx,0260h
 mov ax,3
 out dx,ax
 add dx,2
 xor ax,ax
 out dx,ax
 add dx,2
 mov ax,10
 out dx,ax
 mov cx,5
 xor ax,ax
clear_command:
 add dx,2
 out dx,ax
 loop clear_command
 mov dx,0270h
 mov ax,1
 out dx,ax
 ; Two seconds, measured by BIOS tick count rather than CPU speed.
 mov ax,0040h
 mov es,ax
 mov bx,es:[006ch]
poll:
 in ax,dx
 test ax,1
 jnz still_waiting
 test ax,2
 jnz completed
still_waiting:
 mov ax,es:[006ch]
 sub ax,bx
 cmp ax,37
 jb poll
 mov dx,offset timeout_msg
 jmp fail
completed:
 mov dx,0274h
 in ax,dx
 test ax,ax
 jnz transfer_error
 mov dx,0272h
 in ax,dx
 cmp ax,10
 jne transfer_error
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
 mov di,offset info
 mov cx,10
read_info:
 in ax,dx
 mov [di],al
 inc di
 loop read_info
 mov dx,offset success_msg
 mov ah,9
 int 21h
 mov si,offset info
 mov cx,10
print_info:
 lodsb
 call hexbyte
 mov dl,' '
 mov ah,2
 int 21h
 loop print_info
 mov dx,offset newline
 mov ah,9
 int 21h
 test byte ptr info,1
 jz not_ready
 mov dx,offset ready_msg
 jmp done
not_ready:
 mov dx,offset offline_msg
done:
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
missing: mov dx,offset missing_msg
 jmp fail
busy_error: mov dx,offset busy_msg
 jmp fail
buffer_error: mov dx,offset buffer_msg
 jmp fail
transfer_error: mov dx,offset transfer_msg
fail:
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
hexbyte:
 push ax
 push cx
 mov cl,4
 shr al,cl
 call nibble
 pop cx
 pop ax
 and al,0fh
nibble:
 cmp al,10
 jb digit
 add al,7
digit:
 add al,'0'
 mov dl,al
 mov ah,2
 int 21h
 ret
info db 10 dup(0)
newline db 13,10,'$'
success_msg db 'USB mailbox PASS: 512 bytes. Descriptor snapshot: $'
ready_msg db 'MSC device ready. No sectors transferred by this test.',13,10,'$'
offline_msg db 'No supported MSC device ready; keyboard/mouse remain active.',13,10,'$'
missing_msg db 'USB storage interface missing or incompatible.',13,10,'$'
busy_msg db 'USB storage interface busy; no changes made.',13,10,'$'
buffer_msg db 'FAIL: sector mailbox readback.',13,10,'$'
timeout_msg db 'FAIL: metadata query timed out.',13,10,'$'
transfer_msg db 'FAIL: metadata query returned an error or wrong length.',13,10,'$'
end start
