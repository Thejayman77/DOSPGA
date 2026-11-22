crc_init:
 mov crc_lo,0ffffh
 mov crc_hi,0ffffh
 ret
crc_bytes:
 mov ax,crc_lo
 mov dx,crc_hi
crc_byte:
 xor al,[si]
 inc si
 mov bx,8
crc_bit:
 shr dx,1
 rcr ax,1
 jnc crc_no_xor
 xor ax,8320h
 xor dx,0edb8h
crc_no_xor:
 dec bx
 jnz crc_bit
 loop crc_byte
 mov crc_lo,ax
 mov crc_hi,dx
 ret
crc_check:
 mov ax,crc_lo
 mov dx,crc_hi
 not ax
 not dx
 cmp ax,expected_crc
 jne crc_bad
 cmp dx,expected_crc+2
 jne crc_bad
 clc
 ret
crc_bad:
 stc
 ret

