; RtStub.asm - runtime state the language cannot name.
;
; Rt_SP returns the stack pointer, which a collector needs to know where the
; live frames end. No frame of its own: it reads R13 and returns.

Rt_SP:
        MOV R0, R13
        JMP R14
        NOP

; Rt_StackGet(off): one cell of the frame area.
;
; The segment is DS, not SS, and that is deliberate: generated code reaches
; locals and parameters with LD/ST through DS and only *counts* frames down
; with SP. Keeping frames in DS is what makes a pointer to a local a plain
; 16-bit DS offset, so a VAR parameter works without a segment:offset pair.
; The stack therefore lives in DS below the statics (SP starts high, statics
; begin at 0x2000), and SS carries nothing of ours.
;
; The epilogue drops the one parameter like every framed call.
Rt_StackGet:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        MOV R2, R12
        ADD R2, 2
        LD R2, R2, 0            ; R2 = SS-relative offset
        LDS R0, DS, R2
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 1              ; drop the one parameter
        JMP R14
        NOP

; Rt_HeapTop returns the bump pointer, which is the end of the live heap.
Rt_HeapTop:
        MOV R0, R11
        JMP R14
        NOP

; Rt_HeapBase: the linker sets R11 to the heap base before any module runs, so
; reading it here is reading that constant. Called once, lazily, by
; HeapCore.Alloc.
Rt_HeapBase:
        MOV R0, R11
        JMP R14
        NOP

; Rt_TypeGuard(p, targetDesc): return p when the object's descriptor chain
; reaches targetDesc, else 0. Both actuals are on the stack at entry:
; [SP] = targetDesc, [SP+1] = p. The callee drops both. Descriptors are
; [size, base descriptor, pointer bitmap...], so the chain walk follows the
; word at offset 1 and exits at a zero base.
Rt_TypeGuard:
        LD R2, R13, 0           ; target descriptor
        LD R3, R13, 1           ; pointer value
        ADD R13, 2              ; drop both actuals
        LDI 0                   ; R0 = 0 (not found / NIL)
        CMP R3, 0
        JZ Rt_TypeGuard_ret
        NOP
        SUB R3, 1
        LD R1, R3, 0            ; descriptor = Mem[p-1]
        ADD R3, 1               ; restore p for the success return
Rt_TypeGuard_loop:
        CMP R1, R2
        JZ Rt_TypeGuard_found
        NOP
        CMP R1, 0
        JZ Rt_TypeGuard_ret
        NOP
        LD R1, R1, 1            ; base descriptor
        CMP R1, R1
        JZ Rt_TypeGuard_loop
        NOP
Rt_TypeGuard_found:
        MOV R0, R3
Rt_TypeGuard_ret:
        JMP R14
        NOP

; Rt_Fail: say so on the console, then stop. The board UART has a one-byte
; TX FIFO on the tile build, so each byte waits for status bit 1 first.
Rt_Fail:
        LDI 0x7800
        MOV R0, R0 << 1         ; 0xF000 under ISA revision B
        MVS ES, R0
        LDI Rt_Fail_putc
        MOV R2, R0              ; R2 = byte writer (kept across calls)
        LDI 'H'
        MOV R1, R0
        LDI Rt_Fail_h
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_h:
        LDI 'E'
        MOV R1, R0
        LDI Rt_Fail_e
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_e:
        LDI 'A'
        MOV R1, R0
        LDI Rt_Fail_a
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_a:
        LDI 'P'
        MOV R1, R0
        LDI Rt_Fail_p
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_p:
        LDI '!'
        MOV R1, R0
        LDI Rt_Fail_b
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_b:
        LDI 10
        MOV R1, R0
        LDI Rt_Fail_nl
        MOV R10, R0
        JMP R2
        NOP
Rt_Fail_nl:
        HLT

Rt_Fail_putc:
Rt_Fail_putc_wait:
        LDI 0x0040
        LDS R3, ES, R0
        LDI 2
        AND R3, R0
        JZ Rt_Fail_putc_wait
        NOP
        LDI 0x0042
        STS R1, ES, R0
        JMP R10
        NOP
