; 8-bit mono single-cycle DMA1/IRQ7 speech diagnostic. No keyboard required.
; Append SAMPLE_COUNT unsigned PCM bytes. Splits at ISA 64 KB boundaries.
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
IFDEF DMA_STRESS
 ; Use only memory already owned by this COM (PSP:2 is its end segment).
 ; Start 256 bytes before a physical 64 KB boundary, beyond the first
 ; 64 KB containing the program and its DOS-provided stack.
 mov ax,cs
 add ax,200Fh
 jc memory_failed
 and ax,0F000h
 mov boundary_seg,ax
 add ax,(SAMPLE_COUNT-256+15)/16
 jc memory_failed
 cmp ax,word ptr ds:[2]
 ja memory_failed
 mov ax,boundary_seg
 sub ax,10h
 mov es,ax
 xor di,di
 mov si,offset samples
 mov cx,SAMPLE_COUNT
 rep movsb
 mov repeats,3
ENDIF
 mov dx,226h
 mov al,1
 out dx,al
 mov cx,1000
rdly: loop rdly
 xor al,al
 out dx,al
 mov dx,22Eh
 mov cx,65535
rwait:
 in al,dx
 test al,80h
 jnz rready
 loop rwait
 jmp reset_failed
rready:
 mov dx,22Ah
 in al,dx
 cmp al,0AAh
 jne reset_failed
 mov ax,350Fh
 int 21h
 mov old_off,bx
 mov ax,es
 mov old_seg,ax
 mov dx,offset handler
 mov ax,250Fh
 int 21h
 in al,21h
 mov old_mask,al
 and al,7Fh
 out 21h,al
 sti
 mov dx,22Ch
 mov al,0D1h
 out dx,al
 mov al,40h
 out dx,al
 mov al,131
 out dx,al
begin_clip:
IFDEF DMA_STRESS
 mov ax,0FF00h
 mov dx,boundary_seg
 shr dx,12
 dec dl
ELSE
 ; Physical address of sample data, DX:AX.
 mov ax,cs
 xor dx,dx
 mov cx,4
shiftaddr:
 shl ax,1
 rcl dx,1
 loop shiftaddr
 add ax,offset samples
 adc dx,0
ENDIF
 mov phys_lo,ax
 mov phys_page,dl
 mov remaining,SAMPLE_COUNT
next_block:
 mov ax,phys_lo
 neg ax                         ; bytes to next 64 KB boundary (0 = full page)
 jnz has_boundary
 mov ax,remaining
has_boundary:
 cmp ax,remaining
 jbe count_ok
 mov ax,remaining
count_ok:
 mov block_count,ax
 mov irq_seen,0
 ; 8237 channel 1: mask, clear byte flipflop, address, page, count, mode.
 mov al,5
 out 0Ah,al
 xor al,al
 out 0Ch,al
 mov ax,phys_lo
 out 02h,al
 mov al,ah
 out 02h,al
 mov al,phys_page
 out 83h,al
 mov ax,block_count
 dec ax
 out 03h,al
 mov al,ah
 out 03h,al
 mov al,49h
 out 0Bh,al
 mov al,1
 out 0Ah,al
 mov dx,22Ch
 mov al,14h
 out dx,al
 mov ax,block_count
 dec ax
 out dx,al
 mov al,ah
 out dx,al
 xor ah,ah
 int 1Ah
 mov start_tick,dx
wait_irq:
 cmp work_count,0FFFFh          ; Saturate: a successful run cannot wrap to zero.
 je work_seen
 inc work_count
work_seen:
 cmp irq_seen,0
 jne block_done
 xor ah,ah
 int 1Ah
 sub dx,start_tick
 cmp dx,182                     ; ten-second bounded timeout
 jb wait_irq
 mov failed,1
 jmp cleanup
block_done:
IFDEF DMA_STRESS
 ; Check actual DMA terminal state, not just that an interrupt arrived.
 cmp irq_seen,1
 jne bad_terminal
 in al,08h
 test al,2
 jz bad_terminal
 in al,0Fh
 test al,2
 jz bad_terminal
 xor al,al
 out 0Ch,al
 in al,02h
 mov bl,al
 in al,02h
 mov bh,al
 mov ax,phys_lo
 add ax,block_count
 cmp ax,bx
 jne bad_terminal
 in al,03h
 cmp al,0FFh
 jne bad_terminal
 in al,03h
 cmp al,0FFh
 jne bad_terminal
 in al,83h
 cmp al,phys_page
 jne bad_terminal
 inc blocks_done
ENDIF
 mov ax,block_count
 sub remaining,ax
 add phys_lo,ax
 adc phys_page,0
 cmp remaining,0
 jne next_block
IFDEF DMA_STRESS
 dec repeats
 jnz begin_clip
 cmp blocks_done,6
 jne bad_terminal
 jmp cleanup
bad_terminal:
 mov failed,1
ENDIF
cleanup:
 cli
 mov al,5
 out 0Ah,al
 mov dx,226h                    ; stop DMA/speaker and clear DSP IRQ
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
 jne dma_failed
 cmp work_count,0
 je dma_failed
 mov dx,offset msg_done
 mov ah,9
 int 21h
 mov ax,4C00h
 int 21h
IFDEF DMA_STRESS
memory_failed:
 mov dx,offset msg_memory
 jmp error
ENDIF
reset_failed:
 mov dx,offset msg_reset
 jmp error
 dma_failed:
 mov dx,offset msg_fail
error:
 mov ah,9
 int 21h
 mov ax,4C01h
 int 21h
handler:
 push ax
 push dx
 mov dx,22Eh
 in al,dx                      ; DSP acknowledge, then PIC EOI
 inc cs:irq_seen
 mov al,20h
 out 20h,al
 pop dx
 pop ax
 iret
old_off dw 0
old_seg dw 0
old_mask db 0
phys_lo dw 0
phys_page db 0
remaining dw 0
block_count dw 0
irq_seen dw 0
start_tick dw 0
work_count dw 0
failed db 0
IFDEF DMA_STRESS
boundary_seg dw 0
repeats dw 0
blocks_done dw 0
msg_memory db 'DMA stress FAIL: insufficient owned DOS memory.',13,10,'$'
msg_title db 13,10,'DMA STRESS: 3 clips, 6 IRQs, physical 64 KB split',13,10,'$'
msg_done db 13,10,'DMA stress PASS: 3 clips, 6 IRQs, address/count/TC checked.',13,10,'$'
ELSE
msg_title db 13,10,'DMA AUDIO: speech through DMA1 + IRQ7',13,10,'$'
msg_done db 13,10,'DMA speech PASS: playback completed by interrupt.',13,10,'$'
ENDIF
msg_reset db 'DMA speech FAIL: DSP reset.',13,10,'$'
msg_fail db 'DMA speech FAIL: interrupt timeout or no foreground work.',13,10,'$'
samples label byte
end start
