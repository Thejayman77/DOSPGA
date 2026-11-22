; Read-only USB FAT16/FAT32 root listing and copy to C:. 80186 DOS COM.
; USBFILES lists; USBFILES NAME.EXT copies to C:\NAME.EXT, never overwrites.
.186
.model tiny
.code
org 100h
 jmp start
include usbfiles_transport.inc

files_main:
 mov dx,offset banner
 call puts
 call arguments
 call partition_mount
 jnc files_mounted
 cmp ax,3
 je fail
 cmp ax,2
 je unsupported_fs
 jmp bad_format
files_mounted:
 cmp partition_gpt,0
 je mounted
 mov dx,offset gpt_ok
 call puts
 jmp mounted
include usb_partition.inc

mounted:
 mov dx,offset mounted_msg
 call puts
 mov ax,fat_type
 call hexword
 mov dx,offset nl
 call puts
 mov ax,root_cluster
 mov dx,root_cluster+2
 mov current_cluster,ax
 mov current_cluster+2,dx
 mov chain_budget,0ffffh
 mov sector_index,0
 cmp fat_type,32
 je directory_cluster
 mov ax,root_start
 mov dx,root_start+2
 mov current_sector,ax
 mov current_sector+2,dx
 mov ax,root_sectors
 mov sectors_left,ax
 jmp directory_sector
directory_cluster:
 dec chain_budget
 jz bad_chain
 mov ax,current_cluster
 mov dx,current_cluster+2
 call cluster_sector
 mov current_sector,ax
 mov current_sector+2,dx
 mov ax,spc
 mov sectors_left,ax
directory_sector:
 mov ax,current_sector
 mov dx,current_sector+2
 call volume_read
 mov si,offset data_buf
 mov entries_left,16
directory_entry:
 cmp byte ptr [si],0
 je directory_done
 cmp byte ptr [si],0e5h
 je next_entry
 mov al,[si+11]
 test al,8
 jnz next_entry
 cmp copy_mode,0
 jne find_entry
 ; Print short alias, safe printable bytes only; LFN entries skipped above.
 push si
 mov cx,8
 call name_chars
 mov dl,'.'
 mov ah,2
 int 21h
 mov cx,3
 call name_chars
 mov dl,' '
 mov ah,2
 int 21h
 pop si
 push si
 add si,28
 call hex32
 mov dx,offset nl
 call puts
 pop si
 jmp next_entry
find_entry:
 test al,10h
 jnz next_entry
 push si
 mov di,offset source_name
 mov cx,11
 repe cmpsb
 pop si
 je found_file
next_entry:
 add si,32
 dec entries_left
 jnz directory_entry
 add current_sector,1
 adc current_sector+2,0
 dec sectors_left
 jnz directory_sector
 cmp fat_type,16
 je directory_done
 call next_cluster
 jc directory_done
 jmp directory_cluster
directory_done:
 cmp copy_mode,0
 jne not_found
 mov dx,offset list_done
 jmp finish

found_file:
 mov ax,[si+28]
 mov dx,[si+30]
 mov file_left,ax
 mov file_left+2,dx
 mov file_size,ax
 mov file_size+2,dx
 mov ax,[si+26]
 xor dx,dx
 cmp fat_type,32
 jne file_cluster_ready
 mov dx,[si+20]
 and dx,0fffh
file_cluster_ready:
 mov current_cluster,ax
 mov current_cluster+2,dx
 ; DOS create-new (5Bh) fails if destination exists. Never truncate an old file.
 mov dx,offset destination
 xor cx,cx
 mov ah,5bh
 int 21h
 jc dos_error
 mov handle,ax
 mov file_open,1
 mov file_created,1
 call crc_init
 mov chain_budget,0ffffh
file_cluster:
 mov ax,file_left
 or ax,file_left+2
 jz copy_done
 mov file_started,1
 dec chain_budget
 jz bad_chain
 mov ax,current_cluster
 mov dx,current_cluster+2
 call cluster_sector
 mov current_sector,ax
 mov current_sector+2,dx
 mov ax,spc
 mov sectors_left,ax
file_sector:
 mov ax,current_sector
 mov dx,current_sector+2
 call volume_read
 mov cx,512
 cmp file_left+2,0
 jne file_chunk
 cmp file_left,512
 jae file_chunk
 mov cx,file_left
