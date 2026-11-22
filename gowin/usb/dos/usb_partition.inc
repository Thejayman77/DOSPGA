; Shared FAT16/FAT32 MBR/GPT mount parser. DS=ES, DF=0. No DOS calls.
; CF=error, AX: 1 malformed, 2 unsupported, 3 transport.
; Successful data_buf retains the selected volume boot sector.
partition_mount:
 mov partition_sp,sp
 mov partition_gpt,0
 mov gpt_pass,0
 mov stage,20h
 mov ax,10
 mov cx,8
 call new_cdb
 mov byte ptr cdb,25h
 call scsi
 jc partition_io_bad
 mov si,offset data_buf
 call be32
 mov last_lba,ax
 mov last_lba+2,dx
 and ax,dx
 cmp ax,0ffffh
 je partition_unsupported
 call be32
 cmp dx,0
 jne partition_unsupported
 cmp ax,512
 jne partition_unsupported
 xor ax,ax
 xor dx,dx
 call partition_read
 mov si,offset data_buf
 mov di,offset sector_copy
 mov cx,256
 rep movsw
 cmp word ptr data_buf+510,0aa55h
 jne partition_bad
 ; Superfloppy first; partition bounds are the whole device.
 mov part_start,0
 mov part_start+2,0
 mov ax,last_lba
 mov dx,last_lba+2
 add ax,1
 adc dx,0
 mov part_count,ax
 mov part_count+2,dx
 call mount
 jnc partition_mounted
 mov si,offset sector_copy+446
 mov cx,4
check_gpt:
 cmp byte ptr [si+4],0eeh
 je gpt
 add si,16
 loop check_gpt
 mov si,offset sector_copy+446
 mov candidate_ptr,si
 mov candidate_left,4
mbr_next:
 mov si,candidate_ptr
 cmp byte ptr [si+4],0
 je mbr_skip
 cmp byte ptr [si+4],5
 je mbr_skip
 cmp byte ptr [si+4],0fh
 je mbr_skip
 cmp byte ptr [si+4],85h
 je mbr_skip
 cmp byte ptr [si],0
 je mbr_flag
 cmp byte ptr [si],80h
 jne mbr_skip
mbr_flag:
 mov ax,[si+8]
 mov dx,[si+10]
 mov part_start,ax
 mov part_start+2,dx
 mov ax,[si+12]
 mov dx,[si+14]
 mov part_count,ax
 mov part_count+2,dx
 call try_partition
 jnc partition_mounted
mbr_skip:
 add candidate_ptr,16
 dec candidate_left
 jnz mbr_next
 jmp partition_unsupported

; Primary GPT: 128-byte entries, at most 256, all CRC checked before use.
gpt:
 mov stage,21h
 mov ax,1
 xor dx,dx
 call partition_read
 cmp word ptr data_buf,4645h
 jne partition_bad
 cmp word ptr data_buf+2,2049h
 jne partition_bad
 cmp word ptr data_buf+4,4150h
 jne partition_bad
 cmp word ptr data_buf+6,5452h
 jne partition_bad
 cmp word ptr data_buf+8,0
 jne partition_bad
 cmp word ptr data_buf+10,1
 jne partition_bad
 cmp word ptr data_buf+14,0
 jne partition_bad
 mov cx,word ptr data_buf+12
 cmp cx,92
 jb partition_bad
 cmp cx,512
 ja partition_bad
 mov ax,word ptr data_buf+16
 mov dx,word ptr data_buf+18
 mov expected_crc,ax
 mov expected_crc+2,dx
 mov word ptr data_buf+16,0
 mov word ptr data_buf+18,0
 call crc_init
 mov si,offset data_buf
 call crc_bytes
 call crc_check
 jc partition_bad
 cmp word ptr data_buf+24,1
 jne partition_bad
 mov ax,word ptr data_buf+26
 or ax,word ptr data_buf+28
 or ax,word ptr data_buf+30
 or ax,word ptr data_buf+20
 or ax,word ptr data_buf+22
 or ax,word ptr data_buf+44
 or ax,word ptr data_buf+46
 or ax,word ptr data_buf+52
 or ax,word ptr data_buf+54
 or ax,word ptr data_buf+76
 or ax,word ptr data_buf+78
 or ax,word ptr data_buf+82
 or ax,word ptr data_buf+86
 jnz partition_bad
 cmp word ptr data_buf+84,128
 jne partition_unsupported
 mov ax,word ptr data_buf+80
 test ax,ax
 jz partition_bad
 cmp ax,256
 ja partition_unsupported
 mov candidate_left,ax
 mov cl,7
 shl ax,cl
 mov table_bytes,ax
 mov ax,word ptr data_buf+40
 mov dx,word ptr data_buf+42
 mov usable_first,ax
 mov usable_first+2,dx
 mov ax,word ptr data_buf+48
 mov dx,word ptr data_buf+50
 mov usable_last,ax
 mov usable_last+2,dx
 cmp dx,last_lba+2
 ja partition_bad
 jb gpt_last_ok
 cmp ax,last_lba
 jae partition_bad
 gpt_last_ok:
 mov ax,word ptr data_buf+72
 mov dx,word ptr data_buf+74
 mov table_lba,ax
 mov table_lba+2,dx
 cmp dx,0
 jne gpt_table_start
 cmp ax,2
 jb partition_bad
