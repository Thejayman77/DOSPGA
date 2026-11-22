; Bounded DSP detection test. 80186, no keyboard, no audio/DMA reconfiguration.
; Read major/minor, check status drains, reset halfway through a second query.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 call reset_dsp
 jc failed
 call get_version
 jc failed
 mov al,0E1h
 call write_dsp
 jc failed
 call read_dsp
 jc failed
 cmp al,2
 jne failed
 call reset_dsp                 ; pending minor must not survive reset
 jc failed
 call get_version
 jc failed
 mov dx,offset msg_pass
 mov ah,9
 int 21h
 mov ax,4C00h
 int 21h
failed:
 mov dx,offset msg_fail
 mov ah,9
 int 21h
 mov ax,4C01h
 int 21h
get_version:
 mov al,0E1h
 call write_dsp
 jc gv_ret
 call read_dsp
 jc gv_ret
 cmp al,2
 jne gv_bad
 call read_dsp
 jc gv_ret
 cmp al,0
 jne gv_bad
 mov dx,22Eh
 in al,dx
 test al,80h
 jnz gv_bad
 clc
gv_ret:
 ret
gv_bad:
 stc
 ret
reset_dsp:
 mov dx,226h
 mov al,1
 out dx,al
 mov cx,1000
reset_delay:
 loop reset_delay
 xor al,al
 out dx,al
 call read_dsp
 jc reset_ret
 cmp al,0AAh
 jne reset_bad
 clc
reset_ret:
 ret
reset_bad:
 stc
 ret
write_dsp:
 push ax
 mov dx,22Ch
 mov cx,65535
write_wait:
 in al,dx
 test al,80h
 jz write_ready
 loop write_wait
 pop ax
 stc
 ret
write_ready:
 pop ax
 out dx,al
 clc
 ret
read_dsp:
 mov dx,22Eh
 mov cx,65535
read_wait:
 in al,dx
 test al,80h
 jnz read_ready
 loop read_wait
 stc
 ret
read_ready:
 mov dx,22Ah
 in al,dx
 clc
 ret
msg_pass db 'DSP detection PASS: version 2.00, response order and reset checked.',13,10,'$'
msg_fail db 'DSP detection FAIL: timeout, version or response status.',13,10,'$'
end start
