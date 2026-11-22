; JSJ: mode 13h AH=06h/07h scroll and the 256-colour default palette.

; Scroll/clear a character window in mode 13h. AH=06h up / 07h down,
; AL = lines (0 or more than the window: clear), BH = fill colour,
; CH,CL = top-left row,column, DH,DL = bottom-right (clipped to 25x40).
; DS=0040 on entry; all registers preserved.
scroll13 proc near
		pusha
		push    es
		push    ds
		cmp     dh, ScreenRows
		jbe     s13_b
		mov     dh, ScreenRows
s13_b:
		cmp     dl, 39
		jbe     s13_r
		mov     dl, 39
s13_r:
		sub     dh, ch
		jb      s13_done
		sub     dl, cl
		jb      s13_done
		inc     dh                  ; window height, rows
		inc     dl                  ; window width, columns
		mov     bl, ah              ; 06h up / 07h down
		test    al, al
		jz      s13_all
		cmp     al, dh
		jbe     s13_n
s13_all:
		mov     al, dh
s13_n:
		push    ax                  ; AL = rows to fill
		mov     al, 8
		mul     dl
		mov     bp, ax              ; window width in bytes
		mov     al, ch
		mov     ah, 10
		mul     ah
		mov     ah, al
		xor     al, al              ; top row * 2560
		mov     di, ax
		mov     al, 8
		mul     cl
		add     di, ax              ; window top-left
		pop     ax
		mov     ah, dh
		sub     ah, al              ; rows to copy
		shl     ah, 3               ; lines to copy
		shl     al, 3               ; lines to fill (at most 200: bytes)
		mov     cx, ax
		mov     dx, 320
		cmp     bl, 7
		jne     s13_up
		mov     al, ch              ; down: start at the window's bottom line
		add     al, cl
		dec     al
		xor     ah, ah
		push    dx
		mul     dx
		pop     dx
		add     di, ax
		neg     dx                  ; and walk upwards
s13_up:
		mov     al, cl
		xor     ah, ah
		push    dx
		mul     dx                  ; fill lines * step (low word, either sign)
		pop     dx
		mov     si, di
		add     si, ax              ; source runs ahead by the scroll distance
		push    cx
		mov     bl, ch
		push    0a000h
		pop     es
		push    es
		pop     ds
		cld
		test    bl, bl
		jz      s13_fill
s13_cp:
		push    si
		push    di
		mov     cx, bp
		rep     movsb
		pop     di
		pop     si
		add     si, dx
		add     di, dx
		dec     bl
		jnz     s13_cp
s13_fill:
		pop     cx
		mov     bl, cl              ; lines to fill (at least 8)
		mov     al, bh
s13_fl:
		push    di
		mov     cx, bp
		rep     stosb
		pop     di
		add     di, dx
		dec     bl
		jnz     s13_fl
s13_done:
		pop     ds
		pop     es
		popa
		ret
scroll13 endp

; pal13 channel helper (pal13 itself is in graphics13_text.inc).
p13_out:                            ; AL = hue step (0-47), SI = group levels
		cmp     al, 24
		jb      p13_k
		sub     al, 24
p13_k:
		mov     bx, offset pal13_b
		xlat    byte ptr cs:[bx]    ; level index 0-4 for this step
		mov     bl, al
		xor     bh, bh
		mov     al, cs:[si+bx]
		out     dx, al
		ret
; pal13 data (code in graphics13_text.inc): per-group channel levels, and
; the level index for each of the 24 hue steps of the blue channel.
pal13_lv	db  0,16,31,47,63, 31,39,47,55,63, 45,49,54,58,63
		db  0,7,14,21,28, 14,17,21,24,28, 20,22,24,26,28
		db  0,4,8,12,16, 8,10,12,14,16, 11,12,13,15,16
pal13_b		db  4,4,4,4,4,3,2,1,0,0,0,0,0,0,0,0,0,1,2,3,4,4,4,4
