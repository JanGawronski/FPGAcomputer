; Copies 256 words of RAM (this program and the words after it).
        LI      R1, 600
        LI      R2, 2000
        LI      R3, 256
        LI      R4, 1
        LI      R10, 612        ; loop
        LI      R11, 619        ; done
; loop: RAM 612
        JZABS   R20, R11, R3
        LOAD    R5, R1
        STORE   R5, R2
        ADD     R1, R1, R4
        ADD     R2, R2, R4
        SUB     R3, R3, R4
        JZABS   R20, R10, R0
; done: RAM 619
        LI      R6, 2000
        LOAD    R6, R6
        HALT    R6
