; =====================================================================
; asm/ted.asm - ted, the Deep16 text editor app-slice (phase 1).
;
; `ted` is the assembler re-implementation of the Forth `text-edit` word:
; it edits a BF text file, following linked TEXT|0x80 continuation slices
; into a 32 KB gap buffer, draws through the tile map directly, and keeps
; line 24 as the status line.
;
; Loaded as the special resident application at CS=0x7000, entry offset 0.
; The block owns DS=SS=0x8000 while it runs; call-far gives it R10:R11 as the
; return pair and runs with I=0. Keys come from BIOS getch (SWI 4), the same
; call the games make: the PS/2 FIFO carries raw make events, not ASCII, and
; the BIOS decoder applies the active layout and the Ctrl/Caps rules. An empty
; poll answers 0xFFFF; the character arrives in the handler's R0, read with
; SMV. A BIOS SWI uses the shared scratch registers (R4, R7, R9-R12), so the
; two key sites keep nothing live there.
;
; Memory (segment offsets, all relative to DS=SS=0x8000):
;   0x0000-0x0FFF  code and constants (in CS=0x7000)
;   0x2FB8         bd_count, the cell BDOS 7 reads from the caller's DS
;   0x3000-0x30FF  file name, NUL-terminated
;   0x3100-0x31FF  status message, NUL-terminated
;   0x3300-0x3AFF  raw 4 KiB slice buffer
;   0x3C00-0x3CFF  state cells
;   0x4000-0xBFFF  text (a gap buffer, pre at 0x4000+cur)
;   0xD000         stack top
;
; Display: 80x23 text rows plus status row 23, mode-1 cells at
; 0xF1000 + row*82 + col, word = 0x8000 | pair<<12 | style<<9 | (ch-32).
; No BIOS/BDOS call is used to touch a cell: every write is a direct STS.
; =====================================================================

.equ TD_SEG      0x7000
.equ TD_DATA_SEG 0x8000
.equ SCR_MAP     0x1000
.equ SCR_W       82
.equ SCR_COLS    80
.equ SCR_ROWS    23              ; rows 0..22; row 23 is the status line
.equ SCR_LINES   24
.equ ATTR_TEXT   0x8000
.equ ATTR_MARK   0xF000

; Status row layout: "ted" + name or "(new buffer)" + dirty + Lnnnn:nnnn.
.equ STAT_NAME_COL   4
.equ STAT_NAME_END   16
.equ STAT_STAR_COL   17
.equ STAT_L_COL      19
.equ STAT_LINE_COL   20
.equ STAT_COLON_COL  24
.equ STAT_COL_COL    25
.equ STAT_MSG_COL    30

.equ NAME_BUF    0x3000
.equ MSG_BUF     0x3100
.equ RAW_BUF     0x3300

; The block runs with CS = 0x7000 (code) and DS = SS = 0x8000 (data), so its
; cells and text sit at 0x80000..0x8BFFF, clear of the active app slot at
; 0x5000/0x6000, the BDOS chapter at 0x40000 and the 0xF0000 I/O/tile window. bd_count stays at DS:0x2FB8, which BDOS 7 reads
; from the caller's DS; here it falls in the free gap below NAME_BUF, so the
; value is written and read in the same segment.
.equ td_ret10,   0x3C00
.equ td_ret11,   0x3C01
.equ td_slice,   0x3C02
.equ td_dirty,   0x3C03
.equ td_pre,     0x3C04
.equ td_post,    0x3C05
.equ td_cur,     0x3C06
.equ td_len,     0x3C07
.equ td_top,     0x3C08
.equ td_cline,   0x3C09
.equ td_ccol,    0x3C0A
.equ td_lr_draw, 0x3C0B
.equ td_lr_ask,  0x3C0C
.equ td_lr_load, 0x3C0D
.equ td_lr_save, 0x3C0E
.equ td_lr_bdos, 0x3C0F
.equ td_lr_stat, 0x3C10
.equ td_lr_str,  0x3C11
.equ td_tmp,     0x3C12
.equ td_tmp2,    0x3C13
.equ td_tmp3,    0x3C14
.equ td_quit,    0x3C15
.equ td_namelen, 0x3C16
.equ td_lr_num,  0x3C17
.equ td_lr_open, 0x3C18
.equ td_lr_nav1, 0x3C19
.equ td_lr_nav2, 0x3C1A
.equ td_lr_nav3, 0x3C1B
.equ td_lr_nav4, 0x3C1C
.equ td_lr_nav5, 0x3C1D
.equ td_lr_goto, 0x3C1E
.equ td_lr_nav6, 0x3C1F
.equ td_mode,    0x3C20         ; redraw request: 0 cursor, 1 line, 2 down, 3 all
.equ td_xoff,    0x3C21         ; first visible text column
.equ td_drawn_top, 0x3C22       ; viewport top when the screen was last drawn
.equ td_drawn_xoff, 0x3C23
.equ td_line_start, 0x3C24      ; logical offset of the cursor line's first char
.equ td_cx_row,  0x3C25         ; screen cell of the drawn cursor, or 0xFFFF
.equ td_cx_col,  0x3C26
.equ td_cx_off,  0x3C27         ; logical text offset under the drawn cursor
.equ td_lr_line, 0x3C28
.equ td_lr_from, 0x3C29
.equ td_lr_ptr,  0x3C2A
.equ td_lr_seek, 0x3C2B
.equ td_lr_curs, 0x3C2C
.equ td_lr_update, 0x3C2D
.equ td_draw_off, 0x3C2E      ; current line offset while drawing
.equ td_draw_row, 0x3C2F
.equ td_lr_line2, 0x3C30
.equ td_lr_from2, 0x3C31
.equ td_iter_row, 0x3C32
.equ td_iter_off, 0x3C33
.equ td_seek_target, 0x3C34
.equ td_seek_off, 0x3C35
.equ td_seek_line, 0x3C36
.equ td_lr_next, 0x3C37
.equ td_lr_seek2, 0x3C38
.equ td_lr_char, 0x3C39
.equ td_lr_restore, 0x3C3A
.equ td_lr_cursor, 0x3C3B
.equ td_lr_line3, 0x3C3C
.equ td_lr_all, 0x3C3D
.equ td_lr_from3, 0x3C3E
.equ td_startup, 0x3C3F        ; a launcher supplied a target name
.equ td_count,   0x3C40        ; slices in the chain being loaded
.equ td_total,   0x3C41        ; text length of the whole chain
.equ td_off,     0x3C42        ; copy/chain offset in 2040-char chunks
.equ td_nxt,     0x3C43        ; next slice while walking a chain
.equ td_newprev, 0x3C44        ; last slice written during save
.equ td_device,  0x3C45        ; 0 = BF chain, 1 = SD: FAT file
.equ td_handle,  0x3C46        ; open SD handle
.equ td_lr_mount, 0x3C47       ; return link while the SD mount runs
.equ td_lr_ins,  0x3C48        ; return link while buffer-full message is set
.equ td_req,     0x3C80        ; four-cell BDOS 8 request
.equ td_io,      0x3C90        ; three-cell FAT read/write request
.equ td_findout, 0x3CA0        ; 16-cell sfind record

.org 0
td_start:
        MVS R0, CS
        LDI 0x0800              ; 0x0800 << 4 = 0x8000
        SL R0, 4
        MVS DS, R0
        MVS SS, R0
        LDI 0x6800  ; sign-extends to 0xD000: ted's own stack top
        MOV R0, R0 << 1
        MOV SP, R0
        LDI td_ret10
        MOV R2, R0
        ST R10, R2, 0
        LDI td_ret11
        MOV R2, R0
        ST R11, R2, 0
        LSI R0, -1
        MOV R3, R0
        LDI td_slice
        MOV R2, R0
        ST R3, R2, 0

        ; empty gap at 0x4000..0xBFFF
        LDI 0x4000
        MOV R3, R0
        LDI td_pre
        MOV R2, R0
        ST R3, R2, 0
        LDI 0x6000  ; sign-extends to 0xC000: the buffer end
        MOV R0, R0 << 1
        MOV R3, R0
        LDI td_post
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_cur
        MOV R2, R0
        ST R3, R2, 0
        LDI td_len
        MOV R2, R0
        ST R3, R2, 0
        LDI td_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_quit
        MOV R2, R0
        ST R3, R2, 0
        LDI td_dirty
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_device
        MOV R2, R0
        ST R3, R2, 0
        LDI td_namelen
        MOV R2, R0
        ST R3, R2, 0
        LDI td_startup
        MOV R2, R0
        ST R3, R2, 0
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
        LDI td_xoff
        MOV R2, R0
        ST R3, R2, 0
        LDI td_drawn_xoff
        MOV R2, R0
        ST R3, R2, 0
        LSI R0, -1  ; force the first full paint
        MOV R3, R0
        LDI td_drawn_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_cx_row
        MOV R2, R0
        ST R3, R2, 0
        LDI td_cx_col
        MOV R2, R0
        ST R3, R2, 0

        ; Optional startup target from the Forth/Lila launcher at DS:0x2F00:
        ; { magic, device, flags, len, 12 name cells }. The launcher writes it
        ; before slice-run; the app clears the magic after reading it.
        LDI 0x2F00
        MOV R2, R0
        LD R3, R2, 0
        LDI 0x2ED7
        MOV R4, R0
        CMP R3, R4
        JNZ td_start_none
        NOP
        LDI 0x2F03
        MOV R2, R0
        LD R4, R2, 0
        AND R4, R4
        JZ td_start_none
        NOP
        LDI 12
        MOV R3, R0
        CMP R4, R3
        JC td_start_len
        NOP
        MOV R4, R3
td_start_len:
        LDI td_namelen
        MOV R2, R0
        ST R4, R2, 0
        LDI 0x2F01
        MOV R2, R0
        LD R3, R2, 0
        LDI td_device
        MOV R2, R0
        ST R3, R2, 0
        LSI R5, 0
        LDI 0x2F04
        MOV R1, R0
        LDI NAME_BUF
        MOV R2, R0
td_start_copy:
        CMP R4, R5
        JZ td_start_copied
        NOP
        LD R3, R1, 0
        ST R3, R2, 0
        ADD R1, 1
        ADD R2, 1
        ADD R5, 1
        LDI td_start_copy
        MOV PC, R0
        NOP
