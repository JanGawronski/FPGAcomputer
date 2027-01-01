; Print the words that another program left in RAM from address 1000 as
; hexadecimal numbers. RAM 999 holds their count.
; RESULTS = 1000
; COUNT = 999

        XOR     R0, R0, R0      ; R0 = 0
        LI      R1, 1000        ; RESULTS
        LI      R2, 999         ; COUNT
        LOAD    R2, R2
        LI      R3, 1
        LI      R4, 4
        LI      R5, 0xF
        LI      R6, 10
        LI      R7, 48          ; '0'
        LI      R8, 39          ; 'a' - '0' - 10
        LI      R14, 13         ; '\r'
        LI      R15, 10         ; '\n'
        LI      R20, 25         ; finished - br_finished
        LI      R21, 3          ; digits_done - br_digits_done
        LI      R22, -10        ; digit - br_digit
        LI      R23, 3          ; delay_done - br_delay_done
        LI      R24, -2         ; delay - br_delay
        LI      R25, -24        ; next_word - br_next_word

; next_word: RAM 634
; br_finished: RAM 634
        JZREL   R63, R20, R2
        LOAD    R10, R1
        LI      R11, 28

; digit: RAM 638
        SRL     R12, R10, R11
        AND     R12, R12, R5
        SLTU    R13, R12, R6    ; 1 for 0-9, 0 for a-f
        SUB     R13, R13, R3    ; 0 for 0-9, 0xFFFFFFFF for a-f
        AND     R13, R13, R8
        ADD     R12, R12, R13
        ADD     R12, R12, R7
        PRINTCHAR R12
; br_digits_done: RAM 646
        JZREL   R63, R21, R11
        SUB     R11, R11, R4
; br_digit: RAM 648
        JZREL   R63, R22, R0

; digits_done: RAM 649
        PRINTCHAR R14
        PRINTCHAR R15

        ; The UART buffer holds 999 characters, so do not print too fast.
        LI      R16, 1500
; delay: RAM 653
; br_delay_done: RAM 653
        JZREL   R63, R23, R16
        SUB     R16, R16, R3
; br_delay: RAM 655
        JZREL   R63, R24, R0

; delay_done: RAM 656
        ADD     R1, R1, R3
        SUB     R2, R2, R3
; br_next_word: RAM 658
        JZREL   R63, R25, R0

; finished: RAM 659
        HALT
