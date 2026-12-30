; =====================================================================
; asm/shell.asm - native D16BOARD resident shell (segment 0x9000).
;
; The shell is loaded as a BF type-4 binary by the kernel before any Forth
; source runs. It speaks to the hardware through the BIOS SWI table and the
; resident BDOS chapter (CS=0x4000): no Forth dictionary is needed until the
; user types `forth`.
;
; Memory: CS=DS=SS=0x9000, stack/scratch below the code/data block. All data
; and buffers live in this segment, so the kernel's DS dictionary and data
; stack stay untouched while the shell runs.
; =====================================================================

.equ SH_SEG, 0x9000

; Kernel DS (ES=0x1000) cells used only by the Forth command bridge.
.equ SH_K_OUTIN, 0xFA12

; Fixed entry offsets used by the kernel and the Forth bridge.
.equ SH_ENTRY_MAIN, 0x0000
.equ SH_ENTRY_CMD,  0x0010

; ---------------------------------------------------------------------
; Fixed entry stubs
; ---------------------------------------------------------------------
.org 0x0000
sh_entry_main:
    LDI sh_main
    MOV PC, R0
    NOP
.org 0x0010
sh_entry_cmd:
    LDI sh_cmd_entry
    MOV PC, R0
    NOP
.org 0x0040
.code
; ---------------------------------------------------------------------
; sh_main - interactive shell loop, entered from the kernel at boot or from
; a Forth `shell` command. R10:R11 holds the far return pair.
; ---------------------------------------------------------------------
sh_main:
    LDI 0x4800
    MOV R0, R0 << 1
    MVS DS, R0
    MVS SS, R0
    LDI 0x7000
    MOV R0, R0 << 1
    MOV SP, R0
    LDI 0x1000
    MVS ES, R0
    LDI sh_ret_cs
    MOV R2, R0
    ST R10, R2, 0
    ST R11, R2, 1
    LDI sh_in_cmd_entry
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0

    ; Clear the console and show the shell banner.
    LDI 1
    SWI
    LDI sh_msg_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_msg_default
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP

sh_main_loop:
    LDI sh_prompt_s
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_readline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_pos
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_next
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; A blank line returns to the prompt.
    LDI sh_toklen
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_main_loop
    NOP
    LDI sh_dispatch
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_main_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
; Leave the interactive shell and return to the kernel continuation.
sh_main_return:
    LDI sh_ret_cs
    MOV R2, R0
    LD R10, R2, 0
    LD R11, R2, 1
    JML R10
    NOP

; ---------------------------------------------------------------------
; sh_cmd_entry - execute one shell command from a Forth line.
; The kernel passes: R4 = command id, R5 = >IN offset, R6 = TIB pointer.
; The remaining line is copied from kernel DS (ES=0x1000) into sh_line, the
; command runs, and the new >IN offset is written to SH_K_OUTIN.
; ---------------------------------------------------------------------
sh_cmd_entry:
    ; Switch to the shell segment first, then save the caller's DS so the
    ; line bridge reads/writes the Forth app's TIB at ES:0xFA12 regardless of
    ; whether the caller runs in DS=0x1000 or the FORTH.EXE DS=0x6000.
    MVS R1, DS
    LDI 0x4800
    MOV R0, R0 << 1
    MVS DS, R0
    MVS SS, R0
    ; Use a dedicated stack below the suspended shell's frames (the main shell
    ; stack lives at 0xE000 in this segment); otherwise a Forth shell-cmd
    ; overwrites the saved return frames that bye must unwind through.
    LDI 0x5800
    MOV R0, R0 << 1
    MOV SP, R0
    ; Keep the outer active-app return pair across a nested special-app call
    ; (ted) made by a shell command from Forth.  Only R2/R3 are scratch here:
    ; R4/R5/R6 still carry the command id, >IN and TIB.
    LDI sh_app_lr
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_cmd_outer_lr
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_app_lr
    MOV R2, R0
    LD R3, R2, 1
    LDI sh_cmd_outer_lr
    MOV R2, R0
    ST R3, R2, 1
    LDI sh_kern_ds
    MOV R2, R0
    ST R1, R2, 0
    LDI sh_kern_ds
    MOV R2, R0
    LD R1, R2, 0
    MVS ES, R1
    LDI sh_kern_tib
    MOV R2, R0
    ST R6, R2, 0
    ST R5, R2, 1
    LDI sh_cmd_id
    MOV R2, R0
    ST R4, R2, 0
    LDI sh_ret_cs
    MOV R2, R0
    ST R10, R2, 0
    ST R11, R2, 1

    ; Copy the remaining Forth input line into sh_line (up to 127 cells).
    LDI sh_kern_tib
    MOV R2, R0
    LD R3, R2, 0             ; TIB offset in kernel DS
    LD R4, R2, 1             ; >IN offset
    ADD R3, R4               ; first char address in kernel DS
    LSI R5, 0                ; count
    LDI sh_line
    MOV R6, R0
sh_copy_line:
    LDS R1, ES, R3
    LDI 0
    CMP R1, R0
    JZ sh_copy_done
    NOP
    LDI 127
    MOV R2, R0
    CMP R5, R2
    JZ sh_copy_done
    NOP
    ST R1, R6, 0
    ADD R3, 1
    ADD R6, 1
    ADD R5, 1
    MOV R12, R0
    LDI sh_copy_line
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_copy_done:
    LSI R1, 0
    ST R1, R6, 0
    ; Store the new >IN offset in the shared system segment (DS=0x1000),
    ; where the FORTH.EXE shell-cmd wrapper reads it at 0xFA12.
    LDI sh_kern_tib
    MOV R2, R0
    LD R4, R2, 1
    ADD R4, R5
    LDI 0x1000
    MVS ES, R0
    LDI 0x7D09
    MOV R0, R0 << 1
    MOV R2, R0
    STS R4, ES, R2
    LDI sh_pos
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_cmd_id
    MOV R2, R0
    LD R4, R2, 0
    LSI R5, 1
    LDI sh_in_cmd_entry
    MOV R2, R0
    ST R5, R2, 0
    LDI sh_cmd_exec
    MOV R3, R0
    LINK
    JMP R3
    NOP
sh_cmd_return:
    LDI sh_in_cmd_entry
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_cmd_outer_lr
    MOV R2, R0
    LD R3, R2, 0
    LD R4, R2, 1
    LDI sh_app_lr
    MOV R2, R0
    ST R3, R2, 0
    ST R4, R2, 1
    LDI sh_ret_cs
    MOV R2, R0
    LD R10, R2, 0
    LD R11, R2, 1
    JML R10
    NOP

; sh_cmd_exec: R4 = command id 1..12, calls the handler and returns via LR.
sh_cmd_exec:
    SUB SP, 1
    ST LR, SP, 0
    MOV R2, R4
    SUB R2, 1
    LDI sh_cmd_handlers
    MOV R3, R0
    ADD R2, R3
    LD R4, R2, 0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_handlers:
    .word sh_cmd_dir
    .word sh_cmd_copy
    .word sh_cmd_rename
    .word sh_cmd_delete
    .word sh_cmd_run
    .word sh_cmd_load
    .word sh_cmd_list
    .word sh_cmd_ted
    .word sh_cmd_help
    .word sh_cmd_shell
    .word sh_cmd_cls
    .word sh_cmd_forth
    .word sh_cmd_menu

sh_cmd_table:
    .word sh_cmd_dir_s, 1
    .word sh_cmd_copy_s, 2
    .word sh_cmd_rename_s, 3
    .word sh_cmd_ren_s, 3
    .word sh_cmd_delete_s, 4
    .word sh_cmd_del_s, 4
    .word sh_cmd_run_s, 5
    .word sh_cmd_load_s, 6
    .word sh_cmd_list_s, 7
    .word sh_cmd_ted_s, 8
    .word sh_cmd_help_s, 9
    .word sh_cmd_cls_s, 11
    .word sh_cmd_forth_s, 12
    .word sh_cmd_shell_s, 10
    .word sh_cmd_menu_s, 13
    .word 0, 0

; ---------------------------------------------------------------------
; Basic output
; ---------------------------------------------------------------------
; sh_puts: R0 = NUL-terminated string in this segment.
sh_puts:
    MOV R2, R1
sh_puts_loop:
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_puts_done
    NOP
    LDI 2
    SWI
    ADD R2, 1
    MOV R12, R0
    LDI sh_puts_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_puts_done:
    JMP LR
    NOP

sh_newline:
    LDI 13
    MOV R1, R0
    LDI 2
    SWI
    LDI 10
    MOV R1, R0
    LDI 2
    SWI
    JMP LR
    NOP

; sh_readline: read one line into sh_line, echoing through putch.
sh_readline:
    LDI sh_line
    MOV R2, R0
sh_rl_loop:
    LDI 4
    SWI
    SMV R0, AR0
    MOV R3, R0               ; key
    LSI R1, -1
    CMP R3, R1
    JZ sh_rl_poll_uart
    NOP
    LDI sh_rl_have_key
    MOV PC, R0
    NOP
sh_rl_poll_uart:
    ; The shell console is the PS/2 keyboard, but the UART is also accepted
    ; as a second input stream for host-side smoke automation. The first UART
    ; byte switches on BIOS serial mirror bit 6 (ECHO_FLAG bit 6) so the
    ; shell/.EXE transcript is visible on the host serial port.
    MVS R12, ES
    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; ES = 0xF000 (MMIO)
    LDI 0x0040
    MOV R4, R0
    LDS R7, ES, R4            ; UART status
    LDI 1
    MOV R4, R0
    AND R7, R4
    JZ sh_rl_uart_none
    NOP
    LDI 0x0042
    MOV R4, R0
    LDS R3, ES, R4            ; UART data byte
    LDI 0x00FF
    MOV R4, R0
    AND R3, R4
    LDI 0x0064                ; ECHO_FLAG
    MOV R4, R0
    LDS R7, ES, R4
    LDI 0x0040
    OR R7, R0
    STS R7, ES, R4
    MVS ES, R12
    LDI sh_rl_have_key
    MOV PC, R0
    NOP
sh_rl_uart_none:
    MVS ES, R12
    LDI sh_rl_loop
    MOV PC, R0
    NOP
sh_rl_have_key:
    LDI 13
    MOV R1, R0
    CMP R3, R1
    JZ sh_rl_enter
    NOP
    LDI 10
    MOV R1, R0
    CMP R3, R1
    JZ sh_rl_enter
    NOP
    LDI 8
    MOV R1, R0
    CMP R3, R1
    JZ sh_rl_back
    NOP
    LDI 127
    MOV R1, R0
    CMP R3, R1
    JZ sh_rl_back
    NOP
    ; limit to 127 characters
    LDI sh_line
    MOV R4, R0
    MOV R1, R2
    SUB R1, R4
    LDI 127
    MOV R4, R0
    CMP R1, R4
    JC sh_rl_store
    NOP
    MOV R12, R0
    LDI sh_rl_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_rl_store:
    ST R3, R2, 0
    ADD R2, 1
    MOV R1, R3
    LDI 2
    SWI
    MOV R12, R0
    LDI sh_rl_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_rl_back:
    LDI sh_line
    MOV R1, R0
    CMP R2, R1
    JZ sh_rl_loop
    NOP
    SUB R2, 1
    LDI 8
    MOV R1, R0
    LDI 2
    SWI
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    LDI 8
    MOV R1, R0
    LDI 2
    SWI
    MOV R12, R0
    LDI sh_rl_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_rl_enter:
    LSI R1, 0
    ST R1, R2, 0
    LDI 13
    MOV R1, R0
    LDI 2
    SWI
    LDI 10
    MOV R1, R0
    LDI 2
    SWI
    JMP LR
    NOP

; sh_next: parse the next token from sh_line at sh_pos into sh_tok in place.
sh_next:
    LDI sh_pos
    MOV R2, R0
    LD R4, R2, 0
    LDI sh_line
    MOV R5, R0
    ADD R5, R4
sh_next_skip:
    LD R1, R5, 0
    LDI 0
    CMP R1, R0
    JZ sh_next_eol
    NOP
    LDI ' '
    MOV R3, R0
    CMP R1, R3
    JNZ sh_next_start
    NOP
    ADD R4, 1
    ADD R5, 1
    MOV R12, R0
    LDI sh_next_skip
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_next_eol:
    ST R4, R2, 0
    LDI sh_toklen
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_tok
    MOV R2, R0
    ST R3, R2, 0
    JMP LR
    NOP
sh_next_start:
    LDI sh_tok
    MOV R3, R0               ; dest
    LSI R7, 0                ; count (R7 safe: no SWI here)
sh_next_copy:
    LD R1, R5, 0
    LDI 0
    CMP R1, R0
    JZ sh_next_end
    NOP
    LDI ' '
    MOV R6, R0
    CMP R1, R6
    JZ sh_next_end
    NOP
    ; uppercase
    LDI 'a'
    MOV R6, R0
    CMP R1, R6
    JC sh_next_no_up
    NOP
    LDI 'z'
    MOV R6, R0
    CMP R6, R1
    JC sh_next_no_up
    NOP
    LDI 0x20
    MOV R6, R0
    SUB R1, R6