td_start_copied:
        LSI R3, 0
        ST R3, R2, 0
        LDI 1
        MOV R3, R0
        LDI td_startup
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI 0x2F00
        MOV R2, R0
        ST R3, R2, 0
        LDI td_start_clear
        MOV PC, R0
        NOP
td_start_none:
        LDI td_start_clear
        MOV PC, R0
        NOP
td_start_clear:
        ; A startup name is already in NAME_BUF; otherwise start unnamed.
        LDI td_startup
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JNZ td_start_keep_name
        NOP
        LSI R3, 0
        LDI NAME_BUF
        MOV R2, R0
        ST R3, R2, 0
td_start_keep_name:
        LSI R3, 0
        LDI MSG_BUF
        MOV R2, R0
        ST R3, R2, 0
        LDI td_video_init
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_clear
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_startup
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_loop
        NOP
        LSI R3, 0
        ST R3, R2, 0
        LDI td_load
        MOV R4, R0
        LINK
        JMP R4
        NOP

td_loop:
        LDI td_update
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_status
        MOV R4, R0
        LINK
        JMP R4
        NOP

td_wait:
        ; BIOS getch decodes the raw FIFO event (layout, Ctrl, Caps). It
        ; answers 0xFFFF while no key is waiting; the character is in the
        ; handler's R0, which SMV reads from the caller's alternate bank.
        LDI 4
        SWI
        SMV R6, AR0
        LSI R0, -1
        CMP R6, R0
        JZ td_wait
        NOP

        ; CR / LF
        LDI 13
        MOV R2, R0
        CMP R6, R2
        JZ td_key_enter
        LDI 10
        MOV R2, R0
        CMP R6, R2
        JZ td_key_enter
        ; BS / DEL
        LDI 8
        MOV R2, R0
        CMP R6, R2
        JZ td_key_bs
        LDI 127
        MOV R2, R0
        CMP R6, R2
        JZ td_key_bs
        ; C-D delete forward
        LDI 4
        MOV R2, R0
        CMP R6, R2
        JZ td_key_del
        ; C-B / C-F left/right
        LDI 2
        MOV R2, R0
        CMP R6, R2
        JZ td_key_left
        LDI 6
        MOV R2, R0
        CMP R6, R2
        JZ td_key_right
        ; C-P / C-N up/down
        LDI 16
        MOV R2, R0
        CMP R6, R2
        JZ td_key_up
        LDI 14
        MOV R2, R0
        CMP R6, R2
        JZ td_key_down
        ; C-A / C-E home/end
        LDI 1
        MOV R2, R0
        CMP R6, R2
        JZ td_key_home
        LDI 5
        MOV R2, R0
        CMP R6, R2
        JZ td_key_end
        ; C-S save, C-Q quit, C-O open
        LDI 19
        MOV R2, R0
        CMP R6, R2
        JZ td_key_save
        LDI 17
        MOV R2, R0
        CMP R6, R2
        JZ td_key_quit
        LDI 15
        MOV R2, R0
        CMP R6, R2
        JZ td_key_open
        ; printable
        LDI 32
        MOV R2, R0
        CMP R6, R2
        JC td_loop
        NOP
        LDI 127
        MOV R2, R0
        CMP R6, R2
        JC td_insert_key
        NOP
        LDI 0xC0
        MOV R2, R0
        CMP R6, R2
        JC td_loop
        NOP
td_insert_key:
        MOV R3, R6
        LDI td_insert
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_enter:
        LDI 10
        MOV R3, R0
        LDI td_insert
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_bs:
        LDI td_back
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_del:
        LDI td_delete
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_left:
        LDI td_left
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_right:
        LDI td_right
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_up:
        LDI td_up
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_down:
        LDI td_down
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_home:
        LDI td_home
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_end:
        LDI td_end
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_save:
        LDI td_save
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_open:
        LDI td_open
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP

td_key_quit:
        LDI td_quit
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JNZ td_quit_now         ; already warned: discard and leave
        NOP
        LDI td_dirty
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_quit_now          ; clean buffer leaves without a prompt
        NOP
        ; A dirty unnamed buffer asks for its name now. A name means save and
        ; leave; an empty answer arms the second ^Q that discards.
        LDI td_slice
        MOV R2, R0
        LD R3, R2, 0
        LSI R0, -1
        MOV R2, R0
        CMP R3, R2
        JNZ td_quit_warn
        NOP
        LDI td_ask_name
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_namelen
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_quit_warn
        LDI td_save
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_dirty
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_quit_now
        ; save failed: keep its message and arm the discard path
        LSI R3, 1
        LDI td_quit
        MOV R2, R0
        ST R3, R2, 0
        LDI td_loop
        MOV PC, R0
        NOP
td_quit_warn:
        LSI R3, 1
        LDI td_quit
        MOV R2, R0
        ST R3, R2, 0
        LDI td_msg_dirty
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_loop
        MOV PC, R0
        NOP
td_quit_armed:
td_quit_now:
        ; restore the whole D16D console scene, then return to the caller
        LDI 25
        SWI
        LDI td_ret10
        MOV R2, R0
        LD R10, R2, 0
        LDI td_ret11
        MOV R2, R0
        LD R11, R2, 0
        JML R10
        NOP

; ---------------------------------------------------------------------
; td_bdos: call BDOS with R0 = function, R1 = arg, R4 = arg4.
; Returns the handler's R0/R1. Preserves LR (the caller's).
; ---------------------------------------------------------------------
td_bdos:
        LDI td_lr_bdos
        MOV R2, R0
        ST LR, R2, 0
        MOV R9, R7              ; the function is in R7
        MVS R3, CS
        MOV R10, R3
        LDI td_bdos_back
        MOV R11, R0
        MOV R7, R9              ; the kernel's shared BDOS far-entry stub
        LSI R2, 0
        LDI 0x3FE2              ; bdos_call: sets CS=0x4000, PC=0x0000
        MOV R3, R0
        JML R2
        NOP
td_bdos_back:
        MOV R4, R0              ; keep the BDOS result out of the LDI
        LDI td_lr_bdos
        MOV R2, R0
        LD LR, R2, 0
        MOV R0, R4
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_cell: draw R3 at (R1 row, R2 col) with attr R4.
; Clobbers R0, R3, R5 and ES; leaves R1, R2, R4 and R6..R9 alone.
; ---------------------------------------------------------------------
td_cell:
        ; R3 char -> 128-slot glyph. ASCII first; the seven German Latin-1
        ; codes follow; anything else is a space.
        LDI 0x20
        CMP R3, R0
        JC td_cell_space
        NOP
        LDI 0x7F
        CMP R3, R0
        JC td_cell_ascii
        NOP
        LDI 0xC4
        CMP R3, R0
        JZ td_cell_g0
        NOP
        LDI 0xD6
        CMP R3, R0
        JZ td_cell_g1
        NOP
        LDI 0xDC
        CMP R3, R0
        JZ td_cell_g2
        NOP
        LDI 0xDF
        CMP R3, R0
        JZ td_cell_g3
        NOP
        LDI 0xE4
        CMP R3, R0
        JZ td_cell_g4
        NOP
        LDI 0xF6
        CMP R3, R0
        JZ td_cell_g5
        NOP
        LDI 0xFC
        CMP R3, R0
        JZ td_cell_g6
        NOP
        LDI td_cell_space
        MOV PC, R0
        NOP
td_cell_ascii:
        LDI 0x20
        SUB R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g0:
        LDI 96
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g1:
        LDI 97
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g2:
        LDI 98
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g3:
        LDI 99
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g4:
        LDI 100
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g5:
        LDI 101
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_g6:
        LDI 102
        MOV R3, R0
        LDI td_cell_addr
        MOV PC, R0
        NOP
td_cell_space:
        LSI R3, 0
td_cell_addr:
        MOV R5, R1
        SL R5, 6
        MOV R0, R1
        SL R0, 4
        ADD R5, R0
        MOV R0, R1
        SL R0, 1
        ADD R5, R0
        LDI SCR_MAP
        ADD R5, R0
        ADD R5, R2
        OR R3, R4
        LDI 0x0FFF
        INV R0
        MVS ES, R0
        STS R3, ES, R5
        JMP LR
        NOP

; td_getc: R1 = pointer -> R0 = char or -1, R1 = next pointer.
; Jumps the gap at td_pre and stops at 0xC000.
td_getc:
        LDI td_pre
        MOV R2, R0
        LD R3, R2, 0
        CMP R1, R3
        JNZ td_getc_nogap
        NOP
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
td_getc_nogap:
        LDI 0x6000  ; 0xC000
        MOV R0, R0 << 1
        MOV R2, R0
        CMP R1, R2
        JC td_getc_ok
        NOP
        LSI R0, -1
        MOV PC, LR
        NOP
td_getc_ok:
        LD R0, R1, 0
        MOV R4, R0              ; keep the char out of the address load
        ADD R1, 1
        LDI td_pre
        MOV R2, R0
        LD R3, R2, 0
        CMP R1, R3
        JNZ td_getc_done
        NOP
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
td_getc_done:
        MOV R0, R4
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_scan: recompute cline/ccol/line_start from the pre-gap text, adjust
; td_top and td_xoff. O(text length); the text is one 2040-char slice.
; ---------------------------------------------------------------------
td_scan:
        LDI 0x4000
        MOV R1, R0              ; ptr = 0x4000
        LDI td_pre
        MOV R2, R0
        LD R4, R2, 0            ; end of the pre-gap
        LSI R2, 0               ; line
        LSI R3, 0               ; col
        LSI R6, 0               ; logical offset
        LSI R7, 0               ; line-start offset
td_scan_loop:
        CMP R1, R4
        JNC td_scan_done
        NOP
        LDI 10
        MOV R5, R0
        LD R0, R1, 0
        ADD R1, 1
        ADD R6, 1
        CMP R0, R5
        JNZ td_scan_col
        NOP
        ADD R2, 1
        LSI R3, 0
        MOV R7, R6
        LDI td_scan_loop
        MOV PC, R0
        NOP
        NOP
td_scan_col:
        ADD R3, 1
        LDI td_scan_loop
        MOV PC, R0
        NOP
        NOP
td_scan_done:
        LDI td_cline
        MOV R5, R0
        ST R2, R5, 0
        LDI td_ccol
        MOV R5, R0
        ST R3, R5, 0
        LDI td_line_start
        MOV R5, R0
        ST R7, R5, 0
        ; top: line < top -> top = line; line >= top+23 -> top = line-22
        LDI td_top
        MOV R5, R0
        LD R0, R5, 0
        CMP R2, R0
        JNC td_scan_below
        NOP
        ST R2, R5, 0
        LDI td_scan_xoff
        MOV PC, R0
        NOP
        NOP
