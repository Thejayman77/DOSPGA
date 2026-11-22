; Auto-init DMA1: 4 KB ring, 2 KB DSP blocks, live IRQ-driven half refills.
; Append 16384 unsigned 8 kHz samples (speech padded with 80h).
; Three passes = 24 block IRQs, twelve DMA ring wraps, 6.144 seconds.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 cld
 mov dx,offset msg_title
 mov ah,9
 int 21h
 ; Reserve one aligned physical 64 KB page beyond our code/stack segment.
 mov ax,cs
 add ax,200Fh
 jc memory_fail
 and ax,0F000h
 mov ring_seg,ax
 add ax,100h
 jc memory_fail
 cmp ax,word ptr ds:[2]
 ja memory_fail
 mov es,ring_seg
 xor di,di
 mov si,offset samples
 mov cx,4096
 rep movsb
 mov source_off,4096
 mov dx,226h
 mov al,1
 out dx,al
 mov cx,1000
reset_delay: loop reset_delay
 xor al,al
 out dx,al
 mov dx,22Eh
 mov cx,65535
reset_wait:
 in al,dx
 test al,80h
 jnz reset_ready
 loop reset_wait
 jmp reset_fail
reset_ready:
 mov dx,22Ah
 in al,dx
 cmp al,0AAh
 jne reset_fail
 mov ax,350Fh
 int 21h
 mov old_off,bx
 mov old_seg,es
 mov dx,offset handler
 mov ax,250Fh
 int 21h
 in al,21h
 mov old_mask,al
 and al,7Fh
 out 21h,al
 sti
 ; DMA buffer is 4096 bytes; auto-initialize reloads address AND count.
 mov al,5
 out 0Ah,al
 xor al,al
 out 0Ch,al
 out 02h,al
 out 02h,al
 mov ax,ring_seg
 shr ax,12
 out 83h,al
 mov ax,4095
 out 03h,al
 mov al,ah
 out 03h,al
 mov al,59h
 out 0Bh,al
 mov al,1
 out 0Ah,al
 mov dx,22Ch
 mov al,0D1h
 out dx,al
 mov al,40h
 out dx,al
 mov al,131
 out dx,al
 mov al,48h
 out dx,al
 mov ax,2047
 out dx,al
 mov al,ah
 out dx,al
IFDEF FM_MIX
 call fm_init
 mov dx,22Ch
ENDIF
 mov al,1Ch
 out dx,al
 xor ah,ah
 int 1Ah
 mov start_tick,dx
IFDEF FM_MIX
 mov fm_tick,dx
ENDIF
wait_blocks:
IFDEF FM_MIX
 call fm_update
ENDIF
 cmp irq_count,24
 ja bad_state
 je stopped
 xor ah,ah
 int 1Ah
 sub dx,start_tick
 cmp dx,273
 jb wait_blocks
 jmp bad_state
stopped:
 ; Allow four BIOS ticks to expose unintended restart/extra interrupts.
 xor ah,ah
 int 1Ah
 mov start_tick,dx
quiet_wait:
 cmp irq_count,24
 jne bad_state
 xor ah,ah
 int 1Ah
 sub dx,start_tick
 cmp dx,4
 jb quiet_wait
 cmp refill_count,22
 jne bad_state
IFDEF FM_MIX
 cmp fm_changes,8
 jb bad_state
ENDIF
 ; Complete 24 blocks returns the DMA address/count to the ring's start.
 xor al,al
 out 0Ch,al
 in al,02h
 or al,al
 jnz bad_state
 in al,02h
 or al,al
 jnz bad_state
 in al,03h
 cmp al,0FFh
 jne bad_state
 in al,03h
 cmp al,0Fh
 jne bad_state
 in al,08h
 test al,2
 jz bad_state
 test al,20h
 jnz bad_state
 in al,0Fh
 test al,2
 jnz bad_state
 jmp cleanup
bad_state:
 mov failed,1
cleanup:
IFDEF FM_MIX
 call fm_off
ENDIF
 cli
 mov al,5
 out 0Ah,al
 mov dx,226h
 mov al,1
 out dx,al
 mov al,old_mask
 out 21h,al
 push ds
 mov dx,old_off
 mov ax,old_seg
 mov ds,ax
 mov ax,250Fh
 int 21h
 pop ds
 sti
 cmp failed,0
 jne playback_fail
 mov dx,offset success
 mov ah,9
 int 21h
 mov ax,4C00h
 int 21h