file_chunk:
 mov chunk,cx
 mov si,offset data_buf
 call crc_bytes
 mov cx,chunk
 mov bx,handle
 mov dx,offset data_buf
 mov ah,40h
 int 21h
 jc dos_error
 cmp ax,chunk
 jne dos_error
 sub file_left,ax
 sbb file_left+2,0
 mov ax,file_left
 or ax,file_left+2
 jz copy_done
 add current_sector,1
 adc current_sector+2,0
 dec sectors_left
 jnz file_sector
 call next_cluster
 jc bad_chain
 jmp file_cluster
copy_done:
 ; Require EOC at the file-size boundary: cycles and excess allocation fail.
 cmp file_started,0
 je copy_close
 call next_cluster
 jnc bad_chain
copy_close:
 mov bx,handle
 mov ah,3eh
 int 21h
 jc dos_error
 mov file_open,0
 ; Close, reopen read-only, and check actual destination bytes and EOF.
 mov ax,crc_lo
 mov file_crc,ax
 mov ax,crc_hi
 mov file_crc+2,ax
 mov dx,offset destination
 mov ax,3d00h
 int 21h
 jc dos_error
 mov handle,ax
 mov file_open,1
 call crc_init
 mov ax,file_size
 mov file_left,ax
 mov ax,file_size+2
 mov file_left+2,ax
verify_file:
 mov bx,handle
 mov dx,offset data_buf
 mov cx,512
 mov ah,3fh
 int 21h
 jc dos_error
 or ax,ax
 jz verify_eof
 cmp file_left+2,0
 jne verify_chunk
 cmp ax,file_left
 ja verify_error
verify_chunk:
 sub file_left,ax
 sbb file_left+2,0
 mov cx,ax
 mov si,offset data_buf
 call crc_bytes
 jmp verify_file
verify_eof:
 mov ax,file_left
 or ax,file_left+2
 jnz verify_error
 mov ax,crc_lo
 cmp ax,file_crc
 jne verify_error
 mov ax,crc_hi
 cmp ax,file_crc+2
 jne verify_error
 mov bx,handle
 mov ah,3eh
 int 21h
 jc dos_error
 mov file_open,0
 mov dx,offset copy_ok
 jmp finish

; Current cluster -> next. CF only for end of chain; malformed entries abort.
next_cluster:
 mov ax,current_cluster
 mov dx,current_cluster+2
 mov bx,ax
 mov cx,8
 cmp fat_type,16
 je next_offset
 mov cx,7
next_offset:
 mov di,1
 shl di,cl
 dec di
 and bx,di
 shl bx,1
 cmp fat_type,16
 je next_shift
 shl bx,1
next_shift:
 mov fat_offset,bx
next_div:
 shr dx,1
 rcr ax,1
 loop next_div
 add ax,fat_start
 adc dx,fat_start+2
 jc bad_chain
 call volume_read
 mov si,offset data_buf
 add si,fat_offset
 mov ax,[si]
 xor dx,dx
 cmp fat_type,16
 jne next32
 cmp ax,0fff8h
 jae chain_end
 jmp next_valid
next32:
 mov dx,[si+2]
 and dx,0fffh
 cmp dx,0fffh
 jne next_valid
 cmp ax,0fff8h
 jae chain_end
next_valid:
 call valid_cluster
 jc bad_chain
 mov current_cluster,ax
 mov current_cluster+2,dx
 clc
 ret
chain_end:
 stc
 ret
cluster_sector:
 call valid_cluster
 jc bad_chain
 sub ax,2
 sbb dx,0
 mov bx,spc
cluster_multiply:
 cmp bx,1
 je cluster_add
 shl ax,1
 rcl dx,1
 jc bad_chain
 shr bx,1
 jmp cluster_multiply
cluster_add:
 add ax,data_start
 adc dx,data_start+2
 jc bad_chain
 ret
volume_read:
 cmp dx,total+2
 ja bad_format
 jb volume_bound
 cmp ax,total
 jae bad_format
volume_bound:
 add ax,part_start
 adc dx,part_start+2
 jc bad_format
