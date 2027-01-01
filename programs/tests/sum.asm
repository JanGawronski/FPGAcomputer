; Read three files. For each of them store in RAM from address 1000:
; the answer of the file system, the first word and a checksum of all words.
; READ overwrites RAM 600..727, so the program first moves itself to RAM 2000.
; NEW_BASE = 2000
; DELTA = 1400 (NEW_BASE - BASE)
; RESULTS = 1000
; COUNT = 999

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
        LI      R1, 2076        ; commands + DELTA
        LI      R2, 3
        LI      R3, 2
        LI      R5, 5
        LI      R6, 27
        LI      R10, 1000       ; RESULTS
        LI      R20, 27         ; finished - br_finished
        LI      R21, 9          ; summed - br_summed
        LI      R22, -8         ; word - br_word
        LI      R23, -26        ; file - br_file
; file: RAM 643
; br_finished: RAM 643
        JZREL   R63, R20, R2
        FSREQ   R1
        FSWAIT  R11
        STORE   R11, R10
        ADD     R10, R10, R4
        LI      R12, 600        ; BASE
        LOAD    R13, R12
        STORE   R13, R10
        ADD     R10, R10, R4
        XOR     R14, R14, R14   ; R14 = 0
        LI      R15, 128
; word: RAM 656
; br_summed: RAM 656
        JZREL   R63, R21, R15
        SLL     R16, R14, R5    ; checksum = rotate_left(checksum, 5) + word
        SRL     R17, R14, R6
        OR      R14, R16, R17
        LOAD    R13, R12
        ADD     R14, R14, R13
        ADD     R12, R12, R4
        SUB     R15, R15, R4
; br_word: RAM 664
        JZREL   R63, R22, R0
; summed: RAM 665
        STORE   R14, R10
        ADD     R10, R10, R4
        ADD     R1, R1, R3
        SUB     R2, R2, R4
; br_file: RAM 669
        JZREL   R63, R23, R0

; finished: RAM 670
        LI      R1, 999         ; COUNT
        LI      R2, 9
        STORE   R2, R1
        HALT

; commands: RAM 676
        WORD    1
        WORD    0x5F636E30      ; "_cn0"
        WORD    1
        WORD    0x5F636E31      ; "_cn1"
        WORD    1
        WORD    0x5F636E32      ; "_cn2"