td_scan_below:
        LDI td_top
        MOV R5, R0
        LD R1, R5, 0
        LDI SCR_ROWS
        ADD R1, R0
        CMP R2, R1
        JC td_scan_xoff
        NOP
        MOV R1, R2
        LDI 22
        SUB R1, R0
        ST R1, R5, 0
td_scan_xoff:
        ; keep the cursor visible: left edge follows a back-tab, right edge
        ; scrolls one column at a time.
        LDI td_xoff
        MOV R5, R0
        LD R0, R5, 0
        CMP R3, R0
        JNC td_scan_xright
        NOP
        ST R3, R5, 0
        JMP LR
        NOP
td_scan_xright:
        LDI td_xoff
        MOV R5, R0
        LD R1, R5, 0
        LDI SCR_COLS
        ADD R1, R0
        CMP R3, R1
        JC td_scan_ret
        NOP
        MOV R1, R3
        LDI 79
        SUB R1, R0
        ST R1, R5, 0
td_scan_ret:
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_video_init: put the DVI tile controls back into the terminal state.
; A game may have left a scroll window, a per-row scroll, a non-zero map
; page, palette set 2 or visible sprites behind. The editor owns the screen
; while it runs, so reset all of them: visible window rows 0..23, columns
; 0..79, page 0, terminal palette, hardware cursor off and no sprites.
; ---------------------------------------------------------------------
td_video_init:
        LDI 0x0FFF
        INV R0
        MVS ES, R0
        LSI R3, 0
        LDI 0x2000
        MOV R2, R0
        STS R3, ES, R2          ; cursor control: hardware cursor off
        LDI 0x2002
        MOV R2, R0
        STS R3, ES, R2          ; row offset 0
        LDI 0x2004
        MOV R2, R0
        STS R3, ES, R2          ; scroll_x 0
        LDI 0x2006
        MOV R2, R0
        STS R3, ES, R2          ; scroll_y 0
        LDI 0x2008
        MOV R2, R0
        STS R3, ES, R2          ; map write page 0, display page 0
        LDI 0x200A
        MOV R2, R0
        STS R3, ES, R2          ; palette 0, OAM base 0, no scroll window
        LDI 0x200C
        MOV R2, R0
        STS R3, ES, R2          ; per-row fine scroll off
        ; Pair 7 is the reversed status/cursor pair: black ink on the light
        ; yellow paper. The default table has bright white ink there, which
        ; makes the status text invisible on the light bar.
        LDI 0x09FF
        INV R0
        MVS ES, R0
        LDI 0x008E
        MOV R2, R0
        LDI 0x00FE
        MOV R3, R0
        STS R3, ES, R2          ; pair 7 paper
        LSI R3, 0
        ADD R2, 1
        STS R3, ES, R2          ; pair 7 ink
        ; OAM: hide all 64 descriptors (128 words at 0xF6000).
        LDI 0x09FF
        INV R0
        MVS ES, R0
        LSI R2, 0
        LDI 128
        MOV R4, R0
        LSI R3, 0
td_video_oam:
        STS R3, ES, R2
        ADD R2, 1
        SUB R4, 1
        JNZ td_video_oam
        NOP
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_clear: fill the visible 24x80 terminal window with spaces. The map is
; 82x26, so columns 80/81 and rows 24/25 are the hidden scroll margins; do
; not treat them as part of the editor.
; ---------------------------------------------------------------------
td_clear:
        LDI 0x0FFF
        INV R0
        MVS ES, R0
        LSI R6, 0               ; logical row
td_clear_row:
        LDI SCR_LINES
        MOV R2, R0
        CMP R6, R2
        JNC td_clear_done
        NOP
        ; dest = SCR_MAP + row * 82
        MOV R5, R6
        MOV R0, R5
        SL R5, 6
        SL R0, 4
        ADD R5, R0
        MOV R0, R6
        SL R0, 1
        ADD R5, R0
        LDI SCR_MAP
        ADD R5, R0
        ; 80 visible cells
        LDI 1
        SL R0, 15               ; 0x8000
        MOV R3, R0
        LDI SCR_COLS
        MOV R4, R0
td_clear_col:
        STS R3, ES, R5
        ADD R5, 1
        SUB R4, 1
        JNZ td_clear_col
        NOP
        ADD R6, 1
        LDI td_clear_row
        MOV PC, R0
        NOP
        NOP
td_clear_done:
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_reset_view: a different text was loaded; force a full paint.
; ---------------------------------------------------------------------
td_reset_view:
        LSI R3, 0
        LDI td_xoff
        MOV R2, R0
        ST R3, R2, 0
        LDI td_drawn_xoff
        MOV R2, R0
        ST R3, R2, 0
        LDI td_mode
        MOV R2, R0
        LSI R3, 3
        ST R3, R2, 0
        LSI R0, -1
        MOV R3, R0
        LDI td_drawn_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_cx_row
        MOV R2, R0
        ST R3, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_insert: insert R3 at the cursor.
; ---------------------------------------------------------------------
td_insert:
        LDI td_pre
        MOV R2, R0
        LD R1, R2, 0
        LDI td_post
        MOV R5, R0
        LD R0, R5, 0
        CMP R1, R0
        JNC td_insert_overflow
        NOP
        ST R3, R1, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        ADD R0, 1
        ST R0, R2, 0
        LDI td_len
        MOV R2, R0
        LD R0, R2, 0
        ADD R0, 1
        ST R0, R2, 0
        LDI td_dirty
        MOV R2, R0
        LSI R0, 1
        ST R0, R2, 0
        ; an edit re-arms the quit warning
        LSI R1, 0
        LDI td_quit
        MOV R2, R0
        ST R1, R2, 0
        ; A newline changes every row below the cursor; anything else only
        ; changes the cursor line.
        LDI 10
        MOV R1, R0
        CMP R3, R1
        JZ td_insert_newline
        NOP
        LSI R3, 1
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
        JMP LR
        NOP
td_insert_newline:
        LSI R3, 2
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
td_insert_full:
        JMP LR
        NOP
td_insert_overflow:
        LDI td_lr_ins
        MOV R2, R0
        ST LR, R2, 0
        LDI td_msg_full
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_ins
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_back: delete before the cursor.
td_back:
        LDI td_pre
        MOV R2, R0
        LD R1, R2, 0
        LDI 0x4000
        CMP R1, R0
        JZ td_back_done
        NOP
        SUB R1, 1
        ST R1, R2, 0
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        SUB R0, 1
        ST R0, R2, 0
        LDI td_len
        MOV R2, R0
        LD R0, R2, 0
        SUB R0, 1
        ST R0, R2, 0
        LDI td_dirty
        MOV R2, R0
        LSI R0, 1
        ST R0, R2, 0
        ; Joining two lines redraws down to the bottom; a plain character
        ; only changes this one line.
        LD R3, R1, 0            ; the character that was removed
        LSI R1, 0               ; an edit re-arms the quit warning
        LDI td_quit
        MOV R2, R0
        ST R1, R2, 0
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JZ td_back_join
        NOP
        LSI R3, 1
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
        JMP LR
        NOP
td_back_join:
        LSI R3, 2
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
td_back_done:
        JMP LR
        NOP

; td_delete: delete at the cursor.
td_delete:
        LDI td_cur
        MOV R2, R0
        LD R1, R2, 0
        LDI td_len
        MOV R5, R0
        LD R0, R5, 0
        CMP R1, R0
        JNC td_delete_done
        NOP
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
        LD R3, R1, 0            ; the character being removed
        ADD R1, 1
        ST R1, R2, 0
        LDI td_len
        MOV R2, R0
        LD R0, R2, 0
        SUB R0, 1
        ST R0, R2, 0
        LDI td_dirty
        MOV R2, R0
        LSI R0, 1
        ST R0, R2, 0
        LSI R1, 0               ; an edit re-arms the quit warning
        LDI td_quit
        MOV R2, R0
        ST R1, R2, 0
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JZ td_delete_join
        NOP
        LSI R3, 1
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
        JMP LR
        NOP
td_delete_join:
        LSI R3, 2
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
td_delete_done:
        JMP LR
        NOP

; td_left / td_right: move the gap one cell.
td_left:
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        AND R0, R0
        JZ td_left_done
        NOP
        LDI td_pre
        MOV R5, R0
        LD R1, R5, 0
        SUB R1, 1
        ST R1, R5, 0
        LDI td_post
        MOV R5, R0
        LD R3, R5, 0
        SUB R3, 1
        ST R3, R5, 0
        LD R0, R1, 0
        ST R0, R3, 0
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        SUB R0, 1
        ST R0, R2, 0
td_left_done:
        JMP LR
        NOP

td_right:
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R5, R0
        LD R1, R5, 0
        CMP R3, R1
        JNC td_right_done
        NOP
        LDI td_pre
        MOV R5, R0
        LD R1, R5, 0
        LDI td_post
        MOV R5, R0
        LD R3, R5, 0
        LD R0, R3, 0
        ST R0, R1, 0
        ADD R1, 1
        LDI td_pre
        MOV R5, R0
        ST R1, R5, 0
        ADD R3, 1
        LDI td_post
        MOV R5, R0
        ST R3, R5, 0
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        ADD R0, 1
        ST R0, R2, 0
td_right_done:
        JMP LR
        NOP

; td_goto: move the cursor to text offset R1 (bounded by the text length).
td_goto:
        LDI td_lr_goto
        MOV R2, R0
        ST LR, R2, 0
td_goto_loop:
        LDI td_cur
        MOV R2, R0
        LD R0, R2, 0
        CMP R0, R1
        JZ td_goto_done
        NOP
        JC td_goto_right
        NOP
        LDI td_left
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_goto_loop
        MOV PC, R0
        NOP
td_goto_right:
        LDI td_right
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_goto_loop
        MOV PC, R0
        NOP
td_goto_done:
        LDI td_lr_goto
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_bol: move to the beginning of the current line.
td_bol:
        LDI td_lr_nav1
        MOV R2, R0
        ST LR, R2, 0
td_bol_loop:
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_bol_done
        NOP
        LDI td_pre
        MOV R2, R0
        LD R1, R2, 0
        SUB R1, 1
        LDI 10
        MOV R3, R0
        LD R0, R1, 0
        CMP R0, R3
        JZ td_bol_done
        NOP
        LDI td_left
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_bol_loop
        MOV PC, R0
        NOP
