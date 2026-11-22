; Resident telemetry, version 1. Read with DOS block IOCTL input (4404h).
; Counts wrap at 65536. First failure stays latched for this loaded instance.
diag_begin label byte
 db 'URD1'
 dw diag_end-diag_begin
 dw 1
 diag_crc dw 0
 diag_timeout dw 0
 diag_handshake dw 0
 diag_pid dw 0
 diag_deadlines dw 0
 diag_recoveries dw 0
 diag_read_retries dw 0
 diag_read_recovered dw 0
 diag_rejected dw 0
 diag_first_valid dw 0
 diag_first_error dw 0
 diag_first_phase dw 0
 diag_first_operation dw 0
 diag_first_opcode dw 0
 diag_first_lba dd 0
 diag_first_generation dw 0
 diag_first_mounted dw 0
 diag_recovery_result dw 0ffffh
 diag_end label byte
own_recovery_ok db 0
own_recovery_from dw 0
own_recovery_to dw 0
read_adopt_generation dw 0
read_replayed db 0
mounted_boot db 512 dup(0)

diag_packet_error:
 push ax
 mov ax,result_hi
 cmp ax,12h
 jne diag_not_crc
 inc diag_crc
 jmp diag_packet_counted
diag_not_crc:
 cmp ax,19h
 jne diag_not_timeout
 inc diag_timeout
 jmp diag_packet_counted
diag_not_timeout:
 cmp ax,14h
 jne diag_is_pid
 inc diag_handshake
 jmp diag_packet_counted
diag_is_pid:
 inc diag_pid
diag_packet_counted:
 pop ax
 ; fall through: record first error even if a packet retry succeeds.
diag_first:
 push ax
 cmp diag_first_valid,0
 jne diag_first_done
 mov diag_first_valid,1
 mov ax,result_hi
 mov diag_first_error,ax
 xor ax,ax
 mov al,bot_phase
 mov diag_first_phase,ax
 mov al,operation
 mov diag_first_operation,ax
 mov al,byte ptr cdb
 mov diag_first_opcode,ax
 mov ax,read_lba
 mov word ptr diag_first_lba,ax
 mov ax,read_lba+2
 mov word ptr diag_first_lba+2,ax
 mov ax,word ptr info+8
 mov diag_first_generation,ax
 mov ax,mounted_generation
 mov diag_first_mounted,ax
diag_first_done:
 pop ax
 ret

diagnostic_ioctl:
 cmp byte ptr es:[bx],22
 jb device_short
 cmp word ptr es:[bx+18],diag_end-diag_begin
 jb device_short
 les di,es:[bx+14]
 mov si,offset diag_begin
 mov cx,diag_end-diag_begin
 rep movsb
 mov es,packet_seg
 mov bx,packet_off
 mov word ptr es:[bx+18],diag_end-diag_begin
 jmp device_ok

read_try_recover:
 ; Only a failed READ in this invocation may adopt our own completed reset.
 ; Never reuse this path for write verification or arbitrary generation changes.
 cmp read_replayed,0
 jne read_recovery_reject
 cmp own_recovery_ok,1
 jne read_recovery_reject
 mov ax,own_recovery_from
 cmp ax,mounted_generation
 jne read_recovery_reject
 mov read_replayed,1
 mov own_recovery_ok,0
 call probe_media
 jc read_recovery_reject
 cmp ax,own_recovery_to
 jne read_recovery_reject
 mov read_adopt_generation,ax
 ; Failure diagnostics restored the failed command staging words. Refresh
 ; generation/address fields before issuing validation commands.
 call usb_msc_init
 jc read_recovery_reject
 ; Parser commands may fail/recover too. The final generation comparison must
 ; still match the reset which caused this read to fail.
 call partition_mount
 jc read_recovery_reject
 mov ax,part_start
 cmp ax,word ptr volume_start
 jne read_recovery_reject
 mov ax,part_start+2
 cmp ax,word ptr volume_start+2
 jne read_recovery_reject
 mov ax,total
 cmp ax,word ptr volume_sectors
 jne read_recovery_reject
 mov ax,total+2
 cmp ax,word ptr volume_sectors+2
 jne read_recovery_reject
 push ds
 pop es
 mov si,offset data_buf
 mov di,offset mounted_boot
 mov cx,256
 repe cmpsw
 jne read_recovery_reject
 call probe_media
 jc read_recovery_reject
 cmp ax,read_adopt_generation
 jne read_recovery_reject
 mov mounted_generation,ax
 mov media_invalid,0
 inc diag_read_retries
 ; The original req_lba/count remain intact. Build a fresh READ CBW and fill
 ; the whole private batch again before publishing any bytes to DOS.
 jmp read_attempt
read_recovery_reject:
 inc diag_rejected
 ; The caller checks generation and invalidates changed media. Preserve
 ; ordinary command-failure semantics when no port recovery occurred.
 stc
 ret
