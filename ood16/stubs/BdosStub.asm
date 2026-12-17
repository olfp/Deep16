; BdosStub.asm - the bridge from an ood16 call to a BDOS chapter call.
;
; BDOS is not an SWI. The caller sets R0 = function, R1 = argument (R4 is a
; fourth argument for the file calls) and R10:R11 = the return CS:PC, then
; far-jumps with JML R2 where R2:R3 = 0x4000:0. The chapter returns with
; JML R10. Nothing of that is expressible in Oberon here, so the bridge does
; it once and everything else calls it as an ordinary function:
;
;   Bdos.Call(fn, arg, r1) -> R0, with R1 stored through the r1 pointer
;
; Frame layout is OPV16's: actuals are pushed left to right, so at entry R13
; points at the last actual and FP+2 = r1, FP+3 = arg, FP+4 = fn. The return
; segment is read from CS rather than assumed to be 0, so the same stub works
; when the program runs in its own segment (CS=0x0800, the app-slice layout).
;
; BDOS uses R2..R9 as scratch, and read-slice even leaves R12 changed. The
; bridge therefore keeps its state on the stack, addressed through R13, which
; BDOS does not touch: saved ES, saved LR, saved FP, R11/R6 and the r1 pointer.
; R10:R11 are the far-call return pair and R0/R1 are the BDOS results.
;
; BDOS file calls describe caller buffers as DS offsets, but the copied flash
; writer reads the caller's source through ES. The bridge therefore enters
; BDOS with ES = caller DS and restores the caller's ES on return.

Bdos_Call:
        SUB R13, 1
        ST R14, R13, 0          ; save caller LR
        SUB R13, 1
        ST R12, R13, 0          ; save caller FP
        SUB R13, 1
        ST R11, R13, 0          ; save heap base
        SUB R13, 1
        ST R6, R13, 0           ; save zero register
        LD R7, R13, 4           ; r1 pointer (entry SP + 0)
        SUB R13, 1
        ST R7, R13, 0
        MVS R5, ES
        SUB R13, 1
        ST R5, R13, 0           ; SP = P-6: +0 ES +1 r1 +2 R6 +3 R11 +4 FP +5 LR

        ; return pair R10:R11 = CS : ret_bdos. Built before R0 holds an
        ; argument, because LDI writes R0.
        LDI ret_bdos
        MOV R11, R0
        MVS R0, CS              ; return to the segment we were called from
        MOV R10, R0

        ; target pair R2:R3 = 0x4000 : 0. 0x4000 cannot come from one LDI
        ; (it sits in the 0x4000-0xBFFF hole): LDI 0 then OR bit 14.
        LDI 0
        MOV R3, R0
        OR R0, 14
        MOV R2, R0

        LD R0, R13, 8           ; fn (entry SP + 2)
        LD R1, R13, 7           ; arg (entry SP + 1)
        MVS R5, DS
        MVS ES, R5              ; BDOS buffer reads use ES = caller DS
        JML R2
        NOP

ret_bdos:
        LD R5, R13, 0
        MVS ES, R5              ; restore caller ES
        LD R7, R13, 1           ; saved r1 pointer
        ST R1, R7, 0            ; second result through the caller's pointer
        LD R6, R13, 2           ; restore zero register
        LD R11, R13, 3          ; restore heap base
        LD R12, R13, 4          ; restore caller FP
        LD R14, R13, 5          ; restore caller LR
        ADD R13, 6              ; drop the bridge's saved cells
        ADD R13, 3              ; drop the three parameters
        JMP R14
        NOP

; Bdos_Call4(fn, arg, r4, r1): R0 result, R1 through the pointer.
; Actuals push left to right: entry SP + 0 = r1, +1 = r4, +2 = arg, +3 = fn.
; R5 is not used across the call; R4 is loaded with the fourth argument just
; before the far jump.
Bdos_Call4:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        SUB R13, 1
        ST R11, R13, 0
        SUB R13, 1
        ST R6, R13, 0
        LD R7, R13, 4
        SUB R13, 1
        ST R7, R13, 0
        MVS R5, ES
        SUB R13, 1
        ST R5, R13, 0           ; SP = P-6: +0 ES +1 r1 +2 R6 +3 R11 +4 FP +5 LR

        LDI ret_bdos4
        MOV R11, R0
        MVS R0, CS
        MOV R10, R0

        LDI 0
        MOV R3, R0
        OR R0, 14               ; 0x4000, composed because of the LDI hole
        MOV R2, R0

        LD R0, R13, 9           ; fn (entry SP + 3)
        LD R1, R13, 8           ; arg (entry SP + 2)
        LD R4, R13, 7           ; r4 (entry SP + 1)
        MVS R5, DS
        MVS ES, R5              ; BDOS buffer reads use ES = caller DS
        JML R2
        NOP

ret_bdos4:
        LD R5, R13, 0
        MVS ES, R5
        LD R7, R13, 1
        ST R1, R7, 0
        LD R6, R13, 2
        LD R11, R13, 3
        LD R12, R13, 4
        LD R14, R13, 5
        ADD R13, 6              ; drop the bridge's saved cells
        ADD R13, 4              ; drop the four parameters
        JMP R14
        NOP
