; Fill two buffers with different data and write them to two different files.
; BUFFER_A = 1000
; BUFFER_B = 1200

        XOR     R0, R0, R0      ; R0 = 0
        LI      R1, 1000        ; BUFFER_A
        LI      R2, 1200        ; BUFFER_B
        LI      R3, 128
        LI      R4, 1
        LI      R5, 0xA0000000
        LI      R6, 0xB0000000
        LI      R7, 9           ; filled - br_filled
        LI      R8, -8          ; fill - br_fill

; fill: RAM 617
; br_filled: RAM 617
        JZREL   R9, R7, R3
        STORE   R5, R1
        STORE   R6, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        ADD     R5, R5, R4
        ADD     R6, R6, R4
        SUB     R3, R3, R4
; br_fill: RAM 625
        JZREL   R9, R8, R0

; filled: RAM 626
        LI      R10, 636        ; write_a
        FSWAIT  R11
        FSREQ   R10
        FSWAIT  R11
        LI      R10, 639        ; write_b
        FSREQ   R10
        FSWAIT  R11
        HALT    R11

; write_a: RAM 636
        WORD    2
        WORD    0x61616161      ; "aaaa"
        WORD    1000            ; BUFFER_A
; write_b: RAM 639
        WORD    2
        WORD    0x62626262      ; "bbbb"
        WORD    1200            ; BUFFER_B
