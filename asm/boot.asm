; ============================================================
; asm/boot.asm - minimal D16D resident boot/system kernel
;
; Boots directly into the native shell (shbin at CS=0x9000). It owns the
; resident vectors/trampolines, IRQ handler, BDOS core loading, shell loading
; and the system DS segment cells. Forth is no longer part of this image; it
; is loaded on demand as FORTH.EXE into the normal active slots 0x5000/0x6000.
; ============================================================
.include "asm/bios_abi.inc"
.include "asm/forth_abi.inc"
.equ SP R13
.equ SCR R8
.equ TIB R6
.equ >IN R5
.equ ATTR_MASK 0x00FF
.equ ECHO_FLAG 0x0064
.equ SYS_DS_SEG 0x1000

; Echo cell outside the image window, same contract as before.
.org 0xF0064
echo_flag:
    .word 1

.org 0x0100
.code
boot_start:
    LDI SYS_DS_SEG
    MVS DS, R0
    LDI 0x2000
    MVS SS, R0
    LDI 0x7800
    MOV R0, R0 << 1          ; 0xF000 boot stack
    MOV SP, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x1000
    MOV SCR, R0
    LDI ECHO_FLAG
    MOV R7, R0
    LDI 1
    STS R0, ES, R7
    ; PSW: ER=8 (R8) and DE=1, interrupts on after setup.
    LPSW R12
    LDI 0x07FF
    AND R12, R0
    LDI 0x6008
    MOV R0, R0 << 1
    OR R12, R0
    SPSW R12

    ; Install resident vectors at physical 0/1/2 through CS=0.
    LDI 2
    MOV R2, R0
    LDI swi_to_bios
    MOV R1, R0
    STS R1, CS, R2
    LDI 0
    MOV R2, R0
    LDI ill_trampoline
    MOV R1, R0
    STS R1, CS, R2
    LDI 1
    MOV R2, R0
    LDI irq_handler
    MOV R1, R0
    STS R1, CS, R2

    ; Initialize the shadow-bank stack used by the ILL/system handler.
    LDI 0x5200
    MOV R1, R0
    LDI 0xFF
    MOV R1, R0
    SWI
    ; BIOS binit, then wait for the non-blocking PS/2 setup.
    LDI 1
    SWI
    LDI ps2_wait_boot
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; Reset leaves the sprite engine latched; hide every OAM descriptor.
    LDI 0x7B00
    SL R0, 1
    MVS ES, R0
    LSI R2, 0
    LSI R3, 0
    LDI 128
    MOV R4, R0
boot_oam_clear:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ boot_oam_clear
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x1000
    MOV SCR, R0

    ; Clear the shared shell bridge cells (DS=0x1000:0xFA00..0xFA2F) so a
    ; freshly booted system has no stale Forth hook, pending line or metadata.
    LDI SYS_DS_SEG
    MVS DS, R0
    LDI 0x7D00
    MOV R0, R0 << 1
    MOV R2, R0
    LDI 0x30
    MOV R4, R0
    LSI R3, 0
boot_clear_bridge:
    ST R3, R2, 0
    ADD R2, 1
    SUB R4, 1
    JNZ boot_clear_bridge
    NOP

    ; Load the full BDOS/FAT chapter from the BF bdos slice. On D16BOARD it
    ; also loads shbin into CS=0x9000 and sets boot_shell_flag.
    LDI boot_bdos_load
    MOV R4, R0
    LINK
    JMP R4
    NOP

    ; Boot the native shell. R10:R11 is the far return pair; the shell keeps
    ; its own loop and only returns on an explicit exit.
    LDI 0
    MOV R10, R0
    LDI boot_shell_back
    MOV R11, R0
    LDI 0x4800
    MOV R0, R0 << 1          ; 0x9000
    MOV R2, R0
    LSI R3, 0
    JML R2
    NOP

boot_shell_back:
    .word 0xFFFF

; Resident SWI bridge: far-jump to the D16D BIOS chapter at CS=0x3000:0.
.org 0x0200
.code
swi_to_bios:
    SMV R2, AR0
    LDI 0xFF
    MOV R1, R0
    CMP R2, R0
    JNZ swi_to_bios_normal
    NOP
    SMV R2, AR1
    MOV R13, R2
    RETI
    NOP
swi_to_bios_normal:
    LDI 0x3000
    MOV R2, R0
    LDI 0
    MOV R3, R0
    JML R2
    NOP