sh_next_no_up:
    ST R1, R3, 0
    ADD R3, 1
    ADD R5, 1
    ADD R4, 1
    ADD R7, 1
    LDI 31
    MOV R6, R0
    CMP R7, R6
    JC sh_next_copy
    NOP
sh_next_end:
    LSI R1, 0
    ST R1, R3, 0
    ST R4, R2, 0
    LDI sh_toklen
    MOV R2, R0
    ST R7, R2, 0
    JMP LR
    NOP

; sh_streq: R0 = literal string; answer R0=1 when it equals sh_tok.
sh_streq:
    MOV R3, R1
    LDI sh_tok
    MOV R4, R0
sh_se_loop:
    LD R1, R4, 0
    LD R2, R3, 0
    CMP R1, R2
    JNZ sh_se_no
    NOP
    LDI 0
    CMP R1, R0
    JZ sh_se_yes
    NOP
    ADD R4, 1
    ADD R3, 1
    MOV R12, R0
    LDI sh_se_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_se_yes:
    LDI 1
    JMP LR
    NOP
sh_se_no:
    LDI 0
    JMP LR
    NOP

; ---------------------------------------------------------------------
; Command dispatch
; ---------------------------------------------------------------------
sh_dispatch:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_cmd_table
    MOV R2, R0
sh_d_lookup:
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_d_unknown
    NOP
    LDI sh_optmp
    MOV R3, R0
    ST R2, R3, 0
    LDI sh_streq
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_d_found
    NOP
    LDI sh_optmp
    MOV R3, R0
    LD R2, R3, 0
    ADD R2, 2
    LDI sh_d_lookup
    MOV PC, R0
    NOP
sh_d_found:
    LDI sh_optmp
    MOV R3, R0
    LD R2, R3, 0
    LD R4, R2, 1
    LDI sh_cmd_exec
    MOV R3, R0
    LINK
    JMP R3
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP
sh_d_unknown:
    LDI sh_tok
    MOV R3, R0
    LDI sh_tptr
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_toklen
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_tlen
    MOV R2, R0
    ST R1, R2, 0
    LDI sh_dev
    MOV R2, R0
    LDI 2
    ST R0, R2, 0
    LDI sh_run_try
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


; ---------------------------------------------------------------------
; System / argument / name helpers
; ---------------------------------------------------------------------
sh_bdos:
    SUB SP, 1
    ST LR, SP, 0
    LDI 0x0010
    SPSW R0
    NOP
    MVS R10, CS
    LDI sh_bdos_ret
    MOV R11, R0
    LDI 0x4000
    MOV R2, R0
    LSI R3, 0
    MOV R0, R7
    JML R2
    NOP
sh_bdos_ret:
    MOV R3, R0
    MOV R4, R1
    LDI 0x6008
    MOV R0, R0 << 1
    SPSW R0
    NOP
    MOV R0, R3
    MOV R1, R4
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_fat_use:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_ftmp
    MOV R2, R0
    ST R1, R2, 0
    LSI R4, 0
    LDI 41
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_ftmp
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ sh_fat_mount
    NOP
    LDI sh_sd_inited
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_fat_mount
    NOP
    LSI R1, 0
    LSI R4, 0
    LDI 30
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R0, R0
    JNZ sh_fat_use_ret
    NOP
    LDI sh_sd_inited
    MOV R2, R0
    LDI 1
    ST R0, R2, 0
sh_fat_mount:
    LSI R1, -1
    LSI R4, 0
    LDI 33
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R0, R0
    JZ sh_fat_use_ret
    NOP
    LDI sh_sd_inited
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_fat_use_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_next_arg:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_arg_tmp
    MOV R2, R0
    ST R1, R2, 0
    LDI sh_next
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_arg_tmp
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_tok
    MOV R3, R0
    LSI R4, 0
sh_na_loop:
    LD R1, R3, 0
    ST R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_na_done
    NOP
    ADD R3, 1
    ADD R2, 1
    ADD R4, 1
    MOV R12, R0
    LDI sh_na_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_na_done:
    MOV R0, R4
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_dev_parse:
    LDI sh_zdf
    MOV R3, R0
    LSI R4, 1
    ST R4, R3, 0
    LDI 3
    MOV R3, R0
    CMP R2, R3
    JC sh_dp_default
    NOP
    LD R4, R1, 0
    LDI 'B'
    CMP R4, R0
    JNZ sh_dp_test_sd
    NOP
    LD R4, R1, 1
    LDI 'F'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LD R4, R1, 2
    LDI ':'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LSI R5, 0
    MOV R12, R0
    LDI sh_dp_match
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_dp_test_sd:
    LD R4, R1, 0
    LDI 'S'
    CMP R4, R0
    JNZ sh_dp_test_if
    NOP
    LD R4, R1, 1
    LDI 'D'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LD R4, R1, 2
    LDI ':'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LSI R5, 1
    MOV R12, R0
    LDI sh_dp_match
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_dp_test_if:
    LD R4, R1, 0
    LDI 'I'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LD R4, R1, 1
    LDI 'F'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LD R4, R1, 2
    LDI ':'
    CMP R4, R0
    JNZ sh_dp_default
    NOP
    LSI R5, 2
sh_dp_match:
    LDI sh_zdf
    MOV R3, R0
    LSI R4, 0
    ST R4, R3, 0
    ADD R1, 3
    SUB R2, 3
    MOV R0, R5
    JMP LR
    NOP
sh_dp_default:
    LDI 2
    JMP LR
    NOP

sh_parse_arg1:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_arg1
    MOV R1, R0
    LDI sh_a1len
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_dev_parse
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R0
    LDI sh_dev
    MOV R3, R0
    ST R4, R3, 0
    LDI sh_tptr
    MOV R3, R0
    ST R1, R3, 0
    LDI sh_tlen
    MOV R3, R0
    ST R2, R3, 0
    MOV R0, R4
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_parse_arg2:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_arg2
    MOV R1, R0
    LDI sh_a2len
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_dev_parse
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R0
    LDI sh_dev2
    MOV R3, R0
    ST R4, R3, 0
    LDI sh_tptr2
    MOV R3, R0
    ST R1, R3, 0
    LDI sh_tlen2
    MOV R3, R0
    ST R2, R3, 0
    MOV R0, R4
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_read_arg1:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_arg1
    MOV R1, R0
    LDI sh_next_arg
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_a1len
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_parse_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_read_arg2:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_arg2
    MOV R1, R0
    LDI sh_next_arg
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_a2len
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_parse_arg2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_copy_upper:
    MOV R4, R1
    MOV R5, R3
    LSI R6, 0
sh_cu_loop:
    LD R1, R4, 0
    LDI 0
    CMP R1, R0
    JZ sh_cu_done
    NOP
    LDI 'a'
    MOV R7, R0
    CMP R1, R7
    JC sh_cu_noup
    NOP
    LDI 'z'
    MOV R7, R0
    CMP R7, R1
    JC sh_cu_noup
    NOP
    LDI 0x20
    MOV R7, R0
    SUB R1, R7
sh_cu_noup:
    ST R1, R5, 0
    ADD R4, 1
    ADD R5, 1
    ADD R6, 1
    MOV R12, R0
    LDI sh_cu_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cu_done:
    LDI 0
    ST R0, R5, 0
    MOV R0, R6
    JMP LR
    NOP

sh_make_raw:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_tptr
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_name
    MOV R3, R0
    LDI sh_copy_upper
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_lower_name:
    LDI sh_name
    MOV R2, R0
sh_ln_loop:
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_ln_done
    NOP
    LDI 'A'
    MOV R3, R0
    CMP R1, R3
    JC sh_ln_next
    NOP
    LDI 'Z'
    MOV R3, R0
    CMP R3, R1
    JC sh_ln_next
    NOP
    LDI 0x20
    MOV R3, R0
    ADD R1, R3
    ST R1, R2, 0
sh_ln_next:
    ADD R2, 1
    LDI sh_ln_loop
    MOV PC, R0
    NOP
sh_ln_done:
    JMP LR
    NOP

sh_make_fth:
    LDI sh_tptr
    MOV R2, R0
    LD R4, R2, 0
    LDI sh_name
    MOV R5, R0
    LSI R2, 0
    LSI R3, 0
sh_mf_loop:
    LD R1, R4, 0
    LDI 0
    CMP R1, R0
    JZ sh_mf_end
    NOP
    LDI 'a'
    MOV R6, R0
    CMP R1, R6
    JC sh_mf_noup
    NOP
    LDI 'z'
    MOV R6, R0
    CMP R6, R1
    JC sh_mf_noup
    NOP
    LDI 0x20
    MOV R6, R0
    SUB R1, R6
sh_mf_noup:
    LDI '.'
    MOV R6, R0
    CMP R1, R6
    JNZ sh_mf_nodot
    NOP
    LSI R3, 1
sh_mf_nodot:
    ST R1, R5, 0
    ADD R5, 1
    ADD R4, 1
    ADD R2, 1
    MOV R12, R0
    LDI sh_mf_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_mf_end:
    LDI 0
    CMP R2, R0
    JZ sh_mf_zero
    NOP
    LDI 1
    MOV R6, R0
    CMP R3, R6
    JNZ sh_mf_append
    NOP
    MOV R12, R0
    LDI sh_mf_term
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_mf_append:
    LDI '.'
    MOV R1, R0
    ST R1, R5, 0
    ADD R5, 1
    LDI 'F'
    ST R0, R5, 0
    ADD R5, 1
    LDI 'T'
    ST R0, R5, 0
    ADD R5, 1
    LDI 'H'
    ST R0, R5, 0
    ADD R5, 1
    ADD R2, 4
sh_mf_term:
    LDI 0
    ST R0, R5, 0
    MOV R0, R2
    JMP LR
    NOP
sh_mf_zero:
    LDI 0
    ST R0, R5, 0
    MOV R0, R2
    JMP LR
    NOP

sh_make_exe:
    LDI sh_tptr
    MOV R2, R0
    LD R4, R2, 0
    LDI sh_name
    MOV R5, R0
    LSI R2, 0
    LSI R3, -1
sh_me_loop:
    LD R1, R4, 0
    LDI 0
    CMP R1, R0
    JZ sh_me_end
    NOP
    LDI 31
    MOV R6, R0
    CMP R6, R2
    JC sh_me_bad
    NOP
    LDI 'a'
    MOV R6, R0
    CMP R1, R6
    JC sh_me_up_done
    NOP
    LDI 'z'
    MOV R6, R0
    CMP R6, R1
    JC sh_me_up_done
    NOP
    LDI 0x20
    MOV R6, R0
    SUB R1, R6
sh_me_up_done:
    LDI '.'
    MOV R6, R0
    CMP R1, R6
    JNZ sh_me_alnum
    NOP
    LSI R6, -1
    CMP R3, R6
    JNZ sh_me_bad
    NOP
    MOV R3, R2
    ST R1, R5, 0
    ADD R5, 1
    ADD R4, 1
    ADD R2, 1
    MOV R12, R0
    LDI sh_me_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_me_alnum:
    LDI '0'
    MOV R6, R0
    CMP R1, R6
    JC sh_me_alpha
    NOP
    LDI '9'
    MOV R6, R0
    CMP R1, R6
    JC sh_me_ok_char
    NOP
    JZ sh_me_ok_char
    NOP
    MOV R12, R0
    LDI sh_me_alpha
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_me_alpha:
    LDI 'A'
    MOV R6, R0
    CMP R1, R6
    JC sh_me_bad
    NOP
    LDI 'Z'
    MOV R6, R0
    CMP R1, R6
    JC sh_me_ok_char
    NOP
    JZ sh_me_ok_char
    NOP
    MOV R12, R0
    LDI sh_me_bad
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_me_ok_char:
    ST R1, R5, 0
    ADD R5, 1
    ADD R4, 1
    ADD R2, 1
    MOV R12, R0
    LDI sh_me_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_me_end:
    LSI R6, -1
    CMP R3, R6
    JNZ sh_me_check_dot
    NOP
    LDI 1
    MOV R6, R0
    CMP R2, R6
    JC sh_me_bad
    NOP
    LDI 8
    MOV R6, R0
    CMP R6, R2
    JC sh_me_bad
    NOP
    LDI '.'
    MOV R1, R0
    ST R1, R5, 0
    ADD R5, 1
    LDI 'E'
    ST R0, R5, 0
    ADD R5, 1
    LDI 'X'
    ST R0, R5, 0
    ADD R5, 1
    LDI 'E'
    ST R0, R5, 0
    ADD R5, 1
    ADD R2, 4
    MOV R12, R0
    LDI sh_me_finish_ok
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_me_check_dot:
    LDI 1
    MOV R6, R0
    CMP R3, R6
    JC sh_me_bad
    NOP
    LDI 8
    MOV R6, R0
    CMP R6, R3
    JC sh_me_bad
    NOP
    MOV R6, R2
    SUB R6, R3
    LDI 1
    MOV R1, R0
    SUB R6, R1
    LDI 3
    MOV R1, R0
    CMP R6, R1
    JNZ sh_me_bad
    NOP
    LDI 12
    MOV R6, R0
    CMP R6, R2
    JC sh_me_bad
    NOP
    LDI sh_name
    MOV R5, R0
    ADD R5, R3
    ADD R5, 1
    LD R1, R5, 0
    LDI 'E'
    CMP R1, R0
    JNZ sh_me_bad
    NOP
    LD R1, R5, 1
    LDI 'X'
    CMP R1, R0
    JNZ sh_me_bad
    NOP
    LD R1, R5, 2
    LDI 'E'
    CMP R1, R0
    JNZ sh_me_bad
    NOP
    LDI sh_name
    MOV R5, R0
    ADD R5, R2