td_bol_done:
        LDI td_lr_nav1
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_eol: move to the end of the current line (the LF or the text end).
td_eol:
        LDI td_lr_nav2
        MOV R2, R0
        ST LR, R2, 0
td_eol_loop:
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R5, R0
        LD R4, R5, 0
        CMP R3, R4
        JZ td_eol_done
        NOP
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
        LDI 10
        MOV R3, R0
        LD R0, R1, 0
        CMP R0, R3
        JZ td_eol_done
        NOP
        LDI td_right
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_eol_loop
        MOV PC, R0
        NOP
td_eol_done:
        LDI td_lr_nav2
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_right_to: R6 = columns to move right, stopping at LF or EOF.
td_right_to:
        LDI td_lr_nav3
        MOV R2, R0
        ST LR, R2, 0
td_rt_loop:
        AND R6, R6
        JZ td_rt_done
        NOP
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R5, R0
        LD R4, R5, 0
        CMP R3, R4
        JZ td_rt_done
        NOP
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
        LDI 10
        MOV R3, R0
        LD R0, R1, 0
        CMP R0, R3
        JZ td_rt_done
        NOP
        LDI td_right
        MOV R4, R0
        LINK
        JMP R4
        NOP
        SUB R6, 1
        LDI td_rt_loop
        MOV PC, R0
        NOP
td_rt_done:
        LDI td_lr_nav3
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_up: previous line, same column.
td_up:
        LDI td_lr_nav4
        MOV R2, R0
        ST LR, R2, 0
        LDI td_ccol
        MOV R2, R0
        LD R6, R2, 0
        LDI td_bol
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_up_done
        NOP
        LDI td_left
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_bol
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_right_to
        MOV R4, R0
        LINK
        JMP R4
        NOP
td_up_done:
        LDI td_lr_nav4
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_down: next line, same column.
td_down:
        LDI td_lr_nav5
        MOV R2, R0
        ST LR, R2, 0
        LDI td_ccol
        MOV R2, R0
        LD R6, R2, 0
        LDI td_eol
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R5, R0
        LD R4, R5, 0
        CMP R3, R4
        JZ td_down_done
        NOP
        LDI td_right
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_right_to
        MOV R4, R0
        LINK
        JMP R4
        NOP
td_down_done:
        LDI td_lr_nav5
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; td_home / td_end
td_home:
        LDI td_lr_goto
        MOV R2, R0
        ST LR, R2, 0
        LDI td_bol
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_goto
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

td_end:
        LDI td_lr_nav6
        MOV R2, R0
        ST LR, R2, 0
        LDI td_eol
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_nav6
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_ptr_at: R1 = logical text offset -> R0 = physical pointer.
; The gap sits at td_cur; offsets below it live in the pre-gap, the rest in
; the post-gap. Clobbers R2/R3.
; ---------------------------------------------------------------------
td_ptr_at:
        LDI td_cur
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JC td_ptr_pre
        NOP
        LDI td_post
        MOV R3, R0
        LD R0, R3, 0
        MOV R3, R1
        SUB R3, R2
        ADD R0, R3
        JMP LR
        NOP
td_ptr_pre:
        LDI 0x4000
        ADD R0, R1
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_char_at: R1 = logical offset -> R0 = char, or -1 at end of text.
; ---------------------------------------------------------------------
td_char_at:
        LDI td_lr_char
        MOV R2, R0
        ST LR, R2, 0
        LDI td_len
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JC td_char_ok
        NOP
        LSI R3, -1
        LDI td_char_return
        MOV PC, R0
        NOP
        NOP
td_char_ok:
        LDI td_ptr_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R1, R0
        LDI td_getc
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
td_char_return:
        LDI td_lr_char
        MOV R2, R0
        LD LR, R2, 0
        MOV R0, R3
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_next_line: R1 = start offset of a line -> R0 = start of the next line
; (the offset just past its LF, or td_len at the end of the text).
; ---------------------------------------------------------------------
td_next_line:
        LDI td_lr_next
        MOV R2, R0
        ST LR, R2, 0
        LDI td_seek_off
        MOV R2, R0
        ST R1, R2, 0
td_next_loop:
        LDI td_seek_off
        MOV R2, R0
        LD R1, R2, 0
        LDI td_len
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JNC td_next_done
        NOP
        LDI td_char_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JNZ td_next_step
        NOP
        LDI td_seek_off
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_next_done
        MOV PC, R0
        NOP
        NOP
td_next_step:
        LDI td_seek_off
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_next_loop
        MOV PC, R0
        NOP
        NOP
td_next_done:
        LDI td_seek_off
        MOV R2, R0
        LD R3, R2, 0
        LDI td_lr_next
        MOV R2, R0
        LD LR, R2, 0
        MOV R0, R3
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_seek_line: R1 = line number -> R0 = logical offset of its first char
; (td_len when the line is past the end).
; ---------------------------------------------------------------------
td_seek_line_fn:
        LDI td_lr_seek2
        MOV R2, R0
        ST LR, R2, 0
        LDI td_seek_target
        MOV R2, R0
        ST R1, R2, 0
        LDI td_seek_line
        MOV R2, R0
        LSI R3, 0
        ST R3, R2, 0
        LDI td_seek_off
        MOV R2, R0
        ST R3, R2, 0
td_seek_loop:
        LDI td_seek_line
        MOV R2, R0
        LD R1, R2, 0
        LDI td_seek_target
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JNC td_seek_done
        NOP
        LDI td_seek_off
        MOV R2, R0
        LD R1, R2, 0
        LDI td_len
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JNC td_seek_done
        NOP
        LDI td_char_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JNZ td_seek_step
        NOP
        LDI td_seek_line
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
td_seek_step:
        LDI td_seek_off
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_seek_loop
        MOV PC, R0
        NOP
        NOP
td_seek_done:
        LDI td_seek_off
        MOV R2, R0
        LD R3, R2, 0
        LDI td_lr_seek2
        MOV R2, R0
        LD LR, R2, 0
        MOV R0, R3
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_draw_line: R1 = screen row, R2 = logical start offset of the line.
; Draws exactly SCR_COLS cells, starting td_xoff columns into the line.
; Every cell is one direct tile-map store.
; ---------------------------------------------------------------------
td_draw_line:
        LDI td_lr_line3
        MOV R3, R0
        ST LR, R3, 0
        LDI td_draw_row
        MOV R3, R0
        ST R1, R3, 0
        LDI td_xoff
        MOV R3, R0
        LD R3, R3, 0
        ADD R2, R3              ; start of the visible part
        LDI td_draw_off
        MOV R3, R0
        ST R2, R3, 0
        MOV R1, R2
        LDI td_ptr_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_tmp
        MOV R2, R0
        ST R3, R2, 0            ; physical read pointer
        LSI R7, 0               ; screen column
td_line_loop:
        LDI SCR_COLS
        MOV R2, R0
        CMP R7, R2
        JNC td_line_done
        NOP
        LDI td_tmp
        MOV R2, R0
        LD R1, R2, 0
        LDI td_getc
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_tmp
        MOV R2, R0
        ST R1, R2, 0
        LSI R0, -1
        MOV R2, R0
        CMP R3, R2
        JZ td_line_pad
        NOP
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JZ td_line_pad
        NOP
        LDI td_draw_row
        MOV R2, R0
        LD R1, R2, 0
        MOV R2, R7
        LDI 1
        SL R0, 15
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R7, 1
        LDI td_line_loop
        MOV PC, R0
        NOP
        NOP
td_line_pad:
        LDI SCR_COLS
        MOV R2, R0
        CMP R7, R2
        JNC td_line_done
        NOP
        LDI td_draw_row
        MOV R2, R0
        LD R1, R2, 0
        MOV R2, R7
        LDI 32
        MOV R3, R0
        LDI 1
        SL R0, 15
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R7, 1
        LDI td_line_pad
        MOV PC, R0
        NOP
        NOP
td_line_done:
        LDI td_lr_line3
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_cursor_restore: put the character back under the old cursor cell.
; ---------------------------------------------------------------------
td_cursor_restore:
        LDI td_lr_restore
        MOV R2, R0
        ST LR, R2, 0
        LDI td_cx_row
        MOV R2, R0
        LD R1, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R1, R3
        JZ td_restore_done
        NOP
        LDI td_cx_off
        MOV R2, R0
        LD R1, R2, 0
        LDI td_char_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LSI R0, -1
        MOV R2, R0
        CMP R3, R2
        JNZ td_restore_char
        NOP
        LDI 32
        MOV R3, R0
        LDI td_restore_draw
        MOV PC, R0
        NOP
        NOP
td_restore_char:
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JNZ td_restore_draw
        NOP
        LDI 32
        MOV R3, R0
td_restore_draw:
        LDI td_cx_row
        MOV R2, R0
        LD R1, R2, 0
        LDI td_cx_col
        MOV R2, R0
        LD R2, R2, 0
        LDI 1
        SL R0, 15
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
td_restore_done:
        LSI R0, -1
        MOV R3, R0
        LDI td_cx_row
        MOV R2, R0
        ST R3, R2, 0
        LDI td_lr_restore
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_draw_cursor: invert the cell under the cursor and remember it.
; ---------------------------------------------------------------------
td_draw_cursor:
        LDI td_lr_cursor
        MOV R2, R0
        ST LR, R2, 0
        LDI td_cline
        MOV R2, R0
        LD R6, R2, 0
        LDI td_top
        MOV R2, R0
        LD R3, R2, 0
        SUB R6, R3              ; screen row
        LDI SCR_ROWS
        MOV R2, R0
        CMP R6, R2
        JNC td_cursor_off
        NOP
        LDI td_ccol
        MOV R2, R0
        LD R7, R2, 0
        LDI td_xoff
        MOV R2, R0
        LD R3, R2, 0
        SUB R7, R3              ; screen column
        LDI SCR_COLS
        MOV R2, R0
        CMP R7, R2
        JNC td_cursor_off
        NOP
        LDI td_cur
        MOV R2, R0
        LD R1, R2, 0
        LDI td_char_at
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LSI R0, -1
        MOV R2, R0
        CMP R3, R2
        JNZ td_cursor_char
        NOP
        LDI 32
        MOV R3, R0
        LDI td_cursor_draw
        MOV PC, R0
        NOP
        NOP
td_cursor_char:
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JNZ td_cursor_draw
        NOP
        LDI 32
        MOV R3, R0
