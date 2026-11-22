; Temporary installer for the JSJ BIOS legacy font hole. No TSR, no I/O.
; Build from repository root: nasm -f bin -o FONTFIX.COM 186Code/dos/fontfix/FONTFIX.asm
bits 16
cpu 186
org 100h
start:
    cld
    mov ax,0f000h
    mov es,ax
    ; Restrict this utility to the known Next186 BIOS family.
    mov si,signature
    mov di,0c000h
    mov cx,signature_end-signature
    repe cmpsb
    jne refuse
    ; Already installed is harmless. Otherwise require the entire hole blank.
    mov si,font
    mov di,0fa6eh
    mov cx,1024
    repe cmpsb
    je success
    mov di,0fa6eh
    xor ax,ax
    mov cx,1024
    repe scasb
    jne refuse
    mov si,font
    mov di,0fa6eh
    mov cx,512
    pushf
    cli
    rep movsw
    popf
    mov si,font
    mov di,0fa6eh
    mov cx,1024
    repe cmpsb
    jne failed
success:
    mov dx,msg_ok
    mov ah,9
    int 21h
    mov ax,4c00h
    int 21h
refuse:
    mov dx,msg_refuse
    jmp error
failed:
    mov dx,msg_failed
error:
    mov ah,9
    int 21h
    mov ax,4c01h
    int 21h
signature db 'Next186 MiST SoC PC BIOS'
signature_end:
msg_ok db 'Legacy 8x8 BIOS font installed and verified. Run your game now.',13,10,'$'
msg_refuse db 'FONTFIX refused: BIOS signature or reserved font space differs.',13,10,'$'
msg_failed db 'FONTFIX failed: BIOS font write did not read back correctly.',13,10,'$'
font: incbin '186Code/BIOS/fonts/cga8x8.bin'