sh_me_finish_ok:
    LDI 0
    ST R0, R5, 0
    LDI 1
    JMP LR
    NOP
sh_me_bad:
    LDI sh_name
    MOV R5, R0
    LDI 0
    ST R0, R5, 0
    LDI 0
    JMP LR
    NOP

; Print a 32-bit unsigned value, right aligned in an 8 column field.
; R1 = low word, R2 = high word.
sh_print_u32_field:
    MOV R6, R1
    MOV R7, R2
    LDI sh_digbuf
    MOV R4, R0
    LSI R5, 7
sh_u32_loop:
    LSI R2, 0
    MOV R3, R7
    LDI 10
    MOV R1, R0
    DIV32 R2, R1
    MOV R7, R2
    MOV R2, R3
    MOV R3, R6
    LDI 10
    MOV R1, R0
    DIV32 R2, R1
    MOV R6, R2
    MOV R1, R3
    LDI '0'
    MOV R3, R0
    ADD R1, R3
    MOV R2, R4
    ADD R2, R5
    ST R1, R2, 0
    SUB R5, 1
    MOV R0, R6
    OR R0, R7
    AND R0, R0
    JNZ sh_u32_loop
    NOP
    ; leading spaces = R5+1, digits start at R5+1
    MOV R3, R5
    ADD R3, 1
    MOV R2, R3
sh_u32_sp:
    LDI 0
    CMP R2, R0
    JZ sh_u32_dig
    NOP
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    SUB R2, 1
    MOV R12, R0
    LDI sh_u32_sp
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_u32_dig:
    LDI 8
    MOV R1, R0
    CMP R3, R1
    JZ sh_u32_done
    NOP
    LDI sh_digbuf
    MOV R4, R0
    ADD R4, R3
    LD R1, R4, 0
    LDI 2
    SWI
    ADD R3, 1
    MOV R12, R0
    LDI sh_u32_dig
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_u32_done:
    JMP LR
    NOP


; ---------------------------------------------------------------------
; Directory pattern matching and FAT listing
; ---------------------------------------------------------------------
sh_pat_parse:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_patptr
    MOV R3, R0
    ST R1, R3, 0
    LDI sh_patlen
    MOV R3, R0
    ST R2, R3, 0
    LDI sh_patmode
    MOV R3, R0
    LSI R4, 0
    ST R4, R3, 0
    LDI 0
    CMP R2, R0
    JNZ sh_pp_nonempty
    NOP
    LDI sh_patmode
    MOV R3, R0
    LSI R4, 1
    ST R4, R3, 0
    LSI R0, 0
    MOV R12, R0
    LDI sh_pp_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pp_nonempty:
    LD R4, R1, 0
    LDI '*'
    MOV R5, R0
    CMP R4, R5
    JNZ sh_pp_trail
    NOP
    LDI 1
    MOV R5, R0
    CMP R2, R5
    JNZ sh_pp_lead_more
    NOP
    LDI sh_patlen
    MOV R3, R0
    LSI R4, 0
    ST R4, R3, 0
    LDI sh_patmode
    MOV R3, R0
    LSI R4, 1
    ST R4, R3, 0
    LSI R0, 0
    MOV R12, R0
    LDI sh_pp_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pp_lead_more:
    LD R4, R1, 1
    LDI '*'
    MOV R5, R0
    CMP R4, R5
    JZ sh_pp_bad
    NOP
    LDI '0'
    MOV R5, R0
    CMP R4, R5
    JC sh_pp_lead_alpha
    NOP
    LDI '9'
    MOV R5, R0
    CMP R4, R5
    JN sh_pp_bad
    NOP
    JZ sh_pp_bad
    NOP
sh_pp_lead_alpha:
    LDI 'A'
    MOV R5, R0
    CMP R4, R5
    JC sh_pp_lead_ok
    NOP
    LDI 'Z'
    MOV R5, R0
    CMP R4, R5
    JN sh_pp_bad
    NOP
    JZ sh_pp_bad
    NOP
sh_pp_lead_ok:
    LDI sh_patptr
    MOV R3, R0
    LD R4, R3, 0
    ADD R4, 2
    ST R4, R3, 0
    LDI sh_patlen
    MOV R3, R0
    SUB R2, 2
    ST R2, R3, 0
    LDI sh_patmode
    MOV R3, R0
    LSI R4, 2
    ST R4, R3, 0
    MOV R12, R0
    LDI sh_pp_stars
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pp_trail:
    MOV R5, R1
    ADD R5, R2
    SUB R5, 1
    LD R4, R5, 0
    LDI '*'
    MOV R5, R0
    CMP R4, R5
    JNZ sh_pp_exact
    NOP
    LDI sh_patlen
    MOV R3, R0
    SUB R2, 1
    ST R2, R3, 0
    LDI sh_patmode
    MOV R3, R0
    LSI R4, 1
    ST R4, R3, 0
    MOV R12, R0
    LDI sh_pp_stars
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pp_exact:
sh_pp_stars:
    LDI sh_patptr
    MOV R3, R0
    LD R4, R3, 0
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    LSI R5, 0
sh_pp_star_loop:
    LDI 0
    MOV R2, R0
    CMP R5, R3
    JNC sh_pp_star_done
    NOP
    MOV R2, R4
    ADD R2, R5
    LD R2, R2, 0
    LDI '*'
    MOV R6, R0
    CMP R2, R6
    JZ sh_pp_bad
    NOP
    ADD R5, 1
    MOV R12, R0
    LDI sh_pp_star_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pp_star_done:
    LSI R0, 0
sh_pp_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP
sh_pp_bad:
    LSI R0, -1
    MOV R12, R0
    LDI sh_pp_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fat_prep:
    LDI sh_findout
    MOV R4, R0
    LSI R2, 0
sh_fp_base:
    LDI 8
    MOV R3, R0
    CMP R2, R3
    JZ sh_fp_base_done
    NOP
    MOV R3, R4
    ADD R3, R2
    LD R1, R3, 0
    LDI ' '
    MOV R3, R0
    CMP R1, R3
    JZ sh_fp_base_done
    NOP
    ADD R2, 1
    MOV R12, R0
    LDI sh_fp_base
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fp_base_done:
    LSI R6, 0
    LSI R1, 0
sh_fp_copy_base:
    LDI 0
    CMP R1, R2
    JZ sh_fp_copy_base_done
    NOP
    MOV R3, R4
    ADD R3, R1
    LD R3, R3, 0
    LDI sh_dname
    MOV R7, R0
    ADD R7, R6
    ST R3, R7, 0
    ADD R6, 1
    ADD R1, 1
    MOV R12, R0
    LDI sh_fp_copy_base
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fp_copy_base_done:
    LSI R2, 0
sh_fp_ext:
    LDI 3
    MOV R3, R0
    CMP R2, R3
    JZ sh_fp_ext_done
    NOP
    MOV R3, R4
    ADD R3, 8
    ADD R3, R2
    LD R1, R3, 0
    LDI ' '
    MOV R3, R0
    CMP R1, R3
    JZ sh_fp_ext_done
    NOP
    ADD R2, 1
    MOV R12, R0
    LDI sh_fp_ext
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fp_ext_done:
    LDI 0
    CMP R2, R0
    JZ sh_fp_finish
    NOP
    LDI '.'
    MOV R1, R0
    LDI sh_dname
    MOV R7, R0
    ADD R7, R6
    ST R1, R7, 0
    ADD R6, 1
    LSI R1, 0
sh_fp_copy_ext:
    LDI 0
    CMP R1, R2
    JZ sh_fp_finish
    NOP
    MOV R3, R4
    ADD R3, 8
    ADD R3, R1
    LD R3, R3, 0
    LDI sh_dname
    MOV R7, R0
    ADD R7, R6
    ST R3, R7, 0
    ADD R6, 1
    ADD R1, 1
    MOV R12, R0
    LDI sh_fp_copy_ext
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fp_finish:
    LDI sh_dname
    MOV R7, R0
    ADD R7, R6
    LDI 0
    ST R0, R7, 0
    LDI sh_dnl
    MOV R7, R0
    ST R6, R7, 0
    JMP LR
    NOP

sh_fat_skip:
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 11
    LDI 0x06
    MOV R3, R0
    AND R1, R3
    JNZ sh_fs_yes
    NOP
    LD R1, R2, 0
    LDI 0x5F
    MOV R3, R0
    CMP R1, R3
    JNZ sh_fs_no
    NOP
    LSI R3, 0
sh_fs_scan:
    LDI 11
    MOV R4, R0
    CMP R3, R4
    JZ sh_fs_no
    NOP
    MOV R4, R2
    ADD R4, R3
    LD R1, R4, 0
    LDI 0x7E
    MOV R4, R0
    CMP R1, R4
    JZ sh_fs_yes
    NOP
    ADD R3, 1
    MOV R12, R0
    LDI sh_fs_scan
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fs_yes:
    LDI 1
    JMP LR
    NOP
sh_fs_no:
    LDI 0
    JMP LR
    NOP

sh_fat_match:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_fat_prep
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_patmode
    MOV R2, R0
    LD R2, R2, 0
    LDI 0
    CMP R2, R0
    JZ sh_fm_exact
    NOP
    LDI 1
    MOV R3, R0
    CMP R2, R3
    JZ sh_fm_prefix
    NOP
    LDI sh_findout
    MOV R4, R0
    LSI R5, 0
sh_fm_extlen:
    LDI 3
    MOV R3, R0
    CMP R5, R3
    JZ sh_fm_ext_cmp
    NOP
    MOV R3, R4
    ADD R3, 8
    ADD R3, R5
    LD R1, R3, 0
    LDI ' '
    MOV R3, R0
    CMP R1, R3
    JZ sh_fm_ext_cmp
    NOP
    ADD R5, 1
    MOV R12, R0
    LDI sh_fm_extlen
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fm_ext_cmp:
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    CMP R5, R3
    JNZ sh_fm_no
    NOP
    LDI sh_patptr
    MOV R4, R0
    LD R4, R4, 0
    LSI R5, 0
sh_fm_ext_loop:
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    CMP R5, R3
    JZ sh_fm_yes
    NOP
    MOV R3, R4
    ADD R3, R5
    LD R1, R3, 0
    LDI sh_findout
    MOV R3, R0
    ADD R3, 8
    ADD R3, R5
    LD R2, R3, 0
    CMP R1, R2
    JNZ sh_fm_no
    NOP
    ADD R5, 1
    MOV R12, R0
    LDI sh_fm_ext_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fm_exact:
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    LDI sh_dnl
    MOV R2, R0
    LD R2, R2, 0
    CMP R2, R3
    JNZ sh_fm_no
    NOP
    MOV R12, R0
    LDI sh_fm_prefix_common
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fm_prefix:
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    LDI sh_dnl
    MOV R2, R0
    LD R2, R2, 0
    CMP R2, R3
    JC sh_fm_no
    NOP
sh_fm_prefix_common:
    LDI sh_patptr
    MOV R4, R0
    LD R4, R4, 0
    LDI sh_dname
    MOV R5, R0
    LSI R2, 0
sh_fm_pfx_loop:
    LDI sh_patlen
    MOV R3, R0
    LD R3, R3, 0
    CMP R2, R3
    JZ sh_fm_yes
    NOP
    MOV R3, R4
    ADD R3, R2
    LD R1, R3, 0
    MOV R3, R5
    ADD R3, R2
    LD R3, R3, 0
    CMP R1, R3
    JNZ sh_fm_no
    NOP
    ADD R2, 1
    MOV R12, R0
    LDI sh_fm_pfx_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fm_yes:
    LDI 1
    MOV R12, R0
    LDI sh_fm_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fm_no:
    LDI 0
sh_fm_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_fat_cell:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_dname
    MOV R2, R0
    LDI sh_dnl
    MOV R3, R0
    LD R3, R3, 0