gpt_table_start:
 ; Table end must precede first usable LBA, without arithmetic wrap.
 mov bx,table_bytes
 add bx,511
 mov cl,9
 shr bx,cl
 add ax,bx
 adc dx,0
 jc partition_bad
 cmp dx,usable_first+2
 ja partition_bad
 jb gpt_table_ok
 cmp ax,usable_first
 ja partition_bad
gpt_table_ok:
 mov ax,word ptr data_buf+88
 mov dx,word ptr data_buf+90
 mov expected_crc,ax
 mov expected_crc+2,dx
 mov table_dest,offset gpt_table
 mov ax,table_bytes
 mov table_left,ax
 call crc_init
gpt_read_table:
 mov ax,table_lba
 mov dx,table_lba+2
 call partition_read
 mov cx,table_left
 cmp cx,512
 jbe table_chunk
 mov cx,512
table_chunk:
 mov chunk,cx
 mov si,offset data_buf
 call crc_bytes
 mov si,offset data_buf
 mov di,table_dest
 mov cx,chunk
 rep movsb
 mov table_dest,di
 mov ax,chunk
 sub table_left,ax
 add table_lba,1
 adc table_lba+2,0
 cmp table_left,0
 jne gpt_read_table
 call crc_check
 jc partition_bad
 mov partition_gpt,1
 mov candidate_ptr,offset gpt_table
gpt_next:
 mov si,candidate_ptr
 xor ax,ax
 mov cx,8
 mov di,si
guid_nonzero:
 or ax,[di]
 add di,2
 loop guid_nonzero
 test ax,ax
 jz gpt_skip
 ; Prefer data partitions; only try EFI system partitions on a second pass.
 push si
 mov di,offset basic_guid
 cmp gpt_pass,0
 je guid_compare
 mov di,offset efi_guid
guid_compare:
 mov cx,16
 repe cmpsb
 pop si
 jne gpt_skip
gpt_type_ok:
 mov ax,[si+36]
 or ax,[si+38]
 or ax,[si+44]
 or ax,[si+46]
 jnz gpt_skip
 mov ax,[si+32]
 mov dx,[si+34]
 cmp dx,usable_first+2
 jb partition_bad
 ja gpt_first_ok
 cmp ax,usable_first
 jb partition_bad
gpt_first_ok:
 mov part_start,ax
 mov part_start+2,dx
 mov ax,[si+40]
 mov dx,[si+42]
 cmp dx,usable_last+2
 ja partition_bad
 jb gpt_end_ok
 cmp ax,usable_last
 ja partition_bad
gpt_end_ok:
 sub ax,part_start
 sbb dx,part_start+2
 jc partition_bad
 add ax,1
 adc dx,0
 jc partition_bad
 mov part_count,ax
 mov part_count+2,dx
 call try_partition
 jnc partition_mounted
gpt_skip:
 add candidate_ptr,128
 dec candidate_left
 jnz gpt_next
 cmp gpt_pass,0
 jne partition_unsupported
 inc gpt_pass
 mov candidate_ptr,offset gpt_table
 mov ax,table_bytes
 mov cl,7
 shr ax,cl
 mov candidate_left,ax
 jmp gpt_next

try_partition:
 mov ax,part_start
 mov dx,part_start+2
 mov bx,ax
 or bx,dx
 jz mount_bad
 mov bx,part_count
 or bx,part_count+2
 jz mount_bad
 add ax,part_count
 adc dx,part_count+2
 jc mount_bad
 sub ax,1
 sbb dx,0
 cmp dx,last_lba+2
 ja mount_bad
 jb partition_bound_ok
 cmp ax,last_lba
 ja mount_bad
partition_bound_ok:
 mov ax,part_start
 mov dx,part_start+2
 call partition_read
 call mount
 ret

; Validate BPB and derive bounded FAT/data geometry; CF means unsupported/bad.
mount:
 cmp word ptr data_buf+510,0aa55h
 jne mount_bad
 cmp word ptr data_buf+11,512
 jne mount_bad
 mov al,data_buf+13
 test al,al
 jz mount_bad
 mov ah,al
 dec ah
 test al,ah
 jnz mount_bad
 xor ah,ah
 mov spc,ax
 mov ax,word ptr data_buf+14
 test ax,ax
 jz mount_bad
 mov reserved,ax
 mov al,data_buf+16
 cmp al,1
 jb mount_bad
 cmp al,2
 ja mount_bad
 xor ah,ah
 mov fats,ax
 mov ax,word ptr data_buf+17
 mov root_entries,ax
 add ax,15
 jc mount_bad
 shr ax,4
 mov root_sectors,ax
 mov ax,word ptr data_buf+19
 xor dx,dx
 test ax,ax
 jnz total_ready
 mov ax,word ptr data_buf+32
 mov dx,word ptr data_buf+34
