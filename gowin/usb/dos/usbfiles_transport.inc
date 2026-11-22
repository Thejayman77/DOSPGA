; Shared protocol from USBSCAN, using 80186 instructions only.
start:
 cld
 push cs
 pop ds
 push cs
 pop es
 call usb_msc_init
 jc fail
 jmp files_main
include usbmsc_init.inc
include usbmsc_scsi.inc
hex32:
 push ax
 mov ax,[si+2]
 call hexword
 mov ax,[si]
 call hexword
 pop ax
 ret
; Plausibility check only: not a FAT type determination or filesystem mount.
fat_bpb:
 cmp word ptr data_buf+510,0aa55h
 jne bpb_bad
 cmp byte ptr data_buf,0e9h
 je jump_ok
 cmp byte ptr data_buf,0ebh
 jne bpb_bad
 cmp byte ptr data_buf+2,90h
 jne bpb_bad
jump_ok:
 cmp word ptr data_buf+11,512
 jne bpb_bad
 mov al,data_buf+13
 test al,al
 jz bpb_bad
 mov ah,al
 dec ah
 test al,ah
 jnz bpb_bad
 cmp word ptr data_buf+14,0
 je bpb_bad
 cmp byte ptr data_buf+16,1
 je bpb_ok
 cmp byte ptr data_buf+16,2
 jne bpb_bad
bpb_ok: clc
 ret
bpb_bad: stc
 ret
include usbmsc_packets.inc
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
include usbmsc_data.inc
