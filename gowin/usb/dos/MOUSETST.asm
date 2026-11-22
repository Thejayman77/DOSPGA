; 80186 DOS INT33 cursor/button integration test. ESC restores prompt.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 xor ax,ax
 int 33h
 cmp ax,0ffffh
 jne missing
 mov dx,offset hello
 mov ah,9
 int 21h
 mov ax,1
 int 33h
again:
 mov ax,3
 int 33h
 cmp bx,last_buttons
 je keyboard
 mov last_buttons,bx
 push bx
 mov ax,2
 int 33h
 mov ah,2
 xor bh,bh
 mov dx,1500h
 int 10h
 pop bx
 mov dx,offset label_buttons
 mov ah,9
 int 21h
 mov ax,bx
 and al,7
 add al,'0'
 mov ah,0eh
 xor bx,bx
 int 10h
 mov ax,1
 int 33h
keyboard:
 mov ah,1
 int 16h
 jz again
 xor ah,ah
 int 16h
 cmp al,27
 jne again
 mov ax,2
 int 33h
 mov ah,2
 xor bh,bh
 mov dx,1700h
 int 10h
 mov dx,offset done
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
missing:
 mov dx,offset no_driver
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
last_buttons dw 0ffffh
hello db 13,10,'DOS mouse test: move the pointer; press left/right/middle buttons.',13,10
 db 'Buttons: left=1, right=2, middle=4 (combined when held).',13,10
 db 'Press ESC to return to DOS.',13,10,'$'
label_buttons db 'Mouse buttons: $'
done db 13,10,'Mouse test ended. Confirm pointer and buttons visually.',13,10,'$'
no_driver db 13,10,'Mouse driver missing. Run CTMOUSE first.',13,10,'$'
end start
