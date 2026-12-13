; RtStub.asm - runtime state the language cannot name.
;
; Rt_SP returns the stack pointer, which a collector needs to know where the
; live frames end. No frame of its own: it reads R13 and returns.

Rt_SP:
        MOV R0, R13
        JMP R14
        NOP
