; Print the file "text". A zero character ends the text.
; READ overwrites RAM 600..727, so the program first copies itself to RAM 728
; and continues there.
        LI      R1, 600
        LI      R2, 728
        LI      R3, 128
        LI      R4, 1
        LI      R10, 612        ; copy
        LI      R11, 747        ; start + 128
; copy: RAM 612
        LOAD    R5, R1
        STORE   R5, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
        JZABS   R63, R11, R3
        JZABS   R63, R10, R0

; start: RAM 619
        LI      R1, 783         ; read_text + 128
        FSREQ   R1
        FSWAIT  R1              ; address of the text
        LI      R2, 728         ; end of the text
        LI      R3, 8
        LI      R5, 24
        LI      R6, 0xFF
        LI      R10, 767        ; word + 128
        LI      R11, 772        ; character + 128
        LI      R12, 780        ; next_word + 128
        LI      R13, 782        ; end + 128
; word: RAM 639
        SUB     R20, R2, R1
        JZABS   R63, R13, R20
        LOAD    R7, R1          ; four characters, the first in the highest byte
        LI      R8, 4
; character: RAM 644
        SRL     R9, R7, R5
        AND     R9, R9, R6
        JZABS   R63, R13, R9
        PRINTCHAR R9
        SLL     R7, R7, R3
        SUB     R8, R8, R4
        JZABS   R63, R12, R8
        JZABS   R63, R11, R0
; next_word: RAM 652
        ADD     R1, R1, R4
        JZABS   R63, R10, R0
; end: RAM 654
        HALT

; read_text: RAM 655
        WORD    1
        WORD    0x74657874      ; "text"
