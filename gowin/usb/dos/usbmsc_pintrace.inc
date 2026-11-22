; Local queries only. Physical pin trace is frozen while ordinary WRITE runs.
IFDEF USB_PIN_SEGMENTS
 PIN_SIGNATURE equ 0a900h
ELSE
 PIN_SIGNATURE equ 0a800h
ENDIF
pin_query:
 mov word ptr cmd,3
 mov word ptr cmd+2,0
 mov word ptr cmd+6,4352h
 call submit
 ret
pin_capability:
 mov word ptr cmd+4,75
 call pin_query
 jc pin_cap_done
 mov ax,actual
 and ax,0ff00h
 cmp ax,PIN_SIGNATURE
 je pin_cap_ok
 mov result_hi,0ff44h
 stc
 ret
pin_cap_ok:
 clc
pin_cap_done:
 ret
pin_arm_capture:
 mov word ptr cmd+4,73
 call pin_query
 ret
pin_dump:
 pusha
 push word ptr actual
 push word ptr result_hi
 mov word ptr cmd+4,75
 call pin_query
 pushf
 mov dx,offset pin_status_msg
 call puts
 mov ax,result_hi
 call hexword
 mov ax,actual
 call hexword
 mov dx,offset nl
 call puts
 popf
 jc pin_dump_done
 cmp actual,PIN_SIGNATURE+4
 jne pin_dump_done
IFDEF USB_PIN_SEGMENTS
 mov dx,offset pin_layout_msg
 call puts
ENDIF
 mov dx,offset pin_words_msg
 call puts
 mov word ptr cmd+4,74
 mov word ptr cmd+8,0
pin_dump_word:
 call pin_query
 jc pin_dump_error
 mov ax,actual
 call hexword
 inc word ptr cmd+8
 test word ptr cmd+8,7
 jnz pin_dump_next
 mov dx,offset nl
 call puts
pin_dump_next:
 cmp word ptr cmd+8,1024
 jb pin_dump_word
 jmp pin_dump_done
pin_dump_error:
 mov dx,offset pin_error_msg
 call puts
 mov ax,result_hi
 call hexword
pin_dump_done:
 pop ax
 mov result_hi,ax
 pop ax
 mov actual,ax
 popa
 ret
pin_status_msg db 'Pin capture query status/state: $'
IFDEF USB_PIN_SEGMENTS
pin_layout_msg db 'Segment windows: CBW words0..255, DATA1 words256..639, DATA0 words640..1023; separate time origins',13,10,'$'
ENDIF
pin_words_msg db 'Pin samples: 1024 words, eight chronological 2-bit DP/DN samples per word, LSB first',13,10,'$'
pin_error_msg db 'Pin read failed: $'
