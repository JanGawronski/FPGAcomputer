; Add 1, 3 and 5 to every word of the files _cn0, _cn1 and _cn2.
; All files are read first and then written one after another.
; NEW_BASE = 2000
; DELTA = 1400 (NEW_BASE - BASE)
; BUFFERS = 3000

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
        JZREL   R63, R5, R3
        LOAD    R8, R1
        STORE   R8, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
; br_move: RAM 621
        JZREL   R63, R6, R0
; moved: RAM 622
        JZABS   R63, R7, R0

; start: RAM 623
        LI      R1, 2072        ; reads + DELTA
        LI      R2, 3
        LI      R3, 2
        LI      R5, 1           ; increment
        LI      R10, 3000       ; BUFFERS
        LI      R20, 17         ; all_read - br_all_read
        LI      R21, 8          ; added - br_added
        LI      R22, -7         ; word - br_word
        LI      R23, -16        ; read - br_read
        LI      R24, 6          ; finished - br_finished
        LI      R25, -5         ; write - br_write
; read: RAM 645
; br_all_read: RAM 645
        JZREL   R63, R20, R2
        FSREQ   R1
        FSWAIT  R12
        LI      R15, 128
; word: RAM 650
; br_added: RAM 650
        JZREL   R63, R21, R15
        LOAD    R13, R12
        ADD     R13, R13, R5
        STORE   R13, R10
        ADD     R10, R10, R4
        ADD     R12, R12, R4
        SUB     R15, R15, R4
; br_word: RAM 657
        JZREL   R63, R22, R0
; added: RAM 658
        ADD     R5, R5, R3
        ADD     R1, R1, R3
        SUB     R2, R2, R4
; br_read: RAM 661
        JZREL   R63, R23, R0

; all_read: RAM 662
        LI      R2, 3
        ADD     R3, R3, R4
; write: RAM 665
; br_finished: RAM 665
        JZREL   R63, R24, R2
        FSREQ   R1
        FSWAIT  R12
        ADD     R1, R1, R3
        SUB     R2, R2, R4
; br_write: RAM 670
        JZREL   R63, R25, R0
; finished: RAM 671
        HALT

; reads: RAM 672
        WORD    1
        WORD    0x5F636E30      ; "_cn0"
        WORD    1
        WORD    0x5F636E31      ; "_cn1"
        WORD    1
        WORD    0x5F636E32      ; "_cn2"
; writes: RAM 678
        WORD    2
        WORD    0x5F636E30      ; "_cn0"
        WORD    3000            ; BUFFERS
        WORD    2
        WORD    0x5F636E31      ; "_cn1"
        WORD    3128            ; BUFFERS + 128
        WORD    2
        WORD    0x5F636E32      ; "_cn2"
        WORD    3256            ; BUFFERS + 256