disk_read:
 cmp dx,last_lba+2
 ja bad_format
 jb disk_bound
 cmp ax,last_lba
 ja bad_format
disk_bound:
 mov stage,22h
 mov read_lba,ax
 mov read_lba+2,dx
 call read_sector
 jc fail
 ret

; IEEE reflected CRC32, DX:AX internal state, stored between sectors.
include usb_crc.inc

; One strict DOS 8.3 source alias; copy destination always C:\alias.
arguments:
 xor cx,cx
 mov cl,ds:[80h]
 mov si,81h
arg_space:
 test cx,cx
 jz arg_done
 cmp byte ptr [si],' '
 jne arg_name
 inc si
 dec cx
 jmp arg_space
arg_name:
 mov copy_mode,1
 mov di,offset source_name
 mov bx,8
arg_char:
 jcxz arg_end
 lodsb
 dec cx
 cmp al,' '
 je arg_trailing
 cmp al,'.'
 je arg_dot
 cmp al,'a'
 jb arg_upper
 cmp al,'z'
 ja arg_upper
 sub al,32
arg_upper:
 ; Strict aliases keep DOS destination names and messages unambiguous.
 cmp al,'A'
 jb arg_digit
 cmp al,'Z'
 jbe arg_accept
arg_digit:
 cmp al,'0'
 jb arg_extra
 cmp al,'9'
 jbe arg_accept
arg_extra:
 cmp al,'_'
 je arg_accept
 cmp al,'-'
 jne usage
arg_accept:
 test bx,bx
 jz usage
 stosb
 dec bx
 jmp arg_char
arg_dot:
 cmp extension,0
 jne usage
 cmp di,offset source_name
 je usage
 mov extension,1
 mov di,offset source_name+8
 mov bx,3
 jmp arg_char
arg_trailing:
 jcxz arg_end
 lodsb
 dec cx
 cmp al,' '
 jne usage
 jmp arg_trailing
arg_end:
 cmp byte ptr source_name,' '
 je usage
 cmp extension,0
 je make_dest
 cmp byte ptr source_name+8,' '
 je usage
make_dest:
 ; DOS device names remain devices even with an extension.
 mov si,offset reserved_names
 mov bp,5
reserved_name_loop:
 push si
 mov di,offset source_name
 mov cx,8
 repe cmpsb
 pop si
 je usage
 add si,8
 dec bp
 jnz reserved_name_loop
 mov ax,word ptr source_name
 cmp ax,04f43h ; CO
 je reserved_com
 cmp ax,0504ch ; LP
 jne safe_destination
 cmp byte ptr source_name+2,'T'
 je reserved_number
 jmp safe_destination
reserved_com:
 cmp byte ptr source_name+2,'M'
 jne safe_destination
reserved_number:
 cmp byte ptr source_name+3,'1'
 jb safe_destination
 cmp byte ptr source_name+3,'9'
 ja safe_destination
 cmp byte ptr source_name+4,' '
 je usage
safe_destination:
 mov si,offset source_name
 mov di,offset destination+3
 mov cx,8
dest_base:
 lodsb
 cmp al,' '
 je dest_ext
 stosb
 loop dest_base
dest_ext:
 cmp byte ptr source_name+8,' '
 je dest_done
 mov al,'.'
 stosb
 mov si,offset source_name+8
 mov cx,3
dest_ext_loop:
 lodsb
 cmp al,' '
 je dest_done
 stosb
 loop dest_ext_loop
dest_done:
 xor al,al
 stosb
arg_done:
 ret
name_chars:
 lodsb
 cmp al,32
 jb safe_char
 cmp al,126
 jbe name_print
safe_char:
 mov al,'?'
name_print:
 mov dl,al
 mov ah,2
 int 21h
 loop name_chars
 ret
diagnostic_word:
 push ax
 mov dl,' '
 mov ah,2
 int 21h
 pop ax
 call hexword
 ret
unsupported_fs:
 mov dx,offset unsupported_msg2
 jmp error_message
bad_format:
 mov dx,offset format_msg
 jmp error_message
bad_chain:
 mov dx,offset chain_msg
 jmp error_message
not_found:
 mov dx,offset missing_msg
 jmp error_message
usage:
 mov dx,offset usage_msg
 jmp error_message
verify_error:
 mov dx,offset verify_msg
 jmp error_message