td_cursor_draw:
        LDI td_cx_row
        MOV R2, R0
        ST R6, R2, 0
        LDI td_cx_col
        MOV R2, R0
        ST R7, R2, 0
        LDI td_cur
        MOV R2, R0
        LD R8, R2, 0
        LDI td_cx_off
        MOV R2, R0
        ST R8, R2, 0
        MOV R1, R6
        MOV R2, R7
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_cursor_done
        MOV PC, R0
        NOP
        NOP
td_cursor_off:
        LSI R0, -1
        MOV R3, R0
        LDI td_cx_row
        MOV R2, R0
        ST R3, R2, 0
td_cursor_done:
        LDI td_lr_cursor
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_draw_all: paint every text row from td_top, then the cursor.
; Assumes td_scan has already set cline/ccol/top/xoff.
; ---------------------------------------------------------------------
td_draw_all:
        LDI td_lr_all
        MOV R2, R0
        ST LR, R2, 0
        LDI td_top
        MOV R2, R0
        LD R1, R2, 0
        LDI td_seek_line_fn
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_iter_off
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_iter_row
        MOV R2, R0
        ST R3, R2, 0
td_all_loop:
        LDI td_iter_row
        MOV R2, R0
        LD R1, R2, 0
        LDI SCR_ROWS
        MOV R2, R0
        CMP R1, R2
        JNC td_all_done
        NOP
        LDI td_iter_off
        MOV R2, R0
        LD R2, R2, 0
        LDI td_draw_line
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_iter_off
        MOV R2, R0
        LD R1, R2, 0
        LDI td_next_line
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_iter_off
        MOV R2, R0
        ST R3, R2, 0
        LDI td_iter_row
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_all_loop
        MOV PC, R0
        NOP
        NOP
td_all_done:
        LDI td_draw_cursor
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_top
        MOV R2, R0
        LD R3, R2, 0
        LDI td_drawn_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_xoff
        MOV R2, R0
        LD R3, R2, 0
        LDI td_drawn_xoff
        MOV R2, R0
        ST R3, R2, 0
        LDI td_lr_all
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_draw_from: repaint from the cursor line to the bottom.
; ---------------------------------------------------------------------
td_draw_from:
        LDI td_lr_from3
        MOV R2, R0
        ST LR, R2, 0
        ; Start one line above the cursor when possible: Enter leaves the
        ; old line's tail behind, so the split line must be repainted too.
        LDI td_cline
        MOV R2, R0
        LD R1, R2, 0
        LDI td_top
        MOV R2, R0
        LD R3, R2, 0
        CMP R1, R3
        JZ td_from_seek
        NOP
        SUB R1, 1
td_from_seek:
        LDI td_seek_line_fn
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_iter_off
        MOV R2, R0
        ST R3, R2, 0
        LDI td_seek_target
        MOV R2, R0
        LD R1, R2, 0
        LDI td_top
        MOV R2, R0
        LD R3, R2, 0
        SUB R1, R3
        LDI td_iter_row
        MOV R2, R0
        ST R1, R2, 0
td_from_loop:
        LDI td_iter_row
        MOV R2, R0
        LD R1, R2, 0
        LDI SCR_ROWS
        MOV R2, R0
        CMP R1, R2
        JNC td_from_done
        NOP
        LDI td_iter_off
        MOV R2, R0
        LD R2, R2, 0
        LDI td_draw_line
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_iter_off
        MOV R2, R0
        LD R1, R2, 0
        LDI td_next_line
        MOV R4, R0
        LINK
        JMP R4
        NOP
        MOV R3, R0
        LDI td_iter_off
        MOV R2, R0
        ST R3, R2, 0
        LDI td_iter_row
        MOV R2, R0
        LD R1, R2, 0
        ADD R1, 1
        ST R1, R2, 0
        LDI td_from_loop
        MOV PC, R0
        NOP
        NOP
td_from_done:
        LDI td_draw_cursor
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_from3
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_update: finish one key. Scan the cursor, then redraw only what changed.
;   mode 0  cursor moved
;   mode 1  current line changed
;   mode 2  line structure changed from the cursor down
;   mode 3  viewport or whole buffer changed
; ---------------------------------------------------------------------
td_update:
        LDI td_lr_update
        MOV R2, R0
        ST LR, R2, 0
        LDI td_scan
        MOV R4, R0
        LINK
        JMP R4
        NOP
        ; a scroll or horizontal jump needs the whole text area
        LDI td_mode
        MOV R2, R0
        LD R3, R2, 0
        LSI R0, 3
        CMP R3, R0
        JZ td_update_all
        NOP
        LDI td_top
        MOV R2, R0
        LD R1, R2, 0
        LDI td_drawn_top
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JNZ td_update_all
        NOP
        LDI td_xoff
        MOV R2, R0
        LD R1, R2, 0
        LDI td_drawn_xoff
        MOV R2, R0
        LD R2, R2, 0
        CMP R1, R2
        JNZ td_update_all
        NOP
        LDI td_mode
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_update_cursor
        NOP
        LDI 2
        MOV R2, R0
        CMP R3, R2
        JZ td_update_from
        NOP
        ; mode 1: the current line
        LDI td_cline
        MOV R2, R0
        LD R1, R2, 0
        LDI td_top
        MOV R2, R0
        LD R3, R2, 0
        SUB R1, R3
        MOV R3, R1
        LDI td_line_start
        MOV R2, R0
        LD R2, R2, 0
        MOV R1, R3
        LDI td_draw_line
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_draw_cursor
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_update_clear
        MOV PC, R0
        NOP
        NOP
td_update_cursor:
        LDI td_cursor_restore
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_draw_cursor
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_update_clear
        MOV PC, R0
        NOP
        NOP
td_update_from:
        LDI td_draw_from
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_update_clear
        MOV PC, R0
        NOP
        NOP
td_update_all:
        LDI td_draw_all
        MOV R4, R0
        LINK
        JMP R4
        NOP
td_update_clear:
        LSI R3, 0
        LDI td_mode
        MOV R2, R0
        ST R3, R2, 0
        LDI td_lr_update
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_digit: R3 = value, R5 = divisor -> R0 = digit, R3 = remainder.
; ---------------------------------------------------------------------
td_digit:
        LSI R8, 0               ; the digit count (R0 carries the loop address)
td_digit_loop:
        CMP R3, R5
        JC td_digit_done
        NOP
        SUB R3, R5
        ADD R8, 1
        LDI td_digit_loop
        MOV PC, R0
        NOP
        NOP
td_digit_done:
        MOV R0, R8
        JMP LR
        NOP

; td_num4 / td_num3: draw R3 at (R1 row, R2 col), decimal, R4 attr.
td_num4:
        LDI td_lr_num
        MOV R6, R0
        ST LR, R6, 0
        MOV R9, R3              ; td_cell clobbers R3; R9 survives it
        LDI 1000
        MOV R5, R0
        MOV R3, R9
        LDI td_digit
        MOV R6, R0
        LINK
        JMP R6
        NOP
        MOV R9, R3
        MOV R6, R0
        LDI '0'
        MOV R3, R0
        ADD R3, R6
        LDI td_cell
        MOV R6, R0
        LINK
        JMP R6
        NOP
        ADD R2, 1
        LDI 100
        MOV R5, R0
        MOV R3, R9
        LDI td_digit
        MOV R6, R0
        LINK
        JMP R6
        NOP
        MOV R9, R3
        MOV R6, R0
        LDI '0'
        MOV R3, R0
        ADD R3, R6
        LDI td_cell
        MOV R6, R0
        LINK
        JMP R6
        NOP
        ADD R2, 1
        LDI 10
        MOV R5, R0
        MOV R3, R9
        LDI td_digit
        MOV R6, R0
        LINK
        JMP R6
        NOP
        MOV R9, R3
        MOV R6, R0
        LDI '0'
        MOV R3, R0
        ADD R3, R6
        LDI td_cell
        MOV R6, R0
        LINK
        JMP R6
        NOP
        ADD R2, 1
        LDI 1
        MOV R5, R0
        MOV R3, R9
        LDI td_digit
        MOV R6, R0
        LINK
        JMP R6
        NOP
        MOV R9, R3
        MOV R6, R0
        LDI '0'
        MOV R3, R0
        ADD R3, R6
        LDI td_cell
        MOV R6, R0
        LINK
        JMP R6
        NOP
        ADD R2, 1
        LDI td_lr_num
        MOV R6, R0
        LD LR, R6, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_status: row 23: "ted", buffer name, dirty mark, line:col and message.
; ---------------------------------------------------------------------
td_status:
        LDI td_lr_stat
        MOV R2, R0
        ST LR, R2, 0
        ; clear row 23
        LSI R6, 0
td_stat_clear:
        LDI SCR_COLS
        MOV R2, R0
        CMP R6, R2
        JNC td_stat_app
        NOP
        LDI 23
        MOV R1, R0
        MOV R2, R6
        LDI 32
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R6, 1
        LDI td_stat_clear
        MOV PC, R0
        NOP
        NOP
td_stat_app:
        ; The app name always comes first, so the line is identifiable even
        ; before a file exists.
        LDI 23
        MOV R1, R0
        LSI R2, 0
        LDI td_status_app
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_draw_text
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; A new, not-yet-named buffer says so; a slice shows its name.
        LDI td_slice
        MOV R2, R0
        LD R3, R2, 0
        LSI R0, -1
        MOV R2, R0
        CMP R3, R2
        JNZ td_stat_name
        NOP
        LDI td_namelen
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JNZ td_stat_name
        NOP
        LDI 23
        MOV R1, R0
        LDI STAT_NAME_COL
        MOV R2, R0
        LDI td_status_new
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_draw_text
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_stat_star
        MOV PC, R0
        NOP
td_stat_name:
        LDI NAME_BUF
        MOV R7, R0
        LDI STAT_NAME_COL
        MOV R8, R0
td_stat_name_loop:
        LD R3, R7, 0
        AND R3, R3
        JZ td_stat_star
        NOP
        LDI STAT_NAME_END
        MOV R2, R0
        CMP R8, R2
        JNC td_stat_star
        NOP
        LDI 23
        MOV R1, R0
        MOV R2, R8
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R7, 1
        ADD R8, 1
        LDI td_stat_name_loop
        MOV PC, R0
        NOP
        NOP
