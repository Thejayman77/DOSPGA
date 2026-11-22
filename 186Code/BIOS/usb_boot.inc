; Read-only BIOS USB disk. Shared transport requires DS=ES=F000, DF=0, IF=1.
; Boot legacy LBA0 as a whole BIOS disk, like SD; reject protective GPT MBRs.
usb_wait_message db 'Checking USB boot...',13,10,0
usb_start_message db 'Booting USB.',13,10,0
usb_sd_message db 'USB boot unavailable; booting SD.',13,10,0
assume ds:USB_RAM, es:USB_RAM
usb_boot_init:
        pusha
        push ds
        push es
        push cs
        pop ds
        push cs
        pop es
        xor ax,ax
        mov di,offset usb_workspace
        mov cx,usb_workspace_end-usb_workspace
        cld
        rep stosb
        mov word ptr wrapper,5355h
        mov word ptr wrapper+2,4342h
        mov byte ptr wrapper+12,80h
        mov ub_usb_drive,80h
        pop es
        pop ds
        popa
        ret
usb_boot:
        push ds
        push es
        pusha
        push cs
        pop ds
        push cs
        pop es
        cld
        sti
        mov ub_active,0
        mov ub_usb_drive,80h
        mov ax,40h
        mov es,ax
        mov byte ptr es:[75h],0
        cmp word ptr es:[94h],0
        je ub_no_sd
        inc byte ptr es:[75h]
        inc ub_usb_drive          ; SD stays 80h; USB follows it at 81h
ub_no_sd:
        mov dx,27ah
        in ax,dx
        cmp ax,1
        jne ub_boot_fail
        mov ax,40h
        mov es,ax
        mov ax,es:[6ch]
        mov ub_tick,ax
ub_discover:
        push ds
        pop es
        call usb_msc_init
        jnc ub_capacity
        mov ax,40h
        mov es,ax
        mov ax,es:[6ch]
        sub ax,ub_tick
        cmp ax,91                 ; five seconds, plus bounded in-flight command
        jae ub_boot_fail
        hlt
        jmp ub_discover
ub_capacity:
        mov ax,word ptr info+8
        mov ub_generation,ax
        mov ax,10
        mov cx,8
        call new_cdb
        mov byte ptr cdb,25h
        call scsi
        jc ub_boot_fail
        mov si,offset data_buf
        call be32
        add ax,1
        adc dx,0
        jc ub_boot_fail            ; READ CAPACITY(16) is not supported
        mov word ptr ub_count,ax
        mov word ptr ub_count+2,dx
        call be32
        test dx,dx
        jnz ub_boot_fail
        cmp ax,512
        jne ub_boot_fail
        mov read_lba,0
        mov read_lba+2,0
        call read_sector
        jc ub_boot_fail
        call ub_media
        jc ub_boot_fail
        cmp word ptr data_buf+510,0aa55h
        jne ub_boot_fail
        cmp word ptr data_buf,0    ; reject empty/protective nonbootable LBA0
        je ub_boot_fail
        ; This legacy BIOS cannot boot GPT/UEFI media. A protective MBR can
        ; contain nonzero x86 stub code and55AA even on a data-only volume.
        mov si,offset data_buf+446
        mov cx,4
ub_boot_partition_check:
        cmp byte ptr [si+4],0eeh
        jne ub_boot_partition_next
        cmp word ptr [si+8],1
        jne ub_boot_partition_next
        cmp word ptr [si+10],0
        jne ub_boot_partition_next
        mov ax,[si+12]
        or ax,[si+14]
        jnz ub_boot_fail
ub_boot_partition_next:
        add si,16
        loop ub_boot_partition_check
        xor ax,ax
        mov es,ax
        mov si,offset data_buf
        mov di,7c00h
        mov cx,256
        rep movsw
        mov ub_active,1
        mov ax,40h
        mov es,ax
        mov byte ptr es:[75h],1
        cmp word ptr es:[94h],0    ; HDSize (checked against BIOS definition)
        je ub_boot_ok
        inc byte ptr es:[75h]
ub_boot_ok:
        popa
        pop es
        pop ds
        clc
        ret
ub_boot_fail:
        popa
        pop es
        pop ds
        stc
        ret

