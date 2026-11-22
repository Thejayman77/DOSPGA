; Read-only local mailbox capability query. No USB bus packets or sector writes.
.186
USB_WRITES equ 1
.model tiny
.code
org 100h
start:
 cld
 sti
 push cs
 pop ds
 push cs
 pop es
 mov dx,0270h
 in ax,dx
 test ax,1
 jz query_idle
 mov result_hi,0ff43h
 jmp report
query_idle:
 mov word ptr cmd,3
IFDEF USB_RESPONSE_TRACE
 mov cx,7
ELSE
 mov cx,6
ENDIF
 mov word ptr cmd+4,66
 mov word ptr cmd+6,4352h
query_word:
 push cx
 call submit
 pop cx
 pushf
 mov dx,offset message
 call puts
 mov ax,result_hi
 call hexword
 mov ax,actual
 call hexword
 mov dx,offset newline
 call puts
 popf
 jc query_exit
 inc word ptr cmd+4
 loop query_word
 jmp query_exit
report:
 mov dx,offset message
 call puts
 mov ax,result_hi
 call hexword
 mov ax,actual
 call hexword
 mov dx,offset newline
 call puts
query_exit:
 mov ax,4c00h
 cmp result_hi,0
 je query_dos_exit
 inc al
query_dos_exit:
 int 21h
puts:
 mov ah,9
 int 21h
 ret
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
message db 'UTMI word query status/value (no USB packets): $'
newline db 13,10,'$'
include usbmsc_init.inc
include usbmsc_scsi.inc
include usbmsc_packets.inc
include usbmsc_data.inc
end start
