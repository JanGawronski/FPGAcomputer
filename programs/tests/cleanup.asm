; Remove the files created by the other tests and store the answers of the file
; system in RAM from address 1000. The last file never exists.
; RESULTS = 1000
; COUNT = 999

        XOR     R0, R0, R0      ; R0 = 0
        LI      R1, 629         ; commands
        LI      R2, 5
        LI      R3, 2
        LI      R4, 1
        LI      R5, 1000        ; RESULTS
        LI      R20, 8          ; finished - br_finished
        LI      R21, -7         ; next - br_next
; next: RAM 615
; br_finished: RAM 615
        JZREL   R63, R20, R2
        FSREQ   R1
        FSWAIT  R6
        STORE   R6, R5
        ADD     R5, R5, R4
        ADD     R1, R1, R3
        SUB     R2, R2, R4
; br_next: RAM 622
        JZREL   R63, R21, R0
; finished: RAM 623
        LI      R1, 999         ; COUNT
        LI      R2, 5
        STORE   R2, R1
        HALT

; commands: RAM 629
        WORD    4
        WORD    0x5F637030      ; "_cp0"
        WORD    4
        WORD    0x5F637031      ; "_cp1"
        WORD    4
        WORD    0x5F637032      ; "_cp2"
        WORD    4
        WORD    0x5F6F626A      ; "_obj"
        WORD    4
        WORD    0x5F6E6F6E      ; "_non"
