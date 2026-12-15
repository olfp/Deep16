; BiosStub.asm - the bridge from an ood16 call to a BIOS SWI.
;
; BIOS functions take the function code in the caller's R0 and arguments in
; R1..R3; SWI enters the shadow bank, and the handler reads the caller's bank
; with SMV. The BIOS clobbers R4, R7 and R8..R12, so this stub preserves the
; ood16 persistent registers R6 (zero), R11 (heap base) and R12 (FP) on the
; stack, using R13, which the SWI path leaves alone.
;
; Bios_PutChar(ch): one actual is on the stack at entry R13 + 0.

Bios_PutChar:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        SUB R13, 1
        ST R11, R13, 0
        SUB R13, 1
        ST R6, R13, 0           ; SP = P-4; [P] = ch = SP+4
        LD R1, R13, 4           ; character parameter
        LDI 2                   ; BIOS f2: putch
        SWI
        LD R6, R13, 0
        LD R11, R13, 1
        LD R12, R13, 2
        LD R14, R13, 3
        ADD R13, 4
        ADD R13, 1              ; drop the one parameter
        JMP R14
        NOP
