; AH06/AH07 planar active-page rectangle scroll/clear. Character coordinates,
; low four BH bits select fill color. Copy via VGA write mode 1 (all latches).
scroll_planar:
        pusha
        push    ds
        push    es
        mov     bp, sp
        sub     sp, 24
        mov     ss:[bp-2], ax
        mov     ss:[bp-4], bx
        mov     si, ScreenWidth
        mov     ss:[bp-6], si
        mov     ax, ScanLinesChar
        test    ax, ax
        jz      scroll_planar_exit
        mov     ss:[bp-24], ax
        cmp     ch, ScreenRows
        ja      scroll_planar_exit
        mov     ax, si
        dec     ax
        cmp     cl, al
        ja      scroll_planar_exit
        cmp     dh, ScreenRows
        jbe     scroll_bottom_ok
        mov     dh, ScreenRows
scroll_bottom_ok:
        cmp     dl, al
        jbe     scroll_right_ok
        mov     dl, al
scroll_right_ok:
        cmp     dh, ch
        jb      scroll_planar_exit
        cmp     dl, cl
        jb      scroll_planar_exit
        xor     bx, bx
        mov     bl, dl
        sub     bl, cl
        inc     bx
        mov     ss:[bp-8], bx       ; rectangle width in bytes
        xor     ax, ax
        mov     al, dh
        sub     al, ch
        inc     ax
        mul     word ptr ss:[bp-24]
        mov     ss:[bp-10], ax      ; rectangle height in scanlines
        xor     ax, ax
        mov     al, ch
        mul     word ptr ss:[bp-24]
        mul     si
        xor     ch, ch
        add     ax, cx
        mov     di, ax
        xor     ax, ax
        mov     al, ActivePage
        mul     word ptr RegenLength
        test    dx, dx
        jnz     scroll_planar_exit
        mov     bx, ax
        add     ax, RegenLength
        jnc     scroll_page_ok
        test    ax, ax
        jnz     scroll_planar_exit
scroll_page_ok:
        add     di, bx
        mov     ss:[bp-12], di      ; rectangle top-left
        xor     ax, ax
        mov     al, byte ptr ss:[bp-2]
        test    ax, ax
        jz      scroll_clear_all
        mul     word ptr ss:[bp-24]
        cmp     ax, ss:[bp-10]
        jae     scroll_clear_all
        mov     ss:[bp-14], ax      ; scanline shift
        mov     ss:[bp-18], ax      ; fill rows
        mov     bx, ss:[bp-10]
        sub     bx, ax
        mov     ss:[bp-16], bx      ; copy rows
        jmp     scroll_save_state
scroll_clear_all:
        mov     word ptr ss:[bp-16], 0
        mov     ax, ss:[bp-10]
        mov     ss:[bp-18], ax
scroll_save_state:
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
        mov     ax, 0a000h
        mov     ds, ax
        mov     es, ax
        mov     bx, ss:[bp-16]
        test    bx, bx
        jz      scroll_fill
        mov     ax, 0105h          ; write mode 1, read mode 0
        out     dx, ax
        mov     ax, ss:[bp-14]
        mul     word ptr ss:[bp-6]
        mov     si, ss:[bp-12]
        mov     di, si
        cmp     byte ptr ss:[bp-1], 7
        je      scroll_copy_down
        add     si, ax             ; source below destination
        cld
scroll_copy_up_row:
        mov     cx, ss:[bp-8]
        rep     movsb
        add     si, ss:[bp-6]
        sub     si, ss:[bp-8]
        add     di, ss:[bp-6]
        sub     di, ss:[bp-8]
        dec     bx
        jnz     scroll_copy_up_row
        jmp     scroll_fill
scroll_copy_down:
        add     di, ax             ; destination below source
        mov     ax, bx
        dec     ax
        mul     word ptr ss:[bp-6]
        add     ax, ss:[bp-8]
        dec     ax
        add     si, ax
        add     di, ax
        std
scroll_copy_down_row:
        mov     cx, ss:[bp-8]
        rep     movsb
        sub     si, ss:[bp-6]
        add     si, ss:[bp-8]
        sub     di, ss:[bp-6]
        add     di, ss:[bp-8]
        dec     bx
        jnz     scroll_copy_down_row
scroll_fill:
        cld
        mov     di, ss:[bp-12]
        cmp     byte ptr ss:[bp-1], 7
        je      scroll_fill_address
        mov     ax, ss:[bp-10]
        sub     ax, ss:[bp-18]
        mul     word ptr ss:[bp-6]
        add     di, ax
scroll_fill_address:
        mov     dx, 3ceh
        mov     ax, 0005h
        out     dx, ax             ; write mode 0
        mov     ax, 0003h
        out     dx, ax             ; replace, no rotate
        mov     ax, 0f01h
        out     dx, ax             ; set/reset on all planes
        mov     ah, byte ptr ss:[bp-3]
        and     ah, 0fh
        xor     al, al
        out     dx, ax             ; GC0 fill color
        mov     ax, 0ff08h
        out     dx, ax             ; complete bytes, no latch dependency
        mov     bx, ss:[bp-18]
scroll_fill_row:
        mov     cx, ss:[bp-8]
        rep     stosb
        add     di, ss:[bp-6]
        sub     di, ss:[bp-8]
        dec     bx
        jnz     scroll_fill_row
        pop     ax
        out     dx, ax             ; GC8
        pop     ax
        out     dx, ax             ; GC5
        pop     ax
        out     dx, ax             ; GC3
        pop     ax
        out     dx, ax             ; GC1
        pop     ax
        out     dx, ax             ; GC0
        pop     ax
        out     dx, al             ; GC selector
        mov     dx, 3c4h
        pop     ax
        out     dx, ax             ; SC2
        pop     ax
        out     dx, al             ; SC selector
scroll_planar_exit:
        cld
        mov     sp, bp
        pop     es
        pop     ds
        popa
        ret
