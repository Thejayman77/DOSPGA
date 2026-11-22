; 80186 USB read-only capacity/sector/partition diagnostic. LUN 0 only; never writes disk sectors.
; One mailbox command per bulk packet, persistent endpoint toggles, bounded
; NAK/duplicate retries. Reset recovery before each invocation makes reruns safe.
.186
.model tiny
.code
org 100h
start:
 cld
 push cs
 pop ds
 push cs
 pop es
 mov dx,027ah
 in ax,dx
 cmp ax,1
 jne fail
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz fail
 mov byte ptr stage,1
 mov word ptr cmd,3
 mov word ptr cmd+4,10
 call submit
 jc fail
 cmp word ptr actual,10
 jne fail
 mov di,offset info
 mov cx,10
 call getbuf
 test byte ptr info,1
 jz fail
 mov ax,word ptr info+8
 mov word ptr cmd+14,ax
 mov al,info
 shr al,1
 xor ah,ah
 shl ax,2
 mov base,ax
 mov al,info+2
 and al,15
 mov inep,al
 mov al,info+2
 shr al,4
 mov outep,al
 mov al,info+3
 and al,7fh
 mov inmps,al
 mov ax,word ptr info+3
 shr ax,7
 and al,7fh
 mov outmps,al
 mov ax,word ptr info+4
 shr ax,6
 and al,7fh
 mov ctlmps,al
 ; BOT reset, then CLEAR_FEATURE(HALT) IN and OUT, resetting both toggles.
 mov byte ptr stage,2
 mov word ptr cmd+6,0ff21h
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov word ptr cmd+6,0102h
 mov al,inep
 or al,80h
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov al,outep
 xor ah,ah
 mov word ptr cmd+10,ax
 call control_zero
 jc fail
 mov intoggle,0
 mov outtoggle,0
 ; GET_MAX_LUN: STALL means only LUN zero; all other errors abort.
 mov byte ptr stage,3
 mov word ptr cmd+6,0fea1h
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 mov word ptr cmd+4,1
 call control_command
 jc maxlun_error
 cmp word ptr actual,1
 jne fail
 mov di,offset maxlun
 mov cx,1
 call getbuf
 jmp scan
maxlun_error:
 cmp word ptr result_hi,001eh
 jne fail
 mov maxlun,0
scan:
 mov byte ptr stage,10h
 mov ax,6
 mov cx,36
 call new_cdb
 mov byte ptr cdb,12h
 mov byte ptr cdb+4,36
 call scsi
 jc fail
 mov dx,offset id_msg
 call puts
 mov si,offset data_buf+8
 mov cx,28
print_id:
 lodsb
 cmp al,32
 jb substitute
 cmp al,126
 jbe printable
substitute: mov al,'.'
printable:
 mov dl,al
 mov ah,2
 int 21h
 loop print_id
 mov dx,offset nl
 call puts
 mov stage,11h
 mov ax,10
 mov cx,8
 call new_cdb
 mov byte ptr cdb,25h
 call scsi
 jc fail
 mov si,offset data_buf
 call be32
 mov last_lba,ax
 mov last_lba+2,dx
 mov dx,offset capacity_msg
 call puts
 mov si,offset last_lba
 call hex32
 mov dx,offset block_msg
 call puts
 mov si,offset data_buf+4
 call be32
 mov block_size,ax
 mov block_size+2,dx
 mov si,offset block_size
 call hex32
 mov dx,offset nl
 call puts
 cmp word ptr last_lba,0ffffh
 jne check_size
 cmp word ptr last_lba+2,0ffffh
 je capacity16
check_size:
 cmp word ptr block_size,512
 jne unsupported
 cmp word ptr block_size+2,0
 jne unsupported
 mov stage,12h
 mov word ptr read_lba,0
 mov word ptr read_lba+2,0
 call read_twice
 jc fail
 mov dx,offset sector_msg
 call puts
 ; Recognize a plausible FAT BPB before interpreting bootstrap bytes as MBR.
 call fat_bpb
 jnc superfloppy
 cmp word ptr data_buf+510,0aa55h
 jne no_signature
 mov si,offset data_buf+446
 mov part_no,1
 mov selected,0
