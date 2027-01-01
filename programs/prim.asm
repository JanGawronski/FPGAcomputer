; Print all prime numbers smaller than 100.
        LI      R1, 2           ; number
        LI      R2, 1
        LI      R3, 100
        LI      R4, 10
        LI      R5, 48          ; '0'
        LI      R6, 32          ; ' '
        LI      R10, 632        ; number
        LI      R11, 663        ; end
        LI      R12, 636        ; divisor
        LI      R13, 647        ; prime
        LI      R14, 639        ; subtract
        LI      R15, 644        ; divided
        LI      R16, 661        ; next
        LI      R17, 649        ; tens
        LI      R18, 655        ; digits
        LI      R19, 658        ; ones
; number: RAM 632
        SLTU    R20, R1, R3
        JZABS   R63, R11, R20
        LI      R7, 2           ; divisor
; divisor: RAM 636
        SLTU    R20, R7, R1
        JZABS   R63, R13, R20   ; no divisor was found
        OR      R8, R1, R1      ; remainder
; subtract: RAM 639
        SLTU    R20, R8, R7
        XOR     R20, R20, R2    ; 0 if the remainder is smaller than the divisor
        JZABS   R63, R15, R20
        SUB     R8, R8, R7
        JZABS   R63, R14, R0
; divided: RAM 644
        JZABS   R63, R16, R8    ; divisible, so not a prime number
        ADD     R7, R7, R2
        JZABS   R63, R12, R0

; prime: RAM 647
        XOR     R9, R9, R9      ; tens
        OR      R8, R1, R1      ; ones
; tens: RAM 649
        SLTU    R20, R8, R4
        XOR     R20, R20, R2
        JZABS   R63, R18, R20
        SUB     R8, R8, R4
        ADD     R9, R9, R2
        JZABS   R63, R17, R0
; digits: RAM 655
        JZABS   R63, R19, R9    ; do not print a leading zero
        ADD     R9, R9, R5
        PRINTCHAR R9
; ones: RAM 658
        ADD     R8, R8, R5
        PRINTCHAR R8
        PRINTCHAR R6
; next: RAM 661
        ADD     R1, R1, R2
        JZABS   R63, R10, R0

; end: RAM 663
        LI      R7, 13          ; '\r'
        PRINTCHAR R7
        PRINTCHAR R4            ; '\n'
        HALT
