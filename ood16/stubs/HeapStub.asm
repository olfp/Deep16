; HeapStub.asm - the ood16 allocator.
;
; For now a bump: R11 holds the first free cell in DS, the main module starts it
; at its dataEnd, and every allocation hands out the current cell and advances
; by the requested size. No free, no collection, no overflow check - this file
; is the seam M1 replaces, which is why NEW calls it instead of inlining the
; bump into every site.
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
        MOV R0, R11             ; the cell being handed out
        ADD R11, R2             ; advance the bump pointer
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 1              ; drop the one parameter
        JMP R14
        NOP
