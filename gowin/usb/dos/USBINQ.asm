; 80186 USB BOT INQUIRY diagnostic. LUN 0 only; never writes disk sectors.
; One mailbox command per bulk packet, persistent endpoint toggles, bounded
; NAK/duplicate retries. Reset recovery before each invocation makes reruns safe.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 push cs
 pop es
 mov dx,027ah
 in ax,dx
 cmp ax,1
 jne fail
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz fail
 mov byte ptr stage,1
 mov word ptr cmd,3
 mov word ptr cmd+4,10
 call submit
 jc fail
 cmp word ptr actual,10
 jne fail
 mov di,offset info
 mov cx,10
 call getbuf
 test byte ptr info,1
 jz fail
 mov ax,word ptr info+8
 mov word ptr cmd+14,ax
 mov al,info
 shr al,1
 xor ah,ah
 shl ax,2
 mov base,ax
 mov al,info+2
 and al,15
 mov inep,al
 mov al,info+2
 shr al,4
 mov outep,al
 mov al,info+3
 and al,7fh
 mov inmps,al
 mov ax,word ptr info+3
 shr ax,7
 and al,7fh
 mov outmps,al
 mov ax,word ptr info+4
 shr ax,6
 and al,7fh
 mov ctlmps,al
 ; BOT reset, then CLEAR_FEATURE(HALT) IN and OUT, resetting both toggles.
 mov byte ptr stage,2
 mov word ptr cmd+6,0ff21h
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov word ptr cmd+6,0102h
 mov al,inep
 or al,80h
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov al,outep
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov intoggle,0
 mov outtoggle,0
 ; GET_MAX_LUN: STALL means only LUN zero; all other errors abort.
 mov byte ptr stage,3
 mov word ptr cmd+6,0fea1h
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 mov word ptr cmd+4,1
 call control_command
 jc maxlun_error
 cmp word ptr actual,1
 jne fail
 mov di,offset maxlun
 mov cx,1
 call getbuf
 jmp inquiry
maxlun_error:
 cmp word ptr result_hi,001eh
 jne fail
 mov maxlun,0
inquiry:
 mov byte ptr stage,4
 ; Signature USBC, tag 1, 36 data bytes IN, LUN0, six-byte INQUIRY CDB.
 mov si,offset command_wrapper
 mov remaining,31
send_cbw:
 xor cx,cx
 mov cl,outmps
 cmp cx,remaining
 jbe out_count
 mov cx,remaining
out_count:
 mov packet_len,cx
 call putbuf
 mov byte ptr operation,2
 mov al,outep
 mov endpoint,al
 mov al,outmps
 mov mps,al
 mov al,outtoggle
 mov toggle,al
 call bulk_packet
 jc fail
 mov ax,actual
 cmp ax,packet_len
 jne fail
 xor outtoggle,1
 sub remaining,ax
 jnz send_cbw
 mov byte ptr stage,5
 mov di,offset inquiry_data
 mov remaining,36
 call receive
 jc fail
 cmp received,36
 jne fail
 mov byte ptr stage,6
 mov di,offset csw
 mov remaining,13
 call receive
 jc fail
 cmp received,13
 jne fail
 cmp word ptr csw,5355h
 jne fail
 cmp word ptr csw+2,5342h
 jne fail
 cmp word ptr csw+4,1
 jne fail
 cmp word ptr csw+6,0
 jne fail
 cmp word ptr csw+8,0
 jne fail
 cmp word ptr csw+10,0
 jne fail
 cmp byte ptr csw+12,0
 jne fail
 mov dx,offset pass_msg
 call puts
 mov si,offset inquiry_data+8
 mov cx,28
print_id:
 lodsb
 cmp al,32
 jb substitute
 cmp al,126
 jbe printable
substitute: mov al,'.'
printable:
 mov dl,al
 mov ah,2
 int 21h
 loop print_id
 mov dx,offset end_msg
 call puts
 mov ax,4c00h
 int 21h
fail:
 mov dx,offset fail_msg
 call puts
 mov al,stage
 call hexbyte
 mov dx,offset result_msg
 call puts
 mov ax,result_hi
 call hexword
 mov dl,' '
 mov ah,2
 int 21h
 mov ax,actual
 call hexword
 mov dx,offset nl
 call puts
 mov ax,4c01h
 int 21h

; Receive a data/CSW transfer; short packet terminates it. DS:DI destination.
receive:
 mov received,0
