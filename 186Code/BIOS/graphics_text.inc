; Planar EGA/VGA character output for AH=09h/0Ah (TTY calls AH=0Ah).
; DS=0040 on entry. Uses the live 256-character INT43 table, including AGI's
; inverted RAM font. Preserve caller registers and graphics register state.
write_planar:
        test    cx, cx
        jnz     planar_begin
        ret
planar_begin:
        pusha
        push    ds
        push    es
        mov     bp, sp
        sub     sp, 16
        mov     ss:[bp-2], bx       ; BL=color/XOR; BH=page
        mov     ss:[bp-4], cx       ; character count
        mov     si, ScreenWidth
        mov     ss:[bp-6], si       ; bytes per planar scanline
        mov     cx, ScanLinesChar
        mov     ss:[bp-8], cx
        test    cx, cx
        jz      planar_exit
        ; Require a complete page to fit the 64 KiB CPU planar aperture.
        push    ax                 ; character
        mov     al, bh
        xor     ah, ah
        mul     word ptr RegenLength
        test    dx, dx
        jnz     planar_bad_page
        mov     di, ax
        add     ax, RegenLength
        jnc     planar_page_ok
        test    ax, ax             ; exact 64 KiB boundary is valid
        jnz     planar_bad_page
planar_page_ok:
        and     bx, 0700h
        shr     bx, 7
        mov     bx, CursorPos[bx]
        cmp     bh, ScreenRows
        ja      planar_bad_page
        xor     ax, ax
        mov     al, bl
        cmp     ax, si
        jae     planar_bad_page
        mov     ss:[bp-14], ax      ; column (for repeated-character wrap)
        mov     al, bh
        mul     si                 ; row * columns
        add     ax, ss:[bp-14]
        push    ax                 ; first character cell
        xor     ax, ax
        mov     al, ScreenRows
        inc     ax
        mul     si
        pop     dx
        sub     ax, dx             ; clip repetitions to this page's cells
        cmp     ss:[bp-4], ax
        jbe     planar_count_ok
        mov     ss:[bp-4], ax
planar_count_ok:
        mov     al, bh
        xor     ah, ah
        mul     cx                 ; pixel row = row * character height
        mul     si                 ; scanline address
        add     ax, ss:[bp-14]
        add     di, ax
        pop     ax                 ; character
        xor     ah, ah
        xor     dx, dx
        mov     ds, dx
        mov     si, 43h*4
        ; EGA/VGA planar modes use INT43 for ALL 256 characters.
        ; The INT1F split at 80h is CGA/Tandy behavior. AGI temporarily
        ; redirects INT43 so character80h addresses its inverted RAM glyph.
        mul     cx
        add     ax, [si]
        mov     ss:[bp-10], ax      ; glyph offset
        mov     ax, [si+2]
        mov     ss:[bp-12], ax      ; font segment
        ; Save index selectors, sequencer plane mask and GC 0/1/3/5/8.
        mov     dx, 3c4h
        in      al, dx
        xor     ah, ah
        push    ax
        mov     al, 2
        call    planar_save_reg
        push    ax
        mov     ax, 0f02h
        out     dx, ax
        mov     dx, 3ceh
        in      al, dx
        xor     ah, ah
        push    ax
        xor     al, al
        call    planar_save_reg
        push    ax
        mov     al, 1
        call    planar_save_reg
        push    ax
        mov     al, 3
        call    planar_save_reg
        push    ax
        mov     al, 5
        call    planar_save_reg
        push    ax
        mov     al, 8
        call    planar_save_reg
        push    ax
        mov     ax, 0f01h          ; enable set/reset on all four planes
        out     dx, ax
        mov     ax, 0005h          ; read/write mode 0, no odd/even
        out     dx, ax
        mov     ax, 0003h          ; replace, no rotate
        test    byte ptr ss:[bp-2], 80h
        jz      planar_logop
        mov     ah, 18h            ; XOR glyph foreground only
planar_logop:
        out     dx, ax
        mov     ax, 0a000h
        mov     es, ax
        mov     ax, ss:[bp-12]
        mov     ds, ax
planar_character:
        push    di
        mov     si, ss:[bp-10]
        mov     cx, ss:[bp-8]
planar_scanline:
        lodsb
        mov     bh, al             ; glyph bits
        mov     ah, byte ptr ss:[bp-2]
        and     ah, 0fh
        xor     al, al             ; GC0 foreground set/reset
        out     dx, ax
        mov     ah, bh
        mov     al, 8
        out     dx, ax             ; GC8 glyph mask
        mov     al, es:[di]        ; load all four plane latches
        mov     es:[di], al
        test    byte ptr ss:[bp-2], 80h
        jnz     planar_row_done
        xor     ax, ax             ; GC0 background = color zero
        out     dx, ax
        mov     ah, bh
        not     ah
        mov     al, 8
        out     dx, ax             ; GC8 complement glyph mask
        mov     al, es:[di]
        mov     es:[di], al
planar_row_done:
        add     di, ss:[bp-6]
        loop    planar_scanline
        pop     di
        inc     di
        inc     word ptr ss:[bp-14]
        mov     ax, ss:[bp-14]
        cmp     ax, ss:[bp-6]
        jb      planar_next
        mov     word ptr ss:[bp-14], 0
        mov     ax, ss:[bp-8]
        dec     ax
        push    dx
        mul     word ptr ss:[bp-6]
        pop     dx
        add     di, ax
planar_next:
        dec     word ptr ss:[bp-4]
        jnz     planar_character
        ; Restore exactly what the application had, rather than mode defaults.
        pop     ax                 ; GC8
        out     dx, ax
        pop     ax                 ; GC5
        out     dx, ax
        pop     ax                 ; GC3
        out     dx, ax
        pop     ax                 ; GC1
        out     dx, ax
        pop     ax                 ; GC0
        out     dx, ax
        pop     ax                 ; GC index
        out     dx, al
        mov     dx, 3c4h
        pop     ax                 ; SC2
        out     dx, ax
        pop     ax                 ; SC index
        out     dx, al
planar_exit:
        mov     sp, bp
        pop     es
        pop     ds
        popa
planar_empty:
        ret
planar_bad_page:
        pop     ax
        jmp     planar_exit
; DX=index port, AL=register. Return AX=data:index; preserve BX.
planar_save_reg:
        push    bx
        mov     bl, al
        out     dx, al
        inc     dx
        in      al, dx
        dec     dx
        mov     ah, al
        mov     al, bl
        pop     bx
        ret