memory_fail:
 mov dx,offset no_memory
 jmp error
reset_fail:
 mov dx,offset no_reset
 jmp error
playback_fail:
 mov dx,offset failure
error:
 mov ah,9
 int 21h
 mov ax,4C01h
 int 21h
handler:
 pusha
 push ds
 push es
 push cs
 pop ds
 cld
 mov dx,22Eh
 in al,dx
 inc irq_count
 cmp irq_count,23
 jne not_exit
 ; Finish the currently playing 24th block, then stop without masking DMA.
 mov dx,22Ch
 mov al,0DAh
 out dx,al
 jmp irq_done
not_exit:
 cmp irq_count,23
 ja irq_done
 mov es,ring_seg
 mov di,free_half
 mov si,source_off
 add si,offset samples
 mov cx,2048
 rep movsb
 xor free_half,0800h
 add source_off,2048
 and source_off,3FFFh
 inc refill_count
irq_done:
 mov al,20h
 out 20h,al
 pop es
 pop ds
 popa
 iret
IFDEF FM_MIX
; Foreground FM writes run while IRQ7 refills the DMA buffer. The ISR saves
; all registers and never accesses OPL, so an interrupted register pair is safe.
fm_init:
 pusha
 mov si,offset fm_voice
 mov bp,(fm_voice_end-fm_voice)/2
fm_voice_loop:
 lodsw
 call opl_write
 dec bp
 jnz fm_voice_loop
 call fm_note
 popa
 ret
fm_update:
 pusha
 xor ah,ah
 int 1Ah
 mov bx,dx
 sub dx,fm_tick
 cmp dx,9
 jb fm_update_done
 mov fm_tick,bx
 call fm_off
 add fm_index,2
 cmp fm_index,8
 jb fm_next
 mov fm_index,0
fm_next:
 call fm_note
 inc fm_changes
fm_update_done:
 popa
 ret
fm_note:
 push bx
 mov bx,fm_index
 mov bx,word ptr fm_notes[bx]
 mov ah,bl
 mov al,0A0h
 call opl_write
 mov ah,bh
 or ah,20h
 mov al,0B0h
 call opl_write
 pop bx
 ret
fm_off:
 push ax
 mov ax,00B0h
 call opl_write
 pop ax
 ret
opl_write:
 push ax
 push cx
 push dx
 mov dx,388h
 out dx,al
 mov cx,6
fm_addr_delay:
 in al,dx
 loop fm_addr_delay
 inc dx
 mov al,ah
 out dx,al
 dec dx
 mov cx,35
fm_data_delay:
 in al,dx
 loop fm_data_delay
 pop dx
 pop cx
 pop ax
 ret
fm_tick dw 0
fm_index dw 0
fm_changes dw 0
fm_voice db 20h,21h,23h,21h
 db 40h,20h,43h,18h
 db 60h,0F2h,63h,0F2h
 db 80h,24h,83h,04h
 db 0C0h,0
fm_voice_end label byte
fm_notes dw 1157h,11B0h,1202h,11B0h
ENDIF
ring_seg dw 0
old_off dw 0
old_seg dw 0
old_mask db 0
source_off dw 0
free_half dw 0
irq_count dw 0
refill_count dw 0
start_tick dw 0
failed db 0
IFDEF FM_MIX
msg_title db 13,10,'FM + DMA: melody and streaming speech together',13,10,'$'
success db 'FM + DMA PASS: 24 IRQs, 22 refills, FM updates and clean stop.',13,10,'$'
ELSE
msg_title db 13,10,'AUTO-INIT: continuous speech, live double-buffer refills',13,10,'$'
success db 'Auto-init PASS: 24 IRQs, 22 refills, ring wrap and clean stop.',13,10,'$'
ENDIF
failure db 'Auto-init FAIL: timeout, IRQ/refill count or DMA terminal state.',13,10,'$'
no_memory db 'Auto-init FAIL: insufficient owned DOS memory.',13,10,'$'
no_reset db 'Auto-init FAIL: DSP reset.',13,10,'$'
samples label byte
end start
