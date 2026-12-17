; TrapStub.asm - callable ood16 runtime trap reporter.
;
; Generated code pushes a trap code and calls Ood16_Trap in normal context.
; The helper prints a short name over the UART (ES=0xF000), then either:
;   - returns to the resident shell via the R10:R11 pair the .EXE shim saved
;     at DS:0x1FE0/0x1FE1 (detected by the shell CS=0x9000 saved there), or
;   - halts for flat/slice harness runs without a shell.
; Codes: 1 NIL, 2 BOUND, 3 GUARD, 4 ASSERT; anything else prints TRAP.
;
; link-asm.mjs appends this file to every linked ood16 image.

Ood16_Trap:
        LD R1, R13, 0           ; trap code pushed by the caller
        LDI 0x7800
        MOV R0, R0 << 1         ; R0 = 0xF000 (ES base)
        MOV R2, R0
        MVS ES, R2
        LDI 0x0042
        MOV R2, R0              ; R2 = UART data register offset
        CMP R1, 1
        JZ trap_nil
        NOP
        CMP R1, 2
        JZ trap_bounds
        NOP
        CMP R1, 3
        JZ trap_guard
        NOP
        CMP R1, 4
        JZ trap_assert
        NOP
        LDI 'T'
        STS R0, ES, R2
        LDI 'R'
        STS R0, ES, R2
        LDI 'A'
        STS R0, ES, R2
        LDI 'P'
        STS R0, ES, R2
        LDI '!'
        STS R0, ES, R2
        LDI 10
        STS R0, ES, R2
        LDI trap_finish
        MOV PC, R0
        NOP
trap_nil:
        LDI 'N'
        STS R0, ES, R2
        LDI 'I'
        STS R0, ES, R2
        LDI 'L'
        STS R0, ES, R2
        LDI '!'
        STS R0, ES, R2
        LDI 10
        STS R0, ES, R2
        LDI trap_finish
        MOV PC, R0
        NOP
trap_bounds:
        LDI 'B'
        STS R0, ES, R2
        LDI 'O'
        STS R0, ES, R2
        LDI 'U'
        STS R0, ES, R2
        LDI 'N'
        STS R0, ES, R2
        LDI 'D'
        STS R0, ES, R2
        LDI '!'
        STS R0, ES, R2
        LDI 10
        STS R0, ES, R2
        LDI trap_finish
        MOV PC, R0
        NOP
trap_guard:
        LDI 'G'
        STS R0, ES, R2
        LDI 'U'
        STS R0, ES, R2
        LDI 'A'
        STS R0, ES, R2
        LDI 'R'
        STS R0, ES, R2
        LDI 'D'
        STS R0, ES, R2
        LDI '!'
        STS R0, ES, R2
        LDI 10
        STS R0, ES, R2
        LDI trap_finish
        MOV PC, R0
        NOP
trap_assert:
        LDI 'A'
        STS R0, ES, R2
        LDI 'S'
        STS R0, ES, R2
        LDI 'S'
        STS R0, ES, R2
        LDI 'E'
        STS R0, ES, R2
        LDI 'R'
        STS R0, ES, R2
        LDI 'T'
        STS R0, ES, R2
        LDI '!'
        STS R0, ES, R2
        LDI 10
        STS R0, ES, R2

trap_finish:
        ; .EXE shim saved the shell return pair at DS:0x1FE0/0x1FE1.
        LDI 0x1FE0
        MOV R2, R0
        LD R3, R2, 0
        LDI 0x4800
        MOV R0, R0 << 1         ; 0x9000, the resident shell's CS
        CMP R3, R0
        JNZ trap_halt
        NOP
        LD R10, R2, 0
        LD R11, R2, 1
        JML R10
        NOP
trap_halt:
        HLT
