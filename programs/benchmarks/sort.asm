; Sorts 32 pseudo-random numbers with bubble sort and returns a checksum
; that depends on their order.
; SIZE = 32
        LI      R1, 2000
        LI      R3, 32          ; SIZE
        LI      R4, 1
        LI      R5, 1103515245
        LI      R6, 12345
        LI      R7, 1
        LI      R10, 628        ; fill
        LI      R11, 635        ; outer
        LI      R12, 641        ; inner
        LI      R13, 652        ; inner_end
        LI      R14, 649        ; no_swap
        LI      R15, 656        ; sorted
        LI      R16, 664        ; check
        LI      R17, 671        ; done
; fill: RAM 628
        MUL     R7, R7, R5
        ADD     R7, R7, R6
        STORE   R7, R1
        ADD     R1, R1, R4
        SUB     R3, R3, R4
        JZABS   R20, R11, R3
        JZABS   R20, R10, R0
; outer: RAM 635
        LI      R3, 31          ; SIZE - 1
; outer_loop: RAM 637
        JZABS   R20, R15, R3
        LI      R1, 2000
        OR      R2, R3, R3      ; R2 = R3
; inner: RAM 641
        JZABS   R20, R13, R2
        ADD     R8, R1, R4
        LOAD    R21, R1
        LOAD    R22, R8
        SLTU    R23, R22, R21
        JZABS   R20, R14, R23
        STORE   R22, R1
        STORE   R21, R8
; no_swap: RAM 649
        OR      R1, R8, R8      ; R1 = R8
        SUB     R2, R2, R4
        JZABS   R20, R12, R0
; inner_end: RAM 652
        SUB     R3, R3, R4
        LI      R9, 637         ; outer_loop
        JZABS   R20, R9, R0
; sorted: RAM 656
        LI      R1, 2000
        LI      R3, 32          ; SIZE
        LI      R24, 0
        LI      R25, 31
; check: RAM 664
        JZABS   R20, R17, R3
        LOAD    R21, R1
        MUL     R24, R24, R25
        ADD     R24, R24, R21
        ADD     R1, R1, R4
        SUB     R3, R3, R4
        JZABS   R20, R16, R0
; done: RAM 671
        HALT    R24