.org 0x0300
.code
ps2_wait_boot:
    SUB SP, 2
    ST R5, SP, 0
    ST R6, SP, 1
ps2_boot_wait:
    LDI 24
    SWI
    SMV R0, AR0
    AND R0, R0
    JZ ps2_boot_ready
    NOP
    LDI ps2_boot_wait
    MOV PC, R0
    NOP
ps2_boot_ready:
    LD R6, SP, 1
    LD R5, SP, 0
    ADD SP, 2
    JMP LR
    NOP

; Resident ILL/IRQ trampolines at their established slots. The ILL handler
; lives in the system chapter at CS=0x3000:SYS_ILL_HANDLER.
.org 0x4D20
spi_caps_old:
    .word 0xD16C
ps2_layout_old:
    .word 0
.org 0x4D24
.code
ill_trampoline:
    LDI 0x3000
    MOV R2, R0
    LDI SYS_ILL_HANDLER
    MOV R3, R0
    JML R2
    NOP

; ---- resident IRQ handler and keyboard ring source ----
.org 0x51A0
.code
irq_handler:
    LDI 0x1000
    MVS DS, R0               ; kernel data segment
    LDI 0x2000
    MVS SS, R0               ; data stack segment
    LDI 0x0FFF
    INV R0
    MVS ES, R0               ; ES = 0xF000, the MMIO segment
    LDI 0xB0
    MOV R2, R0
    LDS R1, ES, R2           ; SIC PENDING
    LSI R3, 8
    AND R1, R3               ; raster pending?
    JZ irq_check_timer
    NOP
    ; Do NOT clear the raster bit here. The raster source is a level held by
    ; the tile engine until a control-7 write acknowledges it, so a W1C while
    ; the source is still high re-latches the bit and the handler runs a
    ; second time - the second entry takes the other branch and undoes the
    ; first. Each band path clears the bit after its ack, below.
    LDI 0xB8
    MOV R2, R0
    LDS R1, ES, R2
    ADD R1, 1
    STS R1, ES, R2           ; RASTER = raster interrupt count

    ; Optional raster band: sprite descriptor 0's Y (0xF6001) changes at lineA
    ; and changes back at lineB. The renderer reloads the OAM descriptors at the
    ; start of every line, so this is a real per-line change - the classic
    ; sprite multiplexing trick: one slot, two sprites, one per half of the
    ; screen. Control registers (palette set, scroll_y) turned out to be
    ; frame-granular in the fitted build, so they cannot make a band.
    ;   0xC0 = lineA, 0xC2 = Y below the split, 0xCC = Y above it,
    ;   0xC4 = lineB, 0xC6 = the line the compare is currently armed at
    ; These sit just past the SIC page: the SIC decodes 0xB0-0xBF and returns 0
    ; for the registers it does not implement, so parameters must live outside.
    ; A zero scene value disables the band.
    ;
    ; The tile control window is write-only (deep16_top only forwards stores to
    ; the tile port), so reading 0x200E back is not a contract - the store also
    ; lands in PSRAM, which made the first version look readable. Keep our own
    ; copy of the armed line instead.
    LDI 0xC2
    MOV R2, R0
    LDS R1, ES, R2           ; band scene value
    AND R1, R1
    JZ irq_split_none
    LDI 0xC6
    MOV R2, R0
    LDS R3, ES, R2           ; the line the compare is armed at
    LDI 0xC0
    MOV R2, R0
    LDS R0, ES, R2           ; lineA
    CMP R3, R0
    JNZ irq_split_end
    ; descriptor 0, word 1 = {pattern group 1, Y}: show the lower sprite
    LDI 0x6001
    MOV R2, R0
    LDI 0x0800
    MOV R3, R0
    ADD R1, R3
    STS R1, ES, R2
    LDI 0xC4
    MOV R2, R0
    LDS R1, ES, R2           ; lineB
    LDI 0x200E
    MOV R2, R0
    STS R1, ES, R2           ; next compare = lineB
    STS R1, ES, R2           ; again: a single store has been seen to vanish
    LDI 0xC6
    MOV R2, R0
    STS R1, ES, R2           ; software copy of the armed line
    ; 0xC8 counts band-set edges, for the on-board probe.
    LDI 0xC8
    MOV R2, R0
    LDS R3, ES, R2
    ADD R3, 1
    STS R3, ES, R2
    ; The control-7 store above has reached the tile engine by now, so the
    ; level source has fallen. Clear the SIC bit without re-latching it.
    NOP
    NOP
    NOP
    NOP
    LDI 0xB0
    MOV R2, R0
    LSI R3, 8
    STS R3, ES, R2           ; W1C raster, after the ack
    RETI
    NOP
