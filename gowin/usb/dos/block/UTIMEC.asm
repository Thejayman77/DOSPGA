; Timed DOS file read/copy. Source D:..Z:, destination NUL or new pathname.
; 16KiB buffer; destination create-new never overwrites an existing file.
.186
.model tiny
.code
org 100h
start:
 push cs
 pop ds
 push cs
 pop es
 cld
 xor cx,cx
 mov cl,[80h]
 mov si,81h
 add cx,si
 mov bx,cx
 mov byte ptr [bx],0
 call skip_spaces
 mov source,si
 mov al,[si]
 and al,0dfh
 cmp al,'D'
 jb usage
 cmp al,'Z'
 ja usage
 cmp byte ptr [si+1],':'
 jne usage
 call terminate_arg
 test al,al
 jz usage
 call skip_spaces
 mov destination,si
 cmp byte ptr [si],0
 je usage
 call terminate_arg
 mov dx,source
 mov ax,3d00h
 int 21h
 jc error
 mov src_handle,ax
 mov si,destination
 mov ax,[si]
 and ax,0dfdfh
 cmp ax,554eh
 jne create_dest
 mov al,[si+2]
 and al,0dfh
 cmp al,'L'
 jne create_dest
 cmp byte ptr [si+3],0
 jne create_dest
 mov dx,si
 mov ax,3d01h
 int 21h
 jmp dest_opened
create_dest:
 mov dx,si
 xor cx,cx
 mov ax,5b00h
 int 21h
dest_opened:
 jc error_close_src
 mov dst_handle,ax
 call tick
 mov start_lo,dx
 mov start_hi,cx
copy_loop:
 mov bx,src_handle
 mov dx,offset buffer
 mov cx,16384
 mov ah,3fh
 int 21h
 jc error_close_both
 test ax,ax
 jz copy_done
 mov cx,ax
 mov amount,ax
 mov bx,dst_handle
 mov dx,offset buffer
 mov ah,40h
 int 21h
 jc error_close_both
 cmp ax,amount
 jne short_write
 add bytes_lo,ax
 adc bytes_hi,0
 jmp copy_loop
copy_done:
 mov bx,dst_handle
 mov ah,3eh
 int 21h
 jc error_close_src
 mov bx,src_handle
 mov ah,3eh
 int 21h
 jc error
 call tick
 sub dx,start_lo
 sbb cx,start_hi
 jnc elapsed_ok
 add dx,00b0h
 adc cx,0018h
elapsed_ok:
 mov elapsed_lo,dx
 mov elapsed_hi,cx
 mov dx,offset pass
 mov ah,9
 int 21h
 mov ax,bytes_hi
 call hexword
 mov ax,bytes_lo
 call hexword
 mov dx,offset ticks_label
 mov ah,9
 int 21h
 mov ax,elapsed_hi
 call hexword
 mov ax,elapsed_lo
 call hexword
 mov dx,offset newline
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
short_write:
 mov ax,0027h
error_close_both:
 push ax
 mov bx,dst_handle
 mov ah,3eh
 int 21h
 pop ax
error_close_src:
 push ax
 mov bx,src_handle
 mov ah,3eh
 int 21h
 pop ax
error:
 push ax
 mov dx,offset fail
 mov ah,9
 int 21h
 pop ax
 call hexword
 mov dx,offset newline
 jmp exit_bad
usage:
 mov dx,offset help
exit_bad:
 mov ah,9
 int 21h
 mov ax,4c01h
 int 21h
skip_spaces:
 cmp byte ptr [si],' '
 jne spaces_done
 inc si
 jmp skip_spaces
spaces_done:
 ret
terminate_arg:
 lodsb
 test al,al
 jz arg_done
 cmp al,' '
 jne terminate_arg
 mov byte ptr [si-1],0
arg_done:
 ret
tick:
 xor ah,ah
 int 1ah
 ret
hexword:
 push bx
 push cx
 push dx
 mov bx,ax
 mov cx,4
hex_digit:
 rol bx,4
 mov dl,bl
 and dl,15
 add dl,'0'
 cmp dl,'9'
 jbe hex_out
 add dl,7
hex_out:
 mov ah,2
 int 21h
 loop hex_digit
 pop dx
 pop cx
 pop bx
 ret
source dw 0
destination dw 0
src_handle dw 0
dst_handle dw 0
amount dw 0
start_lo dw 0
start_hi dw 0
elapsed_lo dw 0
elapsed_hi dw 0
bytes_lo dw 0
bytes_hi dw 0
pass db 'PASS bytes(hex)=','$'
ticks_label db ' BIOS ticks(hex)=','$'
newline db 13,10,'$'
fail db 'FAIL DOS error(hex)=','$'
help db 'Usage: UTIMEC D:\PATH\FILE.EXT NUL',13,10,'   or: UTIMEC D:\PATH\FILE.EXT C:\NEWFILE.BIN',13,10,'Use short DOS paths without spaces. Existing files are never overwritten.',13,10,'$'
buffer db 16384 dup(0)
end start