sh_fc_name:
    LDI 0
    CMP R3, R0
    JZ sh_fc_pad
    NOP
    LD R1, R2, 0
    LDI 2
    SWI
    ADD R2, 1
    SUB R3, 1
    MOV R12, R0
    LDI sh_fc_name
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fc_pad:
    LDI 12
    MOV R2, R0
    LDI sh_dnl
    MOV R5, R0
    LD R3, R5, 0
    MOV R1, R3
    SUB R2, R1
    LDI 0
    CMP R2, R0
    JN sh_fc_pad_done
    NOP
    JZ sh_fc_pad_done
    NOP
sh_fc_pad_loop:
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    SUB R2, 1
    LDI 0
    CMP R2, R0
    JNZ sh_fc_pad_loop
    NOP
sh_fc_pad_done:
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 14
    LD R2, R2, 15
    LDI sh_print_u32_field
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R3, 5
sh_fc_tail:
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    SUB R3, 1
    LDI 0
    CMP R3, R0
    JNZ sh_fc_tail
    NOP
    LDI sh_col
    MOV R2, R0
    LD R1, R2, 0
    ADD R1, 1
    ST R1, R2, 0
    LDI 3
    MOV R3, R0
    CMP R1, R3
    JNZ sh_fc_done
    NOP
    LSI R3, 0
    ST R3, R2, 0
    LDI 13
    MOV R1, R0
    LDI 2
    SWI
    LDI 10
    MOV R1, R0
    LDI 2
    SWI
sh_fc_done:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_fat_dir:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_col
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_fd_loop:
    LDI sh_findreq
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_findout
    MOV R3, R0
    ST R3, R2, 1
    LDI sh_findreq
    MOV R1, R0
    LSI R4, 0
    LDI 39
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R0, R0
    JNZ sh_fd_done
    NOP
    LDI sh_fat_skip
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_fd_loop
    NOP
    LDI sh_fat_match
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_fd_loop
    NOP
    LDI sh_fat_cell
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_fd_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_fd_done:
    LDI sh_col
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_fd_ret
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_fd_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; Read BF slice R1 into sh_buf. Returns R0 = 0.
sh_bf_read_slice:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_buf
    MOV R4, R0
    LDI 11
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


; ---------------------------------------------------------------------
; BF directory helpers
; ---------------------------------------------------------------------
sh_bf_getc:
    LDI sh_bf_off
    MOV R3, R0
    LD R3, R3, 0
    ADD R3, 2
    MOV R4, R2
    MOV R5, R4
    SR R5, 1
    ADD R3, R5
    LDI sh_buf
    MOV R5, R0
    ADD R5, R3
    LD R1, R5, 0
    LDI 1
    MOV R5, R0
    AND R4, R5
    JZ sh_bg_even
    NOP
    SR R1, 8
sh_bg_even:
    LDI 0xFF
    MOV R5, R0
    AND R1, R5
    MOV R0, R1
    JMP LR
    NOP

sh_bf_len:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_bf_j
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_bl_loop:
    LDI sh_bf_j
    MOV R2, R0
    LD R2, R2, 0
    LDI 12
    MOV R3, R0
    CMP R2, R3
    JZ sh_bl_done
    NOP
    LDI sh_bf_getc
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_bl_done
    NOP
    LDI sh_bf_j
    MOV R2, R0
    LD R1, R2, 0
    ADD R1, 1
    ST R1, R2, 0
    MOV R12, R0
    LDI sh_bl_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bl_done:
    LDI sh_bf_j
    MOV R2, R0
    LD R0, R2, 0
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_bf_match:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_bf_len
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_bf_lenv
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_patmode
    MOV R2, R0
    LD R2, R2, 0
    LDI 2
    MOV R3, R0
    CMP R2, R3
    JZ sh_bm_type
    NOP
    LDI sh_patlen
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_patmode
    MOV R3, R0
    LD R3, R3, 0
    LDI 0
    CMP R3, R0
    JNZ sh_bm_prefix
    NOP
    ; exact
    LDI sh_bf_lenv
    MOV R3, R0
    LD R3, R3, 0
    CMP R3, R2
    JNZ sh_bm_no
    NOP
    MOV R12, R0
    LDI sh_bm_cmp
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bm_prefix:
    LDI sh_bf_lenv
    MOV R3, R0
    LD R3, R3, 0
    CMP R3, R2
    JC sh_bm_no
    NOP
sh_bm_cmp:
    LDI sh_patptr
    MOV R3, R0
    LD R3, R3, 0
    LDI sh_bf_j
    MOV R4, R0
    LSI R5, 0
    ST R5, R4, 0
sh_bm_cmp_loop:
    LDI sh_bf_j
    MOV R4, R0
    LD R5, R4, 0
    LDI sh_patlen
    MOV R6, R0
    LD R6, R6, 0
    CMP R5, R6
    JZ sh_bm_yes
    NOP
    MOV R2, R5
    LDI sh_bf_getc
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R2, R0
    LDI 'a'
    MOV R6, R0
    CMP R2, R6
    JC sh_bm_noup
    NOP
    LDI 'z'
    MOV R6, R0
    CMP R6, R2
    JC sh_bm_noup
    NOP
    LDI 0x20
    MOV R6, R0
    SUB R2, R6
sh_bm_noup:
    LDI sh_patptr
    MOV R3, R0
    LD R3, R3, 0
    LDI sh_bf_j
    MOV R4, R0
    LD R4, R4, 0
    MOV R5, R3
    ADD R5, R4
    LD R1, R5, 0
    CMP R1, R2
    JNZ sh_bm_no
    NOP
    LDI sh_bf_j
    MOV R4, R0
    LD R5, R4, 0
    ADD R5, 1
    ST R5, R4, 0
    MOV R12, R0
    LDI sh_bm_cmp_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bm_type:
    ; type = sh_buf[off] & 0xff; compare three chars with sh_type_codes
    LDI sh_patlen
    MOV R2, R0
    LD R2, R2, 0
    LDI 3
    MOV R3, R0
    CMP R2, R3
    JNZ sh_bm_no
    NOP
    LDI sh_bf_off
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_buf
    MOV R3, R0
    ADD R3, R2
    LD R4, R3, 0
    LDI 0xFF
    MOV R5, R0
    AND R4, R5
    LDI 15
    MOV R5, R0
    CMP R5, R4
    JC sh_bm_no
    NOP
    LDI sh_type_codes
    MOV R5, R0
    MOV R6, R4
    ADD R6, R4
    ADD R6, R4
    ADD R5, R6
    LD R1, R5, 0
    LDI sh_patptr
    MOV R2, R0
    LD R2, R2, 0
    ADD R2, 0
    LD R3, R2, 0
    CMP R1, R3
    JNZ sh_bm_no
    NOP
    LD R1, R5, 1
    LD R3, R2, 1
    CMP R1, R3
    JNZ sh_bm_no
    NOP
    LD R1, R5, 2
    LD R3, R2, 2
    CMP R1, R3
    JNZ sh_bm_no
    NOP
sh_bm_yes:
    LDI 1
    MOV R12, R0
    LDI sh_bm_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bm_no:
    LDI 0
sh_bm_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_print_u3:
    LDI sh_digbuf
    MOV R4, R0
    LSI R2, 0
    LDI 100
    MOV R5, R0
sh_pu3_h:
    MOV R3, R1
    SUB R3, R5
    LDI 0
    CMP R3, R0
    JN sh_pu3_hd
    NOP
    MOV R1, R3
    ADD R2, 1
    MOV R12, R0
    LDI sh_pu3_h
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pu3_hd:
    LDI '0'
    MOV R3, R0
    ADD R2, R3
    ST R2, R4, 0
    LSI R2, 0
    LDI 10
    MOV R5, R0
sh_pu3_t:
    MOV R3, R1
    SUB R3, R5
    LDI 0
    CMP R3, R0
    JN sh_pu3_td
    NOP
    MOV R1, R3
    ADD R2, 1
    MOV R12, R0
    LDI sh_pu3_t
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pu3_td:
    LDI '0'
    MOV R3, R0
    ADD R2, R3
    ST R2, R4, 1
    LDI '0'
    MOV R3, R0
    ADD R1, R3
    ST R1, R4, 2
    LSI R2, 0
    LSI R3, 0
sh_pu3_out:
    LDI 3
    CMP R2, R0
    JZ sh_pu3_done
    NOP
    LDI sh_digbuf
    MOV R4, R0
    ADD R4, R2
    LD R1, R4, 0
    LDI 0
    CMP R3, R0
    JNZ sh_pu3_pr
    NOP
    LDI 2
    CMP R2, R0
    JZ sh_pu3_pr
    NOP
    LDI '0'
    CMP R1, R0
    JNZ sh_pu3_mark
    NOP
    LDI ' '
    MOV R1, R0
    MOV R12, R0
    LDI sh_pu3_pr
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pu3_mark:
    LSI R3, 1
sh_pu3_pr:
    LDI 2
    SWI
    ADD R2, 1
    MOV R12, R0
    LDI sh_pu3_out
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_pu3_done:
    JMP LR
    NOP

sh_bf_cell:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_bf_len
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_bf_lenv
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_bf_j
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_bc_name:
    LDI sh_bf_j
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_bf_lenv
    MOV R3, R0
    LD R3, R3, 0
    CMP R2, R3
    JZ sh_bc_slash
    NOP
    LDI sh_bf_getc
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R1, R0
    LDI 2
    SWI
    LDI sh_bf_j
    MOV R3, R0
    LD R2, R3, 0
    ADD R2, 1
    ST R2, R3, 0
    MOV R12, R0
    LDI sh_bc_name
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bc_slash:
    LDI '/'
    MOV R1, R0
    LDI 2
    SWI
    ; type code
    LDI sh_bf_off
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_buf
    MOV R3, R0
    ADD R3, R2
    LD R4, R3, 0
    LDI 0xFF
    MOV R5, R0
    AND R4, R5
    LDI 15
    MOV R5, R0
    CMP R5, R4
    JC sh_bc_type_bad
    NOP
    LDI sh_type_codes
    MOV R5, R0
    MOV R6, R4
    ADD R6, R4
    ADD R6, R4
    ADD R5, R6
    LSI R2, 0
sh_bc_type_loop:
    LDI 3
    MOV R3, R0
    CMP R2, R3
    JZ sh_bc_type_done
    NOP
    MOV R3, R5
    ADD R3, R2
    LD R1, R3, 0
    LDI 2
    SWI
    ADD R2, 1
    MOV R12, R0
    LDI sh_bc_type_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bc_type_bad:
    LDI '?'
    MOV R1, R0
    LDI 2
    SWI
    LDI '?'
    MOV R1, R0
    LDI 2
    SWI
    LDI '?'
    MOV R1, R0
    LDI 2
    SWI
sh_bc_type_done:
    ; pad to 18 chars: pad = 18 - (name_len+4)
    LDI sh_bf_lenv
    MOV R2, R0
    LD R2, R2, 0
    ADD R2, 4
    LDI 18
    MOV R3, R0
    SUB R3, R2
    LDI 0
    CMP R3, R0
    JN sh_bc_pad_done
    NOP
    JZ sh_bc_pad_done
    NOP
sh_bc_pad_loop:
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    SUB R3, 1
    LDI 0
    CMP R3, R0
    JNZ sh_bc_pad_loop
    NOP
sh_bc_pad_done:
    ; first slice at entry+1
    LDI sh_bf_off
    MOV R2, R0
    LD R2, R2, 0
    ADD R2, 1
    LDI sh_buf
    MOV R3, R0
    ADD R3, R2
    LD R1, R3, 0
    LDI sh_print_u3
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R3, 5
sh_bc_tail:
    LDI ' '
    MOV R1, R0
    LDI 2
    SWI
    SUB R3, 1
    LDI 0
    CMP R3, R0
    JNZ sh_bc_tail
    NOP
    LDI sh_col
    MOV R2, R0
    LD R1, R2, 0
    ADD R1, 1
    ST R1, R2, 0
    LDI 3
    MOV R3, R0
    CMP R1, R3
    JNZ sh_bc_done
    NOP
    LSI R3, 0
    ST R3, R2, 0
    LDI 13
    MOV R1, R0
    LDI 2
    SWI
    LDI 10
    MOV R1, R0
    LDI 2
    SWI
sh_bc_done:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_bf_dir:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R1, 0
    LDI sh_bf_read_slice
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_col
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_bf_i
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_bd_loop:
    LDI sh_bf_i
    MOV R2, R0
    LD R1, R2, 0
    LDI 255
    MOV R3, R0
    CMP R1, R3
    JZ sh_bd_done
    NOP
    ; offset = 8 + i*8
    MOV R4, R1
    SL R4, 3
    ADD R4, 8
    LDI sh_bf_off
    MOV R2, R0
    ST R4, R2, 0
    ; type low byte = 0xff -> end
    LDI sh_buf
    MOV R2, R0
    ADD R2, R4
    LD R3, R2, 0
    LDI 0xFF
    MOV R5, R0
    AND R3, R5
    LDI 0xFF
    MOV R5, R0
    CMP R3, R5
    JZ sh_bd_done
    NOP
    ; first slice == 0xffff -> skip
    LD R3, R2, 1
    LSI R5, -1
    CMP R3, R5
    JZ sh_bd_next
    NOP
    LDI sh_bf_match
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_bd_next
    NOP
    LDI sh_bf_cell
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_bd_next:
    LDI sh_bf_i
    MOV R2, R0
    LD R1, R2, 0
    ADD R1, 1
    ST R1, R2, 0
    MOV R12, R0
    LDI sh_bd_loop
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_bd_done:
    LDI sh_col
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JZ sh_bd_ret
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_bd_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


