; CMD_LIST = 0
; CMD_BUF = 800
; MAX_FILES = 64

        LI      R1, 0           ; CMD_LIST
        LI      R2, 800         ; CMD_BUF
        STORE   R1, R2
        FSWAIT  R3
        FSREQ   R2
        FSWAIT  R3

        OR      R5, R3, R3      ; R5 = R3
        LI      R4, 64          ; MAX_FILES

        LI      R6, 1
        LI      R7, 2
        LI      R8, 24
        LI      R9, 16
        LI      R10, 8
        LI      R11, 32         ; ' '
        LI      R12, 13         ; '\r'
        LI      R13, 10         ; '\n'
        LI      R14, 10
        LI      R15, 48         ; '0'

        LI      R24, 30         ; halt - br_done
        LI      R25, 25         ; next_entry - br_skip
        LI      R26, 4          ; print_tens - br_div_exit
        LI      R27, -5         ; div_loop - br_div_back
        LI      R28, 3          ; print_ones - br_no_tens
        LI      R29, -29        ; loop_start - br_loop_back

; loop_start: RAM 643
; br_done: RAM 643
        JZREL   R17, R24, R4
        LOAD    R16, R5
; br_skip: RAM 645
        JZREL   R17, R25, R16

        SRL     R18, R16, R8
        PRINTCHAR R18
        SRL     R18, R16, R9
        PRINTCHAR R18
        SRL     R18, R16, R10
        PRINTCHAR R18
        PRINTCHAR R16
        PRINTCHAR R11

        ADD     R19, R5, R6
        LOAD    R20, R19
        XOR     R22, R22, R22   ; R22 = 0

; div_loop: RAM 657
        SLTU    R21, R20, R14
        SUB     R21, R6, R21
; br_div_exit: RAM 659
        JZREL   R17, R26, R21
        SUB     R20, R20, R14
        ADD     R22, R22, R6
; br_div_back: RAM 662
        JZREL   R17, R27, R1

; print_tens: RAM 663
; br_no_tens: RAM 663
        JZREL   R17, R28, R22
        ADD     R22, R22, R15
        PRINTCHAR R22

; print_ones: RAM 666
        ADD     R20, R20, R15
        PRINTCHAR R20
        PRINTCHAR R12
        PRINTCHAR R13

; next_entry: RAM 670
        ADD     R5, R5, R7
        SUB     R4, R4, R6
; br_loop_back: RAM 672
        JZREL   R17, R29, R1

; halt: RAM 673
        HALT    R1
