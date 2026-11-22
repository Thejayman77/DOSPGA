; 80186 DOS audio bring-up. No keyboard required; returns to DOS.
; Yamaha YM3812 application manual register map (channel 0, operators 0/3).
.186
.model tiny
.code
org 100h
start:
    push cs
    pop ds
    cld
    mov dx,offset msg_pc
    call puts
    in al,61h
    mov saved61,al
    mov al,0B6h
    out 43h,al
    mov ax,2712                 ; PIT approximately 440 Hz
    out 42h,al
    mov al,ah
    out 42h,al
    mov al,saved61
    or al,3
    out 61h,al
    call wait_half
    mov al,saved61
    and al,0FCh
    out 61h,al
    call wait_half
    mov dx,offset msg_opl
    call puts
    ; Clear register bank, then establish one modest-volume FM voice.
    xor bx,bx
clear_opl:
    mov al,bl
    xor ah,ah
    call opl_write
    inc bl
    jnz clear_opl
    mov si,offset voice
    mov bp,(voice_end-voice)/2
voice_loop:
    lodsw
    call opl_write
    dec bp
    jnz voice_loop
    mov si,offset notes
    mov bp,3
note_loop:
    lodsw
    mov bx,ax
    mov ah,al
    mov al,0A0h
    call opl_write
    mov ah,bh
    or ah,20h                  ; key on
    mov al,0B0h
    call opl_write
    call wait_half
    mov ah,bh
    mov al,0B0h                ; key off
    call opl_write
    call wait_half
    dec bp
    jnz note_loop
    mov dx,offset msg_done
    call puts
    mov ax,4C00h
    int 21h
puts:
    mov ah,9
    int 21h
    ret
; Nine BIOS timer ticks (~0.49 s). Difference handles low-word wrap.
wait_half:
    pusha
    xor ah,ah
    int 1Ah
    mov bx,dx
wait_tick:
    xor ah,ah
    int 1Ah
    sub dx,bx
    cmp dx,9
    jb wait_tick
    popa
    ret
; AL register, AH data. Read delays meet traditional AdLib access spacing.
opl_write:
    push ax
    push cx
    push dx
    mov dx,388h
    out dx,al
    mov cx,6
opl_addr_delay:
    in al,dx
    loop opl_addr_delay
    inc dx
    mov al,ah
    out dx,al
    dec dx
    mov cx,35
opl_data_delay:
    in al,dx
    loop opl_data_delay
    pop dx
    pop cx
    pop ax
    ret
saved61 db 0
voice db 20h,21h,23h,21h       ; sustain, multiplier 1
      db 40h,20h,43h,08h       ; modulator/carrier attenuation
      db 60h,0F2h,63h,0F2h     ; attack/decay
      db 80h,24h,83h,04h       ; sustain/release
      db 0C0h,0                ; FM, no feedback
voice_end label byte
notes dw 1157h,11B0h,1202h    ; C/E/G, block 4
msg_pc db 13,10,'AUDIO TEST: PC speaker - one beep',13,10,'$'
msg_opl db 'AUDIO TEST: OPL2 - three rising notes',13,10,'$'
msg_done db 'Audio test finished. Please report which sounds you heard.',13,10,'$'
end start
