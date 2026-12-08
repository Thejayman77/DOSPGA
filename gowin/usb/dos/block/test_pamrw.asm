; QEMU-only test helper (never deploy): make i440FX shadow RAM at D0000-EFFFF
; read/write so USE!UMBS finds upper memory there, as UMBPCI does on real
; PCs. Loads as a CONFIG.SYS device driver, installs nothing.
; PAM3..PAM6 (PCI 0:0.0 config 5Ch-5Fh) = 33h: D0000-EFFFF reads and writes go to DRAM.
.model tiny
.386
.code
org 0
 dd 0ffffffffh
 dw 8000h
 dw strategy, interrupt_entry
 db 'PAMRW$$$'
req dd 0
strategy:
 mov word ptr cs:req,bx
 mov word ptr cs:req+2,es
 retf
interrupt_entry:
 push eax
 push dx
 push bx
 push es
 les bx,cs:req
 cmp byte ptr es:[bx+2],0
 jne done
 mov bl,5ch
pam_loop:
 mov eax,80000000h
 mov al,bl
 and al,0fch
 mov dx,0cf8h
 out dx,eax
 mov dx,0cfch
 mov al,bl
 and al,3
 add dl,al
 mov al,33h
 out dx,al
 inc bl
 cmp bl,60h
 jb pam_loop
 les bx,cs:req
 mov word ptr es:[bx+14],0      ; break address = start: nothing stays resident
 mov word ptr es:[bx+16],cs
done:
 mov word ptr es:[bx+3],0100h
 pop es
 pop bx
 pop dx
 pop eax
 retf
end
