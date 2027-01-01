; Unsigned division 32 / 32 bits without a division instruction. One bit of the
; quotient is computed in every iteration. The result joins quotient and remainder.
        LI      R1, 3000000019  ; dividend
        LI      R2, 97          ; divisor
        LI      R3, 32
        LI      R4, 1
        LI      R5, 31
        LI      R10, 618        ; loop
        LI      R11, 630        ; done
        LI      R12, 626        ; subtract
        LI      R13, 628        ; next
; loop: RAM 618
        JZABS   R20, R11, R3
        SRL     R8, R1, R5
        SLL     R6, R6, R4
        OR      R6, R6, R8      ; remainder
        SLL     R1, R1, R4      ; the quotient replaces the dividend
        SLTU    R9, R6, R2
        JZABS   R20, R12, R9
        JZABS   R20, R13, R0
; subtract: RAM 626
        SUB     R6, R6, R2
        OR      R1, R1, R4
; next: RAM 628
        SUB     R3, R3, R4
        JZABS   R20, R10, R0
; done: RAM 630
        XOR     R1, R1, R6
        HALT    R1
