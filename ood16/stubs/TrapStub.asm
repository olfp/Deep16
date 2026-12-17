; TrapStub.asm - ood16 ILL trap reporter.
;
; Generated code raises a trap by loading a small code into R0 and executing
; NIO (the non-implemented-opcode SYS trap). The trap enters the shadow bank
; with CS=0 and jumps to the word at physical 0; run-asm.mjs copies this block
; to CS=0:0xF000 and installs that offset as vector 0.
;
; The handler reads the caller's R0 through the shadow window with SMV, sets
; the UART data register in ES=0xF000, prints a short message, and halts.
; Codes: 1 NIL, 2 BOUND, 3 GUARD, 4 ASSERT; anything else prints TRAP.

.org 0xF000
.code
trap_entry:
        SMV R0, AR0
        MOV R2, R0              ; R2 = trap code
        LDI 0x7800
        MOV R0, R0 << 1         ; R0 = 0xF000 (ES base)
        MOV R1, R0
        MVS ES, R1
        LDI 0x0042
        MOV R1, R0              ; R1 = UART data register offset
        CMP R2, 1
        JZ trap_nil
        NOP
        CMP R2, 2
        JZ trap_bounds
        NOP
        CMP R2, 3
        JZ trap_guard
        NOP
        CMP R2, 4
        JZ trap_assert
        NOP
        LDI 'T'
        STS R0, ES, R1
        LDI 'R'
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
trap_nil:
        LDI 'N'
        STS R0, ES, R1
        LDI 'I'
        STS R0, ES, R1
        LDI 'L'
        STS R0, ES, R1
        LDI '!'
        STS R0, ES, R1
        LDI 10
        STS R0, ES, R1
        HLT
trap_bounds:
        LDI 'B'
        STS R0, ES, R1
        LDI 'O'
        STS R0, ES, R1
        LDI 'U'
        STS R0, ES, R1
        LDI 'N'
        STS R0, ES, R1
        LDI 'D'
        STS R0, ES, R1
        LDI '!'
        STS R0, ES, R1
        LDI 10
        STS R0, ES, R1
        HLT
trap_guard:
        LDI 'G'
        STS R0, ES, R1
        LDI 'U'
        STS R0, ES, R1
        LDI 'A'
        STS R0, ES, R1
        LDI 'R'
        STS R0, ES, R1
        LDI 'D'
        STS R0, ES, R1
        LDI '!'
        STS R0, ES, R1
        LDI 10
        STS R0, ES, R1
        HLT
trap_assert:
        LDI 'A'
        STS R0, ES, R1
        LDI 'S'
        STS R0, ES, R1
        LDI 'S'
        STS R0, ES, R1
        LDI 'E'
        STS R0, ES, R1
        LDI 'R'
        STS R0, ES, R1
        LDI 'T'
        STS R0, ES, R1
        LDI '!'
        STS R0, ES, R1
        LDI 10
        STS R0, ES, R1
        HLT