partition_loop:
 push si
 mov dx,offset part_msg
 call puts
 mov al,part_no
 call hexbyte
 mov dx,offset type_msg
 call puts
 mov al,[si+4]
 call hexbyte
 mov dx,offset start_msg
 call puts
 add si,8
 call hex32
 mov dx,offset count_msg
 call puts
 add si,4
 call hex32
 mov dx,offset nl
 call puts
 pop si
 ; Do not treat GPT's protective MBR as a filesystem partition.
 cmp byte ptr [si+4],0eeh
 je protective
 cmp byte ptr [si+4],5
 je part_next
 cmp byte ptr [si+4],0fh
 je part_next
 cmp byte ptr [si+4],85h
 je part_next
 cmp byte ptr [si+4],0
 je part_next
 cmp byte ptr [si],0
 je bootflag_ok
 cmp byte ptr [si],80h
 jne part_next
bootflag_ok:
 mov ax,[si+8]
 mov dx,[si+10]
 mov bx,ax
 or bx,dx
 jz part_next
 mov bx,[si+12]
 or bx,[si+14]
 jz part_next
 add ax,[si+12]
 adc dx,[si+14]
 jc part_next
 sub ax,1
 sbb dx,0
 cmp dx,last_lba+2
 ja part_next
 jb valid_partition
 cmp ax,last_lba
 ja part_next
valid_partition:
 cmp selected,0
 jne part_next
 mov ax,[si+8]
 mov read_lba,ax
 mov ax,[si+10]
 mov read_lba+2,ax
 mov selected,1
 jmp part_next
protective:
 mov gpt_seen,1
part_next:
 add si,16
 inc part_no
 cmp part_no,5
 jne partition_loop
 cmp gpt_seen,0
 jne gpt_notice
 cmp selected,0
 je no_partition
 mov stage,13h
 call read_twice
 jc fail
 mov dx,offset partition_read_msg
 call puts
 call fat_bpb
 jc unknown_bpb
 jmp show_bpb
superfloppy:
 mov dx,offset super_msg
 call puts
show_bpb:
 mov dx,offset bpb_msg
 call puts
 xor ax,ax
 mov al,data_buf+13
 call hexword
 mov dl,' '
 mov ah,2
 int 21h
 mov ax,word ptr data_buf+14
 call hexword
 mov dl,' '
 mov ah,2
 int 21h
 xor ax,ax
 mov al,data_buf+16
 call hexword
 mov dx,offset nl
 call puts
 jmp success
unknown_bpb: mov dx,offset unknown_msg
 jmp note_success
gpt_notice: mov dx,offset gpt_msg
 jmp note_success
no_signature: mov dx,offset signature_msg
 jmp note_success
no_partition: mov dx,offset no_part_msg
note_success:
 call puts
success:
 mov dx,offset pass_msg
 call puts
 mov ax,4c00h
 int 21h
capacity16: mov dx,offset cap16_msg
 jmp limited
unsupported: mov dx,offset unsupported_msg
limited:
 call puts
 mov ax,4c02h
 int 21h
fail:
 mov dx,offset fail_msg
 call puts
 mov al,stage
 call hexbyte
 mov dx,offset result_msg
 call puts
 mov ax,result_hi
 call hexword
 mov dl,' '
 mov ah,2
 int 21h
 mov ax,actual
 call hexword
 mov dx,offset sense_msg
 call puts
 mov al,sense_key
 call hexbyte
 mov dl,' '
 mov ah,2
 int 21h
 mov al,sense_asc
 call hexbyte
 mov dl,' '
 mov ah,2
 int 21h
 mov al,sense_ascq
 call hexbyte
 mov dx,offset nl
 call puts
 mov ax,4c01h
 int 21h

; Read a 512-byte sector twice, comparing every byte, without a disk write.
read_twice:
 call read_sector
 jc twice_done
 mov si,offset data_buf
 mov di,offset saved_sector
 mov cx,256
 rep movsw
 call read_sector
 jc twice_done
 mov si,offset data_buf
 mov di,offset saved_sector
 mov cx,256
 repe cmpsw
 je twice_ok
 mov result_hi,0ff30h
 stc
 ret
