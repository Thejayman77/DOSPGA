; Real FreeDOS filesystem test, emulator only. Run after DEVLOAD /DD.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 mov word ptr write_packet+8,ds
 mov ax,2524h
 mov dx,offset critical
 int 21h
 mov stage,'1'
 mov ax,3d00h
 mov dx,offset filename
 int 21h
 jc fail
 mov handle,ax
 mov bx,ax
 mov stage,'2'
 mov ah,3fh
 mov cx,1400
 mov dx,offset buffer
 int 21h
 jc fail
 mov stage,'3'
 cmp ax,1300
 jne fail
 mov stage,'7'
 mov bx,handle
 mov ah,3eh
 int 21h
 jc fail
 mov stage,'4'
 mov si,offset buffer
 mov cx,1300
 mov al,11
check:
 cmp [si],al
 jne fail
 add al,37
 inc si
 loop check
IFDEF FILE_WRITE_TEST
 ; DOS may defer a file write until close: either operation must reject it.
 mov stage,'5'
 mov ax,3d02h
 mov dx,offset filename
 int 21h
 jc protected
 mov handle,ax
 mov bx,ax
 mov stage,'6'
 mov ah,40h
 mov cx,1
 mov dx,offset buffer
 int 21h
 jc protected
 mov bx,handle
 mov ah,3eh
 int 21h
 jnc fail
ELSE
 ; Exercise DOS absolute-write protection without leaving a dirty file buffer.
 mov stage,'6'
 mov ax,7305h
 mov dl,4                       ; D: one-based
 mov si,1                       ; absolute write
 mov cx,0ffffh
 mov bx,offset write_packet
 int 21h
 jnc fail
ENDIF
protected:
 mov dx,offset good
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
fail:
 push ax
 mov dx,offset bad
 mov ah,9
 int 21h
 pop bx
 mov cx,4
failhex:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe faildigit
 add dl,7
faildigit:
 mov ah,2
 int 21h
 loop failhex
 mov bx,handle
 mov cx,4
handlehex:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe handledigit
 add dl,7
handledigit:
 mov ah,2
 int 21h
 loop handlehex
 mov ax,4c01h
 int 21h
critical:
 mov al,3
 iret
write_packet dd 0
 dw 1,offset buffer,0
handle dw 0
filename db 'D:\HELLO.BIN',0
good db 'DOS BLOCK PASS: fragmented file read and write protection.',13,10,'$'
bad db 'DOS BLOCK FAIL stage '
stage db '0',13,10,'$'
buffer db 1400 dup(0)
end start
