; ============================================================
; bdos_block.asm - the BDOS chapter for CS=0x4000 (MEMFIXPLAN 2b + 2c)
;
; Assembled with segment-relative addresses: every .org value is an offset
; inside CS=0x4000, and the linker lays the chapter at 0x40000 + offset. The
; entry is at offset 0x0000; kernel callers set CS=0x4000 and PC=0x0000.
;
; The chapter owns the entry, jump table, all 27 base functions plus the
; D16NANO slice/SD/FAT additions (27..39), the SPI/slice
; helpers, the fcreate/fdelete/fsize slice, the flash drivers, the PS/2 host
; helpers and the bd_* cells. The kernel keeps flat copies of the gap handlers
; for the non-nano profile, where the restored flat table dispatches through
; them; under D16D the chapter table is the only dispatcher.
;
; Three 2b adjustments remain in the copied text, all forced by CS=0x4000:
;   - fd_pack writes the packed name to ES and mirrors it to CS;
;   - the page driver reads its source from ES;
;   - bdos_abort restores DS from bd_wr_ds.
; ============================================================

; ---- entry, jump table and fns 0..7 (copied from the kernel) -----------
.org 0x0000
; Function codes are unsigned, so a code at or above BDOS_FN_COUNT is
; unknown. The table holds in-segment offsets: BDOS runs with CS=BDOS_SEG, so
; the dispatcher reads the word with LDS R2, CS, R3 and JMPs to it.
.ifdef D16NANO
.equ BDOS_FN_COUNT, 42          ; 0..41: base, slice FS and SD/FAT
.else
.equ BDOS_FN_COUNT, 27          ; 0..26; 24..26 are the graphics register helpers
.endif
bdos_entry:
    MOV R2, R0                 ; park the function: LDI writes R0
    LDI BDOS_FN_COUNT
    MOV R3, R0
    CMP R2, R3
    JC bdos_jtab_ok
    NOP
    LDI bdos_unknown
    MOV PC, R0
    NOP
bdos_jtab_ok:
    MOV R3, PC
bdos_jtab_add:
    ADD R3, BDOS_JTABLE - bdos_jtab_add
    ADD R3, R2
    LDS R2, CS, R3
    JMP R2
    NOP
BDOS_JTABLE:
    .word bdos_version
    .word bdos_dir
    .word bdos_lookup
    .word bdos_load
    .word bdos_lookup
    .word bdos_fclose
    .word bdos_load
    .word bdos_fwrite
    .word bdos_falloc           ; 8: allocate/free a chain continuation
    .word bdos_fat_rename       ; 9: renamed from the retired PS/2 entry
    .word bdos_serial_read
    .word bdos_read_slice
    .word bdos_spi_ctrl
    .word bdos_spi_xfer
    .word bdos_palette
    .word bdos_i2s_write
    .word bdos_i2s_ctrl
    .word bdos_i2s_read
    .word bdos_sic_enable_write
    .word bdos_sic_enable_read
    .word bdos_sic_pending
    .word bdos_sample_write
    .word bdos_sample_read
    .word bdos_sample_copy
    .word bdos_gfx_read
    .word bdos_gfx_write
    .word bdos_gfx_copy
.ifdef D16NANO
    .word bdos_fcreate
    .word bdos_fdelete
    .word bdos_fsize
    .word bdos_sd_init
    .word bdos_sd_read
    .word bdos_sd_write
    .word bdos_fat_mount
    .word bdos_fat_open
    .word bdos_fat_read
    .word bdos_fat_write
    .word bdos_fat_close
    .word bdos_fat_delete
    .word bdos_fat_find
    .word bdos_media_check
    .word bdos_fat_dev
.endif


bdos_unknown:
    LSI R0, -1
    LSI R1, 1
    JML R10
    NOP

bdos_version:
    LDI 0x2122
    SL R0, 1
    MOV R1, R0
    LSI R0, 1
    JML R10
    NOP

; ---- Step 1 file helpers (slice-backed, read-first) --------------------
bdos_fclose:
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP



; ---- SPI byte helpers -------------------------------------------------
; ---- SPI byte helpers -------------------------------------------------
; spi_put: send R3, return through R9.
spi_put:
    LDI 0x84
    MOV R2, R0
    STS R3, DS, R2
    LDI 0x82
    MOV R2, R0
    LDI bd_poll
    LSI R5, -1
    STS R5, CS, R0
spi_put_w:
    LDS R5, DS, R2
    AND R5, R1
    JZ spi_put_ok
    NOP
    LDI bd_poll
    LDS R5, CS, R0
    SUB R5, 1
    STS R5, CS, R0
    JNZ spi_put_w
    NOP
    LDI bdos_abort            ; the flash never finished: give up cleanly
    MOV PC, R0
    NOP
spi_put_ok:
    MOV PC, R8
    NOP

; spi_get: receive into R3, return through R8.
spi_get:
    LSI R3, -1
    LDI 0x84
    MOV R2, R0
    STS R3, DS, R2
    LDI 0x82
    MOV R2, R0
    LDI bd_poll
    LSI R5, -1
    STS R5, CS, R0
spi_get_w:
    LDS R5, DS, R2
    AND R5, R1
    JZ spi_get_ok
    NOP
    LDI bd_poll
    LDS R5, CS, R0
    SUB R5, 1
    STS R5, CS, R0
    JNZ spi_get_w
    NOP
    LDI bdos_abort
    MOV PC, R0
    NOP
spi_get_ok:
    LDI 0x84
    MOV R2, R0
    LDS R3, DS, R2
    MOV PC, R8
    NOP


slice_read:
    ; the flash needs CS high between commands
    LDI 0x80
    MOV R2, R0
    LSI R3, 2
    STS R3, DS, R2
    LSI R3, 3
    LDI spi_put
    MOV R5, R0
    LDI sl_a
    MOV R8, R0
    JMP R5
    NOP
sl_a:
    MOV R3, R7
    SR R3, 1
    SR R3, 1
    SR R3, 1
    SR R3, 1
    LDI 0x0A
    ADD R3, R0
    LDI spi_put
    MOV R5, R0
    LDI sl_b
    MOV R8, R0
    JMP R5
    NOP
sl_b:
    MOV R3, R7
    LDI 0x0F
    MOV R2, R0
    AND R3, R2
    SL R3, 1
    SL R3, 1
    SL R3, 1
    SL R3, 1
    LDI spi_put
    MOV R5, R0
    LDI sl_c
    MOV R8, R0
    JMP R5
    NOP
sl_c:
    LSI R3, 0
    LDI spi_put
    MOV R5, R0
    LDI sl_d
    MOV R8, R0
    JMP R5
    NOP
sl_d:
    LSI R7, 0
    LDI 2048
    MOV R6, R0
sl_word:
    LDI spi_get
    MOV R5, R0
    LDI sl_b1
    MOV R8, R0
    JMP R5
    NOP
sl_b1:
    MOV R4, R3
    LDI spi_get
    MOV R5, R0
    LDI sl_b2
    MOV R8, R0
    JMP R5
    NOP
sl_b2:
    SL R3, 8
    OR R4, R3
    STS R4, ES, R7
    ADD R7, 1
    SUB R6, 1
    JNZ sl_word
    NOP
    LDI 0x80
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    MOV PC, R12
    NOP

; ---- function 1: read the directory into segment 0x8000 ---------------
; Returns R0 = 0, R1 = 0x8000. Entries start at offset 8, eight cells each.
bdos_dir:
    LDI dir_ret
    MOV R9, R0
    LDI dir_read
    MOV R5, R0
    JMP R5
    NOP
dir_ret:
    LDI 0x4000
    SL R0, 1
    MOV R1, R0
    LSI R0, 0
    JML R10
    NOP

dir_read:
    MVS R3, DS
    LDI bd_ds
    MOV R2, R0
    STS R3, CS, R2
    LSI R1, 1
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x86
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    LDI 0x80
    MOV R2, R0
    LSI R3, 2
    STS R3, DS, R2
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LSI R7, 0
    LDI slice_read
    MOV R5, R0
    LDI dr_back
    MOV R12, R0
    JMP R5
    NOP
dr_back:
    LDI 0x80
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    LDI bd_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3
    MOV PC, R9
    NOP

; ---- function 2: lookup a name ----------------------------------------
; R1 = pointer to a NUL-terminated name in the caller's DS.
; Returns R0 = first slice, or 0xFFFF with R1 = 2.
bdos_lookup:
    LDI bd_name
    MOV R2, R0
    STS R1, CS, R2
    LDI look_ret
    MOV R9, R0
    LDI dir_read
    MOV R5, R0
    JMP R5
    NOP
look_ret:
    LSI R1, 1
    LDI bd_name
    MOV R2, R0
    LDS R7, CS, R2
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LSI R3, 8
    LDI 255
    MOV R6, R0
look_entry:
    LDS R4, ES, R3
    LDI 0x00FF
    MOV R2, R0
    AND R4, R2
    LDI 0xFF
    MOV R1, R0
    MOV R2, R0
    CMP R4, R2
    JZ look_none
    NOP
    MOV R5, R3
    ADD R5, 2
    LSI R8, 0
look_char:
    MOV R2, R8
    SR R2, 1
    ADD R2, R5
    LDS R4, ES, R2
    MOV R2, R8
    LSI R0, 1
    AND R2, R0
    JZ look_even
    NOP
    SR R4, 8
look_even:
    LDI 0xFF
    MOV R1, R0
    MOV R2, R0
    AND R4, R2
    MOV R2, R7
    ADD R2, R8
    LDS R1, DS, R2
    CMP R4, R1
    JNZ look_next
    NOP
    LSI R0, 0
    CMP R1, R0
    JZ look_found
    NOP
    ADD R8, 1
    LSI R0, 12
    CMP R8, R0
    JNZ look_char
    NOP
look_found:
    MOV R2, R3
    ADD R2, 1
    LDS R0, ES, R2
    LSI R1, 0
    JML R10
    NOP
look_next:
    ADD R3, 8
    SUB R6, 1
    JNZ look_entry
    NOP
look_none:
    LSI R0, -1
    LSI R1, 2
    JML R10
    NOP

; ---- function 3: load a type-4 binary ---------------------------------
; R1 = first slice. Returns R0 = segment, R1 = entry; 0xFFFF/3 on error.
bdos_load:
    MOV R7, R1
    MVS R3, DS
    LDI bd_ds
    MOV R2, R0
    STS R3, CS, R2
    LSI R1, 1
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI 0x86
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    LDI 0x80
    MOV R2, R0
    LSI R3, 2
    STS R3, DS, R2
    LDI slice_read
    MOV R5, R0
    LDI ld_first
    MOV R12, R0
    JMP R5
    NOP
ld_first:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0
    LSI R2, 8
    LDS R4, DS, R2
    LDI 0x68B5
    SL R0, 1
    ADD R0, 1
    CMP R4, R0
    JNZ ld_bad
    NOP
    LSI R2, 10
    LDS R3, DS, R2
    LDI bd_entry
    MOV R7, R0
    STS R3, CS, R7
    LSI R2, 11
    LDS R3, DS, R2
    LDI bd_left
    MOV R7, R0
    STS R3, CS, R7
    LSI R2, 12
    LDS R3, DS, R2
    LDI bd_seg
    MOV R7, R0
    STS R3, CS, R7
    LSI R2, 1
    LDS R3, DS, R2
    LDI bd_link
    MOV R7, R0
    STS R3, CS, R7
    ; bd_off is a scratch cell: a second game loaded in the same boot must
    ; start at offset 0, not at the previous game's word count.
    LDI bd_off
    MOV R7, R0
    LSI R3, 0
    STS R3, CS, R7
    LSI R2, 13
    LDI 2035
    MOV R5, R0
    LDI ld_copy
    MOV PC, R0
    NOP

ld_copy:
    LDI bd_left
    MOV R7, R0
    LDS R6, CS, R7
    CMP R6, R5
    JC ld_take_left
    NOP
    LDI ld_count_done
    MOV PC, R0
    NOP
ld_take_left:
    MOV R5, R6
ld_count_done:
    MOV R6, R5
    LDI bd_seg
    MOV R7, R0
    LDS R7, CS, R7
    MVS ES, R7
    LDI bd_off
    MOV R7, R0
    LDS R3, CS, R7
ld_copy_word:
    LDS R4, DS, R2
    STS R4, ES, R3
    ADD R2, 1
    ADD R3, 1
    SUB R5, 1
    JNZ ld_copy_word
    NOP
    STS R3, CS, R7
    LDI bd_left
    MOV R7, R0
    LDS R5, CS, R7
    SUB R5, R6
    STS R5, CS, R7
    LSI R3, 0
    CMP R5, R3
    JZ ld_done
    NOP
    LDI bd_link
    MOV R7, R0
    LDS R3, CS, R7
    LSI R7, -1
    CMP R3, R7
    JZ ld_bad
    NOP
    MOV R7, R3
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI slice_read
    MOV R5, R0
    LDI ld_cont
    MOV R12, R0
    JMP R5
    NOP
ld_cont:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0
    LSI R2, 1
    LDS R3, DS, R2
    LDI bd_link
    MOV R7, R0
    STS R3, CS, R7
    LSI R2, 8
    LDI 2040
    MOV R5, R0
    LDI ld_copy
    MOV PC, R0
    NOP

ld_done:
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x80
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    LDI bd_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3
    LDI bd_entry
    MOV R2, R0
    LDS R1, CS, R2
    LDI bd_seg
    MOV R2, R0
    LDS R0, CS, R2
    JML R10
    NOP

ld_bad:
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x80
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2
    LDI bd_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3
    LSI R0, -1
    LSI R1, 3
    JML R10
    NOP

; A byte transfer that never completes aborts from inside the helper, so this
; path must not rely on the callers' return registers. DS is 0xF000 here and
; R10/R11 are still the caller's pair.
bdos_abort:
    LDI 0x80
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2            ; release the flash
    LDI bd_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3
    LSI R0, -1
    LSI R1, 4                 ; error: the flash did not answer
    JML R10
    NOP

; ---- BDOS state -------------------------------------------------------

.org 0x0200
bd_wr_n:
    .word 0
bd_wr_err:
    .word 0
bd_slice:
    .word 0
bd_wr_name:
    .word 0
bd_type:
    .word 0
bd_new:
    .word 0
bd_ent:
    .word 0
bd_tmp:
    .word 0
bd_tmp2:
    .word 0
bd_wr_ds:
    .word 0
bd_wr_es:
    .word 0
bd_wr_src:
    .word 0
bd_wr_left:
    .word 0
bd_wr_page:
    .word 0
bd_next:
    .word 0
; bd_free: the next continuation slot to try, counting down. 0 means "start
; again at 63"; ffree raises it so a freed slice is reused first.
; The BF pool is slices 0..63; slice 64 is the start of the IF volume.
; fwrite/fsize remain raw flash slice primitives over 0..223 for the slice
; tools; allocation (fcreate/falloc/ffree) never leaves 0..63.
bd_free:
    .word 0

; ---- fcreate / fdelete / fsize --------------
.ifdef D16NANO
.org 0x0210
.code
; fd_pack: pack the NUL-terminated name at bd_name into 6 cells at
; ES:R4, two characters per cell, zero padded. DS is the caller's DS.
; Returns through LR; clobbers R0 and R2..R9.
fd_pack:
        LDI bd_name
        MOV R2, R0
        LDS R6, CS, R2
        LSI R5, 0
        LSI R8, 0
fd_pack_loop:
        MOV R2, R5
        SL R2, 1
        ADD R2, R6
        LDS R7, DS, R2
        MOV R2, R8
        AND R2, R2
        JNZ fd_pack_z0
        NOP
        MOV R2, R7
        AND R2, R2
        JNZ fd_pack_h0
        NOP
        LSI R8, 1
fd_pack_z0:
        LSI R7, 0
fd_pack_h0:
        MOV R3, R5
        SL R3, 1
        ADD R3, R6
        ADD R3, 1
        LDS R2, DS, R3
        MOV R3, R8
        AND R3, R3
        JNZ fd_pack_z1
        NOP
        MOV R3, R2
        AND R3, R3
        JNZ fd_pack_h1
        NOP
        LSI R8, 1
fd_pack_z1:
        LSI R2, 0
fd_pack_h1:
        SL R2, 8
        OR R7, R2
        MOV R3, R5
        ADD R3, R4
        STS R7, ES, R3           ; the flash driver reads ES:bd_wr_src
        STS R7, CS, R3           ; mirror for the fcreate/fdelete compare
        ADD R5, 1
        LDI 6
        MOV R2, R0
        CMP R5, R2
        JNZ fd_pack_loop
        NOP
        JMP LR
        NOP

; fcreate: R1 = name, R4 = type. Returns R0 = new slice, or 0xFFFF/7.
bdos_fcreate:
        LDI bd_ent
        MOV R2, R0
        STS R12, CS, R2
        MVS R2, DS
        LDI bd_wr_ds
        MOV R3, R0
        STS R2, CS, R3
        MVS R2, ES
        LDI bd_wr_es
        MOV R3, R0
        STS R2, CS, R3
        LDI bd_name
        MOV R2, R0
        STS R1, CS, R2
        LDI bd_type
        MOV R2, R0
        STS R4, CS, R2
        ; Find a free slice in the 64-slot BF pool (1..63; slice 64 is the
        ; start of the IF volume). bdos_find_free returns it in R7, or 0.
        LDI bdos_find_free
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R7, R7
        JNZ fcr_ok
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 7
        MOV PC, R2
        NOP
fcr_ok:
        LDI bd_new
        MOV R2, R0
        STS R7, CS, R2
        LSI R2, 0
        MVS ES, R2
        LDI bd_name_scratch + 2
        MOV R4, R0
        LDI fd_pack
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI bd_type
        MOV R2, R0
        LDS R3, CS, R2
        LDI 0x1000
        MOV R4, R0
        LDI 0x4000
        OR R4, R0
        OR R3, R4
        LDI bd_name_scratch
        MOV R2, R0
        STS R3, ES, R2
        LDI bd_name_scratch + 1
        MOV R2, R0
        LSI R3, -1
        STS R3, ES, R2
        LDI bd_new
        MOV R2, R0
        LDS R7, CS, R2
        LDI bd_wr_src
        MOV R2, R0
        LDI bd_name_scratch
        MOV R3, R0
        STS R3, CS, R2
        LDI bd_wr_left
        MOV R2, R0
        LSI R3, 8
        STS R3, CS, R2
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI fcr_p1
        MOV R12, R0
        LDI fd_program
        MOV PC, R0
        NOP
fcr_p1:
        LDI 0x4000
        SL R0, 1
        MVS ES, R0
        LSI R7, 0
        LDI fcr_p2
        MOV R12, R0
        LDI slice_read
        MOV PC, R0
        NOP
fcr_p2:
        LSI R6, 8
        LDI 255
        MOV R5, R0
fcr_find:
        MOV R2, R6
        ADD R2, 1
        LDS R3, ES, R2
        LSI R4, -1
        CMP R3, R4
        JZ fcr_found
        NOP
        ADD R6, 8
        SUB R5, 1
        JNZ fcr_find
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 7
        MOV PC, R2
        NOP
fcr_found:
        LDI bd_type
        MOV R2, R0
        LDS R3, CS, R2
        STS R3, ES, R6
        LDI bd_new
        MOV R2, R0
        LDS R3, CS, R2
        MOV R2, R6
        ADD R2, 1
        STS R3, ES, R2
        LSI R5, 0
fcr_copy:
        LDI bd_name_scratch + 2
        MOV R2, R0
        ADD R2, R5
        LDS R3, CS, R2
        MOV R2, R6
        ADD R2, R5
        ADD R2, 2
        STS R3, ES, R2
        ADD R5, 1
        LDI 6
        MOV R2, R0
        CMP R5, R2
        JNZ fcr_copy
        NOP
        LSI R7, 0
        LDI bd_wr_src
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
        LDI bd_wr_left
        MOV R2, R0
        LDI 2048
        MOV R3, R0
        STS R3, CS, R2
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI fcr_p3
        MOV R12, R0
        LDI fd_program
        MOV PC, R0
        NOP
fcr_p3:
        LDI fw_restore
        MOV R2, R0
        LDI bd_new
        MOV R3, R0
        LDS R0, CS, R3
        LSI R1, 0
        MOV PC, R2
        NOP

; fdelete: R1 = name. Clears the directory entry; 0xFFFF/8 when absent.
bdos_fdelete:
        LDI bd_ent
        MOV R2, R0
        STS R12, CS, R2
        MVS R2, DS
        LDI bd_wr_ds
        MOV R3, R0
        STS R2, CS, R3
        MVS R2, ES
        LDI bd_wr_es
        MOV R3, R0
        STS R2, CS, R3
        LDI bd_name
        MOV R2, R0
        STS R1, CS, R2
        LSI R2, 0
        MVS ES, R2
        LDI bd_name_scratch
        MOV R4, R0
        LDI fd_pack
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI 0x4000
        SL R0, 1
        MVS ES, R0
        LSI R7, 0
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI fdl_p1
        MOV R12, R0
        LDI slice_read
        MOV PC, R0
        NOP
