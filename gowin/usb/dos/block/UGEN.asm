; Read-only USB storage metadata query (mailbox operation 3, no USB packets,
; no sector access). Prints the selected storage device's ready flag, USB
; address, hub slot and connection generation. The generation advances on
; every disconnect/reconnect; use it to check whether a stick swap was seen.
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
 mov dx,offset busy_msg
 call puts
 mov ax,4c01h
 int 21h
query_idle:
 mov word ptr cmd,3
 mov word ptr cmd+4,10
 call submit
 jnc got
 mov dx,offset fail_msg
 call puts
 mov ax,4c02h
 int 21h
got:
 mov di,offset info
 mov cx,10
 call getbuf
 mov dx,offset m_ready
 call puts
 mov al,byte ptr info
 and ax,1
 call hexword
 mov dx,offset m_addr
 call puts
 mov al,byte ptr info
 shr al,1
 xor ah,ah
 call hexword
 mov dx,offset m_slot
 call puts
 mov al,byte ptr info+6
 shr al,5
 xor ah,ah
 call hexword
 mov dx,offset m_gen
 call puts
 mov ax,word ptr info+8
 call hexword
 mov dx,offset newline
 call puts
 mov ax,4c00h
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
 popa
 ret
busy_msg db 'USB mailbox busy; try again.',13,10,'$'
fail_msg db 'Metadata query failed.',13,10,'$'
m_ready db 'USB storage ready=$'
m_addr db '  address=$'
m_slot db '  hub slot=$'
m_gen db '  generation=$'
newline db 13,10,'$'
include usbmsc_init.inc
include usbmsc_scsi.inc
include usbmsc_packets.inc
include usbmsc_data.inc
end start