recv_next:
 xor cx,cx
 mov cl,inmps
 cmp cx,remaining
 jbe in_count
 mov cx,remaining
in_count:
 mov packet_len,cx
 mov operation,1
 mov al,inep
 mov endpoint,al
 mov al,inmps
 mov mps,al
 mov al,intoggle
 mov toggle,al
 call bulk_packet
 jc recv_done
 xor intoggle,1
 mov cx,actual
 add received,cx
 sub remaining,cx
 call getbuf
 mov ax,actual
 cmp ax,packet_len
 jb recv_ok
 cmp remaining,0
 jne recv_next
recv_ok: clc
recv_done: ret

; Preserve payload pointer and retry the identical packet on NAK/duplicate.
bulk_packet:
 push si
 push di
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 mov retry_tick,ax
 push ds
 pop es
bulk_retry:
 mov ax,base
 xor bx,bx
 mov bl,operation
 or ax,bx
 mov bl,endpoint
 shl bx,9
 or ax,bx
 xor bx,bx
 mov bl,toggle
 shl bx,13
 or ax,bx
 mov cmd,ax
 xor ax,ax
 mov al,mps
 shr ax,2
 mov cmd+2,ax
 mov ax,packet_len
 mov cmd+4,ax
 call submit
 jc bulk_done
 test word ptr result_hi,0300h
 jz bulk_ok
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 sub ax,retry_tick
 push ds
 pop es
 cmp ax,73
 jb bulk_retry
 mov result_hi,0ff02h
 stc
 jmp bulk_done
bulk_ok: clc
bulk_done:
 pop di
 pop si
 ret
control_zero:
 mov word ptr cmd+4,0
control_command:
 mov ax,base
 mov cmd,ax
 xor ax,ax
 mov al,ctlmps
 shr ax,2
 mov cmd+2,ax
 call submit
 ret

; Submit all eight staging words. CF on error/timeout. Status flags retained.
submit:
 mov actual,0
 mov result_hi,0
 push si
 mov si,offset cmd
 mov dx,0260h
 mov cx,8
stage_words:
 lodsw
 out dx,ax
 add dx,2
 loop stage_words
 mov ax,1
 out dx,ax
 mov ax,0040h
 mov es,ax
 mov bx,es:[006ch]
wait_command:
 in ax,dx
 test ax,1
 jnz waiting
 test ax,2
 jnz complete
waiting:
 mov ax,es:[006ch]
 sub ax,bx
 cmp ax,37
 jb wait_command
 mov result_hi,0ff01h
 stc
 jmp submit_done
complete:
 mov dx,0272h
 in ax,dx
 mov actual,ax
 add dx,2
 in ax,dx
 mov result_hi,ax
 test al,al
 jnz submit_bad
 clc
 jmp submit_done
submit_bad: stc
submit_done:
 push ds
 pop es
 pop si
 ret
; Copy CX bytes, mailbox offset zero. SI/DI advance, other registers clobbered.
putbuf:
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
putbyte:
 lodsb
 xor ah,ah
 out dx,ax
 loop putbyte
 ret
getbuf:
 jcxz get_done
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
getbyte:
 in ax,dx
 stosb
 loop getbyte
get_done: ret
puts:
 mov ah,9
 int 21h
 ret
hexword:
 push ax
 mov al,ah
 call hexbyte
 pop ax
hexbyte:
 push ax
 shr al,4
 call nibble
 pop ax
 and al,15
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
cmd dw 8 dup(0)
info db 10 dup(0)
base dw 0
inep db 0
outep db 0
inmps db 0
outmps db 0
ctlmps db 0
intoggle db 0
outtoggle db 0
operation db 0
endpoint db 0
mps db 0
toggle db 0
stage db 0
maxlun db 0
actual dw 0
result_hi dw 0
remaining dw 0
received dw 0
packet_len dw 0
retry_tick dw 0
command_wrapper db 55h,53h,42h,43h,1,0,0,0,36,0,0,0,80h,0,6
 db 12h,0,0,0,36,0,10 dup(0)
inquiry_data db 36 dup(0)
csw db 13 dup(0)
pass_msg db 'USB INQUIRY PASS: $'
end_msg db 13,10,'Read-only identification complete; no sectors written.',13,10,'$'
fail_msg db 'USB INQUIRY FAIL stage $'
result_msg db ' result/length $'
nl db 13,10,'$'
end start
