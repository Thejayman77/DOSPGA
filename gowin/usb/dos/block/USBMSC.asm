; DOS USB block device; runtime load after enumeration. Default read-only.
; USB_WRITES enables synchronous, readback-verified writes (UWRITE.SYS).
.186
USB_BYTE_PIO equ 1             ; capability-gated; old FPGA uses word loops
IFNDEF DRIVER_BIOS_TEST
USB_BLOCK_BATCH equ 1          ; eight-sector private staging buffer
ENDIF
IFNDEF DRIVER_BIOS_TEST
USB_READ_RECOVERY equ 1
ENDIF
.model tiny
.code
org 0
header:
 dd 0ffffffffh
IFDEF USB_READ_RECOVERY
 dw 04802h                       ; block IOCTL diagnostics
ELSE
 dw 0802h                       ; block, huge sectors, open/close/removable
ENDIF
 dw strategy, interrupt_entry
 db 1,7 dup(0)
strategy:
 mov cs:packet_off,bx
 mov cs:packet_seg,es
 retf
interrupt_entry:
 push ax
 pushf
 cli
 mov cs:caller_ss,ss
 mov cs:caller_sp,sp
 mov ax,cs
 mov ss,ax
 mov sp,offset stack_top
 push ds
 push es
 pusha
 push cs
 pop ds
 cld
IFNDEF DRIVER_BIOS_TEST
 ; Capture before our own media queries dirty the mailbox. No previous
 ; driver/BIOS/legacy client command may be mistaken for our saved toggles.
 mov driver_reuse,0
 mov dx,027eh
 in ax,dx
 and ax,2002h
 cmp ax,2000h
 jne driver_capture_done
 mov driver_reuse,1
driver_capture_done:
ENDIF
 sti                            ; USB deadlines need the BIOS tick
 mov es,packet_seg
 mov bx,packet_off
IFDEF DRIVER_BIOS_TEST
 push ax
 mov al,es:[bx+2]
 add al,'A'
 out 0e9h,al
 pop ax
ENDIF
 ; DEVLOAD 3.25 supplies a complete INIT packet but leaves length zero.
 cmp byte ptr es:[bx+2],0
 jne check_length
 cmp mounted_flag,0
 jne device_command
 cmp byte ptr es:[bx],0
 je initialize
check_length:
 cmp byte ptr es:[bx],13
 jb device_short
 cmp byte ptr es:[bx+1],0
 jne device_unit
 mov al,es:[bx+2]
 cmp al,0
 je initialize
 cmp mounted_flag,1
 jne device_absent
IFDEF USB_READ_RECOVERY
 cmp al,3
 je diagnostic_ioctl
ENDIF
 cmp al,2
 je build_bpb
 cmp al,0dh
 je device_ok
 cmp al,0eh
 je device_ok
 cmp al,0fh
 je device_ok                   ; removable: BUSY clear
IFDEF USB_WRITES
 cmp al,0bh                     ; no deferred output: every write is synchronized
 je device_ok
 cmp al,8
 je prepare_io
 cmp al,9
 je prepare_io
ENDIF
 cmp al,4
 jne dispatch
prepare_io:
 ; Reject a removed/replaced medium before resetting any device.
 call media_ready
 jc device_absent_reload
 ; Re-establish BOT state at a DOS request boundary, never mid-request.
 call prepare_read_transport
 jc device_absent_reload
 call media_ready
 jc device_absent_reload
 mov es,packet_seg
 mov bx,packet_off
dispatch:
 call block_request
 jmp interrupt_done
build_bpb:
 cmp byte ptr es:[bx],22
 jb device_short
 call media_ready
 jnc publish_bpb
 ; Only DOS Build BPB may adopt a new generation. Media Check keeps
 ; returning Changed until this succeeds, so DOS invalidates old buffers.
 call recover_media
 jc device_absent_reload
publish_bpb:
 mov es,packet_seg
 mov bx,packet_off
 mov word ptr es:[bx+18],offset volume_bpb
 mov es:[bx+20],cs
 jmp device_ok
device_command:
 mov ax,8103h
 jmp device_status
device_unit:
 mov ax,8101h
 jmp device_status