td_stat_star:
        LDI td_dirty
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_stat_pos
        NOP
        LDI 23
        MOV R1, R0
        LDI STAT_STAR_COL
        MOV R2, R0
        LDI '*'
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
td_stat_pos:
        LDI 23
        MOV R1, R0
        LDI STAT_L_COL
        MOV R2, R0
        LDI 'L'
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; line digits
        LDI 23
        MOV R1, R0
        LDI STAT_LINE_COL
        MOV R2, R0
        LDI td_cline
        MOV R3, R0
        LD R3, R3, 0
        ADD R3, 1
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_num4
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; ':'
        LDI 23
        MOV R1, R0
        LDI STAT_COLON_COL
        MOV R2, R0
        LDI ':'
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; column digits
        LDI 23
        MOV R1, R0
        LDI STAT_COL_COL
        MOV R2, R0
        LDI td_ccol
        MOV R3, R0
        LD R3, R3, 0
        ADD R3, 1
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_num4
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; message
        LDI MSG_BUF
        MOV R7, R0
        LDI STAT_MSG_COL
        MOV R8, R0
td_stat_msg:
        LD R3, R7, 0
        AND R3, R3
        JZ td_stat_done
        NOP
        LDI SCR_COLS
        MOV R2, R0
        CMP R8, R2
        JNC td_stat_done
        NOP
        LDI 23
        MOV R1, R0
        MOV R2, R8
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R7, 1
        ADD R8, 1
        LDI td_stat_msg
        MOV PC, R0
        NOP
        NOP
td_stat_done:
        LDI td_lr_stat
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_draw_text: R1 row, R2 col, R3 = NUL string, R4 attr.
; ---------------------------------------------------------------------
td_draw_text:
        ; Save the arguments before R2 is reused for the saved-LR cell.
        MOV R6, R3
        MOV R7, R1
        MOV R8, R2
        MOV R9, R4
        LDI td_lr_str
        MOV R2, R0
        ST LR, R2, 0
td_dt_loop:
        LDS R3, CS, R6
        AND R3, R3
        JZ td_dt_done
        NOP
        MOV R1, R7
        MOV R2, R8
        MOV R4, R9
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R6, 1
        ADD R8, 1
        LDI td_dt_loop
        MOV PC, R0
        NOP
td_dt_done:
        LDI td_lr_str
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_set_msg: R3 = NUL string -> MSG_BUF.
; ---------------------------------------------------------------------
td_set_msg:
        LDI MSG_BUF
        MOV R1, R0
        MOV R2, R3
td_sm_loop:
        LDS R0, CS, R2
        ST R0, R1, 0
        AND R0, R0
        JZ td_sm_done
        NOP
        ADD R1, 1
        ADD R2, 1
        LDI td_sm_loop
        MOV PC, R0
        NOP
td_sm_done:
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_ask_name: prompt on the status row and read the name into NAME_BUF.
; ---------------------------------------------------------------------
td_ask_name:
        LDI td_lr_ask
        MOV R2, R0
        ST LR, R2, 0
        LDI NAME_BUF
        MOV R2, R0
        LSI R3, 0
        ST R3, R2, 0
        LDI td_namelen
        MOV R2, R0
        ST R3, R2, 0
        ; clear the status row before the prompt
        LSI R6, 0
td_ask_clear:
        LDI SCR_COLS
        MOV R2, R0
        CMP R6, R2
        JNC td_ask_prompt
        NOP
        LDI 23
        MOV R1, R0
        MOV R2, R6
        LDI 32
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ADD R6, 1
        LDI td_ask_clear
        MOV PC, R0
        NOP
td_ask_prompt:
        LDI 23
        MOV R1, R0
        LSI R2, 0
        LDI td_prompt
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_draw_text
        MOV R5, R0
        LINK
        JMP R5
        NOP
td_ask_key:
        ; BIOS getch, as in td_wait; stay here while no key is waiting.
        LDI 4
        SWI
        SMV R3, AR0
        LSI R0, -1
        CMP R3, R0
        JZ td_ask_key
        NOP
        LDI td_tmp
        MOV R2, R0
        ST R3, R2, 0
        LDI td_tmp
        MOV R3, R0
        LD R3, R3, 0
        ; CR / LF
        LDI 13
        MOV R2, R0
        CMP R3, R2
        JZ td_ask_done
        NOP
        LDI 10
        MOV R2, R0
        CMP R3, R2
        JZ td_ask_done
        NOP
        ; BS / DEL
        LDI 8
        MOV R2, R0
        CMP R3, R2
        JZ td_ask_bs
        NOP
        LDI 127
        MOV R2, R0
        CMP R3, R2
        JZ td_ask_bs
        NOP
        ; printable only
        LDI 32
        MOV R2, R0
        CMP R3, R2
        JC td_ask_key
        NOP
        LDI 127
        MOV R2, R0
        CMP R3, R2
        JNC td_ask_key
        NOP
        ; slice names are at most 12 characters
        LDI td_namelen
        MOV R2, R0
        LD R6, R2, 0
        LDI 12
        MOV R5, R0
        CMP R6, R5
        JNC td_ask_key
        NOP
        ; NAME_BUF[len] = char
        LDI NAME_BUF
        MOV R1, R0
        ADD R1, R6
        LDI td_tmp
        MOV R5, R0
        LD R3, R5, 0
        ST R3, R1, 0
        ADD R1, 1
        LSI R3, 0
        ST R3, R1, 0
        ADD R6, 1
        ST R6, R2, 0
        ; draw at row 23, col 10 + len - 1
        LDI 23
        MOV R1, R0
        MOV R2, R6
        ADD R2, 9
        LDI td_tmp
        MOV R5, R0
        LD R3, R5, 0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_ask_key
        MOV PC, R0
        NOP
td_ask_bs:
        LDI td_namelen
        MOV R2, R0
        LD R6, R2, 0
        AND R6, R6
        JZ td_ask_key
        NOP
        SUB R6, 1
        ST R6, R2, 0
        LDI NAME_BUF
        MOV R1, R0
        ADD R1, R6
        LSI R3, 0
        ST R3, R1, 0
        ; erase the last character cell
        LDI 23
        MOV R1, R0
        MOV R2, R6
        ADD R2, 10
        LDI 32
        MOV R3, R0
        LDI 0x7800
        MOV R0, R0 << 1
        MOV R4, R0
        LDI td_cell
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_ask_key
        MOV PC, R0
        NOP
td_ask_done:
        LDI td_lr_ask
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_load: follow the BF slice chain into the gap buffer. The chain is
; read twice: once to count slices and trim the last one's LF padding,
; then once to copy 2040 cells per slice to the end of the gap.
; ---------------------------------------------------------------------
td_load:
        LDI td_lr_load
        MOV R2, R0
        ST LR, R2, 0
        LDI td_device
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_ld_bf
        NOP
        LDI td_load_sd
        MOV PC, R0
        NOP
td_ld_bf:
        LSI R7, 2
        LDI NAME_BUF
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LDI td_slice
        MOV R2, R0
        ST R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JZ td_load_new
        NOP

        ; ---- count the chain and validate every header -----------------
        LSI R3, 0
        LDI td_count
        MOV R2, R0
        ST R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R6, R2, 0
td_ld_count:
        LDI td_nxt
        MOV R2, R0
        LD R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JZ td_ld_count_done
        NOP
        LDI 512
        MOV R3, R0
        CMP R6, R3
        JC td_ld_range_ok
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP
td_ld_range_ok:
        LSI R7, 11
        MOV R1, R6
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_ld_read_ok
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP
td_ld_read_ok:
        LDI RAW_BUF
        MOV R2, R0
        LD R3, R2, 0
        LDI 0x007F
        MOV R4, R0
        AND R3, R4
        LDI 3
        MOV R4, R0
        CMP R3, R4
        JZ td_ld_type_ok
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP
td_ld_type_ok:
        LDI td_count
        MOV R2, R0
        LD R3, R2, 0
        ADD R3, 1
        ST R3, R2, 0
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 1
        LD R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R3, R2, 0
        LDI td_ld_count
        MOV PC, R0
        NOP
td_ld_count_done:
        LDI td_count
        MOV R2, R0
        LD R3, R2, 0
        LDI 18
        MOV R4, R0
        CMP R3, R4
        JC td_ld_count_ok
        NOP
        LDI td_load_too_big
        MOV PC, R0
        NOP
td_ld_count_ok:
        ; the last slice is still in RAW_BUF; trim its LF padding
        LDI 2039
        MOV R6, R0
        LDI RAW_BUF
        MOV R1, R0
        ADD R1, 8
td_ld_trim:
        MOV R2, R1
        ADD R2, R6
        LD R3, R2, 0
        LDI 10
        MOV R4, R0
        CMP R3, R4
        JNZ td_ld_trim_done
        NOP
        AND R6, R6
        JZ td_ld_trim_zero
        NOP
        SUB R6, 1
        LDI td_ld_trim
        MOV PC, R0
        NOP
td_ld_trim_done:
        ADD R6, 1
        LDI td_ld_trim_store
        MOV PC, R0
        NOP
td_ld_trim_zero:
        LSI R6, 0
td_ld_trim_store:
        LDI td_count
        MOV R2, R0
        LD R3, R2, 0
        SUB R3, 1
        MOV R4, R3
        MOV R5, R4
        SL R5, 11                   ; (count-1) * 2048
        SL R4, 3                    ; (count-1) * 8
        SUB R5, R4                  ; (count-1) * 2040
        ADD R5, R6                  ; plus the last slice's length
        LDI 1
        SL R0, 15                   ; 0x8000: the gap buffer's size
        ADD R0, 1                   ; 0x8001: total may be exactly 0x8000
        CMP R5, R0
        JC td_ld_fits
        NOP
        LDI td_load_too_big
        MOV PC, R0
        NOP
td_ld_fits:
        LDI td_total
        MOV R2, R0
        ST R5, R2, 0
        LDI 0x6000  ; sign-extends to 0xC000
        MOV R0, R0 << 1
        MOV R3, R0
        SUB R3, R5
        LDI td_post
        MOV R2, R0
        ST R3, R2, 0
        LDI td_len
        MOV R2, R0
        ST R5, R2, 0
        LSI R3, 0
        LDI td_cur
        MOV R2, R0
        ST R3, R2, 0
        LDI td_off
        MOV R2, R0
        ST R3, R2, 0
        LDI 0x4000                  ; the text starts here
        MOV R3, R0
        LDI td_pre
        MOV R2, R0
        ST R3, R2, 0

        ; ---- copy the payloads -----------------------------------------
        LDI td_slice
        MOV R2, R0
        LD R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R3, R2, 0
