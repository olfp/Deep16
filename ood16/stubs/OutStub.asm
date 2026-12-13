; OutStub.asm - the console for ood16 programs.
;
; Implements Out_Char and Out_Ln against the Deep16 UART transmit cell at
; 0xF0040, following the same frame ABI OPV16 emits: the caller pushes the
; actuals, then LR and FP are saved and FP points at the saved FP, so the only
; parameter sits at FP+2.
;
; Written by hand because OPV16 has no SYSTEM module and no way to reach MMIO.

Out_Char:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        MOV R2, R12
        ADD R2, 2
        LD R2, R2, 0            ; R2 = ch
        LWI 0xF000
        MVS ES, R0              ; ES = 0xF000
        LDI 0x0042
        MOV R1, R0              ; R1 = 0x0040
        MOV R0, R2              ; R0 = ch
        STS R0, ES, R1          ; -> 0xF0042, the UART transmit data register
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 1              ; drop the one parameter
        JMP R14
        NOP

Out_Ln:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        LWI 0xF000
        MVS ES, R0
        LDI 0x0042
        MOV R1, R0
        LDI 10
        STS R0, ES, R1
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        JMP R14
        NOP
