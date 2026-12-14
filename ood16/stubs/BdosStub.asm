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
; Frame layout is OPV16's: actuals are pushed left to right, so FP+2 = r1,
; FP+3 = arg, FP+4 = fn. The return segment is read from CS rather than
; assumed to be 0, so the same stub works when the program runs in its own
; segment (CS=0x0800, the app-slice layout).

Bdos_Call:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        LD R8, R12, 4           ; fn
        LD R9, R12, 3           ; arg
        LD R7, R12, 2           ; address of the r1 result

        ; return pair R10:R11 = CS 0 : ret_bdos. Built before R0 holds an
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

        MOV R0, R8
        MOV R1, R9
        JML R2
        NOP

ret_bdos:
        ST R1, R7, 0            ; second result through the caller's pointer
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 3              ; drop the three parameters
        JMP R14
        NOP

; Bdos_Call4(fn, arg, r4, r1): R0 result, R1 through the pointer.
; Actuals push left to right: FP+2 = r1, FP+3 = r4, FP+4 = arg, FP+5 = fn.
; R6 is the zero register in this convention and is left alone; R5 carries the
; fourth argument because R4 is the BDOS register itself.
Bdos_Call4:
        SUB R13, 1
        ST R14, R13, 0
        SUB R13, 1
        ST R12, R13, 0
        MOV R12, R13
        LD R8, R12, 5           ; fn
        LD R9, R12, 4           ; arg
        LD R5, R12, 3           ; r4
        LD R7, R12, 2           ; address of the r1 result

        LDI ret_bdos4
        MOV R11, R0
        MVS R0, CS              ; return to the segment we were called from
        MOV R10, R0

        LDI 0
        MOV R3, R0
        OR R0, 14               ; 0x4000, composed because of the LDI hole
        MOV R2, R0

        MOV R4, R5
        MOV R0, R8
        MOV R1, R9
        JML R2
        NOP

ret_bdos4:
        ST R1, R7, 0
        MOV R13, R12
        LD R12, R13, 0
        ADD R13, 1
        LD R14, R13, 0
        ADD R13, 1
        ADD R13, 4              ; drop the four parameters
        JMP R14
        NOP
