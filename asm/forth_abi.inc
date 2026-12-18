; ============================================================
; asm/forth_abi.inc - shared contract for FORTH.EXE (D16D)
;
; FORTH.EXE is a normal active-slot application loaded by the shell EXE
; loader: code at CS=0x5000, private data/dictionary at DS=0x6000, data stack
; in SS=0x2000, I/O in ES=0xF000. The small resident system segment remains
; DS=0x1000 for BIOS/shell/BDOS shared cells.
; ============================================================
.equ FORTH_CS_SEG, 0x5000
.equ FORTH_DS_SEG, 0x6000
.equ FORTH_STACK_SEG, 0x2000
.equ FORTH_ENTRY_OFF, 0x0100
.equ FORTH_SYS_DS_SEG, 0x1000
.equ FORTH_PS2_LAYOUT_CELL, 0xFFC1
.equ FORTH_SPI_CAPS_CELL, 0xFFC0
