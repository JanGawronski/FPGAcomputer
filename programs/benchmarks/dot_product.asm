; Fills two vectors with 64 numbers and computes their dot product.
; SIZE = 64
        LI      R1, 2000        ; first vector
        LI      R2, 2100        ; second vector
        LI      R3, 64          ; SIZE
        LI      R4, 1
        LI      R5, 7
        LI      R10, 618        ; fill
        LI      R11, 626        ; filled
        LI      R12, 632        ; loop
        LI      R13, 641        ; done
; fill: RAM 618
        JZABS   R20, R11, R3
        STORE   R3, R1
        MUL     R6, R3, R5
        STORE   R6, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
        JZABS   R20, R10, R0
; filled: RAM 626
        LI      R1, 2000
        LI      R2, 2100
        LI      R3, 64          ; SIZE
; loop: RAM 632
        JZABS   R20, R13, R3
        LOAD    R6, R1
        LOAD    R7, R2
        MUL     R6, R6, R7
        ADD     R8, R8, R6
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
        JZABS   R20, R12, R0
; done: RAM 641
        HALT    R8