irq_split_end:
    ; descriptor 0, word 1 = {pattern group 1, Y above the split}
    LDI 0xCC
    MOV R3, R0
    LDS R1, ES, R3           ; the Y the upper half uses
    LDI 0x0800
    MOV R3, R0
    ADD R1, R3
    LDI 0x6001
    MOV R2, R0
    STS R1, ES, R2
    LDI 0xC0
    MOV R2, R0
    LDS R1, ES, R2           ; lineA
    LDI 0x200E
    MOV R2, R0
    STS R1, ES, R2           ; next compare = lineA
    STS R1, ES, R2
    LDI 0xC6
    MOV R2, R0
    STS R1, ES, R2           ; software copy of the armed line
    ; 0xCA counts band-restore edges.
    LDI 0xCA
    MOV R2, R0
    LDS R3, ES, R2
    ADD R3, 1
    STS R3, ES, R2
    NOP
    NOP
    NOP
    NOP
    LDI 0xB0
    MOV R2, R0
    LSI R3, 8
    STS R3, ES, R2           ; W1C raster, after the ack
    RETI
    NOP
irq_split_none:
    ; Acknowledge the raster request: any write to control 7 clears it in the
    ; tile engine. Write the armed line back so the compare stays put.
    LDI 0xC6
    MOV R2, R0
    LDS R1, ES, R2
    LDI 0x200E
    MOV R2, R0
    STS R1, ES, R2           ; ack the level source
    NOP
    NOP
    NOP
    NOP
    NOP
    NOP
    LDI 0xB0
    MOV R2, R0
    LSI R3, 8
    STS R3, ES, R2           ; W1C raster, after the ack
    RETI
    NOP
irq_check_timer:
    ; The raster test above masked R1 in place, so read PENDING again.
    ; Priority is raster, audio, timer, keyboard.  Audio is a level while the
    ; I2S FIFO is at or below its low-water mark (31 samples); the pump below fills a burst
    ; and W1Cs only after the level has fallen.
    LDI 0xB0
    MOV R2, R0
    LDS R1, ES, R2
    LSI R3, 4
    TBC R1, R3
    JNZ irq_audio
    NOP
    LSI R3, 2
    AND R1, R3
    JZ irq_keyboard
    NOP
irq_timer:
    ; R2 is still 0xB0 from the pending read.
    LSI R3, 2
    STS R3, ES, R2           ; W1C: clear the timer bit
    LDI 0xB6
    MOV R2, R0
    LDS R1, ES, R2
    ADD R1, 1
    STS R1, ES, R2           ; SCRATCH = tick count
    RETI
    NOP

irq_keyboard:
    ; Drain the 16-entry hardware keyboard FIFO into a 32-entry ring so a
    ; program that polls the ring cannot lose keys between its own polls. The
    ; ring overwrites its oldest slot if it ever fills; normal typing does not.
    ; The vector enters at CS=0, so the ring is addressed through DS (0x1000),
    ; where the boot also copies the BIOS data window.
    LDI 0xB0
    MOV R2, R0
    LDS R1, ES, R2           ; PENDING again: the checks above masked R1
    LSI R3, 1
    AND R1, R3
    JZ irq_none
    NOP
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
    LDI 0x62
    MOV R3, R0               ; KBD_DATA
irq_kbd_loop:
    LDI 0x60
    MOV R1, R0
    LDS R0, ES, R1           ; KBD_STATUS
    AND R0, R0
    JZ irq_kbd_done
    NOP
    MOV R1, R2
    ADD R1, 1
    LDS R1, DS, R1           ; tail
    MOV R0, R2
    ADD R0, 2
    ADD R0, R1               ; ring data + tail
    LDS R1, ES, R3           ; data
    STS R1, DS, R0           ; ring[tail] = data
    MOV R1, R2
    ADD R1, 1
    LDS R1, DS, R1           ; tail again
    ADD R1, 1
    LDI 32
    CMP R1, R0
    JNZ irq_kbd_nowrap
    NOP
    LSI R1, 0