total_ready:
 mov total,ax
 mov total+2,dx
 cmp dx,part_count+2
 ja mount_bad
 jb total_bound
 cmp ax,part_count
 ja mount_bad
total_bound:
 mov ax,word ptr data_buf+22
 xor dx,dx
 test ax,ax
 jnz fatsz_ready
 mov ax,word ptr data_buf+36
 mov dx,word ptr data_buf+38
fatsz_ready:
 mov fat_size,ax
 mov fat_size+2,dx
 mov bx,ax
 or bx,dx
 jz mount_bad
 cmp fats,2
 jne one_fat
 shl ax,1
 rcl dx,1
 jc mount_bad
one_fat:
 add ax,reserved
 adc dx,0
 jc mount_bad
 mov root_start,ax
 mov root_start+2,dx
 add ax,root_sectors
 adc dx,0
 jc mount_bad
 mov data_start,ax
 mov data_start+2,dx
 mov bx,total
 mov cx,total+2
 sub bx,ax
 sbb cx,dx
 jc mount_bad
 mov ax,bx
 mov dx,cx
 mov bx,spc
count_clusters:
 cmp bx,1
 je clusters_ready
 shr dx,1
 rcr ax,1
 shr bx,1
 jmp count_clusters
clusters_ready:
 mov clusters,ax
 mov clusters+2,dx
 test dx,dx
 jnz fat32_mount
 cmp ax,4085
 jb mount_bad
 cmp ax,65525
 jae fat32_mount
 mov fat_type,16
 cmp word ptr data_buf+22,0
 je mount_bad
 cmp root_entries,0
 je mount_bad
 jmp fat_geometry
fat32_mount:
 mov fat_type,32
 cmp dx,0fffh
 ja mount_bad
 cmp word ptr data_buf+22,0
 jne mount_bad
 cmp root_entries,0
 jne mount_bad
 cmp word ptr data_buf+42,0
 jne mount_bad
 mov ax,word ptr data_buf+44
 mov dx,word ptr data_buf+46
 and dx,0fffh
 mov root_cluster,ax
 mov root_cluster+2,dx
 call valid_cluster
 jc mount_bad
fat_geometry:
 ; FAT must contain entries 0,1 and every data cluster.
 mov ax,clusters
 mov dx,clusters+2
 add ax,2
 adc dx,0
 mov cx,8
 cmp fat_type,16
 je fat_capacity
 mov cx,7
fat_capacity:
 mov bx,1
 shl bx,cl
 dec bx
 add ax,bx
 adc dx,0
fat_divide:
 shr dx,1
 rcr ax,1
 loop fat_divide
 cmp dx,fat_size+2
 ja mount_bad
 jb fat_space_ok
 cmp ax,fat_size
 ja mount_bad
fat_space_ok:
 mov ax,reserved
 xor dx,dx
 mov fat_start,ax
 mov fat_start+2,dx
 cmp fat_type,32
 jne mount_good
 mov ax,word ptr data_buf+40
 test ax,80h
 jz mount_good
 and ax,15
 cmp ax,fats
 jae mount_bad
 test ax,ax
 jz mount_good
 mov ax,fat_size
 mov dx,fat_size+2
 add fat_start,ax
 adc fat_start+2,dx
mount_good:
 clc
 ret
mount_bad:
 stc
 ret

partition_mounted:
 clc
 ret
partition_bad:
 mov ax,1
 jmp partition_abort
partition_unsupported:
 mov ax,2
 jmp partition_abort
partition_io_bad:
 mov ax,3
partition_abort:
 mov sp,partition_sp
 stc
 ret
partition_read:
 cmp dx,last_lba+2
 ja partition_bad
 jb partition_disk_bound
 cmp ax,last_lba
 ja partition_bad
partition_disk_bound:
 mov stage,22h
 mov read_lba,ax
 mov read_lba+2,dx
 call read_sector
 jc partition_io_bad
 ret

valid_cluster:
 cmp fat_type,16
 jne valid32_reserved
 test dx,dx
 jnz invalid_cluster
 cmp ax,0fff0h
 jae invalid_cluster
 jmp valid_min
valid32_reserved:
 cmp dx,0fffh
 jb valid_min
 ja invalid_cluster
 cmp ax,0fff0h
 jae invalid_cluster
valid_min:
 test dx,dx
 jnz cluster_min_ok
 cmp ax,2
 jb invalid_cluster
cluster_min_ok:
 push ax
 push dx
 sub ax,2
 sbb dx,0
 cmp dx,clusters+2
 ja invalid_pop
 jb valid_pop
 cmp ax,clusters
 jae invalid_pop
valid_pop:
 pop dx
 pop ax
 clc
 ret
invalid_pop:
 pop dx
 pop ax
invalid_cluster:
 stc
 ret
partition_sp dw 0
partition_gpt db 0