twice_ok: clc
twice_done: ret
read_sector:
 mov ax,10
 mov cx,512
 call new_cdb
 mov byte ptr cdb,28h
 mov ax,read_lba+2
 xchg al,ah
 mov word ptr cdb+2,ax
 mov ax,read_lba
 xchg al,ah
 mov word ptr cdb+4,ax
 mov byte ptr cdb+8,1
 call scsi
 ret
; AX=CDB length, CX=expected IN bytes; clear all CDB and CBW reserved bytes.
new_cdb:
 mov byte ptr wrapper+14,al
 mov word ptr wrapper+8,cx
 mov di,offset cdb
 xor ax,ax
 mov cx,8
 rep stosw
 ret
; Up to three attempts; obtain REQUEST SENSE after a valid command-failed CSW.
scsi:
 mov attempts,3
scsi_again:
 call bot
 jnc scsi_done
 cmp result_hi,0fe01h
 je scsi_sense
 stc
 ret
scsi_sense:
 mov si,offset wrapper+8
 mov di,offset saved_command
 mov cx,23
 rep movsb
 mov ax,6
 mov cx,18
 call new_cdb
 mov byte ptr cdb,3
 mov byte ptr cdb+4,18
 call bot
 jc scsi_done
 mov al,data_buf
 and al,7fh
 cmp al,70h
 je fixed_sense
 cmp al,71h
 je fixed_sense
 cmp al,72h
 je descriptor_sense
 cmp al,73h
 je descriptor_sense
 mov result_hi,0ff21h
 stc
 ret
descriptor_sense:
 mov al,data_buf+1
 and al,15
 mov sense_key,al
 mov al,data_buf+2
 mov sense_asc,al
 mov al,data_buf+3
 mov sense_ascq,al
 jmp restore_command
fixed_sense:
 mov al,data_buf+2
 and al,15
 mov sense_key,al
 mov al,data_buf+12
 mov sense_asc,al
 mov al,data_buf+13
 mov sense_ascq,al
restore_command:
 mov si,offset saved_command
 mov di,offset wrapper+8
 mov cx,23
 rep movsb
 dec attempts
 jnz scsi_again
 mov result_hi,0fe01h
 stc
scsi_done: ret

; CBW + data IN + CSW, endpoint toggles persist across commands.
bot:
 inc word ptr wrapper+4
 adc word ptr wrapper+6,0
 mov si,offset wrapper
 mov remaining,31
send_cbw:
 xor cx,cx
 mov cl,outmps
 cmp cx,remaining
 jbe out_count
 mov cx,remaining
out_count:
 mov packet_len,cx
 call putbuf
 mov operation,2
 mov al,outep
 mov endpoint,al
 mov al,outmps
 mov mps,al
 mov al,outtoggle
 mov toggle,al
 call bulk_packet
 jc bot_bad
 mov ax,actual
 cmp ax,packet_len
 jne bot_protocol
 xor outtoggle,1
 sub remaining,ax
 jnz send_cbw
 mov di,offset data_buf
 mov ax,word ptr wrapper+8
 mov remaining,ax
 call receive
 jnc data_complete
 cmp result_hi,001eh
 jne bot_bad
 call clear_in
 jc bot_bad
data_complete:
 mov ax,received
 mov data_received,ax
 mov csw_retry,1
get_csw:
 mov di,offset csw
 mov remaining,13
 call receive
 jnc check_csw
 cmp result_hi,001eh
 jne bot_bad
 dec csw_retry
 js bot_bad
 call clear_in
 jc bot_bad
 jmp get_csw
check_csw:
 cmp received,13
 jne bot_protocol
 cmp word ptr csw,5355h
 jne bot_protocol
 cmp word ptr csw+2,5342h
 jne bot_protocol
 mov ax,word ptr wrapper+4
 cmp word ptr csw+4,ax
 jne bot_protocol
 mov ax,word ptr wrapper+6
 cmp word ptr csw+6,ax
 jne bot_protocol
 cmp word ptr csw+10,0
 jne bot_protocol
 mov ax,word ptr csw+8
 cmp ax,word ptr wrapper+8
 ja bot_protocol
 cmp byte ptr csw+12,1
 je command_failed
 cmp byte ptr csw+12,0
 jne bot_protocol
 test ax,ax
 jnz bot_protocol
 mov ax,data_received
 cmp ax,word ptr wrapper+8
 jne bot_protocol
 clc
 ret
