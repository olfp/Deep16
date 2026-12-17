; showcase.asm - the D16D showcase menu and Flappy game.
;
; Image layout (all offsets in the BIOS segment 0x04A0, physical = 0x4A00+off):
;   0x0334  trampoline (BIOS gfx entry; the header is at 0x3E4)
;   0x0339  menu strings, cloud table and the game palette
;   0x0400  per-bird weight helpers and the S2 edge detector
;           (the former colour-demo block)
;   0x04D5  game state cells (uninitialised; the game writes them)
;   0x0500  menu code, then the default palette at 0x05E0
;   0x05CB  bird body/belly colours and the dizzy sprite-group table
;   0x0A00  game helpers, map drawing, game loop and death sequence
;
; The BIOS parks R5/R6 and jumps to the menu trampoline with R12 = gfx_back.
; The menu saves that return, launches Flappy with R12 pointing at menu_after,
; and finally returns to the BIOS when Q (Forth) is chosen.

.equ SEG_DEMO 0x04A0
.equ SEG_TILE -0x0F00          ; 0xF100: tilemap
.equ SEG_CTRL -0x0E00          ; 0xF200: controls
.equ SEG_BANK -0x0D00          ; 0xF300: tile bank
.equ SEG_SPR  -0x0C00          ; 0xF400: sprite bank
.equ SEG_OAM  -0x0A00          ; 0xF600: OAM + palette
.equ SEG_UART -0x0FFC          ; 0xF004: UART/status
.equ PS2_DECODE 0x1F9C         ; ps2_decode offset in the BIOS segment

.equ G_START_MODE 0x04D5
.equ G_MODE       0x04D6
.equ G_WORLD      0x04D7
.equ G_ORIGIN     0x04D8
.equ G_FRONT      0x04D9
.equ G_BACK       0x04DA
.equ G_BIRD_Y     0x04DB
.equ G_BIRD_VY    0x04DC
.equ G_PLAYS      0x04DD       ; games played, seeds the bird pick
.equ G_BEST       0x04DE
.equ G_PIPE_X     0x04DF
.equ G_PIPE_GAP   0x04E3
.equ G_PIPE_SCORE 0x04E7
.equ G_NEXT_PIPE  0x04EB
.equ G_LAST_FRAME 0x04EC
.equ G_OVER_TIMER 0x04ED
.equ G_DRAW_ORIGIN 0x04EE
.equ G_TMP        0x04EF
.equ G_FALL_TICK  0x04F0       ; per-bird fall cadence counter
.equ G_FLAP_TICK  0x04F1       ; per-bird flap cadence counter
.equ G_FRAME      0x04F2
.equ G_BTN        0x04F3
.equ G_BTN_HOLD   0x04F4
.equ G_FLAP_TIMER 0x04F6       ; frames of lift left; the only flap request
.equ G_CLOUD_X    0x04F8       ; four cloud world x values
.equ G_BIRD_ANIM  0x04FC       ; sprite-frame counter
.equ G_DEATH      0x04FD       ; 0 alive, 1 dizzy, 2 falling, 3 on ground
.equ G_DEATH_TIMER 0x04FE
.equ G_BIRD_COLOR 0x04FF       ; 0 red, 1 purple (light), 2 yellow (heavy)
.equ G_BIRD_GROUP 0x04F5       ; G_BIRD_COLOR * 8, the flat OAM group base

; Game-art tiles, baked at 96.. from the free art pack.
.equ T_PIPE_L     96
.equ T_PIPE_M     97
.equ T_PIPE_R     98
.equ T_CAPU_L     99
.equ T_CAPU_M     100
.equ T_CAPU_R     101
.equ T_CAPD_L     102
.equ T_CAPD_M     103
.equ T_CAPD_R     104
.equ T_GRASS      105
.equ T_DIRT       106
.equ T_CLOUD_L    107
.equ T_CLOUD_M    108
.equ T_CLOUD_R    109
.equ RESTORE_TAB  0x0500
.equ RESTORE_PAL  0x05E0

; ---- header and trampoline (BIOS function 6) -------------------------
; The header sits in the free gap after the cloud/palette data; the four words
; at 0x330 belong to the BIOS, which needs them for the UART console mirror.
.org 0x3E4
    .word 0x0D16, 1, 0x334, 0
.org 0x334
trampoline:
    LDI SEG_DEMO
    MVS DS, R0
    LDI menu_entry
    MOV PC, R0
    NOP

; ---- strings and palettes (gap 0x339..0x3FF, above the trampoline) ----
.org 0x339
str_menu_title:
    .text "D16 SHOW 29"
str_menu_f:
    .text "F  FLAPPY"
str_menu_q:
    .text "Q  FORTH"
str_menu_auto:
    .text "AUTORUN FLAPPY 10s"