; Never silently adopt a replacement disk while an OS has the old one mounted.
ub_media:
        push ds
        pop es
        mov word ptr cmd,3
        mov word ptr cmd+4,10
        call submit
        jc ub_media_bad
        cmp actual,10
        jne ub_media_bad
        mov di,offset info
        mov cx,10
        call getbuf
        test byte ptr info,1
        jz ub_media_bad
        mov ax,word ptr info+8
        cmp ax,ub_generation
        jne ub_media_bad
        clc
        ret
ub_media_bad:
        stc
        ret

; Stack relative to BP: FLAGS +6, AX -6, CX -8, DX -10, BX -12,
; SI -18, DI -20, original DS -2 and ES -4. Return only documented outputs.
usb_int13:
        push bp
        mov bp,sp
        push ds
        push es
        pusha
        push cs
        pop ds
        push cs
        pop es
        cld
        cmp ub_busy,0
        jne ub_reentrant
        mov ub_busy,1
        sti
        mov ub_dap,0
        mov ub_done,0
        mov ub_function,ah
        cmp ah,0
        je ub_reset
        cmp ah,1
        je ub_status
        cmp ah,2
        je ub_chs
        cmp ah,3
        je ub_protect
        cmp ah,8
        je ub_params
        cmp ah,15h
        je ub_type
        cmp ah,41h
        je ub_extensions
        cmp ah,42h
        je ub_extended_read
        cmp ah,43h
        je ub_protect
        cmp ah,48h
        je ub_extended_params
        mov ah,1
        jmp ub_exit
ub_reentrant:
        mov byte ptr ss:[bp-5],0aah
        or word ptr ss:[bp+6],1
        jmp ub_return
ub_status:
        mov ah,ub_error
        jmp ub_exit
ub_protect:
        mov ah,3
        jmp ub_exit
ub_reset:
        call ub_media
        jc ub_not_ready
        call usb_msc_init
        jc ub_not_ready
        call ub_media
        jc ub_not_ready
        jmp ub_success
ub_extensions:
        cmp bx,55aah
        jne ub_bad
        mov word ptr ss:[bp-12],0aa55h
        mov word ptr ss:[bp-8],1
        mov byte ptr ss:[bp-5],30h
        jmp ub_special_success
ub_type:
        mov ax,word ptr ub_count
        mov ss:[bp-10],ax
        mov ax,word ptr ub_count+2
        mov ss:[bp-8],ax
        mov byte ptr ss:[bp-5],3
        jmp ub_special_success
ub_params:
        mov ax,word ptr ub_count
        mov dx,word ptr ub_count+2
        cmp dx,0fbh               ; cap before 32/16 division can overflow
        jae ub_max_geometry
        mov cx,255*63
        div cx
        test ax,ax
        jnz ub_geometry_nonzero
        inc ax
ub_geometry_nonzero:
        cmp ax,1024
        jbe ub_have_geometry
ub_max_geometry:
        mov ax,1024
ub_have_geometry:
        dec ax
        xchg al,ah
        shl al,6
        or al,63
        mov ss:[bp-8],ax
        mov ax,40h
        mov es,ax
        mov al,es:[75h]
        mov ah,254
        mov ss:[bp-10],ax
        mov byte ptr ss:[bp-12],0
        jmp ub_success
ub_extended_params:
        mov es,ss:[bp-2]
        cmp si,0ffe6h
        ja ub_bad
        cmp word ptr es:[si],26
        jb ub_bad
        mov di,si
        mov cx,13
        xor ax,ax
        rep stosw
        mov word ptr es:[si],26
        mov word ptr es:[si+2],4    ; removable, CHS not guaranteed authoritative
        mov ax,word ptr ub_count
        mov es:[si+16],ax
        mov ax,word ptr ub_count+2
        mov es:[si+18],ax
        mov word ptr es:[si+24],512
        jmp ub_success
ub_chs:
        xor ah,ah
        mov ub_left,ax
        mov ax,ss:[bp-12]
        mov ub_buffer_off,ax
        mov ax,ss:[bp-4]
        mov ub_buffer_seg,ax
        mov ax,cx
        and ax,3fh
        jz ub_bad
        cmp dh,255
        jae ub_bad
        call HCStoLBA
        mov read_lba,ax
        mov read_lba+2,dx
        jmp ub_read
