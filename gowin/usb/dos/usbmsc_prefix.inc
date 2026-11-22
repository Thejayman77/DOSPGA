; Scratch experiment: one extra DATA packet ahead of the declared512-byte data.
; CBW still declares512. This deliberately tests packet displacement; not a fix.
; Prefix bytes are separate from data_buf and are not counted in data_received.
prefix_bytes db 'PREFIX64'
 db 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
 db 16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
 db 32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47
 db 48,49,50,51,52,53,54,55
send_prefix_packet:
 mov si,offset prefix_bytes
 mov packet_len,64
 mov cx,64
 call putbuf
 mov operation,2
 mov al,outep
 mov endpoint,al
 mov al,outmps
 mov mps,al
 mov al,outtoggle
 mov toggle,al
 call bulk_packet
 jc prefix_done
 cmp actual,64
 jne prefix_bad_length
 xor outtoggle,1
 clc
prefix_done:
 ret
prefix_bad_length:
 mov result_hi,0ff20h
 stc
 ret
