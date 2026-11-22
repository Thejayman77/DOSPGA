; SQ4 observer. Load with LH; run again to dump. No driver or DMA writes.
cpu 186
bits 16
org 100h
jmp start
old1c dd 0
old2f dd 0
oldirq dd 0
magic db 'SQ4M'
records:
ticks dw 0
hooks dw 0
irqs dw 0
driver dw 0
; Latest recognized SQ4 state, retained after the game exits.
state times 12 dw 0
; Capture first IRQ and most recent IRQ: count and selected driver words.
first_irq times 5 dw 0
last_irq times 5 dw 0
resident_end_data:

mux:
cmp ax,0xd74a
jne .chain
cmp bx,0x534d
jne .chain
mov ax,0x4d34
push cs
pop es
mov di,records
iret
.chain: jmp far [cs:old2f]

timer:
pushf
cli
pusha
push ds
push es
push cs
pop ds
inc word [ticks]
xor ax,ax
mov es,ax
mov bx,[es:3ch]
mov ax,[es:3eh]
cmp bx,irq_hook
jne .candidate
mov dx,cs
cmp ax,dx
jne .candidate
mov ax,[driver]
jmp .sample
.candidate:
; Only the exact SQ4 handler layout we inspected. Never hook arbitrary IRQs.
cmp bx,0x0f3a
jne .done
mov es,ax
cmp word [es:0],0x27e9
jne .done
cmp byte [es:2],0x0c
jne .done
cmp word [es:0x0f3a],0x521e
jne .done
mov [driver],ax
mov [oldirq],bx
mov [oldirq+2],ax
xor dx,dx
mov es,dx
mov word [es:3ch],irq_hook
mov [es:3eh],cs
inc word [hooks]
.sample:
or ax,ax
jz .done
mov es,ax
; Only read PIC state; never touch its masks, EOI, or DMA registers.
xor ax,ax
in al,21h
mov [state],ax
mov al,0bh
out 20h,al
in al,20h
mov [state+2],ax
mov al,0ah
out 20h,al
in al,20h
mov [state+4],ax
mov al,[es:0x57]
mov [state+6],ax
mov al,[es:0x67]
mov [state+8],ax
mov al,[es:0x5d]
mov [state+10],ax
mov ax,[es:0x52]
mov [state+12],ax
xor ax,ax
mov al,[es:0x5f]
mov [state+14],ax
mov ax,[es:0x77]
mov [state+16],ax
mov ax,[es:0x79]
mov [state+18],ax
mov ax,[es:0x75]
mov [state+20],ax
mov ax,[es:0xa3]
mov [state+22],ax
.done:
pop es
pop ds
popa
popf
jmp far [cs:old1c]

irq_hook:
pushf
pusha
push ds
push es
push cs
pop ds
inc word [irqs]
mov ax,[driver]
mov es,ax
mov ax,[irqs]
mov [last_irq],ax
mov ax,[es:0x77]
mov [last_irq+2],ax
mov ax,[es:0x79]
mov [last_irq+4],ax
mov ax,[es:0x52]
mov [last_irq+6],ax
mov ax,[es:0x5e]
mov [last_irq+8],ax
cmp word [irqs],1
jne .chain
push ds
pop es
mov si,last_irq
mov di,first_irq
mov cx,5
cld
rep movsw
.chain:
pop es
pop ds
popa
popf
jmp far [cs:oldirq]
resident_end:

start:
mov ax,0xd74a
mov bx,0x534d
int 2fh
cmp ax,0x4d34
je dump
push cs
pop ds
mov ax,351ch
int 21h
mov [old1c],bx
mov [old1c+2],es
mov ax,352fh
int 21h
mov [old2f],bx
mov [old2f+2],es
mov dx,mux
mov ax,252fh
int 21h
mov dx,timer
mov ax,251ch
int 21h
mov dx,installed
mov ah,9
int 21h
mov dx,(resident_end-$$+100h+15)/16
mov ax,3100h
int 21h

dump:
push cs
pop ds
mov si,labels
mov bp,5
.next:
lodsw
mov dx,ax
mov ah,9
int 21h
lodsw
mov cx,ax
.words:
mov ax,[es:di]
add di,2
call hexword
mov dl,' '
mov ah,2
int 21h
loop .words
mov dx,newline
mov ah,9
int 21h
dec bp
jnz .next
mov ax,4c00h
int 21h
hexword:
pusha
mov bx,ax
mov cx,4
.loop:
rol bx,4
mov dl,bl
and dl,15
add dl,'0'
cmp dl,'9'
jbe .emit
add dl,7
.emit:
mov ah,2
int 21h
loop .loop
popa
ret
installed db 'SQ4 monitor installed. Run SQ4, exit, then SQ4MON again.',13,10,'$'
newline db 13,10,'$'
labels dw l0,4,l1,6,l2,6,l3,5,l4,5
l0 db 'ticks/hooks/IRQs/driver: $'
l1 db 'mask/ISR/IRR/IRQ/stop/auto: $'
l2 db 'refill/half/playedHi/Lo/size/left: $'
l3 db 'first IRQ: count/playedHi/Lo/refill/halfFlags: $'
l4 db 'last IRQ:  count/playedHi/Lo/refill/halfFlags: $'
