; VIDTEST.COM - static video test picture under selectable system load, with
; the video line-FIFO underrun counter (port 00E8h, Gowin builds from 0c63975).
; Build: nasm -f bin -o VIDTEST.COM VIDTEST.asm
;
; Picture (mode 13h, nothing on it changes while it runs except line 1):
;   lines   0-15  status: phase, underruns in the last second, total
;   lines  16-79  solid black          (dots/specks show best here)
;   lines  80-143 1-pixel checkerboard (white/black; worst case for pixel errors)
;   lines 144-199 256 colour bars
; Keys: 1 idle   2 CPU memory copy (no video memory)   3 CPU rewrites the
;       picture with identical bytes   4 disk reads, drive 80h   5 disk reads,
;       drive 81h   Esc: back to text mode and print the totals.
; The status line updates once a second. A disk read error shows E after the
; phase name and the phase keeps retrying.
cpu 186
bits 16
org 100h

start:
	mov ax, cs
	add ax, 1000h		; 64 KB copy buffers after the program
	mov [seg_a], ax
	add ax, 1000h
	mov [seg_b], ax
	mov ax, 13h
	int 10h
	call draw
	mov dx, 0e8h
	in ax, dx
	mov [unr_base], ax
	mov [unr_last], ax
	call tick
	mov [t_last], ax
	call status

main:
	mov ah, 1		; key waiting?
	int 16h
	jz .work
	xor ah, ah
	int 16h
	cmp al, 27
	je quit
	sub al, '1'
	cmp al, 4
	ja .work
	xor ah, ah
	mov [phase], ax
	mov byte [diskerr], 0
	call status
.work:
	mov bx, [phase]
	add bx, bx
	call [work_tab+bx]
	call tick
	mov bx, ax
	sub ax, [t_last]
	cmp ax, 18		; about one second
	jb main
	mov [t_last], bx
	call status
	jmp main

quit:
	mov ax, 3
	int 10h
	mov dx, 0e8h
	in ax, dx
	sub ax, [unr_base]
	push ax
	mov dx, msg_total
	call puts		; INT 21h/09 returns AL='$': keep the count on the stack
	pop ax
	call hexword
	mov dx, msg_nl
	call puts
	mov ax, 4c00h
	int 21h

; ---- load phases (each does one bounded chunk of work) ----
w_idle:
	hlt
	ret

w_copy:			; 64 KB conventional-memory copy, A -> B
	push ds
	push es
	mov ds, [cs:seg_a]
	mov es, [cs:seg_b]
	xor si, si
	xor di, di
	mov cx, 8000h
	cld
	rep movsw
	pop es
	pop ds
	ret

w_vram:			; rewrite the picture area with the same bytes
	call draw_body
	ret

w_disk80:
	mov dl, 80h
	jmp disk
w_disk81:
	mov dl, 81h
disk:			; read 8 sectors at cylinder [cyl], head 0, sector 1
	push es
	mov es, [seg_b]
	xor bx, bx
	mov ax, [cyl]
	inc ax
	and ax, 63
	mov [cyl], ax
	mov ch, al
	mov cl, 1
	xor dh, dh
	mov ax, 0208h
	int 13h
	pop es
	jnc .ok
	mov byte [diskerr], 1
	xor ah, ah		; reset the drive before the next try
	int 13h
.ok:
	ret

; ---- picture ----
draw:
	push es
	mov ax, 0a000h
	mov es, ax
	xor di, di		; lines 0-15 black (status text area)
	xor ax, ax
	mov cx, 320*16/2
	cld
	rep stosw
	pop es
draw_body:
	push es
	mov ax, 0a000h
	mov es, ax
	mov di, 320*16
	xor ax, ax		; 16-79 solid black
	mov cx, 320*64/2
	cld
	rep stosw
	mov dx, 64		; 80-143 checkerboard, phase alternates per line
.chk:
	mov ax, 000fh
	test dl, 1
	jz .even
	mov ax, 0f00h
.even:
	mov cx, 160
	rep stosw
	dec dx
	jnz .chk
	mov dx, 56		; 144-199 colour bars: colour = x * 4 / 5
.bars:
	xor bx, bx
.px:
	mov ax, bx
	shl ax, 2
	push dx
	xor dx, dx
	push cx
	mov cx, 5
	div cx
	pop cx
	pop dx
	stosb
	inc bx
	cmp bx, 320
	jb .px
	dec dx
	jnz .bars
	pop es
	ret

; ---- status line ----
status:
	mov ah, 2		; cursor to row 0, column 0
	xor bh, bh
	xor dx, dx
	int 10h
	mov si, [phase]
	add si, si
	mov si, [name_tab+si]
	call gputs
	mov al, ' '
	cmp byte [diskerr], 0
	je .noerr
	mov al, 'E'
.noerr:
	call gputc
	mov si, msg_unr
	call gputs
	mov dx, 0e8h
	in ax, dx
	mov bx, ax
	sub ax, [unr_last]	; underruns since the last update
	mov [unr_last], bx
	call ghex
	mov si, msg_tot
	call gputs
	mov ax, bx
	sub ax, [unr_base]
	call ghex
	ret

gputs:			; DS:SI zero-terminated, white, teletype
	lodsb
	or al, al
	jz .done
	call gputc
	jmp gputs
.done:
	ret
gputc:
	push bx
	mov ah, 0eh
	mov bx, 000fh
	int 10h
	pop bx
	ret
ghex:			; AX as 4 hex digits on the picture
	mov cx, 4
.d:
	rol ax, 4
	push ax
	and al, 0fh
	add al, '0'
	cmp al, '9'
	jbe .p
	add al, 7
.p:
	call gputc
	pop ax
	loop .d
	ret

tick:			; BIOS tick count, low word
	push ds
	xor ax, ax
	mov ds, ax
	mov ax, [046ch]
	pop ds
	ret

puts:			; DOS: DS:DX '$'-terminated
	mov ah, 9
	int 21h
	ret
hexword:			; DOS: AX as 4 hex digits
	mov cx, 4
.d:
	rol ax, 4
	push ax
	and al, 0fh
	add al, '0'
	cmp al, '9'
	jbe .p
	add al, 7
.p:
	mov dl, al
	mov ah, 2
	int 21h
	pop ax
	loop .d
	ret

work_tab dw w_idle, w_copy, w_vram, w_disk80, w_disk81
name_tab dw n1, n2, n3, n4, n5
n1 db '1 IDLE   ', 0
n2 db '2 MEMCPY ', 0
n3 db '3 VRAM   ', 0
n4 db '4 DISK80 ', 0
n5 db '5 DISK81 ', 0
msg_unr db ' UNR/S ', 0
msg_tot db ' TOT ', 0
msg_total db 'VIDTEST: video FIFO underruns during the run (hex): $'
msg_nl db 13, 10, '$'
phase dw 0
diskerr db 0
cyl dw 0
seg_a dw 0
seg_b dw 0
unr_base dw 0
unr_last dw 0
t_last dw 0