str_flappy:
    .text "FLAPPY"
str_press_space:
    .text "PRESS SPACE"
str_flap_quit:
    .text "F/SPACE FLAP  Q QUIT"
str_game_over:
    .text "GAME OVER"
str_score:
    .text "SCORE"
str_space_restart:
    .text "SPACE RESTART"
str_q_quit:
    .text "Q QUIT"
str_auto_short:
    .text "AUTOPLAY"

.org 0x3E8
str_menu_p:
    .text "P  PAC-MAN"

.org 0x3F3
str_menu_g:
    .text "G  FROGGER"

.org 0x3CC
cloud_init:
    .word 100, 300, 500, 700

; The game's shared palette (16 RGB332 entries). Index 0 is the sky and the
; sprite transparent key, 1 is text/cloud white, 5 is the dizzy flower purple,
; 8 is outline black, 10 the cyan, 11 the dizzy iris / star yellow.
.org 0x3D0
pal_art:
    .word 0x005B, 0x00FF, 0x0084, 0x0070
    .word 0x00D5, 0x008E, 0x004C, 0x00B9
    .word 0x0000, 0x00DF, 0x0017, 0x00F4
    .word 0x0074, 0x00F1, 0x0028, 0x00DA
cloud_y:
    .word 45, 90, 45, 90

; ---- menu support (the game slice carries its own copies) ---------------
; R8 = NUL-terminated string, R9 = row, R10 = column.
.org 0x400
scene_init:
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R3, 0
    LSI R2, 8
    STS R3, ES, R2
    LSI R2, 4
    STS R3, ES, R2
    LSI R2, 6
    STS R3, ES, R2
    LSI R2, 2
    STS R3, ES, R2
    LSI R2, 0
    STS R3, ES, R2
    ; palette set 0 and no per-row table; a game may have left another set
    LSI R2, 0x0A
    STS R3, ES, R2
    LSI R2, 0x0C
    STS R3, ES, R2
    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0
    LDI 2132
scene_clear:
    STS R3, ES, R2
    ADD R2, 1
    SUB R0, 1
    JNZ scene_clear
    NOP
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0
    LDI 16
scene_oam:
    STS R3, ES, R2
    ADD R2, 1
    SUB R0, 1
    JNZ scene_oam
    NOP
    ; The blank tile is art entry 0; a game palette may have left it coloured.
    LDI 0x90
    MOV R2, R0
    STS R3, ES, R2
    LDI 0xA0
    MOV R2, R0
    STS R3, ES, R2
    JMP LR
    NOP

draw_text:
    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0
    MOV R2, R9
    SL R2, 6
    MOV R1, R9
    SL R1, 4
    ADD R2, R1
    MOV R1, R9 << 1
    ADD R2, R1
    ADD R2, R10
    LDI 0x20
    MOV R1, R0
draw_text_loop:
    LDS R0, DS, R8
    AND R0, R0
    JZ draw_text_done
    NOP
    SUB R0, R1
    LSI R3, 1
    SL R3, 15
    OR R0, R3
    STS R0, ES, R2
    ADD R8, 1
    ADD R2, 1
    LDI draw_text_loop
    MOV PC, R0
    NOP
draw_text_done:
    JMP LR
    NOP

; =====================================================================
; Menu code: 0x0A00..0x0AFF (the helpers and strings live in the game
; block so both screens can share them).
; =====================================================================
.org 0x0500
menu_entry:
    LDI SEG_DEMO
    MVS DS, R0
    LDI menu_ret
    MOV R2, R0
    ST R12, R2, 0
    ; no game request until a launch leaves one for the kernel
    LDI menu_gseg
    MOV R2, R0
    LSI R3, 0
    ST R3, R2, 0

menu_redraw:
    LDI SEG_DEMO
    MVS DS, R0

    LDI scene_init
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI 5
    MOV R9, R0
    LDI 34
    MOV R10, R0
    LDI str_menu_title
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI 10
    MOV R9, R0
    LDI 30
    MOV R10, R0
    LDI str_menu_f
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI 11
    MOV R9, R0
    LDI 30
    MOV R10, R0
    LDI str_menu_p
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI 12
    MOV R9, R0
    LDI 30
    MOV R10, R0
    LDI str_menu_q
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI frogger_draw
    MOV PC, R0
    NOP
menu_after_g:

    LDI 19
    MOV R9, R0
    LDI 29
    MOV R10, R0
    LDI str_menu_auto
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP

    ; seed the attract countdown from the current output frame
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x26
    MOV R2, R0
    LDS R1, ES, R2
    LDI 2
    MOV R3, R0
    AND R1, R3
    LDI menu_last
    MOV R2, R0
    ST R1, R2, 0
    LDI 0
    MOV R2, R0
    LDI menu_frames
    MOV R3, R0
    ST R2, R3, 0

