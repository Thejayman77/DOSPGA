; Emulator-only harness, never a loadable DOS driver.
.186
.model tiny
.code
org 100h
 jmp entry
volume_sectors dd 200000
backend_calls dw 0
fail_on dw 0
media_absent db 0
sector_buf db 512 dup(0)
entry:
 call block_request
 hlt
media_ready:
 cmp media_absent,0
 jne media_bad
 clc
 ret
media_bad:
 stc
 ret
read_volume_sector:
 inc backend_calls
 mov ax,backend_calls
 cmp ax,fail_on
 je media_bad
 ; Distinct data per sector and byte, independently checked by Python.
 push ds
 pop es
 mov di,offset sector_buf
 mov ax,req_lba
 xor ax,req_lba+2
 xor si,si
 mov cx,512
fill:
 mov dx,ax
 xor dx,si
 mov [di],dl
 inc si
 inc di
 loop fill
 clc
 ret
include request.inc
end entry
