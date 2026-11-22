; Opt-in writable build. One sector at a time; no deferred driver cache.
; Success means WRITE(10), flush or validated WCE=0, and byte-for-byte
; READ(10) verification on the mounted generation. No WRITE command retries.
write_request:
IFDEF USB_WRITE_DIAG
 mov write_stage,0
ENDIF
 cmp byte ptr es:[bx],22
 jb req_bad_length
 mov req_done,0
 mov ax,es:[bx+18]
 mov req_left,ax
 mov word ptr es:[bx+18],0
 test ax,ax
 jz write_success
 mov ax,es:[bx+14]
 mov req_buf_off,ax
 mov ax,es:[bx+16]
 mov req_buf_seg,ax
 mov ax,es:[bx+20]
 xor dx,dx
 cmp ax,0ffffh
 jne write_have_lba
 cmp byte ptr es:[bx],30
 jb req_bad_length
 mov ax,es:[bx+26]
 mov dx,es:[bx+28]
write_have_lba:
 mov req_lba,ax
 mov req_lba+2,dx
 add ax,req_left
 adc dx,0
 jc req_sector_error
 cmp dx,word ptr volume_sectors+2
 ja req_sector_error
 jb write_check_buffer
 cmp ax,word ptr volume_sectors
 ja req_sector_error
write_check_buffer:
 ; Validate the entire DOS source range BEFORE issuing a modifying command.
 mov ax,req_buf_seg
 xor dx,dx
 mov cx,4
write_linear:
 shl ax,1
 rcl dx,1
 loop write_linear
 add ax,req_buf_off
 adc dx,0
 mov bx,req_left
 xor cx,cx
 ; sector count * 512, represented by CX:BX
 push dx
 mov dx,9
write_size:
 shl bx,1
 rcl cx,1
 dec dx
 jnz write_size
 pop dx
 add ax,bx
 adc dx,cx
 cmp dx,10h
 ja write_error
 jb write_next
 test ax,ax
 jnz write_error
write_next:
 call media_ready
 jc req_not_ready
IFDEF USB_WRITE_DIAG
 mov write_stage,1
ENDIF
 call write_preflight
 jc write_invalidate
 call media_ready
 jc req_not_ready
 ; Require working flush or validated WCE=0 before modifying media.
IFDEF USB_WRITE_DIAG
 mov write_stage,2
ENDIF
 call write_sync_or_through
 jc write_invalidate
 call media_ready
 jc req_not_ready
 mov ax,req_buf_off
 shr ax,4
 add ax,req_buf_seg
 mov es,ax
 mov si,req_buf_off
 and si,15
 mov di,offset saved_sector
 mov cx,256
write_copy:
 mov ax,es:[si]
 mov [di],ax
 add si,2
 add di,2
 loop write_copy
 mov req_buf_off,si
 mov ax,es
 mov req_buf_seg,ax
 push ds
 pop es
 mov si,offset saved_sector
 mov di,offset data_buf
 mov cx,256
 rep movsw
 mov ax,req_lba
 mov dx,req_lba+2
 add ax,word ptr volume_start
 adc dx,word ptr volume_start+2
 jc write_error
 mov read_lba,ax
 mov read_lba+2,dx
IFDEF USB_WRITE_DIAG
 mov write_stage,3
ENDIF
 call write_sector
 jc write_invalidate
 call media_ready
 jc req_not_ready
IFDEF USB_WRITE_DIAG
 mov write_stage,4
ENDIF
 call write_sync_or_through
 jc write_invalidate
 call media_ready
 jc req_not_ready
IFDEF USB_WRITE_DIAG
 mov write_stage,5
ENDIF
 call read_sector
 jc write_invalidate
 call media_ready
 jc req_not_ready
 push ds
 pop es
 mov si,offset saved_sector
 mov di,offset data_buf
 mov cx,256
IFDEF USB_WRITE_DIAG
 mov write_stage,6
ENDIF
 repe cmpsw
 jne write_invalidate
 inc req_done
 add req_lba,1
 adc req_lba+2,0
 dec req_left
 jnz write_next
write_success:
 mov ax,0100h
 jmp req_read_finish
write_invalidate:
IFDEF USB_WRITE_DIAG
 call write_diagnostic
ENDIF
 ; An uncertain write must not be silently replayed by a later DOS Retry.
 ; Media Check/Build BPB must invalidate DOS buffers before reuse.
 mov media_invalid,1
 cmp sense_valid,1
 jne write_error
 cmp sense_key,7
 jne write_error
 mov ax,8100h                    ; DOS write protected, verified prefix only
 jmp req_read_finish
write_error:
IFDEF USB_WRITE_DIAG
 call write_diagnostic
ENDIF
 mov ax,810ah                    ; DOS write fault, verified prefix only
 jmp req_read_finish

IFDEF USB_WRITE_DIAG
 include write_diagnostic.inc
ENDIF