menu_wait:
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x20                 ; 0xF0060 keyboard FIFO status, bit0 ready
    MOV R2, R0
    LDS R1, ES, R2
    LDI 1
    MOV R3, R0
    AND R1, R3
    JZ menu_no_key
    NOP
    LDI 0x22                 ; 0xF0062 keyboard data
    MOV R2, R0
    LDS R1, ES, R2
    ; The FIFO carries raw events now. The menu runs in the BIOS segment, so
    ; it calls the decoder directly; an unmapped key is skipped.
    LDI PS2_DECODE
    MOV R2, R0
    LINK
    JMP R2
    NOP
    AND R1, R1
    JZ menu_wait
    NOP

    LDI 0x46
    MOV R3, R0
    CMP R1, R3
    JZ menu_play
    NOP
    LDI 0x66
    MOV R3, R0
    CMP R1, R3
    JZ menu_play
    NOP
    LDI 0x50
    MOV R3, R0
    CMP R1, R3
    JZ menu_pacman
    NOP
    LDI 0x70
    MOV R3, R0
    CMP R1, R3
    JZ menu_pacman
    NOP
    ; Esc before the G case fold, which would otherwise change 0x1B.
    LDI 0x1B
    MOV R3, R0
    CMP R1, R3
    JZ menu_quit
    NOP
    ; OR immediate sets bit 5, folding A-Z to a-z for the G check.
    OR R1, 5
    LDI 0x67
    MOV R3, R0
    CMP R1, R3
    JZ menu_frogger
    NOP
    LDI 0x51
    MOV R3, R0
    CMP R1, R3
    JZ menu_quit
    NOP
    LDI 0x71
    MOV R3, R0
    CMP R1, R3
    JZ menu_quit
    NOP
    LDI menu_wait
    MOV PC, R0
    NOP

menu_no_key:
    LDI 0x26
    MOV R2, R0
    LDS R1, ES, R2
    LDI 2
    MOV R3, R0
    AND R1, R3
    LDI menu_last
    MOV R4, R0
    LD R5, R4, 0
    CMP R1, R5
    JZ menu_wait
    NOP
    ST R1, R4, 0
    LDI menu_frames
    MOV R4, R0
    LD R5, R4, 0
    ADD R5, 1
    ST R5, R4, 0
    LDI 600
    MOV R3, R0
    CMP R5, R3
    JC menu_wait
    NOP
    LDI menu_attract
    MOV PC, R0
    NOP

menu_play:
    LDI str_name_flappy
    MOV R1, R0
    LSI R9, 0
    LDI menu_launch
    MOV PC, R0
    NOP

menu_attract:
    LDI str_name_flappy
    MOV R1, R0
    LSI R9, 1
    LDI menu_launch
    MOV PC, R0
    NOP

menu_pacman:
    LDI str_name_pacman
    MOV R1, R0
    LSI R9, 0
    LDI menu_launch
    MOV PC, R0
    NOP

menu_frogger:
    LDI str_name_frogger
    MOV R1, R0
    LSI R9, 0
    LDI menu_launch
    MOV PC, R0
    NOP

menu_after:
    LDI SEG_DEMO
    MVS DS, R0
    LDI menu_redraw
    MOV PC, R0
    NOP

menu_quit:
    ; Drop queued keys (typematic repeats of the exit key, or keys pressed
    ; while the menu was deciding) so they cannot reach the console prompt.
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x20
    MOV R2, R0
menu_flush:
    LDS R1, ES, R2
    LDI 1
    AND R1, R0
    JZ menu_flush_done
    NOP
    LDI 0x22
    MOV R2, R0
    LDS R1, ES, R2
    LDI menu_flush
    MOV PC, R0
    NOP
menu_flush_done:
    LDI menu_ret
    MOV R2, R0
    LD R12, R2, 0
    ; The menu runs in its own flat-staged segment (CS=0x04A0) and returns to
    ; the BIOS chapter at CS=0x3000, offset carried in R12.
    LDI 0x3000
    MOV R2, R0
    MOV R3, R12
    JML R2
    NOP

menu_ret:
    .word 0
menu_frames:
    .word 0
menu_last:
    .word 0

; Draw the G entry from the gap (the menu block is full) and jump back.
.org 0x4B0
frogger_draw:
    LSI R9, 13
    LDI 30
    MOV R10, R0
    LDI str_menu_g
    MOV R8, R0
    LDI draw_text
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI menu_after_g
    MOV PC, R0
    NOP

; App names BDOS looks up, and the start mode the launcher passes on.
.org 0x4E0
menu_mode:
    .word 0
menu_gseg:
    .word 0
menu_gentry:
    .word 0
str_name_flappy:
    .text "flappy"
str_name_pacman:
    .text "pacman"
