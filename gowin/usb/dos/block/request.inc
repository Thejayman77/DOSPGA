; DOS block request core, 80186. Backend contract:
;   media_ready: CF clear only for the mounted medium/generation.
;   read_volume_sector: LBA in req_lba, returns sector_buf[512], CF on error.
;   With USB_BLOCK_BATCH, req_batch is 1..8 and the backend verifies the
;   entire batch before returning its contiguous data in sector_buf.
;   Both preserve DS. Neither calls DOS. Caller serializes requests.
; DS = resident segment; ES:BX = request. All registers may be clobbered.
; Initialization/BPB publication belongs to the resident driver's wrapper.
block_request:
 mov req_off,bx
 mov req_seg,es
 cmp byte ptr es:[bx],13
 jb req_bad_length
 cmp byte ptr es:[bx+1],0
 jne req_bad_unit
 mov al,es:[bx+2]
 cmp al,1
 je req_media
 cmp al,4
 je req_read
 cmp al,8
 je req_write
 cmp al,9
 je req_write
 mov ax,8103h
 jmp req_finish
req_media:
 cmp byte ptr es:[bx],15
 jb req_bad_length
 call media_ready
 pushf
 mov es,req_seg
 mov bx,req_off
 mov byte ptr es:[bx+14],1
 popf
 jnc req_success
 mov byte ptr es:[bx+14],0ffh
 jmp req_success
req_write:
IFDEF USB_WRITES
 jmp write_request
ELSE
 cmp byte ptr es:[bx],22
 jb req_bad_length
 mov word ptr es:[bx+18],0
 mov ax,8100h
 jmp req_finish
ENDIF
req_read:
 cmp byte ptr es:[bx],22
 jb req_bad_length
 mov ax,es:[bx+18]
 mov req_left,ax
 mov word ptr es:[bx+18],0
 mov req_done,0
 test ax,ax
 jz req_success
 mov ax,es:[bx+14]
 mov req_buf_off,ax
 mov ax,es:[bx+16]
 mov req_buf_seg,ax
 mov ax,es:[bx+20]
 xor dx,dx
 cmp ax,0ffffh
 jne req_have_lba
 cmp byte ptr es:[bx],30
 jb req_bad_length
 mov ax,es:[bx+26]
 mov dx,es:[bx+28]
req_have_lba:
 mov req_lba,ax
 mov req_lba+2,dx
 ; Check the complete request before issuing any I/O.
 add ax,req_left
 adc dx,0
 jc req_sector_error
 cmp dx,word ptr volume_sectors+2
 ja req_sector_error
 jb req_next
 cmp ax,word ptr volume_sectors
 ja req_sector_error
req_next:
 call media_ready
 jc req_not_ready
IFDEF USB_BLOCK_BATCH
 mov ax,req_left
 cmp ax,8
 jbe req_batch_ready
 mov ax,8
req_batch_ready:
 mov req_batch,ax
 mov req_batch_left,ax
 mov req_copy_offset,0
ENDIF
 call read_volume_sector
 jnc req_sector_ready
 call media_ready
 jc req_not_ready
 jmp req_read_error
req_sector_ready:
 ; Normalize a far pointer before each 512-byte copy. Never wrap DI within
 ; a sector, nor wrap the segment at the 1 MiB real-mode address boundary.
 mov ax,req_buf_off
 mov cl,4
 shr ax,cl
 add ax,req_buf_seg
 jc req_read_error
 cmp ax,0ffe0h
 ja req_read_error
 mov es,ax
 mov di,req_buf_off
 and di,15
 cmp ax,0ffe0h
 jne req_buffer_ok
 test di,di
 jnz req_read_error
req_buffer_ok:
 mov si,offset sector_buf
IFDEF USB_BLOCK_BATCH
 add si,req_copy_offset
ENDIF
 mov cx,256
 cld
 rep movsw
 mov req_buf_off,di
 mov ax,es
 mov req_buf_seg,ax
 inc req_done
 add word ptr req_lba,1
 adc word ptr req_lba+2,0
 dec req_left
 jz req_success
IFDEF USB_BLOCK_BATCH
 add req_copy_offset,512
 dec req_batch_left
 jnz req_sector_ready
ENDIF
 jmp req_next
req_success:
 mov ax,0100h
 jmp req_finish
req_not_ready:
 mov ax,8102h
 jmp req_read_finish
req_sector_error:
 mov ax,8108h
 jmp req_read_finish
req_read_error:
 mov ax,810bh
req_read_finish:
 mov es,req_seg
 mov bx,req_off
 mov dx,req_done
 mov es:[bx+18],dx
 jmp req_finish
req_bad_length:
 mov ax,8105h
 jmp req_finish
req_bad_unit:
 mov ax,8101h
req_finish:
 mov es,req_seg
 mov bx,req_off
 ; For successful reads report precisely the number copied.
 cmp ax,0100h
 jne req_status
 cmp byte ptr es:[bx+2],4
 jne req_status
 mov dx,req_done
 mov es:[bx+18],dx
req_status:
 mov es:[bx+3],ax
 ret
req_off dw 0
req_seg dw 0
req_left dw 0
req_done dw 0
req_buf_off dw 0
req_buf_seg dw 0
req_lba dw 0,0

IFDEF USB_BLOCK_BATCH
req_batch dw 0
req_batch_left dw 0
req_copy_offset dw 0
ENDIF
