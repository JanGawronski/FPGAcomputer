; Counts prime numbers smaller than 1000 with the sieve of Eratosthenes.
; LIMIT = 1000
; TABLE = 2000
        LI      R1, 2           ; current number
        LI      R2, 2000        ; TABLE
        LI      R3, 1000        ; LIMIT
        LI      R4, 1
        LI      R10, 626        ; loop
        LI      R11, 642        ; done
        LI      R12, 640        ; next
        LI      R13, 634        ; mark
        LI      R14, 632        ; prime
        LI      R15, 622        ; clear
        LI      R6, 2999        ; TABLE + LIMIT - 1
; clear: RAM 622
        STORE   R0, R6
        SUB     R6, R6, R4
        SLTU    R5, R6, R2
        JZABS   R20, R15, R5
; loop: RAM 626
        SLTU    R5, R1, R3
        JZABS   R20, R11, R5
        ADD     R6, R2, R1
        LOAD    R7, R6
        JZABS   R20, R14, R7
        JZABS   R20, R12, R0
; prime: RAM 632
        ADD     R9, R9, R4
        MUL     R8, R1, R1
; mark: RAM 634
        SLTU    R5, R8, R3
        JZABS   R20, R12, R5
        ADD     R6, R2, R8
        STORE   R4, R6
        ADD     R8, R8, R1
        JZABS   R20, R13, R0
; next: RAM 640
        ADD     R1, R1, R4
        JZABS   R20, R10, R0
; done: RAM 642
        HALT    R9
