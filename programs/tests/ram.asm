; RAM has 65536 words, so an address has 16 bits. The upper 16 bits of
; a register are ignored when it is used as an address of data or a jump.
        LI      R1, 0
        LI      R2, 0x1234
        LI      R3, 65536       ; the same word as 0
        LI      R4, 0xFFFFFFFF  ; the same word as 65535
        LI      R5, 65535
        LI      R6, 0x5678

        STORE   R2, R3          ; first word
        STORE   R6, R4          ; last word
        LOAD    R7, R3          ; 0x1234
        LOAD    R8, R4          ; 0x5678
        LOAD    R9, R1          ; 0x1234
        LOAD    R10, R5         ; 0x5678

        ; Results for dump.asm: count in RAM 999, words from RAM 1000.
        LI      R13, 1
        LI      R14, 999
        LI      R15, 4
        STORE   R15, R14
        ADD     R14, R14, R13
        STORE   R7, R14
        ADD     R14, R14, R13
        STORE   R8, R14
        ADD     R14, R14, R13
        STORE   R9, R14
        ADD     R14, R14, R13
        STORE   R10, R14

        LI      R11, 16
        SLL     R0, R9, R11
        ADD     R0, R0, R10     ; 0x12345678
        LI      R3, 66177       ; 65536 + end
        JZABS   R12, R3, R20
        HALT    R1              ; skipped
; end: RAM 641
        HALT    R0
