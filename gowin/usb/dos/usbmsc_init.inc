; Callable USB MSC initialization; no DOS calls.
; DS=ES=data segment, DF clear, timer interrupts running.
; Clobbers general registers; CF reports failure. Hardware owns bulk toggles.
; Caller must exclusively own the mailbox for the whole operation.
usb_msc_init:
 mov dx,027ah
 in ax,dx
 cmp ax,1
 jne usb_init_bad
 mov dx,0270h
 in ax,dx
 test ax,1
 jnz usb_init_bad
 mov byte ptr stage,1
 mov word ptr cmd,3
 mov word ptr cmd+4,10
 call submit
 jc usb_init_bad
 cmp word ptr actual,10
 jne usb_init_bad
 mov di,offset info
 mov cx,10
 call getbuf
 test byte ptr info,1
 jz usb_init_bad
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
IFDEF USB_INIT_SINGLE_REQUEST
 ; Fresh-attach diagnostic: exactly one request, with local toggles DATA0.
 ; 1 = BOT reset; 2 = CLEAR_HALT IN; 3 = CLEAR_HALT OUT.
 mov word ptr cmd+8,0
 mov word ptr cmd+12,0
 xor ax,ax
 IF USB_INIT_SINGLE_REQUEST EQ 1
 mov word ptr cmd+6,0ff21h
 mov al,info+1
 ELSE
 mov word ptr cmd+6,0102h
 IF USB_INIT_SINGLE_REQUEST EQ 2
 mov al,inep
 or al,80h
 ELSE
 mov al,outep
 ENDIF
 ENDIF
 mov word ptr cmd+10,ax
 call control_zero
 jc usb_init_bad
ELSE
IFDEF USB_INIT_RESET_COUNT
 ; Diagnostic only: zero requires a freshly enumerated device, no prior BOT
 ; client, and initial DATA0 software toggles. Never use it for recovery.
 REPT USB_INIT_RESET_COUNT
 call reset_transport
 jc usb_init_bad
 ENDM
ELSE
 ; Require generation-bound hardware toggle ownership; never reset merely
 ; because a different BIOS/DOS client is opening the same device.
 mov word ptr cmd,3
 mov word ptr cmd+4,76
 mov word ptr cmd+6,4352h
 call submit
 jc usb_init_bad
 cmp actual,0a501h
 jne usb_init_bad
ENDIF
ENDIF
 ; GET_MAX_LUN: STALL means only LUN zero; all other errors abort.
 mov byte ptr stage,3
 mov word ptr cmd+6,0fea1h
 mov word ptr cmd+8,0
 mov word ptr cmd+12,0
 xor ax,ax
 mov al,info+1
 mov word ptr cmd+10,ax
 mov word ptr cmd+4,1
 call control_command
 jc maxlun_error
 cmp word ptr actual,1
 jne usb_init_bad
 mov di,offset maxlun
 mov cx,1
 call getbuf
 jmp usb_init_ok
maxlun_error:
 cmp word ptr result_hi,001eh
 jne usb_init_bad
 mov maxlun,0
 jmp usb_init_ok
usb_init_ok:
 clc
 ret
usb_init_bad:
 stc
 ret