irq_kbd_nowrap:
    MOV R0, R2
    ADD R0, 1
    STS R1, DS, R0           ; tail = (tail + 1) & 31
    CLRZ
    JNZ irq_kbd_loop
    NOP
irq_kbd_done:
    ; Drain is complete and the FIFO is empty, so the level source is low:
    ; W1C now will not re-latch on the next clock.
    LDI 0xB0
    MOV R2, R0
    LSI R3, 1
    STS R3, ES, R2
    RETI
    NOP
irq_none:
    RETI
    NOP

; ---- audio FIFO pump: the μ-law sample voice -----------------------------
; This runs in the IRQ shadow bank with I=0.  The SIC's audio bit 2 is the
; I2S FIFO-low level (< 32 samples), so the burst below must lift the level
; clear of the mark before the W1C; otherwise the level re-latches and the
; handler runs again.
;
; The sound window is segment 0xE000:
;   0x00 run, 0x01 loop, 0x02 pos, 0x03 end, 0x04 burst count
;   0x08..0x87 the 128-cell μ-law magnitude table
;   0x100..    one slice of packed μ-law bytes (two samples per cell)
;
; The stored samples are 11.10 kHz; the FIFO runs at 21.09 kHz, so each
; source sample is pushed twice.  A burst is 32 source samples (64 FIFO
; words): from the 31-sample low mark that fills to 95, and from empty to 64,
; either way above the mark and short enough not to starve the raster/timer.
irq_audio:
    LDI 0x1FFF
    INV R0
    MVS DS, R0               ; DS = 0xE000, the sound window
    LDI 0x0FFF
    INV R0
    MVS ES, R0               ; ES = 0xF000, the MMIO window
    LSI R0, 0
    LDS R1, DS, R0           ; run flag
    AND R1, R1
    JZ irq_audio_idle
    NOP
    LDI 4
    MOV R2, R0
    LDI 32
    STS R0, DS, R2           ; burst = 32 source samples
    NOP                      ; keep irq_audio_fill even for the /2 jump below
    NOP
irq_audio_fill:
    LDI 4
    MOV R2, R0
    LDS R3, DS, R2
    AND R3, R3
    JZ irq_audio_ack
    NOP
    SUB R3, 1
    STS R3, DS, R2
    LDI 2
    MOV R2, R0
    LDS R1, DS, R2           ; pos
    LDI 3
    MOV R3, R0
    LDS R0, DS, R3           ; end
    CMP R1, R0
    JNC irq_audio_end        ; C=0: pos >= end
    NOP
    MOV R3, R1
    SR R3, 1
    LDI 0x100
    MOV R2, R0
    ADD R2, R3
    LDS R2, DS, R2           ; cell holding two samples
    TBC R1, 0
    JNZ irq_audio_low
    NOP
    SR R2, 8                 ; odd index: high byte
irq_audio_low:
    LDI 0xFF
    MOV R1, R0
    MOV R3, R0
    AND R2, R3               ; byte
    LDI 0x80
    MOV R3, R0
    AND R3, R2               ; sign bit
    LDI 0x7F
    AND R2, R0               ; table index
    LDI 8
    ADD R2, R0
    LDS R2, DS, R2           ; magnitude (negative form)
    AND R3, R3
    JZ irq_audio_push
    NOP
    NEG R2                   ; sign bit set: positive half
irq_audio_push:
    LDI 0xA0
    MOV R3, R0
    STS R2, ES, R3
    STS R2, ES, R3           ; two FIFO words per 11.10 kHz sample
    LDI 2
    MOV R3, R0
    LDS R1, DS, R3           ; reload pos: the byte decode above used R1
    ADD R1, 1
    STS R1, DS, R3           ; pos = pos + 1
    ; The label has bit 14 set, so LDI cannot hold it; halve, shift back.
    LDI irq_audio_fill
    MOV PC, R0
    NOP
irq_audio_end:
    LDI 1
    MOV R2, R0
    LDS R3, DS, R2           ; loop flag
    AND R3, R3
    JZ irq_audio_stop
    NOP
    LDI 2
    MOV R2, R0
    LSI R1, 0
    STS R1, DS, R2           ; loop: restart at sample 0
    ; The label has bit 14 set, so LDI cannot hold it; halve, shift back.
    LDI irq_audio_fill
    MOV PC, R0
    NOP
irq_audio_stop:
    LSI R0, 0
    LSI R3, 0
    STS R0, DS, R3           ; run = 0
