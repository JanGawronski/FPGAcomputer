; Computes the 40th Fibonacci number in a loop.
        LI      R1, 0
        LI      R2, 1
        LI      R3, 40
        LI      R4, 1
        LI      R10, 612        ; loop
        LI      R11, 618        ; done
; loop: RAM 612
        JZABS   R20, R11, R3
        ADD     R5, R1, R2
        OR      R1, R2, R2      ; R1 = R2
        OR      R2, R5, R5      ; R2 = R5
        SUB     R3, R3, R4
        JZABS   R20, R10, R0
; done: RAM 618
        HALT    R1