fdl_p1:
        LSI R6, 8
        LDI 255
        MOV R5, R0
fdl_entry:
        MOV R2, R6
        ADD R2, 1
        LDS R3, ES, R2
        LSI R4, -1
        CMP R3, R4
        JZ fdl_next
        NOP
        LSI R7, 0
fdl_cmp:
        LDI bd_name_scratch
        MOV R2, R0
        ADD R2, R7
        LDS R4, CS, R2
        MOV R2, R6
        ADD R2, R7
        ADD R2, 2
        LDS R3, ES, R2
        CMP R4, R3
        JNZ fdl_next
        NOP
        ADD R7, 1
        LDI 6
        MOV R2, R0
        CMP R7, R2
        JNZ fdl_cmp
        NOP
        MOV R2, R6
        ADD R2, 1
        LDS R3, ES, R2          ; first slice of the matching entry
        LDI bd_new
        MOV R2, R0
        STS R3, CS, R2
        LSI R7, 0
fdl_clear:
        MOV R2, R6
        ADD R2, R7
        LSI R3, -1
        STS R3, ES, R2
        ADD R7, 1
        LDI 8
        MOV R2, R0
        CMP R7, R2
        JNZ fdl_clear
        NOP
        LSI R7, 0
        LDI bd_wr_src
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
        LDI bd_wr_left
        MOV R2, R0
        LDI 2048
        MOV R3, R0
        STS R3, CS, R2
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI fdl_p2
        MOV R12, R0
        LDI fd_program
        MOV PC, R0
        NOP
fdl_p2:
        ; The directory entry is gone: release the slice chain as well.
        LDI bdos_free_chain
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, 0
        LSI R1, 0
        MOV PC, R2
        NOP
fdl_next:
        ADD R6, 8
        SUB R5, 1
        JNZ fdl_entry
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 8
        MOV PC, R2
        NOP

; fsize: R1 = slice. R0 = text length, binary word count, or 2040.
bdos_fsize:
        LDI bd_ent
        MOV R2, R0
        STS R12, CS, R2
        MVS R2, DS
        LDI bd_wr_ds
        MOV R3, R0
        STS R2, CS, R3
        MVS R2, ES
        LDI bd_wr_es
        MOV R3, R0
        STS R2, CS, R3
        LDI 224
        MOV R2, R0
        CMP R1, R2
        JC fsz_ok
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 6
        MOV PC, R2
        NOP
fsz_ok:
        MOV R7, R1
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI 0x4000
        SL R0, 1
        MVS ES, R0
        LDI fsz_p1
        MOV R12, R0
        LDI slice_read
        MOV PC, R0
        NOP
fsz_p1:
        LSI R2, 0
        LDS R3, ES, R2
        LDI 0x007F
        MOV R2, R0
        AND R3, R2
        LDI 4
        MOV R2, R0
        CMP R3, R2
        JZ fsz_bin
        NOP
        LDI 3
        MOV R2, R0
        CMP R3, R2
        JZ fsz_text
        NOP
        LDI fw_restore
        MOV R2, R0
        LDI 2040
        LSI R1, 0
        MOV PC, R2
        NOP
fsz_bin:
        LSI R2, 11
        LDS R3, ES, R2
        LDI fw_restore
        MOV R2, R0
        MOV R0, R3
        LSI R1, 0
        MOV PC, R2
        NOP
fsz_text:
        LDI 2040
        MOV R4, R0
fsz_scan:
        LSI R2, 0
        CMP R4, R2
        JZ fsz_scan_done
        NOP
        MOV R2, R4
        ADD R2, 7
        LDS R3, ES, R2
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JNZ fsz_scan_done
        NOP
        SUB R4, 1
        LDI fsz_scan
        MOV PC, R0
        NOP
fsz_scan_done:
        LDI fw_restore
        MOV R2, R0
        MOV R0, R4
        LSI R1, 0
        MOV PC, R2
        NOP
.endif

.code
; The second block of kernel code. It used to start at 0x0400, which left only
; ten words of headroom after the 0x0100 section — and a routine that grew the
; interpreter by twenty words silently overran it: .org rewinds the address
; counter, so everything past the boundary was overwritten by the code emitted
; below (the REPL hung, with no assembler error). The block that caused it (the
; serial line loader) is gone, and with it the pressure — but 0x0500 keeps real
; headroom rather than the seven words that are left at 0x0400 today. The data
; section sits at 0x3000, the threading engine at 0x2000.

; ============================================================
; BDOS 7: config-flash write driver (erase and page program)
; ============================================================

; ---- fwrite segment restore helper (copied) ----------------------------
.org 0x03B8
.code
fw_restore:
        MOV R2, R0
        LDI bd_tmp2
        MOV R3, R0
        STS R2, CS, R3
        MOV R2, R1
        LDI bd_wr_name
        MOV R3, R0
        STS R2, CS, R3
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LDI 0x80
        MOV R3, R0
        LSI R4, 0
        STS R4, DS, R3
        LDI bd_wr_es
        MOV R3, R0
        LDS R4, CS, R3
        MVS ES, R4
        LDI bd_wr_ds
        MOV R3, R0
        LDS R4, CS, R3
        MVS DS, R4
        LDI bd_wr_name
        MOV R2, R0
        LDS R1, CS, R2
        LDI bd_ent
        MOV R2, R0
        LDS R12, CS, R2
        LDI bd_tmp2
        MOV R2, R0
        LDS R0, CS, R2
        JML R10
        NOP


; ---- config-flash erase/program driver (copied) ------------------------
.org 0x03DC
.code
fd_wren:
        LDI 0x80
        MOV R2, R0
        LSI R3, 2
        STS R3, DS, R2
        LSI R3, 6
        LDI spi_put
        MOV R5, R0
        LDI fd_wren_ok
        MOV R8, R0
        JMP R5
        NOP
fd_wren_ok:
        LDI 0x80
        MOV R2, R0
        LSI R3, 0
        STS R3, DS, R2
        MOV PC, R9
        NOP

fd_wait:
        LSI R0, -1
        MOV R6, R0
fd_wait_again:
        LDI 0x80
        MOV R2, R0
        LSI R3, 2
        STS R3, DS, R2
        LSI R3, 5
        LDI spi_put
        MOV R5, R0
        LDI fd_wait_cmd
        MOV R8, R0
        JMP R5
        NOP
fd_wait_cmd:
        LDI spi_get
        MOV R5, R0
        LDI fd_wait_got
        MOV R8, R0
        JMP R5
        NOP
fd_wait_got:
        LDI 0x80
        MOV R2, R0
        LSI R4, 0
        STS R4, DS, R2
        LSI R2, 1
        AND R3, R2
        JZ fd_wait_ok
        NOP
        SUB R6, 1
        JNZ fd_wait_again
        NOP
        LDI bd_wr_err
        MOV R2, R0
        LSI R3, 1
        STS R3, CS, R2
fd_wait_ok:
        MOV PC, R9
        NOP

fd_cmd:
        LDI 0x80
        MOV R2, R0
        LSI R4, 2
        STS R4, DS, R2
        LDI spi_put
        MOV R5, R0
        LDI fd_cmd_b2
        MOV R8, R0
        JMP R5
        NOP
fd_cmd_b2:
        MOV R3, R7
        SR R3, 1
        SR R3, 1
        SR R3, 1
        SR R3, 1
        LDI 0x0A
        ADD R3, R0
        LDI spi_put
        MOV R5, R0
        LDI fd_cmd_b1
        MOV R8, R0
        JMP R5
        NOP
fd_cmd_b1:
        MOV R3, R7
        LDI 0x0F
        MOV R2, R0
        AND R3, R2
        SL R3, 1
        SL R3, 1
        SL R3, 1
        SL R3, 1
        OR R3, R6
        LDI spi_put
        MOV R5, R0
        LDI fd_cmd_b0
        MOV R8, R0
        JMP R5
        NOP
fd_cmd_b0:
        LSI R3, 0
        LDI spi_put
        MOV R5, R0
        LDI fd_cmd_done
        MOV R8, R0
        JMP R5
        NOP
fd_cmd_done:
        MOV PC, R9
        NOP

fd_program:
        LDI 0x86
        MOV R2, R0
        LSI R3, 0
        STS R3, DS, R2
        LDI bd_wr_page
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
        LDI fd_pg_e1
        MOV R9, R0
        LDI fd_wren
        MOV PC, R0
        NOP
fd_pg_e1:
        LSI R6, 0
        LDI 0x20
        MOV R3, R0
        LDI fd_pg_e2
        MOV R9, R0
        LDI fd_cmd
        MOV PC, R0
        NOP
fd_pg_e2:
        LDI 0x80
        MOV R2, R0
        LSI R3, 0
        STS R3, DS, R2
        LDI fd_pg_part2
        MOV PC, R0
        NOP


; ---- config-flash page driver, part 2 (copied) -------------------------
.org 0x045E
.code
fd_pg_part2:
        LDI fd_pg_e3
        MOV R9, R0
        LDI fd_wait
        MOV PC, R0
        NOP
fd_pg_e3:
        LDI bd_wr_err
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
fd_pg_page:
        LDI bd_wr_left
        MOV R2, R0
        LDS R3, CS, R2
        LSI R4, 0
        CMP R3, R4
        JNZ fd_pg_go
        NOP
        LDI fd_pg_done
        MOV PC, R0
        NOP
fd_pg_go:
        MOV R4, R3
        LDI 128
        MOV R2, R0
        CMP R4, R2
        JC fd_pg_n_done
        NOP
        MOV R4, R2
fd_pg_n_done:
        LDI bd_wr_n
        MOV R2, R0
        STS R4, CS, R2
        LDI fd_pg_p1
        MOV R9, R0
        LDI fd_wren
        MOV PC, R0
        NOP
fd_pg_p1:
        LDI bd_wr_page
        MOV R2, R0
        LDS R6, CS, R2
        LSI R3, 2
        LDI fd_pg_p2
        MOV R9, R0
        LDI fd_cmd
        MOV PC, R0
        NOP
fd_pg_p2:
        LDI bd_wr_src
        MOV R2, R0
        LDS R6, CS, R2
        LDI bd_wr_n
        MOV R2, R0
        LDS R9, CS, R2
fd_pg_cell:
        LDS R4, ES, R6
        MOV R3, R4
        LDI 0x00FF
        MOV R2, R0
        AND R3, R2
        LDI spi_put
        MOV R5, R0
        LDI fd_pg_hi
        MOV R8, R0
        JMP R5
        NOP
fd_pg_hi:
        MOV R3, R4
        SR R3, 8
        LDI spi_put
        MOV R5, R0
        LDI fd_pg_next
        MOV R8, R0
        JMP R5
        NOP
fd_pg_next:
        ADD R6, 1
        SUB R9, 1
        JNZ fd_pg_cell
        NOP
        LDI 0x80
        MOV R2, R0
        LSI R3, 0
        STS R3, DS, R2
        LDI bd_wr_src
        MOV R2, R0
        STS R6, CS, R2
        LDI bd_wr_left
        MOV R2, R0
        LDS R3, CS, R2
        LDI bd_wr_n
        MOV R5, R0
        LDS R4, CS, R5
        SUB R3, R4
        STS R3, CS, R2
        LDI bd_wr_page
        MOV R2, R0
        LDS R3, CS, R2
        ADD R3, 1
        STS R3, CS, R2
        LDI fd_pg_p3
        MOV R9, R0
        LDI fd_wait
        MOV PC, R0
        NOP
fd_pg_p3:
        LDI fd_pg_page
        MOV PC, R0
        NOP
fd_pg_done:
        MOV PC, R12
        NOP


; ============================================================
; BDOS 7 (fwrite): program one slice from the caller buffer
; ============================================================



; ---- BF slice allocators (copied) ---------------------------------
; bdos_find_free: scan the 64-slot BF pool downward for a slice whose
; header word 0 is erased (0xFFFF). Returns the slice in R7, or 0 when the
; pool is full. Restores DS from the caller's saved bd_wr_ds.
.org 0x07B5
.code
bdos_find_free:
        LDI 63
        MOV R3, R0
        LDI bd_next
        MOV R2, R0
        STS R3, CS, R2
find_free_loop:
        LDI bd_next
        MOV R2, R0
        LDS R7, CS, R2
        AND R7, R7
        JZ find_free_none
        NOP
        LDI bd_new
        MOV R2, R0
        STS R7, CS, R2
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LDI 0x4000
        SL R0, 1
        MVS ES, R0
        LSI R1, 1
        LDI find_free_ret
        MOV R12, R0
        LDI slice_read
        MOV R5, R0
        JMP R5
        NOP
find_free_ret:
        LSI R2, 0
        LDS R3, ES, R2
        LSI R4, -1
        CMP R3, R4
        JZ find_free_found
        NOP
        LDI bd_next
        MOV R2, R0
        LDS R3, CS, R2
        SUB R3, 1
        STS R3, CS, R2
        LDI find_free_loop
        MOV PC, R0
        NOP
find_free_found:
        LDI bd_next
        MOV R2, R0
        LDS R7, CS, R2
        MOV R3, R7
        SUB R3, 1
        STS R3, CS, R2
        LDI bd_wr_ds
        MOV R2, R0
        LDS R3, CS, R2
        MVS DS, R3
        JMP LR
        NOP
find_free_none:
        LDI bd_next
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
        LDI 0
        MOV R7, R0
        LDI bd_wr_ds
        MOV R2, R0
        LDS R3, CS, R2
        MVS DS, R3
        JMP LR
        NOP

; bdos_free_chain: erase the first slice and its continuation chain.
; The first slice comes in bd_new; write-protected slices are left alone.
; Each slice's header word 0 is cleared by erasing the sector and writing
; the first 8 header cells, so the slot is free for bdos_find_free.
bdos_free_chain:
free_chain_loop:
        LDI bd_new
        MOV R2, R0
        LDS R7, CS, R2
        LDI 64
        MOV R4, R0
        CMP R7, R4
        JNC free_chain_done
        NOP
        AND R7, R7
        JZ free_chain_done
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LDI 0x4000
        SL R0, 1
        MVS ES, R0
        LSI R1, 1
        LDI free_chain_read
        MOV R12, R0
        LDI slice_read
        MOV R5, R0
        JMP R5
        NOP
free_chain_read:
        LSI R2, 0
        LDS R3, ES, R2
        LSI R4, -1
        CMP R3, R4
        JZ free_chain_done
        NOP
        LDI 1
        SL R0, 15
        MOV R4, R0
        AND R3, R4
        JNZ free_chain_done
        NOP
        LSI R2, 1
        LDS R3, ES, R2
        LDI bd_tmp
        MOV R2, R0
        STS R3, CS, R2
        LSI R2, 0
        LSI R3, -1
        STS R3, ES, R2
        LDI bd_wr_src
        MOV R2, R0
        LSI R3, 0
        STS R3, CS, R2
        LDI bd_wr_left
        MOV R2, R0
        LSI R3, 8
        STS R3, CS, R2
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI free_chain_prog
        MOV R12, R0
        LDI bd_new
        MOV R2, R0
        LDS R7, CS, R2
        LDI fd_program
        MOV PC, R0
        NOP
free_chain_prog:
        LDI bd_tmp
        MOV R2, R0
        LDS R3, CS, R2
        LDI bd_new
        MOV R2, R0
        STS R3, CS, R2
        LDI free_chain_loop
        MOV PC, R0
        NOP
free_chain_done:
        JMP LR
        NOP

; ---- bdos_serial_read (copied) ---------------------------------
.org 0x054C
.code
bdos_serial_read:
    ; ( addr pairs -- n )  read `pairs` UART bytes-pairs, packing two bytes
    ; into one cell: low byte first.  One PSRAM store per pair instead of per
    ; byte: on the board every store is a serial PSRAM transaction and one per
    ; byte was slower than 115200, so the 16-deep RX FIFO overran.
    ; BDOS function 10: R1 = addr, R4 = pairs; BDOS has no stack. The return
    ; pair is parked in the 0x44E0 cells: the loop below uses R10 for the
    ; first byte, and R8 cannot be used under ER=8.
    LDI sread_ret_cs
    STS R10, CS, R0
    ADD R0, 1
    STS R11, CS, R0
    MOV R2, R1               ; addr
    MOV R1, R4               ; pairs
    LSI R3, 0                ; pairs stored
    LDI 0x0FFF
    INV R0
    MVS ES, R0               ; ES = 0xF000
    LDI 0x40
    MOV R4, R0               ; UART status
    LDI 0x42
    MOV R9, R0               ; UART data
    LSI R0, 1                ; bit 0 mask
sread_loop:
    AND R1, R1
    JZ sread_done
    NOP
sread_wa:
    LDS R7, ES, R4           ; status
    AND R7, R0
    JNZ sread_ga
    NOP
    LDI 0x60                 ; idle: a PS/2 key aborts
    MOV R12, R0
    LDS R7, ES, R12
    LSI R0, 1
    AND R7, R0
    JNZ sread_done
    NOP
    CLRZ
    JNZ sread_wa
    NOP
sread_ga:
    LDS R10, ES, R9          ; first byte
sread_wb:
    LDS R7, ES, R4           ; wait for the second byte
    AND R7, R0
    JNZ sread_gb
    NOP
    CLRZ
    JNZ sread_wb
    NOP
sread_gb:
    LDS R7, ES, R9           ; second byte
    SL R7, 8
    OR R7, R10
    ST R7, R2, 0             ; one store per pair
    ADD R2, 1
    ADD R3, 1
    SUB R1, 1
    JNZ sread_loop
    NOP
sread_done:
    LDI sread_ret_cs
    LDS R10, CS, R0
    ADD R0, 1
    LDS R11, CS, R0
    MOV R0, R3               ; count
    LSI R1, 0
    JML R10
    NOP


; ---- bdos_read_slice (copied) ---------------------------------
.org 0x0588
.code
bdos_read_slice:
    MVS R3, DS
    LDI bd_src_ds
    MOV R2, R0
    STS R3, CS, R2
    MVS R3, ES
    LDI bd_src_es
    MOV R2, R0
    STS R3, CS, R2
    LDI bd_src_dest
    MOV R2, R0
    STS R4, CS, R2
    MOV R7, R1               ; slice_read takes the slice in R7
    LSI R1, 1                ; direct SPI busy mask
    LDI 0x0FFF
    INV R0
    MVS DS, R0               ; SPI registers
    LDI 0x86
    MOV R2, R0
    LSI R3, 0
    STS R3, DS, R2           ; SPDIV = 0, like dir_read and bdos_load
    LDI 0x4000
    SL R0, 1
    MVS ES, R0               ; 0x8000: the BDOS slice buffer
    LDI slice_read
    MOV R5, R0
    LDI brs_back
    MOV R12, R0
    JMP R5
    NOP
brs_back:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0               ; source segment
    LDI bd_src_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS ES, R3               ; caller's DS
    LDI bd_src_dest
    MOV R2, R0
    LDS R3, CS, R2           ; caller's destination
    LSI R2, 0
    LDI 2048
    MOV R5, R0
brs_copy:
    LDS R4, DS, R2
    STS R4, ES, R3
    ADD R2, 1
    ADD R3, 1
    SUB R5, 1
    JNZ brs_copy
    NOP
    LDI bd_src_es
    MOV R2, R0
    LDS R3, CS, R2
    MVS ES, R3               ; BDOS preserves ES, and the caller may be the SPI
                             ; console holding 0xF000 there
    LDI bd_src_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3               ; back to the caller's data segment
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP

; ============================================================
; SPI Forth wrappers and BDOS functions 12/13
;
; essentials no longer touches 0xF0080..0xF0086. The CS/divider word and one
; byte transfer go through BDOS, which uses the non-blocking BIOS f20..f22
; primitives and keeps the Forth-side API unchanged.
; ============================================================

; ---- bdos_spi_ctrl (copied) ---------------------------------
.org 0x05C7
.code
bdos_spi_ctrl:
    ; 12: R1 = control, R4 = divider. BIOS f20 writes both registers.
    MOV R2, R4
    LDI 20
    SWI
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP


; ---- bdos_spi_xfer (copied) ---------------------------------
.org 0x05CF
.code
bdos_spi_xfer:
    ; 13: R1 = byte; returns R0 = received byte. Busy-waits through f22.
    MOV R7, R1
    LDI 21
    SWI
    LDI bd_poll
    LSI R5, -1
    STS R5, CS, R0