td_ld_copy:
        LDI td_nxt
        MOV R2, R0
        LD R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JZ td_ld_copy_done
        NOP
        LSI R7, 11
        MOV R1, R6
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_ld_copy_read_ok
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP
td_ld_copy_read_ok:
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 1
        LD R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R3, R2, 0
        LDI td_post
        MOV R2, R0
        LD R1, R2, 0
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        ADD R1, R3
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 8
        LSI R5, 0
td_ld_copy_char:
        LD R3, R2, 0
        ST R3, R1, 0
        ADD R1, 1
        ADD R2, 1
        ADD R5, 1
        LDI 2040
        MOV R3, R0
        CMP R5, R3
        JNZ td_ld_copy_char
        NOP
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        LDI 2040
        MOV R4, R0
        ADD R3, R4
        ST R3, R2, 0
        LDI td_ld_copy
        MOV PC, R0
        NOP
td_ld_copy_done:
        LSI R3, 0
        LDI td_dirty
        MOV R2, R0
        ST R3, R2, 0
        LDI td_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_msg_empty
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_load
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

td_load_new:
        LSI R0, -1
        MOV R3, R0
        LDI td_slice
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_len
        MOV R2, R0
        ST R3, R2, 0
        LDI 0x4000
        MOV R3, R0
        LDI td_pre
        MOV R2, R0
        ST R3, R2, 0
        LDI 0x6000
        MOV R0, R0 << 1
        MOV R3, R0
        LDI td_post
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_cur
        MOV R2, R0
        ST R3, R2, 0
        LDI td_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_dirty
        MOV R2, R0
        ST R3, R2, 0
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_msg_new
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_load
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

td_load_bad:
        ; The name prompt overwrote the status row; repaint the old buffer
        ; under the error message.
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_msg_bad
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_load
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

td_load_too_big:
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_msg_too_big
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_load
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_sd_mount: BDOS 40 first; on a remount/absence run sd-init and mount.
; Returns R0 = 0 ready, -1 failed. Preserves the caller's LR.
; ---------------------------------------------------------------------
td_sd_mount:
        LDI td_lr_mount
        MOV R2, R0
        ST LR, R2, 0
        ; Pick the device the launcher stored: 2 = IF, otherwise SD.
        LDI td_device
        MOV R2, R0
        LD R1, R2, 0
        LDI 2
        MOV R3, R0
        CMP R1, R3
        JNZ td_sd_mount_sd
        NOP
        ; select IF (BDOS 41, R1 = 1)
        LSI R1, 1
        LDI 41
        MOV R7, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        ; Internal FAT: the Forth layer already selected it. Mount in place.
        LDI 33
        MOV R7, R0
        LSI R1, -1
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JNZ td_sd_mount_fail
        NOP
        LDI td_sd_mount_ok
        MOV PC, R0
        NOP
td_sd_mount_sd:
        ; select SD (BDOS 41, R1 = 0)
        LSI R1, 0
        LDI 41
        MOV R7, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI 40
        MOV R7, R0
        LSI R1, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_sd_mount_ok
        LDI 30
        MOV R7, R0
        LSI R1, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JNZ td_sd_mount_fail
        LDI 33
        MOV R7, R0
        LSI R1, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JNZ td_sd_mount_fail
td_sd_mount_ok:
        LDI td_lr_mount
        MOV R2, R0
        LD LR, R2, 0
        LSI R0, 0
        JMP LR
        NOP
td_sd_mount_fail:
        LDI td_lr_mount
        MOV R2, R0
        LD LR, R2, 0
        LSI R0, -1
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_load_sd: find the FAT file, size it, open it for read and copy up to
; 32 KB into the gap. A missing name starts a named new buffer.
; ---------------------------------------------------------------------
td_load_sd:
        LDI td_sd_mount
        MOV R4, R0
        LINK
        JMP R4
        NOP
        AND R0, R0
        JNZ td_load_bad
        ; find { nameZ, out }
        LDI NAME_BUF
        MOV R3, R0
        LDI td_io
        MOV R2, R0
        ST R3, R2, 0
        LDI td_findout
        MOV R3, R0
        LDI td_io + 1
        MOV R2, R0
        ST R3, R2, 0
        LDI 39
        MOV R7, R0
        LDI td_io
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JNZ td_load_new
        ; size: high cell must be zero and low <= 0x8000
        LDI td_findout
        MOV R2, R0
        ADD R2, 15
        LD R3, R2, 0
        AND R3, R3
        JNZ td_load_too_big
        LDI td_findout
        MOV R2, R0
        ADD R2, 14
        LD R5, R2, 0
        LDI 1
        SL R0, 15
        ADD R0, 1
        CMP R5, R0
        JC td_sd_size_ok
        NOP
        LDI td_load_too_big
        MOV PC, R0
        NOP
td_sd_size_ok:
        LDI td_total
        MOV R2, R0
        ST R5, R2, 0
        LDI 34
        MOV R7, R0
        LDI NAME_BUF
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LSI R0, -1
        MOV R2, R0
        CMP R6, R2
        JNZ td_sd_open_ok
        NOP
        LDI 5
        MOV R2, R0
        CMP R1, R2
        JZ td_load_new
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP
td_sd_open_ok:
        LDI td_handle
        MOV R2, R0
        ST R6, R2, 0
        LDI td_total
        MOV R2, R0
        LD R5, R2, 0
        LDI td_len
        MOV R2, R0
        ST R5, R2, 0
        LDI 0x6000
        MOV R0, R0 << 1
        MOV R3, R0
        SUB R3, R5
        LDI td_post
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_cur
        MOV R2, R0
        ST R3, R2, 0
        LDI td_top
        MOV R2, R0
        ST R3, R2, 0
        LDI td_off
        MOV R2, R0
        ST R3, R2, 0
        LDI 0x4000
        MOV R3, R0
        LDI td_pre
        MOV R2, R0
        ST R3, R2, 0
td_sd_read_loop:
        LDI td_total
        MOV R2, R0
        LD R5, R2, 0
        AND R5, R5
        JZ td_sd_read_done
        LDI 512
        MOV R3, R0
        CMP R5, R3
        JC td_sd_read_n
        NOP
        MOV R5, R3
td_sd_read_n:
        LDI td_handle
        MOV R2, R0
        LD R3, R2, 0
        LDI td_io
        MOV R2, R0
        ST R3, R2, 0
        LDI td_post
        MOV R2, R0
        LD R3, R2, 0
        LDI td_off
        MOV R2, R0
        LD R6, R2, 0
        ADD R3, R6
        LDI td_io + 1
        MOV R2, R0
        ST R3, R2, 0
        LDI td_io + 2
        MOV R2, R0
        ST R5, R2, 0
        LDI 35
        MOV R7, R0
        LDI td_io
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LSI R0, -1
        MOV R2, R0
        CMP R6, R2
        JZ td_sd_read_bad
        NOP
        AND R6, R6
        JZ td_sd_read_bad
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        ADD R3, R6
        ST R3, R2, 0
        LDI td_total
        MOV R2, R0
        LD R3, R2, 0
        SUB R3, R6
        ST R3, R2, 0
        LDI td_sd_read_loop
        MOV PC, R0
        NOP
td_sd_read_done:
        LDI 37
        MOV R7, R0
        LDI td_handle
        MOV R2, R0
        LD R1, R2, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_reset_view
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_msg_empty
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_load
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP
td_sd_read_bad:
        LDI 37
        MOV R7, R0
        LDI td_handle
        MOV R2, R0
        LD R1, R2, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_load_bad
        MOV PC, R0
        NOP

; ---------------------------------------------------------------------
; td_fill_chunk: R6 = logical start; fill RAW_BUF+8..+2047 with 2040
; characters (LF past td_len). The gap is split at td_cur, so a character
; comes from 0x4000+off before the cursor and from td_post+off-cur after.
; ---------------------------------------------------------------------
td_fill_chunk:
        LDI RAW_BUF
        MOV R1, R0
        ADD R1, 8
        LSI R5, 0
td_fill_loop:
        MOV R7, R6
        ADD R7, R5
        LDI td_len
        MOV R2, R0
        LD R3, R2, 0
        CMP R7, R3
        JC td_fill_have
        NOP
        LDI 10
        MOV R3, R0
        LDI td_fill_store
        MOV PC, R0
        NOP
td_fill_have:
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        CMP R7, R3
        JC td_fill_pre
        NOP
        LDI td_post
        MOV R2, R0
        LD R4, R2, 0
        MOV R2, R7
        SUB R2, R3
        ADD R4, R2
        LD R3, R4, 0
        LDI td_fill_store
        MOV PC, R0
        NOP
td_fill_pre:
        LDI 0x4000
        MOV R4, R0
        ADD R4, R7
        LD R3, R4, 0
td_fill_store:
        ST R3, R1, 0
        ADD R1, 1
        ADD R5, 1
        LDI 2040
        MOV R3, R0
        CMP R5, R3
        JNZ td_fill_loop
        NOP
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_save: free the old chain, write the first slice and append as many
; continuation slices as the text needs. The first slice keeps its header
; (and directory entry); every continuation gets type TEXT|0x80 and the
; same name through falloc.
; ---------------------------------------------------------------------
td_save:
        LDI td_lr_save
        MOV R2, R0
        ST LR, R2, 0
        ; An unnamed buffer asks for its name only now, on the first save.
        LDI td_slice
        MOV R2, R0
        LD R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JNZ td_save_ready
        NOP
        LDI td_namelen
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JNZ td_save_ready
        NOP
        LDI td_ask_name
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_namelen
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JNZ td_save_ready
        NOP
        LDI td_save_no_name
        MOV PC, R0
        NOP
td_save_ready:
        LDI td_device
        MOV R2, R0
        LD R3, R2, 0
        AND R3, R3
        JZ td_save_bf
        NOP
        LDI td_save_sd
        MOV PC, R0
        NOP
td_save_bf:
        LDI td_slice
        MOV R2, R0
        LD R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JNZ td_save_have
        NOP
        LDI 27
        MOV R7, R0
        LDI NAME_BUF
        MOV R1, R0
        LSI R4, 3
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LSI R0, -1
        MOV R2, R0
        CMP R6, R2
        JNZ td_save_created
        NOP
        LDI td_save_create_fail
        MOV PC, R0
        NOP