command_failed:
 mov result_hi,0fe01h
bot_bad: stc
 ret
bot_protocol:
 mov result_hi,0ff20h
 stc
 ret
clear_in:
 mov word ptr cmd+6,0102h
 xor ax,ax
 mov al,inep
 or al,80h
 mov word ptr cmd+10,ax
 call control_zero
 jc clear_done
 mov intoggle,0
clear_done: ret

; Big-endian dword at DS:SI -> DX:AX, SI advances.
be32:
 lodsw
 xchg al,ah
 mov dx,ax
 lodsw
 xchg al,ah
 ret
hex32:
 push ax
 mov ax,[si+2]
 call hexword
 mov ax,[si]
 call hexword
 pop ax
 ret
; Plausibility check only: not a FAT type determination or filesystem mount.
fat_bpb:
 cmp word ptr data_buf+510,0aa55h
 jne bpb_bad
 cmp byte ptr data_buf,0e9h
 je jump_ok
 cmp byte ptr data_buf,0ebh
 jne bpb_bad
 cmp byte ptr data_buf+2,90h
 jne bpb_bad
jump_ok:
 cmp word ptr data_buf+11,512
 jne bpb_bad
 mov al,data_buf+13
 test al,al
 jz bpb_bad
 mov ah,al
 dec ah
 test al,ah
 jnz bpb_bad
 cmp word ptr data_buf+14,0
 je bpb_bad
 cmp byte ptr data_buf+16,1
 je bpb_ok
 cmp byte ptr data_buf+16,2
 jne bpb_bad
bpb_ok: clc
 ret
bpb_bad: stc
 ret
; Receive a data/CSW transfer; short packet terminates it. DS:DI destination.
receive:
 mov received,0
recv_next:
 xor cx,cx
 mov cl,inmps
 cmp cx,remaining
 jbe in_count
 mov cx,remaining
in_count:
 mov packet_len,cx
 mov operation,1
 mov al,inep
 mov endpoint,al
 mov al,inmps
 mov mps,al
 mov al,intoggle
 mov toggle,al
 call bulk_packet
 jc recv_done
 xor intoggle,1
 mov cx,actual
 add received,cx
 sub remaining,cx
 call getbuf
 mov ax,actual
 cmp ax,packet_len
 jb recv_ok
 cmp remaining,0
 jne recv_next
recv_ok: clc
recv_done: ret

; Preserve payload pointer and retry the identical packet on NAK/duplicate.
bulk_packet:
 push si
 push di
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 mov retry_tick,ax
 push ds
 pop es
bulk_retry:
 mov ax,base
 xor bx,bx
 mov bl,operation
 or ax,bx
 mov bl,endpoint
 shl bx,9
 or ax,bx
 xor bx,bx
 mov bl,toggle
 shl bx,13
 or ax,bx
 mov cmd,ax
 xor ax,ax
 mov al,mps
 shr ax,2
 mov cmd+2,ax
 mov ax,packet_len
 mov cmd+4,ax
 call submit
 jc bulk_done
 test word ptr result_hi,0300h
 jz bulk_ok
 mov ax,0040h
 mov es,ax
 mov ax,es:[006ch]
 sub ax,retry_tick
 push ds
 pop es
 cmp ax,73
 jb bulk_retry
 mov result_hi,0ff02h
 stc
 jmp bulk_done
bulk_ok: clc
bulk_done:
 pop di
 pop si
 ret
control_zero:
 mov word ptr cmd+4,0
control_command:
 mov ax,base
 mov cmd,ax
 xor ax,ax
 mov al,ctlmps
 shr ax,2
 mov cmd+2,ax
 call submit
 ret

; Submit all eight staging words. CF on error/timeout. Status flags retained.
submit:
 mov actual,0
 mov result_hi,0
 push si
 mov si,offset cmd
 mov dx,0260h
 mov cx,8