sxi_wait:
    LDI 22
    SWI
    SMV R0, AR0
    AND R0, R0
    JNZ sxi_done
    NOP
    LDI bd_poll
    MOV R2, R0
    LDS R5, CS, R2
    SUB R5, 1
    STS R5, CS, R2
    JNZ sxi_wait
    NOP
    LSI R0, 0
    LSI R1, 4
    JML R10
    NOP
sxi_done:
    ; The ready poll already read SPI_DATA into the handler's R1; reading it
    ; again would advance the flash's response stream.
    SMV R0, AR1
    LSI R1, 0
    JML R10
    NOP

; ============================================================
; BDOS 14..23: palette, I2S, SIC and the sound window
; ============================================================

; ============================================================
; BDOS 7: config-flash write driver, part 2
; ============================================================

; ---- bdos_fwrite (copied) ---------------------------------
.org 0x05EB
.code
bdos_fwrite:
        LDI bd_ent
        MOV R2, R0
        STS R12, CS, R2
        MVS R2, DS
        LDI bd_wr_ds
        MOV R3, R0
        STS R2, CS, R3
        MVS R2, ES
        LDI bd_wr_es
        MOV R3, R0
        STS R2, CS, R3
        LDI bd_slice
        MOV R2, R0
        STS R1, CS, R2
        LDI bd_wr_src
        MOV R2, R0
        STS R4, CS, R2
        LDI 224
        MOV R2, R0
        CMP R1, R2
        JC fw_slice_ok
        NOP
fw_err5:
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 5
        MOV PC, R2
        NOP
fw_slice_ok:
        LDI bd_wr_ds
        MOV R2, R0
        LDS R2, CS, R2
        MVS ES, R2
        LDI bd_count
        MOV R2, R0
        LDS R3, DS, R2
        LSI R4, 0
        CMP R3, R4
        JNZ fw_count_ok
        NOP
        LDI 2048
        MOV R3, R0
fw_count_ok:
        LDI 2049
        MOV R2, R0
        CMP R3, R2
        JC fw_count_ok2
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 6
        MOV PC, R2
        NOP
fw_count_ok2:
        LDI fw_part2
        MOV PC, R0
        NOP


; ---- palette/I2S/SIC/sample (copied) ---------------------------------
.org 0x0625
.code
bdos_palette:
    ; 14: R1 = bank * 8 + pair, R4 = background | ink << 8.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R2, R1
    SR R1, 3                 ; bank
    LDI 7
    MOV R3, R0
    AND R2, R3               ; pair
    SL R1, 4                 ; bank * 16
    SL R2, 1                 ; pair * 2
    ADD R1, R2
    LDI 0x6080
    MOV R2, R0
    ADD R1, R2
    MOV R3, R4
    LDI 0x00FF
    MOV R5, R0
    AND R3, R5               ; background
    STS R3, ES, R1
    SR R4, 8                 ; ink
    ADD R1, 1
    STS R4, ES, R1
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
.ifdef D16D
bdos_i2s_write:
    ; 15: R1 = sample. Delegate to BIOS f14 operation 0.
    MOV R2, R1
    LSI R1, 0
    LSI R0, 14
    SWI
    SMV R0, AR0
    LSI R1, 0
    JML R10
    NOP
bdos_i2s_ctrl:
    ; 16: R1 = control. Delegate to BIOS f14 operation 1.
    MOV R2, R1
    LSI R1, 1
    LSI R0, 14
    SWI
    SMV R0, AR0
    LSI R1, 0
    JML R10
    NOP
bdos_i2s_read:
    ; 17: R0 = status, R1 = level. Delegate to BIOS f14 operation 4.
    LSI R1, 4
    LSI R0, 14
    SWI
    SMV R0, AR0
    SMV R1, AR1
    JML R10
    NOP
bdos_sic_enable_write:
    ; 18: R1 = mask. Delegate to BIOS f15 operation 1.
    MOV R2, R1
    LSI R1, 1
    LSI R0, 15
    SWI
    SMV R0, AR0
    LSI R1, 0
    JML R10
    NOP
bdos_sic_enable_read:
    ; 19: R0 = mask. Delegate to BIOS f15 operation 2.
    LSI R1, 2
    LSI R0, 15
    SWI
    SMV R0, AR0
    LSI R1, 0
    JML R10
    NOP
bdos_sic_pending:
    ; 20: R1 = mask. Delegate to BIOS f15 operation 0 (W1C).
    MOV R2, R1
    LSI R1, 0
    LSI R0, 15
    SWI
    SMV R0, AR0
    LSI R1, 0
    JML R10
    NOP
.else
bdos_i2s_write:
    ; 15: R1 = sample.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A0
    MOV R2, R0
    STS R1, ES, R2
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_i2s_ctrl:
    ; 16: R1 = control.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A2
    MOV R2, R0
    STS R1, ES, R2
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_i2s_read:
    ; 17: R0 = status, R1 = level.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00A4
    MOV R2, R0
    LDS R1, ES, R2
    MOV R3, R1
    LDI 0x00A0
    MOV R2, R0
    LDS R1, ES, R2
    MOV R0, R3
    JML R10
    NOP
bdos_sic_enable_write:
    ; 18: R1 = mask.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00B2
    MOV R2, R0
    STS R1, ES, R2
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_sic_enable_read:
    ; 19: R0 = mask.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00B2
    MOV R2, R0
    LDS R0, ES, R2
    JML R10
    NOP
bdos_sic_pending:
    ; 20: R1 = mask.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x00B0
    MOV R2, R0
    STS R1, ES, R2
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
.endif
bdos_sample_write:
    ; 21: R1 = offset, R4 = value.
    LDI 0x1FFF
    INV R0
    MVS ES, R0
    STS R4, ES, R1
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_sample_read:
    ; 22: R1 = offset -> R0 = value.
    LDI 0x1FFF
    INV R0
    MVS ES, R0
    LDS R0, ES, R1
    MOV R3, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R0, R3
    JML R10
    NOP
bdos_sample_copy:
    ; 23: R1 = source in DS, R4 = destination offset; bd_count cells.
    LDI 0x1FFF
    INV R0
    MVS ES, R0
    LDI bd_count
    MOV R2, R0
    LD R3, R2, 0
    LDI 0
    CMP R3, R0
    JZ bdos_sample_copy_done
    NOP
bdos_sample_copy_loop:
    LDS R5, DS, R1
    STS R5, ES, R4
    ADD R1, 1
    ADD R4, 1
    SUB R3, 1
    JNZ bdos_sample_copy_loop
    NOP
bdos_sample_copy_done:
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP

; ============================================================
; BDOS 24..26: the remaining graphics registers
; ============================================================

; ============================================================
; Forth entry for BDOS 7 (fwrite)
; ============================================================

; ---- gfx 24..26 (copied) ---------------------------------
.org 0x06AE
.code
bdos_gfx_read:
    ; 24: R1 = offset inside 0xF000 -> R0 = value.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDS R0, ES, R1
    JML R10
    NOP
bdos_gfx_write:
    ; 25: R1 = offset, R4 = value.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    STS R4, ES, R1
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_gfx_copy:
    ; 26: R1 = source in DS, R4 = offset, bd_count cells.
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI bd_count
    MOV R2, R0
    LD R3, R2, 0
    LDI 0
    CMP R3, R0
    JZ bdos_gfx_copy_done
    NOP
bdos_gfx_copy_loop:
    LDS R5, DS, R1
    STS R5, ES, R4
    ADD R1, 1
    ADD R4, 1
    SUB R3, 1
    JNZ bdos_gfx_copy_loop
    NOP
bdos_gfx_copy_done:
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP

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
; Common BIOS state (LAYERPLAN 1.4). 0x5790 is inside every CONSOLE_UART
; BIOS block: 0x4A00 for D16NANO/D16D, 0x5600 for the D16MINI UART build.

; ---- cells used by the copied gap handlers -----------------------------
.org 0x06D2
bd_src_ds:
    .word 0
bd_src_dest:
    .word 0
bd_src_es:
    .word 0
