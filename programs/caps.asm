; Change small letters in the file "text" to capital letters.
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
        LI      R1, 794         ; read_text + 128
        FSREQ   R1
        FSWAIT  R1              ; address of the text
        LI      R2, 128         ; words
        LI      R3, 8
        LI      R5, 5
        LI      R6, 0xFF
        LI      R7, 97          ; 'a'
        LI      R8, 26          ; letters
        LI      R10, 771        ; word + 128
        LI      R11, 775        ; character + 128
        LI      R12, 785        ; store + 128
        LI      R13, 789        ; write + 128
; word: RAM 643
        JZABS   R63, R13, R2
        LOAD    R20, R1         ; four characters
        LI      R21, 24         ; position of the character
; character: RAM 647
        SRL     R22, R20, R21
        AND     R22, R22, R6
        SUB     R22, R22, R7
        SLTU    R22, R22, R8    ; 1 for a small letter
        SLL     R22, R22, R5    ; small and capital letters differ in bit 5
        SLL     R22, R22, R21
        XOR     R20, R20, R22
        JZABS   R63, R12, R21
        SUB     R21, R21, R3
        JZABS   R63, R11, R0
; store: RAM 657
        STORE   R20, R1
        ADD     R1, R1, R4
        SUB     R2, R2, R4
        JZABS   R63, R10, R0

; write: RAM 661
        LI      R1, 796         ; write_text + 128
        FSREQ   R1
        FSWAIT  R1
        HALT    R1

; read_text: RAM 666
        WORD    1
        WORD    0x74657874      ; "text"
; write_text: RAM 668
        WORD    2
        WORD    0x74657874      ; "text"
        WORD    600
