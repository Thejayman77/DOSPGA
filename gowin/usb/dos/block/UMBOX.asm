; Local mailbox RAM diagnostic. No USB command submission or sector writes.
; Run after reboot BEFORE any USB disk driver. Tests scalar/REP I/O separately.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 push cs
 pop es
 cld
 mov dx,270h
 in ax,dx
 test ax,1
 jnz busy
 mov dx,27ah
 in ax,dx
 cmp ax,1
 jne busy
 mov dx,27ch
 in ax,dx
 cmp ax,512
 jne busy
 mov dx,27eh
 in ax,dx
 test ax,4000h
 jz busy
 mov di,offset expected
 mov cx,512
 xor bx,bx
fill:
 mov ax,bx
 xor al,ah
 xor al,0a7h
 stosb
 inc bx
 loop fill
next_mode:
 mov word ptr test_length,31
next_test_length:
 mov dx,276h
 xor ax,ax
 out dx,ax
 mov dx,278h
 mov si,offset expected
 mov cx,test_length
 test byte ptr mode,1
 jnz byte_out
word_out:
 lodsb
 xor ah,ah
 out dx,ax
 loop word_out
 jmp read_back
byte_out:
 rep outsb
read_back:
 mov dx,276h
 xor ax,ax
 out dx,ax
 mov dx,278h
 mov di,offset actual
 mov cx,test_length
 test byte ptr mode,2
 jnz byte_in
word_in:
 in ax,dx
 stosb
 loop word_in
 jmp compare
byte_in:
 rep insb
compare:
 mov si,offset expected
 mov di,offset actual
 mov cx,test_length
 repe cmpsb
 jne failed
IFDEF USB_CROSS_CRC
 cmp test_length,64
 jne crc_skip
 call check_usb_crc
crc_skip:
ENDIF
 cmp test_length,31
 jne next_size
 mov test_length,64
 jmp next_test_length
next_size:
 cmp test_length,64
 jne mode_done
 mov test_length,512
 jmp next_test_length
mode_done:
 inc mode
 cmp mode,4
 jb next_mode
 mov dx,offset pass_msg
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
busy:
 mov dx,offset busy_msg
 mov ah,9
 int 21h
 mov ax,4c02h
 int 21h
failed:
 dec si
 dec di
 mov dx,offset fail_msg
 mov ah,9
 int 21h
 xor ax,ax
 mov al,mode
 call hexword
 mov ax,test_length
 call hexword
 mov ax,si
 sub ax,offset expected
 call hexword
 xor ax,ax
 mov al,[si]
 call hexword
 xor ax,ax
 mov al,[di]
 call hexword
 mov ax,4c01h
 int 21h
hexword:
 pusha
 mov bx,ax
 mov cx,4
hex_digit:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe hex_emit
 add dl,7
hex_emit:
 mov ah,2
 int 21h
 loop hex_digit
 mov dl,' '
 mov ah,2
 int 21h
 popa
 ret
IFDEF USB_CROSS_CRC
check_usb_crc:
 mov si,offset expected
 mov bx,0ffffh
 mov bp,64
crc_next:
 lodsb
 xor bh,al
 mov cx,8
crc_bit:
 shl bx,1
 jnc crc_no_xor
 xor bx,1021h
crc_no_xor:
 loop crc_bit
 dec bp
 jnz crc_next
 mov expected_crc,bx
 mov dx,260h
 mov ax,3
 out dx,ax
 add dx,2
 xor ax,ax
 out dx,ax
 add dx,2
 mov ax,64
 out dx,ax
 add dx,2
 mov ax,4352h
 out dx,ax
 add dx,2
 xor ax,ax
 mov cx,4
crc_stage:
 out dx,ax
 add dx,2
 loop crc_stage
 mov ax,1
 out dx,ax
 mov cx,0ffffh
crc_wait:
 in ax,dx
 test ax,1
 jnz crc_wait_next
 test ax,2
 jnz crc_complete
crc_wait_next:
 loop crc_wait
 jmp busy
crc_complete:
 mov dx,274h
 in ax,dx
 test ax,ax
 jnz busy
 mov dx,272h
 in ax,dx
 cmp ax,expected_crc
 jne crc_failed
 ret
crc_failed:
 push ax
 mov dx,offset crc_msg
 mov ah,9
 int 21h
 mov ax,expected_crc
 call hexword
 pop ax
 call hexword
 mov ax,4c01h
 int 21h
expected_crc dw 0
crc_msg db 'FAIL USB-side CRC expected/actual: $'
pass_msg db 'PASS: CPU mailbox RAM and USB-side CRC, all four I/O modes. No bus packets.',13,10,'$'
ELSE
pass_msg db 'PASS: mailbox RAM, 12 scalar/REP tests. No USB commands or sector writes.',13,10,'$'
ENDIF
busy_msg db 'STOP: mailbox busy or unsupported. Reboot; run before USB drivers.',13,10,'$'
fail_msg db 'FAIL mode/test_length/offset/expected/actual (hex): $'
mode db 0
test_length dw 0
expected db 512 dup(0)
actual db 512 dup(0)
end start
