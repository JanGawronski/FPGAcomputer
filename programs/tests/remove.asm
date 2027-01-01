; Remove two files, then try to remove one that does not exist.
        LI      R1, 614         ; remove_a
        FSWAIT  R2
        FSREQ   R1
        FSWAIT  R2
        LI      R1, 616         ; remove_b
        FSREQ   R1
        FSWAIT  R2
        LI      R1, 618         ; remove_c
        FSREQ   R1
        FSWAIT  R2
        HALT    R2

; remove_a: RAM 614
        WORD    4
        WORD    0x61616161      ; "aaaa"
; remove_b: RAM 616
        WORD    4
        WORD    0x62626262      ; "bbbb"
; remove_c: RAM 618
        WORD    4
        WORD    0x6E6F6E65      ; "none"