irq_audio_idle:
    LDI 0xA2
    MOV R2, R0
    LSI R0, 0
    STS R0, ES, R2           ; CTRL=0: disable and drop IRQ_EN
irq_audio_ack:
    LDI 0xB0
    MOV R2, R0
    LSI R3, 4
    STS R3, ES, R2           ; W1C audio, after the level has fallen
    RETI

; ---- keyboard ring: irq_keyboard fills it, BIOS function 12 drains it ------
; 32 entries is twice the hardware FIFO. head == tail means empty; the ISR
; overwrites the oldest slot only if a burst exceeds the ring between reads.
; The IRQ vector runs at CS=0, so both sides use the DS copy of this window.
.ifdef D16BOARD
.equ kbd_head, 0xF000
.equ kbd_tail, 0xF001
.equ kbd_ring, 0xF002
.org 0x52C0
kbd_source:
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0
.else
.org 0x52C0
kbd_head:
    .word 0
kbd_tail:
    .word 0
kbd_ring:
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
    .word 0, 0, 0, 0, 0, 0, 0, 0
.endif

; ---- BDOS core loader and native shell loader ----
.org 0x6E80
.code
boot_bdos_load:
    LDI boot_bdos_lr
    MOV R2, R0
    STS LR, CS, R2
    ; Read BF slice 0 (the master directory) into DS:0. The caller's DS is
    ; 0x1000; the slice helpers use ES=0x8000 for their own sector buffer.
    LSI R1, 0
    LSI R4, 0
    LDI 11
    MOV R7, R0
    LSI R10, 0
    LDI bbl_scan0
    MOV R11, R0
    LDI bdos_call
    MOV PC, R0
    NOP
bbl_scan0:
    ; Entries start at cell 8, eight cells each, 255 slots. Match the
    ; packed 12-character name "bdos" in cells 2..7.
    LSI R2, 8
    LDI 255
    MOV R5, R0
bbl_scan:
    LD R4, R2, 2
    LDI 0x6462
    CMP R4, R0
    JNZ bbl_next
    NOP
    LD R4, R2, 3
    LDI 0x736F
    CMP R4, R0
    JNZ bbl_next
    NOP
    LD R4, R2, 4
    LD R3, R2, 5
    OR R4, R3
    LD R3, R2, 6
    OR R4, R3
    LD R3, R2, 7
    OR R4, R3
    AND R4, R4
    JNZ bbl_next
    NOP
    LD R4, R2, 1
    LSI R0, -1
    CMP R4, R0
    JZ bbl_done
    NOP
    LDI boot_bdos_slice
    MOV R2, R0
    STS R4, CS, R2
    LDI 0x4000
    MVS ES, R0
    LDI bbl_loop
    MOV PC, R0
    NOP
bbl_next:
    ADD R2, 8
    SUB R5, 1
    JNZ bbl_scan
    NOP
bbl_loop:
    ; Read the current slice into DS:0 through BDOS function 11.
    LDI boot_bdos_slice
    MOV R2, R0
    LDS R1, CS, R2
    LSI R4, 0
    LDI 11
    MOV R7, R0
    LSI R10, 0
    LDI bbl_loaded
    MOV R11, R0
    LDI bdos_call
    MOV PC, R0
    NOP
bbl_loaded:
    LDI boot_bdos_left
    MOV R2, R0
    LDS R5, CS, R2
    LSI R3, 0
    CMP R5, R3
    JNZ bbl_cont
    NOP
    ; First slice: validate magic 0xD16B and segment 0x4000, take the word
    ; count and copy from cell 13 (after the five payload header cells).
    LSI R2, 0
    LD R3, R2, 8
    LDI 0x68B5
    SL R0, 1
    ADD R0, 1
    CMP R3, R0
    JNZ bbl_done
    NOP
    LD R3, R2, 12
    LDI 0x4000
    CMP R3, R0
    JNZ bbl_done
    NOP
    LD R5, R2, 11
    LSI R3, 0
    CMP R5, R3
    JZ bbl_done
    NOP
    LDI boot_bdos_left
    MOV R2, R0
    STS R5, CS, R2
    LDI 2035
    MOV R1, R0
    LDI 13
    MOV R2, R0
    LDI bbl_copy
    MOV PC, R0
    NOP
bbl_cont:
    ; Continuation slices copy from cell 8 up to 2040 words.
    LDI 2040
    MOV R1, R0
    LDI 8
    MOV R2, R0