stage_words:
 lodsw
 out dx,ax
 add dx,2
 loop stage_words
 mov ax,1
 out dx,ax
 mov ax,0040h
 mov es,ax
 mov bx,es:[006ch]
wait_command:
 in ax,dx
 test ax,1
 jnz waiting
 test ax,2
 jnz complete
waiting:
 mov ax,es:[006ch]
 sub ax,bx
 cmp ax,37
 jb wait_command
 mov result_hi,0ff01h
 stc
 jmp submit_done
complete:
 mov dx,0272h
 in ax,dx
 mov actual,ax
 add dx,2
 in ax,dx
 mov result_hi,ax
 test al,al
 jnz submit_bad
 clc
 jmp submit_done
submit_bad: stc
submit_done:
 push ds
 pop es
 pop si
 ret
; Copy CX bytes, mailbox offset zero. SI/DI advance, other registers clobbered.
putbuf:
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
putbyte:
 lodsb
 xor ah,ah
 out dx,ax
 loop putbyte
 ret
getbuf:
 jcxz get_done
 mov dx,0276h
 xor ax,ax
 out dx,ax
 mov dx,0278h
getbyte:
 in ax,dx
 stosb
 loop getbyte
get_done: ret
puts:
 mov ah,9
 int 21h
 ret
hexword:
 push ax
 mov al,ah
 call hexbyte
 pop ax
hexbyte:
 push ax
 shr al,4
 call nibble
 pop ax
 and al,15
nibble:
 cmp al,10
 jb digit
 add al,7
digit:
 add al,'0'
 mov dl,al
 mov ah,2
 int 21h
 ret
cmd dw 8 dup(0)
info db 10 dup(0)
base dw 0
inep db 0
outep db 0
inmps db 0
outmps db 0
ctlmps db 0
intoggle db 0
outtoggle db 0
operation db 0
endpoint db 0
mps db 0
toggle db 0
stage db 0
maxlun db 0
actual dw 0
result_hi dw 0
remaining dw 0
received dw 0
packet_len dw 0
retry_tick dw 0
wrapper db 55h,53h,42h,43h,0,0,0,0,0,0,0,0,80h,0,6
cdb db 16 dup(0)
data_buf db 512 dup(0)
saved_sector db 512 dup(0)
csw db 13 dup(0)
saved_command db 23 dup(0)
attempts db 0
csw_retry db 0
data_received dw 0
sense_key db 0
sense_asc db 0
sense_ascq db 0
last_lba dw 0,0
block_size dw 0,0
read_lba dw 0,0
part_no db 0
selected db 0
gpt_seen db 0
id_msg db 'USB identification: $'
capacity_msg db 'Capacity (hex): last LBA $'
block_msg db ', bytes/block $'
sector_msg db 'Sector 0: two identical 512-byte reads.',13,10,'$'
part_msg db 'Partition $'
type_msg db ' type $'
start_msg db ' start $'
count_msg db ' sectors $'
partition_read_msg db 'First usable partition boot sector: two identical reads.',13,10,'$'
super_msg db 'Sector 0 has a plausible FAT BPB (unpartitioned volume).',13,10,'$'
bpb_msg db 'FAT BPB (hex): sectors/cluster reserved FATs: $'
unknown_msg db 'Boot sector is not a recognized FAT BPB; no filesystem mounted.',13,10,'$'
gpt_msg db 'GPT protective MBR detected; GPT parsing is a later step.',13,10,'$'
signature_msg db 'Sector 0 has no 55AA signature; raw reads succeeded.',13,10,'$'
no_part_msg db 'No usable primary MBR partition found.',13,10,'$'
cap16_msg db 'READ CAPACITY(16) needed; sector test not run.',13,10,'$'
unsupported_msg db 'Non-512-byte media; sector test not run.',13,10,'$'
pass_msg db 'USB SCAN PASS: capacity and repeated sector reads; no writes.',13,10,'$'
fail_msg db 'USB SCAN FAIL stage $'
result_msg db ' result/length $'
sense_msg db ' sense $'
nl db 13,10,'$'
end start
