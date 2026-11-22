; Direct-DAC sampled speech diagnostic; no DMA/IRQ compatibility claim.
; Build with -DSAMPLE_COUNT=n; append n unsigned 8-bit PCM bytes to the COM.
; PIT2 polled at ~8 kHz, speaker muted. Interrupts disabled during the short
; clip; BIOS wall clock will lose that duration. Diagnostic only.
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
 mov dx,226h
 mov al,1
 out dx,al
 mov cx,1000
reset_delay:
 loop reset_delay
 xor al,al
 out dx,al
 mov dx,22Eh
 mov cx,65535
wait_reset:
 in al,dx
 test al,80h
 jnz read_reset
 loop wait_reset
 jmp failed
read_reset:
 mov dx,22Ah
 in al,dx
 cmp al,0AAh
 jne failed
 in al,61h
 mov saved61,al
 and al,0FCh
 or al,1
 out 61h,al
 mov al,0B4h                 ; channel 2, lobyte/hibyte, rate generator
 out 43h,al
 mov al,149
 out 42h,al
 xor al,al
 out 42h,al
 mov dx,22Ch
 mov al,0D1h
 out dx,al
 pushf
 cli
 call pit_read
 mov di,ax
 mov si,offset samples
 mov cx,SAMPLE_COUNT
play:
 mov bp,65535
wait_sample:
 dec bp
 jz playback_failed
 call pit_read
 cmp ax,di
 mov di,ax
 jbe wait_sample                    ; down-counter increased: one period elapsed
 mov al,10h
 out dx,al
 lodsb
 out dx,al
 loop play
 xor bp,bp
playback_cleanup:
 mov al,10h
 out dx,al
 mov al,80h
 out dx,al
 mov al,0D3h
 out dx,al
 mov al,saved61
 and al,0FCh
 out 61h,al
 popf
 test bp,bp
 jnz failed
 mov dx,offset done
 mov ah,9
 int 21h
 mov ax,4C00h
 int 21h
playback_failed:
 mov bp,1
 jmp playback_cleanup
failed:
 mov dx,offset error
 mov ah,9
 int 21h
 mov ax,4C01h
 int 21h
pit_read:
 mov al,80h                  ; latch channel 2
 out 43h,al
 in al,42h
 mov bl,al
 in al,42h
 mov ah,al
 mov al,bl
 ret
saved61 db 0
msg_title db 13,10,'SAMPLED AUDIO: direct-DAC speech test',13,10,'$'
done db 13,10,'Speech test finished (DMA/game support is next).',13,10,'$'
error db 'DSP reset or sample timer failed.',13,10,'$'
samples label byte
end start