ub_extended_read:
        mov es,ss:[bp-2]
        cmp si,0fff0h
        ja ub_bad
        cmp byte ptr es:[si],16
        jb ub_bad
        cmp byte ptr es:[si+1],0
        jne ub_bad
        mov ax,es:[si+12]
        or ax,es:[si+14]
        jnz ub_bad
        mov ax,es:[si+2]
        mov ub_left,ax
        mov ax,es:[si+4]
        mov ub_buffer_off,ax
        mov ax,es:[si+6]
        mov ub_buffer_seg,ax
        mov ax,es:[si+8]
        mov read_lba,ax
        mov ax,es:[si+10]
        mov read_lba+2,ax
        mov ub_dap,1
        mov ub_dap_off,si
        mov ax,es
        mov ub_dap_seg,ax
        mov word ptr es:[si+2],0
ub_read:
        cmp ub_left,1
        jb ub_bad
        cmp ub_left,127
        ja ub_bad
        mov ax,read_lba
        mov dx,read_lba+2
        add ax,ub_left
        adc dx,0
        jc ub_bad_sector
        cmp dx,word ptr ub_count+2
        ja ub_bad_sector
        jb ub_range_ok
        cmp ax,word ptr ub_count
        ja ub_bad_sector
ub_range_ok:
        ; Honor BIOS DMA boundary rules, including real-mode wrap.
        mov ax,ub_left
        shl ax,9
        mov bx,ub_buffer_off
        dec ax
        add ax,bx
        jc ub_boundary
        mov dx,ub_buffer_seg
        shr ax,4
        add ax,dx
        jc ub_boundary
        push ds
        pop es
        ; Inspect BEFORE our metadata query marks the continuity latch dirty.
        ; Old hardware reads zero here and retains conservative per-read reset.
        mov dx,027eh
        in ax,dx
        and ax,8001h             ; ignore optional byte-I/O capability
        cmp ax,8000h
        jne ub_read_reinit
        call ub_media             ; still reject disconnect/replacement
        jc ub_not_ready
        jmp ub_read_next
ub_read_reinit:
        call ub_media
        jc ub_not_ready
        call usb_msc_init          ; first read or another mailbox client/error
        jc ub_not_ready
ub_read_next:
        call ub_media
        jc ub_not_ready
        mov ax,ub_left
        cmp ax,8
        jbe ub_batch_ready
        mov ax,8
ub_batch_ready:
        mov ub_batch,ax
        mov cx,ax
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
        mov ax,ub_batch
        mov byte ptr cdb+8,al
        call scsi
        jc ub_read_error
        call ub_media
        jc ub_not_ready
        mov es,ub_buffer_seg
        mov di,ub_buffer_off
        mov si,offset data_buf
        mov cx,ub_batch
        shl cx,8
        rep movsw
        push ds
        pop es
        mov ax,ub_batch
        add ub_done,ax
        add read_lba,ax
        adc read_lba+2,0
        mov cx,ax
        shl cx,9
        add ub_buffer_off,cx
        sub ub_left,ax
        jnz ub_read_next
        ; Publish continuity only after all data/status/generation checks pass.
        ; Interrupts stay disabled through return; no client can run in between.
        cli
        mov dx,027eh
        mov ax,0b105h
        out dx,ax
        jmp ub_success
ub_boundary:
        mov ah,9
        jmp ub_exit
ub_bad_sector:
ub_read_error:
        mov ah,4
        jmp ub_exit
ub_not_ready:
        mov ah,0aah
        jmp ub_exit
ub_bad:
        mov ah,1
        jmp ub_exit
ub_success:
        xor ah,ah
ub_exit:
        mov ub_error,ah
        mov byte ptr ss:[bp-5],ah
        cmp ub_function,2
        jne ub_no_chs_count
        mov al,byte ptr ub_done
        mov byte ptr ss:[bp-6],al
ub_no_chs_count:
        cmp ub_dap,0
        je ub_no_dap_count
        mov es,ub_dap_seg
        mov di,ub_dap_off
        mov ax,ub_done
        mov es:[di+2],ax
ub_no_dap_count:
        cmp ub_error,0
        je ub_special_success
        or word ptr ss:[bp+6],1
        jmp ub_unlock
ub_special_success:
        mov ub_error,0
        and word ptr ss:[bp+6],0fffeh
ub_unlock:
        cli
        mov ub_busy,0
ub_return:
        popa
        pop es
        pop ds
        pop bp
        iret
include ../../gowin/usb/dos/usbmsc_init.inc
include ../../gowin/usb/dos/usbmsc_scsi.inc
include ../../gowin/usb/dos/usbmsc_packets.inc
assume ds:_TEXT, es:nothing
