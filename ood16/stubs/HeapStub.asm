; HeapStub.asm - the ood16 allocator.
;
; A bump allocator with a limit. R11 holds the first free cell in DS; the
; linker starts it after every module's statics. Allocation hands out the
; current cell and advances by the requested size.
;
; There is no free and no collection yet, so the only way this can go wrong is
; running past the end of the data segment. That used to be silent: the bump
; walked into whatever followed DS. It now stops at HEAP_LIMIT and says so on
; the console before halting, which is the difference between a program that
; misbehaves and a program that tells you why.
;
; Heap_Alloc(size: INTEGER): INTEGER, argument at FP+2, result in R0.

Heap_Alloc:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        MOV R2, R12
        ADD R2, 2
        LD R2, R2, 0            ; R2 = size in cells
        LWI 0xF000              ; limit first: LWI writes R0, which must not
        MOV R1, R0              ; already hold the cell being handed out
        MOV R0, R11             ; R0 = the cell being handed out
        ADD R11, R2             ; advance the bump pointer
        CMP R11, R1
        JC heap_ok              ; C set means R11 < limit
        NOP                     ; the branch is delayed: without this slot the
                                ; fail path's LWI would clobber R0 on the way
        ; --- heap exhausted ---
        LWI 0xF000
        MVS ES, R0              ; ES = the I/O segment
        LDI 0x0042
        MOV R1, R0              ; R1 = UART data register
        LDI 'H'
        STS R0, ES, R1
        LDI 'E'
        STS R0, ES, R1
        LDI 'A'
        STS R0, ES, R1
        LDI 'P'
        STS R0, ES, R1
        LDI '!'
        STS R0, ES, R1
        LDI 10
        STS R0, ES, R1
        HLT
heap_ok:
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 1              ; drop the one parameter
        JMP R14
        NOP
