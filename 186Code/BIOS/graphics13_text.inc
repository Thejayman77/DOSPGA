; JSJ: mode 13h character output for AH=09h/0Ah (TTY calls AH=0Ah).
; Before this, mode 13h text went to the text buffer at B800 and never showed.
; IBM VGA behaviour: 8x8 glyph from the live INT 43h table (all 256 chars),
; foreground BL, background 0; 256-colour modes do not XOR. One page.
; Repeats wrap to the next row and stop at the bottom of the screen.
; DS=0040 on entry; all registers preserved.
write13 proc near
		jcxz    w13_ret
		pusha
		push    es
		push    ds
		cld
		mov     bp, cx              ; repeat count
		mov     dx, word ptr CursorPos ; DL=column, DH=row (page 0)
		mov     bh, ScreenRows      ; last row
		xor     cx, cx
		mov     ds, cx
		lds     si, ds:[43h*4]      ; DS:SI = 8x8 font
		mov     cl, al
		shl     cx, 3
		add     si, cx              ; glyph
		push    0a000h
		pop     es
w13_char:
		cmp     dh, bh
		ja      w13_done
		mov     al, dh
		mov     ah, 10
		mul     ah                  ; row * 10
		mov     ah, al
		xor     al, al              ; row * 2560 (8 lines of 320)
		mov     di, ax
		mov     al, 8
		mul     dl
		add     di, ax              ; + column * 8
		push    si
		mov     ch, 8
w13_row:
		lodsb
		mov     ah, al
		mov     cl, 8
w13_px:
		xor     al, al
		shl     ah, 1
		jnc     w13_bg
		mov     al, bl
w13_bg:
		stosb
		dec     cl
		jnz     w13_px
		add     di, 320-8
		dec     ch
		jnz     w13_row
		pop     si
		inc     dl
		cmp     dl, 40
		jb      w13_next
		xor     dl, dl
		inc     dh
w13_next:
		dec     bp
		jnz     w13_char
w13_done:
		pop     ds
		pop     es
		popa
w13_ret:
		ret
write13 endp

; DAC 32-255 for mode 13h/25h: IBM VGA default colours. Nine groups of 24
; hues (high/medium/low intensity x high/medium/low saturation), then 8
; black. Entries 0-31 (16 colours, 16 greys) come from the Pal256 table.
; Each hue step k uses one of five levels per channel: blue index b(k),
; red b(k+16), green b(k+8); b(k) is the pal13_b table (graphics13.inc).
pal13 proc near
		pusha
		mov     dx, 3c8h
		mov     al, 32
		out     dx, al
		inc     dx
		mov     si, offset pal13_lv
		mov     bp, 9
p13_g:
		xor     cx, cx
p13_h:
		mov     al, cl
		add     al, 16
		call    p13_out             ; red
		mov     al, cl
		add     al, 8
		call    p13_out             ; green
		mov     al, cl
		call    p13_out             ; blue
		inc     cx
		cmp     cl, 24
		jb      p13_h
		add     si, 5
		dec     bp
		jnz     p13_g
		mov     cl, 24              ; entries 248-255 black (CH=0)
		xor     al, al
p13_z:
		out     dx, al
		loop    p13_z
		popa
		ret
pal13 endp