device_short:
 mov ax,8105h
 jmp device_status
device_absent_reload:
 mov es,packet_seg
 mov bx,packet_off
device_absent:
IFDEF USB_WRITES
 cmp byte ptr es:[bx+2],8
 je device_absent_count
 cmp byte ptr es:[bx+2],9
 je device_absent_count
ENDIF
 cmp byte ptr es:[bx+2],4
 jne device_absent_status
device_absent_count:
 cmp byte ptr es:[bx],22
 jb device_short
 mov word ptr es:[bx+18],0
device_absent_status:
 mov ax,8102h
 jmp device_status
device_ok:
 mov ax,0100h
device_status:
 mov es:[bx+3],ax
interrupt_done:
 cli
IFNDEF DRIVER_BIOS_TEST
 ; Publish only verified reads, or unchanged-media metadata when we owned
 ; valid transport state on entry. Keep IRQs disabled through far return.
 mov es,packet_seg
 mov bx,packet_off
 cmp word ptr es:[bx+3],0100h
 jne driver_publish_done
 cmp media_invalid,0
 jne driver_publish_done
 cmp byte ptr es:[bx+2],4
 je driver_publish
 cmp driver_reuse,1
 jne driver_publish_done
 cmp byte ptr es:[bx+2],1
 je driver_publish
 cmp byte ptr es:[bx+2],2
 jne driver_publish_done
driver_publish:
 mov dx,027eh
 mov ax,0d105h
 out dx,ax
driver_publish_done:
ENDIF
 popa
 pop es
 pop ds
 mov ss,cs:caller_ss
 mov sp,cs:caller_sp
 popf
 pop ax
 retf
packet_off dw 0
packet_seg dw 0
caller_ss dw 0
caller_sp dw 0
mounted_flag db 0
mounted_generation dw 0
media_invalid db 0
recovery_generation dw 0
driver_reuse db 0
volume_sectors dd 0
volume_start dd 0
volume_bpb db 53 dup(0)
bpb_array dw offset volume_bpb,0
; Once removal/change is seen, ordinary I/O cannot resurrect the mount.
media_ready:
 call probe_media
 jc invalidate_media
 cmp media_invalid,0
 jne media_bad
 cmp ax,mounted_generation
 jne invalidate_media
 clc
 ret
invalidate_media:
 mov media_invalid,1
media_bad:
 stc
 ret
; AX=current generation; CF set when absent or descriptor unavailable.
probe_media:
IFDEF DRIVER_BIOS_TEST
 call bios_probe_media
 ret
ELSE
 push ds
 pop es
 mov word ptr cmd,3
 mov word ptr cmd+4,10
 call submit
 jc media_bad
 cmp actual,10
 jne media_bad
 mov di,offset info
 mov cx,10
 call getbuf
 test byte ptr info,1
 jz media_bad
 mov ax,word ptr info+8
 clc
 ret
ENDIF
; Parse into private workspace, committing the BPB only after a final
; generation check. Failures retain invalid state and never publish geometry.
recover_media:
 mov media_invalid,1
 push ds
 pop es
 call usb_msc_init
 jc media_bad
 mov ax,word ptr info+8
 mov recovery_generation,ax
 call partition_mount
 jc media_bad
 call probe_media
 jc media_bad
 cmp ax,recovery_generation
 jne media_bad
 call install_volume
 mov mounted_generation,ax
 mov media_invalid,0
 clc
 ret
; Preserve AX (generation) while copying validated parser results.
install_volume:
 push ax
 mov ax,total
 mov word ptr volume_sectors,ax
 mov ax,total+2
 mov word ptr volume_sectors+2,ax
 mov ax,part_start
 mov word ptr volume_start,ax
 mov ax,part_start+2
 mov word ptr volume_start+2,ax
 push ds
 pop es
 mov si,offset data_buf+11
 mov di,offset volume_bpb
 mov cx,53
 rep movsb
; Writable builds expose the actual FAT32 FSInfo sector so DOS maintains
; allocation hints; only read-only builds must suppress those metadata writes.
IFNDEF USB_WRITES
 cmp word ptr volume_bpb+11,0
 jne volume_installed
 mov word ptr volume_bpb+37,0ffffh ; keep read-only FSInfo policy
