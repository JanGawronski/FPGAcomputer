; Copy src0..src2 to the new files dst0..dst2.
; READ overwrites RAM 600..727, so the program first moves itself to RAM 2000.
; NEW_BASE = 2000
; DELTA = 1400 (NEW_BASE - BASE)

        XOR     R0, R0, R0      ; R0 = 0
        LI      R1, 600         ; BASE
        LI      R2, 2000        ; NEW_BASE
        LI      R3, 128
        LI      R4, 1
        LI      R5, 7           ; moved - br_moved
        LI      R6, -6          ; move - br_move
        LI      R7, 2023        ; start + DELTA
; move: RAM 615
; br_moved: RAM 615
        JZREL   R9, R5, R3
        LOAD    R8, R1
        STORE   R8, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
; br_move: RAM 621
        JZREL   R9, R6, R0
; moved: RAM 622
        JZABS   R9, R7, R0

; start: RAM 623
        LI      R1, 2040        ; commands + DELTA
        LI      R2, 9           ; requests
        LI      R3, 3           ; words per request
        LI      R5, 6           ; finished - br_finished
        LI      R6, -5          ; request - br_request
; request: RAM 633
; br_finished: RAM 633
        JZREL   R9, R5, R2
        FSREQ   R1
        FSWAIT  R7
        ADD     R1, R1, R3
        SUB     R2, R2, R4
; br_request: RAM 638
        JZREL   R9, R6, R0
; finished: RAM 639
        HALT    R7

; commands: RAM 640
        WORD    3
        WORD    0x64737430      ; "dst0"
        WORD    0
        WORD    1
        WORD    0x73726330      ; "src0"
        WORD    0
        WORD    2
        WORD    0x64737430      ; "dst0"
        WORD    600             ; BASE
        WORD    3
        WORD    0x64737431      ; "dst1"
        WORD    0
        WORD    1
        WORD    0x73726331      ; "src1"
        WORD    0
        WORD    2
        WORD    0x64737431      ; "dst1"
        WORD    600             ; BASE
        WORD    3
        WORD    0x64737432      ; "dst2"
        WORD    0
        WORD    1
        WORD    0x73726332      ; "src2"
        WORD    0
        WORD    2
        WORD    0x64737432      ; "dst2"
        WORD    600             ; BASE