; ---------------------------------------------------------------------
; sh_cmd_menu - thin TP3-style workbench around TED.EXE.
; Keeps a work/main name and the volume, draws the single-letter command
; screen, and returns to the menu after Ted or a shell command finishes.
; ---------------------------------------------------------------------
sh_cmd_menu:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_menu_init
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mnu_redraw:
    LDI sh_menu_draw
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mnu_loop:
    LDI sh_menu_key
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    AND R3, R3
    JZ sh_mnu_loop
    NOP
    ; uppercase a-z
    LDI 'a'
    MOV R4, R0
    CMP R3, R4
    JC sh_mnu_disp
    NOP
    LDI 'z'
    MOV R4, R0
    CMP R4, R3
    JC sh_mnu_disp
    NOP
    LDI 0x20
    MOV R4, R0
    SUB R3, R4
sh_mnu_disp:
    LDI 'E'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_ne
    NOP
    LDI sh_mnu_edit
    MOV PC, R0
    NOP
sh_mnu_ne:
    LDI 'W'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nw
    NOP
    LDI sh_mnu_work
    MOV PC, R0
    NOP
sh_mnu_nw:
    LDI 'M'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nm
    NOP
    LDI sh_mnu_main
    MOV PC, R0
    NOP
sh_mnu_nm:
    LDI 'D'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nd
    NOP
    LDI sh_mnu_dir
    MOV PC, R0
    NOP
sh_mnu_nd:
    LDI 'L'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nl
    NOP
    LDI sh_mnu_list
    MOV PC, R0
    NOP
sh_mnu_nl:
    LDI 'R'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nr
    NOP
    LDI sh_mnu_run
    MOV PC, R0
    NOP
sh_mnu_nr:
    LDI 'C'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_nc
    NOP
    LDI sh_mnu_compile
    MOV PC, R0
    NOP
sh_mnu_nc:
    LDI 'O'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_no
    NOP
    LDI sh_mnu_opts
    MOV PC, R0
    NOP
sh_mnu_no:
    LDI 'S'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_ns
    NOP
    LDI sh_mnu_save
    MOV PC, R0
    NOP
sh_mnu_ns:
    LDI 'Q'
    MOV R4, R0
    CMP R3, R4
    JNZ sh_mnu_loop
    NOP
    LDI sh_mnu_exit
    MOV PC, R0
    NOP

sh_mnu_work:
    LDI sh_menu_wprompt
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_readline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_work
    MOV R1, R0
    LDI sh_menu_norm
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_main:
    LDI sh_menu_mprompt
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_readline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_main
    MOV R1, R0
    LDI sh_menu_norm
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_derive_exe
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_edit:
    LDI sh_menu_prefix_ted
    MOV R1, R0
    LDI sh_menu_work
    MOV R2, R0
    LDI sh_menu_make_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_exec_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_list:
    LDI sh_menu_prefix_list
    MOV R1, R0
    LDI sh_menu_main
    MOV R2, R0
    LDI sh_menu_make_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_exec_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_run:
    LDI sh_menu_prefix_run
    MOV R1, R0
    LDI sh_menu_exe
    MOV R2, R0
    LDI sh_menu_make_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_exec_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_dir:
    LDI sh_menu_vol
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_mnu_dir_sd
    NOP
    LDI sh_menu_if_s
    MOV R2, R0
    LDI sh_mnu_dir_make
    MOV PC, R0
    NOP
sh_mnu_dir_sd:
    LDI sh_menu_sd_s
    MOV R2, R0
sh_mnu_dir_make:
    LDI sh_menu_prefix_dir
    MOV R1, R0
    LDI sh_menu_make_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_exec_line
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_opts:
    LDI sh_menu_vol
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_mnu_opts_if
    NOP
    LSI R3, 1
    ST R3, R2, 0
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP
sh_mnu_opts_if:
    LDI 2
    MOV R3, R0
    ST R3, R2, 0
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_save:
    LDI sh_menu_saved
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_vol
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_mnu_save_sd
    NOP
    LDI sh_menu_vol_if
    MOV R1, R0
    LDI sh_mnu_save_put
    MOV PC, R0
    NOP
sh_mnu_save_sd:
    LDI sh_menu_vol_sd
    MOV R1, R0
sh_mnu_save_put:
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_mnu_redraw
    MOV PC, R0
    NOP

sh_mnu_compile:
    LDI sh_menu_c1
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_main
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_c2
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_main
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_c3
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mnu_exit:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; sh_menu_init: install the default names once.
sh_menu_init:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_menu_work
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_mi_main
    NOP
    LDI sh_menu_work_def
    MOV R1, R0
    LDI sh_menu_work
    MOV R2, R0
    LDI sh_menu_copyz
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mi_main:
    LDI sh_menu_main
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_mi_exe
    NOP
    LDI sh_menu_main_def
    MOV R1, R0
    LDI sh_menu_main
    MOV R2, R0
    LDI sh_menu_copyz
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mi_exe:
    LDI sh_menu_exe
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_mi_done
    NOP
    LDI sh_menu_exe_def
    MOV R1, R0
    LDI sh_menu_exe
    MOV R2, R0
    LDI sh_menu_copyz
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mi_done:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; sh_menu_copyz: R1 = source NUL string, R2 = destination.
sh_menu_copyz:
sh_mcz_loop:
    LD R3, R1, 0
    LDI 0
    CMP R3, R0
    JZ sh_mcz_done
    NOP
    ST R3, R2, 0
    ADD R1, 1
    ADD R2, 1
    LDI sh_mcz_loop
    MOV PC, R0
    NOP
sh_mcz_done:
    LDI 0
    ST R0, R2, 0
    JMP LR
    NOP

; sh_menu_make_line: R1 = prefix, R2 = name -> sh_line.
sh_menu_make_line:
    LDI sh_line
    MOV R3, R0
sh_mml_pre:
    LD R5, R1, 0
    LDI 0
    CMP R5, R0
    JZ sh_mml_name
    NOP
    ST R5, R3, 0
    ADD R1, 1
    ADD R3, 1
    LDI sh_mml_pre
    MOV PC, R0
    NOP
sh_mml_name:
    LD R5, R2, 0
    LDI 0
    CMP R5, R0
    JZ sh_mml_done
    NOP
    ST R5, R3, 0
    ADD R2, 1
    ADD R3, 1
    LDI sh_mml_name
    MOV PC, R0
    NOP
sh_mml_done:
    LDI 0
    ST R0, R3, 0
    JMP LR
    NOP

; sh_menu_exec_line: parse and run the command in sh_line.
sh_menu_exec_line:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_pos
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_next
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_toklen
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_mel_ret
    NOP
    LDI sh_dispatch
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_mel_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; sh_menu_norm: R1 = destination; normalize sh_line to [VOL:]NAME.MOD.
sh_menu_norm:
    LDI sh_line
    MOV R2, R0
    LD R5, R2, 0
    LDI 0
    CMP R5, R0
    JZ sh_mn_ret
    NOP
    MOV R3, R1
    LSI R6, 0                ; output count
    LSI R7, 0                ; dot seen
    MOV R4, R2
    LSI R8, 0                ; colon seen
sh_mn_scan:
    LD R5, R4, 0
    LDI 0
    CMP R5, R0
    JZ sh_mn_scan_done
    NOP
    LDI ':'
    MOV R9, R0
    CMP R5, R9
    JNZ sh_mn_scan_next
    NOP
    LSI R8, 1
sh_mn_scan_next:
    ADD R4, 1
    LDI sh_mn_scan
    MOV PC, R0
    NOP
sh_mn_scan_done:
    AND R8, R8
    JNZ sh_mn_copy_init
    NOP
    LDI sh_menu_vol
    MOV R4, R0
    LD R5, R4, 0
    LDI 2
    MOV R9, R0
    CMP R5, R9
    JZ sh_mn_pre_if
    NOP
    LDI 'S'
    ST R0, R3, 0
    LDI 'D'
    ST R0, R3, 1
    LDI ':'
    ST R0, R3, 2
    LDI sh_mn_prefix_done
    MOV PC, R0
    NOP
sh_mn_pre_if:
    LDI 'I'
    ST R0, R3, 0
    LDI 'F'
    ST R0, R3, 1
    LDI ':'
    ST R0, R3, 2
sh_mn_prefix_done:
    ADD R3, 3
    LSI R6, 3
sh_mn_copy_init:
    MOV R4, R2
sh_mn_copy:
    LD R5, R4, 0
    LDI 0
    CMP R5, R0
    JZ sh_mn_aftercopy
    NOP
    LDI 19
    MOV R9, R0
    CMP R6, R9
    JZ sh_mn_aftercopy
    NOP
    LDI 'a'
    MOV R9, R0
    CMP R5, R9
    JC sh_mn_up_done
    NOP
    LDI 'z'
    MOV R9, R0
    CMP R9, R5
    JC sh_mn_up_done
    NOP
    LDI 0x20
    MOV R9, R0
    SUB R5, R9
sh_mn_up_done:
    LDI '.'
    MOV R9, R0
    CMP R5, R9
    JNZ sh_mn_store
    NOP
    LSI R7, 1
sh_mn_store:
    ST R5, R3, 0
    ADD R4, 1
    ADD R3, 1
    ADD R6, 1
    LDI sh_mn_copy
    MOV PC, R0
    NOP
sh_mn_aftercopy:
    AND R7, R7
    JNZ sh_mn_term
    NOP
    LDI 15
    MOV R9, R0
    CMP R6, R9
    JC sh_mn_append
    NOP
    JNZ sh_mn_term
    NOP
sh_mn_append:
    LDI '.'
    ST R0, R3, 0
    LDI 'M'
    ST R0, R3, 1
    LDI 'O'
    ST R0, R3, 2
    LDI 'D'
    ST R0, R3, 3
    ADD R3, 4
sh_mn_term:
    LDI 0
    ST R0, R3, 0
sh_mn_ret:
    JMP LR
    NOP

; sh_menu_derive_exe: main name -> default EXE name (base <= 7 chars + 2).
sh_menu_derive_exe:
    LDI sh_menu_main
    MOV R1, R0
    MOV R2, R1
    MOV R3, R1
sh_mde_scan:
    LD R5, R3, 0
    LDI 0
    CMP R5, R0
    JZ sh_mde_copy_init
    NOP
    LDI ':'
    MOV R4, R0
    CMP R5, R4
    JNZ sh_mde_scan_next
    NOP
    MOV R4, R3
    ADD R4, 1
    MOV R2, R4
sh_mde_scan_next:
    ADD R3, 1
    LDI sh_mde_scan
    MOV PC, R0
    NOP
sh_mde_copy_init:
    MOV R3, R2
    LDI sh_menu_exe
    MOV R2, R0
    LSI R6, 0
sh_mde_copy:
    LDI 7
    MOV R4, R0
    CMP R6, R4
    JZ sh_mde_suffix
    NOP
    LD R5, R3, 0
    LDI 0
    CMP R5, R0
    JZ sh_mde_suffix
    NOP
    LDI '.'
    MOV R4, R0
    CMP R5, R4
    JZ sh_mde_suffix
    NOP
    ST R5, R2, 0
    ADD R3, 1
    ADD R2, 1
    ADD R6, 1
    LDI sh_mde_copy
    MOV PC, R0
    NOP
sh_mde_suffix:
    LDI '2'
    ST R0, R2, 0
    ADD R2, 1
    LDI 0
    ST R0, R2, 0
    JMP LR
    NOP

; sh_menu_draw: clear the screen and print the TP3-style workbench.
sh_menu_draw:
    SUB SP, 1
    ST LR, SP, 0
    LDI 1
    SWI
    LDI sh_menu_title
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_lbl_work
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_work
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_lbl_main
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_main
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_lbl_vol
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_vol
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_md_vol_sd
    NOP
    LDI sh_menu_vol_if
    MOV R1, R0
    LDI sh_md_vol_put
    MOV PC, R0
    NOP
sh_md_vol_sd:
    LDI sh_menu_vol_sd
    MOV R1, R0
sh_md_vol_put:
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_help1
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_help2
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_menu_prompt_s
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; sh_menu_key: one key from PS/2 (SWI 4) or the UART, or 0 while idle.
sh_menu_key:
    LDI 4
    SWI
    SMV R0, AR0
    MOV R3, R0
    LSI R1, -1
    CMP R3, R1
    JZ sh_mk_uart
    NOP
    MOV R0, R3
    JMP LR
    NOP