ENDIF
volume_installed:
IFDEF USB_READ_RECOVERY
 ; Retain the complete boot sector, including FAT16/FAT32 volume serial.
 mov si,offset data_buf
 mov di,offset mounted_boot
 mov cx,256
 rep movsw
ENDIF
 pop ax
 ret
; One bounded retry for a failed request-boundary initialization. DOS Retry
; recovered a reported not-ready error on hardware. Recheck generation before
; retrying: never reset a replacement device or continue on changed media.
prepare_read_transport:
IFNDEF DRIVER_BIOS_TEST
 cmp driver_reuse,1
 jne prepare_read_full
 clc
 ret
prepare_read_full:
ENDIF
 call usb_msc_init
 jnc prepare_read_done
 call media_ready
 jc prepare_read_done
 call usb_msc_init
prepare_read_done:
 ret
read_volume_sector:
IFDEF USB_READ_RECOVERY
 mov read_replayed,0
read_attempt:
 mov own_recovery_ok,0
ENDIF
 push ds
 pop es
 mov ax,req_lba
 mov dx,req_lba+2
 add ax,word ptr volume_start
 adc dx,word ptr volume_start+2
 jc media_bad
 mov read_lba,ax
 mov read_lba+2,dx
IFDEF USB_BLOCK_BATCH
 mov cx,req_batch
 shl cx,9
 mov ax,10
 call new_cdb
 mov byte ptr cdb,28h
 mov ax,read_lba+2
 xchg al,ah
 mov word ptr cdb+2,ax
 mov ax,read_lba
 xchg al,ah
 mov word ptr cdb+4,ax
 mov ax,req_batch
 mov byte ptr cdb+8,al
 call scsi
ELSE
 call read_sector
ENDIF
IFDEF USB_READ_RECOVERY
 jc read_try_recover
ELSE
 jc media_bad
ENDIF
 ; Do not copy even the last sector if removal raced its completion.
 call media_ready
IFDEF USB_READ_RECOVERY
 jc read_return
 cmp read_replayed,0
 je read_return
 inc diag_read_recovered
read_return:
ENDIF
 ret
IFDEF USB_READ_RECOVERY
 include read_recovery.inc
ENDIF
sector_buf equ data_buf
include request.inc
IFDEF USB_WRITES
 include write_request.inc
ENDIF
IFDEF DRIVER_BIOS_TEST
 include bios_test_backend.inc
ELSE
 include usbmsc_init.inc
 include usbmsc_scsi.inc
 include usbmsc_packets.inc
ENDIF
include usbmsc_data.inc
 db 1024 dup(0)
stack_top label byte
; Parser and GPT validation workspace remain resident for media recovery.
initialize:
 cmp byte ptr es:[bx],0
 je init_length_ok
 cmp byte ptr es:[bx],23
 jb device_short
init_length_ok:
 call recover_media
 jc init_failed
 mov mounted_flag,1
 mov word ptr bpb_array+2,cs
 mov es,packet_seg
 mov bx,packet_off
 mov byte ptr es:[bx+13],1
 mov word ptr es:[bx+14],offset resident_end
 mov es:[bx+16],cs
 mov word ptr es:[bx+18],offset bpb_array
 mov es:[bx+20],cs
 jmp device_ok
init_failed:
 mov es,packet_seg
 mov bx,packet_off
 mov byte ptr es:[bx+13],0
 mov word ptr es:[bx+14],0
 mov es:[bx+16],cs
 mov ax,810ch
 jmp device_status
include usb_partition.inc
include usb_partition_data.inc
basic_guid db 0a2h,0a0h,0d0h,0ebh,0e5h,0b9h,33h,44h,87h,0c0h,68h,0b6h,0b7h,26h,99h,0c7h
efi_guid db 28h,73h,2ah,0c1h,1fh,0f8h,0d2h,11h,0bah,4bh,0,0a0h,0c9h,3eh,0c9h,3bh
sector_copy db 512 dup(0)
gpt_table db 32768 dup(0)
include usb_crc.inc
resident_end label byte
 db 0 ; discardable sentinel; no recovery code lives after resident_end
end