dos_error:
 mov dx,offset dos_msg
 jmp error_message
fail:
 mov dx,offset transport_msg
 call puts
 mov ax,result_hi
 call hexword
 mov dx,offset diagnostic_msg
 call puts
 xor ax,ax
 mov al,stage
 call hexword
 xor ax,ax
 mov al,bot_phase
 call diagnostic_word
 xor ax,ax
 mov al,cdb
 call diagnostic_word
 mov ax,read_lba+2
 call diagnostic_word
 mov ax,read_lba
 call diagnostic_word
 mov ax,actual
 call diagnostic_word
 mov dx,offset command_msg
 call puts
 mov si,offset cmd
 mov bp,8
diagnostic_command:
 lodsw
 call diagnostic_word
 dec bp
 jnz diagnostic_command
 mov dx,offset nl
 call puts
 ; Preserve the original failure diagnostics above; recovery is best effort.
 mov dx,offset nl
 cmp stage,10h
 jb transport_exit
 call reset_transport
 mov dx,offset recovery_bad
 jc transport_exit
 mov dx,offset recovery_ok
transport_exit:
 jmp error_message
error_message:
 call puts
 cmp file_open,0
 je error_remove
 mov bx,handle
 mov ah,3eh
 int 21h
error_remove:
 cmp file_created,0
 je error_exit
 mov dx,offset destination
 mov ah,41h
 int 21h
error_exit:
 mov ax,4c01h
 int 21h
finish:
 call puts
 mov ax,4c00h
 int 21h

recovery_ok db 'USB reset recovery completed; failed operation was not resumed.',13,10,'$'
recovery_bad db 'USB reset recovery unavailable/failed; reconnect drive before retry.',13,10,'$'
banner db 'USBFILES R3: read-only USB; copies go to C:. Sizes shown in hex.',13,10,'$'
mounted_msg db 'Mounted FAT (hex) $'
gpt_ok db 'GPT header and partition-array CRCs verified.',13,10,'$'
list_done db 'Root listing complete. USBFILES NAME.EXT copies to C:\NAME.EXT.',13,10,'$'
copy_ok db 'COPY PASS: C: file length and CRC32 verified; USB unchanged.',13,10,'$'
unsupported_msg2 db 'No supported FAT16/FAT32 volume found (512-byte sectors, GPT 128-byte entries).',13,10,'$'
format_msg db 'Invalid partition/filesystem bounds or GPT checksum; stopped.',13,10,'$'
chain_msg db 'Invalid, truncated or overlong FAT chain; stopped.',13,10,'$'
missing_msg db 'File not found in root directory (use displayed 8.3 alias).',13,10,'$'
usage_msg db 'Usage: USBFILES [NAME.EXT] (root 8.3 alias; copies to C:, no overwrite).',13,10,'$'
verify_msg db 'Destination readback mismatch; copy rejected.',13,10,'$'
dos_msg db 'DOS destination error (existing file, disk full or I/O error); stopped.',13,10,'$'
transport_msg db 'USB transport failed: $'
diagnostic_msg db 13,10,'stage phase CDB LBAhi LBAlo length: $'
command_msg db 13,10,'Mailbox command:$'
nl db 13,10,'$'
source_name db 11 dup(' ')
destination db 'C:\',13 dup(0)
copy_mode db 0
extension db 0
file_open db 0
file_created db 0
file_size dw 0,0
file_crc dw 0,0
file_started db 0
reserved_names db 'CON     PRN     AUX     NUL     CLOCK$  '
handle dw 0
include usb_partition_data.inc
current_cluster dw 0,0
current_sector dw 0,0
sectors_left dw 0
sector_index dw 0
entries_left dw 0
chain_budget dw 0
fat_offset dw 0
file_left dw 0,0
basic_guid db 0a2h,0a0h,0d0h,0ebh,0e5h,0b9h,33h,44h,87h,0c0h,68h,0b6h,0b7h,26h,99h,0c7h
efi_guid db 28h,73h,2ah,0c1h,1fh,0f8h,0d2h,11h,0bah,4bh,0,0a0h,0c9h,3eh,0c9h,3bh
sector_copy db 512 dup(0)
gpt_table db 32768 dup(0)
end start