td_save_created:
        LDI td_slice
        MOV R2, R0
        ST R6, R2, 0
td_save_have:
        ; ---- free every old continuation -------------------------------
        LSI R7, 11
        LDI td_slice
        MOV R2, R0
        LD R1, R2, 0
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_sv_io_ok0
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_io_ok0:
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 1
        LD R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R3, R2, 0
td_sv_free:
        LDI td_nxt
        MOV R2, R0
        LD R6, R2, 0
        LSI R0, -1
        MOV R3, R0
        CMP R6, R3
        JZ td_sv_freed
        NOP
        LDI 512
        MOV R3, R0
        CMP R6, R3
        JC td_sv_free_range
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_free_range:
        ; read the continuation to learn its link, then free it
        LSI R7, 11
        MOV R1, R6
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_sv_io_ok1
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_io_ok1:
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 1
        LD R3, R2, 0
        LDI td_off
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 1
        LDI td_req
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_req + 1
        MOV R2, R0
        ST R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        LD R3, R2, 0
        LDI td_req + 2
        MOV R2, R0
        ST R3, R2, 0
        LSI R3, 0
        LDI td_req + 3
        MOV R2, R0
        ST R3, R2, 0
        LSI R7, 8
        LDI td_req
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R4, R0
        LSI R0, -1
        MOV R2, R0
        CMP R4, R2
        JNZ td_sv_free_ok
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_free_ok:
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        LDI td_nxt
        MOV R2, R0
        ST R3, R2, 0
        LDI td_sv_free
        MOV PC, R0
        NOP
td_sv_freed:
        ; ---- write the first slice ------------------------------------
        LSI R7, 11
        LDI td_slice
        MOV R2, R0
        LD R1, R2, 0
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        AND R0, R0
        JZ td_sv_io_ok2
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_io_ok2:
        LDI RAW_BUF
        MOV R2, R0
        ADD R2, 1
        LSI R3, -1
        ST R3, R2, 0
        LSI R6, 0
        LDI td_fill_chunk
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI 0x2FB8
        MOV R2, R0
        LDI 2048
        MOV R3, R0
        ST R3, R2, 0
        LSI R7, 7
        LDI td_slice
        MOV R2, R0
        LD R1, R2, 0
        LDI RAW_BUF
        MOV R4, R0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R4, R0
        LDI 0x0800
        MOV R2, R0
        CMP R4, R2
        JZ td_sv_first_ok
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_first_ok:
        ; ---- append the remaining 2040-character chunks ---------------
        LDI td_slice
        MOV R2, R0
        LD R3, R2, 0
        LDI td_newprev
        MOV R2, R0
        ST R3, R2, 0
        LDI 2040
        MOV R3, R0
        LDI td_off
        MOV R2, R0
        ST R3, R2, 0
td_sv_chain:
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R2, R0
        LD R4, R2, 0
        CMP R3, R4
        JC td_sv_chain_more
        NOP
        LDI td_sv_chain_done
        MOV PC, R0
        NOP
td_sv_chain_more:
        MOV R6, R3
        LDI td_fill_chunk
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LSI R3, 0
        LDI td_req
        MOV R2, R0
        ST R3, R2, 0
        LDI NAME_BUF
        MOV R3, R0
        LDI td_req + 1
        MOV R2, R0
        ST R3, R2, 0
        LDI td_newprev
        MOV R2, R0
        LD R3, R2, 0
        LDI td_req + 2
        MOV R2, R0
        ST R3, R2, 0
        LDI RAW_BUF
        MOV R3, R0
        LDI td_req + 3
        MOV R2, R0
        ST R3, R2, 0
        LSI R7, 8
        LDI td_req
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R4, R0
        LSI R0, -1
        MOV R2, R0
        CMP R4, R2
        JNZ td_sv_chain_ok
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP
td_sv_chain_ok:
        LDI td_newprev
        MOV R2, R0
        ST R4, R2, 0
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        LDI 2040
        MOV R4, R0
        ADD R3, R4
        ST R3, R2, 0
        LDI td_sv_chain
        MOV PC, R0
        NOP
td_sv_chain_done:
        LDI td_dirty
        MOV R2, R0
        LSI R3, 0
        ST R3, R2, 0
        LDI td_quit
        MOV R2, R0
        ST R3, R2, 0
        LDI td_msg_saved
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_save
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_save_sd: create/truncate the FAT file and write the gap text in
; 2040-byte spans. No BF slices and no LF padding.
; ---------------------------------------------------------------------
td_save_sd:
        LDI td_sd_mount
        MOV R4, R0
        LINK
        JMP R4
        NOP
        AND R0, R0
        JNZ td_save_fail
        LDI 34
        MOV R7, R0
        LDI NAME_BUF
        MOV R1, R0
        LSI R4, 1
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LSI R0, -1
        MOV R2, R0
        CMP R6, R2
        JNZ td_sd_save_open_ok
        NOP
        LDI td_save_create_fail
        MOV PC, R0
        NOP
td_sd_save_open_ok:
        LDI td_handle
        MOV R2, R0
        ST R6, R2, 0
        LSI R3, 0
        LDI td_off
        MOV R2, R0
        ST R3, R2, 0
td_sd_write_loop:
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        LDI td_len
        MOV R2, R0
        LD R4, R2, 0
        CMP R3, R4
        JC td_sd_write_more
        NOP
        LDI td_sd_write_done
        MOV PC, R0
        NOP
td_sd_write_more:
        MOV R5, R4
        SUB R5, R3
        LDI 2040
        MOV R4, R0
        CMP R5, R4
        JC td_sd_write_n
        NOP
        MOV R5, R4
td_sd_write_n:
        LDI td_total
        MOV R2, R0
        ST R5, R2, 0
        MOV R6, R3
        LDI td_fill_span
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_handle
        MOV R2, R0
        LD R3, R2, 0
        LDI td_io
        MOV R2, R0
        ST R3, R2, 0
        LDI RAW_BUF
        MOV R3, R0
        LDI td_io + 1
        MOV R2, R0
        ST R3, R2, 0
        LDI td_total
        MOV R2, R0
        LD R3, R2, 0
        LDI td_io + 2
        MOV R2, R0
        ST R3, R2, 0
        LDI 36
        MOV R7, R0
        LDI td_io
        MOV R1, R0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R6, R0
        LSI R0, -1
        MOV R2, R0
        CMP R6, R2
        JZ td_sd_write_bad
        NOP
        LDI td_total
        MOV R2, R0
        LD R3, R2, 0
        CMP R6, R3
        JNZ td_sd_write_bad
        NOP
        LDI td_off
        MOV R2, R0
        LD R3, R2, 0
        ADD R3, R6
        ST R3, R2, 0
        LDI td_sd_write_loop
        MOV PC, R0
        NOP
td_sd_write_done:
        LDI 37
        MOV R7, R0
        LDI td_handle
        MOV R2, R0
        LD R1, R2, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        MOV R4, R0
        LSI R0, -1
        MOV R2, R0
        CMP R4, R2
        JZ td_save_fail
        NOP
        LDI td_dirty
        MOV R2, R0
        LSI R3, 0
        ST R3, R2, 0
        LDI td_quit
        MOV R2, R0
        ST R3, R2, 0
        LDI td_msg_saved
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_save
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP
td_sd_write_bad:
        LDI 37
        MOV R7, R0
        LDI td_handle
        MOV R2, R0
        LD R1, R2, 0
        LSI R4, 0
        LDI td_bdos
        MOV R5, R0
        LINK
        JMP R5
        NOP
        LDI td_save_fail
        MOV PC, R0
        NOP

; ---------------------------------------------------------------------
; td_fill_span: R6 = logical start, td_total = count. Fill RAW_BUF from
; cell 0 with exactly that many text characters (no padding).
; ---------------------------------------------------------------------
td_fill_span:
        LDI RAW_BUF
        MOV R1, R0
        LSI R5, 0
td_span_loop:
        LDI td_total
        MOV R2, R0
        LD R3, R2, 0
        CMP R5, R3
        JZ td_span_done
        NOP
        MOV R7, R6
        ADD R7, R5
        LDI td_len
        MOV R2, R0
        LD R3, R2, 0
        CMP R7, R3
        JC td_span_have
        NOP
        LDI 10
        MOV R3, R0
        LDI td_span_store
        MOV PC, R0
        NOP
td_span_have:
        LDI td_cur
        MOV R2, R0
        LD R3, R2, 0
        CMP R7, R3
        JC td_span_pre
        NOP
        LDI td_post
        MOV R2, R0
        LD R8, R2, 0
        MOV R2, R7
        SUB R2, R3
        ADD R8, R2
        LD R3, R8, 0
        LDI td_span_store
        MOV PC, R0
        NOP
td_span_pre:
        LDI 0x4000
        MOV R8, R0
        ADD R8, R7
        LD R3, R8, 0
td_span_store:
        ST R3, R1, 0
        ADD R1, 1
        ADD R5, 1
        LDI td_span_loop
        MOV PC, R0
        NOP
td_span_done:
        JMP LR
        NOP

td_save_io_fail:
        LDI td_save_fail
        MOV PC, R0
        NOP
td_save_no_name:
        LDI td_msg_noname
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_save
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP
td_save_fail:
        LDI td_msg_sfail
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_save
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP
td_save_create_fail:
        LDI td_msg_cfail
        MOV R3, R0
        LDI td_set_msg
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_save
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; td_open: ask for a name and load it.
; ---------------------------------------------------------------------
td_open:
        LDI td_lr_open
        MOV R2, R0
        ST LR, R2, 0
        LDI td_ask_name
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_load
        MOV R4, R0
        LINK
        JMP R4
        NOP
        LDI td_lr_open
        MOV R2, R0
        LD LR, R2, 0
        JMP LR
        NOP

; ---------------------------------------------------------------------
; Strings (one character per cell).
; ---------------------------------------------------------------------
td_prompt:
    .text "ted file: "
td_status_app:
    .text "ted"
td_status_new:
    .text "(new buffer)"
td_msg_empty:
    .word 0
td_msg_new:
    .text "new file"
td_msg_bad:
    .text "not a text slice"
td_msg_full:
    .text "buffer full"
td_msg_too_big:
    .text "source too large"
td_msg_saved:
    .text "saved"
td_msg_noname:
    .text "save: no name"
td_msg_sfail:
    .text "save failed"
td_msg_cfail:
    .text "create failed"
td_msg_dirty:
    .text "unsaved: ^S save, ^Q again"