sh_mk_uart:
    MVS R12, ES
    LDI 0x0FFF
    INV R0
    MVS ES, R0
    LDI 0x0040
    MOV R4, R0
    LDS R7, ES, R4
    LDI 1
    MOV R4, R0
    AND R7, R4
    JZ sh_mk_none
    NOP
    LDI 0x0042
    MOV R4, R0
    LDS R3, ES, R4
    LDI 0x00FF
    MOV R4, R0
    AND R3, R4
    LDI 0x0064
    MOV R4, R0
    LDS R7, ES, R4
    LDI 0x0040
    OR R7, R0
    STS R7, ES, R4
    MVS ES, R12
    MOV R0, R3
    JMP LR
    NOP
sh_mk_none:
    MVS ES, R12
    LDI 0
    JMP LR
    NOP

sh_msgln:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_dir:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_tptr
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_tlen
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_pat_parse
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cd_pat_ok
    NOP
    LDI sh_msg_dirbad
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_cd_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cd_pat_ok:
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ sh_cd_fat
    NOP
    LDI sh_bf_dir
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_cd_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cd_fat:
    ; map shell dev 1/2 -> bdos dev 0/1
    LDI 1
    MOV R3, R0
    CMP R1, R3
    JNZ sh_cd_bdos_if
    NOP
    LSI R1, 0
    MOV R12, R0
    LDI sh_cd_use
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cd_bdos_if:
    LSI R1, 1
sh_cd_use:
    LDI sh_fat_use
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cd_mounted
    NOP
    ; default IF (zdf=1, dev=2) falls back to BF directory
    LDI sh_zdf
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_cd_notready
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_cd_notready
    NOP
    LDI sh_bf_dir
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_cd_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cd_notready:
    LDI sh_msg_notready
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R12, R0
    LDI sh_cd_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cd_mounted:
    LDI sh_fat_dir
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_cd_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


sh_show_buf:
    MOV R3, R2
    MOV R2, R1
sh_sb_loop:
    LDI 0
    CMP R3, R0
    JZ sh_sb_done
    NOP
    LDI sh_buf
    MOV R4, R0
    ADD R4, R2
    LD R1, R4, 0
    LDI 10
    CMP R1, R0
    JZ sh_sb_nl
    NOP
    LDI 32
    MOV R4, R0
    CMP R1, R4
    JC sh_sb_next
    NOP
    LDI 127
    MOV R4, R0
    CMP R1, R4
    JC sh_sb_print
    NOP
    LDI sh_sb_next
    MOV PC, R0
    NOP
sh_sb_nl:
    LDI 13
    MOV R1, R0
    LDI 2
    SWI
    LDI 10
    MOV R1, R0
    LDI 2
    SWI
    LDI sh_sb_next
    MOV PC, R0
    NOP
sh_sb_print:
    LDI 2
    SWI
sh_sb_next:
    ADD R2, 1
    SUB R3, 1
    LDI sh_sb_loop
    MOV PC, R0
    NOP
sh_sb_done:
    JMP LR
    NOP

sh_cmd_list:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_cl_have_arg
    NOP
    LDI sh_msg_listmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cl_ret
    MOV PC, R0
    NOP
sh_cl_have_arg:
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ sh_cl_fatgo
    NOP
sh_cl_bf_try:
    LDI sh_make_raw
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_lower_name
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; BF lookup
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 2
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LSI R4, -1
    CMP R3, R4
    JNZ sh_cl_bf_found
    NOP
    LDI sh_msg_listnf
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cl_ret
    MOV PC, R0
    NOP
sh_cl_bf_found:
    MOV R1, R3
    LDI sh_bf_read_slice
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; find trimmed end (skip trailing LF cells)
    LDI 2048
    MOV R3, R0
sh_cl_trim:
    LDI 8
    MOV R4, R0
    CMP R3, R4
    JZ sh_cl_trim_done
    NOP
    LDI sh_buf
    MOV R4, R0
    ADD R4, R3
    SUB R4, 1
    LD R1, R4, 0
    LDI 10
    CMP R1, R0
    JNZ sh_cl_trim_done
    NOP
    SUB R3, 1
    LDI sh_cl_trim
    MOV PC, R0
    NOP
sh_cl_trim_done:
    LDI 8
    MOV R1, R0
    MOV R2, R3
    SUB R2, R1
    LDI sh_show_buf
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cl_ret
    MOV PC, R0
    NOP
sh_cl_fatgo:
    LDI sh_make_fth
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 1
    MOV R3, R0
    CMP R1, R3
    JNZ sh_cl_ifd
    NOP
    LSI R1, 0
    LDI sh_cl_mount
    MOV R12, R0
    LDI sh_cl_mount
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_cl_ifd:
    LSI R1, 1
sh_cl_mount:
    LDI sh_fat_use
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cl_fat
    NOP
    ; default IF mount failure falls back to the BF slice of the same name
    LDI sh_zdf
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_cl_notready
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_cl_notready
    NOP
    LDI sh_cl_bf_try
    MOV PC, R0
    NOP
sh_cl_notready:
    LDI sh_msg_notready
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cl_ret
    MOV PC, R0
    NOP
sh_cl_fat:
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 34
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI sh_handle
    MOV R2, R0
    ST R3, R2, 0
    LDI 0
    CMP R3, R0
    JN sh_cl_openfail
    NOP
sh_cl_read:
    LDI sh_handle
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_ioreq
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_buf
    MOV R3, R0
    ST R3, R2, 1
    LDI 512
    MOV R3, R0
    ST R3, R2, 2
    LDI sh_ioreq
    MOV R1, R0
    LSI R4, 0
    LDI 35
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI 0
    CMP R3, R0
    JN sh_cl_close
    NOP
    JZ sh_cl_close
    NOP
    LSI R1, 0
    MOV R2, R3
    LDI sh_show_buf
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cl_read
    MOV PC, R0
    NOP
sh_cl_close:
    LDI sh_handle
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_cl_ret
    MOV PC, R0
    NOP
sh_cl_openfail:
    LDI sh_msg_listopen
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_cl_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


sh_make_raw2:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_tptr2
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_name2
    MOV R3, R0
    LDI sh_copy_upper
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_mount_dev:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 1
    MOV R3, R0
    CMP R1, R3
    JNZ sh_md_if
    NOP
    LSI R1, 0
    LDI sh_md_use
    MOV PC, R0
    NOP
sh_md_if:
    LSI R1, 1
sh_md_use:
    LDI sh_fat_use
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_md_ok
    NOP
    LDI sh_msg_notready
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LSI R0, -1
    LDI sh_md_ret
    MOV R12, R0
    LDI sh_md_ret
    MOV R10, R0
    MOV R0, R12
    MOV PC, R10
    NOP
sh_md_ok:
    LSI R0, 0
sh_md_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_streq2:
    LD R3, R1, 0
    LD R4, R2, 0
    CMP R3, R4
    JNZ sh_s2_no
    NOP
    LDI 0
    CMP R3, R0
    JZ sh_s2_yes
    NOP
    ADD R1, 1
    ADD R2, 1
    LDI sh_streq2
    MOV PC, R0
    NOP
sh_s2_yes:
    LDI 1
    JMP LR
    NOP
sh_s2_no:
    LDI 0
    JMP LR
    NOP

sh_cmd_delete:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_del_have
    NOP
    LDI sh_msg_delmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_del_ret
    MOV PC, R0
    NOP
sh_del_have:
    LDI sh_make_raw
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ sh_del_fat
    NOP
    LDI sh_lower_name
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 28
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_del_ret
    MOV PC, R0
    NOP
sh_del_fat:
    LDI sh_mount_dev
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_del_ret
    NOP
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 38
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
sh_del_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_rename:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_ren_have1
    NOP
    LDI sh_msg_renmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_have1:
    LDI sh_make_raw
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_read_arg2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a2len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_ren_have2
    NOP
    LDI sh_msg_renmiss2
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_have2:
    LDI sh_make_raw2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_dev2
    MOV R2, R0
    LD R2, R2, 0
    CMP R1, R2
    JZ sh_ren_samevol
    NOP
    LDI sh_msg_renvol
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_samevol:
    LDI 0
    CMP R1, R0
    JNZ sh_ren_notbf
    NOP
    LDI sh_msg_renbf
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_notbf:
    LDI sh_name2
    MOV R1, R0
    LDI sh_name
    MOV R2, R0
    LDI sh_streq2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_ren_diffname
    NOP
    LDI sh_msg_rensame
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_diffname:
    LDI sh_mount_dev
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_ren_ret
    NOP
    LDI sh_name
    MOV R3, R0
    LDI sh_rnreq
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_name2
    MOV R3, R0
    ST R3, R2, 1
    LDI sh_rnreq
    MOV R1, R0
    LSI R4, 0
    LDI 9
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R4, R0
    AND R4, R4
    JZ sh_ren_ok
    NOP
    LDI 10
    MOV R3, R0
    CMP R4, R3
    JZ sh_ren_exists
    NOP
    LDI sh_msg_renfail
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_exists:
    LDI sh_msg_renexists
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ren_ret
    MOV PC, R0
    NOP
sh_ren_ok:
    LDI sh_msg_renamed
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_ren_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_copy:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_cp_have1
    NOP
    LDI sh_msg_cpmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_have1:
    LDI sh_make_raw
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_read_arg2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a2len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_cp_have2
    NOP
    LDI sh_msg_cpmiss2
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_have2:
    LDI sh_make_raw2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI sh_dev2
    MOV R2, R0
    LD R2, R2, 0
    MOV R3, R1
    OR R3, R2
    AND R3, R3
    JNZ sh_cp_notbb
    NOP
    LDI sh_msg_cpbf
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_notbb:
    MOV R3, R1
    AND R3, R3
    JZ sh_cp_bfmix
    NOP
    MOV R3, R2
    AND R3, R3
    JZ sh_cp_bfmix
    NOP
    CMP R1, R2
    JZ sh_cp_samevol
    NOP
    LDI sh_msg_cpvol
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_bfmix:
    LDI sh_msg_cpbf
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_samevol:
    LDI sh_name
    MOV R1, R0
    LDI sh_name2
    MOV R2, R0
    LDI sh_streq2
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cp_diffname
    NOP
    LDI sh_msg_cpsame
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_diffname:
    LDI sh_mount_dev
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cp_mounted
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_mounted:
    ; find source entry for attr
    LDI sh_name
    MOV R3, R0
    LDI sh_findout
    MOV R4, R0
    LDI sh_findreq
    MOV R2, R0
    ST R3, R2, 0
    ST R4, R2, 1
    LDI sh_findreq
    MOV R1, R0
    LSI R4, 0
    LDI 39
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R0, R0
    JZ sh_cp_found
    NOP
    LDI sh_msg_cpsrcnf
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_found:
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 11
    LDI sh_attr
    MOV R3, R0
    ST R1, R3, 0
    LDI 0x80
    MOV R3, R0
    AND R1, R3
    JZ sh_cp_attr_ok
    NOP
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 11
    LDI 0x40
    MOV R3, R0
    AND R1, R3
    JNZ sh_cp_attr_ok
    NOP
    LDI sh_msg_cpattr
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_attr_ok:
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 34
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI sh_hsrc
    MOV R2, R0
    ST R3, R2, 0
    LDI 0
    CMP R3, R0
    JN sh_cp_openfail
    NOP
    LDI sh_attr
    MOV R2, R0
    LD R4, R2, 0
    SL R4, 8
    LDI 1
    MOV R3, R0
    OR R4, R3
    LDI sh_name2
    MOV R1, R0
    LDI 34
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI sh_hdst
    MOV R2, R0
    ST R3, R2, 0
    LDI 0
    CMP R3, R0
    JN sh_cp_createfail
    NOP
sh_cp_loop:
    LDI sh_hsrc
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_ioreq
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_buf
    MOV R3, R0
    ST R3, R2, 1
    LDI 512
    MOV R3, R0
    ST R3, R2, 2
    LDI sh_ioreq
    MOV R1, R0
    LSI R4, 0
    LDI 35
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI 0
    CMP R3, R0
    JN sh_cp_readfail
    NOP
    JZ sh_cp_done
    NOP
    LDI sh_cnt
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_hdst
    MOV R2, R0
    LD R4, R2, 0
    LDI sh_ioreq
    MOV R2, R0
    ST R4, R2, 0
    LDI sh_buf
    MOV R4, R0
    ST R4, R2, 1
    ST R3, R2, 2
    LDI sh_ioreq
    MOV R1, R0
    LSI R4, 0
    LDI 36
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R4, R0
    LDI sh_cnt
    MOV R2, R0
    LD R3, R2, 0
    CMP R4, R3
    JNZ sh_cp_writefail
    NOP
    LDI sh_cp_loop
    MOV PC, R0
    NOP
