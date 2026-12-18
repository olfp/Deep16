\ screens/flash/asm.fth - a loadable Deep16 assembler for DeepForth.
\
\ Load it with:   s" asm" need
\
\ It adds CODE ... END-CODE.  A code word is an ordinary dictionary entry whose
\ CFA points at machine code in a reserved CS window, exactly like a kernel
\ primitive.  The header stays in the DS dictionary, so `see`, `'`, `forget`
\ and the search order keep working; the body runs through the normal near
\ `next` dispatch, so there is no far jump and no R10/R11 return convention.
\ END-CODE appends the usual `LDI next / MOV PC, R0 / NOP` unless the body
\ already emitted NEXT,.
\
\ Operands come from the stack, destination first, the same order the host
\ assembler writes them:
\
\   R1 R0 MOV,          MOV R1, R0
\   R1 5 LSI,           LSI R1, 5
\   R1 R2 ADD,          ADD R1, R2
\   R1 5 ADDI,          ADD R1, 5
\   R1 R2 -3 LD,        LD R1, [R2-3]
\   R1 R2 4 ST,         ST R1, [R2+4]
\   0x10 JZ,            JZ +0x10, relative to the instruction after JZ
\   R1 JMP,             JMP R1
\   NOP,
\   NEXT,               END-CODE emits this when the body did not.
\
\ The CS window is 0x8000..0xFF00 of FORTH.EXE's active code segment
\ (CS=0x5000).  The app's code chunk ends below 0x7000, so this range is
\ free.  `next` is fixed at 0x2000 in the app image; if that layout ever
\ moves, update next-addr here and tests/forth-asm.test.js together.
\
\ One limit worth knowing: `forget` rewinds the DS dictionary but not this
\ module's code-here.  Code words are not reclaimed automatically; code-reset
\ frees the whole CS window but invalidates every code word defined before it.
\
\ Assembly writes through ES=0.  If the raster/timer IRQs are enabled, an IRQ
\ can run between setting ES and the store and leave ES at 0xF000; assemble
\ before enabling interrupts (the board boots with them off).
\
\ Load the slice once: reloading it recreates code-here at 0x8000, so a later
\ code word can overwrite an earlier one.  code-reset is the deliberate way to
\ start over.

variable asm-state drop
variable asm-returned drop
variable code-here drop
0x8000 code-here !
0x8000 constant code-base
0xFF00 constant code-limit
0x2000 constant next-addr
0x5000 constant code-seg

0 constant R0
1 constant R1
2 constant R2
3 constant R3
4 constant R4
5 constant R5
6 constant R6
7 constant R7
8 constant R8
9 constant R9
10 constant R10
11 constant R11
12 constant R12
13 constant R13
14 constant R14
15 constant R15
12 constant FP
13 constant SP
14 constant LR
15 constant PC

: asm-error ( a u -- ) type cr quit ;

: check-4 ( n -- n )
  dup 16 u< 0= if s" asm: 4-bit value out of range" asm-error then ;

: check-5 ( n -- n )
  dup 16 u< if exit then
  dup 0xFFF0 u< 0= if exit then
  s" asm: 5-bit value out of range" asm-error ;

: check-9 ( n -- n )
  dup 256 u< if exit then
  dup 0xFF00 u< 0= if exit then
  s" asm: branch offset out of range" asm-error ;

\ ISA revision B zero-extends LDI's 15-bit field, so 0..0x7FFF is all it
\ carries. A negative value (0x8000..0xFFFF unsigned) is refused instead of
\ being masked into a different value; LSI, is the one-word negative load.
: check-ldi ( n -- n )
  dup 0x8000 u< 0= if s" asm: LDI value out of range (0..0x7FFF)" asm-error then ;

