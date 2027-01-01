; Run every enabled arithmetic instruction on eight operand pairs and write
; the 128 result words to the file "out0". Nothing may be printed.
; RAM 999 holds the number of results for dump.asm.
; RESULTS = 1000
; COUNT = 999

        XOR     R0, R0, R0      ; R0 = 0
        LI      R1, 682         ; operands
        LI      R2, 1000        ; RESULTS
        LI      R3, 8
        LI      R4, 1
        LI      R5, 55          ; finished - br_finished
        LI      R6, -54         ; pair - br_pair

; pair: RAM 613
; br_finished: RAM 613
        JZREL   R63, R5, R3
        LOAD    R10, R1
        ADD     R1, R1, R4
        LOAD    R11, R1
        ADD     R1, R1, R4

        ADD     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SUB     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        XOR     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        OR      R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        AND     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SLL     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SRL     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SRA     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SLTS    R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        SLTU    R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MUL     R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MULH    R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MULHU   R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MULHSU  R20, R10, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MUL     R20, R20, R11
        STORE   R20, R2
        ADD     R2, R2, R4
        MULHU   R20, R20, R20
        STORE   R20, R2
        ADD     R2, R2, R4

        SUB     R3, R3, R4
; br_pair: RAM 667
        JZREL   R63, R6, R0

; finished: RAM 668
        LI      R10, 999        ; COUNT
        LI      R11, 128
        STORE   R11, R10
        LI      R10, 679        ; write_results
        FSWAIT  R11
        FSREQ   R10
        FSWAIT  R11
        HALT    R11

; write_results: RAM 679
        WORD    2
        WORD    0x6F757430      ; "out0"
        WORD    1000            ; RESULTS
; operands: RAM 682
        WORD    7
        WORD    5
        WORD    0xFFFFFFEB
        WORD    5
        WORD    5
        WORD    0xFFFFFFEB
        WORD    0xFFFFFFFF
        WORD    0xFFFFFFFF
        WORD    0x80000000
        WORD    0x80000000
        WORD    0x7FFFFFFF
        WORD    31
        WORD    0x12345678
        WORD    0x9ABCDEF0
        WORD    0
        WORD    0xDEADBEEF