sh_cp_done:
    LDI sh_hsrc
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_hdst
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_msg_copied
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_openfail:
    LDI sh_msg_cpopen
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_createfail:
    LDI sh_msg_cpcreate
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_hsrc
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_cp_ret
    MOV PC, R0
    NOP
sh_cp_readfail:
    LDI sh_msg_cpread
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cp_abort
    MOV PC, R0
    NOP
sh_cp_writefail:
    LDI sh_msg_cpwrite
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_cp_abort:
    LDI sh_hsrc
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_hdst
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_name2
    MOV R1, R0
    LSI R4, 0
    LDI 38
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
sh_cp_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP


sh_fnext_cell:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_fpos
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_flen
    MOV R4, R0
    LD R4, R4, 0
    CMP R3, R4
    JC sh_fnc_have
    NOP
    LDI sh_ioreq
    MOV R2, R0
    LDI sh_fh
    MOV R3, R0
    LD R3, R3, 0
    ST R3, R2, 0
    LDI sh_buf
    MOV R3, R0
    ST R3, R2, 1
    LDI 512
    MOV R3, R0
    ST R3, R2, 2
    LDI sh_ioreq
    MOV R1, R0
    LSI R4, 0
    LDI 35
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI 0
    CMP R3, R0
    JN sh_fnc_eof
    NOP
    JZ sh_fnc_eof
    NOP
    LDI sh_flen
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fpos
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_fnc_have:
    LDI sh_fpos
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_buf
    MOV R4, R0
    ADD R4, R3
    LD R1, R4, 0
    ADD R3, 1
    ST R3, R2, 0
    MOV R0, R1
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP
sh_fnc_eof:
    LSI R0, -1
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_fnext_word:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_fnext_cell
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LSI R4, -1
    CMP R3, R4
    JNZ sh_fw_lo_ok
    NOP
    LDI sh_rd_err
    MOV R2, R0
    LSI R3, 1
    ST R3, R2, 0
    LDI sh_fw_fail
    MOV PC, R0
    NOP
sh_fw_lo_ok:
    LDI sh_b0
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fnext_cell
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R0
    LSI R2, -1
    CMP R4, R2
    JNZ sh_fw_hi_ok
    NOP
    LDI sh_rd_err
    MOV R2, R0
    LSI R3, 1
    ST R3, R2, 0
    LDI sh_fw_fail
    MOV PC, R0
    NOP
sh_fw_hi_ok:
    SL R4, 8
    LDI sh_b0
    MOV R2, R0
    LD R3, R2, 0
    OR R3, R4
    MOV R0, R3
sh_fw_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP
sh_fw_fail:
    LSI R0, 0
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_rwsum:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R1, R0
    LDI sh_sum
    MOV R2, R0
    LD R3, R2, 0
    ADD R3, R1
    ST R3, R2, 0
    MOV R0, R1
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_load_exe:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 34
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LDI sh_fh
    MOV R2, R0
    ST R3, R2, 0
    LDI 0
    MOV R4, R0
    CMP R3, R4
    JNN sh_le_openok
    NOP
    LDI sh_le_fail
    MOV PC, R0
    NOP
sh_le_openok:
    LDI sh_fpos
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_flen
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_sum
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_xef
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_rd_err
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R0
    LDI 0x68B7
    MOV R3, R0
    SL R3, 1
    CMP R4, R3
    JNZ sh_le_fail
    NOP
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R0
    LDI 1
    MOV R3, R0
    CMP R4, R3
    JNZ sh_le_fail
    NOP
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xk
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xes
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xeo
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_fnext_word
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xnc
    MOV R2, R0
    ST R3, R2, 0
    MOV R4, R3
    AND R4, R4
    JZ sh_le_fail
    NOP
    LDI 32
    MOV R5, R0
    CMP R5, R4
    JC sh_le_fail
    NOP
    LDI sh_xi
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
sh_le_chunk:
    LDI sh_xi
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_xnc
    MOV R4, R0
    LD R4, R4, 0
    CMP R3, R4
    JZ sh_le_check
    NOP
    LDI sh_rwsum
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xg
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_rwsum
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xo
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_rwsum
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xn
    MOV R2, R0
    ST R3, R2, 0
    AND R3, R3
    JZ sh_le_fail
    NOP
    LDI sh_xg
    MOV R2, R0
    LD R3, R2, 0
    LDI 0x5000
    MOV R4, R0
    CMP R3, R4
    JC sh_le_fail
    NOP
    LDI 0x7800
    MOV R4, R0
    SL R4, 1
    CMP R4, R3
    JC sh_le_fail
    NOP
    JZ sh_le_fail
    NOP
    LDI sh_xo
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_xn
    MOV R4, R0
    LD R4, R4, 0
    MOV R5, R3
    ADD R5, R4
    CMP R5, R3
    JC sh_le_fail
    NOP
    LDI sh_xes
    MOV R2, R0
    LD R2, R2, 0
    LDI sh_xg
    MOV R4, R0
    LD R4, R4, 0
    CMP R4, R2
    JNZ sh_le_nocov
    NOP
    LDI sh_xeo
    MOV R2, R0
    LD R2, R2, 0
    CMP R2, R3
    JC sh_le_nocov
    NOP
    CMP R5, R2
    JZ sh_le_nocov
    NOP
    JC sh_le_nocov
    NOP
    LDI sh_xef
    MOV R2, R0
    LSI R3, 1
    ST R3, R2, 0
sh_le_nocov:
    LDI sh_xg
    MOV R2, R0
    LD R3, R2, 0
    MVS ES, R3
    LDI sh_xn
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_loopn
    MOV R2, R0
    ST R3, R2, 0
sh_le_word:
    LDI sh_loopn
    MOV R2, R0
    LD R3, R2, 0
    AND R3, R3
    JZ sh_le_chunk_next
    NOP
    SUB R3, 1
    ST R3, R2, 0
    LDI sh_rwsum
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R3, R0
    LDI sh_xo
    MOV R2, R0
    LD R4, R2, 0
    STS R3, ES, R4
    ADD R4, 1
    ST R4, R2, 0
    LDI sh_le_word
    MOV PC, R0
    NOP
sh_le_chunk_next:
    LDI sh_xi
    MOV R2, R0
    LD R3, R2, 0
    MOV R1, R3
    ADD R1, 1
    ST R1, R2, 0
    LDI sh_le_chunk
    MOV PC, R0
    NOP
sh_le_check:
    LDI 0x1000
    MVS ES, R0
    LDI sh_rd_err
    MOV R2, R0
    LD R3, R2, 0
    AND R3, R3
    JNZ sh_le_fail
    NOP
    LDI sh_xef
    MOV R2, R0
    LD R3, R2, 0
    AND R3, R3
    JZ sh_le_fail
    NOP
    LDI sh_sum
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_xk
    MOV R2, R0
    LD R4, R2, 0
    CMP R3, R4
    JNZ sh_le_fail
    NOP
    LDI sh_fh
    MOV R2, R0
    LD R1, R2, 0
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_xes
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_eseg
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_xeo
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_eoff
    MOV R2, R0
    ST R3, R2, 0
    LDI 1
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP
sh_le_fail:
    LDI 0x1000
    MVS ES, R0
    LDI sh_fh
    MOV R2, R0
    LD R1, R2, 0
    MOV R3, R1
    LDI 0
    CMP R3, R0
    JN sh_le_ret0
    NOP
    LSI R4, 0
    LDI 37
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
sh_le_ret0:
    LDI 0
sh_le_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_call_app:
    LDI sh_app_lr
    MOV R2, R0
    ST LR, R2, 0
    LDI sh_app_sp
    MOV R2, R0
    ST SP, R2, 0
    MVS R10, CS
    LDI sh_app_back
    MOV R11, R0
    LDI sh_attr
    MOV R2, R0
    LD R3, R2, 0
    LDI 0x40
    MOV R4, R0
    AND R3, R4
    JZ sh_ca_normal
    NOP
    LDI sh_eseg
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_eoff
    MOV R2, R0
    LD R4, R2, 0
    LDI 0x4000
    MOV R0, R0 << 1
    MVS DS, R0
    MVS SS, R0
    LDI 0x7800
    MOV R0, R0 << 1
    MOV SP, R0
    LDI sh_ca_fire
    MOV PC, R0
    NOP
sh_ca_normal:
    LDI sh_eseg
    MOV R2, R0
    LD R3, R2, 0
    LDI sh_eoff
    MOV R2, R0
    LD R4, R2, 0
    LDI 0x1000
    MVS DS, R0
    LDI 0x2000
    MVS SS, R0
    LDI 0x7800
    MOV R0, R0 << 1
    MOV SP, R0
sh_ca_fire:
    LDI 0x7800
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R9, 0
    LDI 0
    SPSW R0
    NOP
    MOV R1, R4
    MOV R0, R3
    JML R0
    NOP
sh_app_back:
    LDI 0x4800
    MOV R0, R0 << 1
    MVS DS, R0
    MVS SS, R0
    LDI 0x1000
    MVS ES, R0
    LDI 0x6008
    MOV R0, R0 << 1
    SPSW R0
    NOP
    LDI sh_app_sp
    MOV R2, R0
    LD SP, R2, 0
    LDI sh_app_lr
    MOV R2, R0
    LD LR, R2, 0
    JMP LR
    NOP

sh_cmd_run:
    SUB SP, 1
    ST LR, SP, 0
    ; Forth owns the active slots while FORTH.EXE is loaded; it may not
    ; launch another active-slot app from its shell-cmd bridge.
    LDI sh_in_cmd_entry
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_run_from_shell
    NOP
    LDI sh_msg_runforth
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_run_ret
    MOV PC, R0
    NOP
sh_run_from_shell:
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_run_have
    NOP
    LDI sh_msg_runmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_run_ret
    MOV PC, R0
    NOP
sh_run_have:
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ sh_run_fat
    NOP
    LDI sh_run_bf
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_run_ret
    MOV PC, R0
    NOP
sh_run_fat:
    LDI sh_run_try
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_run_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_run_bf:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_make_raw
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_lower_name
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_name
    MOV R1, R0
    LSI R4, 0
    LDI 2
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LSI R4, -1
    CMP R3, R4
    JNZ sh_rbf_found
    NOP
    LDI sh_msg_runbad
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rbf_ret
    MOV PC, R0
    NOP
sh_rbf_found:
    MOV R1, R3
    LSI R4, 0
    LDI 3
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    MOV R3, R0
    LSI R4, -1
    CMP R3, R4
    JNZ sh_rbf_ok
    NOP
    LDI sh_msg_runbad
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rbf_ret
    MOV PC, R0
    NOP
sh_rbf_ok:
    LDI sh_eseg
    MOV R2, R0
    ST R3, R2, 0
    LDI sh_eoff
    MOV R2, R0
    ST R1, R2, 0
    LDI sh_attr
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0
    LDI sh_call_app
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_sprites_off
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; A BF slice is a game/app: reset-gfx keeps the map, so clear it before
    ; returning to the shell/Forth prompt. The .EXE path below deliberately
    ; skips this to keep the program's own output visible.
    LDI 27
    SWI
sh_rbf_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_run_try:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_make_exe
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_rt_name_ok
    NOP
    LDI sh_msg_runbad
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rt_ret
    MOV PC, R0
    NOP
sh_rt_name_ok:
    LDI sh_mount_dev
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_rt_mounted
    NOP
    LDI sh_zdf
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_rt_ret
    NOP
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 2
    MOV R3, R0
    CMP R1, R3
    JNZ sh_rt_ret
    NOP
    LDI sh_run_bf
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rt_ret
    MOV PC, R0
    NOP
sh_rt_mounted:
    LDI sh_name
    MOV R3, R0
    LDI sh_findout
    MOV R4, R0
    LDI sh_findreq
    MOV R2, R0
    ST R3, R2, 0
    ST R4, R2, 1
    LDI sh_findreq
    MOV R1, R0
    LSI R4, 0
    LDI 39
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R0, R0
    JZ sh_rt_found
    NOP
    LDI sh_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_msg_nf2
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rt_ret
    MOV PC, R0
    NOP
sh_rt_found:
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 11
    LDI sh_attr
    MOV R3, R0
    ST R1, R3, 0
    LDI 0x80
    MOV R3, R0
    AND R1, R3
    JZ sh_rt_attr_ok
    NOP
    LDI sh_findout
    MOV R2, R0
    LD R1, R2, 11
    LDI 0x40
    MOV R3, R0
    AND R1, R3
    JNZ sh_rt_attr_ok
    NOP
    LDI sh_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_msg_invattr
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rt_ret
    MOV PC, R0
    NOP
sh_rt_attr_ok:
    LDI sh_load_exe
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JNZ sh_rt_loaded
    NOP
    LDI sh_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_msg_badexe
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_rt_ret
    MOV PC, R0
    NOP