str_name_frogger:
    .text "frogger"

; The kernel parks the calling PSW/R5/R6 here while it far-calls a game with a
; pristine PSW (the kernel's ER=8 would turn R8/R9 into segment bases).
.org 0x4F9
menu_psw:
    .word 0
menu_r5:
    .word 0
menu_r6:
    .word 0

; =====================================================================
; BDOS bridge: 0xA00 (the game block's old home)
;
; BDOS runs at CS=0x4000, offset 0x0000 and returns through R10:R11. The menu
; runs in the BIOS segment, so the bridge reads CS for the return segment and
; keeps its own return in LR, which BDOS does not touch. The kernel's shared
; bdos_call stub at 0x3FE2 performs the CS=0x4000/PC=0x0000 switch; it reads
; the function from R7.
; =====================================================================
.org 0x0A00
menu_bdos:
    MOV R9, R0                ; park the function: LDI writes R0
    MVS R3, CS
    MOV R10, R3               ; return to the menu's CS ...
    LDI menu_bdos_back
    MOV R11, R0               ; ... at the instruction after the jump
    MOV R7, R9                ; the far-entry stub reads R7
    LSI R2, 0                 ; JML pair: CS = 0 (the kernel stub)
    LDI 0x3FE2                ; bdos_call: sets CS=0x4000, PC=0x2D4A
    MOV R3, R0
    JML R2
    NOP
menu_bdos_back:
    MOV PC, LR
    NOP


; =====================================================================
; Tile pack: 0xA20
;
; A game slice carries its art at ART_PACK_OFFSET in its segment:
;   word 0  magic 0x0A57
;   word 1  tile count
;   then per tile: the tile-bank index and its 32 words.
; The banks are shared (the three packs overlap), so the menu copies the
; chosen game's pack into 0xF3000 before entering it.
; =====================================================================
.org 0x0A20
menu_tiles:
    LDI menu_gseg
    MOV R2, R0
    LD R3, R2, 0              ; the segment BDOS loaded
    MVS R9, SS
    MVS SS, R3
    LDI 0x1000
    MOV R2, R0
    LDS R4, SS, R2            ; pack magic
    LDI 0x0A57
    MOV R5, R0
    CMP R4, R5
    JNZ menu_tiles_done
    NOP
    ADD R2, 1
    LDS R4, SS, R2            ; tile count
    AND R4, R4
    JZ menu_tiles_done
    NOP
    ADD R2, 1                 ; first entry
    LDI 0x7980
    SL R0, 1
    MVS ES, R0                ; 0xF300: the tile bank
    LSI R6, 0
menu_tile_loop:
    LDS R5, SS, R2            ; bank index
    ADD R2, 1
    SL R5, 5                  ; index * 32 words
    LDI 32
    MOV R7, R0
menu_tile_word:
    LDS R8, SS, R2
    STS R8, ES, R5
    ADD R2, 1
    ADD R5, 1
    SUB R7, 1
    JNZ menu_tile_word
    NOP
    ADD R6, 1
    CMP R6, R4
    JNZ menu_tile_loop
    NOP
menu_tiles_done:
    MVS SS, R9
    MOV PC, LR
    NOP

.org 0x0A50
; Launch: R1 = app name in DS, R9 = mode. Moved to 0xA50; the 0x500
; menu block is full.  BDOS looks the name
; up, loads the slice and answers the segment and entry; the menu far-jumps
; there with R10:R11 = its own CS and menu_after.
menu_launch:
    LDI SEG_DEMO
    MVS DS, R0
    LDI menu_mode
    MOV R2, R0
    ST R9, R2, 0
    LDI menu_bdos
    MOV R4, R0
    LSI R0, 2
    LINK
    JMP R4
    NOP
    LSI R2, -1
    CMP R0, R2
    JNZ menu_launch_ok1
    NOP
    LDI menu_redraw
    MOV PC, R0
    NOP
menu_launch_ok1:
    MOV R1, R0
    LDI menu_bdos
    MOV R4, R0
    LSI R0, 3
    LINK
    JMP R4
    NOP
    LSI R2, -1
    CMP R0, R2
    JNZ menu_launch_ok2
    NOP
    LDI menu_redraw
    MOV PC, R0
    NOP
menu_launch_ok2:
    ; Park the segment/entry, copy the slice's tile pack into the tile bank,
    ; then return the request to the kernel. The kernel far-calls the game in
    ; the normal bank, so the game can use SWI for the BIOS sound calls.
    MOV R3, R0
    MOV R5, R1
    LDI menu_gseg
    MOV R2, R0
    ST R3, R2, 0
    LDI menu_gentry
    MOV R2, R0
    ST R5, R2, 0
    LDI menu_tiles
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI menu_quit
    MOV PC, R0
    NOP