bbl_copy:
    ; R5 = remaining count (0 on the first/after validation path means use
    ; boot_bdos_left), R1 = cap, R2 = source cell offset.
    LDI boot_bdos_left
    MOV R3, R0
    LDS R5, CS, R3
    CMP R5, R1
    JC bbl_cap_ok
    NOP
    MOV R5, R1
bbl_cap_ok:
    MOV R6, R5           ; save n
    LDI boot_bdos_dst
    MOV R3, R0
    LDS R3, CS, R3
bbl_copy_loop:
    LDS R4, DS, R2
    STS R4, ES, R3
    ADD R2, 1
    ADD R3, 1
    SUB R5, 1
    JNZ bbl_copy_loop
    NOP
    LDI boot_bdos_dst
    MOV R2, R0
    LDS R4, CS, R2
    ADD R4, R6
    STS R4, CS, R2
    LDI boot_bdos_left
    MOV R2, R0
    LDS R4, CS, R2
    SUB R4, R6
    STS R4, CS, R2
    ; Follow the slice link from cell 1 of the buffer just read.
    LSI R2, 0
    LD R3, R2, 1
    LDI boot_bdos_link
    MOV R2, R0
    STS R3, CS, R2
    ; Stop when no data remains or the chain ends with 0xFFFF.
    LDI boot_bdos_left
    MOV R2, R0
    LDS R4, CS, R2
    LSI R3, 0
    CMP R4, R3
    JZ bbl_done
    NOP
    LDI boot_bdos_link
    MOV R2, R0
    LDS R4, CS, R2
    LSI R0, -1
    CMP R4, R0
    JZ bbl_done
    NOP
    LDI boot_bdos_slice
    MOV R2, R0
    STS R4, CS, R2
    LDI bbl_loop
    MOV PC, R0
    NOP
bbl_done:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI boot_bdos_lr
    MOV R2, R0
    LDS R3, CS, R2
    MOV LR, R3
.ifdef D16BOARD
    LDI boot_shell_prepare
    MOV PC, R0
    NOP
.else
    JMP R3
    NOP
.endif
boot_bdos_lr:
    .word 0
boot_bdos_slice:
    .word 0
boot_bdos_left:
    .word 0
boot_bdos_dst:
    .word 0
boot_bdos_link:
    .word 0

.org 0x40E7
.code
boot_shell_prepare:
    LDI bsb_lr
    MOV R2, R0
    STS LR, CS, R2
    ; Clear the pending native-shell load line length (DS:0xFA20).
    LDI 0x7D10
    MOV R0, R0 << 1
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    ; Name "shbin\0" in kernel DS:0.
    LDI 0x0
    MOV R2, R0
    LDI 's'
    ST R0, R2, 0
    LDI 'h'
    ST R0, R2, 1
    LDI 'b'
    ST R0, R2, 2
    LDI 'i'
    ST R0, R2, 3
    LDI 'n'
    ST R0, R2, 4
    LDI 0
    ST R0, R2, 5
    ; BDOS 2 lookup("shbin")
    LSI R1, 0
    LDI 2
    MOV R7, R0
    LSI R10, 0
    LDI bsb_look_ret
    MOV R11, R0
    LDI bdos_call
    MOV PC, R0
    NOP
bsb_look_ret:
    LSI R1, -1
    CMP R0, R1
    JZ bsb_fail
    NOP
    MOV R1, R0
    LDI 3
    MOV R7, R0
    LSI R10, 0
    LDI bsb_load_ret
    MOV R11, R0
    LDI bdos_call
    MOV PC, R0
    NOP
bsb_load_ret:
    ; The native shell is the boot environment now; start it after loading
    ; shbin. start-mode still selects the Forth startup profile inside FORTH.EXE.
    LDI 1
    LDI bsb_store
    MOV PC, R0
    NOP
bsb_fail:
    LDI 0
bsb_store:
    MOV R4, R0
    LDI boot_shell_flag
    MOV R2, R0
    STS R4, CS, R2
    LDI bsb_lr
    MOV R2, R0
    LDS LR, CS, R2
    JMP LR
    NOP

bsb_lr:
    .word 0
boot_shell_flag:
    .word 0

; BDOS call stub for the boot loader (entry CS=0x4000 offset 0, fn in R7).
.org 0x3FE2
.code
bdos_call:
    LDI 0x4000
    MOV R2, R0
    LSI R3, 0
    MOV R0, R7
    JML R2
    NOP