sh_rt_loaded:
    LDI sh_call_app
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; hide sprites after an ordinary active-slot app
    LDI sh_attr
    MOV R2, R0
    LD R3, R2, 0
    LDI 0x40
    MOV R4, R0
    AND R3, R4
    JNZ sh_rt_ret
    NOP
    LDI sh_sprites_off
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_rt_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_sprites_off:
    SUB SP, 1
    ST LR, SP, 0
    ; restore the graphics scene (palette, controls, OAM) without clearing
    ; the tilemap, so .EXE output printed before returning stays visible
    LDI 25
    SWI
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_ted:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x4000
    MOV R0, R0 << 1
    MVS ES, R0
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_ted_clear
    NOP
    LDI 0x2ED7
    MOV R1, R0
    LDI 0x2F00
    MOV R2, R0
    STS R1, ES, R2
    LDI sh_dev
    MOV R2, R0
    LD R1, R2, 0
    LDI 0x2F01
    MOV R2, R0
    STS R1, ES, R2
    LDI 0
    LDI 0x2F02
    MOV R2, R0
    STS R0, ES, R2
    LDI sh_tlen
    MOV R2, R0
    LD R1, R2, 0
    LDI 0x2F03
    MOV R2, R0
    STS R1, ES, R2
    LDI sh_tptr
    MOV R2, R0
    LD R4, R2, 0
    LSI R3, 0
    LDI 0x2F04
    MOV R5, R0
sh_ted_copy:
    LDI 0
    CMP R3, R1
    JZ sh_ted_doneblock
    NOP
    LD R2, R4, 0
    STS R2, ES, R5
    ADD R4, 1
    ADD R5, 1
    ADD R3, 1
    LDI sh_ted_copy
    MOV PC, R0
    NOP
sh_ted_clear:
    LDI 0
    LDI 0x2F00
    MOV R2, R0
    STS R0, ES, R2
sh_ted_doneblock:
    LDI 0x1000
    MVS ES, R0
    LDI sh_ted_name
    MOV R1, R0
    LDI sh_tptr
    MOV R2, R0
    ST R1, R2, 0
    LDI 7
    MOV R1, R0
    LDI sh_tlen
    MOV R2, R0
    ST R1, R2, 0
    LDI sh_dev
    MOV R2, R0
    LDI 2
    ST R0, R2, 0
    LDI sh_run_try
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; Command implementations. They share the interactive loop's parser and the
; Forth bridge's entry path.
sh_cmd_help:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_help_text
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_newline
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_cls:
    LDI 27
    SWI
    JMP LR
    NOP

sh_cmd_shell:
    JMP LR
    NOP

; FORTH.EXE is an ordinary active-slot EXE: load it through the normal EXE
; loader into CS=0x5000/DS=0x6000, call it as an app, and return to the shell
; when Forth executes `bye`/`shell`.
sh_cmd_forth:
    SUB SP, 1
    ST LR, SP, 0
    ; A nested shell-cmd must not reload Forth over the running Forth app.
    LDI sh_in_cmd_entry
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_cmd_forth_ret
    NOP
    ; Default device IF: and the FORTH.EXE name.
    LDI 2
    MOV R4, R0
    LDI sh_dev
    MOV R2, R0
    ST R4, R2, 0
    LDI sh_forth_exe_s
    MOV R4, R0
    LDI sh_name
    MOV R5, R0
sh_cf_copy:
    LD R1, R4, 0
    ST R1, R5, 0
    LDI 0
    CMP R1, R0
    JZ sh_cf_copied
    NOP
    ADD R4, 1
    ADD R5, 1
    LDI sh_cf_copy
    MOV PC, R0
    NOP
sh_cf_copied:
    LDI sh_mount_dev
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_load_exe
    MOV R4, R0
    LINK
    JMP R4
    NOP
    AND R0, R0
    JZ sh_cf_bad
    NOP
    ; FORTH.EXE boots in its own environment: the old resident Forth started
    ; from BF slices with the default FAT device on the SD card. Select SD
    ; before entering the app; Forth words and the shell's own commands switch
    ; volumes explicitly when they need IF:.
    LSI R1, 0
    LSI R4, 0
    LDI 41
    MOV R7, R0
    LDI sh_bdos
    MOV R2, R0
    LINK
    JMP R2
    NOP
    LDI sh_call_app
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; Forth's bye resets scene/audio; restore sprites defensively too.
    LDI sh_sprites_off
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_cmd_forth_ret
    MOV PC, R0
    NOP
sh_cf_bad:
    LDI sh_name
    MOV R1, R0
    LDI sh_puts
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_msg_badexe
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_cmd_forth_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

sh_cmd_load:
    SUB SP, 1
    ST LR, SP, 0
    LDI sh_read_arg1
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_a1len
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JNZ sh_ld_have
    NOP
    LDI sh_msg_ldmiss
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI sh_ld_ret
    MOV PC, R0
    NOP
sh_ld_have:
    LDI sh_in_cmd_entry
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ sh_ld_boot
    NOP
    LDI sh_ld_ret
    MOV PC, R0
    NOP
sh_ld_boot:
    ; The shell no longer owns a resident Forth interpreter to hand a source
    ; line to. Use `forth` first, then `load` inside Forth.
    LDI sh_msg_loadforth
    MOV R1, R0
    LDI sh_msgln
    MOV R4, R0
    LINK
    JMP R4
    NOP
sh_ld_ret:
    LD LR, SP, 0
    ADD SP, 1
    JMP LR
    NOP

; ---------------------------------------------------------------------
; Data
; ---------------------------------------------------------------------
sh_in_cmd_entry:
    .word 0
sh_ret_cs:
    .word 0
sh_ret_pc:
    .word 0
sh_kern_ds:
    .word 0
sh_kern_tib:
    .word 0, 0
sh_cmd_id:
    .word 0
sh_pos:
    .word 0
sh_optmp:
    .word 0
sh_toklen:
    .word 0
sh_tok:
    .word 0*32
sh_line:
    .word 0*129
sh_arg1:
    .word 0*32
sh_arg2:
    .word 0*32
sh_a1len:
    .word 0
sh_a2len:
    .word 0
sh_dev:
    .word 0
sh_dev2:
    .word 0
sh_tptr:
    .word 0
sh_tlen:
    .word 0
sh_tptr2:
    .word 0
sh_tlen2:
    .word 0
sh_zdf:
    .word 0
sh_arg_tmp:
    .word 0
sh_ftmp:
    .word 0
sh_sd_inited:
    .word 0
sh_findreq:
    .word 0, 0
sh_findout:
    .word 0*16
sh_name:
    .word 0*32
sh_name2:
    .word 0*32
sh_dname:
    .word 0*13
sh_dnl:
    .word 0
sh_patptr:
    .word 0
sh_patlen:
    .word 0
sh_patmode:
    .word 0
sh_col:
    .word 0
sh_digbuf:
    .word 0*8
sh_ioreq:
    .word 0, 0, 0
sh_rnreq:
    .word 0, 0
sh_bf_off:
    .word 0
sh_bf_lenv:
    .word 0
sh_bf_i:
    .word 0
sh_bf_j:
    .word 0
sh_handle:
    .word 0
sh_attr:
    .word 0
sh_hsrc:
    .word 0
sh_hdst:
    .word 0
sh_cnt:
    .word 0
sh_fh:
    .word 0
sh_fpos:
    .word 0
sh_flen:
    .word 0
sh_sum:
    .word 0
sh_rd_err:
    .word 0
sh_xk:
    .word 0
sh_xes:
    .word 0
sh_xeo:
    .word 0
sh_xnc:
    .word 0
sh_xi:
    .word 0
sh_xg:
    .word 0
sh_xo:
    .word 0
sh_xn:
    .word 0
sh_loopn:
    .word 0
sh_xef:
    .word 0
sh_eseg:
    .word 0
sh_eoff:
    .word 0
sh_b0:
    .word 0
sh_app_lr:
    .word 0
sh_app_sp:
    .word 0
sh_cmd_outer_lr:
    .word 0
sh_cmd_outer_sp:
    .word 0
sh_buf:
    .word 0*2048
sh_prompt_s:
    .text "shell> "
sh_msg_name:
    .text "Deep16 shell"
sh_msg_default:
    .text "IF: default; type help for commands"
sh_help_text:
    .text "commands: dir copy rename/ren delete/del run load list ted forth shell cls menu"
sh_msg_hello:
    .text "Hello DeepForth!"
sh_msg_loadforth:
    .text "load: run forth first"
sh_forth_exe_s:
    .text "FORTH.EXE"
sh_msg_ldmiss:
    .text "load: missing name"

sh_msg_dirbad:
    .text "dir: bad wildcard"
sh_msg_notready:
    .text "SD: card not ready"
sh_msg_delmiss:
    .text "delete: missing name"
sh_msg_renmiss:
    .text "rename: missing name"
sh_msg_renmiss2:
    .text "rename: missing new name"
sh_msg_renvol:
    .text "rename: both names must be on one volume"
sh_msg_renbf:
    .text "rename: BF: not supported"
sh_msg_rensame:
    .text "rename: same name"
sh_msg_renfail:
    .text "rename failed:"
sh_msg_renexists:
    .text "rename: destination exists"
sh_msg_renamed:
    .text "renamed"
sh_msg_cpmiss:
    .text "copy: missing name"
sh_msg_cpmiss2:
    .text "copy: missing destination"
sh_msg_cpbf:
    .text "copy: BF to BF is not supported"
sh_msg_cpvol:
    .text "copy: source and destination are on different FAT volumes"
sh_msg_cpsame:
    .text "copy: same file"
sh_msg_cpsrcnf:
    .text "copy: source not found"
sh_msg_cpattr:
    .text "copy: invalid attribute"
sh_msg_cpopen:
    .text "copy: open failed"
sh_msg_cpcreate:
    .text "copy: create failed"
sh_msg_cpread:
    .text "copy: read failed"
sh_msg_cpwrite:
    .text "copy: write failed"
sh_msg_copied:
    .text "copied"
sh_msg_runmiss:
    .text "run: missing name"
sh_msg_runforth:
    .text "run: exit Forth first"
sh_msg_runbad:
    .text "run: bad name"
sh_msg_nf2:
    .text ": not found"
sh_msg_invattr:
    .text ": invalid attribute"
sh_msg_badexe:
    .text ": bad executable"
sh_ted_name:
    .text "TED.EXE"
sh_cmd_dir_s:
    .text "DIR"
sh_cmd_copy_s:
    .text "COPY"
sh_cmd_rename_s:
    .text "RENAME"
sh_cmd_ren_s:
    .text "REN"
sh_cmd_delete_s:
    .text "DELETE"
sh_cmd_del_s:
    .text "DEL"
sh_cmd_run_s:
    .text "RUN"
sh_cmd_load_s:
    .text "LOAD"
sh_msg_listmiss:
    .text "list: missing name"
sh_msg_listopen:
    .text "list: open failed"
sh_msg_listnf:
    .text "list: not found: "
sh_cmd_list_s:
    .text "LIST"
sh_cmd_ted_s:
    .text "TED"
sh_cmd_help_s:
    .text "HELP"
sh_cmd_cls_s:
    .text "CLS"
sh_cmd_forth_s:
    .text "FORTH"
sh_cmd_shell_s:
    .text "SHELL"
sh_cmd_menu_s:
    .text "MENU"
sh_menu_title:
    .text "Oberon-2 workbench (TP3 menu)"
sh_menu_lbl_work:
    .text "Work file: "
sh_menu_lbl_main:
    .text "Main file: "
sh_menu_lbl_vol:
    .text "Volume:    "
sh_menu_help1:
    .text "E edit  C compile  R run  S save  O options"
sh_menu_help2:
    .text "W work  M main     D dir  L list  Q quit"
sh_menu_prompt_s:
    .text "menu> "
sh_menu_wprompt:
    .text "Work file: "
sh_menu_mprompt:
    .text "Main file: "
sh_menu_vol_if:
    .text "IF"
sh_menu_vol_sd:
    .text "SD"
sh_menu_prefix_ted:
    .text "ted "
sh_menu_prefix_list:
    .text "list "
sh_menu_prefix_run:
    .text "run "
sh_menu_prefix_dir:
    .text "dir "
sh_menu_if_s:
    .text "IF:"
sh_menu_sd_s:
    .text "SD:"
sh_menu_c1:
    .text "compile: "
sh_menu_c2:
    .text "host: node ood16/board-build.mjs --source "
sh_menu_c3:
    .text " --run"
sh_menu_saved:
    .text "options: volume "
sh_menu_work_def:
    .text "IF:HELLO.MOD"
sh_menu_main_def:
    .text "IF:HELLO.MOD"
sh_menu_exe_def:
    .text "HELLO2"
sh_menu_vol:
    .word 2
sh_menu_work:
    .word 0*20
sh_menu_main:
    .word 0*20
sh_menu_exe:
    .word 0*20
sh_type_codes:
    .text "EMPTSTSPRTXTBINPCMFNTDIRPCKRLLULWCHKSCRSYSDICHEP"