; bd_count is DS-relative and shared with the kernel (function 7 writes it
; through the caller's DS before the far call). Keep the kernel's offset; a
; chapter-local copy would be read from the wrong segment.
.equ bd_count, 0x2FB8

; ---- fwrite flash programming step (copied) ----------------------------
.org 0x06D8
.code
fw_part2:
        LDI bd_wr_left
        MOV R2, R0
        STS R3, CS, R2
        LDI bd_tmp
        MOV R2, R0
        STS R3, CS, R2
        LDI bd_wr_src
        MOV R2, R0
        LDS R4, CS, R2
        LDS R3, ES, R4
        LDI 1
        SL R0, 15
        AND R3, R0
        JZ fw_unprot
        NOP
        LDI fw_err5
        MOV PC, R0
        NOP
fw_unprot:
        LDI 0x0FFF
        MOV R2, R0
        INV R2
        MVS DS, R2
        LSI R1, 1
        LDI fd_fw_ret

        MOV R12, R0
        LDI bd_slice
        MOV R2, R0
        LDS R7, CS, R2
        LDI fd_program
        MOV PC, R0
        NOP
fd_fw_ret:
        LDI bd_wr_err
        MOV R2, R0
        LDS R3, CS, R2
        LSI R4, 0
        CMP R3, R4
        JZ fw_ok
        NOP
        LDI fw_restore
        MOV R2, R0
        LSI R0, -1
        LSI R1, 4
        MOV PC, R2
        NOP
fw_ok:
        LDI fw_restore
        MOV R2, R0
        LDI bd_tmp
        MOV R3, R0
        LDS R0, CS, R3
        LSI R1, 0
        MOV PC, R2
        NOP


.endif

; ---- scratch cells the copied handlers addressed numerically -----------
; The old flat block left these words unwritten and reached them by absolute
; address. Dense layout gives them names.
.org 0x070F
bd_name_scratch:
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
sread_ret_cs:
    .word 0
sread_ret_pc:
    .word 0


; ============================================================
; SD block layer and FAT32 core (D16NANO only)
;
; Everything below runs with DS = 0x1000 and ES = 0xF000 (the SPI
; registers).  The reserved 0x0000..0x1FFF window holds sector
; buffers and an internal return stack:
;   0x0000  buffer A, 512 cells (one byte per cell)
;   0x0200  buffer B, 512 cells
;   0x0400  buffer C, 512 cells
;   0x0800  internal return stack (grows up)
;
; A sector is one byte per 16-bit cell, the same convention `block`,
; `sd-read` and Forth c@/c! use, so FAT byte offsets are cell offsets.
;
; BDOS enters with R0 = function, R1/R4 arguments and R10:R11 the
; return CS:PC.  fat_enter saves those plus the caller's DS/ES and
; fat_done restores them.
;
; Internal call:  LDI target / MOV R5,R0 / LINK / JMP R5 / NOP.
; Every routine that calls another pushes LR on the internal stack at
; entry and leaves through fat_pop (pop into R12, JMP R12).  Leaf
; routines return with JMP LR.  BIOS SWI calls clobber LR, so the
; internal stack is the only safe return path for nested calls.
; ============================================================

.equ FAT_BUF_A, 0x0000
.equ FAT_BUF_B, 0x0200
.equ FAT_BUF_C, 0x0400
.equ FAT_STACK_BASE, 0x0800

; ---- state -------------------------------------------------
.org 0x0720
f_ret_cs:
    .word 0
f_ret_pc:
    .word 0
f_caller_ds:
    .word 0
f_caller_es:
    .word 0
f_sp:
    .word 0
f_hc:
    .word 0
f_lba_lo:
    .word 0
f_lba_hi:
    .word 0
f_arg_lo:
    .word 0
f_arg_hi:
    .word 0
f_cmd:
    .word 0
f_crc:
    .word 0
f_r1:
    .word 0
f_io_off:
    .word 0
f_poll:
    .word 0
f_mounted:
    .word 0
f_dev:
    .word 0
bd_flash_base:
    .word 0x0A
f_bits:
    .word 32
f_spc:
    .word 0
f_spc_shift:
    .word 0
f_numfats:
    .word 0
f_reserved:
    .word 0
f_fatsz_lo:
    .word 0
f_fatsz_hi:
    .word 0
f_fatlba_lo:
    .word 0
f_fatlba_hi:
    .word 0
f_data_lba_lo:
    .word 0
f_data_lba_hi:
    .word 0
f_part_lo:
    .word 0
f_part_hi:
    .word 0
f_volser_lo:
    .word 0
f_volser_hi:
    .word 0
f_last_check:
    .word 0
f_root_lo:
    .word 0
f_root_hi:
    .word 0
f_root_lba_lo:
    .word 0
f_root_lba_hi:
    .word 0
f_root_secs:
    .word 0
f_if_block:
    .word 0xffff
f_if_dirty:
    .word 0
f_if_valid:
    .word 0
f_if_ret_cs:
    .word 0
f_if_ret_pc:
    .word 0
f_if_next:
    .word 0
f_mark_idx:
    .word 0
f_totsec_lo:
    .word 0
f_totsec_hi:
    .word 0
f_fsinfo_lo:
    .word 0
f_fsinfo_hi:
    .word 0
f_fsinfo_off:
    .word 0
f_fsinfo_valid:
    .word 0
f_free_lo:
    .word 0
f_free_hi:
    .word 0
f_maxclus_lo:
    .word 0
f_maxclus_hi:
    .word 0
f_alloc_hint_lo:
    .word 0
f_alloc_hint_hi:
    .word 0
f_a_lo:
    .word 0
f_a_hi:
    .word 0
f_b_lo:
    .word 0
f_b_hi:
    .word 0
f_c_lo:
    .word 0
f_c_hi:
    .word 0
f_d_lo:
    .word 0
f_d_hi:
    .word 0
f_e_lo:
    .word 0
f_e_hi:
    .word 0
f_val_lo:
    .word 0
f_val_hi:
    .word 0
f_tmp_lo:
    .word 0
f_tmp_hi:
    .word 0
f_i:
    .word 0
f_j:
    .word 0
f_k:
    .word 0
f_n:
    .word 0
f_x:
    .word 0
f_y:
    .word 0
f_name:
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
f_name_bad:
    .word 0
f_ent_name:
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
f_ent_attr:
    .word 0
f_ent_clus_lo:
    .word 0
f_ent_clus_hi:
    .word 0
f_ent_size_lo:
    .word 0
f_ent_size_hi:
    .word 0
f_ent_lba_lo:
    .word 0
f_ent_lba_hi:
    .word 0
f_ent_off:
    .word 0
f_ren_lba_lo:
    .word 0
f_ren_lba_hi:
    .word 0
f_ren_off:
    .word 0
f_dir_clus_lo:
    .word 0
f_dir_clus_hi:
    .word 0
f_dir_sec:
    .word 0
f_dir_idx:
    .word 0
f_dir_active:
    .word 0
f_dir_bufvalid:
    .word 0
f_free_lba_lo:
    .word 0
f_free_lba_hi:
    .word 0
f_free_off:
    .word 0
f_free_found:
    .word 0
f_find_started:
    .word 0
f_out:
    .word 0
f_h_valid:
    .word 0
f_h_mode:
    .word 0
f_h_start_lo:
    .word 0
f_h_start_hi:
    .word 0
f_h_clus_lo:
    .word 0
f_h_clus_hi:
    .word 0
f_h_sec:
    .word 0
f_h_off:
    .word 0
f_h_rem_lo:
    .word 0
f_h_rem_hi:
    .word 0
f_h_size_lo:
    .word 0
f_h_size_hi:
    .word 0
f_h_lba_lo:
    .word 0
f_h_lba_hi:
    .word 0
f_h_bufvalid:
    .word 0
f_h_dirty:
    .word 0
f_h_entry_lba_lo:
    .word 0
f_h_entry_lba_hi:
    .word 0
f_h_entry_off:
    .word 0
f_h_err:
    .word 0
f_rn:
    .word 0
f_rj:
    .word 0
f_rk:
    .word 0

; New-entry attribute for FAT open/create (reserved bits 6/7 carry the
; special/resident EXE flag on our IF volume).
.org 0x07B3
f_new_attr:
    .word 0x20
f_req_attr:
    .word 0

.org 0x0A00
.code

; ---- prologue / epilogue ----------------------------------
fat_enter:
    LDI f_ret_cs
    MOV R2, R0
    STS R10, CS, R2
    LDI f_ret_pc
    MOV R2, R0
    STS R11, CS, R2
    MVS R2, DS
    LDI f_caller_ds
    MOV R3, R0
    STS R2, CS, R3
    MVS R2, ES
    LDI f_caller_es
    MOV R3, R0
    STS R2, CS, R3
    LDI f_sp
    MOV R2, R0
    LDI FAT_STACK_BASE
    STS R0, CS, R2
    LDI 0x1000
    MVS DS, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    JMP LR
    NOP

fat_done:
    MOV R5, R0
    LDI f_caller_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS DS, R3
    LDI f_caller_es
    MOV R2, R0
    LDS R3, CS, R2
    MVS ES, R3
    LDI f_ret_pc
    MOV R2, R0
    LDS R11, CS, R2
    LDI f_ret_cs
    MOV R2, R0
    LDS R10, CS, R2
    MOV R0, R5
    JML R10
    NOP

fat_fail:
    LSI R0, -1
    MOV R12, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_ok:
    LSI R0, 0
    LSI R1, 0
    MOV R12, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_pop:
    MOV R12, R0
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    SUB R3, 1
    STS R3, CS, R2
    LD R11, R3, 0
    MOV R0, R12
    JMP R11
    NOP

; ---- 32-bit cells -----------------------------------------
; R6 points at the low cell of a lo/hi pair.
fat_ld_a:
    LDS R8, CS, R6
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    ADD R6, 1
    LDS R8, CS, R6
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    SUB R6, 1
    JMP LR
    NOP

fat_st_a:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    STS R8, CS, R6
    ADD R6, 1
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    STS R8, CS, R6
    SUB R6, 1
    JMP LR
    NOP

fat_ld_b:
    LDS R8, CS, R6
    LDI f_b_lo
    MOV R2, R0
    STS R8, CS, R2
    ADD R6, 1
    LDS R8, CS, R6
    LDI f_b_hi
    MOV R2, R0
    STS R8, CS, R2
    SUB R6, 1
    JMP LR
    NOP

fat_st_b:
    LDI f_b_lo
    MOV R2, R0
    LDS R8, CS, R2
    STS R8, CS, R6
    ADD R6, 1
    LDI f_b_hi
    MOV R2, R0
    LDS R8, CS, R2
    STS R8, CS, R6
    SUB R6, 1
    JMP LR
    NOP

fat_a2b:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_b_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_b2a:
    LDI f_b_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_b_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_b2val:
    LDI f_b_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_val_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_b_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_a2c:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_c_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_c_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_c2a:
    LDI f_c_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_c_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_a2val:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_val_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_val2a:
    LDI f_val_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_a2tmp:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_tmp_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_tmp_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_tmp2a:
    LDI f_tmp_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_tmp_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

; f_a += f_b
fat_add32:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    LDI f_b_lo
    MOV R2, R0
    LDS R10, CS, R2
    LDI f_b_hi
    MOV R2, R0
    LDS R11, CS, R2
    ADD R8, R10
    JNC fat_add32_nc
    NOP
    ADD R9, 1
fat_add32_nc:
    ADD R9, R11
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R9, CS, R2
    JMP LR
    NOP

; f_a -= f_b
fat_sub32:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    LDI f_b_lo
    MOV R2, R0
    LDS R10, CS, R2
    LDI f_b_hi
    MOV R2, R0
    LDS R11, CS, R2
    SUB R8, R10
    JNC fat_sub32_nb
    NOP
    SUB R9, 1
fat_sub32_nb:
    SUB R9, R11
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R9, CS, R2
    JMP LR
    NOP

; f_a <<= R7
fat_shl32:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    AND R7, R7
    JZ fat_shl32_done
    NOP
fat_shl32_loop:
    SL R8, 1
    SLC R9, 1
    SUB R7, 1
    JNZ fat_shl32_loop
    NOP
fat_shl32_done:
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R9, CS, R2
    JMP LR
    NOP

; f_a >>= R7
fat_shr32:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    AND R7, R7
    JZ fat_shr32_done
    NOP
fat_shr32_loop:
    SR R9, 1
    SRC R8, 1
    SUB R7, 1
    JNZ fat_shr32_loop
    NOP
fat_shr32_done:
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R9, CS, R2
    JMP LR
    NOP

; R8:R9 <<= R7
fat_shl_ab:
    AND R7, R7
    JZ fat_shl_ab_done
    NOP
fat_shl_ab_loop:
    SL R8, 1
    SLC R9, 1
    SUB R7, 1
    JNZ fat_shl_ab_loop
    NOP
fat_shl_ab_done:
    JMP LR
    NOP

; R4 = 0 equal, 1 f_a < f_b, 2 f_a > f_b
fat_cmp32:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    LDI f_b_lo
    MOV R2, R0
    LDS R10, CS, R2
    LDI f_b_hi
    MOV R2, R0
    LDS R11, CS, R2
    CMP R9, R11
    JC fat_cmp32_less
    NOP
    JNZ fat_cmp32_more
    NOP
    CMP R8, R10
    JC fat_cmp32_less
    NOP
    JNZ fat_cmp32_more
    NOP
    LSI R4, 0
    JMP LR
    NOP
fat_cmp32_less:
    LSI R4, 1
    JMP LR
    NOP
fat_cmp32_more:
    LSI R4, 2
    JMP LR
    NOP

; ---- SPI / SD --------------------------------------------
; fat_spi: R3 = byte out, returns R4 = byte in, R0 = 0 ok / 1 timeout.
fat_spi:
    LDI 0x84
    MOV R2, R0
    STS R3, ES, R2
    LDI f_poll
    MOV R2, R0
    LDI 0x4000
    SL R0, 1
    STS R0, CS, R2
fat_spi_wait:
    LDI 0x82
    MOV R2, R0
    LDS R4, ES, R2
    LSI R1, 2
    AND R4, R1
    JNZ fat_spi_ok
    NOP
    LDI f_poll
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_spi_wait
    NOP
    LSI R4, -1
    LSI R0, 1
    JMP LR
    NOP
fat_spi_ok:
    LDI 0x84
    MOV R2, R0
    LDS R4, ES, R2
    LSI R0, 0
    JMP LR
    NOP

; fat_cs: R3 = bit mask.  fat_div: R3 = divider.
fat_cs:
    LDI 0x80
    MOV R2, R0
    STS R3, ES, R2
    JMP LR
    NOP

fat_div:
    LDI 0x86
    MOV R2, R0
    STS R3, ES, R2
    JMP LR
    NOP

; fat_clocks: R6 bytes of 0xFF.
fat_clocks:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
fat_clocks_loop:
    AND R6, R6
    JZ fat_clocks_done
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_clocks_done
    NOP
    SUB R6, 1
    MOV R12, R0
    LDI fat_clocks_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_clocks_done:
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_sd_cmd: send f_cmd/f_arg/f_crc, wait for R1.
; Leaves the card selected; returns R0 = response (0xFF on timeout)
; and stores it in f_r1.
fat_sd_cmd:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R3, 1
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_cmd
    MOV R2, R0
    LDS R3, CS, R2
    LDI 0x40
    MOV R1, R0
    OR R3, R1
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_arg_hi
    MOV R2, R0
    LDS R3, CS, R2
    SR R3, 8
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_arg_hi
    MOV R2, R0
    LDS R3, CS, R2
    LDI 0xFF
    MOV R1, R0
    AND R3, R1
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_arg_lo
    MOV R2, R0
    LDS R3, CS, R2
    SR R3, 8
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_arg_lo
    MOV R2, R0
    LDS R3, CS, R2
    LDI 0xFF
    MOV R1, R0
    AND R3, R1
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_crc
    MOV R2, R0
    LDS R3, CS, R2
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_j
    MOV R2, R0
    LDI 0x0200
    STS R0, CS, R2
fat_sd_cmd_wait:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_cmd_fail
    NOP
    LDI 0xFF
    MOV R1, R0
    CMP R4, R1
    JNZ fat_sd_cmd_got
    NOP
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_cmd_wait
    NOP
fat_sd_cmd_fail:
    LSI R1, -1
    LDI f_r1
    MOV R2, R0
    STS R1, CS, R2
    LDI 0xFF
    MOV R0, R0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_cmd_got:
    LDI f_r1
    MOV R2, R0
    STS R4, CS, R2
    MOV R0, R4
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_sd_init: 0 ready, otherwise the stage that failed.
fat_sd_init:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 0
    LDI f_hc
    MOV R2, R0
    STS R1, CS, R2
    LDI 32
    MOV R3, R0
    LDI fat_div
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 16
    MOV R6, R0
    LDI fat_clocks
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 3
    MOV R1, R0
    LDI f_k
    MOV R2, R0
    STS R1, CS, R2
fat_init_cmd0:
    LSI R1, 0
    LDI f_arg_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x95
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R4, R0
    LDI 1
    MOV R1, R0
    CMP R4, R1
    JZ fat_init_cmd8
    NOP
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 16
    MOV R6, R0
    LDI fat_clocks
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_k
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_init_cmd0
    NOP
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_init_cmd8:
    LDI 0x01AA
    MOV R1, R0
    LDI f_arg_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x87
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 8
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R4, R0
    LDI 1
    MOV R1, R0
    CMP R4, R1
    JNZ fat_init_poll
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R1, R0
    CMP R4, R1
    JNZ fat_init_bad8
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xAA
    MOV R1, R0
    CMP R4, R1
    JNZ fat_init_bad8
    NOP
    MOV R12, R0
    LDI fat_init_poll
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_init_bad8:
    LSI R0, 2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_init_poll:
    LDI 0x2000
    SL R0, 1
    MOV R1, R0
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_arg_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI 41
    MOV R1, R0
    LDI f_i
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_poll
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat_init_ocr
    NOP
    LSI R1, 0
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 41
    MOV R1, R0
    LDI f_i
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_poll
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat_init_ocr
    NOP
    LSI R1, 0
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 1
    LDI f_i
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_poll
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat_init_ocr
    NOP
    LSI R0, 3
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_init_ocr:
    LSI R1, 0
    LDI f_arg_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 58
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_init_bad58
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x40
    MOV R1, R0
    AND R4, R1
    JZ fat_init_ocr_more
    NOP
    LSI R1, 1
    LDI f_hc
    MOV R2, R0
    STS R1, CS, R2
fat_init_ocr_more:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 512
    MOV R1, R0
    LDI f_arg_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_arg_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 16
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R3, 0
    LDI fat_div
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_init_bad58:
    LSI R0, 4
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_poll: one initialisation command held in f_i (41 ACMD41 or 1 CMD1).
; 0 ready, 1 card gone, 2 timeout.
fat_poll:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI 0x0400
    MOV R1, R0
    LDI f_k
    MOV R2, R0
    STS R1, CS, R2
fat_poll_loop:
    LDI f_i
    MOV R2, R0
    LDS R1, CS, R2
    LDI 41
    MOV R3, R0
    CMP R1, R3
    JNZ fat_poll_send
    NOP
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 55
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
fat_poll_send:
    LDI f_i
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat_poll_ready
    NOP
    MOV R4, R0
    LDI 0xFF
    MOV R1, R0
    CMP R4, R1
    JZ fat_poll_gone
    NOP
    LDI f_k
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_poll_loop
    NOP
    LSI R0, 2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_poll_ready:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_poll_gone:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_sd_read: read f_lba into DS:f_io_off.  R0 = 0 ok / 1 error.
fat_sd_read:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_hc
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fat_sd_read_arg
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    LDS R9, CS, R2
    LSI R7, 9
    LDI fat_shl_ab
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    STS R9, CS, R2
fat_sd_read_arg:
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_arg_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_lba_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_arg_hi
    MOV R3, R0
    STS R1, CS, R3
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 17
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_read_fail
    NOP
    LDI f_j
    MOV R2, R0
    LDI 0x4000
    SL R0, 1
    STS R0, CS, R2
fat_sd_read_token:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_read_fail
    NOP
    LDI 0xFE
    MOV R1, R0
    CMP R4, R1
    JZ fat_sd_read_data
    NOP
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_read_token
    NOP
    MOV R12, R0
    LDI fat_sd_read_fail
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_read_data:
    LDI f_io_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_i
    MOV R3, R0
    STS R1, CS, R3
    LDI f_j
    MOV R2, R0
    LDI 512
    STS R0, CS, R2
fat_sd_read_loop:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_read_fail
    NOP
    LDI f_i
    MOV R3, R0
    LDS R1, CS, R3
    STS R4, DS, R1
    ADD R1, 1
    STS R1, CS, R3
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_read_loop
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_read_fail:
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- internal FAT12 flash block ------------------------------------------
; Read a 512-byte IF sector into DS:f_io_off. The 4 KiB cache lives at
; physical 0x43000 (segment 0x4300), above the BDOS chapter. IF block b maps
; to pseudo-slice 0x40+b, so the existing slice reader supplies the flash
; command and address.
fat_if_read:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_lba_lo
    MOV R2, R0
    LDS R8, CS, R2
    MOV R1, R8
    SR R1, 1
    SR R1, 1
    SR R1, 1
    LDI f_if_block
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ ifr_load
    NOP
    LDI f_if_valid
    MOV R2, R0
    LDS R3, CS, R2
    AND R3, R3
    JZ ifr_load
    NOP
    LDI ifr_have
    MOV PC, R0
    NOP
ifr_load:
    ; Keep the requested block aside: the flush must write the OLD block,
    ; so f_if_block may only change after it returns.
    LDI f_if_next
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_if_next
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_if_block
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_if_load_block
    MOV R5, R0
    LINK
    JMP R5
    NOP
ifr_have:
    ; offset = (lba & 7) * 512
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 7
    MOV R3, R0
    AND R1, R3
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    MOV R6, R1
    LDI f_io_off
    MOV R2, R0
    LDS R7, CS, R2
    LDI 0x6180
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 256
    MOV R5, R0
ifr_copy:
    LDS R4, ES, R6
    MOV R3, R4
    LDI 0x00FF
    MOV R2, R0
    AND R3, R2
    STS R3, DS, R7
    SR R4, 8
    ADD R7, 1
    STS R4, DS, R7
    ADD R6, 1
    ADD R7, 1
    SUB R5, 1
    JNZ ifr_copy
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; R1 = IF block. Read 4 KiB into segment 0x4300.
fat_if_load_block:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI 0x6180
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    MOV R1, R1
    LDI 0x40
    ADD R1, R0
    MOV R7, R1
    LSI R1, 1
    LDI ifr_back
    MOV R12, R0
    LDI slice_read
    MOV R5, R0
    JMP R5
    NOP
ifr_back:
    LDI 0x1000
    MVS DS, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_if_valid
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LDI f_if_dirty
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; Write a 512-byte IF sector into the 4 KiB cache. The cache is written
; back by fat_if_flush before another block is loaded, on close, or by BDOS 42.
fat_if_write:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_lba_lo
    MOV R2, R0
    LDS R8, CS, R2
    MOV R1, R8
    SR R1, 1
    SR R1, 1
    SR R1, 1
    LDI f_if_block
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ ifw_load
    NOP
    LDI f_if_valid
    MOV R2, R0
    LDS R3, CS, R2
    AND R3, R3
    JNZ ifw_have
    NOP
ifw_load:
    ; Same rule as ifr_load: flush the old block before f_if_block moves.
    LDI f_if_next
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_if_next
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_if_block
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_if_load_block
    MOV R5, R0
    LINK
    JMP R5
    NOP
ifw_have:
    ; pack 256 cells into the cache at (lba & 7) * 256
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 7
    MOV R3, R0
    AND R1, R3
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    MOV R6, R1
    LDI f_io_off
    MOV R2, R0
    LDS R7, CS, R2
    LDI 0x6180
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 256
    MOV R5, R0
ifw_copy:
    LDS R4, DS, R7
    MOV R3, R4
    ADD R7, 1
    LDS R4, DS, R7
    SL R4, 8
    OR R3, R4
    ADD R7, 1
    STS R3, ES, R6
    ADD R6, 1
    SUB R5, 1
    JNZ ifw_copy
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_if_dirty
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; Flush the 4 KiB IF cache through the config-flash page programmer.
fat_if_flush:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_if_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ ifl_ok
    NOP
    LDI f_if_dirty
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ ifl_ok
    NOP
    LDI f_if_block
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x40
    ADD R1, R0
    MOV R7, R1
    LDI bd_slice
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI bd_wr_src
    MOV R2, R0
    STS R1, CS, R2
    LDI bd_wr_es
    MOV R2, R0
    LDI 0x6180
    MOV R0, R0 << 1
    STS R0, CS, R2
    LDI bd_wr_ds
    MOV R2, R0
    LDI 0x1000
    STS R0, CS, R2
    LDI bd_wr_page
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LDI 2048
    MOV R1, R0
    LDI bd_wr_left
    MOV R2, R0
    STS R1, CS, R2
    ; save the caller's far return pair, then point fw_restore at ifl_done
    LDI f_if_ret_cs
    MOV R2, R0
    STS R10, CS, R2
    LDI f_if_ret_pc
    MOV R2, R0
    STS R11, CS, R2
    LDI 0x2000
    SL R0, 1
    MOV R10, R0
    LDI ifl_hook
    MOV R11, R0
    LDI 0x6180
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R1, 0
    LDI bd_wr_src
    MOV R2, R0
    STS R1, CS, R2
    LDI bd_wr_es
    MOV R2, R0
    LDI 0x6180
    MOV R0, R0 << 1
    STS R0, CS, R2
    LDI bd_wr_ds
    MOV R2, R0
    LDI 0x1000
    STS R0, CS, R2
    LDI 2048
    MOV R3, R0
    ; Raw disk sectors have no slice header, so skip fw_part2's bit-15
    ; write-protect check: any byte pattern may occur at cache offset 0.
    LDI bd_tmp
    MOV R2, R0
    STS R3, CS, R2
    LDI fw_unprot
    MOV PC, R0
    NOP
ifl_hook:
    LDI f_if_ret_cs
    MOV R2, R0
    LDS R10, CS, R2
    LDI f_if_ret_pc
    MOV R2, R0
    LDS R11, CS, R2
    LDI 0x1000
    MVS DS, R0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_if_dirty
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LDI bd_wr_err
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ifl_fail
    NOP
ifl_ok:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
ifl_fail:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_sd_write: write DS:f_io_off to f_lba.  R0 = 0 ok / 1 error.
fat_sd_write:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_hc
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fat_sd_write_arg
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    LDS R9, CS, R2
    LSI R7, 9
    LDI fat_shl_ab
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    STS R9, CS, R2
fat_sd_write_arg:
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_arg_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_lba_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_arg_hi
    MOV R3, R0
    STS R1, CS, R3
    LDI 0xFF
    MOV R1, R0
    LDI f_crc
    MOV R2, R0
    STS R1, CS, R2
    LDI 24
    MOV R1, R0
    LDI f_cmd
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_cmd
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_write_fail
    NOP
    LDI 0xFE
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_io_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_i
    MOV R3, R0
    STS R1, CS, R3
    LDI f_j
    MOV R2, R0
    LDI 512
    STS R0, CS, R2
fat_sd_write_loop:
    LDI f_i
    MOV R3, R0
    LDS R1, CS, R3
    LDS R3, DS, R1
    LDI 0xFF
    MOV R1, R0
    AND R3, R1
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_write_fail
    NOP
    LDI f_i
    MOV R3, R0
    LDS R1, CS, R3
    ADD R1, 1
    STS R1, CS, R3
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_write_loop
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_j
    MOV R2, R0
    LDI 0x0100
    STS R0, CS, R2
fat_sd_write_resp:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_write_fail
    NOP
    LDI 0xFF
    MOV R1, R0
    CMP R4, R1
    JNZ fat_sd_write_got
    NOP
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_write_resp
    NOP
    MOV R12, R0
    LDI fat_sd_write_fail
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_write_got:
    LDI 0x1F
    MOV R1, R0
    AND R4, R1
    LDI 5
    MOV R1, R0
    CMP R4, R1
    JNZ fat_sd_write_fail
    NOP
    LDI f_j
    MOV R2, R0
    LDI 0x4000
    SL R0, 1
    STS R0, CS, R2
fat_sd_write_busy:
    LDI 0xFF
    MOV R3, R0
    LDI fat_spi
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_sd_write_fail
    NOP
    LDI 0xFF
    MOV R1, R0
    CMP R4, R1
    JZ fat_sd_write_done
    NOP
    LDI f_j
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JNZ fat_sd_write_busy
    NOP
    MOV R12, R0
    LDI fat_sd_write_fail
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_write_done:
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_sd_write_fail:
    LSI R3, 0
    LDI fat_cs
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- buffer read/write ------------------------------------
; Choose the mounted block device. Both targets return through the LR set
; by the caller's LINK; these helpers only forward the jump.
fat_read_any:
    LDI f_dev
    MOV R2, R0
    LDS R1, CS, R2
    LDI 1
    MOV R3, R0
    CMP R1, R3
    JNZ fat_read_any_sd
    NOP
    LDI fat_if_read
    MOV PC, R0
    NOP
fat_read_any_sd:
    LSI R1, 0
    LDI fat_sd_read
    MOV PC, R0
    NOP

fat_write_any:
    LDI f_dev
    MOV R2, R0
    LDS R1, CS, R2
    LDI 1
    MOV R3, R0
    CMP R1, R3
    JNZ fat_write_any_sd
    NOP
    LDI fat_if_write
    MOV PC, R0
    NOP
fat_write_any_sd:
    LSI R1, 0
    LDI fat_sd_write
    MOV PC, R0
    NOP

fat_read_a:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_read_any
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_read_b:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI FAT_BUF_B
    MOV R1, R0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_read_any
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_write_a:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_write_any
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_write_b:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI FAT_BUF_B
    MOV R1, R0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_write_any
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- BPB field readers (buffer A in DS) -------------------
fat_bpb_u8:
    LDS R1, DS, R7
    JMP LR
    NOP

fat_bpb_u16:
    LDS R1, DS, R7
    ADD R7, 1
    LDS R2, DS, R7
    SUB R7, 1
    SL R2, 8
    OR R1, R2
    JMP LR
    NOP

fat_bpb_u32:
    LDS R1, DS, R7
    ADD R7, 1
    LDS R2, DS, R7
    SL R2, 8
    OR R1, R2
    ADD R7, 1
    LDS R3, DS, R7
    ADD R7, 1
    LDS R4, DS, R7
    SL R4, 8
    OR R3, R4
    MOV R2, R3
    SUB R7, 3
    JMP LR
    NOP

; ---- mount ------------------------------------------------
; fat_media_check: 0 = same card, 1 = changed, 2 = absent/invalid.
; The check rereads the BPB at the mounted partition start and compares the
; FAT32 volume serial recorded by fat_mount. It does not remount: sd-base
; owns the policy and calls mount 33 when the status says so.
fat_media_check:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fmc_go
    NOP
    LSI R12, 2
    LDI fmc_done
    MOV PC, R0
    NOP
fmc_go:
    ; Quiet period: the low half of the 0xF0022 millisecond timer.
    ; ES is already 0xF000 here (fat_enter).
    LDI 0x22
    MOV R7, R0
    LDS R1, ES, R7
    LDI f_last_check
    MOV R2, R0
    LDS R3, CS, R2
    MOV R4, R1
    SUB R4, R3
    LDI 1000
    MOV R5, R0
    CMP R4, R5
    JC fmc_not_due
    NOP
    STS R1, CS, R2
    ; f_lba = the partition start stored at mount time
    LDI f_part_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fmc_absent
    NOP
    LDI 510
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x55
    MOV R3, R0
    CMP R1, R3
    JNZ fmc_absent
    NOP
    LDI 511
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xAA
    MOV R3, R0
    CMP R1, R3
    JNZ fmc_absent
    NOP
    ; new serial -> f_a
    LDI 67
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_a_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_a_hi
    MOV R3, R0
    STS R2, CS, R3
    LDI f_volser_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0
    MOV R3, R0
    CMP R4, R3
    JNZ fmc_changed
    NOP
    ; same volume: the sector buffer may have been overwritten
    LSI R1, 0
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LSI R12, 0
    LDI fmc_done
    MOV PC, R0
    NOP

fmc_not_due:
    LSI R12, 0
    LDI fmc_done
    MOV PC, R0
    NOP

fmc_changed:
    LSI R1, 0
    LDI f_h_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LSI R12, 1
    LDI fmc_done
    MOV PC, R0
    NOP

fmc_absent:
    LSI R1, 0
    LDI f_h_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LSI R12, 2

fmc_done:
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_mount: R0 = 0 ok, or 1 SD, 2 not FAT32, 3 geometry.
fat_mount:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R3, -1
    CMP R1, R3
    JZ mount_keep_dev
    NOP
    LDI f_dev
    MOV R2, R0
    STS R1, CS, R2
mount_keep_dev:
    LDI f_mounted
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    ; A remount may be a different volume: flush any dirty IF block first,
    ; then drop the cache so the next read comes from the new flash contents.
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_if_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dev
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ mount_sd
    NOP
    LDI mount_if
    MOV PC, R0
    NOP
mount_sd:
    LDI 32
    MOV R1, R0
    LDI f_bits
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sd_init
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ merr_skip_1
    NOP
    MOV R12, R0
    LDI mount_err_sd
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_1:
    NOP
    LSI R1, 0
    LDI f_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ merr_skip_2
    NOP
    MOV R12, R0
    LDI mount_err_sd
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_2:
    NOP
    LDI 510
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x55
    MOV R3, R0
    CMP R1, R3
    JZ merr_skip_3
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_3:
    NOP
    LDI 511
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xAA
    MOV R3, R0
    CMP R1, R3
    JZ merr_skip_4
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_4:
    NOP
    LSI R1, 0
    LDI f_part_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_part_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 450
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x0B
    MOV R3, R0
    CMP R1, R3
    JZ mount_mbr
    NOP
    LDI 0x0C
    MOV R3, R0
    CMP R1, R3
    JZ mount_mbr
    NOP
    MOV R12, R0
    LDI mount_bpb
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_mbr:
    LDI 454
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_part_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_part_hi
    MOV R3, R0
    STS R2, CS, R3
    LDI f_part_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_part_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JNZ merr_skip_5
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_5:
    NOP
    LDI f_part_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_lba_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_part_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_lba_hi
    MOV R3, R0
    STS R1, CS, R3
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ merr_skip_6
    NOP
    MOV R12, R0
    LDI mount_err_sd
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_6:
    NOP
    LDI 510
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x55
    MOV R3, R0
    CMP R1, R3
    JZ merr_skip_7
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_7:
    NOP
    LDI 511
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xAA
    MOV R3, R0
    CMP R1, R3
    JZ merr_skip_8
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_8:
    NOP
mount_bpb:
    ; Record the FAT32 volume serial while the BPB is still in buffer A.
    LDI 67
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_volser_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_volser_hi
    MOV R3, R0
    STS R2, CS, R3
    LDI 11
    MOV R7, R0
    LDI fat_bpb_u16
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 512
    MOV R3, R0
    CMP R1, R3
    JZ merr_skip_9
    NOP
    MOV R12, R0
    LDI mount_err2
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_9:
    NOP
    LDI 13
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_spc
    MOV R2, R0
    STS R1, CS, R2
    AND R1, R1
    JNZ merr_skip_10
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_10:
    NOP
    LSI R7, 0
    LDI 1
    MOV R3, R0
mount_spc_loop:
    CMP R1, R3
    JZ mount_spc_done
    NOP
    ADD R7, 1
    LDI 8
    MOV R4, R0
    CMP R7, R4
    JC merr_skip_11
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_11:
    NOP
    SL R3, 1
    MOV R12, R0
    LDI mount_spc_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_spc_done:
    LDI f_spc_shift
    MOV R2, R0
    STS R7, CS, R2
    LDI 14
    MOV R7, R0
    LDI fat_bpb_u16
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R1, R1
    JNZ merr_skip_12
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_12:
    NOP
    LDI f_reserved
    MOV R2, R0
    STS R1, CS, R2
    LDI 16
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R1, R1
    JNZ merr_skip_13
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_13:
    NOP
    LDI 8
    MOV R3, R0
    CMP R1, R3
    JC mount_nf_ok
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_nf_ok:
    LDI f_numfats
    MOV R2, R0
    STS R1, CS, R2
    LDI 32
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_totsec_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_totsec_hi
    MOV R3, R0
    STS R2, CS, R3
    OR R1, R2
    JNZ merr_skip_14
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_14:
    NOP
    LDI 36
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fatsz_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_fatsz_hi
    MOV R3, R0
    STS R2, CS, R3
    OR R1, R2
    JNZ merr_skip_15
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_15:
    NOP
    LDI 44
    MOV R7, R0
    LDI fat_bpb_u32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_root_lo
    MOV R3, R0
    STS R1, CS, R3
    LDI f_root_hi
    MOV R3, R0
    STS R2, CS, R3
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNC merr_skip_16
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_16:
    NOP
    LDI 48
    MOV R7, R0
    LDI fat_bpb_u16
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fsinfo_off
    MOV R2, R0
    STS R1, CS, R2
    ; fatlba = part + reserved
    LDI f_part_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_reserved
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fatlba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; fat_total = fatsz * numfats
    LDI f_fatsz_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_a_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_numfats
    MOV R2, R0
    LDS R7, CS, R2
mount_mul_loop:
    AND R7, R7
    JZ mount_mul_done
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    SUB R7, 1
    MOV R12, R0
    LDI mount_mul_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_mul_done:
    LDI f_c_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; data_lba = fatlba + fat_total
    LDI f_fatlba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_c_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_data_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; f_c = reserved + fat_total
    LDI f_c_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_reserved
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_c_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; totsec must be >= reserved + fat_total
    LDI f_totsec_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_c_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JNZ merr_skip_17
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_17:
    NOP
    ; maxclus = ((totsec - reserved - fat_total) >> shift) + 1
    LDI f_totsec_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_sub32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_spc_shift
    MOV R2, R0
    LDS R7, CS, R2
    LDI fat_shr32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    ADD R8, 1
    JNC mount_max_nc
    NOP
    LDI f_a_hi
    MOV R2, R0
    LDS R9, CS, R2
    ADD R9, 1
    LDI f_a_hi
    MOV R2, R0
    STS R9, CS, R2
mount_max_nc:
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_maxclus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; root <= maxclus
    LDI f_root_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_maxclus_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ merr_skip_18
    NOP
    MOV R12, R0
    LDI mount_err3
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
merr_skip_18:
    NOP
    ; alloc hint starts at cluster 3
    LDI 3
    MOV R1, R0
    LDI f_alloc_hint_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_alloc_hint_hi
    MOV R2, R0
    STS R1, CS, R2
    ; FSInfo, best effort
    LDI f_fsinfo_valid
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LDI f_fsinfo_off
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ mount_ready
    NOP
    LDI f_reserved
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNC mount_ready
    NOP
    LDI f_part_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fsinfo_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fsinfo_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fsinfo_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ mount_ready
    NOP
    LDI FAT_BUF_A
    MOV R2, R0
    LDS R1, DS, R2
    LDI 0x52
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    LDI 0x61
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    LDI 0x41
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    LDI 0x01E4
    MOV R2, R0
    LDS R1, DS, R2
    LDI 0x72
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    LDI 0x41
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    LDI 0x61
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    LDI 0x01FE
    MOV R2, R0
    LDS R1, DS, R2
    LDI 0x55
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    ADD R2, 1
    LDS R1, DS, R2
    LDI 0xAA
    MOV R3, R0
    CMP R1, R3
    JNZ mount_ready
    NOP
    LDI f_fsinfo_valid
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LDI 0x01E8
    MOV R2, R0
    LDS R8, DS, R2
    ADD R2, 1
    LDS R3, DS, R2
    SL R3, 8
    OR R8, R3
    ADD R2, 1
    LDS R9, DS, R2
    ADD R2, 1
    LDS R3, DS, R2
    SL R3, 8
    OR R9, R3
    LDI f_free_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_free_hi
    MOV R2, R0
    STS R9, CS, R2
    LDI 0x01EC
    MOV R2, R0
    LDS R8, DS, R2
    ADD R2, 1
    LDS R3, DS, R2
    SL R3, 8
    OR R8, R3
    ADD R2, 1
    LDS R9, DS, R2
    ADD R2, 1
    LDS R3, DS, R2
    SL R3, 8
    OR R9, R3
    LDI f_alloc_hint_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_alloc_hint_hi
    MOV R2, R0
    STS R9, CS, R2
mount_ready:
    LDI f_mounted
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_err_sd:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_err2:
    LSI R0, 2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
mount_err3:
    LSI R0, 3
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- FAT32 core -------------------------------------------
; FAT12 superfloppy on the internal flash. The host image fixes this
; geometry: 1 KiB clusters, two FATs, 128 root entries, data at LBA 29.
mount_if:
    LSI R1, 0
    LDI f_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_part_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_part_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ mount_err_sd
    NOP
    LDI 510
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x55
    MOV R3, R0
    CMP R1, R3
    JNZ mount_err2
    NOP
    LDI 511
    MOV R7, R0
    LDI fat_bpb_u8
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0xAA
    MOV R3, R0
    CMP R1, R3
    JNZ mount_err2
    NOP
    LDI 12
    MOV R1, R0
    LDI f_bits
    MOV R2, R0
    STS R1, CS, R2
    LDI 2
    MOV R1, R0
    LDI f_spc
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 1
    LDI f_spc_shift
    MOV R2, R0
    STS R1, CS, R2
    LDI 1
    MOV R1, R0
    LDI f_reserved
    MOV R2, R0
    STS R1, CS, R2
    LDI 2
    MOV R1, R0
    LDI f_numfats
    MOV R2, R0
    STS R1, CS, R2
    LDI 6400
    MOV R1, R0
    LDI f_totsec_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_totsec_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 10
    MOV R1, R0
    LDI f_fatsz_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_fatsz_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 1
    MOV R1, R0
    LDI f_fatlba_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_fatlba_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 21
    MOV R1, R0
    LDI f_root_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_root_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 8
    MOV R1, R0
    LDI f_root_secs
    MOV R2, R0
    STS R1, CS, R2
    LDI 29
    MOV R1, R0
    LDI f_data_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_data_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI 3185
    MOV R1, R0
    LDI f_maxclus_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_maxclus_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_root_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_root_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_fsinfo_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI 3
    MOV R1, R0
    LDI f_alloc_hint_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_alloc_hint_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI mount_ready
    MOV PC, R0
    NOP

; fat_clus_lba: f_a = cluster -> f_val = first sector.
fat_clus_lba:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_sub32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_spc_shift
    MOV R2, R0
    LDS R7, CS, R2
    LDI fat_shl32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_data_lba_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_fat_get: f_a = cluster -> f_val = FAT entry (28 bits).
fat_fat_get:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JZ fat12_get
    NOP
    LDI fat_a2tmp
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R7, 7
    LDI fat_shr32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fatlba_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_get_err
    NOP
    LDI f_tmp_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x7F
    MOV R3, R0
    AND R1, R3
    SL R1, 1
    SL R1, 1
    LDI f_x
    MOV R2, R0
    STS R1, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R1
    LDS R8, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R8, R2
    ADD R3, 1
    LDS R9, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R9, R2
    LDI 0x0FFF
    MOV R2, R0
    AND R9, R2
    LDI f_val_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    STS R9, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_fat_get_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; FAT12 entry: offset = cluster + cluster/2; 12-bit little-endian.
fat12_get:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    MOV R1, R8
    SR R1, 1
    ADD R8, R1
    MOV R1, R8
    LDI 511
    MOV R3, R0
    AND R1, R3
    MOV R6, R1
    MOV R1, R8
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    LDI f_fatlba_lo
    MOV R2, R0
    LDS R3, CS, R2
    ADD R3, R1
    LDI f_lba_lo
    MOV R2, R0
    STS R3, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_x
    MOV R2, R0
    STS R6, CS, R2
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_get_err
    NOP
    ; A 12-bit entry with x = 511 spans two 512-byte FAT sectors. FAT_BUF_B
    ; sits at DS:512, right behind FAT_BUF_A, so loading the next sector there
    ; makes the 16-bit word read below pick up byte 512 correctly.
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    LDI 511
    MOV R3, R0
    CMP R1, R3
    JNZ fat12_get_word
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_get_err
    NOP
fat12_get_word:
    LDI f_x
    MOV R2, R0
    LDS R6, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R6
    LDS R8, DS, R3
    ADD R3, 1
    LDS R9, DS, R3
    SL R9, 8
    OR R8, R9
    LDI f_a_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 1
    MOV R3, R0
    AND R1, R3
    JZ fat12_get_even
    NOP
    SR R8, 1
    SR R8, 1
    SR R8, 1
    SR R8, 1
    LDI 0x0FFF
    MOV R3, R0
    AND R8, R3
    LDI fat12_get_store
    MOV PC, R0
    NOP
fat12_get_even:
    LDI 0x0FFF
    MOV R3, R0
    AND R8, R3
fat12_get_store:
    ; FAT12 end-of-chain is 0xFF8..0xFFF. Normalize it to the FAT32 marker
    ; 0x0FFFFFFF so the shared chain walk (high word 0x0FFF plus the
    ; low-word +8 carry) recognises it; otherwise 0xFFF looks like a pointer
    ; to cluster 4095 and a write never extends past the first cluster.
    LDI 0xFF8
    MOV R3, R0
    CMP R8, R3
    JC fat12_get_normal
    NOP
    LSI R1, -1
    LDI f_val_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    MOV R1, R0
    LDI f_val_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat12_get_done
    MOV PC, R0
    NOP
fat12_get_normal:
    LDI f_val_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
fat12_get_done:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; FAT12 packed entry write, both FAT copies.
fat12_set:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    MOV R1, R8
    SR R1, 1
    ADD R8, R1
    MOV R1, R8
    LDI 511
    MOV R3, R0
    AND R1, R3
    LDI f_x
    MOV R2, R0
    STS R1, CS, R2
    MOV R1, R8
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    SR R1, 1
    LDI f_fatlba_lo
    MOV R2, R0
    LDS R3, CS, R2
    ADD R3, R1
    LDI f_lba_lo
    MOV R2, R0
    STS R3, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_io_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat12_set_ok1
    LDI fat_fat_set_err
    MOV PC, R0
    NOP
fat12_set_ok1:
    NOP
    ; Same straddle rule as fat12_get: the low byte lives at x = 511 and the
    ; high byte at byte 0 of the next FAT sector, i.e. FAT_BUF_B[0].
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    LDI 511
    MOV R3, R0
    CMP R1, R3
    JNZ fat12_set_word
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat12_set_read_ok
    NOP
    LDI fat_fat_set_err
    MOV PC, R0
    NOP
fat12_set_read_ok:
    ; The read moved f_lba to S+1; write A back to S, then B to S+1.
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
fat12_set_word:
    LDI f_x
    MOV R2, R0
    LDS R6, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R6
    LDS R8, DS, R3
    ADD R3, 1
    LDS R9, DS, R3
    SL R9, 8
    OR R8, R9
    LDI f_a_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 1
    MOV R3, R0
    AND R1, R3
    JZ fat12_set_even
    NOP
    LDI 0x000F
    MOV R3, R0
    AND R8, R3
    LDI f_b_lo
    MOV R2, R0
    LDS R1, CS, R2
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LSI R3, -16
    AND R1, R3
    OR R8, R1
    LDI fat12_set_write
    MOV PC, R0
    NOP
fat12_set_even:
    LDI 0x0FFF
    INV R0
    MOV R3, R0
    AND R8, R3
    LDI f_b_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    AND R1, R3
    OR R8, R1
fat12_set_write:
    LDI f_x
    MOV R2, R0
    LDS R6, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R6
    MOV R1, R8
    LDI 0x00FF
    MOV R2, R0
    AND R1, R2
    STS R1, DS, R3
    ADD R3, 1
    SR R8, 8
    STS R8, DS, R3
    LDI fat_write_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat12_set_ok2
    LDI fat_fat_set_err
    MOV PC, R0
    NOP
fat12_set_ok2:
    ; For a straddling entry the modified high byte is in FAT_BUF_B; write
    ; sector S+1 of FAT1 before moving to FAT2.
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    LDI 511
    MOV R3, R0
    CMP R1, R3
    JNZ fat12_set_fat2
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fat12_set_fat2_dec
    NOP
    LDI fat_fat_set_err
    MOV PC, R0
    NOP
fat12_set_fat2_dec:
    ; f_lba is S+1; the shared FAT2 add below must land on S+fatsz.
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
fat12_set_fat2:
    ; second FAT
    LDI f_lba_lo
    MOV R2, R0
    LDS R3, CS, R2
    LDI f_fatsz_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R3, R1
    LDI f_lba_lo
    MOV R2, R0
    STS R3, CS, R2
    LDI fat_write_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_set_err
    NOP
    ; A straddling entry also needs sector S+fatsz+1 of FAT2.
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    LDI 511
    MOV R3, R0
    CMP R1, R3
    JNZ fat12_set_done
    NOP
    LDI f_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_set_err
    NOP
fat12_set_done:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_fat_set: f_a = cluster, f_b = new entry.  Writes every FAT copy.
fat_fat_set:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JNZ fat32_set
    NOP
    LDI fat12_set
    MOV PC, R0
    NOP
fat32_set:
    LDI fat_a2tmp
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_b2val
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R7, 7
    LDI fat_shr32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_a2b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fatlba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_set_err
    NOP
    LDI f_tmp_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x7F
    MOV R3, R0
    AND R1, R3
    SL R1, 1
    SL R1, 1
    LDI f_x
    MOV R2, R0
    STS R1, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R1
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    STS R1, DS, R3
    ADD R3, 1
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDS R4, DS, R3
    LDI 0xF0
    MOV R2, R0
    AND R4, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    LDI 0x0F
    MOV R2, R0
    AND R1, R2
    OR R4, R1
    STS R4, DS, R3
    ; copy to each FAT
    LDI f_tmp_lo
    MOV R2, R0
    LDS R1, CS, R2
    LSI R7, 7
    ; sector offset already in f_b (from earlier store)
    LDI f_numfats
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_n
    MOV R2, R0
    STS R1, CS, R2
fat_fat_set_copy:
    LDI f_n
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fat_fat_set_done
    NOP
    LDI f_fatlba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_b_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fat_set_err
    NOP
    LDI f_b_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_fatsz_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_b_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_n
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_fat_set_copy
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_fat_set_done:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_fat_set_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_free_add: add 1 to the FSInfo free count when it is known.
fat_free_add:
    LDI f_fsinfo_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fat_free_add_done
    NOP
    LDI f_free_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_free_add_lo
    NOP
    LDI f_free_lo
    MOV R2, R0
    LDS R1, CS, R2
    LSI R3, -1
    CMP R1, R3
    JZ fat_free_add_done
    NOP
fat_free_add_lo:
    LDI f_free_lo
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    JNC fat_free_add_store
    NOP
    LDI f_free_hi
    MOV R2, R0
    LDS R3, CS, R2
    ADD R3, 1
    LDI f_free_hi
    MOV R2, R0
    STS R3, CS, R2
fat_free_add_store:
    LDI f_free_lo
    MOV R2, R0
    STS R1, CS, R2
fat_free_add_done:
    JMP LR
    NOP

; fat_free_sub: subtract 1 from the FSInfo free count when it is known.
fat_free_sub:
    LDI f_fsinfo_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fat_free_sub_done
    NOP
    LDI f_free_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_free_sub_lo
    NOP
    LDI f_free_lo
    MOV R2, R0
    LDS R1, CS, R2
    LSI R3, -1
    CMP R1, R3
    JZ fat_free_sub_done
    NOP
fat_free_sub_lo:
    LDI f_free_lo
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    JNC fat_free_sub_store
    NOP
    LDI f_free_hi
    MOV R2, R0
    LDS R3, CS, R2
    SUB R3, 1
    LDI f_free_hi
    MOV R2, R0
    STS R3, CS, R2
fat_free_sub_store:
    LDI f_free_lo
    MOV R2, R0
    STS R1, CS, R2
fat_free_sub_done:
    JMP LR
    NOP

; fat_fsinfo_touch: write free count and alloc hint back to the FSInfo sector.
fat_fsinfo_touch:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_fsinfo_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fat_fsinfo_touch_done
    NOP
    LDI f_fsinfo_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_fsinfo_touch_done
    NOP
    LDI 0x01E8
    MOV R2, R0
    LDI f_free_lo
    MOV R3, R0
    LDS R1, CS, R3
    STS R1, DS, R2
    ADD R2, 1
    LDI f_free_lo
    MOV R3, R0
    LDS R1, CS, R3
    SR R1, 8
    STS R1, DS, R2
    ADD R2, 1
    LDI f_free_hi
    MOV R3, R0
    LDS R1, CS, R3
    STS R1, DS, R2
    ADD R2, 1
    LDI f_free_hi
    MOV R3, R0
    LDS R1, CS, R3
    SR R1, 8
    STS R1, DS, R2
    LDI 0x01EC
    MOV R2, R0
    LDI f_alloc_hint_lo
    MOV R3, R0
    LDS R1, CS, R3
    STS R1, DS, R2
    ADD R2, 1
    LDI f_alloc_hint_lo
    MOV R3, R0
    LDS R1, CS, R3
    SR R1, 8
    STS R1, DS, R2
    ADD R2, 1
    LDI f_alloc_hint_hi
    MOV R3, R0
    LDS R1, CS, R3
    STS R1, DS, R2
    ADD R2, 1
    LDI f_alloc_hint_hi
    MOV R3, R0
    LDS R1, CS, R3
    SR R1, 8
    STS R1, DS, R2
    LDI f_fsinfo_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
fat_fsinfo_touch_done:
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_alloc: allocate one cluster -> f_val.  R0 = 0 ok / 1 full.
fat_alloc:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
fat_alloc_loop:
    LDI f_alloc_hint_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_maxclus_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JZ fat_alloc_full
    NOP
    LDI f_alloc_hint_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_get
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_alloc_full
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JZ fat_alloc_found
    NOP
    LDI f_alloc_hint_lo
    MOV R2, R0
    LDS R8, CS, R2
    ADD R8, 1
    JNC fat_alloc_hint_nc
    NOP
    LDI f_alloc_hint_hi
    MOV R2, R0
    LDS R9, CS, R2
    ADD R9, 1
    LDI f_alloc_hint_hi
    MOV R2, R0
    STS R9, CS, R2
fat_alloc_hint_nc:
    LDI f_alloc_hint_lo
    MOV R2, R0
    STS R8, CS, R2
    MOV R12, R0
    LDI fat_alloc_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_alloc_found:
    LDI f_alloc_hint_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_a2val
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, -1
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    MOV R1, R0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_fat_set
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_alloc_full
    NOP
    LDI f_alloc_hint_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_a2val
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_free_sub
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_alloc_hint_lo
    MOV R2, R0
    LDS R8, CS, R2
    ADD R8, 1
    JNC fat_alloc_adv_nc
    NOP
    LDI f_alloc_hint_hi
    MOV R2, R0
    LDS R9, CS, R2
    ADD R9, 1
    LDI f_alloc_hint_hi
    MOV R2, R0
    STS R9, CS, R2
fat_alloc_adv_nc:
    LDI f_alloc_hint_lo
    MOV R2, R0
    STS R8, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_alloc_full:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; copy helpers for the free-chain walk (f_d = current, f_e = next)
fat_a2d:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_d_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_d_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_d2a:
    LDI f_d_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_d_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_val2e:
    LDI f_val_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_e_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_e_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_e2d:
    LDI f_e_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_d_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_e_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_d_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

; fat_free_chain: f_a = first cluster.  R0 = 0 ok / 1 bad chain.
fat_free_chain:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI fat_a2d
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x1000
    MOV R1, R0
    LDI f_k
    MOV R2, R0
    STS R1, CS, R2
fat_free_chain_loop:
    LDI f_d_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JZ fat_free_chain_done
    NOP
    LDI f_d_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_maxclus_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JZ fat_free_chain_done
    NOP
    LDI f_d_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_get
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_free_chain_bad
    NOP
    LDI fat_val2e
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_d_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_fat_set
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_free_chain_bad
    NOP
    LDI fat_free_add
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; stop at EOC
    LDI f_e_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_free_chain_e_ok
    NOP
    LDI f_e_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 8
    MOV R3, R0
    ADD R1, R3
    JC fat_free_chain_done
    NOP
fat_free_chain_e_ok:
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JZ fat_free_chain_done
    NOP
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_maxclus_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JZ fat_free_chain_done
    NOP
    LDI fat_e2d
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_k
    MOV R2, R0
    LDS R1, CS, R2
    SUB R1, 1
    STS R1, CS, R2
    JZ fat_free_chain_bad
    NOP
    MOV R12, R0
    LDI fat_free_chain_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_free_chain_done:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_free_chain_bad:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- directory --------------------------------------------
; fat_dir_lba: f_dir_clus/f_dir_sec -> f_lba.
fat_dir_lba:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JZ fat12_dir_lba
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_clus_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_dir_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat12_dir_lba:
    LDI f_root_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_dir_sec
    MOV R2, R0
    LDS R3, CS, R2
    ADD R1, R3
    LDI f_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_lba_hi
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_dir_load_b: load the current directory sector into buffer B.
fat_dir_load_b:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI fat_dir_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_dir_load_b_err
    NOP
    LDI f_dir_bufvalid
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_dir_load_b_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_dir_step:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_dir_active
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fat_dir_step_loop
    NOP
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JZ fat12_dir_init
    NOP
    LDI f_root_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_idx
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_active
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LDI fat_dir_step_loop
    MOV PC, R0
    NOP
; FAT12 root: a fixed directory, not a cluster chain.
fat12_dir_init:
    LSI R1, 0
    LDI f_dir_clus_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_clus_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_idx
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_active
    MOV R2, R0
    LSI R1, 1
    STS R1, CS, R2
    LDI fat_dir_step_loop
    MOV PC, R0
    NOP

fat_dir_step_loop:
    LDI f_dir_idx
    MOV R2, R0
    LDS R1, CS, R2
    LDI 16
    MOV R3, R0
    CMP R1, R3
    JC fat_dir_step_have
    NOP
    LSI R1, 0
    LDI f_dir_idx
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_sec
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R3, CS, R2
    LDI 12
    MOV R4, R0
    CMP R3, R4
    JZ fat12_dir_advance
    NOP
    LDI f_spc
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JC fat_dir_step_newsec
    NOP
    ; next cluster in the root chain
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_get
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fdir_err_skip_0
    NOP
    MOV R12, R0
    LDI fat_dir_step_err
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fdir_err_skip_0:
    NOP
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_dir_step_nextok
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 8
    MOV R3, R0
    ADD R1, R3
    JNC fdir_end_skip_1
    NOP
    MOV R12, R0
    LDI fat_dir_step_end
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fdir_end_skip_1:
fat_dir_step_nextok:
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JNZ fdir_err_skip_1
    NOP
    MOV R12, R0
    LDI fat_dir_step_err
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fdir_err_skip_1:
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_dir_step_newsec
    MOV PC, R0
    NOP
fat12_dir_advance:
    LDI f_root_secs
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JC fat_dir_step_newsec
    NOP
    LDI fat_dir_step_end
    MOV PC, R0
    NOP

fat_dir_step_newsec:
    LDI f_dir_bufvalid
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
fat_dir_step_have:
    LDI f_dir_bufvalid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fat_dir_step_bufok
    NOP
    LDI fat_dir_load_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fdir_err_skip_2
    NOP
    MOV R12, R0
    LDI fat_dir_step_err
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fdir_err_skip_2:
    NOP
fat_dir_step_bufok:
    LDI f_dir_idx
    MOV R2, R0
    LDS R1, CS, R2
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI f_ent_off
    MOV R2, R0
    STS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDS R1, DS, R3
    AND R1, R1
    JZ fat_dir_step_end
    NOP
    LDI f_dir_idx
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDS R2, DS, R3
    LDI 0xE5
    MOV R1, R0
    CMP R2, R1
    JZ fat_dir_step_loop
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, 11
    LDS R2, DS, R3
    LDI 0x0F
    MOV R1, R0
    CMP R2, R1
    JZ fat_dir_step_loop
    NOP
    LDI 0x08
    MOV R1, R0
    AND R2, R1
    JNZ fat_dir_step_loop
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, 11
    LDS R2, DS, R3
    LDI f_ent_attr
    MOV R1, R0
    STS R2, CS, R1
    LDI 0x10
    MOV R1, R0
    AND R2, R1
    JNZ fat_dir_step_loop
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_clus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ; cluster is split: hi at +20, lo at +26
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 26
    ADD R3, R0
    LDS R8, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R8, R2
    LDI f_ent_clus_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 20
    ADD R3, R0
    LDS R8, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R8, R2
    LDI f_ent_clus_hi
    MOV R2, R0
    STS R8, CS, R2
    ; size at +28
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 28
    ADD R3, R0
    LDS R8, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R8, R2
    LDI f_ent_size_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 30
    ADD R3, R0
    LDS R8, DS, R3
    ADD R3, 1
    LDS R2, DS, R3
    SL R2, 8
    OR R8, R2
    LDI f_ent_size_hi
    MOV R2, R0
    STS R8, CS, R2
    ; copy the 11-byte name
    LSI R7, 0
fat_dir_step_name:
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, R7
    LDS R2, DS, R3
    LDI f_ent_name
    MOV R3, R0
    ADD R3, R7
    STS R2, CS, R3
    ADD R7, 1
    LDI 11
    MOV R3, R0
    CMP R7, R3
    JC fat_dir_step_name
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_dir_step_end:
    LDI f_dir_active
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_dir_step_err:
    LSI R0, 2
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_name_eq: compare f_name with f_ent_name. R4 = 0 equal, 1 differ.
fat_name_eq:
    LSI R7, 0
fat_name_eq_loop:
    LDI f_name
    MOV R2, R0
    ADD R2, R7
    LDS R1, CS, R2
    LDI f_ent_name
    MOV R3, R0
    ADD R3, R7
    LDS R2, CS, R3
    CMP R1, R2
    JNZ fat_name_eq_no
    NOP
    ADD R7, 1
    LDI 11
    MOV R3, R0
    CMP R7, R3
    JC fat_name_eq_loop
    NOP
    LSI R4, 0
    JMP LR
    NOP
fat_name_eq_no:
    LSI R4, 1
    JMP LR
    NOP

; fat_lookup: scan root for f_name. 0 found, 1 not found, 2 error.
fat_lookup:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_dir_active
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
fat_lookup_loop:
    LDI fat_dir_step
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_lookup_exit
    NOP
    LDI fat_name_eq
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fat_lookup_found
    NOP
    MOV R12, R0
    LDI fat_lookup_loop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_lookup_found:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_lookup_exit:
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JZ fat_lookup_ret
    NOP
    LSI R0, 1
fat_lookup_ret:
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_norm_name: R7 = NUL-terminated name in caller DS.
; Fills f_name (11 space-padded cells). R4 = 0 ok, 1 invalid.
fat_norm_name:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_name_bad
    MOV R2, R0
    STS R7, CS, R2
    LDI f_caller_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS ES, R3
    ; space-pad f_name
    LSI R7, 0
    LDI 0x20
    MOV R1, R0
fat_norm_pad:
    LDI f_name
    MOV R2, R0
    ADD R2, R7
    STS R1, CS, R2
    ADD R7, 1
    LDI 11
    MOV R3, R0
    CMP R7, R3
    JC fat_norm_pad
    NOP
    ; parse
    LSI R7, 0
    LSI R8, 0
    LSI R4, 0
    LDI f_name_bad
    MOV R2, R0
    LDS R9, CS, R2
fat_norm_char:
    LDS R1, ES, R9
    ADD R9, 1
    AND R1, R1
    JZ fat_norm_end
    NOP
    LDI 0x2E
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_dot
    NOP
    ; reject control/space and forbidden characters
    LDI 0x21
    MOV R3, R0
    CMP R1, R3
    JC fat_norm_bad
    NOP
    LDI 0x22
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x2A
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x2F
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x3A
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x3C
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x3E
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x3F
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x5C
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    LDI 0x7C
    MOV R3, R0
    CMP R1, R3
    JZ fat_norm_bad
    NOP
    ; lowercase -> uppercase
    LDI 0x61
    MOV R3, R0
    CMP R1, R3
    JC fat_norm_store
    NOP
    LDI 0x7B
    MOV R3, R0
    CMP R1, R3
    JNC fat_norm_store
    NOP
    LDI 0x20
    MOV R3, R0
    SUB R1, R3
fat_norm_store:
    AND R8, R8
    JNZ fat_norm_store_ext
    NOP
    LDI 8
    MOV R3, R0
    CMP R7, R3
    JNC fat_norm_bad
    NOP
    MOV R12, R0
    LDI fat_norm_put
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_norm_store_ext:
    LDI 11
    MOV R3, R0
    CMP R7, R3
    JNC fat_norm_bad
    NOP
fat_norm_put:
    LDI f_name
    MOV R2, R0
    ADD R2, R7
    STS R1, CS, R2
    ADD R7, 1
    MOV R12, R0
    LDI fat_norm_char
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_norm_dot:
    AND R8, R8
    JNZ fat_norm_bad
    NOP
    AND R7, R7
    JZ fat_norm_bad
    NOP
    LSI R7, 8
    LSI R8, 1
    MOV R12, R0
    LDI fat_norm_char
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_norm_end:
    AND R7, R7
    JZ fat_norm_bad
    NOP
    LSI R4, 0
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_norm_bad:
    LSI R4, 1
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_a2e:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_e_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_e_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

; fat_zero_clus: f_d = cluster; zero every sector of it using buffer A.
; R0 = 0 ok / 1 error.
fat_zero_clus:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI FAT_BUF_A
    MOV R3, R0
    LSI R7, 0
fat_zero_fill:
    LSI R1, 0
    STS R1, DS, R3
    ADD R3, 1
    ADD R7, 1
    LDI 512
    MOV R1, R0
    CMP R7, R1
    JC fat_zero_fill
    NOP
    LSI R7, 0
fat_zero_sec:
    LDI f_d_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_clus_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_b_lo
    MOV R2, R0
    STS R7, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_zero_err
    NOP
    ADD R7, 1
    LDI f_spc
    MOV R2, R0
    LDS R1, CS, R2
    CMP R7, R1
    JC fat_zero_sec
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_zero_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_dir_scan_free: find a free 32-byte slot in the root directory.
; On success f_free_found = 1 and f_free_lba/f_free_off hold its location.
; If the chain ends first, a new cluster is appended to the root and its
; first slot is used.  R0 = 0 ok / 1 error.
fat_dir_scan_free:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 0
    LDI f_free_found
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_dir_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JZ fat_scan_fat12_init
    NOP
    LDI f_root_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_scan_sec
    MOV PC, R0
    NOP
fat_scan_fat12_init:
    LSI R1, 0
    LDI f_dir_clus_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_clus_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
fat_scan_sec:
    LDI f_dir_bufvalid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fat_scan_sec_ok
    NOP
    LDI fat_dir_load_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_scan_err
    NOP
fat_scan_sec_ok:
    LSI R7, 0
fat_scan_ent:
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDS R2, DS, R3
    AND R2, R2
    JZ fat_scan_found_here
    NOP
    LDI 0xE5
    MOV R1, R0
    CMP R2, R1
    JZ fat_scan_found_here
    NOP
    ADD R7, 1
    LDI 16
    MOV R3, R0
    CMP R7, R3
    JC fat_scan_ent
    NOP
    LDI f_dir_sec
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    LDI f_bits
    MOV R2, R0
    LDS R3, CS, R2
    LDI 12
    MOV R4, R0
    CMP R3, R4
    JZ fat_scan_fat12_adv
    NOP
    LDI f_spc
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JC fat_scan_nextsec
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_get
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_scan_err
    NOP
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_scan_chain_ok
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 8
    MOV R3, R0
    ADD R1, R3
    JC fat_scan_extend
    NOP
fat_scan_chain_ok:
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_dir_sec
    MOV R2, R0
    STS R1, CS, R2
fat_scan_fat12_adv:
    LDI f_root_secs
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JC fat_scan_nextsec
    NOP
    LDI fat_scan_err
    MOV PC, R0
    NOP

fat_scan_nextsec:
    LDI f_dir_bufvalid
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_scan_sec
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_scan_found_here:
    ; f_free_off first: fat_dir_lba clobbers R7
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI f_free_off
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_dir_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 1
    LDI f_free_found
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_scan_extend:
    ; f_dir_clus is the last cluster of the root chain
    LDI fat_alloc
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_scan_err
    NOP
    LDI fat_val2e
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_e2d
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_zero_clus
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_scan_err
    NOP
    ; link the old last cluster to the new one
    LDI f_dir_clus_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_set
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_scan_err
    NOP
    ; free slot = first sector of the new cluster
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_clus_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_free_off
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 1
    LDI f_free_found
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

fat_scan_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_create_entry: write f_name into the slot chosen by fat_dir_scan_free.
; The new entry has attr 0x20, cluster 0 and size 0.  The location is left
; in f_ent_lba/f_ent_off.  R0 = 0 ok / 1 error.
fat_create_entry:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_create_err
    NOP
    LDI f_free_off
    MOV R2, R0
    LDS R7, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    LSI R8, 0
fat_create_zero:
    LSI R1, 0
    STS R1, DS, R3
    ADD R3, 1
    ADD R8, 1
    LDI 32
    MOV R1, R0
    CMP R8, R1
    JC fat_create_zero
    NOP
    LSI R8, 0
fat_create_name:
    LDI f_name
    MOV R2, R0
    ADD R2, R8
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    ADD R3, R8
    STS R1, DS, R3
    ADD R8, 1
    LDI 11
    MOV R1, R0
    CMP R8, R1
    JC fat_create_name
    NOP
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    ADD R3, 11
    LDI f_new_attr
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_create_err
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ent_off
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_ent_clus_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_clus_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_size_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_size_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_create_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_update_entry: copy f_ent_clus and f_ent_size into the entry at
; f_ent_lba/f_ent_off.  R0 = 0 ok / 1 error.
fat_update_entry:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_update_err
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R7, CS, R2
    ; attr byte at +11 (creates/overwrites keep the requested attribute)
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    LDI 11
    ADD R3, R0
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    ; cluster hi at +20
    LDI 20
    ADD R3, R0
    LDI f_ent_clus_hi
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDI f_ent_clus_hi
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    STS R1, DS, R3
    ; keep base in R7, recompute
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    LDI 26
    ADD R3, R0
    LDI f_ent_clus_lo
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDI f_ent_clus_lo
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    STS R1, DS, R3
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    LDI 28
    ADD R3, R0
    LDI f_ent_size_lo
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDI f_ent_size_lo
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    STS R1, DS, R3
    ADD R3, 1
    LDI f_ent_size_hi
    MOV R2, R0
    LDS R1, CS, R2
    STS R1, DS, R3
    ADD R3, 1
    LDI f_ent_size_hi
    MOV R2, R0
    LDS R1, CS, R2
    SR R1, 8
    STS R1, DS, R3
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_update_err
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_update_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_prev_sector: f_free_lba = target root-directory sector.
; Sets f_val = the sector before it, or 0 when the target is the first.
fat_prev_sector:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LSI R1, 0
    LDI f_c_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_c_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_root_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_b2a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_a2e
    MOV R5, R0
    LINK
    JMP R5
    NOP
fat_prev_clus:
    LSI R7, 0
fat_prev_sec:
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_clus_lba
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_b_lo
    MOV R2, R0
    STS R7, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI fat_add32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_cmp32
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fat_prev_found
    NOP
    LDI fat_a2c
    MOV R5, R0
    LINK
    JMP R5
    NOP
    ADD R7, 1
    LDI f_spc
    MOV R2, R0
    LDS R1, CS, R2
    CMP R7, R1
    JC fat_prev_sec
    NOP
    LDI f_e_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_fat_get
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_prev_none
    NOP
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fat_prev_nextclus
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 8
    MOV R3, R0
    ADD R1, R3
    JC fat_prev_none
    NOP
fat_prev_nextclus:
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_e_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_prev_clus
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_prev_found:
    LDI fat_c2a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_a2val
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_prev_none:
    LSI R1, 0
    LDI f_val_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_val_hi
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; fat_mark_deleted: mark the entry at f_ent_lba/f_ent_off (and the LFNs
; immediately before it) as deleted.  R0 = 0 ok / 1 error.
fat_mark_deleted:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R7, CS, R2
    SR R7, 1
    SR R7, 1
    SR R7, 1
    SR R7, 1
    SR R7, 1
    ; fat_read_b/fat_write_b use R7 as the sector-buffer pointer, so keep the
    ; entry index in a cell across both calls.
    LDI f_mark_idx
    MOV R2, R0
    STS R7, CS, R2
    ; load the sector and mark the short entry
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_mark_err
    NOP
    LDI f_mark_idx
    MOV R2, R0
    LDS R7, CS, R2
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 0xE5
    MOV R1, R0
    STS R1, DS, R3
    SUB R7, 1
fat_mark_back:
    AND R7, R7
    JN fat_mark_write
    NOP
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, 11
    LDS R2, DS, R3
    LDI 0x0F
    MOV R1, R0
    CMP R2, R1
    JNZ fat_mark_write
    NOP
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 0xE5
    MOV R1, R0
    STS R1, DS, R3
    SUB R7, 1
    MOV R12, R0
    LDI fat_mark_back
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_mark_write:
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_mark_err
    NOP
    ; did the run reach index 0?  If so it may continue one sector back.
    LDI f_mark_idx
    MOV R2, R0
    LDS R7, CS, R2
    AND R7, R7
    JNN fat_mark_done
    NOP
    ; A FAT12 root is a fixed region: sector 0 has nothing before it.
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JNZ fat_mark_prev_sector
    NOP
    LDI f_dir_sec
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fat_mark_done
    NOP
fat_mark_prev_sector:
    LDI fat_prev_sector
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_mark_err
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JZ fat_mark_done
    NOP
    LDI f_val_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_read_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_mark_err
    NOP
    LSI R7, 15
fat_mark_prev:
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, 11
    LDS R2, DS, R3
    LDI 0x0F
    MOV R1, R0
    CMP R2, R1
    JNZ fat_mark_write2
    NOP
    MOV R1, R7
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    SL R1, 1
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 0xE5
    MOV R1, R0
    STS R1, DS, R3
    SUB R7, 1
    AND R7, R7
    JN fat_mark_write2
    NOP
    MOV R12, R0
    LDI fat_mark_prev
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_mark_write2:
    LDI f_free_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI fat_write_b
    MOV R5, R0
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fat_mark_err
    NOP
fat_mark_done:
    LSI R0, 0
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP
fat_mark_err:
    LSI R0, 1
    MOV R12, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R12
    MOV PC, R5
    NOP

; ---- error codes ------------------------------------------
.equ FAT_OK, 0
.equ FAT_ENOCARD, 1
.equ FAT_EMOUNT, 2
.equ FAT_ELAYOUT, 3
.equ FAT_ENAME, 4
.equ FAT_ENOTFOUND, 5
.equ FAT_ESTATE, 6
.equ FAT_EFULL, 7
.equ FAT_EIO, 8
.equ FAT_ERO, 9
.equ FAT_EEXIST, 10

; ---- pair copies for the handle ---------------------------
fat_val2h:
    LDI f_val_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_clus_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_clus_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_a2h:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_clus_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_clus_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_h2a:
    LDI f_h_clus_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_h_clus_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_val2hstart:
    LDI f_val_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_start_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_val_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_start_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

fat_a2hstart:
    LDI f_a_lo
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_start_lo
    MOV R2, R0
    STS R8, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R8, CS, R2
    LDI f_h_start_hi
    MOV R2, R0
    STS R8, CS, R2
    JMP LR
    NOP

; ---- caller memory moves ----------------------------------
; fat_copy_to_caller: R7 = count, R8 = buffer-A offset, f_out = dest.
; ES must already select the caller's DS.
fat_copy_to_caller:
    LSI R9, 0
fctc_loop:
    CMP R9, R7
    JNC fctc_done
    NOP
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R8
    ADD R3, R9
    LDS R1, DS, R3
    LDI f_out
    MOV R2, R0
    LDS R3, CS, R2
    ADD R3, R9
    STS R1, ES, R3
    ADD R9, 1
    MOV R10, R0
    LDI fctc_loop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fctc_done:
    LDI f_out
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, R7
    STS R1, CS, R2
    JMP LR
    NOP

; fat_copy_from_caller: R7 = count, R8 = buffer-A offset, f_out = source.
fat_copy_from_caller:
    LSI R9, 0
fcfc_loop:
    CMP R9, R7
    JNC fcfc_done
    NOP
    LDI f_out
    MOV R2, R0
    LDS R3, CS, R2
    ADD R3, R9
    LDS R1, ES, R3
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R8
    ADD R3, R9
    STS R1, DS, R3
    ADD R9, 1
    MOV R10, R0
    LDI fcfc_loop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fcfc_done:
    LDI f_out
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, R7
    STS R1, CS, R2
    JMP LR
    NOP

; ---- cluster walk for the handle --------------------------
; fat_h_advance: move from the current cluster to the next.  In write
; mode an end-of-chain allocates and links a new cluster; in read mode
; it is a bad chain.  R0 = 0 ok, else code.
fat_h_advance:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_fat_get
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fha_err
    NOP
    LDI f_val_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x0FFF
    MOV R3, R0
    CMP R1, R3
    JNZ fha_not_eoc
    NOP
    LDI f_val_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI 8
    MOV R3, R0
    ADD R1, R3
    JC fha_eoc
    NOP
fha_not_eoc:
    MOV R12, R0
    LDI fat_val2a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LSI R1, 2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_cmp32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JZ fha_err
    NOP
    MOV R12, R0
    LDI fat_val2a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_maxclus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_b
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_cmp32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JZ fha_err
    NOP
    MOV R12, R0
    LDI fat_val2h
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fha_eoc:
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fha_err
    NOP
    MOV R12, R0
    LDI fat_alloc
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fha_full
    NOP
    MOV R12, R0
    LDI fat_val2e
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_e_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_b
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_fat_set
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fha_err
    NOP
    LDI f_e_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_a2h
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fha_err:
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fha_full:
    LSI R0, FAT_EFULL
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- two-handle helpers ------------------------------------
; The active handle lives in f_h_valid..f_h_err. The other handle's 20 cells
; are kept in f_h0/f_h1; a switch copies 20 cells, cheap compared with card
; I/O. Handles are 0 and 1.
fat_h_save:                 ; R1 = handle, copy active -> f_h0/f_h1
    AND R1, R1
    JNZ fhs_one
    NOP
    LDI f_h0
    MOV R3, R0
    LDI fhs_go
    MOV PC, R0
    NOP
fhs_one:
    LDI f_h1
    MOV R3, R0
fhs_go:
    LDI f_h_valid
    MOV R7, R0
    LSI R8, 0
fhs_loop:
    LDS R4, CS, R7
    STS R4, CS, R3
    ADD R7, 1
    ADD R3, 1
    ADD R8, 1
    LDI 20
    MOV R4, R0
    CMP R8, R4
    JC fhs_loop
    NOP
    JMP LR
    NOP

fat_h_load:                 ; R1 = handle, copy f_h0/f_h1 -> active
    AND R1, R1
    JNZ fhl_one
    NOP
    LDI f_h0
    MOV R7, R0
    LDI fhl_go
    MOV PC, R0
    NOP
fhl_one:
    LDI f_h1
    MOV R7, R0
fhl_go:
    LDI f_h_valid
    MOV R3, R0
    LSI R8, 0
fhl_loop:
    LDS R4, CS, R7
    STS R4, CS, R3
    ADD R7, 1
    ADD R3, 1
    ADD R8, 1
    LDI 20
    MOV R4, R0
    CMP R8, R4
    JC fhl_loop
    NOP
    JMP LR
    NOP

; R1 = handle. R0 = 0 when it is open, else FAT_ESTATE.
fat_h_select:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_sel_h
    MOV R2, R0
    STS R1, CS, R2
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JC fsel_range
    NOP
    LSI R10, FAT_ESTATE
    LDI fsel_done
    MOV PC, R0
    NOP
fsel_range:
    LDI f_h_active
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ fsel_switch
    NOP
    LDI f_h_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fsel_bad
    NOP
    LSI R10, 0
    LDI fsel_done
    MOV PC, R0
    NOP
fsel_switch:
    LDI f_h_active
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_save
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_sel_h
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_load
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_sel_h
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_active
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fsel_bad
    NOP
    LSI R10, 0
    LDI fsel_done
    MOV PC, R0
    NOP
fsel_bad:
    LSI R10, FAT_ESTATE
fsel_done:
    MOV R0, R10
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    LINK
    JMP R5
    NOP

; R0 = a free handle 0/1, or -1 when both are open.
fat_h_pick:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_h_active
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_save
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h0
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fpick_zero
    NOP
    LDI f_h1
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fpick_one
    NOP
    LSI R10, -1
    LDI fpick_done
    MOV PC, R0
    NOP
fpick_zero:
    LSI R1, 0
    LSI R10, 0
    LDI fpick_go
    MOV PC, R0
    NOP
fpick_one:
    LSI R1, 1
    LSI R10, 1
    LDI fpick_go
    MOV PC, R0
    NOP
fpick_go:
    LDI f_sel_h
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_h_load
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_sel_h
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_active
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_h_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_sel_h
    MOV R2, R0
    LDS R10, CS, R2
fpick_done:
    MOV R0, R10
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    LINK
    JMP R5
    NOP

; ---- open -------------------------------------------------
; R1 = NUL-terminated name in caller DS; R4 = 0 read, 1 write/truncate.
fat_open:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    ; R4 = mode | (new_attr << 8). Keep the low byte as the read/write mode
    ; and the high byte as the attribute for creates/overwrites (0 -> 0x20).
    LDI 0x00FF
    MOV R3, R0
    MOV R1, R4
    AND R1, R3
    LDI f_pick_mode
    MOV R2, R0
    STS R1, CS, R2
    MOV R1, R4
    SR R1, 8
    AND R1, R1
    LDI f_req_attr
    MOV R2, R0
    STS R1, CS, R2
    MOV R1, R4
    SR R1, 8
    AND R1, R1
    JNZ fopen_attr_have
    NOP
    LDI 0x20
    MOV R1, R0
fopen_attr_have:
    LDI f_new_attr
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fopen_go
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_go:
    MOV R12, R0
    LDI fat_h_pick
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R4, R0
    LSI R3, -1
    CMP R4, R3
    JNZ fopen_have
    NOP
    LSI R0, FAT_EFULL
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_have:
    LDI f_pick_mode
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_mode
    MOV R2, R0
    STS R1, CS, R2
    LDI f_y
    MOV R2, R0
    LDS R7, CS, R2
    MOV R12, R0
    LDI fat_norm_name
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fopen_norm_ok
    NOP
    LSI R0, FAT_ENAME
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_norm_ok:
    MOV R12, R0
    LDI fat_lookup
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fopen_notfound
    NOP
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fopen_fill
    NOP
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x10
    MOV R3, R0
    AND R1, R3
    JZ fopen_not_dir
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_not_dir:
    ; Existing file opened for write: a nonzero requested attribute replaces
    ; the entry's attribute; otherwise keep the attribute found in the dir.
    LDI f_req_attr
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fopen_attr_explicit
    NOP
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_new_attr
    MOV R2, R0
    STS R1, CS, R2
    LDI fopen_attr_done
    MOV PC, R0
    NOP
fopen_attr_explicit:
    LDI f_new_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ent_attr
    MOV R2, R0
    STS R1, CS, R2
fopen_attr_done:
    LDI f_ent_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_clus_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_a_lo
    MOV R2, R0
    LDS R3, CS, R2
    OR R3, R1
    JZ fopen_zero_entry
    NOP
    LDI f_bits
    MOV R2, R0
    LDS R1, CS, R2
    LDI 12
    MOV R3, R0
    CMP R1, R3
    JZ fopen_zero_entry
    NOP
    MOV R12, R0
    LDI fat_free_chain
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fopen_zero_entry
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_zero_entry:
    LSI R1, 0
    LDI f_ent_clus_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_clus_hi
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_size_lo
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_size_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_update_entry
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fopen_fill
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_notfound:
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ fopen_maybe_create
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_maybe_create:
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fopen_create
    NOP
    LSI R0, FAT_ENOTFOUND
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_create:
    MOV R12, R0
    LDI fat_dir_scan_free
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fopen_create2
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_create2:
    MOV R12, R0
    LDI fat_create_entry
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fopen_fill
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fopen_fill:
    LSI R1, 1
    LDI f_h_valid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_new_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ent_attr
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_a2hstart
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_a2h
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_rem_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LSI R1, 0
    LDI f_h_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_dirty
    MOV R2, R0
    STS R1, CS, R2
    LDI f_ent_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_entry_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_entry_off
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- close ------------------------------------------------
fat_close:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI f_close_h
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_select
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fclose_selected
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fclose_selected:
    LDI f_h_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fclose_go
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fclose_go:
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fclose_invalidate
    NOP
    LDI f_h_entry_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_entry_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ent_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_start_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_update_entry
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fclose_err
    NOP
    MOV R12, R0
    LDI fat_fsinfo_touch
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
fclose_invalidate:
    LSI R1, 0
    LDI f_h_valid
    MOV R2, R0
    STS R1, CS, R2
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fclose_err:
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- read -------------------------------------------------
; R1 = req { handle, dst, len }
fat_read:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fread_mounted
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_mounted:
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_y
    MOV R2, R0
    LDS R7, CS, R2
    LDS R1, ES, R7
    LDI f_x
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_out
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_rn
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_select
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fsel_read_ok
    NOP
    LDI fread_notopen
    MOV PC, R0
    NOP
fsel_read_ok:
    LDI f_h_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fread_valid
    NOP
    MOV R10, R0
    LDI fread_notopen
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_valid:
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ fread_mode_ok
    NOP
    MOV R10, R0
    LDI fread_notopen
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_mode_ok:
fread_h_ok:
    LSI R1, 0
    LDI f_rk
    MOV R2, R0
    STS R1, CS, R2
fread_loop:
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fread_have_n
    NOP
    MOV R10, R0
    LDI fread_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_have_n:
    LDI f_h_rem_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_rem_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JNZ fread_have_rem
    NOP
    MOV R10, R0
    LDI fread_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_have_rem:
    LDI f_h_rem_hi
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fread_nocap
    NOP
    LDI f_h_rem_lo
    MOV R2, R0
    LDS R3, CS, R2
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    CMP R1, R3
    JC fread_nocap
    NOP
    STS R3, CS, R2
fread_nocap:
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_spc
    MOV R3, R0
    LDS R2, CS, R3
    CMP R1, R2
    JC fread_sec_ok
    NOP
    LSI R1, 0
    LDI f_h_sec
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_h_advance
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fread_adv_err
    NOP
fread_sec_ok:
    LDI f_h_bufvalid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fread_bufok
    NOP
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_clus_lba
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_add32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_read_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fread_ioerr
    NOP
    LSI R1, 1
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
fread_bufok:
    LDI f_h_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI 512
    MOV R3, R0
    SUB R3, R1
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    CMP R3, R1
    JNC fread_chunk_n
    NOP
    MOV R1, R3
fread_chunk_n:
    LDI f_rj
    MOV R2, R0
    STS R1, CS, R2
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_rj
    MOV R2, R0
    LDS R7, CS, R2
    LDI f_h_off
    MOV R2, R0
    LDS R8, CS, R2
    MOV R12, R0
    LDI fat_copy_to_caller
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_h_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    ADD R1, R4
    LDI 512
    MOV R3, R0
    CMP R1, R3
    JNZ fread_partial
    NOP
    LSI R1, 0
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    MOV R10, R0
    LDI fread_adv_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_partial:
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
fread_adv_done:
    LDI f_rk
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    ADD R1, R4
    STS R1, CS, R2
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    SUB R1, R4
    STS R1, CS, R2
    LDI f_h_rem_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_rj
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_sub32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_rem_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fread_loop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_adv_err:
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_done:
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_notopen:
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fread_ioerr:
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- write ------------------------------------------------
; R1 = req { handle, src, len }
fat_write:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fwrite_mounted
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_mounted:
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_y
    MOV R2, R0
    LDS R7, CS, R2
    LDS R1, ES, R7
    LDI f_x
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_out
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_rn
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_x
    MOV R2, R0
    LDS R1, CS, R2
    MOV R12, R0
    LDI fat_h_select
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fsel_write_ok
    NOP
    LDI fwrite_notopen
    MOV PC, R0
    NOP
fsel_write_ok:
    LDI f_h_valid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fwrite_valid
    NOP
    MOV R10, R0
    LDI fwrite_notopen
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_valid:
    LDI f_h_mode
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fwrite_mode_ok
    NOP
    MOV R10, R0
    LDI fwrite_notopen
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_mode_ok:
fwrite_h_ok:
    LSI R1, 0
    LDI f_rk
    MOV R2, R0
    STS R1, CS, R2
fwrite_loop:
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fwrite_have_n
    NOP
    MOV R10, R0
    LDI fwrite_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_have_n:
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_a_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_a_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JNZ fwrite_have_clus
    NOP
    MOV R12, R0
    LDI fat_alloc
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fwrite_alloc_ok_x
    NOP
    MOV R10, R0
    LDI fwrite_full
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_alloc_ok_x:
    MOV R12, R0
    LDI fat_val2h
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_start_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_h_start_hi
    MOV R2, R0
    LDS R3, CS, R2
    OR R1, R3
    JNZ fwrite_start_ok
    NOP
    MOV R12, R0
    LDI fat_h2a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_a2hstart
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
fwrite_start_ok:
    LSI R1, 0
    LDI f_h_sec
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
fwrite_have_clus:
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_spc
    MOV R3, R0
    LDS R2, CS, R3
    CMP R1, R2
    JC fwrite_sec_ok
    NOP
    LSI R1, 0
    LDI f_h_sec
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_h_advance
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fwrite_adv_ok_x
    NOP
    MOV R10, R0
    LDI fwrite_adv_err
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_adv_ok_x:
fwrite_sec_ok:
    LDI f_h_bufvalid
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fwrite_bufok
    NOP
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_clus_lba
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_add32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_read_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fwrite_ioerr
    NOP
    LSI R1, 1
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
fwrite_bufok:
    LDI f_h_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI 512
    MOV R3, R0
    SUB R3, R1
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    CMP R3, R1
    JNC fwrite_chunk_n
    NOP
    MOV R1, R3
fwrite_chunk_n:
    LDI f_rj
    MOV R2, R0
    STS R1, CS, R2
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_rj
    MOV R2, R0
    LDS R7, CS, R2
    LDI f_h_off
    MOV R2, R0
    LDS R8, CS, R2
    MOV R12, R0
    LDI fat_copy_from_caller
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_h_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_clus_lba
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_val_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_add32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_write_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fwrite_ioerr
    NOP
    LDI f_h_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    ADD R1, R4
    LDI 512
    MOV R3, R0
    CMP R1, R3
    JNZ fwrite_partial
    NOP
    LSI R1, 0
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_bufvalid
    MOV R2, R0
    STS R1, CS, R2
    LDI f_h_sec
    MOV R2, R0
    LDS R1, CS, R2
    ADD R1, 1
    STS R1, CS, R2
    MOV R10, R0
    LDI fwrite_adv_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_partial:
    LDI f_h_off
    MOV R2, R0
    STS R1, CS, R2
fwrite_adv_done:
    LDI f_h_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_rj
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_b_lo
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 0
    LDI f_b_hi
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_add32
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_h_size_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_rk
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    ADD R1, R4
    STS R1, CS, R2
    LDI f_rn
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_rj
    MOV R3, R0
    LDS R4, CS, R3
    SUB R1, R4
    STS R1, CS, R2
    MOV R10, R0
    LDI fwrite_loop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_adv_err:
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_done:
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_notopen:
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_full:
    LSI R0, FAT_EFULL
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fwrite_ioerr:
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- delete -----------------------------------------------
fat_delete:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fdel_go
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_go:
    LDI f_y
    MOV R2, R0
    LDS R7, CS, R2
    MOV R12, R0
    LDI fat_norm_name
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fdel_norm
    NOP
    LSI R0, FAT_ENAME
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_norm:
    MOV R12, R0
    LDI fat_lookup
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fdel_lookup_fail
    NOP
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x10
    MOV R3, R0
    AND R1, R3
    JZ fdel_not_dir
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_not_dir:
    LDI f_ent_clus_lo
    MOV R6, R0
    MOV R12, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_clus_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_a_lo
    MOV R2, R0
    LDS R3, CS, R2
    OR R3, R1
    JZ fdel_mark
    NOP
    MOV R12, R0
    LDI fat_free_chain
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fdel_mark
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_mark:
    MOV R12, R0
    LDI fat_mark_deleted
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fdel_touch
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_touch:
    MOV R12, R0
    LDI fat_fsinfo_touch
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    ; Delete has no handle close to flush the write-back cache.
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_lookup_fail:
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ fdel_notfound
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fdel_notfound:
    LSI R0, FAT_ENOTFOUND
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- rename -------------------------------------------------
; R1 = req { oldZ, newZ }. R0 = 0 ok, else FAT_E*.
fat_rename:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ fren_go
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_go:
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_y
    MOV R2, R0
    LDS R2, CS, R2
    LDS R7, ES, R2
    MOV R12, R0
    LDI fat_norm_name
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fren_old_ok
    NOP
    LSI R0, FAT_ENAME
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_old_ok:
    MOV R12, R0
    LDI fat_lookup
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ fren_old_fail
    NOP
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    LDI 0x10
    MOV R3, R0
    AND R1, R3
    JZ fren_old_file
    NOP
    LSI R0, FAT_ESTATE
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_old_file:
    LDI f_ent_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ren_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ren_off
    MOV R2, R0
    STS R1, CS, R2
    ; the new name
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_y
    MOV R2, R0
    LDS R2, CS, R2
    ADD R2, 1
    LDS R7, ES, R2
    MOV R12, R0
    LDI fat_norm_name
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ fren_new_ok
    NOP
    LSI R0, FAT_ENAME
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_new_ok:
    MOV R12, R0
    LDI fat_lookup
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fren_new_found
    NOP
    MOV R4, R0
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JZ fren_write
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_new_found:
    LDI f_ent_lba_lo
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ren_lba_lo
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ fren_exists
    NOP
    LDI f_ent_lba_hi
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ren_lba_hi
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ fren_exists
    NOP
    LDI f_ent_off
    MOV R2, R0
    LDS R1, CS, R2
    LDI f_ren_off
    MOV R2, R0
    LDS R3, CS, R2
    CMP R1, R3
    JNZ fren_exists
    NOP
    LDI fren_write
    MOV PC, R0
    NOP
fren_exists:
    LSI R0, FAT_EEXIST
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_write:
    LDI f_ren_lba_lo
    MOV R6, R0
    LDI fat_ld_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LDI f_lba_lo
    MOV R6, R0
    LDI fat_st_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_read_b
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fren_copy_name
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_copy_name:
    LDI f_ren_off
    MOV R2, R0
    LDS R7, CS, R2
    LSI R8, 0
fren_copy_loop:
    LDI f_name
    MOV R2, R0
    ADD R2, R8
    LDS R1, CS, R2
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R7
    ADD R3, R8
    STS R1, DS, R3
    ADD R8, 1
    LDI 11
    MOV R3, R0
    CMP R8, R3
    JC fren_copy_loop
    NOP
fren_lfn:
    LDI 32
    MOV R3, R0
    CMP R7, R3
    JC fren_flush
    NOP
    MOV R1, R7
    LDI 32
    MOV R3, R0
    SUB R1, R3
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    ADD R3, 11
    LDS R2, DS, R3
    LDI 0x0F
    MOV R3, R0
    CMP R2, R3
    JNZ fren_flush
    NOP
    MOV R1, R7
    LDI 32
    MOV R3, R0
    SUB R1, R3
    LDI FAT_BUF_B
    MOV R3, R0
    ADD R3, R1
    LDI 0xE5
    MOV R1, R0
    STS R1, DS, R3
    LDI 32
    MOV R3, R0
    SUB R7, R3
    LDI fren_lfn
    MOV PC, R0
    NOP
fren_flush:
    MOV R12, R0
    LDI fat_write_b
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JZ fren_ok
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_ok:
    ; Persist the directory sector now; there is no open handle to close.
    MOV R12, R0
    LDI fat_if_flush
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_old_fail:
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ fren_notfound
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fren_notfound:
    LSI R0, FAT_ENOTFOUND
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- find -------------------------------------------------
; R1 = req { nameZ | 0, out }.  R0 = 0 entry, 1 end, else error code.
fat_find:
    LDI f_sp
    MOV R2, R0
    LDS R3, CS, R2
    ST LR, R3, 0
    ADD R3, 1
    STS R3, CS, R2
    LDI f_y
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ffind_go
    NOP
    LSI R0, FAT_EMOUNT
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_go:
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_y
    MOV R2, R0
    LDS R7, CS, R2
    LDS R1, ES, R7
    LDI f_i
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_out
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI f_i
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JZ ffind_next
    NOP
    MOV R7, R1
    LSI R1, 0
    LDI f_find_started
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_norm_name
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R4, R4
    JZ ffind_norm
    NOP
    LSI R0, FAT_ENAME
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_norm:
    MOV R12, R0
    LDI fat_lookup
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ ffind_lookup_fail
    NOP
    MOV R10, R0
    LDI ffind_emit
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_next:
    LDI f_find_started
    MOV R2, R0
    LDS R1, CS, R2
    AND R1, R1
    JNZ ffind_do_step
    NOP
    LSI R1, 0
    LDI f_dir_active
    MOV R2, R0
    STS R1, CS, R2
    LSI R1, 1
    LDI f_find_started
    MOV R2, R0
    STS R1, CS, R2
ffind_do_step:
    MOV R12, R0
    LDI fat_dir_step
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ ffind_step_end
    NOP
    MOV R10, R0
    LDI ffind_emit
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_step_end:
    LSI R1, 0
    LDI f_find_started
    MOV R2, R0
    STS R1, CS, R2
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ ffind_end
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_end:
    LSI R0, 1
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_lookup_fail:
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JNZ ffind_notfound
    NOP
    LSI R0, FAT_EIO
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_notfound:
    LSI R0, FAT_ENOTFOUND
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
ffind_emit:
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_out
    MOV R2, R0
    LDS R6, CS, R2
    LSI R7, 0
ffind_copy_name:
    LDI f_ent_name
    MOV R2, R0
    ADD R2, R7
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, R7
    STS R1, ES, R3
    ADD R7, 1
    LDI 11
    MOV R1, R0
    CMP R7, R1
    JC ffind_copy_name
    NOP
    LDI f_ent_attr
    MOV R2, R0
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, 11
    STS R1, ES, R3
    LDI f_ent_clus_lo
    MOV R2, R0
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, 12
    STS R1, ES, R3
    LDI f_ent_clus_hi
    MOV R2, R0
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, 13
    STS R1, ES, R3
    LDI f_ent_size_lo
    MOV R2, R0
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, 14
    STS R1, ES, R3
    LDI f_ent_size_hi
    MOV R2, R0
    LDS R1, CS, R2
    MOV R3, R6
    ADD R3, 15
    STS R1, ES, R3
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LSI R0, 0
    MOV R10, R0
    LDI fat_pop
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ---- BDOS result helpers ----------------------------------
fat_code_result:
    AND R0, R0
    JNZ fat_code_result_err
    NOP
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
fat_code_result_err:
    MOV R1, R0
    LSI R0, -1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ============================================================
; BDOS functions 30..39: SD block layer and FAT32
; ============================================================
bdos_sd_init:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_sd_init
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; 31: R1 = request { lba_lo, lba_hi, dst }, read 512 bytes into caller DS:dst
bdos_sd_read:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R7, R1
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDS R1, ES, R7
    LDI f_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_out
    MOV R2, R0
    STS R1, CS, R2
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R12, R0
    LDI fat_read_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ bdos_sd_read_err
    NOP
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI f_out
    MOV R2, R0
    LDS R9, CS, R2
    LSI R7, 0
bdos_sd_read_copy:
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R7
    LDS R1, DS, R3
    MOV R3, R9
    ADD R3, R7
    STS R1, ES, R3
    ADD R7, 1
    LDI 512
    MOV R1, R0
    CMP R7, R1
    JC bdos_sd_read_copy
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LSI R0, 0
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdos_sd_read_err:
    LSI R1, 0
    LSI R0, 1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; 32: R1 = request { lba_lo, lba_hi, src }, write 512 bytes from caller DS:src
bdos_sd_write:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R7, R1
    LDI f_caller_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDS R1, ES, R7
    LDI f_lba_lo
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_lba_hi
    MOV R2, R0
    STS R1, CS, R2
    ADD R7, 1
    LDS R1, ES, R7
    LDI f_out
    MOV R2, R0
    STS R1, CS, R2
    LDI f_out
    MOV R2, R0
    LDS R9, CS, R2
    LSI R7, 0
bdos_sd_write_copy:
    MOV R3, R9
    ADD R3, R7
    LDS R1, ES, R3
    LDI FAT_BUF_A
    MOV R3, R0
    ADD R3, R7
    STS R1, DS, R3
    ADD R7, 1
    LDI 512
    MOV R1, R0
    CMP R7, R1
    JC bdos_sd_write_copy
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    MOV R12, R0
    LDI fat_write_a
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ bdos_sd_write_err
    NOP
    LSI R0, 0
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdos_sd_write_err:
    LSI R1, 0
    LSI R0, 1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_dev:
    LSI R3, -1
    CMP R1, R3
    JZ bdos_fat_dev_get
    NOP
    LDI f_dev
    MOV R2, R0
    STS R1, CS, R2
    LDI f_mounted
    MOV R2, R0
    LSI R1, 0
    STS R1, CS, R2
    LSI R0, 0
    LSI R1, 0
    JML R10
    NOP
bdos_fat_dev_get:
    LDI f_dev
    MOV R2, R0
    LDS R0, CS, R2
    LSI R1, 0
    JML R10
    NOP

bdos_fat_mount:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_mount
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fat_code_result
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_open:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_open
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ bdopen_err
    NOP
    LDI f_h_active
    MOV R2, R0
    LDS R0, CS, R2
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdopen_err:
    MOV R1, R0
    LSI R0, -1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_read:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_read
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ bdos_fat_read_err
    NOP
    LDI f_rk
    MOV R2, R0
    LDS R0, CS, R2
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdos_fat_read_err:
    MOV R1, R0
    LSI R0, -1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_write:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_write
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    AND R0, R0
    JNZ bdos_fat_write_err
    NOP
    LDI f_rk
    MOV R2, R0
    LDS R0, CS, R2
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdos_fat_write_err:
    MOV R1, R0
    LSI R0, -1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_close:
    LDI f_close_h
    MOV R2, R0
    STS R1, CS, R2
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_close
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fat_code_result
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_delete:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_delete
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fat_code_result
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

bdos_fat_find:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_find
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R4, R0
    LDI 2
    MOV R3, R0
    CMP R4, R3
    JC bdos_fat_find_ok
    NOP
    MOV R1, R4
    LSI R0, -1
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP
bdos_fat_find_ok:
    MOV R0, R4
    LSI R1, 0
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; 41: rename a short 8.3 entry. R1 = request { oldZ, newZ }.
; R0 = 0 ok, else FAT_E*.
bdos_fat_rename:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_rename
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; 40: check whether the mounted card is still the same volume.
; R1 = volume (0 = SD; other volumes reserved).
; R0 = 0 same, 1 changed, 2 absent/invalid.
bdos_media_check:
    MOV R12, R0
    LDI fat_enter
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R12, R0
    LDI fat_media_check
    MOV R5, R0
    MOV R0, R12
    LINK
    JMP R5
    NOP
    MOV R10, R0
    LDI fat_done
    MOV R5, R0
    MOV R0, R10
    MOV PC, R5
    NOP

; ============================================================
; BDOS 8: continuation-slice alloc/free (BF multi-slice files)
;
; R1 points at a request in the caller's DS:
;   +0  op     0 = allocate a continuation after prev
;              1 = free one continuation slice
;   +1  nameZ  NUL-terminated file name (allocation only)
;   +2  prev   slice to append after (allocation)
;              slice to free (free)
;   +3  buf    caller buffer with 2048 cells to program (allocation), or 0
;
; Allocation writes the new header with type (prev.type & 0x7f) | 0x80,
; no continuation, the same name, and programs either the caller's 2048-cell
; image or just the 8 header cells. It appends after prev and returns the new
; slice. Freeing refuses anything without the continuation bit, clears the
; header to 0xFFFF and returns 0. Errors return 0xFFFF with R1 = 9 (no free
; slice), 10 (bad argument) or 11 (not a continuation).
; ============================================================
bdos_falloc:
    LDI bd_ent
    MOV R2, R0
    STS R12, CS, R2             ; return link for fw_restore
    MVS R2, DS
    MVS R3, ES
    LDI bd_wr_ds
    MOV R4, R0
    STS R2, CS, R4
    LDI bd_wr_es
    MOV R4, R0
    STS R3, CS, R4
    MOV R7, R1                  ; request
    MVS ES, R2                  ; ES = caller DS
    LDS R3, ES, R7
    LDI bd_type
    MOV R2, R0
    STS R3, CS, R2              ; op: 1 continuation, 2 any slice
    AND R3, R3
    JZ fsa_alloc
    LDI ffa_free
    MOV PC, R0
    NOP
fsa_alloc:

    ; ---- allocation: read name, prev and buf ---------------------------
    ADD R7, 1
    LDS R3, ES, R7
    LDI bd_name
    MOV R2, R0
    STS R3, CS, R2
    ADD R7, 1
    LDS R3, ES, R7
    LDI bd_prev
    MOV R2, R0
    STS R3, CS, R2
    ADD R7, 1
    LDS R3, ES, R7
    LDI bd_slice
    MOV R2, R0
    STS R3, CS, R2              ; caller's 2048-cell buffer, or 0

    ; ---- find a free slice, scanning down from the high-water mark -----
    LDI bd_free
    MOV R2, R0
    LDS R3, CS, R2
    AND R3, R3
    JNZ fsa_have
    LDI 63
    MOV R3, R0
    STS R3, CS, R2
fsa_have:
fsa_loop:
    LDI bd_free
    MOV R2, R0
    LDS R7, CS, R2
    AND R7, R7
    JNZ fsa_go
    LDI ffa_full
    MOV PC, R0
    NOP
fsa_go:
    LDI 0x0FFF
    INV R0
    MVS DS, R0                  ; SPI registers
    LDI 0x4000
    SL R0, 1
    MVS ES, R0                  ; 0x8000: slice buffer
    LDI fsa_read_ret
    MOV R12, R0
    LSI R1, 1
    LDI slice_read
    MOV R5, R0
    JMP R5
    NOP
fsa_read_ret:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0
    LSI R2, 0
    LDS R3, DS, R2
    LSI R0, -1
    MOV R4, R0
    CMP R3, R4
    JZ fsa_found
    LDI bd_free
    MOV R2, R0
    LDS R3, CS, R2
    SUB R3, 1
    STS R3, CS, R2
    LDI fsa_loop
    MOV PC, R0
    NOP
fsa_found:
    LDI bd_free
    MOV R2, R0
    LDS R3, CS, R2
    LDI bd_new
    MOV R4, R0
    STS R3, CS, R4              ; the new slice
    SUB R3, 1
    STS R3, CS, R2              ; next candidate below it
    ; Keep fcreate's downward allocator from handing out this slice later.
    LDI bd_next
    MOV R2, R0
    LDS R3, CS, R2
    AND R3, R3
    JNZ fsa_nx
    LDI 64
    MOV R3, R0
fsa_nx:
    LDI bd_new
    MOV R4, R0
    LDS R5, CS, R4
    CMP R5, R3
    JNC fsa_nx_keep
    NOP
    STS R5, CS, R2
fsa_nx_keep:

    ; ---- read prev, derive the continuation type, link it ---------------
    LDI bd_prev
    MOV R2, R0
    LDS R7, CS, R2
    LSI R0, -1
    MOV R3, R0
    CMP R7, R3
    JNZ fsa_prev_ok
    LDI ffa_arg
    MOV PC, R0
    NOP
fsa_prev_ok:
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI fsa_prev_ret
    MOV R12, R0
    LSI R1, 1
    LDI slice_read
    MOV R5, R0
    JMP R5
    NOP
fsa_prev_ret:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0
    LSI R2, 0
    LDS R3, DS, R2
    LDI 0x007F
    MOV R4, R0
    AND R3, R4
    LDI 0x0080
    MOV R4, R0
    OR R3, R4
    LDI 0x1000
    MOV R4, R0
    OR R3, R4
    LDI 0x4000
    OR R3, R0                   ; magic 5 + continuation flag + type
    LDI bd_type
    MOV R2, R0
    STS R3, CS, R2
    LDI bd_new
    MOV R2, R0
    LDS R3, CS, R2
    LSI R2, 1
    STS R3, DS, R2              ; prev.link = new
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI bd_wr_src
    MOV R2, R0
    LSI R3, 0
    STS R3, CS, R2
    LDI bd_prev
    MOV R2, R0
    LDS R7, CS, R2              ; fd_program erases/programs slice R7
    LDI 2048
    MOV R4, R0
    LDI fsa_prev_prog
    MOV R12, R0
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI bd_wr_left
    MOV R2, R0
    STS R4, CS, R2
    LSI R1, 1
    LDI fd_program
    MOV PC, R0
    NOP
fsa_prev_prog:

    ; ---- write the new slice ------------------------------------------
    LDI bd_slice
    MOV R2, R0
    LDS R3, CS, R2
    AND R3, R3
    JZ fsa_blank
    ; caller's 2048-cell image: overwrite its header, then program it
    LDI bd_wr_ds
    MOV R2, R0
    LDS R3, CS, R2
    MVS ES, R3
    LDI bd_slice
    MOV R2, R0
    LDS R4, CS, R2
    LDI bd_type
    MOV R2, R0
    LDS R3, CS, R2
    STS R3, ES, R4
    MOV R2, R4
    ADD R2, 1
    LSI R3, -1
    STS R3, ES, R2
    LDI bd_wr_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS DS, R1
    LDI bd_slice
    MOV R2, R0
    LDS R4, CS, R2
    ADD R4, 2
    LDI fd_pack
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI bd_wr_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS ES, R1
    LDI bd_slice
    MOV R2, R0
    LDS R1, CS, R2
    LDI bd_wr_src
    MOV R2, R0
    STS R1, CS, R2
    LDI bd_new
    MOV R2, R0
    LDS R7, CS, R2              ; fd_program erases/programs slice R7
    LDI 2048
    MOV R4, R0
    LDI fsa_buf_prog
    MOV R12, R0
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI bd_wr_left
    MOV R2, R0
    STS R4, CS, R2
    LSI R1, 1
    LDI fd_program
    MOV PC, R0
    NOP
fsa_buf_prog:
    LDI ffa_ok
    MOV PC, R0
    NOP

fsa_blank:
    ; no caller image: write the header and leave the rest erased
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI bd_type
    MOV R2, R0
    LDS R3, CS, R2
    LSI R2, 0
    STS R3, ES, R2
    LSI R2, 1
    LSI R3, -1
    STS R3, ES, R2
    LDI bd_wr_ds
    MOV R2, R0
    LDS R1, CS, R2
    MVS DS, R1
    LSI R4, 2
    LDI fd_pack
    MOV R5, R0
    LINK
    JMP R5
    NOP
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI bd_wr_src
    MOV R2, R0
    LSI R3, 0
    STS R3, CS, R2
    LDI bd_new
    MOV R2, R0
    LDS R7, CS, R2              ; fd_program erases/programs slice R7
    LDI 8
    MOV R4, R0
    LDI fsa_blank_prog
    MOV R12, R0
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI bd_wr_left
    MOV R2, R0
    STS R4, CS, R2
    LSI R1, 1
    LDI fd_program
    MOV PC, R0
    NOP
fsa_blank_prog:
    LDI ffa_ok
    MOV PC, R0
    NOP

    ; ---- free: refuse the first slice, clear the header ----------------
ffa_free:
    ADD R7, 1
    ADD R7, 1
    LDS R3, ES, R7
    LDI bd_slice
    MOV R2, R0
    STS R3, CS, R2
    LDI 64
    MOV R4, R0
    CMP R3, R4
    JNC ffa_arg
    AND R3, R3
    JZ ffa_arg
    MOV R7, R3
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI ffa_read_ret
    MOV R12, R0
    LSI R1, 1
    LDI slice_read
    MOV R5, R0
    JMP R5
    NOP
ffa_read_ret:
    LDI 0x4000
    SL R0, 1
    MVS DS, R0
    LDI bd_type
    MOV R2, R0
    LDS R3, CS, R2
    LDI 2
    MOV R4, R0
    CMP R3, R4
    JZ ffa_clear
    NOP
    LSI R2, 0
    LDS R3, DS, R2
    LDI 0x0080
    MOV R4, R0
    AND R3, R4
    JZ ffa_type
    NOP
ffa_clear:
    LSI R2, 0
    LSI R3, -1
    STS R3, DS, R2
    LDI 0x4000
    SL R0, 1
    MVS ES, R0
    LDI bd_wr_src
    MOV R2, R0
    LSI R3, 0
    STS R3, CS, R2
    LDI bd_slice
    MOV R2, R0
    LDS R7, CS, R2              ; fd_program erases/programs slice R7
    LDI 2048
    MOV R4, R0
    LDI ffa_prog_ret
    MOV R12, R0
    LDI 0x0FFF
    INV R0
    MVS DS, R0
    LDI bd_wr_left
    MOV R2, R0
    STS R4, CS, R2
    LSI R1, 1
    LDI fd_program
    MOV PC, R0
    NOP
ffa_prog_ret:
    LDI bd_free
    MOV R2, R0
    LDS R3, CS, R2
    LDI bd_slice
    MOV R4, R0
    LDS R5, CS, R4
    CMP R3, R5
    JNC ffa_free_done
    NOP
    STS R5, CS, R2
ffa_free_done:
    LDI fw_restore
    MOV R2, R0
    LSI R0, 0
    LSI R1, 0
    MOV PC, R2
    NOP

ffa_ok:
    LDI fw_restore
    MOV R2, R0
    LDI bd_new
    MOV R3, R0
    LDS R0, CS, R3
    LSI R1, 0
    MOV PC, R2
    NOP
ffa_full:
    LDI fw_restore
    MOV R2, R0
    LSI R0, -1
    LSI R1, 9
    MOV PC, R2
    NOP
ffa_arg:
    LDI fw_restore
    MOV R2, R0
    LSI R0, -1
    LSI R1, 10
    MOV PC, R2
    NOP
ffa_type:
    LDI fw_restore
    MOV R2, R0
    LSI R0, -1
    LSI R1, 11
    MOV PC, R2
    NOP

; ---- two-handle state ----------------------------------------------------
; The active handle stays in f_h_*; the other handle's 20 cells live in
; f_h0/f_h1. The chapter's sixth slice has room above the FAT code.
.org 0x1F7
bd_ds:
    .word 0
bd_name:
    .word 0
bd_left:
    .word 0
bd_off:
    .word 0
bd_seg:
    .word 0
bd_entry:
    .word 0
bd_link:
    .word 0
bd_poll:
    .word 0
; bd_prev: the slice a continuation is appended after (BDOS 8).
bd_prev:
    .word 0
.org 0x3F80
f_h_active:
    .word 0
f_pick_mode:
    .word 0
f_close_h:
    .word 0
f_sel_h:
    .word 0
f_h0:
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
f_h1:
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
    .word 0
