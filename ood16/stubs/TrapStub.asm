; TrapStub.asm - callable ood16 runtime trap reporter.
;
; Generated code pushes a trap code and calls Ood16_Trap in normal context.
; The helper prints a short name over the UART (ES=0xF000), then either:
;   - returns to the resident shell via the R10:R11 pair the .EXE shim saved
;     at DS:0x1FE0/0x1FE1 (detected by the shell CS=0x9000 saved there), or
;   - halts for flat/slice harness runs without a shell.
; Codes: 1 NIL, 2 BOUND, 3 GUARD, 4 ASSERT; anything else prints TRAP.
;
; The board UART has a one-byte TX FIFO (UART_TX_DEPTH=1 on the tile build),
; so each byte waits for status bit 1 (TX ready) before writing ES:0x0042.
;
; link-asm.mjs appends this file to every linked ood16 image.

Ood16_Trap:
        LD R1, R13, 0           ; trap code pushed by the caller
        LDI 0x7800
        MOV R0, R0 << 1         ; R0 = 0xF000 (ES base)
        MOV R2, R0
        MVS ES, R2
        LDI trap_putc
        MOV R2, R0              ; R2 = byte writer (kept across calls)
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
        MOV R1, R0
        LDI trap_tr1
        MOV R10, R0
        JMP R2
        NOP
trap_tr1:
        LDI 'R'
        MOV R1, R0
        LDI trap_tr2
        MOV R10, R0
        JMP R2
        NOP
trap_tr2:
        LDI 'A'
        MOV R1, R0
        LDI trap_tr3
        MOV R10, R0
        JMP R2
        NOP
trap_tr3:
        LDI 'P'
        MOV R1, R0
        LDI trap_tr4
        MOV R10, R0
        JMP R2
        NOP
trap_tr4:
        LDI '!'
        MOV R1, R0
        LDI trap_tr5
        MOV R10, R0
        JMP R2
        NOP
trap_tr5:
        LDI 10
        MOV R1, R0
        LDI trap_finish
        MOV R10, R0
        JMP R2
        NOP
trap_nil:
        LDI 'N'
        MOV R1, R0
        LDI trap_ni1
        MOV R10, R0
        JMP R2
        NOP
trap_ni1:
        LDI 'I'
        MOV R1, R0
        LDI trap_ni2
        MOV R10, R0
        JMP R2
        NOP
trap_ni2:
        LDI 'L'
        MOV R1, R0
        LDI trap_ni3
        MOV R10, R0
        JMP R2
        NOP
trap_ni3:
        LDI '!'
        MOV R1, R0
        LDI trap_ni4
        MOV R10, R0
        JMP R2
        NOP
trap_ni4:
        LDI 10
        MOV R1, R0
        LDI trap_finish
        MOV R10, R0
        JMP R2
        NOP
trap_bounds:
        LDI 'B'
        MOV R1, R0
        LDI trap_bo1
        MOV R10, R0
        JMP R2
        NOP
trap_bo1:
        LDI 'O'
        MOV R1, R0
        LDI trap_bo2
        MOV R10, R0
        JMP R2
        NOP
trap_bo2:
        LDI 'U'
        MOV R1, R0
        LDI trap_bo3
        MOV R10, R0
        JMP R2
        NOP
trap_bo3:
        LDI 'N'
        MOV R1, R0
        LDI trap_bo4
        MOV R10, R0
        JMP R2
        NOP
trap_bo4:
        LDI 'D'
        MOV R1, R0
        LDI trap_bo5
        MOV R10, R0
        JMP R2
        NOP
trap_bo5:
        LDI '!'
        MOV R1, R0
        LDI trap_bo6
        MOV R10, R0
        JMP R2
        NOP
trap_bo6:
        LDI 10
        MOV R1, R0
        LDI trap_finish
        MOV R10, R0
        JMP R2
        NOP
trap_guard:
        LDI 'G'
        MOV R1, R0
        LDI trap_gu1
        MOV R10, R0
        JMP R2
        NOP
trap_gu1:
        LDI 'U'
        MOV R1, R0
        LDI trap_gu2
        MOV R10, R0
        JMP R2
        NOP
trap_gu2:
        LDI 'A'
        MOV R1, R0
        LDI trap_gu3
        MOV R10, R0
        JMP R2
        NOP
trap_gu3:
        LDI 'R'
        MOV R1, R0
        LDI trap_gu4
        MOV R10, R0
        JMP R2
        NOP
trap_gu4:
        LDI 'D'
        MOV R1, R0
        LDI trap_gu5
        MOV R10, R0
        JMP R2
        NOP
trap_gu5:
        LDI '!'
        MOV R1, R0
        LDI trap_gu6
        MOV R10, R0
        JMP R2
        NOP
trap_gu6:
        LDI 10
        MOV R1, R0
        LDI trap_finish
        MOV R10, R0
        JMP R2
        NOP
trap_assert:
        LDI 'A'
        MOV R1, R0
        LDI trap_as1
        MOV R10, R0
        JMP R2
        NOP
trap_as1:
        LDI 'S'
        MOV R1, R0
        LDI trap_as2
        MOV R10, R0
        JMP R2
        NOP
trap_as2:
        LDI 'S'
        MOV R1, R0
        LDI trap_as3
        MOV R10, R0
        JMP R2
        NOP
trap_as3:
        LDI 'E'
        MOV R1, R0
        LDI trap_as4
        MOV R10, R0
        JMP R2
        NOP
trap_as4:
        LDI 'R'
        MOV R1, R0
        LDI trap_as5
        MOV R10, R0
        JMP R2
        NOP
trap_as5:
        LDI 'T'
        MOV R1, R0
        LDI trap_as6
        MOV R10, R0
        JMP R2
        NOP
trap_as6:
        LDI '!'
        MOV R1, R0
        LDI trap_as7
        MOV R10, R0
        JMP R2
        NOP
trap_as7:
        LDI 10
        MOV R1, R0
        LDI trap_finish
        MOV R10, R0
        JMP R2
        NOP

; trap_putc: R1 = byte to send, R2 = this routine's address, R10 = return.
; Uses R0 and R3; preserves R1 and R2. Waits for UART TX ready (status bit 1).
trap_putc:
trap_putc_wait:
        LDI 0x0040
        LDS R3, ES, R0
        LDI 2
        AND R3, R0
        JZ trap_putc_wait
        NOP
        LDI 0x0042
        STS R1, ES, R0
        JMP R10
        NOP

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
