; Diagnostic only; four binaries use identical code/instrumentation.
; AB_CFG_HISTORY/AB_CFG_DELAY differ only in these initial bytes; targets in UOUTCFG.
ab_history db AB_CFG_HISTORY
ab_delay db AB_CFG_DELAY
ab_delay_calls dw 0
ab_delay_units dw 0
ab_delay_start_tick dw 0
ab_delay_start_pit dw 0
ab_delay_end_tick dw 0
ab_delay_end_pit dw 0
ab_after_cbw:
 cmp byte ptr cdb,2ah
 jne ab_no_delay
 cmp ab_delay,0
 je ab_no_delay
 pusha
 inc ab_delay_calls
 call log_clock
 mov ab_delay_start_tick,bx
 mov ab_delay_start_pit,ax
 mov si,ax
 ; Board mode3 PIT decrements twice/inputclock; 1202727.27Hz input.
 ; 12028 counter units => 5.0003ms. Latch only; never reprogram PIT.
 mov di,12028
 mov bp,0ffffh
ab_delay_loop:
 call log_clock
 mov ab_delay_end_tick,bx
 mov ab_delay_end_pit,ax
 mov dx,si
 sub dx,ax
 mov si,ax
 add ab_delay_units,dx
 cmp dx,di
 jae ab_delay_ok
 sub di,dx
 sub bx,ab_delay_start_tick
 cmp bx,2
 jae ab_delay_bad
 dec bp
 jnz ab_delay_loop
ab_delay_bad:
 popa
 mov result_hi,0ff50h
 stc
 ret
ab_delay_ok:
 popa
ab_no_delay:
 clc
 ret
ab_dump:
 mov dx,offset ab_info
 call puts
 xor ax,ax
 mov al,ab_history
 call hexword
 mov al,ab_delay
 xor ah,ah
 call hexword
 mov ax,ab_delay_calls
 call hexword
 mov ax,ab_delay_units
 call hexword
 mov ax,ab_delay_start_tick
 call hexword
 mov ax,ab_delay_start_pit
 call hexword
 mov ax,ab_delay_end_tick
 call hexword
 mov ax,ab_delay_end_pit
 call hexword
 mov dx,offset nl
 call puts
 ret
ab_check_guards:
 mov read_lba,TARGET_LO
 mov read_lba+2,TARGET_HI
 mov expected_ptr,offset original
 call ab_one_guard
 jc ab_guards_done
 add read_lba,2
 adc read_lba+2,0
 mov expected_ptr,offset original+1024
 call ab_one_guard
ab_guards_done:
 ret
ab_one_guard:
 call read_sector
 jc ab_guard_done
 mov si,expected_ptr
 mov di,offset data_buf
 mov cx,256
 repe cmpsw
 je ab_guard_ok
 mov result_hi,0ff31h
 stc
 ret
ab_guard_ok:
 clc
ab_guard_done:
 ret
ab_info db 'AB history/delay/calls/PITunits/startTick/PIT/endTick/PIT: $'
ab_recovered db 'RECOVERED: reset complete and both guards verified; batch may continue.',13,10,'$'
ab_aborted db 'ABORT BATCH: precondition, recovery, or guard failure. Status: $'
