; =============================================
; BIOS implementation for the Deep16 kernel (D16D board chapter)
;
; Segment-relative BIOS chapter for CS=0x3000, entry offset 0. Every internal
; label is a chapter offset; data lives in the BIOS-owned block below and is
; reached through CS. The kernel reaches BIOS through SWI (vector 2); the ILL
; trap trampoline lives in the kernel flat image and far-jumps to SYS_BASE.
;
; ABI contract constants are in asm/bios_abi.inc; tests/contract-bios checks
; the function table, data cells and segment entry.
; =============================================
; Assembler constants owned by the BIOS chapter (no kernel symbols).
.equ SP R13
.equ SCR R8
.equ TIB R6
.equ >IN R5
.equ KBD_STATUS 0x0060
.equ KBD_DATA   0x0062
.equ CONSOLE_STATUS 0x0060
.equ CONSOLE_DATA   0x0062
.equ ECHO_FLAG  0x0064
.equ TIB_LIMIT 128
.equ ATTR_MASK 0x00FF
.equ TILE_MAP_ROWS 26
.ifdef CONSOLE_UART
.ifdef D16D
.equ BIOS_UART_READY, 13
.equ BIOS_FN_COUNT, 28             ; 25 = reset-gfx, 26 = reset-audio, 27 = cls
.else
.equ BIOS_UART_READY, 6
.equ BIOS_FN_COUNT, 24              ; ..22 plus f23 SIC write
.endif
.else
.equ BIOS_FN_COUNT, 6
.endif
.ifdef CONSOLE_UART
.org 0
.else

.endif
.code
bios_entry:
.ifdef D16SEG
    ; SWI enters with shadow SS=0/DS=0. The Forth data stack is in 0x2000 and
    ; the kernel/BIOS data is in 0x1000, so the shadow context must match
    ; before the first push or data access.
    LDI 0x1000
    MVS DS, R0
    LDI 0x2000
    MVS SS, R0
.endif
.ifdef D16D
    ; The division handlers save registers on SP; use a reserved area.
.ifdef D16SEG
    LDI 0x2F00
.else
    LDI 0x6B80
    MOV R0, R0 << 1
.endif
    MOV SP, R0
.endif
    ; Dispatch on the function code in the **caller's** R0 through the table
    ; below. This used to be a chain of CMP/JNZ tests, one per function, so the
    ; block's length depended on how many functions there were and every routine
    ; had to carry its own number.
    ;
    ; The handler runs in the shadow bank, so the caller's registers are the
    ; *inactive* ones and SMV is the only way to reach them (spec 3.3): R0 is the
    ; function number and R1..R3 are its parameters. The answer travels the other
    ; way - the handler leaves it in its own R0 and the caller reads it back with
    ; SMV Rx, AR0, because RETI copies nothing (spec 4.9).
    ;
    ; What a caller may keep across the call: R0-R3 and R13/R14 are banked, so
    ; its copies survive; R4, R7 and R9-R12 are the handler's scratch; SCR (R8)
    ; is the shared cursor and is meant to change. R5 (>IN) and R6 (TIB) are
    ; the kernel's: a handler leaves them alone, or (the PS/2 sender) saves
    ; them to BIOS cells first, so no call site has to park >IN.
    SMV R1, AR0               ; R1 = function code
    LDI BIOS_FN_COUNT
    CMP R1, R0
    JN bios_jtab_ok           ; in range: 0 .. BIOS_FN_COUNT-1
    NOP
    ; Out of range. The old chain fell off the end into the last routine, so
    ; an unknown code silently ran getstr and waited for a key.
    ; A label resolves to a 20-bit address, but LDI takes a 15-bit signed
    ; immediate, so the delta is what fits. CS is already 0xF800, so the
    ; segment offset is also the jump target.
    ; MOV PC, Rx is the delayed, absolute jump form. ADD R15, Rx is the
    ; non-delayed, register-relative form (PC <- PC + 1 + Rx); this path uses
    ; MOV because R0 holds a segment offset, not a delta.
    LDI bios_unknown
    MOV PC, R0
    NOP
bios_jtab_ok:
    MOV R3, PC                ; own address + 1, so no address is baked in
bios_jtab_add:
    ADD R3, BIOS_JTABLE - bios_jtab_add
    ADD R3, R1                ; one word per entry, so the code is the index
    LDS R1, CS, R3            ; the table sits in this segment
    JMP R1
    NOP
BIOS_JTABLE:
    .word bios_f0
    .word bios_f1
    .word bios_f2
    .word bios_f3
    .word bios_f4
    .word bios_f5
.ifdef D16D
    .word bios_f6
    .word bios_f7
    .word bios_f8
    .word bios_sfx
    .word bios_sfx_tick
    .word bios_sfx_pump
    .word bios_kbd_read
.endif
.ifdef CONSOLE_UART
    .word bios_uart_ready
.ifdef D16D
    .word bios_f14   ; 14: i2s read/write
    .word bios_f15   ; 15: sic read/write
    .word bios_f16
.endif
.ifndef D16D
    .word bios_unknown, bios_unknown, bios_unknown, bios_unknown
    .word bios_unknown, bios_unknown, bios_unknown, bios_unknown
    .word bios_unknown, bios_f16
.endif
    .word bios_f17
    .word bios_f18
    .word bios_f19
    .word bios_f20
    .word bios_f21
    .word bios_f22
    .word bios_f23
.ifdef D16D
    .word bios_f24
    .word bios_f25
    .word bios_f26
    .word bios_f27
.endif
.endif

; ============================================================
; BIOS-owned data block (chapter-relative, CS access).
; Fixed ABI cells start at offset 0x0030; code follows the block.
; ============================================================
.org 0x0030
; Fixed ABI cell: console text attribute (0x8000 | pair<<12 | style<<9).
; Forth reaches it through the ES window at BIOS segment 0x3000; the kernel's
; reset-gfx wrapper resets it there. BIOS reads/writes it through CS.
bios_text_attr:
    .word 0x8000
; BIOS f6 clears these five in one contiguous run, so keep the order.
bios_out_col:
    .word 0
bios_out_esc:
    .word 0
bios_tile_row:
    .word 0
bios_tile_off:
    .word 0
bios_tile_col:
    .word 0
bios_gfx_r5:
    .word 0
bios_gfx_r6:
    .word 0
bios_csi_param:
    .word 0
bios_csi_p0:
    .word 0
bios_csi_p1:
    .word 0
bios_csi_np:
    .word 0
bios_csi_priv:
    .word 0
bios_gs_active:
    .word 0
bios_gs_ptr:
    .word 0
bios_utx_lr:
    .word 0
ps2_r5:
    .word 0
ps2_r6:
    .word 0
ps2_lr:
    .word 0
ps2_count:
    .word 0
ps2_save_r2:
    .word 0
ps2_save_r9:
    .word 0
ps2_st_state:
    .word 0
ps2_st_deadline:
    .word 0
ps2_st_count:
    .word 0
ps2_st_toggle:
    .word 0
ps2_st_phase:
    .word 0
bios_ps2_layout_old:
    .word 0
ill_pc_save_bios:
    .word 0
sfx_sv:
    .word 0, 0, 0, 0, 0, 0, 0, 0, 0
sfx_frames:
    .word 0
sfx_filt:
    .word 0
sfx_stream:
    .word 0
sfx_lfsr:
    .word 0
sfx_env:
    .word 0
sfx_phase:
    .word 0
; step, step-delta, amplitude, mode, alternate step
sfx_table:
    .word 0x0000, 0x0080, 0x2000, 3, 0x0000   ; 1 flap: noise puff
    .word 0x0AAE, 0x0000, 0x2000, 1, 0x1005   ; 2 score: 880 -> 1320
    .word 0x0AAE, 0xFFF0, 0x2000, 2, 0x0000   ; 3 death: 880 -> 220 sweep
    .word 0x02AB, 0x0000, 0x2000, 1, 0x0401   ; 4 waka: 220 / 330
    .word 0x0803, 0x0000, 0x1800, 0, 0x0000   ; 5 eat: 660
    .word 0x0500, 0x0000, 0x2000, 0, 0x0000   ; 6 hop: 412
    .word 0x0A00, 0x0000, 0x2000, 0, 0x0000   ; 7 splash: 824
    .word 0x0557, 0x0010, 0x2000, 2, 0x0000   ; 8 rise: 440 -> 1100
; Default palette set: RGB332 repeated for text, art and sprite banks, then
; a zero spare bank.  Matches tilepal3.hex's power-up seed.
bios_pal_set:
    .word 0x0000, 0x00FF, 0x00E0, 0x001C
    .word 0x0003, 0x00FC, 0x001F, 0x00E3
    .word 0x0092, 0x00B6, 0x006D, 0x00DB
    .word 0x00E9, 0x00D3, 0x00FE, 0x00FF
    .word 0x0000, 0x00FF, 0x00E0, 0x001C
    .word 0x0003, 0x00FC, 0x001F, 0x00E3
    .word 0x0092, 0x00B6, 0x006D, 0x00DB
    .word 0x00E9, 0x00D3, 0x00FE, 0x00FF
    .word 0x0000, 0x00FF, 0x00E0, 0x001C
    .word 0x0003, 0x00FC, 0x001F, 0x00E3
    .word 0x0092, 0x00B6, 0x006D, 0x00DB
    .word 0x00E9, 0x00D3, 0x00FE, 0x00FF
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
; PS/2 Set-2 layout tables, 2 layouts x 256 words (DE, US), embedded in BIOS
; data so no host overlay is needed. Generated from scripts/make_ps2map.mjs.
.equ PS2_LAYOUT_COUNT, 2
bios_ps2_layout:
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0909, 0xb05e, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x5171, 0x2131, 0x0000
    .word 0x0000, 0x0000, 0x5979, 0x5373, 0x4161, 0x5777, 0x2232, 0x0000
    .word 0x0000, 0x4363, 0x5878, 0x4464, 0x4565, 0x2434, 0xa733, 0x0000
    .word 0x0000, 0x2020, 0x5676, 0x4666, 0x5474, 0x5272, 0x2535, 0x5676
    .word 0x0000, 0x4e6e, 0x4262, 0x4868, 0x4767, 0x5a7a, 0x2636, 0x0000
    .word 0x0000, 0x0000, 0x4d6d, 0x4a6a, 0x5575, 0x2f37, 0x2838, 0x0000
    .word 0x0000, 0x3b2c, 0x4b6b, 0x4969, 0x4f6f, 0x3d30, 0x2939, 0x0000
    .word 0x0000, 0x3a2e, 0x5f2d, 0x4c6c, 0xd6f6, 0x5070, 0x3fdf, 0x0000
    .word 0x0000, 0x0000, 0xc4e4, 0x0000, 0xdcfc, 0x60b4, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0d0d, 0x2a2b, 0x0000, 0x2723, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0808, 0x0000
    .word 0x0000, 0x3131, 0x0000, 0x3434, 0x3737, 0x0000, 0x0000, 0x0000
    .word 0x3030, 0x2e2e, 0x3232, 0x3535, 0x3636, 0x3838, 0x1b1b, 0x0000
    .word 0x0000, 0x2b2b, 0x3333, 0x2d2d, 0x2a2a, 0x3939, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x4040, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0xb2b2, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0xacac, 0x0000, 0xb3b3, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0xb5b5, 0x0000, 0x0000, 0x7b7b, 0x5b5b, 0x0000
    .word 0x0000, 0x7c7c, 0x0000, 0x0000, 0x0000, 0x7d7d, 0x5d5d, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x5c5c, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x7e7e, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0909, 0x7e60, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x5171, 0x2131, 0x0000
    .word 0x0000, 0x0000, 0x5a7a, 0x5373, 0x4161, 0x5777, 0x4032, 0x0000
    .word 0x0000, 0x4363, 0x5878, 0x4464, 0x4565, 0x2434, 0x2333, 0x0000
    .word 0x0000, 0x2020, 0x0000, 0x4666, 0x5474, 0x5272, 0x2535, 0x5676
    .word 0x0000, 0x4e6e, 0x4262, 0x4868, 0x4767, 0x5979, 0x5e36, 0x0000
    .word 0x0000, 0x0000, 0x4d6d, 0x4a6a, 0x5575, 0x2637, 0x2a38, 0x0000
    .word 0x0000, 0x3c2c, 0x4b6b, 0x4969, 0x4f6f, 0x2930, 0x2839, 0x0000
    .word 0x0000, 0x3e2e, 0x3f2f, 0x4c6c, 0x3a3b, 0x5070, 0x5f2d, 0x0000
    .word 0x0000, 0x0000, 0x2227, 0x0000, 0x7b5b, 0x2b3d, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0d0d, 0x7d5d, 0x0000, 0x7c5c, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0808, 0x0000
    .word 0x0000, 0x3131, 0x0000, 0x3434, 0x3737, 0x0000, 0x0000, 0x0000
    .word 0x3030, 0x2e2e, 0x3232, 0x3535, 0x3636, 0x3838, 0x1b1b, 0x0000
    .word 0x0000, 0x2b2b, 0x3333, 0x2d2d, 0x2a2a, 0x3939, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
    .word 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000


.code
bios_f0:
    ; 0: bver -> the handler's R0 = 0x0100 (BIOS 1.0, major << 8 | minor),
    ; which the caller picks up with SMV Rx, AR0. `ver` prints the same pair.
    LDI 0x0100
    RETI
    NOP

