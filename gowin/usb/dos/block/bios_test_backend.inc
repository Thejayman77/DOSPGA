; QEMU-only ABI test backend. NEVER distribute this build for FPGA use.
; Reads the emulator's second disk through BIOS EDD. Shares the real mount,
; request, stack, BPB and resident/discardable code with the USB driver.
; Tests may replace bios_probe_media with an emulator-only generation source.
bios_probe_media:
 mov ax,1
 clc
 ret
usb_msc_init:
 call bios_probe_media
 jc media_bad
 mov word ptr info+8,ax
 clc
 ret
new_cdb:
 mov di,offset cdb
 xor ax,ax
 mov cx,8
 rep stosw
 ret
scsi:
 cmp byte ptr cdb,25h
 jne media_bad
 ; Fixture has 200000 sectors, 512 bytes each (big endian capacity).
 mov word ptr data_buf,0300h
 mov word ptr data_buf+2,3f0dh
 mov word ptr data_buf+4,0
 mov word ptr data_buf+6,0002h
 clc
 ret
IFDEF USB_WRITES
; QEMU disk I/O completes synchronously in this ABI-only backend. Production
; USB builds execute real SCSI SYNCHRONIZE CACHE, tested by the packet model.
write_preflight:
 mov sense_valid,0
write_sync_or_through:
 clc
 ret
write_sector:
 mov ah,43h
 jmp bios_sector_io
ENDIF
read_sector:
 mov ah,42h
bios_sector_io:
 push ax
 mov ax,read_lba
 mov word ptr dap+8,ax
 mov ax,read_lba+2
 mov word ptr dap+10,ax
 mov word ptr dap+6,ds
 mov word ptr dap+2,1
 mov si,offset dap
 pop ax
 xor al,al
 mov dl,81h
 push ds
 push es
 int 13h
 pop es
 pop ds
 ret
be32:
 lodsw
 xchg al,ah
 mov dx,ax
 lodsw
 xchg al,ah
 ret
dap db 10h,0
 dw 1,offset data_buf,0
 dd 0,0