\ Emit one cell into CS.  ES is put back after every cell, so an error later
\ in the line cannot leave the console pointing at segment 0.
: code, ( x -- )
  asm-state @ 0= if s" asm: not inside CODE" asm-error then
  code-here @ code-limit u< 0= if s" asm: CODE space full" asm-error then
  code-here @ code-seg seg-base! es! 0xF000 seg-base!
  code-here @ 1+ code-here ! ;

: LDI, ( n -- ) check-ldi 0x7FFF and code, ;

: LSI, ( rd n -- )
  check-5
  0x1F and
  swap 0xF and 5 lshift
  or
  0x7E00 or code, ;

: MOV, ( rd rs -- )
  swap 0xF and 6 lshift
  swap 0xF and 2 lshift
  or 0xF800 or code, ;

: alu-reg, ( rd rs func -- )
  >r
  swap 0xF and 4 lshift
  swap 0xF and
  or
  r> 8 lshift or
  0xC000 or code, ;

: alu-imm, ( rd n func -- )
  >r
  swap 0xF and 4 lshift
  swap check-4
  or
  r> 8 lshift or
  0xC000 or code, ;

: ADD, ( rd rs -- ) 0x00 alu-reg, ;
: SUB, ( rd rs -- ) 0x02 alu-reg, ;
: CMP, ( rd rs -- ) 0x04 alu-reg, ;
: AND, ( rd rs -- ) 0x06 alu-reg, ;
: OR,  ( rd rs -- ) 0x0A alu-reg, ;
: XOR, ( rd rs -- ) 0x0C alu-reg, ;

: ADDI, ( rd n -- ) 0x01 alu-imm, ;
: SUBI, ( rd n -- ) 0x03 alu-imm, ;
: CMPI, ( rd n -- ) 0x05 alu-imm, ;
: ORI,  ( rd bit -- ) 0x0B alu-imm, ;
: XORI, ( rd bit -- ) 0x0D alu-imm, ;
: TBC,  ( rd bit -- ) 0x09 alu-imm, ;
: TBS,  ( rd bit -- ) 0x0F alu-imm, ;
: CLRB, ( rd bit -- ) 0x07 alu-imm, ;

\ LD/ST: rd, base, signed 5-bit offset.
: mem, ( rd rb off store? -- )
  >r
  check-5
  0x1F and
  >r
  0xF and 5 lshift
  swap 0xF and 9 lshift
  or
  r> or
  r> if 0xA000 else 0x8000 then
  or code, ;
: LD, ( rd rb off -- ) 0 mem, ;
: ST, ( rd rb off -- ) 1 mem, ;

: JZ,  ( off -- ) check-9 0x1FF and 0xE000 or code, ;
: JNZ, ( off -- ) check-9 0x1FF and 0xE200 or code, ;
: JC,  ( off -- ) check-9 0x1FF and 0xE400 or code, ;
: JNC, ( off -- ) check-9 0x1FF and 0xE600 or code, ;
: JN,  ( off -- ) check-9 0x1FF and 0xE800 or code, ;
: JNN, ( off -- ) check-9 0x1FF and 0xEA00 or code, ;
: JO,  ( off -- ) check-9 0x1FF and 0xEC00 or code, ;
: JNO, ( off -- ) check-9 0x1FF and 0xEE00 or code, ;

: JMP, ( rd -- ) 0xF and 2 lshift 0xFBC0 or code, ;
: NOP, ( -- ) 0xFFF0 code, ;

: NEXT, ( -- )
  next-addr LDI,
  PC R0 MOV,
  NOP,
  1 asm-returned ! ;

: CODE ( "name" -- )
  asm-state @ if s" asm: already inside CODE" asm-error then
  create
  here 2 -
  code-here @
  swap !
  1 asm-state !
  0 asm-returned ! ;

: END-CODE ( -- )
  asm-state @ 0= if s" asm: END-CODE without CODE" asm-error then
  asm-returned @ 0= if NEXT, then
  0 asm-state ! ;

: code-unused ( -- u ) code-limit code-here @ - ;
: code-reset ( -- ) code-base code-here ! ;