; =============================================
; UART console BIOS (CONSOLE_UART) - D16MINI.md §7.3
; =============================================
; The serial build of the same six functions, with the same calling convention
; (function number in the caller's R0, parameters in R1..R3, the answer in the
; handler's R0), so nothing above this block changes: only what "the screen" is.
; The port is at ES:0x0040 (status: b0 RX-ready, b1 TX-ready) and ES:0x0042
; (data), the same shape as the keyboard port at 0x0060/0x0062. Nothing here
; touches SCR or the 0xF1000 buffer.
;
; The screen build below is byte-for-byte what it always was - apart from how
; the parameters arrive: with CONSOLE_UART undefined the whole `.ifdef` branch is
; dropped before either pass runs.
.ifdef CONSOLE_UART

uart_tx:
    ; Normal entry: load the console column from its cell.
    LDI bios_tile_col
    MOV R7, R0
    LDS R11, CS, R7
uart_tx_keep:
    ; The console output is the tile screen. On the D16D board the UART is a
    ; separate stream for `serial`/`xmodem`, so it is not mirrored; the
    ; D16MINI serial build still sends every console byte to the UART, and the
    ; D16D simulator/tests define CONSOLE_MIRROR so they can capture it.
.ifdef CONSOLE_MIRROR
    LDI uart_mirror
    MOV PC, R0
    NOP
.else
  .ifdef D16D
    ; The board's console is the tile screen. Kernel put_char mirrors through
    ; ECHO_FLAG bit 7; the shell/hardware bridge uses bit 6 as a separate
    ; BIOS-side mirror flag so serial smoke tests can capture shell and .EXE
    ; output without duplicating the kernel path. With bit 6 clear this stays
    ; a zero-cost tile-only path.
    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; ES = 0xF000 (MMIO)
    LDI ECHO_FLAG
    MOV R7, R0
    LDS R3, ES, R7
    LDI 0x0040
    MOV R7, R0
    AND R3, R7
    JZ utx_mirror_return
    NOP
    LDI uart_mirror
    MOV PC, R0
    NOP
  .else
    LDI uart_mirror
    MOV PC, R0
    NOP
  .endif
.endif
utx_mirror_return:
    ; putstr entry: R11 already holds the column. The tile column lives in a
    ; register for the whole string so the PSRAM-backed cell cannot break the
    ; banner between characters.
    LDI bios_utx_lr
    MOV R10, R0
    STS LR, CS, R10
    LDI bios_out_esc
    MOV R7, R0
    LDS R9, CS, R7
    LDI 0
    CMP R9, R0
    JZ utx_idle
    NOP
    LDI 1
    CMP R9, R0
    JZ utx_esc
    NOP
    LDI utx_csi
    MOV PC, R0
    NOP

utx_idle:
    LDI 27
    CMP R1, R0
    JZ utx_esc_start
    NOP
    LDI utx_char
    MOV PC, R0
    NOP

utx_esc_start:
    LDI 1
    MOV R9, R0
    STS R9, CS, R7
    LDI utx_esc_reset
    MOV PC, R0
    NOP

utx_esc_reset:
    LDI bios_csi_param
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI bios_csi_p0
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI bios_csi_p1
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI bios_csi_np
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI bios_csi_priv
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI utx_done
    MOV PC, R0
    NOP

utx_esc:
    LDI 0x5B
    CMP R1, R0
    JZ utx_csi_start
    NOP
    LDI 0
    MOV R9, R0
    STS R9, CS, R7
    LDI utx_done
    MOV PC, R0
    NOP

utx_csi_start:
    LDI 2
    MOV R9, R0
    STS R9, CS, R7
    LDI utx_esc_reset
    MOV PC, R0
    NOP

utx_csi:
    ; digit 0..9?
    LDI 0x30
    CMP R1, R0
    JC utx_csi_notdigit
    NOP
    LDI 0x3A
    CMP R1, R0
    JC utx_csi_digit
    NOP
utx_csi_notdigit:
    LDI 0x3B                    ; ';'
    CMP R1, R0
    JZ utx_csi_semi
    NOP
    LDI 0x3F                    ; '?'
    CMP R1, R0
    JZ utx_csi_priv
    NOP
    ; final byte
    LDI 0
    MOV R9, R0
    STS R9, CS, R7
    LDI 0x48                    ; 'H'
    CMP R1, R0
    JZ utx_cursor
    NOP
    LDI 0x66                    ; 'f'
    CMP R1, R0
    JZ utx_cursor
    NOP
    LDI 0x4A                    ; 'J'
    CMP R1, R0
    JZ utx_clear
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_csi_digit:
    LDI 0x30
    SUB R1, R0
    LDI bios_csi_param
    MOV R7, R0
    LDS R3, CS, R7
    ; param = param*10 + digit
    MOV R10, R3
    SL R10, 1
    SL R3, 3                    ; 8*param
    ADD R3, R10                 ; 10*param
    ADD R3, R1
    STS R3, CS, R7
    LDI utx_done
    MOV PC, R0
    NOP

utx_csi_semi:
    LDI bios_csi_np
    MOV R7, R0
    LDS R3, CS, R7
    LDI 0
    CMP R3, R0
    JNZ utx_csi_semi1
    NOP
    LDI bios_csi_param
    MOV R10, R0
    LDS R3, CS, R10
    LDI bios_csi_p0
    MOV R10, R0
    STS R3, CS, R10
    LDI utx_csi_semi_done
    MOV PC, R0
    NOP
utx_csi_semi1:
    LDI 1
    CMP R3, R0
    JNZ utx_csi_semi_done
    NOP
    LDI bios_csi_param
    MOV R10, R0
    LDS R3, CS, R10
    LDI bios_csi_p1
    MOV R10, R0
    STS R3, CS, R10
utx_csi_semi_done:
    LDI bios_csi_np
    MOV R7, R0
    ADD R3, 1                   ; (np already loaded; 0->1, 1->2)
    STS R3, CS, R7
    LDI bios_csi_param
    MOV R10, R0
    LDI 0
    STS R0, CS, R10
    LDI utx_done
    MOV PC, R0
    NOP

utx_csi_priv:
    LDI bios_csi_priv
    MOV R7, R0
    LDI 1
    STS R0, CS, R7
    LDI utx_done
    MOV PC, R0
    NOP

utx_cursor:
    ; row = np>=1 ? p0 : param ; col = np>=2 ? p1 : (np==1 ? param : 1)
    LDI bios_csi_np
    MOV R7, R0
    LDS R3, CS, R7
    LDI 1
    CMP R3, R0
    JN utx_cursor_default
    NOP
    LDI bios_csi_p0
    MOV R7, R0
    LDS R9, CS, R7                ; rowp
    LDI 2
    CMP R3, R0
    JN utx_cursor_colparam
    NOP
    LDI bios_csi_p1
    MOV R7, R0
    LDS R10, CS, R7               ; colp
    LDI utx_cursor_apply
    MOV PC, R0
    NOP
utx_cursor_colparam:
    LDI bios_csi_param
    MOV R7, R0
    LDS R10, CS, R7
    LDI utx_cursor_apply
    MOV PC, R0
    NOP
utx_cursor_default:
    LDI bios_csi_param
    MOV R7, R0
    LDS R9, CS, R7
    LDI 1
    MOV R10, R0
utx_cursor_apply:
    ; row 1-based -> 0..23
    LDI 0
    CMP R9, R0
    JZ utx_cursor_row0
    NOP
    SUB R9, 1
    LDI 24
    CMP R9, R0
    JN utx_cursor_row_ok
    NOP
    LDI 23
    MOV R9, R0
utx_cursor_row_ok:
    LDI bios_tile_row
    MOV R7, R0
    STS R9, CS, R7
    LDI utx_cursor_col
    MOV PC, R0
    NOP
utx_cursor_row0:
    LDI bios_tile_row
    MOV R7, R0
    LDI 0
    STS R0, CS, R7
utx_cursor_col:
    LDI 0
    CMP R10, R0
    JZ utx_cursor_col0
    NOP
    SUB R10, 1
    LDI 80
    CMP R10, R0
    JN utx_cursor_col_ok
    NOP
    LDI 79
    MOV R10, R0
utx_cursor_col_ok:
    MOV R11, R10
    LDI utx_cursor_publish
    MOV PC, R0
    NOP
utx_cursor_col0:
    LDI 0
    MOV R11, R0
utx_cursor_publish:
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_clear:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x1000
    MOV R3, R0
    LDI 0
    MOV R9, R0
    LDI 2132
    MOV R10, R0
utx_clear_loop:
    STS R9, ES, R3
    ADD R3, 1
    SUB R10, 1
    JNZ utx_clear_loop
    NOP
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_char:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 13
    CMP R1, R0
    JZ utx_cr
    NOP
    LDI 10
    CMP R1, R0
    JZ utx_lf
    NOP
    LDI 8
    CMP R1, R0
    JZ utx_bs
    NOP
    LDI 0x20
    CMP R1, R0
    JC utx_done
    NOP
    ; Map the byte to a text-page glyph slot. R2 is putstr's string pointer,
    ; and R5/R6 belong to the caller, so the helper uses only R0/R1.
    LDI utx_glyph_helper
    MOV R7, R0
    LINK
    JMP R7
    NOP
utx_map_done:
    ; text_attr already holds 0x8000 | pair<<12 | style<<9, so one OR sets
    ; mode, pair and style.
    LDI bios_text_attr
    MOV R7, R0
    LDS R4, CS, R7
    OR R1, R4
    ; physical row = (tile_row + tile_off) % 26
    LDI bios_tile_row
    MOV R7, R0
    LDS R3, CS, R7
    LDI bios_tile_off
    MOV R7, R0
    LDS R9, CS, R7
    ADD R3, R9
    LDI TILE_MAP_ROWS
    CMP R3, R0
    JN utx_phys_ok
    NOP
    LDI TILE_MAP_ROWS
    SUB R3, R0
utx_phys_ok:
    ; addr = 0x1000 + phys*82 + col
    MOV R10, R3
    SL R10, 6
    MOV R7, R3
    SL R7, 4
    ADD R10, R7
    MOV R7, R3
    SL R7, 1
    ADD R10, R7
    ADD R10, R11
    LDI 0x1000
    ADD R10, R0
    STS R1, ES, R10
    ; col++
    ADD R11, 1
    LDI 80
    CMP R11, R0
    JN utx_col_store
    NOP
    LDI 0
    MOV R11, R0
    LDI utx_newline
    MOV PC, R0
    NOP
utx_col_store:
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_cr:
    LDI 0
    MOV R11, R0
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_bs:
    LDI 0
    CMP R11, R0
    JZ utx_bs_cursor
    NOP
    SUB R11, 1
    ; clear the cell at this column
    LDI bios_tile_row
    MOV R7, R0
    LDS R3, CS, R7
    LDI bios_tile_off
    MOV R7, R0
    LDS R10, CS, R7
    ADD R3, R10
    LDI TILE_MAP_ROWS
    CMP R3, R0
    JN utx_bs_phys
    NOP
    LDI TILE_MAP_ROWS
    SUB R3, R0
utx_bs_phys:
    MOV R10, R3
    SL R10, 6
    MOV R7, R3
    SL R7, 4
    ADD R10, R7
    MOV R7, R3
    SL R7, 1
    ADD R10, R7
    ADD R10, R11
    LDI 0x1000
    ADD R10, R0
    LDI 0
    MOV R1, R0
    STS R1, ES, R10
utx_bs_cursor:
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_lf:
utx_newline:
    LDI bios_tile_row
    MOV R7, R0
    LDS R3, CS, R7
    ADD R3, 1
    LDI 24
    CMP R3, R0
    JN utx_row_store
    NOP
    ; scroll: row offset advances, row stays at 23, the new bottom row clears
    LDI bios_tile_off
    MOV R7, R0
    LDS R9, CS, R7
    ADD R9, 1
    LDI TILE_MAP_ROWS
    CMP R9, R0
    JN utx_off_store
    NOP
    LDI 0
    MOV R9, R0
utx_off_store:
    STS R9, CS, R7
    LDI 23
    MOV R3, R0
    ; physical row = (23 + off) % 26
    MOV R10, R9
    LDI 23
    MOV R1, R0
    ADD R10, R1
    LDI TILE_MAP_ROWS
    CMP R10, R0
    JN utx_clr_phys
    NOP
    LDI TILE_MAP_ROWS
    SUB R10, R0
utx_clr_phys:
    ; addr = 0x1000 + phys*82 in R9. It must NOT live in R0: LDI always writes
    ; R0, so loading the loop count into R0 would make the STS below clear a
    ; row at ES:0x52 instead of the tilemap - which is exactly the bug where the
    ; scrolled-out first line stayed visible at the bottom of the screen.
    MOV R9, R10
    SL R9, 6
    MOV R7, R10
    SL R7, 4
    ADD R9, R7
    MOV R7, R10
    SL R7, 1
    ADD R9, R7
    LDI 0x1000
    ADD R9, R0
    LDI 0
    MOV R1, R0              ; tile 0 is the space glyph
    LDI 82
    MOV R10, R0
utx_clr_loop:
    STS R1, ES, R9
    ADD R9, 1
    SUB R10, 1
    JNZ utx_clr_loop
    NOP
utx_row_store:
    LDI bios_tile_row
    MOV R7, R0
    STS R3, CS, R7
    LDI 0
    MOV R11, R0
    LDI tile_cursor
    LINK
    JMP R0
    NOP
    LDI utx_done
    MOV PC, R0
    NOP

utx_done:
    LDI bios_tile_col
    MOV R7, R0
    STS R11, CS, R7
    LDI bios_out_col
    MOV R7, R0
    STS R11, CS, R7
    LDI bios_utx_lr
    MOV R10, R0
    LDS LR, CS, R10
    JMP LR
    NOP



; tile_cursor: publish the visible cursor and row offset to the DVI tile engine.
tile_cursor:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R3, R11
    LDI bios_tile_row
    MOV R7, R0
    LDS R9, CS, R7
    MOV R10, R9
    SL R10, 8
    MOV R0, R3
    SL R0, 1
    OR R10, R0
    ADD R10, 1
    LDI 0x2000
    MOV R7, R0
    STS R10, ES, R7
    LDI bios_tile_off
    MOV R7, R0
    LDS R10, CS, R7
    LDI 0x2002
    MOV R7, R0
    STS R10, ES, R7
    JMP LR
    NOP

bios_f1:
    ; 1: binit -> clear the terminal: home, erase display, erase scrollback.
    ;
    ; ANSI ED (ESC[2J) erases the display but does NOT move the cursor, so a
    ; terminal that only got the 2J drew the banner wherever the cursor
    ; happened to be. The bitmap build homes by setting SCR = 0x1000; the
    ; terminal needs ESC[H for the same thing. 3J also drops the scrollback so
    ; a fresh boot starts on an empty screen; terminals that do not know it
    ; ignore the sequence.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 27                 ; ESC
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI '['                ; '['
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 'H'                ; 'H' (home: ED does not move the cursor)
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 27                 ; ESC
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI '['                ; '['
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI '2'                ; '2'
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 'J'                ; 'J' (erase display)
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 27                 ; ESC
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI '['                ; '['
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI '3'                ; '3'
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 'J'                ; 'J' (erase scrollback)
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; The keyboard setup lives in the BIOS now. Start it here, but do not wait:
    ; ps2_start only arms the state machine and the console poll points advance
    ; it one bounded step at a time. The simulator/IDE mirror build has no
    ; keyboard model, so it leaves the machine idle.
.ifdef D16D
  .ifndef CONSOLE_MIRROR
    LDI ps2_start
    MOV R4, R0
    LINK
    JMP R4
    NOP
  .endif
.endif
    RETI
    NOP

bios_uart_ready:
    ; 13 on D16D, 6 on the UART build: answer 1 when a mirrored byte can be
    ; sent now, 0 when the TX FIFO is full. The caller polls this with I=1.
    ; The D16D tile console only depends on the UART while the serial mirror
    ; bit is set; ordinary console output is always ready.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
.ifndef CONSOLE_MIRROR
  .ifdef D16D
    LDI ECHO_FLAG
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0x80
    MOV R2, R0
    AND R1, R2
    JZ bur_ready
    NOP
  .endif
.endif
    LDI 0x0040
    MOV R2, R0
    LDS R1, ES, R2
    LDI 2
    AND R1, R0
    JZ bur_busy
    NOP
bur_ready:
    LSI R0, 1
    RETI
    NOP
bur_busy:
    LSI R0, 0
    RETI
    NOP

bios_f2:
    ; 2: putch (the character arrives in the caller's R1) -> one byte on the
    ; UART. CR, LF and every other byte go out as-is; the host terminal owns
    ; what they do.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R1, AR1
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    RETI
    NOP

bios_f3:
    ; 3: putstr. The column is kept in R11 across the whole string; only the
    ; final uart_tx_keep stores it back to the console cell. The string lives
    ; in the caller's DS (active-slot apps use 0x6000; the old kernel used
    ; 0x1000), so read it through ES while the console uses 0xF000.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R2, AR1             ; R2 = string address
    SMV R12, ADS            ; R12 = caller's data segment
    LDI bios_tile_col
    MOV R7, R0
    LDS R11, CS, R7           ; R11 = starting column
uart_putstr_loop:
    MVS ES, R12
    LDS R1, ES, R2
    LDI 0
    CMP R1, R0
    JZ uart_putstr_done
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI uart_tx_keep
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ADD R2, 1
    CLRZ
    JNZ uart_putstr_loop
    NOP
uart_putstr_done:
    RETI
    NOP

bios_f4:
    ; 4: getch, non-blocking -> the handler's R0 = one byte from the console
    ; (keyboard FIFO on D16D, UART on D16MINI), or 0xFFFF when no byte is
    ; waiting. SWI runs with I=0, so it must never wait for the peripheral;
    ; word_key polls this function with I=1 and lets the IRQs run.
.ifdef D16D
  .ifndef CONSOLE_MIRROR
    LDI ps2_pump
    MOV R4, R0
    LINK
    JMP R4
    NOP
  .endif
.endif
    LDI 0x0FFF
    INV R0
    MVS ES, R0
bios_f4_poll:
    LDI CONSOLE_STATUS
    MOV R2, R0
    LDS R1, ES, R2
    LDI 1
    AND R1, R0
    JNZ uart_getch_ready
    NOP
    LSI R0, -1                  ; 0xFFFF
    RETI
    NOP
uart_getch_ready:
    LDI CONSOLE_DATA
    MOV R2, R0
    LDS R1, ES, R2
.ifdef D16D
    ; The D16D FIFO carries raw make events. Decode; an event with no
    ; character (F1, an unmapped key) is consumed and the next one tried.
    LDI ps2_decode
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R1, R1
    JZ bios_f4_poll
    NOP
.else
    LDI 0x00FF
    AND R1, R0
.endif
    MOV R0, R1              ; the byte is the answer
    RETI
    NOP

; bios_f5 is the non-blocking UART reader at 0x5360 (see the UART console
; mirror section below). It used to live here and block until CR; the pump needs
; the line state in bios_gs_active/bios_gs_ptr, and there is no room below the D16D
; showcase at 0x4D34 for the extra code.

.ifdef D16D
; ---- 6: gfx ---------------------------------------------------------
; Run the D16D showcase menu at 0x4D34 (offset 0x334), then put the tile
; console back: clear the 82x26 tilemap, home the scroll/cursor, disable all
; sprites, reset the kernel's cursor cells, restore DS and the Forth's R5/R6,
; RETI. The menu enters the Flappy game and returns here; Q returns to the console.
bios_f6:
    ; park the two shared registers the Forth owns across every BIOS call
    LDI bios_gfx_r5
    MOV R2, R0
    STS R5, CS, R2
    LDI bios_gfx_r6
    MOV R2, R0
    STS R6, CS, R2
    ; Showcase runs from its own flat-staged segment 0x04A0 at offset 0x334.
    ; The header at 0x3E4 carries the entry; the menu returns by far jump to
    ; CS=BIOS_SEG (0x3000) at R12.
    LDI 0x04A0
    MVS DS, R0
    LDI 0x03E4
    MOV R2, R0
    LD R1, R2, 0
    LDI 0x0D16
    CMP R1, R0
    JNZ gfx_none
    NOP
    LD R3, R2, 2               ; entry offset (0x334)
    LDI gfx_back
    MOV R12, R0
    LDI 0x04A0
    MOV R2, R0
    JML R2                     ; far jump to CS=0x04A0, PC=R3
    NOP

gfx_none:
    ; no demo in this image (the packed BSRAM console): leave the screen alone
.ifdef D16SEG
    LDI 0x1000
.else
    LDI 0
.endif
    MVS DS, R0
    LDI bios_gfx_r5
    MOV R2, R0
    ; Both cells live in the BIOS segment: a plain LD after LDS would read
    ; DS, not CS, and TIB would come back as whatever the kernel keeps at
    ; offset 0xD96 (the old bug was layout-dependent and looked harmless).
    LDS R5, CS, R2
    ADD R2, 1
    LDS R6, CS, R2
    RETI
    NOP

gfx_back:
    ; CS is the BIOS segment again. DS still holds 0x0600 from the demo.
.ifdef D16SEG
    LDI 0x1000
.else
    LDI 0
.endif
    MVS DS, R0
    LDI bios_gfx_r5
    MOV R2, R0
    ; CS-relative like the save; see gfx_none. TIB must come back as tib_kbd
    ; so the interpreter can finish the line that invoked gfx.
    LDS R5, CS, R2
    ADD R2, 1
    LDS R6, CS, R2

    ; clear 82*26 tilemap words
    LDI 0x7880                ; 0xF100
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0
    MOV R3, R0
    MOV R2, R3
    LDI 2132
    MOV R4, R0
gfx_clear:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ gfx_clear
    NOP

    ; scroll_x, scroll_y and the row offset back to 0; cursor at row 0 col 0
    LDI 0x7900                ; 0xF200
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 2
    MOV R2, R0
    STS R3, ES, R2             ; row offset
    LDI 4
    MOV R2, R0
    STS R3, ES, R2             ; scroll_x
    LDI 6
    MOV R2, R0
    STS R3, ES, R2             ; scroll_y
    LDI 1
    MOV R4, R0
    MOV R2, R3
    STS R4, ES, R2             ; cursor ctrl = (0<<8)|(0<<1)|1

    ; disable all 64 OAM descriptors (128 words; the pattern bank is untouched)
    LDI 0x7B00                ; 0xF600
    MOV R0, R0 << 1
    MVS ES, R0
    MOV R2, R3
    LDI 128
    MOV R4, R0
gfx_oam:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ gfx_oam
    NOP

    ; the BIOS console cells: out_col, out_esc, tile_row, tile_off, tile_col
    LDI 0
    MOV R2, R0
    LDI bios_out_col
    MOV R3, R0
    LDI 5
    MOV R4, R0
gfx_cells:
    STS R2, CS, R3
    ADD R3, 1
    SUB R4, 1
    JNZ gfx_cells
    NOP
    RETI
    NOP

.endif

.else

bios_f1:
    ; 1: binit -> init screen/keyboard, clear screen
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x1000
    MOV SCR, R0
    ; Clear 80*25 to ' ' using SCR as base (ES selection requires R8)
    LDI 2000
    MOV R2, R0
    LDI ' '
    MOV R3, R0
bios_clr_loop:
    STS R3, ES, SCR
    ADD SCR, 1
    SUB R2, 1
    JNZ bios_clr_loop
    NOP
    ; Place cursor at start, on top of its attribute
    LDI 0x1000
    MOV SCR, R0
    LDI 0x0070          ; fg 0 / bg 7. Nicht LDI 0x7000: das Immediate
    SL  R0, 8           ; ist 15 Bit und signiert, 0x7000 laege als 0xF000
    LDS R1, ES, SCR
    OR  R1, R0
    STS R1, ES, SCR
    RETI
    NOP
bios_f2:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    ; 2: putch (the character arrives in the caller's R1) with CR/LF handling
    ; and scroll
    SMV R2, AR1         ; R2 = char
    LDI 10
    CMP R2, R0
    JZ bios_putch_lf
    NOP
    LDI 13
    CMP R2, R0
    JZ bios_putch_cr
    NOP
    ; regular character: clear old cursor, write char, advance, set new cursor
    LDI ATTR_MASK
    MOV R3, R0
    LDS R1, ES, SCR
    AND R1, R3              ; the cell we leave loses the cursor attribute
    STS R1, ES, SCR
    STS R2, ES, SCR         ; the character alone, so no attribute of its own
    ADD SCR, 1
    ; Implicit wrap has moved the cursor to the next row. If that row is past
    ; the 24 visible rows (row 24 is off-screen), scroll one line and put the
    ; cursor at the start of the last visible row. Without this a wide line
    ; walks off the bottom of the buffer instead of scrolling.
    LDI 0x1780              ; 0x1000 + 24*80: the first off-screen row
    MOV R1, R0
    CMP SCR, R1
    JN putch_cursor
    NOP
    ; scroll: copy rows 1..24 up into 0..23, then clear row 24. Only R0-R3 and
    ; SCR are touched; R0-R3 are shadow-bank copies, so a caller's shared
    ; registers survive the BIOS call.
    LDI 0x1000
    MOV R2, R0              ; dest = base
    MOV R3, R2
    LDI 80
    ADD R3, R0              ; src = base + 80
putch_scroll_copy:
    LD R0, R3, 0
    ST R0, R2, 0
    ADD R2, 1
    ADD R3, 1
    CMP R2, R1
    JNZ putch_scroll_copy
    NOP
    LDI 0x17D0              ; base + 2000: end of row 24
    MOV R3, R0
    LDI ' '
    MOV R1, R0
    LDI 0x1780
    MOV R2, R0
putch_scroll_clear:
    ST R1, R2, 0
    ADD R2, 1
    CMP R2, R3
    JNZ putch_scroll_clear
    NOP
    LDI 0x1730              ; 0x1000 + 23*80: the last visible row, column 0
    MOV SCR, R0
putch_cursor:
    LDI 0x0070          ; fg 0 / bg 7. Nicht LDI 0x7000: das Immediate
    SL  R0, 8           ; ist 15 Bit und signiert, 0x7000 laege als 0xF000
    LDS R3, ES, SCR
    OR  R3, R0              ; and the new cell gets the reversed colour
    STS R3, ES, SCR
    RETI
    NOP
bios_putch_cr:
    ; carriage return: go to start of current line
    LDI 0x1000
    MOV R9, R0
    MOV R10, SCR
    SUB R10, R9
    LDI bios_div80
    LINK
    JMP R0
    NOP
    ; R0 = row, R1 = column (remainder)
    MOV R10, R0
    LDI 80
    MOV R11, R0
    MUL R10, R11
    ADD R9, R10
    MOV SCR, R9
    RETI
    NOP

; The screen BIOS lives in its own CS, so it cannot call the
; kernel's software divider in CS 0. CR/LF only ever divide by 80; a short
; repeated-subtract loop is enough and keeps the D16nano BIOS divider-free.
bios_div80:
    LDI 0
    MOV R2, R0              ; quotient (LDI always writes R0, so keep it in R2)
    LDI 80
    MOV R3, R0
bios_div80_loop:
    CMP R10, R3
    JC bios_div80_done
    NOP
    SUB R10, R3
    ADD R2, 1
    LDI bios_div80_loop
    MOV PC, R0
    NOP
bios_div80_done:
    MOV R0, R2
    MOV R1, R10
    JMP LR
    NOP

bios_putch_lf:
    ; line feed: same column next row, scroll at last row
    LDI 0x1000
    MOV R9, R0           ; base
    MOV R10, SCR         ; current
    SUB R10, R9          ; offset
    LDI bios_div80
    LINK
    JMP R0
    NOP
    MOV R10, R0          ; row
    MOV R4, R1           ; column = remainder
    LDI 80
    MOV R11, R0          ; width
    ; clamp row+1 to last row
    ADD R10, 1
    LDI 24
    MOV R3, R0
    CMP R10, R3
    JN bios_lf_row_lt
    NOP
    ; need to scroll: copy rows 1..24 up, clear last row
    LDI 0
    MOV R2, R0
    LDI 1920
    MOV R3, R0
    LDI 80
    MOV R12, R0
bios_lf_scroll_copy:
    MOV R13, R9
    ADD R13, R2
    MOV R7, R9
    ADD R7, R2
    ADD R7, R12
    LDS R1, ES, R7
    STS R1, ES, R13
    ADD R2, 1
    CMP R2, R3
    JNZ bios_lf_scroll_copy
    NOP
    ; clear last row. The down-counter goes in R12, which the copy loop above
    ; already uses as scratch. It must not be R15: that register is PC, so
    ; "MOV R15, Rx" is a jump, not a store, and this loop was skipped whole.
    ; Not R6 either -- the kernel keeps the text input buffer pointer there.
    LDI 0
    MOV R2, R0
    LDI 80
    MOV R12, R0
    LDI ' '
    MOV R1, R0
bios_lf_scroll_clear:
    MOV R13, R9
    ADD R13, R2
    ADD R13, R3
    STS R1, ES, R13
    ADD R2, 1
    SUB R12, 1
    LDI 0
    CMP R12, R0
    JNZ bios_lf_scroll_clear
    NOP
    ; the content moved up one row, so the cursor keeps its row index. The
    ; last visible row is 23; row 24 is already below the screen.
    LDI 23
    MOV R10, R0
bios_lf_row_lt:
    LDI 80
    MOV R11, R0
    MUL R10, R11
    ADD R9, R10
    ADD R9, R4          ; +col
    MOV SCR, R9
    RETI
    NOP
bios_f3:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    ; 3: putstr (the address arrives in the caller's R1, null-terminated)
    SMV R2, AR1
    SMV R12, ADS
bios_putstr_loop:
    MVS ES, R12
    LDS R1, ES, R2
    LDI 0
    CMP R1, R0
    JZ bios_putstr_done
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    STS R1, ES, SCR
    ADD SCR, 1
    ADD R2, 1
    CLRZ
    JNZ bios_putstr_loop
    NOP
bios_putstr_done:
    RETI
    NOP
bios_f4:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    ; 4: getch, non-blocking -> the handler's R0 = keycode (low byte), or
    ; 0xFFFF when no key is waiting. The caller polls with I=1.
    LDI KBD_STATUS
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0
    CMP R1, R0
    JNZ bios_getch_ready
    NOP
    LSI R0, -1                  ; 0xFFFF
    RETI
    NOP
bios_getch_ready:
    LDI KBD_DATA
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0x00FF
    AND R1, R0
    MOV R0, R1              ; the key is the answer
    RETI
    NOP
bios_f5:
    ; 5: getstr, non-blocking. The buffer arrives in the caller's R1; one call
    ; consumes the keys the FIFO holds right now and leaves the caller's R0 = 1
    ; when the whole line is in (CR/LF seen), 0 when it ran out of keys. The
    ; write pointer and a "line in progress" flag are two kernel-data cells,
    ; so a call that finds nothing can return without losing them. A caller
    ; that needs a whole line polls; the SWI returns with
    ; the caller's PSW (I=1), so the timer and raster IRQs run while it waits -
    ; inside the handler they could not, the trap runs with S=1 and I=0.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R2, AR1              ; R2 = buf
    LDI bios_gs_active
    MOV R10, R0
    LDS R3, CS, R10            ; a line already in progress?
    LDI 1
    CMP R3, R0
    JZ bios_getstr_have
    NOP
    MOV R3, R2               ; no: the write pointer starts at the buffer
    LDI 1
    STS R0, CS, R10            ; line in progress
    LDI bios_gs_ptr
    MOV R10, R0
    STS R3, CS, R10            ; ptr = buf
    LDI bios_getstr_count
    MOV PC, R0
    NOP
bios_getstr_have:
    LDI bios_gs_ptr
    MOV R10, R0
    LDS R3, CS, R10            ; resume where the last call stopped
bios_getstr_count:
    MOV R11, R3
    SUB R11, R2              ; count = write pointer - buffer
    MOV R2, R3               ; R2 is the write pointer below, as before
bios_getstr_loop:
    LDI KBD_STATUS
    LDS R1, ES, R0         ; the offset is in R0 already, no scratch needed
    LDI 0
    CMP R1, R0
    JZ bios_getstr_idle
    NOP
    LDI ECHO_FLAG
    LDS R12, ES, R0        ; R12 = the echo flag, read once per keystroke
    LDI KBD_DATA
    LDS R1, ES, R0
    LDI 0x00FF
    AND R1, R0
    LDI 10
    CMP R1, R0
    JZ bios_getstr_done
    NOP
    LDI 13
    CMP R1, R0
    JZ bios_getstr_done
    NOP
    ; backspace
    LDI 8
    CMP R1, R0
    JNZ bios_store_char
    NOP
    LDI 0
    CMP R11, R0
    JZ bios_getstr_loop
    NOP
    SUB R11, 1
    SUB R2, 1              ; R2 is the write pointer: rewind it too, otherwise
                          ; the erased character stays in the buffer and the
                          ; next key lands one cell past it
    ; Echo off: nothing was drawn for this line, so there is nothing to erase
    ; either, and stepping SCR back would move the cursor off a cell this run
    ; never touched. AND R12, R12 sets Z exactly when the flag is 0 and leaves
    ; the flag itself alone, so this is one word shorter than LDI 0 / CMP.
    AND R12, R12
    JZ bios_getstr_loop
    NOP
    ; Clear the cursor in the cell we are about to leave. Unlike the character
    ; echo below, backspace writes nothing over that cell, so the stale block
    ; would stay visible.
    LDI ATTR_MASK
    LDS R3, ES, SCR
    AND R3, R0              ; the attribute back to 0, the character stays
    STS R3, ES, SCR
    SUB SCR, 1
    LDI ' '
    STS R0, ES, SCR
    LDI 0x0070          ; fg 0 / bg 7. Nicht LDI 0x7000: das Immediate
    SL  R0, 8           ; ist 15 Bit und signiert, 0x7000 laege als 0xF000
    LDS R3, ES, SCR
    OR  R3, R0
    STS R3, ES, SCR
    CLRZ
    JNZ bios_getstr_loop
    NOP
bios_store_char:
    ; Refuse the character rather than write past the buffer. Nothing checked
    ; the write pointer before, so a line longer than TIB_LIMIT ran on into the
    ; message strings that follow tib_kbd and overwrote them - quietly, because
    ; the interpreter splits on spaces and reads whatever cells are there.
    LDI TIB_LIMIT
    CMP R11, R0
    JZ bios_getstr_loop      ; full: drop the key and go back for the next one.
    NOP                      ; Count can only grow through here, so it never
                             ; passes TIB_LIMIT and this one test is enough.
    SMV R3, ADS
    MVS ES, R3
    STS R1, ES, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    ADD R2, 1
    ADD R11, 1
    ; Echo off: the character is in the buffer and that is all that happens.
    ; Same one-word test as in the backspace path above.
    AND R12, R12
    JZ bios_getstr_loop
    NOP
    ; echo directly: write, advance, set cursor. The cell the cursor is leaving
    ; is the one written here, so clearing its attribute first - as bios_f2's
    ; putch does, for a cell that is then left behind - would be overwritten a
    ; moment later. R1 holds the character masked to 0x00FF, so this store puts
    ; the character down with no attribute of its own.
    STS R1, ES, SCR
    ADD SCR, 1
    LDI 0x0070          ; fg 0 / bg 7. Nicht LDI 0x7000: das Immediate
    SL  R0, 8           ; ist 15 Bit und signiert, 0x7000 laege als 0xF000
    LDS R7, ES, SCR
    OR  R7, R0              ; and the new cell gets the reversed colour
    STS R7, ES, SCR
    ; A routine used to have to keep its length, or pad back with NOPs, because
    ; the dispatch was a chain of CMP/JNZ tests and a routine was only reached
    ; if it sat at the offset the branch had been told about. The jump table
    ; made that go away: every call is a label difference now, so the whole
    ; block shifts together and a routine can change size freely. The last of
    ; those padding NOPs is gone; the NOP after a JMP, MOV PC or RETI stays,
    ; because that one is the delay slot the branch needs. The test "every BIOS
    ; label is distinct, ordered, and inside the block" in tests/forth.test.js
    ; enforces what the offsets used to.
    CLRZ
    JNZ bios_getstr_loop
    NOP
bios_getstr_done:
    LDI bios_gs_active
    MOV R10, R0
    SMV R3, ADS
    MVS ES, R3
    LSI R3, 0
    STS R3, ES, R2           ; NUL-terminate the line in the caller's DS
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    STS R3, CS, R10            ; no line in progress
    LDI 1
    MOV R2, R0
    SMV AR0, R2             ; the caller's R0 = 1: line ready
    RETI
    NOP
bios_getstr_idle:
    ; Out of keys. Keep the write pointer and answer 0; the caller polls.
    LDI bios_gs_ptr
    MOV R10, R0
    STS R2, CS, R10
    LDI 0
    MOV R2, R0
    SMV AR0, R2             ; the caller's R0 = 0: not ready
    RETI
    NOP

; Screen-build getstr line state, kept in the BIOS segment like the UART cells.
bios_gs_active:
    .word 0
bios_gs_ptr:
    .word 0
.endif

bios_unknown:
    RETI
    NOP

; ============================================================
; UART console mirror
; ============================================================
; uart_tx_keep jumps here for every console byte, then returns to
; utx_mirror_return.  The 0x5000 ILL/divtest block ends at 0x5345; its tail is
; free in the D16nano image, and the D16D showcase reserves but never writes
; 0x600..0x9FF (physical 0x5000..0x53FF).
.ifdef CONSOLE_UART
uart_mirror:
    LDI 0x0FFF
    INV R0
    MVS ES, R0             ; ES = 0xF000
uart_mirror_wait:
    LDI 0x0040
    MOV R3, R0
    LDS R4, ES, R3         ; status
    LDI 2
    AND R4, R0             ; b1 = TX ready
    JZ uart_mirror_wait
    NOP
    LDI 0x0042
    MOV R3, R0
    STS R1, ES, R3         ; send the byte
    LDI utx_mirror_return
    MOV PC, R0
    NOP

; ---- 5: getstr, non-blocking (UART) -------------------------------------
; One call drains the bytes the UART holds right now; the caller's R0 = 1 when
; the whole line is in (CR/LF seen), 0 when it ran out. The write pointer and a
; "line in progress" flag live in bios_gs_active/bios_gs_ptr, so a call that finds no
; byte returns without losing the line and the caller polls with I=1, which
; lets the timer and raster IRQs run while it waits.
;
; R2 (write pointer) and R12 (count) must survive the uart_tx echo calls:
; uart_tx uses R1/R3/R7/R9/R10/R11, so those are reloaded per keystroke.
bios_f5:
.ifdef D16D
  .ifndef CONSOLE_MIRROR
    LDI ps2_pump
    MOV R4, R0
    LINK
    JMP R4
    NOP
  .endif
.endif
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R2, AR1              ; R2 = buf
    LDI bios_gs_active
    MOV R10, R0
    LDS R3, CS, R10            ; a line already in progress?
    LDI 1
    CMP R3, R0
    JZ ug_have
    NOP
    MOV R3, R2               ; no: the write pointer starts at the buffer
    LDI 1
    STS R0, CS, R10            ; line in progress
    LDI bios_gs_ptr
    MOV R10, R0
    STS R3, CS, R10            ; ptr = buf
    LDI ug_count
    MOV PC, R0
    NOP
ug_have:
    LDI bios_gs_ptr
    MOV R10, R0
    LDS R3, CS, R10            ; resume where the last call stopped
ug_count:
    MOV R12, R3
    SUB R12, R2              ; count = write pointer - buffer
    MOV R2, R3               ; R2 is the write pointer below
ug_loop:
    LDI CONSOLE_STATUS
    MOV R3, R0
    LDS R1, ES, R3
    LDI 1
    AND R1, R0
    JZ ug_idle
    NOP
    LDI ECHO_FLAG
    LDS R9, ES, R0           ; R9 = echo flag (R0 = 0x64)
    LDI CONSOLE_DATA
    MOV R3, R0
    LDS R1, ES, R3           ; R1 = the received byte
.ifdef D16D
    ; The FIFO word is a raw make event. Park the write pointer (R2) and the
    ; echo flag (R9); the decoder preserves R10-R12, which are the line state.
    LDI ps2_save_r2
    MOV R3, R0
    STS R2, CS, R3
    LDI ps2_save_r9
    MOV R3, R0
    STS R9, CS, R3
    LDI ps2_decode
    MOV R3, R0
    LINK
    JMP R3
    NOP
    LDI ps2_save_r9
    MOV R3, R0
    LDS R9, CS, R3
    LDI ps2_save_r2
    MOV R3, R0
    LDS R2, CS, R3
    AND R1, R1
    JZ ug_loop
    NOP
.else
    LDI 0x00FF
    AND R1, R0
.endif
    LDI 10
    CMP R1, R0
    JZ ug_done
    NOP
    LDI 13
    CMP R1, R0
    JZ ug_done
    NOP
    LDI 8
    CMP R1, R0
    JZ ug_bs
    NOP
    LDI 0x007F
    CMP R1, R0
    JNZ ug_store
    NOP
ug_bs:
    LDI 0
    CMP R12, R0
    JZ ug_loop
    NOP
    SUB R12, 1
    SUB R2, 1
    AND R9, R9
    JZ ug_loop
    NOP
    LDI 8
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI ' '
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 8
    MOV R1, R0
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    CLRZ
    JNZ ug_loop
    NOP
    ; The arrow/Home/End map emits Emacs control bytes (C-A/C-B/C-E/C-F/C-N/
    ; C-P). This console has no cursor editor for them yet, so drop every other
    ; C0 control instead of storing an invisible byte in the line. BS, CR and
    ; LF were handled above.
    LDI 0x20
    CMP R1, R0
    JC ug_loop
    NOP
ug_store:
    LDI TIB_LIMIT
    CMP R12, R0
    JZ ug_loop
    NOP
    SMV R3, ADS
    MVS ES, R3
    STS R1, ES, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    ADD R2, 1
    ADD R12, 1
    AND R9, R9
    JZ ug_loop
    NOP
    LDI uart_tx
    MOV R4, R0
    LINK
    JMP R4
    NOP
    CLRZ
    JNZ ug_loop
    NOP
ug_done:
    LDI bios_gs_active
    MOV R10, R0
    SMV R3, ADS
    MVS ES, R3
    LSI R3, 0
    STS R3, ES, R2           ; NUL-terminate the line in the caller's DS
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    STS R3, CS, R10            ; no line in progress
    LDI 1
    MOV R2, R0
    SMV AR0, R2              ; the caller's R0 = 1: line ready
    RETI
    NOP
ug_idle:
    LDI bios_gs_ptr
    MOV R10, R0
    STS R2, CS, R10            ; keep the write pointer
    LDI 0
    MOV R2, R0
    SMV AR0, R2              ; the caller's R0 = 0: not ready
    RETI
    NOP
.endif

; ============================================================
; PS/2 host: reset and enable the keyboard (D16D only)
; ============================================================
; The receiver (rtl/ps2_rx.sv) is receive-only by itself: some keyboards do not
; scan until the host resets them. The sender drives the open-drain pads
; through control 6 (0x200C): bit 9 pulls CLK low, bit 10 pulls DATA low. The
; synchronised levels are 0xF0066 bits 5/6, and bit 7 is the receiver's frame
; toggle (one flip per good frame, ACK and BAT included), so the init can wait
; for the keyboard's answer instead of sleeping blindly.
;
; This block used to be asm/ps2_host.asm, a type-4 slice loaded at segment
; 0x4000 by screens/flash/games.fth. It lives in the BIOS now and binit calls
; it, so the keyboard is ready before the menu or the prompt is reached.
; Function 7 sends one byte, function 8 re-runs the init without clearing.
.ifdef CONSOLE_UART
bios_f17:
    LDI bios_out_col
    MOV R2, R0
    LDS R0, CS, R2
    RETI
    NOP
bios_f18:
    LDI bios_tile_off
    MOV R2, R0
    LSI R0, 0
    STS R0, CS, R2
    RETI
    NOP
bios_f19:
    LDI bios_gs_active
    MOV R2, R0
    LSI R0, 0
    STS R0, CS, R2
    RETI
    NOP

; ---- 20/21/22: atomic SPI primitives --------------------------------
; f20 spi-ctrl: R1 = control (bit1 CS1), R2 = divider. f21 spi-start:
; R1 = byte. f22 spi-poll: R0 = 1 when a transfer finished, R1 = byte.
bios_f20:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R1, AR1
    SMV R2, AR2
    LDI 0x0080
    MOV R3, R0
    STS R1, ES, R3
    LDI 0x0086
    MOV R3, R0
    STS R2, ES, R3
    LSI R0, 0
    RETI
    NOP
bios_f21:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    SMV R1, AR1
    LDI 0x0084
    MOV R2, R0
    STS R1, ES, R2
    LSI R0, 0
    RETI
    NOP
bios_f22:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x0082
    MOV R2, R0
    LDS R1, ES, R2
    LSI R3, 1
    AND R1, R3
    JNZ bios_f22_busy
    NOP
    LDI 0x0084
    MOV R2, R0
    LDS R1, ES, R2
    LSI R0, 1
    RETI
    NOP
bios_f22_busy:
    LSI R0, 0
    LSI R1, 0
    RETI
    NOP


; In the D16D build the PS/2 state machine takes the old 0x4D0C gap, so f16
; moves above it (still inside the 0x7000 image window, below the layout tail
; only because that tail is data written by make_image later).
.ifdef D16D
.else
.endif
.code
bios_f16:
    ; 16: constat -> R0 = -1 when a console byte is waiting, 0 when not.
    ; (f16 was the unused udiv stub; key? uses it now, so the table does not
    ; grow and the showcase overlay stays put.)
.ifdef D16D
  .ifndef CONSOLE_MIRROR
    LDI ps2_pump
    MOV R4, R0
    LINK
    JMP R4
    NOP
  .endif
.endif
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI CONSOLE_STATUS
    MOV R2, R0
    LDS R1, ES, R2
    LSI R3, 1
    AND R1, R3
    JNZ bios_f16_ready
    NOP
    LSI R0, 0
    RETI
    NOP
bios_f16_ready:
    LSI R0, -1
    RETI
    NOP

.ifdef D16D
; ---- 14: i2s -------------------------------------------------------------
; R1 = operation, R2 = value:
;   0 write sample, 1 write control, 2 read status, 3 read level,
;   4 read status (R0) and level (R1).
; Every operation is one MMIO access; the handler never waits.
.code
bios_f14:
    SMV R1, AR1
    SMV R2, AR2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0
    CMP R1, R0
    JZ bios_i2s_wr_sample
    NOP
    LDI 1
    CMP R1, R0
    JZ bios_i2s_wr_ctrl
    NOP
    LDI 2
    CMP R1, R0
    JZ bios_i2s_rd_status
    NOP
    LDI 3
    CMP R1, R0
    JZ bios_i2s_rd_level
    NOP
    LDI 4
    CMP R1, R0
    JZ bios_i2s_rd_both
    NOP
    LSI R0, 0
    LSI R1, 0
    RETI
    NOP
bios_i2s_wr_sample:
    LDI 0x00A0
    MOV R3, R0
    STS R2, ES, R3
    LSI R0, 0
    RETI
    NOP
bios_i2s_wr_ctrl:
    LDI 0x00A2
    MOV R3, R0
    STS R2, ES, R3
    LSI R0, 0
    RETI
    NOP
bios_i2s_rd_status:
    LDI 0x00A4
    MOV R3, R0
    LDS R0, ES, R3
    RETI
    NOP
bios_i2s_rd_level:
    LDI 0x00A0
    MOV R3, R0
    LDS R0, ES, R3
    RETI
    NOP
bios_i2s_rd_both:
    LDI 0x00A4
    MOV R3, R0
    LDS R1, ES, R3
    LDI 0x00A0
    MOV R3, R0
    LDS R0, ES, R3
    MOV R3, R0              ; R3 = level
    MOV R0, R1              ; R0 = status
    MOV R1, R3              ; R1 = level
    RETI
    NOP

; ---- 15: sic -------------------------------------------------------------
; R1 = operation, R2 = value:
;   0 write pending (W1C), 1 write enable, 2 read enable.
; The pending write is atomic with I=0, which is why it belongs in the BIOS.
bios_f15:
    SMV R1, AR1
    SMV R2, AR2
bios_sic_op:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0
    CMP R1, R0
    JZ bios_sic_wr_pending
    NOP
    LDI 1
    CMP R1, R0
    JZ bios_sic_wr_enable
    NOP
    LDI 2
    CMP R1, R0
    JZ bios_sic_rd_enable
    NOP
    LSI R0, 0
    LSI R1, 0
    RETI
    NOP
bios_sic_wr_pending:
    LDI 0x00B0
    MOV R3, R0
    STS R2, ES, R3
    LSI R0, 0
    RETI
    NOP
bios_sic_wr_enable:
    LDI 0x00B2
    MOV R3, R0
    STS R2, ES, R3
    LSI R0, 0
    RETI
    NOP
bios_sic_rd_enable:
    LDI 0x00B2
    MOV R3, R0
    LDS R0, ES, R3
    RETI
    NOP

; ---- 23: deprecated SIC write alias -------------------------------------
; R1 = value, R2 = offset (0xB0 or 0xB2). New code should call f15 with an
; operation number; this keeps the old ABI working.
bios_f23:
    SMV R1, AR1
    SMV R2, AR2
    MOV R3, R1              ; R3 = value
    LDI 0x00B0
    CMP R2, R0
    JZ bios_f23_pending
    NOP
    LDI 0x00B2
    CMP R2, R0
    JZ bios_f23_enable
    NOP
    LSI R0, 0
    RETI
    NOP
bios_f23_pending:
    LSI R1, 0
    MOV R2, R3
    LDI bios_sic_op
    MOV PC, R0
    NOP
bios_f23_enable:
    LSI R1, 1
    MOV R2, R3
    LDI bios_sic_op
    MOV PC, R0
    NOP
.endif

.ifdef D16D
.code

; ---- 7: ps2-send ---------------------------------------------------------
; The byte is in the caller's R1. The answer in the handler's R0 is 1 when the
; keyboard clocked the frame, 0 when it never answered (keyboard absent).
bios_f7:
    SMV R1, AR1
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI ps2_send
    MOV R4, R0
    LINK
    JMP R4
    NOP
    RETI
    NOP

; ---- 8: ps2-init --------------------------------------------------------
; Start (or restart) the BIOS-owned reset/enable sequence and return at once.
; The routine only records a timer deadline; the console poll points
; (functions 4, 5, 12 and 16) advance it one bounded step per call, so no SWI
; ever waits out the multi-second settle or BAT. Erased status (the JS core
; has no PS/2 model) leaves the sequence idle.
bios_f8:
    LDI ps2_start
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R0, 0
    RETI
    NOP

; ---- ps2_send ------------------------------------------------------------
; R1 = command byte. Sends start + 8 data bits LSB first + odd parity + stop,
; clocked by the keyboard. Returns R0 = 1 when the keyboard answered, 0 when
; the start bit never produced a clock. R5 (>IN) and R6 (TIB) are the kernel's
; and are saved here; R12 replaces the shared SCR (R8) as the bit mask.
ps2_send:
    LDI ps2_r5
    MOV R10, R0
    STS R5, CS, R10
    LDI ps2_r6
    MOV R10, R0
    STS R6, CS, R10
    LDI 0x0FFF
    INV R0
    MVS ES, R0               ; ES = 0xF000
    LDI 0x200C
    MOV R2, R0               ; R2 = control 6
    LDI 0x0066
    MOV R3, R0               ; R3 = display status
    LSI R11, 1               ; R11 = sent, until a timeout says otherwise

    ; odd parity: R4 = 1 when the byte has an even number of ones
    MOV R5, R1
    LDI 0
    MOV R4, R0
    LSI R6, 8
ps2_par_loop:
    MOV R7, R5
    LSI R12, 1
    AND R7, R12
    XOR R4, R7
    SR R5, 1
    SUB R6, 1
    JNZ ps2_par_loop
    NOP
    LSI R12, 1
    AND R4, R12
    XOR R4, R12

    ; The keyboard is half-duplex: if it is still clocking out a scan code,
    ; pulling CLK low for our request can corrupt that frame and leave it
    ; waiting for a resend. Wait (bounded) until both lines are idle.
    LDI 0x0060
    MOV R12, R0
    LSI R0, -1
    MOV R9, R0
ps2_idle_wait:
    LDS R7, ES, R3
    AND R7, R12
    LDI 0x0060
    CMP R7, R0
    JZ ps2_idle_ok
    SUB R9, 1
    JNZ ps2_idle_wait
    NOP
ps2_idle_ok:

    ; request: CLK low, DATA high, >= 100 us
    LDI 0x0200
    MOV R7, R0
    STS R7, ES, R2
    LDI 400                 ; >100 us at 6.75 MHz, with margin
    MOV R6, R0
ps2_req_delay:
    SUB R6, 1
    JNZ ps2_req_delay
    NOP
    LDI 0x0600               ; DATA low (start), CLK still low
    MOV R7, R0
    STS R7, ES, R2
    LDI 0x0400               ; release CLK, DATA still low
    MOV R7, R0
    STS R7, ES, R2

    ; the start bit: wait for the keyboard's first CLK low, then high
    LDI 0x20
    MOV R12, R0
    LSI R0, -1
    MOV R9, R0
ps2_start_lo:
    LDS R7, ES, R3
    AND R7, R12
    JZ ps2_start_lo_ok
    NOP
    SUB R9, 1
    JNZ ps2_start_lo
    NOP
ps2_start_lo_ok:
    LDI 0
    MOV R7, R0
    CMP R9, R7
    JZ ps2_abort             ; no clock at all: the keyboard is absent
    NOP
    LSI R0, -1
    MOV R9, R0
ps2_start_hi:
    LDS R7, ES, R3
    AND R7, R12
    JNZ ps2_start_hi_ok
    NOP
    SUB R9, 1
    JNZ ps2_start_hi
    NOP
ps2_start_hi_ok:
    LDI 0
    MOV R7, R0
    CMP R9, R7
    JZ ps2_abort             ; the clock stopped mid-frame
    NOP

    ; 8 data bits, LSB first; set each while the clock is high, before the
    ; next falling edge.
    LSI R6, 8
ps2_data_loop:
    MOV R7, R1
    LSI R12, 1
    AND R7, R12
    XOR R7, R12              ; 1 when the bit is 0
    SL R7, 10                ; 0x400 drives DATA low, 0 releases it
    STS R7, ES, R2
    LDI 0x20
    MOV R12, R0
    LSI R0, -1
    MOV R9, R0
ps2_d_lo:
    LDS R7, ES, R3
    AND R7, R12
    JZ ps2_d_lo_ok
    NOP
    SUB R9, 1
    JNZ ps2_d_lo
    NOP
ps2_d_lo_ok:
    LSI R0, -1
    MOV R9, R0
ps2_d_hi:
    LDS R7, ES, R3
    AND R7, R12
    JNZ ps2_d_hi_ok
    NOP
    SUB R9, 1
    JNZ ps2_d_hi
    NOP
ps2_d_hi_ok:
    SR R1, 1
    SUB R6, 1
    JNZ ps2_data_loop
    NOP

    ; parity bit
    MOV R7, R4
    LSI R12, 1
    AND R7, R12
    XOR R7, R12
    SL R7, 10
    STS R7, ES, R2
    LDI 0x20
    MOV R12, R0
    LSI R0, -1
    MOV R9, R0
ps2_p_lo:
    LDS R7, ES, R3
    AND R7, R12
    JZ ps2_p_lo_ok
    NOP
    SUB R9, 1
    JNZ ps2_p_lo
    NOP
ps2_p_lo_ok:
    LSI R0, -1
    MOV R9, R0
ps2_p_hi:
    LDS R7, ES, R3
    AND R7, R12
    JNZ ps2_p_hi_ok
    NOP
    SUB R9, 1
    JNZ ps2_p_hi
    NOP
ps2_p_hi_ok:

    ; stop bit = 1 (release DATA)
    LDI 0
    MOV R7, R0
    STS R7, ES, R2
    LSI R0, -1
    MOV R9, R0
ps2_s_lo:
    LDS R7, ES, R3
    AND R7, R12
    JZ ps2_s_lo_ok
    NOP
    SUB R9, 1
    JNZ ps2_s_lo
    NOP
ps2_s_lo_ok:
    LSI R0, -1
    MOV R9, R0
ps2_s_hi:
    LDS R7, ES, R3
    AND R7, R12
    JNZ ps2_s_hi_ok
    NOP
    SUB R9, 1
    JNZ ps2_s_hi
    NOP
ps2_s_hi_ok:
    LDI ps2_release
    MOV PC, R0
    NOP
ps2_abort:
    LDI 0
    MOV R11, R0
ps2_release:
    LDI ps2_release_tail
    MOV PC, R0
    NOP

; ---- division ----------------------------------------------------------
; The old f14/f15 SWI stubs (signed 16/16 and 32/16) are retired. The
; Forth call sites use the kernel division copies; DIV/DIV32 traps call the
; BIOS copies below. The stubs lived at 0x5FD7, the free run between
; softfloat's two flat blocks (0x5800..0x5FD6 and 0x6000..).

; ---- BIOS division copies for the ILL handler -------------------------
; The ILL runs in the BIOS segment, so its DIV/DIV32 traps call code in this
; segment. The Forth call sites use the kernel copies.
.code
; bios_udiv16: one 16/16 restoring step. R10 = dividend, R11 = divisor,
; R7 = initial remainder (< divisor). Out: R9 = quotient, R7 = remainder.
; This is the old udiv_slow loop with the divisor in R11 so the 32-bit wrapper
; can keep the low half in R5.
bios_udiv16:
    LDI 0
    MOV R9, R0              ; quotient = 0
    LDI 16
    MOV R3, R0              ; sixteen dividend bits
bios_udiv16_loop:
    MOV R2, R10
    SR R2, 15               ; next dividend bit
    SL R10, 1
    MOV R0, R7
    SL R0, 1                ; C = remainder's top bit
    JC bios_udiv16_ovf
    NOP
    SL R7, 1
    OR R7, R2
    CMP R7, R11
    JC bios_udiv16_nosub         ; carry = borrow: still below the divisor
    NOP
    SUB R7, R11
    SL R9, 1
    ADD R9, 1
    LDI bios_udiv16_next
    MOV PC, R0
    NOP
bios_udiv16_nosub:
    SL R9, 1
    LDI bios_udiv16_next
    MOV PC, R0
    NOP
bios_udiv16_ovf:
    SL R7, 1
    OR R7, R2
    SUB R7, R11
    SL R9, 1
    ADD R9, 1
bios_udiv16_next:
    SUB R3, 1
    LDI 0
    CMP R3, R0
    JNZ bios_udiv16_loop
    NOP
    JMP LR
    NOP

; bios_sdiv32: signed 32/16 with DIV32 semantics. R4:R7 / R11 -> R0 quotient,
; R1 remainder. The first 16/16 step produces the high quotient (discarded for
; the 16-bit result), the second the low quotient and the final remainder.
bios_sdiv32:
    SUB SP, 1
    ST R2, SP, 0
    SUB SP, 1
    ST R3, SP, 0
    SUB SP, 1
    ST R5, SP, 0
    SUB SP, 1
    ST R9, SP, 0
    SUB SP, 1
    ST R10, SP, 0
    SUB SP, 1
    ST R12, SP, 0
    SUB SP, 1
    ST R14, SP, 0

    LDI 0
    CMP R11, R0
    JZ bios_sd_zero
    NOP

    ; signs: R12 bit 0 = dividend negative, bit 1 = divisor negative
    LDI 0
    MOV R12, R0
    MOV R2, R4
    SL R2, 1
    JNC bios_sd_asign_done
    NOP
    ADD R12, 1
    INV R7
    ADD R7, 1
    JC bios_sd_ahi1
    NOP
    INV R4
    LDI bios_sd_asign_done
    MOV PC, R0
    NOP
bios_sd_ahi1:
    INV R4
    ADD R4, 1
bios_sd_asign_done:
    MOV R2, R11
    SL R2, 1
    JNC bios_sd_bsign_done
    NOP
    ADD R12, 2
    NEG R11
bios_sd_bsign_done:
    ; high half first; keep the low half in R5, the remainder in R7
    MOV R5, R7
    LDI 0
    MOV R7, R0
    MOV R10, R4
    LDI bios_udiv16
    LINK
    JMP R0
    NOP
    MOV R10, R5
    LDI bios_udiv16
    LINK
    JMP R0
    NOP

    ; remainder sign follows the dividend; quotient sign is the xor
    MOV R2, R12
    LDI 1
    MOV R3, R0
    AND R2, R3
    CMP R2, 0
    JZ bios_sd_rem_pos
    NOP
    NEG R7
bios_sd_rem_pos:
    MOV R2, R12
    LDI 3
    MOV R3, R0
    AND R2, R3
    CMP R2, 0
    JZ bios_sd_quot_pos
    NOP
    CMP R2, 3
    JZ bios_sd_quot_pos
    NOP
    NEG R9
bios_sd_quot_pos:
    MOV R0, R9
    MOV R1, R7
    LD R14, SP, 0
    ADD SP, 1
    LD R12, SP, 0
    ADD SP, 1
    LD R10, SP, 0
    ADD SP, 1
    LD R9, SP, 0
    ADD SP, 1
    LD R5, SP, 0
    ADD SP, 1
    LD R3, SP, 0
    ADD SP, 1
    LD R2, SP, 0
    ADD SP, 1
    JMP LR
    NOP

bios_sd_zero:
    LDI 0
    SUB R0, 1
    MOV R1, R7              ; Rd+1 is untouched by DIV32 by zero
    LD R14, SP, 0
    ADD SP, 1
    LD R12, SP, 0
    ADD SP, 1
    LD R10, SP, 0
    ADD SP, 1
    LD R9, SP, 0
    ADD SP, 1
    LD R5, SP, 0
    ADD SP, 1
    LD R3, SP, 0
    ADD SP, 1
    LD R2, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; bios_div16_call: wrap the signed 16/16 DIV sites. The caller puts the dividend in
; R7 and the divisor in R11; the routine sign-extends the dividend to 32 bits
; and calls bios_sdiv32. Out R0 = quotient, R1 = remainder. R2,R3,R5,R6,R8,R9,R10,
; R12 and R14 survive; R4/R7/R11 are the argument/scratch registers.
bios_div16_call:
    SUB SP, 1
    ST R14, SP, 0
    CMP R7, 0
    JN bios_d16_neg
    NOP
    LDI 0
    MOV R4, R0
    LDI bios_d16_do
    MOV PC, R0
    NOP
bios_d16_neg:
    LDI 0
    SUB R0, 1
    MOV R4, R0
bios_d16_do:
    LDI bios_sdiv32
    LINK
    JMP R0
    NOP
    LD R14, SP, 0
    ADD SP, 1
    JMP LR
    NOP


; ============================================================
; Game sound effects (BIOS functions 9 and 10)
; ============================================================
; The games run in their own segments and cannot see the Forth dictionary, so
; the sound generator lives here. Function 9 starts an effect (R1 = effect,
; R2 = duration in frames); function 10 is called once per frame and stops it
; when the duration runs out. All shared registers are saved and restored, so
; a game can call function 9 at any point with only R0-R2 as scratch.
;
; Each effect is a 128-sample loop at 21.09375 kHz: a phase accumulator
; produces a square wave, a two-tone effect switches the step at sample 64,
; and a sweep adds a signed delta to the step each sample. The FIFO is reset,
; filled and then enabled in loop mode. This needs no timer IRQ.
bios_sfx:
    SMV R1, AR1                ; effect id
    SMV R2, AR2                ; duration in frames
    ; Save R4-R12: these are shared with the caller, unlike the banked R0-R3.
    LDI sfx_sv
    STS R4, CS, R0
    ADD R0, 1
    STS R5, CS, R0
    ADD R0, 1
    STS R6, CS, R0
    ADD R0, 1
    STS R7, CS, R0
    ADD R0, 1
    STS R8, CS, R0
    ADD R0, 1
    STS R9, CS, R0
    ADD R0, 1
    STS R10, CS, R0
    ADD R0, 1
    STS R11, CS, R0
    ADD R0, 1
    STS R12, CS, R0

    AND R1, R1
    JNZ sfx_start
    NOP
    LDI sfx_stop
    MOV PC, R0
    NOP

sfx_start:
    ; effects are 1..8; anything else is treated as stop
    LDI 9
    MOV R3, R0
    CMP R1, R3
    JC sfx_valid
    NOP
    LDI sfx_stop
    MOV PC, R0
    NOP

sfx_valid:
    ; duration 0 means a short default; the games pass a frame count
    AND R2, R2
    JNZ sfx_frames_ok
    LDI 8
    MOV R2, R0
sfx_frames_ok:
    LDI sfx_frames
    STS R2, CS, R0

    ; table entry = (effect - 1) * 5 words
    LDI sfx_table
    MOV R3, R0
    MOV R0, R1
    SUB R0, 1
    MOV R2, R0
    SL R2, 1
    SL R2, 1
    ADD R2, R0
    ADD R3, R2
    LDS R5, CS, R3             ; step
    ADD R3, 1
    LDS R6, CS, R3             ; step delta per sample
    ADD R3, 1
    LDS R7, CS, R3             ; amplitude
    ADD R3, 1
    LDS R8, CS, R3             ; mode: 0 square, 1 two-tone, 2 sweep
    ADD R3, 1
    LDS R10, CS, R3            ; alternate step

    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A2
    MOV R2, R0                 ; control
    LSI R3, 2
    STS R3, ES, R2             ; reset the FIFO
    LDI 0x00A0
    MOV R12, R0                ; FIFO data
    LSI R4, 0                  ; phase
    LDI 128
    MOV R9, R0                 ; samples
    LSI R11, 0                 ; sample index
    ; Mode 3 streams instead of filling the buffer: the game calls function 11
    ; from its frame-wait loop, which generates one sample at a time. A 66 ms
    ; flap then has one smooth envelope instead of a 6 ms buffer repeating at
    ; 165 Hz (that repetition is what made the old flap sound electronic).
    LSI R3, 3
    CMP R8, R3
    JNZ sfx_no_stream
    NOP
    LDI 0x2CE1
    OR R0, 15                  ; 0xACE1 LFSR seed
    MOV R1, R0
    LDI sfx_lfsr
    STS R1, CS, R0
    LDI sfx_filt
    LSI R3, 0
    STS R3, CS, R0              ; start the low-pass at silence
    LDI sfx_env
    STS R3, CS, R0              ; and the envelope at silence
    LDI sfx_phase
    STS R3, CS, R0
    LDI sfx_stream
    LSI R3, 1
    STS R3, CS, R0
    LDI 0x00A2
    MOV R2, R0
    LSI R3, 5
    STS R3, ES, R2             ; enable + loop; the pump keeps the FIFO full
    LDI sfx_done
    MOV PC, R0
    NOP
sfx_no_stream:
    LDI sfx_stream
    LSI R3, 0
    STS R3, CS, R0

sfx_gen:
    LSI R3, 3
    CMP R8, R3
    JZ sfx_noise
    NOP
    MOV R0, R4
    ADD R0, R5
    MOV R4, R0
    LDI 0
    OR R0, 15                  ; R0 = 0x8000
    AND R0, R4
    JZ sfx_low
    NOP
    LDI sfx_write
    MOV R3, R0
    MOV R0, R7
    MOV PC, R3
    NOP
sfx_noise:
    ; 16-bit LFSR, taps 0xB400
    MOV R0, R1
    LSI R3, 1
    AND R0, R3
    SR R1, 1
    AND R0, R0
    JZ sfx_noise_no_xor
    NOP
    LDI 0x3400
    MOV R3, R0
    OR R3, 15                  ; 0xB400
    XOR R1, R3
sfx_noise_no_xor:
    MOV R0, R1
    LSI R3, 1
    AND R0, R3
    MOV R3, R0
    MOV R0, R7
    AND R3, R3
    JNZ sfx_noise_emit
    NOP
    NEG R0
sfx_noise_emit:
    ; One-pole low-pass: filt += (raw - filt) >> 2. Raw white noise is harsh;
    ; the filtered version is the soft "fluff" part of the wing.
    MOV R3, R0
    LDI sfx_filt
    MOV R2, R0
    LDS R0, CS, R2
    SUB R3, R0
    SRA R3, 2
    ADD R0, R3
    STS R0, CS, R2
    MOV R3, R0                 ; keep the filtered sample across the LDI
    LDI sfx_write
    MOV R2, R0
    MOV R0, R3
    MOV PC, R2
    NOP
sfx_low:
    MOV R0, R7
    NEG R0
sfx_write:
    STS R0, ES, R12
    LSI R3, 3
    CMP R8, R3
    JNZ sfx_no_decay
    NOP
    ; Noise envelope: rise for the first half of the buffer, fall for the
    ; second. It starts and ends at zero, so the 6 ms loop has no click and
    ; each repeat is a soft puff instead of a hard click.
    LDI 64
    MOV R3, R0
    CMP R11, R3
    JC sfx_noise_rise
    NOP
    SUB R7, R6
    LDI sfx_no_decay
    MOV PC, R0
    NOP
sfx_noise_rise:
    ADD R7, R6
sfx_no_decay:
    LSI R3, 1
    CMP R8, R3
    JNZ sfx_not_two
    NOP
    LDI 64
    MOV R3, R0
    CMP R11, R3
    JNZ sfx_not_two
    NOP
    MOV R5, R10                ; second half of a two-tone effect
sfx_not_two:
    LSI R3, 2
    CMP R8, R3
    JNZ sfx_next
    NOP
    ADD R5, R6                 ; sweep
sfx_next:
    ADD R11, 1
    SUB R9, 1
    JNZ sfx_gen
    NOP
    LDI 0x00A2
    MOV R2, R0
    LSI R3, 5
    STS R3, ES, R2             ; enable + loop
    LDI sfx_done
    MOV PC, R0
    NOP

sfx_stop:
    LDI sfx_frames
    LSI R3, 0
    STS R3, CS, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A2
    MOV R2, R0
    LSI R3, 0
    STS R3, ES, R2

sfx_done:
    LDI sfx_sv
    LDS R4, CS, R0
    ADD R0, 1
    LDS R5, CS, R0
    ADD R0, 1
    LDS R6, CS, R0
    ADD R0, 1
    LDS R7, CS, R0
    ADD R0, 1
    LDS R8, CS, R0
    ADD R0, 1
    LDS R9, CS, R0
    ADD R0, 1
    LDS R10, CS, R0
    ADD R0, 1
    LDS R11, CS, R0
    ADD R0, 1
    LDS R12, CS, R0
    RETI
    NOP

; Function 10: called once per game frame. It touches only the shadow R0-R3
; and ES, so it is transparent to the caller's shared registers.
bios_sfx_tick:
    LDI sfx_frames
    MOV R1, R0
    LDS R2, CS, R1
    AND R2, R2
    JZ sfx_tick_done
    NOP
    SUB R2, 1
    STS R2, CS, R1
    JNZ sfx_tick_done
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A2
    MOV R2, R0
    LSI R3, 0
    STS R3, ES, R2
sfx_tick_done:
    RETI
    NOP

; Function 11: push one streamed noise sample when the FIFO has room. The game
; calls it from its frame-wait loop. Only mode 3 uses it; the FIFO is filled at
; effect start and kept topped up here, so the sound is a continuous 66 ms
; envelope rather than a repeated 128-sample puff.
bios_sfx_pump:
    LDI sfx_stream
    MOV R1, R0
    LDS R2, CS, R1
    AND R2, R2
    JZ sfx_pump_done
    NOP
    LDI sfx_frames
    MOV R1, R0
    LDS R2, CS, R1
    AND R2, R2
    JZ sfx_pump_done
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A4
    MOV R2, R0
    LDS R1, ES, R2             ; status
    LSI R3, 2
    AND R1, R3                 ; b1 = FIFO full
    JNZ sfx_pump_done
    NOP
    LDI 0x00A0
    MOV R12, R0

    ; 16-bit LFSR, taps 0xB400
    LDI sfx_lfsr
    MOV R4, R0
    LDS R1, CS, R4
    MOV R0, R1
    LSI R3, 1
    AND R0, R3
    SR R1, 1
    AND R0, R0
    JZ sfx_pump_no_xor
    NOP
    LDI 0x3400
    MOV R3, R0
    OR R3, 15                  ; 0xB400
    XOR R1, R3
sfx_pump_no_xor:
    STS R1, CS, R4

    ; Envelope: eight samples of attack (to 0x2000), then an exponential decay
    ; with a ~12 ms time constant. Across four frames it fades to near silence.
    LDI sfx_phase
    MOV R4, R0
    LDS R0, CS, R4
    ADD R0, 1
    STS R0, CS, R4
    MOV R2, R0
    LDI 9
    MOV R3, R0
    CMP R2, R3
    JNC sfx_pump_decay
    NOP
    LDI sfx_env
    MOV R4, R0
    LDS R2, CS, R4
    LDI 0x400
    MOV R3, R0
    ADD R2, R3
    STS R2, CS, R4
    LDI sfx_pump_env_done
    MOV PC, R0
    NOP
sfx_pump_decay:
    LDI sfx_env
    MOV R4, R0
    LDS R2, CS, R4
    MOV R0, R2
    SRA R0, 8
    SUB R2, R0
    STS R2, CS, R4
sfx_pump_env_done:

    ; signed sample: +env for a 1 bit, -env for a 0 bit
    MOV R0, R2
    MOV R3, R1
    LSI R7, 1
    AND R3, R7
    JNZ sfx_pump_positive
    NOP
    NEG R0
sfx_pump_positive:
    ; one-pole low-pass: filt += (raw - filt) >> 2
    MOV R2, R0                 ; raw
    LDI sfx_filt
    MOV R4, R0
    LDS R0, CS, R4             ; filt
    SUB R2, R0
    SRA R2, 2
    ADD R0, R2
    STS R0, CS, R4
    STS R0, ES, R12
sfx_pump_done:
    RETI
    NOP

; Function 12: pop the next byte the keyboard IRQ queued, or 0 when the ring is
; empty. The ring at 0x52C0 is filled by irq_keyboard from the hardware FIFO.
bios_kbd_read:
.ifdef D16D
  .ifndef CONSOLE_MIRROR
    LDI ps2_pump
    MOV R4, R0
    LINK
    JMP R4
    NOP
  .endif
.endif
bios_kbd_read_again:
    ; Ring at DS 0xF000 on D16BOARD, above the 0xF000 data stack top.
.ifdef D16BOARD
    LDI 0x7800
    SL R0, 1                 ; 0xF000
    MOV R2, R0
.else
    LDI 0x12C0
    MOV R2, R0
    LDI 0x1000
    SL R0, 1
    SL R0, 1
    ADD R2, R0
.endif
    LDS R3, DS, R2           ; head
    MOV R1, R2
    ADD R1, 1
    LDS R4, DS, R1           ; tail
    CMP R3, R4
    JZ kbd_read_empty
    NOP
    MOV R4, R2
    ADD R4, 2
    ADD R4, R3               ; data + head
    LDS R1, DS, R4           ; data
    ADD R3, 1
    LDI 32
    MOV R4, R0
    CMP R3, R4
    JNZ kbd_read_store
    NOP
    LSI R3, 0
kbd_read_store:
    STS R3, DS, R2           ; head = new
    ; The ring carries raw 16-bit events now. Decode; an event with no
    ; character is dropped and the next ring cell is tried.
    LDI ps2_decode
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R1, R1
    JZ bios_kbd_read_again
    NOP
    MOV R0, R1               ; return the character
    RETI
    NOP
kbd_read_empty:
    LSI R0, 0
    RETI
    NOP

; f23 on non-D16D UART builds: one atomic SIC write. R1 = value, R2 =
; register offset (0xB0 pending, 0xB2 enable). The D16D build uses the f15
; operation call and keeps f23 as a compatibility alias instead.
.ifndef D16D
.code
bios_f23:
    SMV R1, AR1
    SMV R2, AR2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    STS R1, ES, R2
    LSI R0, 0
    RETI
    NOP
.endif
.endif

.endif

; ============================================================
; PS/2 software decoder (PS2LAYOUT.md §6)
;
; The receiver emits {raw, extended, caps, alt, ctrl, shift, scan_code}.
; This routine maps it through the selected layout. It lives in the free
; BIOS-image tail after the FPU, so the menu (which runs before the boot
; script) can call it directly and the image loader already copies it.
;
;   in:  R1 = event
;   out: R1 = character, 0 = no character
;   preserves R5/R6 and R10-R12; clobbers R2/R3/R4/R7/R9 (callers keep what
;   they need), and restores the caller's DS.
; ============================================================
.ifdef D16D

; ============================================================
; BIOS-owned PS/2 setup state machine
; ============================================================
; The keyboard's power-on self test can take over a second, and the reset then
; needs a BAT wait plus eight enable retries. None of that can run inside one
; SWI: it would keep the console dark for seconds with interrupts off. Instead
; ps2_start only arms these cells and ps2_pump performs at most one bounded
; step (a timer check, one byte send, or one FIFO drain) each time a console
; poll point runs. States: 0 idle, 1 settle, 2 BAT wait, 3 send enable,
; 4 enable wait, 5 flush.
;
ps2_start:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x0066
    MOV R2, R0
    LDS R1, ES, R2
    LSI R3, -1
    CMP R1, R3
    JZ ps2_start_off
    NOP
    ; Remember the frame toggle before the first command.
    LDI 0x0080
    MOV R3, R0
    AND R1, R3
    LDI ps2_st_toggle
    MOV R2, R0
    STS R1, CS, R2
    ; The keyboard's power-on self test can take over a second. Wait it out
    ; before the first command; a 0xF4 sent during BAT is ignored and can
    ; disturb the keyboard. Warm boots pay the same settle, then the fast
    ; enable path.
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI 1200
    ADD R1, R0
    LDI ps2_st_deadline
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 8
    LDI ps2_st_count
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI ps2_st_phase
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 1
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    JMP LR
    NOP
ps2_start_off:
    LSI R1, 0
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    JMP LR
    NOP

; -> R0 = 1 when the millisecond timer reached the deadline. Moved to the
; BIOS tail with ps2_mark to leave room for the fast-path state machine.

ps2_pump:
    ; ps2_due and ps2_send use LINK, so the caller's LR must survive in a cell:
    ; R14 is LR itself, so a register "save" would just overwrite the return.
    LDI ps2_lr
    MOV R10, R0
    STS LR, CS, R10
    LDI ps2_st_state
    MOV R10, R0
    LDS R11, CS, R10
    AND R11, R11
    JZ ps2_pump_done
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 1
    CMP R11, R0
    JZ ps2_pump_settle
    NOP
    LDI 2
    CMP R11, R0
    JZ ps2_pump_bat
    NOP
    LDI 4
    CMP R11, R0
    JZ ps2_pump_wait
    NOP
    LDI ps2_pump_flush
    MOV PC, R0
    NOP

; The frame-toggle mark moved to the BIOS tail with ps2_due.

ps2_pump_settle:
    LDI ps2_due
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ ps2_pump_done
    NOP
    ; A keyboard left from a warm reset (or busy sending) can hold CLK low
    ; with frames still in the receiver. Empty them before the enable frame.
    LDI ps2_drain
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI ps2_mark
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; Fast path: 0xF4 enables scanning and the keyboard answers 0xFA.
    LDI 0xF4
    MOV R1, R0
    LDI ps2_send
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI 250
    ADD R1, R0
    LDI ps2_st_deadline
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 4
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    LDI ps2_pump_done
    MOV PC, R0
    NOP

ps2_pump_wait:
    ; ACK: the frame-toggle bit changed since the command went out.
    LDI 0x0066
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0x0080
    MOV R3, R0
    AND R1, R3
    LDI ps2_st_toggle
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ ps2_pump_ack
    NOP
    ; No ACK yet; wait for the retry deadline.
    LDI ps2_due
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ ps2_pump_done
    NOP
    LDI ps2_st_count
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ps2_pump_retry
    NOP
    ; Exhausted: reset only if this was the pre-reset round.
    LDI ps2_st_phase
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ps2_pump_flush
    NOP
    LDI ps2_pump_reset
    MOV PC, R0
    NOP

ps2_pump_retry:
    SUB R1, 1
    STS R1, CS, R2
    JNZ ps2_pump_resend
    NOP
    LDI ps2_st_phase
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ps2_pump_flush
    NOP
ps2_pump_reset:
    ; The enables did not answer: reset once, then retry after BAT.
    LDI 0xFF
    MOV R1, R0
    LDI ps2_send
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI ps2_st_count
    MOV R2, R0
    LSI R1, 8
    STS R1, CS, R2
    LDI ps2_st_phase
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI 1200
    ADD R1, R0
    LDI ps2_st_deadline
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 2
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    LDI ps2_pump_done
    MOV PC, R0
    NOP

ps2_pump_resend:
    LDI ps2_mark
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0xF4
    MOV R1, R0
    LDI ps2_send
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI 250
    ADD R1, R0
    LDI ps2_st_deadline
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 4
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    LDI ps2_pump_done
    MOV PC, R0
    NOP

ps2_pump_bat:
    LDI ps2_due
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ ps2_pump_done
    NOP
    LDI ps2_mark
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0xF4
    MOV R1, R0
    LDI ps2_send
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI 250
    ADD R1, R0
    LDI ps2_st_deadline
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 4
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2
    LDI ps2_pump_done
    MOV PC, R0
    NOP

ps2_pump_ack:
ps2_pump_flush:
    LDI ps2_drain
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R1, 0
    LDI ps2_st_state
    MOV R2, R0
    STS R1, CS, R2

ps2_pump_done:
    LDI ps2_lr
    MOV R10, R0
    LDS R14, CS, R10
    JMP LR
    NOP

; The drain, the sender's exit and the f24 step live in the free BIOS-image
; tail after f15 so the fast-path state machine fits below f16 at 0x6DA0.
.code
; ps2_drain: empty the receiver FIFO. No state change; used before the fast
; enable frame (a warm keyboard can still hold the host off) and after the
; ACK or the final retry. Clobbers R1/R2/R3, leaves R10/R11 and ES alone.
ps2_drain:
    LDI 0x0060
    MOV R2, R0
ps2_drain_loop:
    LDS R1, ES, R2
    LSI R3, 1
    AND R1, R3
    JZ ps2_drain_done
    NOP
    LDI 0x0062
    MOV R3, R0
    LDS R1, ES, R3
    LDI ps2_drain_loop
    MOV PC, R0
    NOP
ps2_drain_done:
    JMP LR
    NOP

; ps2_release_tail: the shared exit of ps2_send. ES, R2 (0x200C) and R11
; (sent) arrive from the sender; return goes to its caller.
ps2_release_tail:
    LDI 0
    MOV R7, R0
    STS R7, ES, R2           ; release both lines
    LDI ps2_r5
    MOV R10, R0
    LDS R5, CS, R10
    LDI ps2_r6
    MOV R10, R0
    LDS R6, CS, R10
    MOV R0, R11              ; 1 = sent, 0 = no keyboard
    JMP LR
    NOP

; ---- 24: ps2-step -------------------------------------------------------
; One bounded setup step, then the state: 0 = idle (ready), 1..5 = busy. The
; kernel polls this after binit, before the banner and the boot script; it is
; the same non-blocking pump the console poll points use.
bios_f24:
    LDI ps2_pump
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI ps2_st_state
    MOV R2, R0
    LDS R0, CS, R2
    RETI
    NOP

; ps2_due: R0 = 1 when the millisecond timer reached the deadline. The low
; half is enough; every interval here is far below a 32-second wrap.
ps2_due:
    LDI 0x0022
    MOV R2, R0
    LDS R1, ES, R2
    LDI ps2_st_deadline
    MOV R2, R0
    LDS R3, CS, R2
    SUB R1, R3
    JN ps2_due_not
    NOP
    LSI R0, 1
    JMP LR
    NOP
ps2_due_not:
    LSI R0, 0
    JMP LR
    NOP

; ps2_mark: record the frame-toggle bit so the next wait can spot the ACK.
ps2_mark:
    LDI 0x0066
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0x0080
    MOV R3, R0
    AND R1, R3
    LDI ps2_st_toggle
    MOV R2, R0
    STS R1, CS, R2
    JMP LR
    NOP

; ---- 25: reset-gfx -------------------------------------------------------
; Restore the D16D FiT graphics scene around the console without clearing the
; screen. No parameters, no defined result. R5/R6 (>IN/TIB) are not touched.
;   - disarms the raster IRQ source and clears its SIC pending bit
;   - hides all 64 OAM descriptors (128 words at 0xF6000)
;   - restores every palette set: default RGB332 in text/art/sprite banks,
;     zero in the spare bank
;   - leaves both 82x26 tilemap banks and the BIOS console cursor/CSI cells
;     intact so output printed before the call stays visible
;   - resets controls 2..7 and the per-row fine-scroll table/row-31 window,
;     restores control 0/1 from the console cells and selects bank 0
;   - restores ES to the I/O segment 0xF000
.code
bios_f25:
    ; disarm raster compare source, leaving keyboard/audio/timer enabled
    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; ES = 0xF000 (MMIO)
    LDI 0x00B2
    MOV R2, R0
    LDS R1, ES, R2            ; SIC ENABLE
    LSI R3, -9                ; ~0x0008
    AND R1, R3
    STS R1, ES, R2
    LDI 0x00B0
    MOV R2, R0
    LSI R3, 8
    STS R3, ES, R2            ; SIC PENDING W1C: raster

    ; hide every OAM descriptor
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0                ; ES = 0xF600: OAM + palettes
    LSI R3, 0
    LSI R2, 0
    LDI 128
    MOV R4, R0
rg_oam:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ rg_oam
    NOP

    ; every palette set: 64-word default set (text/art/sprite + zero spare)
    LDI 0x0080
    MOV R2, R0
    LSI R11, 8
rg_set:
    LDI bios_pal_set
    MOV R9, R0
    LDI 64
    MOV R3, R0
rg_pal:
    LDS R1, CS, R9
    STS R1, ES, R2
    ADD R9, 1
    ADD R2, 1
    SUB R3, 1
    JNZ rg_pal
    NOP
    SUB R11, 1
    JNZ rg_set
    NOP

    ; tile controls: clear per-row scroll rows 0..25 and row-31 window
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0                ; ES = 0xF200
    LDI 0x000C
    MOV R2, R0                ; control 6
    LSI R3, 0                 ; row 0 << 3
rg_rows:
    STS R3, ES, R2
    LSI R4, 8
    ADD R3, R4
    LDI 208                   ; 26 rows * 8
    MOV R4, R0
    CMP R3, R4
    JNZ rg_rows
    NOP
    LDI 0x00F8                ; row 31 << 3: col 0, left static
    MOV R3, R0
    STS R3, ES, R2

    ; controls 0..7 cleared, then control 0/1 restored from the console
    ; cells so output already on the map keeps its cursor position. Controls
    ; 2..7 stay zero: scroll/page/scene/raster reset, display and write bank 0.
    LSI R4, 0
    LSI R2, 0
    LDI 8
    MOV R7, R0
rg_ctrl:
    STS R4, ES, R2
    ADD R2, 2
    SUB R7, 1
    JNZ rg_ctrl
    NOP
    ; control 0 = row<<8 | col<<1 | enable from bios_tile_row/tile_col
    LDI bios_tile_row
    MOV R7, R0
    LDS R9, CS, R7
    MOV R10, R9
    SL R10, 8
    LDI bios_tile_col
    MOV R7, R0
    LDS R3, CS, R7
    MOV R0, R3
    SL R0, 1
    OR R10, R0
    ADD R10, 1
    LSI R2, 0
    STS R10, ES, R2
    ; control 1 = row offset from bios_tile_off
    LDI bios_tile_off
    MOV R7, R0
    LDS R10, CS, R7
    LSI R2, 2
    STS R10, ES, R2

    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; leave the caller's I/O segment
    LSI R0, 0
    RETI
    NOP

ps2_decode:
    ; Legacy ASCII from the IDE/WASM host: bit 15 clear. Build 0x8000 with
    ; shifts: no single LDI reaches bit 15.
    LDI 0x2000
    MOV R2, R0
    SL R2, 1
    SL R2, 1
    AND R2, R1
    JZ ps2_legacy
    NOP

    ; code = event & 0xFF
    LDI 0x00FF
    MOV R4, R0
    AND R4, R1

    ; Set-2 has make codes above 0x7F (0x83 is F7). The 128-entry table has
    ; no room for them and none of those keys type.
    LDI 0x0080
    MOV R2, R0
    CMP R4, R2
    JC ps2_code_ok
    NOP
    LDI ps2_none
    MOV PC, R0
    NOP
ps2_code_ok:

    ; E0-prefixed keys use the fixed navigation table.
    LDI 0x1000
    MOV R2, R0
    SL R2, 1
    SL R2, 1
    AND R2, R1
    JZ ps2_not_ext
    NOP
    LDI ps2_ext
    MOV PC, R0
    NOP
ps2_not_ext:

    ; Read the active layout from DS 0xFFC1 on the Phase 5 board, else 0x57DC.
    MVS R7, DS
    LDI 0x1000
    MVS DS, R0
.ifdef D16BOARD
    LDI 0x7FE0
    SL R0, 1
    ADD R0, 1                ; 0xFFC1
    MOV R3, R0
.else
    LDI 0x17DC
    MOV R3, R0
    LDI 0x1000
    SL R0, 1
    SL R0, 1
    ADD R3, R0               ; 0x57DC
.endif
    LDS R2, DS, R3
    MVS DS, R7

    ; Clamp an erased or stale index to layout 0.
    LDI PS2_LAYOUT_COUNT
    MOV R3, R0
    CMP R2, R3
    JC ps2_layout_ok
    NOP
    LSI R2, 0
ps2_layout_ok:

    ; R2 = bios_ps2_layout + index*256 + code; read the plain pair.
    SL R2, 8
    LDI bios_ps2_layout
    ADD R2, R0
    ADD R2, R4
    LDS R3, CS, R2           ; low = base, high = shifted

    ; Modifier snapshot: bits 3..0 = caps, alt, ctrl, shift.
    MOV R7, R1
    SR R7, 10
    LDI 0x000F
    MOV R9, R0
    AND R7, R9

    ; AltGr wins over Caps/Shift/Ctrl, exactly as the pROM did.
    LDI 0x0004
    MOV R9, R0
    AND R9, R7
    JZ ps2_plain
    NOP
    LDI 0x0080
    MOV R9, R2
    ADD R9, R0               ; alt[] half
    LDS R2, CS, R9
    MOV R9, R2
    AND R9, R9
    JZ ps2_plain
    NOP
    LDI 0x0001
    MOV R9, R0
    AND R9, R7
    JZ ps2_alt_low
    NOP
    SR R2, 8
    MOV R1, R2
    JMP LR
    NOP
ps2_alt_low:
    LDI 0x00FF
    MOV R9, R0
    AND R2, R9
    MOV R1, R2
    JMP LR
    NOP

ps2_plain:
    ; R3 = plain pair. R9 = base, R3 = shifted.
    MOV R9, R3
    LDI 0x00FF
    MOV R2, R0
    AND R9, R2
    SR R3, 8

    ; is_letter(base): a-z, or Latin-1 E0..FE except F7. This matches the old
    ; table: umlauts are letters, ss (DF) is not.
    LDI 0x0061
    MOV R2, R0
    CMP R9, R2
    JC ps2_check_latin
    NOP
    LDI 0x007A
    MOV R2, R0
    CMP R9, R2
    JZ ps2_letter
    NOP
    JC ps2_letter
    NOP
ps2_check_latin:
    LDI 0x00E0
    MOV R2, R0
    CMP R9, R2
    JC ps2_not_letter
    NOP
    LDI 0x00FE
    MOV R2, R0
    CMP R9, R2
    JZ ps2_latin_letter
    NOP
    JC ps2_latin_letter
    NOP
    LDI ps2_not_letter
    MOV PC, R0
    NOP
ps2_latin_letter:
    LDI 0x00F7
    MOV R2, R0
    CMP R9, R2
    JZ ps2_not_letter
    NOP

ps2_letter:
    ; Caps and Shift both select the shifted form and cancel each other.
    MOV R2, R7
    LDI 0x0001
    AND R2, R0               ; Shift
    MOV R4, R7
    SR R4, 3
    LDI 0x0001
    AND R4, R0               ; Caps
    XOR R2, R4
    JZ ps2_letter_base
    NOP
    MOV R2, R3
    LDI ps2_letter_ctrl
    MOV PC, R0
    NOP
ps2_letter_base:
    MOV R2, R9
ps2_letter_ctrl:
    ; Ctrl+ASCII letter -> 0x01..0x1A; Ctrl+umlaut -> nothing.
    MOV R4, R7
    LDI 0x0002
    AND R4, R0
    JZ ps2_done_char
    NOP
    LDI 0x0061
    MOV R4, R0
    CMP R9, R4
    JC ps2_ctrl_none
    NOP
    LDI 0x007A
    MOV R4, R0
    CMP R9, R4
    JZ ps2_ctrl_ascii
    NOP
    JC ps2_ctrl_ascii
    NOP
ps2_ctrl_none:
    LSI R2, 0
    LDI ps2_done_char
    MOV PC, R0
    NOP
ps2_ctrl_ascii:
    MOV R2, R9
    LDI 0x001F
    MOV R4, R0
    AND R2, R4
ps2_done_char:
    MOV R1, R2
    JMP LR
    NOP

ps2_not_letter:
    ; Non-letters ignore Caps and Ctrl; Shift selects the upper byte.
    MOV R2, R7
    LDI 0x0001
    AND R2, R0
    JZ ps2_nonletter_base
    NOP
    MOV R1, R3
    JMP LR
    NOP
ps2_nonletter_base:
    MOV R1, R9
    JMP LR
    NOP

ps2_legacy:
    LDI 0x00FF
    AND R1, R0
    JMP LR
    NOP

ps2_none:
    LSI R1, 0
    JMP LR
    NOP

; E0 navigation keys: fixed Emacs control bytes, layout-independent.
ps2_ext:
    LDI 0x006B
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_left
    NOP
    LDI 0x0074
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_right
    NOP
    LDI 0x0075
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_up
    NOP
    LDI 0x0072
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_down
    NOP
    LDI 0x006C
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_home
    NOP
    LDI 0x0069
    MOV R2, R0
    CMP R4, R2
    JZ ps2_ext_end
    NOP
    LDI ps2_none
    MOV PC, R0
    NOP
ps2_ext_left:
    LSI R1, 2
    JMP LR
    NOP
ps2_ext_right:
    LSI R1, 6
    JMP LR
    NOP
ps2_ext_up:
    LDI 16
    MOV R1, R0
    JMP LR
    NOP
ps2_ext_down:
    LSI R1, 14
    JMP LR
    NOP
ps2_ext_home:
    LSI R1, 1
    JMP LR
    NOP
ps2_ext_end:
    LSI R1, 5
    JMP LR
    NOP

ps2_decode_end:
.endif

; utx_glyph_helper: R1 byte -> text-page glyph slot. It lives in a free code
; gap so the unrolled compare chain cannot crowd the BIOS/utx code, and it
; uses only R0/R1 so putstr's R2 and the caller's R5/R6 survive.
.ifdef D16SEG
.else
.endif
utx_glyph_helper:
    LDI 32
    CMP R1, R0
    JC utx_glyph_space
    NOP
    LDI 127
    CMP R1, R0
    JC utx_glyph_ascii
    NOP
    LDI 0x00C4
    CMP R1, R0
    JZ utx_glyph_0
    NOP
    LDI 0x00D6
    CMP R1, R0
    JZ utx_glyph_1
    NOP
    LDI 0x00DC
    CMP R1, R0
    JZ utx_glyph_2
    NOP
    LDI 0x00DF
    CMP R1, R0
    JZ utx_glyph_3
    NOP
    LDI 0x00E4
    CMP R1, R0
    JZ utx_glyph_4
    NOP
    LDI 0x00F6
    CMP R1, R0
    JZ utx_glyph_5
    NOP
    LDI 0x00FC
    CMP R1, R0
    JZ utx_glyph_6
    NOP
    ; Any other byte above the ASCII range has no glyph slot: print a space.
    ; This is the body of utx_glyph_space, inlined: a jump there would need
    ; the segment offset in a segmented build and the flat address in a flat
    ; one, and LDI cannot spell both.
    LSI R1, 0
    JMP LR
    NOP
utx_glyph_ascii:
    LDI 32
    SUB R1, R0
    JMP LR
    NOP
utx_glyph_space:
    LSI R1, 0
    JMP LR
    NOP
utx_glyph_0:
    LDI 96
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_1:
    LDI 97
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_2:
    LDI 98
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_3:
    LDI 99
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_4:
    LDI 100
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_5:
    LDI 101
    MOV R1, R0
    JMP LR
    NOP
utx_glyph_6:
    LDI 102
    MOV R1, R0
    JMP LR
    NOP

; ---- 26: reset-audio -----------------------------------------------------
; Stop every audio source and return the sound hardware/state to a quiet
; power-on state. No parameters, no defined result; R5/R6 (>IN/TIB) and R8
; (SCR) are untouched.
;   - disables the SIC audio source and clears its pending bit
;   - disables I2S and resets its FIFO
;   - clears the sample-player header in the 0xE000 sound window
;   - clears the BIOS sound-effect state cells (frames..phase)
;   - restores ES to the I/O segment 0xF000
.ifdef D16D
.code
bios_f26:
    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; ES = 0xF000 (MMIO)
    LDI 0x00B2
    MOV R2, R0
    LDS R1, ES, R2            ; SIC ENABLE
    LSI R3, -5                ; ~0x0004 (audio source)
    AND R1, R3
    STS R1, ES, R2
    LDI 0x00B0
    MOV R2, R0
    LSI R3, 4
    STS R3, ES, R2            ; SIC PENDING W1C: audio

    ; I2S: disable (control 0), then reset the FIFO (control 2). The RTL
    ; reset branch skips the control decode, so issue both writes.
    LDI 0x00A2
    MOV R2, R0
    LSI R3, 0
    STS R3, ES, R2
    LSI R3, 2
    STS R3, ES, R2

    ; clear the sample-player header (run, loop, pos, end, count) at 0xE000:0
    LDI 0x7000
    MOV R0, R0 << 1
    MVS ES, R0                ; ES = 0xE000
    LSI R3, 0
    LSI R2, 0
    LDI 5
    MOV R4, R0
ra_win:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ ra_win
    NOP

    ; clear BIOS sound-effect mutable cells: sfx_frames..sfx_phase (6 words)
    LSI R2, 0
    LDI sfx_frames
    MOV R3, R0
    LDI 6
    MOV R4, R0
ra_sfx:
    STS R2, CS, R3
    ADD R3, 1
    SUB R4, 1
    JNZ ra_sfx
    NOP

    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; leave the caller's I/O segment
    LSI R0, 0
    RETI
    NOP

; ---- 27: cls -------------------------------------------------------------
; Clear both 82x26 tilemap banks and home the D16D console to 0,0. No
; parameters, no defined result. This is the explicit CLS path: reset-gfx
; preserves the console map so a program's output survives returning to the
; shell. Callers that want a blank screen after reset-gfx call cls.
.code
bios_f27:
    ; select write bank 1 first, so the loop below ends on bank 0/bank 0
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0                ; ES = 0xF200
    LSI R2, 8
    LSI R3, 1
    STS R3, ES, R2            ; control 4 = write page 1, display page 0
    LSI R10, 2
cls_maps:
    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0                ; ES = 0xF100 tilemap
    LSI R3, 0
    LSI R2, 0
    LDI 2132
    MOV R4, R0
cls_map:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ cls_map
    NOP
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 8
    LSI R3, 0
    STS R3, ES, R2            ; control 4 = 0 (write page 0, display page 0)
    SUB R10, 1
    JNZ cls_maps
    NOP

    ; controls 0 and 1: cursor enabled at 0,0, no row scroll offset
    LSI R3, 1
    LSI R2, 0
    STS R3, ES, R2            ; control 0 = 1 (enable, row 0, col 0)
    LSI R3, 0
    LSI R2, 2
    STS R3, ES, R2            ; control 1 = 0 (row offset)

    ; kernel console cursor cells and CSI parser state back to zero
    LSI R2, 0
    LDI bios_out_col
    MOV R3, R0
    LSI R4, 12
cls_cells:
    STS R2, CS, R3
    ADD R3, 1
    SUB R4, 1
    JNZ cls_cells
    NOP

    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; leave the caller's I/O segment
    LSI R0, 0
    RETI
    NOP
.endif
