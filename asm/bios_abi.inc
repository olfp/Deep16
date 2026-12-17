; ============================================================
; asm/bios_abi.inc - explicit cross-chapter contract constants
;
; Shared by the flat kernel chapter and the system chapter. The BIOS chapter
; itself owns its data and function table; these are the fixed ABI pins that
; other chapters may rely on without including a BIOS label.
; ============================================================
.equ BIOS_SEG, 0x3000
.equ BIOS_ENTRY, 0x0000
.equ BIOS_FN_COUNT, 28
.equ BIOS_UART_READY, 13
; Console text attribute cell in the BIOS-owned data block (CS offset).
.equ BIOS_TEXT_ATTR, 0x0030
; System chapter: dense relative chapter at CS=0x3000:0x1000; its first label
; is ill_handler, which the flat ILL trampoline enters.
.equ SYS_BASE, 0x1000
.equ SYS_ILL_HANDLER, 0x1060
; Shared high-DS PS/2 layout selector (written by Forth, read by the BIOS).
.equ BIOS_PS2_LAYOUT_CELL, 0xFFC1
; Showcase menu segment (flat-staged, entered from BIOS function 6).
.equ BIOS_SHOWCASE_SEG, 0x04A0
.equ BIOS_SHOWCASE_ENTRY, 0x0334
.equ BIOS_SHOWCASE_HEADER, 0x03E4
