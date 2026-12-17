; flappy_game.asm - compact Flappy-style showcase game.
;
; Assembled after asm/showcase.asm. The block starts at 0x0A00 and must end
; before 0x0E00. Everything the game executes, including the death sequence,
; lives here: no code is placed in the showcase data gaps. It installs the art
; palette on entry and restores the default palette on exit.
;
; The menu is the title screen. F starts play; the menu's idle timer starts the
; same game in attract mode. There is no text overlay during play: the double-
; buffered map holds the pipes and ground, the bird and the four cloud sprites
; are OAM, so the clouds can drift at their own speed (parallax).  Every reset
; picks Red, Purple or Yellow from the cycle counter and a play counter and
; sets palette 2/13. The absolute OAM group selects the bird; control 5 is
; still stored for old images but the widened sprite window ignores it.

; The slice is loaded at segment 0x5000 by BDOS and entered at offset 0.
; R9 carries the start mode (0 = play, 1 = attract); R10:R11 is the menu's
; return pair, parked in the block's own data because draw_text uses R10.
.equ SFX_FLAP  1
.equ SFX_DEATH 3
.org 0
flappy_start:
    MVS R0, CS
    MVS DS, R0
    LDI flappy_ret10
    MOV R2, R0
    ST R10, R2, 0
    LDI flappy_ret11
    MOV R2, R0
    ST R11, R2, 0
    LDI G_START_MODE
    MOV R2, R0
    ST R9, R2, 0

    ; The game owns its art: copy the pack at 0x1000 in this slice's
    ; segment into the tile bank. The format is magic, count, then
    ; (bank index, 32 words) per tile.
    LDI 0x1000
    MOV R2, R0
    LDS R3, DS, R2            ; pack magic
    LDI 0x0A57
    MOV R6, R0
    CMP R3, R6
    JNZ flappy_art_done
    NOP
    ADD R2, 1
    LDS R4, DS, R2            ; tile count
    ADD R2, 1
    LDI 0x7980
    SL R0, 1
    MVS ES, R0                ; 0xF300: the tile bank
flappy_art_tile:
    LDS R5, DS, R2            ; bank index
    ADD R2, 1
    SL R5, 5                  ; index * 32 words
    LDI 32
    MOV R7, R0
flappy_art_word:
    LDS R3, DS, R2
    STS R3, ES, R5
    ADD R2, 1
    ADD R5, 1
    SUB R7, 1
    JNZ flappy_art_word
    NOP
    SUB R4, 1
    JNZ flappy_art_tile
    NOP
    LDI 0x0FFF
    INV R0
    MVS ES, R0                ; back to the I/O segment
flappy_art_done:

    ; Install one bird page. The three source pages stay in the slice; only
    ; the selected 2,048-word page lives in the sprite bank. A reset picks the
    ; colour and copies that page again.
    LSI R1, 0
    LDI bird_page_copy
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI game_entry
    MOV PC, R0
    NOP

.org 0x0A00

; =====================================================================
; Helpers (also called by the menu)
; =====================================================================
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

    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0
    LDI 2132
    MOV R4, R0
scene_clear:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ scene_clear
    NOP

    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0
    LDI 16
    MOV R4, R0
scene_oam:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ scene_oam
    NOP
    JMP LR
    NOP

; R8 = NUL-terminated string, R9 = row, R10 = column.
draw_text:
    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0
    MOV R1, R9
    SL R1, 6
    MOV R2, R9
    SL R2, 4
    ADD R1, R2
    MOV R2, R9
    SL R2, 1
    ADD R1, R2
    ADD R1, R10
    MOV R2, R1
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

wait_frame:
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x26
    MOV R2, R0
wait_frame_loop:
    ; Keep the streamed flap fed while the frame is idle. Function 11 returns
    ; at once when no stream is active or the FIFO is full.
    LDI 11
    SWI
    LDS R1, ES, R2
    LSI R3, 2
    AND R1, R3
    LDI G_LAST_FRAME
    MOV R4, R0
    LD R5, R4, 0
    CMP R1, R5
    JZ wait_frame_loop
    NOP
    ST R1, R4, 0
    JMP LR
    NOP

; R8 = palette table offset in DS (16 words). The art bank is 0x90 and the
; shared sprite bank 0xA0; the console's text bank (0x80) is untouched. Both
; banks get the same 16 entries, so one pass writes both.
set_palette:
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x90
    MOV R2, R0
    LDI 0xA0
    MOV R3, R0
    LDI 16
    MOV R5, R0
set_pal_loop:
    LDS R4, DS, R8
    STS R4, ES, R2
    STS R4, ES, R3
    ADD R8, 1
    ADD R2, 1
    ADD R3, 1
    SUB R5, 1
    JNZ set_pal_loop
    NOP
    JMP LR
    NOP

set_bird:
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    ; one animation counter drives the wing beat and the dizzy poses
    LDI G_BIRD_ANIM
    MOV R2, R0
    LD R3, R2, 0
    ADD R3, 1
    ST R3, R2, 0

    ; death poses: dizzy while death == 1, upside down afterwards
    LDI G_DEATH
    MOV R7, R0
    LD R5, R7, 0
    AND R5, R5
    JZ sb_alive
    NOP
    LSI R6, 1
    CMP R5, R6
    JNZ sb_fall
    NOP
    ; bedazzled: groups 3,4,5 ping-pong, one pose every four frames
    MOV R4, R3
    SR R4, 2
    LSI R5, 3
    AND R4, R5
    LDI dizzy_groups
    MOV R5, R0
    ADD R5, R4
    LDS R4, DS, R5
    LSI R6, 0
    LDI sb_emit
    MOV PC, R0
    NOP
sb_fall:
    ; stay bedazzled, upside down, while falling to the ground
    LSI R4, 5
    LSI R6, 1
    LDI sb_emit
    MOV PC, R0
    NOP
sb_alive:
    ; two wing poses cycle slowly: groups 6 and 7
    MOV R4, R3
    SR R4, 3
    LSI R5, 1
    AND R4, R5
    LSI R5, 6
    ADD R4, R5
    LSI R6, 0
sb_emit:
    ; R4 = relative group 3..7, R6 = vflip.  The OAM group is absolute:
    ; the bird colour contributes colour*8 (G_BIRD_GROUP), not a page.
    LDI G_BIRD_GROUP
    MOV R5, R0
    LD R5, R5, 0
    ADD R4, R5                 ; absolute group
    MOV R5, R4
    SL R5, 11                  ; group << 11
    LDI G_BIRD_Y
    MOV R7, R0
    LD R7, R7, 0
    OR R5, R7                  ; group<<11 | y
    LSI R2, 1
    STS R5, ES, R2             ; w1
    LDI 0x0860                 ; enable | x=96
    MOV R5, R0
    AND R6, R6
    JZ sb_novflip
    NOP
    LDI 0x6000
    MOV R0, R0 << 1
    MOV R7, R0
    OR R5, R7                  ; vflip
sb_novflip:
    LSI R2, 0
    STS R5, ES, R2             ; w0
    JMP LR
    NOP

; =====================================================================
; Tilemap drawing (font '#' pipes, '_' ground)
; =====================================================================
draw_map:
    MOV R10, LR
    LDI 0x7880
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0
    LDI 2132
    MOV R4, R0
    LSI R3, 0
map_fill:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ map_fill
    NOP

    ; four pipes, one call each. draw_pipe keeps its scratch in R0/R4 and
    ; never touches R6, so R6 can carry the loop index.
    LSI R6, 0
pipe_call_loop:
    LDI G_PIPE_X
    MOV R2, R0
    ADD R2, R6
    LDS R8, DS, R2
    LDI G_PIPE_GAP
    MOV R2, R0
    ADD R2, R6
    LDS R9, DS, R2
    LDI draw_pipe
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ADD R6, 1
    LSI R4, 4
    CMP R6, R4
    JNZ pipe_call_loop
    NOP

    ; ground: grass row 22, dirt row 23
    LDI 1804
    MOV R2, R0
    LDI T_GRASS
    MOV R3, R0
    LDI 82
    MOV R4, R0
map_ground:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ map_ground
    NOP
    LDI 1886
    MOV R2, R0
    LDI T_DIRT
    MOV R3, R0
    LDI 82
    MOV R4, R0
map_ground2:
    STS R3, ES, R2
    ADD R2, 1
    SUB R4, 1
    JNZ map_ground2
    NOP
    MOV LR, R10
    JMP LR
    NOP

; R8 = pipe_x, R9 = gap row. Preserves R6.
draw_pipe:
    LDI 82
    MOV R1, R0
    LDI G_DRAW_ORIGIN
    MOV R2, R0
    LD R2, R2, 0
    CMP R8, R2
    JC pipe_done
    NOP
    MOV R0, R8
    SUB R0, R2
    SR R0, 3
    MOV R2, R0
    LDI 81
    MOV R3, R0
    CMP R3, R2
    JC pipe_done
    NOP
    LSI R7, 0
pipe_col:
    MOV R3, R2
    ADD R3, R7
    LDI 81
    MOV R4, R0
    CMP R4, R3
    JC pipe_next_col
    NOP
    LSI R5, 0
pipe_row:
    MOV R4, R9
    SUB R4, 1
    CMP R5, R4
    JC pipe_draw
    NOP
    CMP R5, R4
    JZ pipe_draw
    NOP
    MOV R4, R9
    ADD R4, 6
    CMP R5, R4
    JC pipe_skip
    NOP
    CMP R5, R4
    JZ pipe_draw
    NOP
pipe_draw:
    ; body = 96, cap-down (top pipe, row gap-1) = 102, cap-up = 99.
    ; R0 holds the tile: it is dead scratch from here to the end of the row.
    LDI T_PIPE_L
    MOV R4, R9
    SUB R4, 1
    CMP R5, R4
    JNZ pipe_not_capdown
    NOP
    LDI T_CAPD_L
pipe_not_capdown:
    MOV R4, R9
    ADD R4, 6
    CMP R5, R4
    JNZ pipe_not_capup
    NOP
    LDI T_CAPU_L
pipe_not_capup:
    MOV R4, R7
    ADD R4, R0
    STS R4, ES, R3
pipe_skip:
    ADD R3, R1
    ADD R5, 1
    LDI 26
    MOV R4, R0
    CMP R5, R4
    JC pipe_row
    NOP
pipe_next_col:
    ADD R7, 1
    LSI R4, 3
    CMP R7, R4
    JC pipe_col
    NOP
pipe_done:
    JMP LR
    NOP

; =====================================================================
; Game
; =====================================================================
game_entry:
    MVS R0, CS
    MVS DS, R0                ; the slice's own segment
    LDI pal_art
    MOV R8, R0
    LDI set_palette
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI G_START_MODE
    MOV R2, R0
    LD R1, R2, 0
    LSI R3, 1
    CMP R1, R3
    JZ attract_start
    NOP
    LDI start_play
    MOV PC, R0
    NOP

attract_start:
    LSI R2, 3
    LDI G_MODE
    MOV R3, R0
    ST R2, R3, 0
    MOV R11, R2
    LDI reset_play
    MOV PC, R0
    NOP

start_play:
    LSI R2, 1
    LDI G_MODE
    MOV R3, R0
    ST R2, R3, 0
    LSI R11, 0
    LDI reset_play
    MOV PC, R0
    NOP

reset_play:
    ; pick a bird: low cycle counter + games played, reduced mod 3.  The play
    ; counter makes consecutive restarts differ even if a run always takes the
    ; same number of cycles.
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x28
    MOV R2, R0
    LDS R1, ES, R2             ; 0xF0068 low cycle counter
    LSI R3, 15
    AND R1, R3
    LDI G_PLAYS
    MOV R2, R0
    LD R3, R2, 0
    ADD R3, 1
    LSI R4, 7
    AND R3, R4
    ST R3, R2, 0
    ADD R1, R3
pick_mod:
    LSI R3, 3
    CMP R1, R3
    JC pick_done
    NOP
    SUB R1, R3
    LDI pick_mod
    MOV PC, R0
    NOP
pick_done:
    ; R1 = 0 red, 1 purple, 2 yellow
    ; Put that colour's page into sprite groups 0..7 before the first frame.
    LDI bird_page_copy
    MOV R4, R0
    LINK
    JMP R4
    NOP
    MOV R4, R1
    SL R4, 1
    LDI bird_colors
    MOV R5, R0
    ADD R5, R4
    LDS R6, DS, R5
    ADD R5, 1
    LDS R7, DS, R5
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0xA2
    MOV R2, R0
    STS R6, ES, R2             ; body (shared sprite bank)
    LDI 0xAD
    MOV R2, R0
    STS R7, ES, R2             ; belly
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 0x0A
    STS R1, ES, R2             ; sprite page = chosen bird
    ; per-bird weight state: colour and the two cadence counters
    LDI weight_init
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LSI R2, 0
    LDI G_WORLD
    MOV R3, R0
    ST R2, R3, 0
    LDI G_ORIGIN
    MOV R3, R0
    ST R2, R3, 0
    LDI G_BIRD_VY
    MOV R3, R0
    ST R2, R3, 0
    LDI G_TMP
    MOV R3, R0
    ST R2, R3, 0
    LDI G_FLAP_TIMER
    MOV R3, R0
    ST R2, R3, 0
    LDI G_DEATH
    MOV R3, R0
    ST R2, R3, 0
    ; four cloud world positions, recycled ahead of the view
    LSI R6, 0
ci_loop:
    LDI G_CLOUD_X
    MOV R2, R0
    ADD R2, R6
    LDI cloud_init
    MOV R3, R0
    ADD R3, R6
    LDS R4, DS, R3
    ST R4, R2, 0
    ADD R6, 1
    LSI R4, 4
    CMP R6, R4
    JNZ ci_loop
    NOP
    LSI R3, 0
    LDI G_BIRD_ANIM
    MOV R2, R0
    ST R3, R2, 0
    LSI R2, 0
    LDI G_FRONT
    MOV R3, R0
    ST R2, R3, 0
    LSI R2, 1
    LDI G_BACK
    MOV R3, R0
    ST R2, R3, 0
    LDI 180
    MOV R2, R0
    LDI G_BIRD_Y
    MOV R3, R0
    ST R2, R3, 0

    LDI G_PIPE_X
    MOV R2, R0
    LDI 704
    MOV R3, R0
    LDI 192
    MOV R4, R0
    LSI R5, 4
px_init:
    ST R3, R2, 0
    ADD R3, R4
    ADD R2, 1
    SUB R5, 1
    JNZ px_init
    NOP
    LDI G_PIPE_GAP
    MOV R2, R0
    LSI R3, 8
    LSI R4, 2
    LSI R5, 4
pg_init:
    ST R3, R2, 0
    ADD R3, R4
    ADD R2, 1
    SUB R5, 1
    JNZ pg_init
    NOP
    LDI 1472
    MOV R3, R0
    LDI G_NEXT_PIPE
    MOV R2, R0
    ST R3, R2, 0

    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 8
    LSI R3, 0
    STS R3, ES, R2             ; write page 0, display page 0
    LSI R2, 4
    LSI R3, 0
    STS R3, ES, R2
    LSI R2, 6
    STS R3, ES, R2
    LSI R2, 2
    STS R3, ES, R2
    LSI R2, 0
    STS R3, ES, R2

    LSI R3, 0
    LDI G_DRAW_ORIGIN
    MOV R2, R0
    ST R3, R2, 0
    LDI draw_map
    MOV R4, R0
    LINK
    JMP R4
    NOP

    LDI set_bird
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x7F40
    MOV R0, R0 << 1
    MOV R2, R0
    LDI G_BIRD_VY
    MOV R3, R0
    ST R2, R3, 0               ; start/restart with one flap

play_loop:
    LDI wait_frame
    MOV R4, R0
    LINK
    JMP R4
    NOP

    ; count the current effect down once per frame
    LDI 10
    SWI

    ; OAM first, right after the frame boundary: before the scan reaches the
    ; bird's row, and before the map redraw work.  set_bird also applies the
    ; dizzy / upside-down death pose.
    LDI set_bird
    MOV R4, R0
    LINK
    JMP R4
    NOP

    ; the cloud sprites move at their own speed (parallax)
    LDI set_clouds
    MOV R4, R0
    LINK
    JMP R4
    NOP

    ; death state takes over the frame: dizzy hold, upside-down fall,
    ; a short rest on the ground, then attract.  It lives here in the game
    ; block so no showcase data gap is ever executed.
    LDI G_DEATH
    MOV R2, R0
    LD R3, R2, 0
    AND R3, R3
    JZ no_death
    NOP

    ; a keyboard key still works while dead: Q quits immediately
    LDI 4                      ; BIOS getch decodes the raw event
    SWI
    SMV R1, AR0
    LSI R0, -1
    CMP R1, R0
    JZ death_state
    NOP
    LDI 0xDF
    MOV R3, R0
    AND R1, R3
    LDI 0x51
    MOV R3, R0
    CMP R1, R3
    JZ key_quit
    NOP

death_state:
    ; 1 = dizzy, 2 = falling, 3 = resting on the ground
    LDI G_DEATH
    MOV R2, R0
    LD R3, R2, 0
    SUB R3, 2
    JZ death_fall
    NOP
    SUB R3, 1
    JZ death_rest
    NOP
    LD R3, R2, 1               ; dizzy timer
    SUB R3, 1
    ST R3, R2, 1
    JZ death_drop
    NOP
    LDI play_loop
    MOV PC, R0
    NOP
death_drop:
    LSI R3, 2
    ST R3, R2, 0

death_fall:
    ; fixed fast fall; the OAM vflip already turned the bird over
    LDI G_BIRD_Y
    MOV R4, R0
    LD R5, R4, 0
    ADD R5, 6
    ST R5, R4, 0
    LDI 300
    MOV R3, R0
    CMP R3, R5
    JC death_land
    NOP
    LDI play_loop
    MOV PC, R0
    NOP

death_land:
    LDI 300
    MOV R5, R0
    ST R5, R4, 0
    LDI 45
    MOV R5, R0
    LDI G_DEATH_TIMER
    MOV R3, R0
    ST R5, R3, 0
    LSI R3, 3
    LDI G_DEATH
    MOV R2, R0
    ST R3, R2, 0
    LDI play_loop
    MOV PC, R0
    NOP

death_rest:
    LD R3, R2, 1
    SUB R3, 1
    ST R3, R2, 1
    JZ death_end
    NOP
    LDI play_loop
    MOV PC, R0
    NOP
death_end:
    LDI attract_start
    MOV PC, R0
    NOP

no_death:

    LDI G_WORLD
    MOV R2, R0
    LD R3, R2, 0
    ADD R3, 1
    ST R3, R2, 0
    MOV R1, R3
    LSI R4, 15
    AND R1, R4
    AND R1, R1
    JNZ scroll_now
    NOP
    ; Wrap frame: keep the OLD scroll until the back page is fully drawn.
    ; Otherwise the scroll and the page swap can latch on different frames
    ; and the whole map jumps 16 px for one frame.
    LDI wrap_draw
    MOV PC, R0
    NOP
scroll_now:
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 4
    STS R1, ES, R2
    LDI play_no_swap
    MOV PC, R0
    NOP

wrap_draw:
    ; Double buffer: draw the next 16-pixel slice into the back page, then
    ; ask for it to be displayed at the next frame boundary. The front page
    ; stays live, so the redraw cannot tear.
    ;   page register = (front << 1) | back
    LDI G_FRONT
    MOV R2, R0
    LD R3, R2, 0
    SL R3, 1
    LDI G_BACK
    MOV R2, R0
    LD R4, R2, 0
    OR R3, R4
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 8
    STS R3, ES, R2
    ; origin = the world this slice starts at
    LDI G_WORLD
    MOV R2, R0
    LD R3, R2, 0
    LDI G_ORIGIN
    MOV R5, R0
    ST R3, R5, 0
    LDI G_DRAW_ORIGIN
    MOV R5, R0
    ST R3, R5, 0
    LDI draw_map
    MOV R4, R0
    LINK
    JMP R4
    NOP
    ; New scroll 0, written here so it latches together with the page swap.
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 4
    LSI R3, 0
    STS R3, ES, R2
    ; page register = (back << 1) | back: display and write the new page
    LDI G_BACK
    MOV R2, R0
    LD R4, R2, 0
    MOV R3, R4
    SL R3, 1
    OR R3, R4
    LDI 0x7900
    MOV R0, R0 << 1
    MVS ES, R0
    LSI R2, 8
    STS R3, ES, R2
    ; front = back; back = 1 - back
    LDI G_FRONT
    MOV R2, R0
    ST R4, R2, 0
    LSI R3, 1
    SUB R3, R4
    LDI G_BACK
    MOV R2, R0
    ST R3, R2, 0

play_no_swap:
    ; fall through: the shared input check below handles S2 and the UART
play_check_button:
    LDI 0x7802
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x26
    MOV R2, R0
    LDS R1, ES, R2             ; 0xF0066: b2 S2, b1 frame
    ; S2 is a level: turn it into a one-frame pulse so a held button gives one
    ; flap, not a continuous climb. Keyboard bytes stay one flap per byte.
    LDI s2_edge
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI 0x04
    MOV R3, R0
    AND R1, R3
    JNZ play_input
    NOP
    ; BIOS getch (f4) decodes the raw FIFO event and is non-blocking.
    LDI 4
    SWI
    SMV R1, AR0
    LSI R0, -1
    CMP R1, R0
    JZ play_no_key
    NOP
    ; Q/q exits. Every other key takes the flap branch.
    LDI 0xDF
    MOV R3, R0
    AND R1, R3
    LDI 0x51
    MOV R3, R0
    CMP R1, R3
    JZ key_quit
    NOP
play_input:
    LDI 0
    MOV R11, R0                ; R11: manual mode (no autopilot)
    LSI R3, 6
    LDI G_FLAP_TIMER
    MOV R2, R0
    ST R3, R2, 0               ; one key = ~6 frames of flap
    ; Make the non-quit path a TAKEN branch: a register jump after a
    ; not-taken JZ following the data read was not working.
    LSI R3, 1
    AND R3, R3
    JNZ do_flap
    NOP
key_quit:
    LDI exit_showcase
    MOV PC, R0
    NOP
do_flap:
    LDI SFX_FLAP
    MOV R1, R0
    LDI 4                      ; a short wing flutter, not a long tone
    MOV R2, R0
    LDI 9
    SWI
    LDI play_step
    MOV PC, R0
    NOP

play_no_key:
    AND R11, R11
    JZ play_step
    NOP
    LDI autopilot
    MOV R4, R0
    LINK
    JMP R4
    NOP

play_step:
    LDI physics_step
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI pipes_step
    MOV R4, R0
    LINK
    JMP R4
    NOP
    LDI G_TMP
    MOV R2, R0
    LD R1, R2, 0
    AND R1, R1
    JZ play_alive
    NOP
    LSI R3, 0
    LDI G_BIRD_VY
    MOV R2, R0
    ST R3, R2, 0
    LDI G_FLAP_TIMER
    MOV R2, R0
    ST R3, R2, 0
    LSI R3, 1
    LDI G_DEATH
    MOV R2, R0
    ST R3, R2, 0
    LDI 30
    MOV R3, R0
    LDI G_DEATH_TIMER
    MOV R2, R0
    ST R3, R2, 0
    LDI SFX_DEATH
    MOV R1, R0
    LDI 30
    MOV R2, R0
    LDI 9
    SWI
    LDI play_loop
    MOV PC, R0

play_alive:
    LDI play_loop
    MOV PC, R0
    NOP

; =====================================================================
; Cloud sprites
; =====================================================================
; Four 32x32 clouds at half the pipe speed.  They are behind-sprites, so the
; tilemap (pipes, ground) occludes them and they only show against the sky.
; OAM slots 1..4; slot 0 is the bird.
;
; w0 = behind | enable | xsign | x[9:0]
; w1 = group 2 | y[9:0]
; The x sign bit is w0[10], which the sprite engine needs to clip a sprite
; that crosses the left edge (0 -> right, 1 -> negative).
set_clouds:
    LDI 0x7B00
    MOV R0, R0 << 1
    MVS ES, R0
    LDI 0x6200
    MOV R0, R0 << 1
    MOV R9, R0
    SL R9, 1                   ; 0x8800 = behind | enable
    LDI G_WORLD
    MOV R2, R0
    LD R8, R2, 0
    SR R8, 1                   ; clouds run at half the world speed
    LSI R6, 0                  ; cloud index
    LSI R7, 2                  ; OAM word of sprite 1
sc_loop:
    LDI G_CLOUD_X
    MOV R2, R0
    ADD R2, R6
    LD R3, R2, 0               ; cloud world base
    MOV R5, R3
    SUB R5, R8                 ; screen x
    MOV R4, R5
    LDI 32
    MOV R1, R0
    ADD R4, R1                 ; screen + 32, negative when fully off the left
    JNN sc_keep
    NOP
    LDI 800
    MOV R4, R0
    ADD R3, R4                 ; base += 800
    ST R3, R2, 0
    ADD R5, R4                 ; screen x += 800
sc_keep:
    LDI cloud_y
    MOV R4, R0
    ADD R4, R6
    LDS R4, DS, R4             ; sprite y
    LDI 0x1000
    MOV R3, R0
    OR R4, R3                  ; group 2 << 11
    LSI R1, 0                  ; xsign flag
    MOV R3, R5
    AND R3, R3
    JNN sc_pos
    NOP
    LDI 0x0400
    MOV R1, R0                 ; negative x
sc_pos:
    LDI 0x3FF
    MOV R3, R0
    AND R5, R3                 ; x[9:0]
    OR R5, R9                  ; behind | enable
    OR R5, R1                  ; negative x
    STS R5, ES, R7
    ADD R7, 1
    STS R4, ES, R7
    ADD R7, 1
    ADD R6, 1
    LSI R3, 4
    CMP R6, R3
    JNZ sc_loop
    NOP
    JMP LR
    NOP

; =====================================================================
; Physics / pipes / autopilot
; =====================================================================
physics_step:
    LDI G_BIRD_VY
    MOV R2, R0
    LD R1, R2, 0
    LDI 16
    MOV R3, R0
    ADD R1, R3
    LDI 384
    MOV R3, R0
    CMP R3, R1
    JC physics_max
    NOP
    LDI physics_after_gravity
    MOV PC, R0
    NOP
physics_max:
    MOV R1, R3
physics_after_gravity:
    ; G_FLAP_TIMER is the whole flap request: the key and the autopilot arm it,
    ; and each frame here spends one.  It used to be a register, but R10 is
    ; scratch for the draw helpers and a stale value meant a flap every frame.
    LDI G_FLAP_TIMER
    MOV R3, R0
    LD R4, R3, 0
    AND R4, R4
    JZ physics_no_flap
    NOP
    SUB R4, 1
    ST R4, R3, 0
physics_flap_now:
    LDI 0x7F40
    MOV R0, R0 << 1
    MOV R1, R0
physics_no_flap:
    ST R1, R2, 0
    MOV R3, R1
    SRA R3, 8
    ; A light bird gets a little more lift and falls a little less; a heavy
    ; bird the reverse.  R3 is the signed per-frame dy; the helper adjusts it
    ; in place and returns through pw_ret (no LINK: physics_step's LR owns the
    ; return to the caller).
    LDI physics_weight
    MOV PC, R0
    NOP
pw_ret:
    LDI G_BIRD_Y
    MOV R4, R0
    LD R5, R4, 0
    ADD R5, R3
    JN physics_floor
    NOP
    ST R5, R4, 0
    LDI 300
    MOV R3, R0
    CMP R3, R5
    JC physics_hit
    NOP
    JMP LR
    NOP
physics_floor:
    LSI R5, 0
    ST R5, R4, 0
    LSI R1, 0
    ST R1, R2, 0
    JMP LR
    NOP
physics_hit:
    LSI R3, 1
    LDI G_TMP
    MOV R2, R0
    ST R3, R2, 0
    JMP LR
    NOP

pipes_step:
    LSI R6, 0
pipe_step_loop:
    LDI G_PIPE_X
    MOV R2, R0
    ADD R2, R6
    LDS R8, DS, R2
    LDI G_PIPE_GAP
    MOV R2, R0
    ADD R2, R6
    LDS R9, DS, R2
    LDI G_WORLD
    MOV R2, R0
    LD R3, R2, 0
    MOV R4, R8
    LDI 32
    MOV R5, R0
    ADD R4, R5
    CMP R4, R3
    JC pipe_step_recycle
    NOP

    CMP R8, R3
    JC pipe_step_next
    NOP
    MOV R4, R8
    SUB R4, R3
    LDI 76
    MOV R5, R0
    CMP R4, R5
    JC pipe_step_next
    NOP
    LDI 124
    MOV R5, R0
    CMP R5, R4
    JC pipe_step_next
    NOP

    MOV R5, R9
    SL R5, 4
    MOV R4, R9
    SUB R5, R4
    LDI G_BIRD_Y
    MOV R2, R0
    LD R4, R2, 0
    CMP R4, R5
    JC pipe_step_hit
    NOP
    MOV R5, R9
    ADD R5, 6
    MOV R4, R5
    SL R4, 4
    SUB R4, R5
    MOV R2, R4
    LDI G_BIRD_Y
    MOV R5, R0
    LD R5, R5, 0
    LDI 24
    ADD R5, R0
    CMP R2, R5
    JC pipe_step_hit
    NOP
    LDI pipe_step_next
    MOV PC, R0
    NOP

pipe_step_recycle:
    LDI G_NEXT_PIPE
    MOV R2, R0
    LD R4, R2, 0
    MOV R8, R4
    LDI 192
    MOV R5, R0
    ADD R4, R5
    ST R4, R2, 0
    LDI G_PIPE_X
    MOV R2, R0
    ADD R2, R6
    ST R8, R2, 0
    MOV R4, R8
    SR R4, 6
    LSI R5, 7
    AND R4, R5
    ADD R4, 6
    MOV R9, R4
    LDI G_PIPE_GAP
    MOV R2, R0
    ADD R2, R6
    ST R9, R2, 0
    LDI pipe_step_next
    MOV PC, R0
    NOP

pipe_step_hit:
    LSI R4, 1
    LDI G_TMP
    MOV R2, R0
    ST R4, R2, 0
pipe_step_next:
    ADD R6, 1
    LSI R3, 4
    CMP R6, R3
    JNZ pipe_step_loop
    NOP
    JMP LR
    NOP

autopilot:
    LSI R0, -1
    MOV R7, R0
    LDI 180
    MOV R8, R0
    LSI R6, 0
auto_loop:
    LDI G_PIPE_X
    MOV R2, R0
    ADD R2, R6
    LDS R9, DS, R2
    LDI G_WORLD
    MOV R2, R0
    LD R10, R2, 0
    CMP R9, R10
    JC auto_next
    NOP
    MOV R2, R9
    SUB R2, R10
    CMP R2, R7
    JNC auto_next
    NOP
    MOV R7, R2
    LDI G_PIPE_GAP
    MOV R3, R0
    ADD R3, R6
    LDS R4, DS, R3
    MOV R8, R4
    SL R8, 4
    SUB R8, R4
    LDI 33
    MOV R3, R0
    ADD R8, R3
auto_next:
    ADD R6, 1
    LSI R3, 4
    CMP R6, R3
    JNZ auto_loop
    NOP
    LDI G_BIRD_Y
    MOV R2, R0
    LD R1, R2, 0
    CMP R1, R8
    JC auto_no_flap
    NOP
    ; same lift as a key tap: six more frames of flap, so the autopilot
    ; corrects in one gentle hop instead of a one-frame twitch
    LSI R3, 6
    LDI G_FLAP_TIMER
    MOV R2, R0
    ST R3, R2, 0
    JMP LR
    NOP
auto_no_flap:
    JMP LR
    NOP

; =====================================================================
; Exit / restore
; =====================================================================
exit_showcase:
    ; reset the whole D16D scene: palette, tilemap, controls and OAM
    LDI 25
    SWI
    ; stop sound effects, FIFO, sample window and the audio IRQ as well
    LDI 26
    SWI
    LDI flappy_ret10
    MOV R2, R0
    LD R10, R2, 0
    LDI flappy_ret11
    MOV R2, R0
    LD R11, R2, 0
    JML R10
    NOP

; =====================================================================
; Per-bird weight helpers, in the freed colour-demo block (0x400..0x4D4).
; R3 is the signed per-frame dy from physics_step.  Red (0) is the reference;
; Purple (1) falls 0.9x and lifts 1.1x; Yellow (2) falls 1.1x and lifts 0.9x.
; =====================================================================
.org 0x400
weight_init:
    LDI G_BIRD_COLOR
    MOV R2, R0
    ST R1, R2, 0
    ; The selected page is loaded at groups 0..7, so the absolute OAM group
    ; base is always 0.
    LSI R2, 0
    LDI G_BIRD_GROUP
    MOV R3, R0
    ST R2, R3, 0
    LSI R3, 0
    LDI G_FALL_TICK
    MOV R2, R0
    ST R3, R2, 0
    LDI G_FLAP_TICK
    MOV R2, R0
    ST R3, R2, 0
    JMP LR
    NOP

.org 0x420
physics_weight:
    LDI G_BIRD_COLOR
    MOV R6, R0
    LD R7, R6, 0
    AND R7, R7
    JZ pw_done
    NOP
    MOV R6, R3
    AND R6, R6
    JN pw_flap
    NOP
    JZ pw_done
    NOP
    ; fall: one pixel, but every tenth fall frame Purple drops one less and
    ; Yellow one more.
    LDI G_FALL_TICK
    MOV R8, R0
    LD R9, R8, 0
    ADD R9, 1
    LDI 10
    MOV R5, R0             ; R5: cadence limit
    CMP R9, R5
    JC pw_fall_store
    NOP
    LSI R9, 0
    LSI R5, 1
    CMP R7, R5
    JNZ pw_fall_heavy
    NOP
    SUB R3, R5
    LDI pw_fall_store
    MOV PC, R0
    NOP
pw_fall_heavy:
    ADD R3, R5
pw_fall_store:
    ST R9, R8, 0
    LDI pw_done
    MOV PC, R0
    NOP
pw_flap:
    ; flap: -2 pixels, but every fifth flap frame Purple gets one more and
    ; Yellow one less.
    LDI G_FLAP_TICK
    MOV R8, R0
    LD R9, R8, 0
    ADD R9, 1
    LSI R5, 5
    CMP R9, R5
    JC pw_flap_store
    NOP
    LSI R9, 0
    LSI R5, 1
    CMP R7, R5
    JNZ pw_flap_heavy
    NOP
    SUB R3, R5
    LDI pw_flap_store
    MOV PC, R0
    NOP
pw_flap_heavy:
    ADD R3, R5
pw_flap_store:
    ST R9, R8, 0
pw_done:
    LDI pw_ret
    MOV PC, R0
    NOP

; S2 edge: R1 is the 0xF0066 status.  Keep bit 2 only on a 0 -> 1 press and
; remember the level in G_BTN_HOLD.  Called from play_check_button.
.org 0x490
s2_edge:
    LDI 4
    MOV R3, R0
    AND R3, R1             ; current S2
    LDI G_BTN_HOLD
    MOV R2, R0
    LD R5, R2, 0           ; previous
    ST R3, R2, 0
    CMP R3, R5
    JZ s2_edge_off         ; still held or still released
    NOP
    AND R3, R3
    JZ s2_edge_off         ; released
    NOP
    JMP LR                 ; new press: leave bit 2 set
s2_edge_off:
    LDI 0xFB
    MOV R2, R0
    AND R1, R2             ; clear bit 2
    JMP LR
    NOP


; Copy one 32x32 bird page from DS:FLAPPY_SPR_PACK + R1*2048 to sprite groups
; 0..7. R1 is the colour (0 red, 1 purple, 2 yellow); R1 survives.
.org 0x0E80
bird_page_copy:
    MOV R3, R1
    SL R3, 11                  ; 2,048 words per page
    LDI FLAPPY_SPR_PACK
    ADD R3, R0
    LSI R4, 0
    LDI 0x7A00
    MOV R0, R0 << 1
    MVS ES, R0
    LDI FLAPPY_SPR_PAGE_WORDS
    MOV R5, R0
bird_page_copy_loop:
    LDS R0, DS, R3
    STS R0, ES, R4
    ADD R3, 1
    ADD R4, 1
    SUB R5, 1
    JNZ bird_page_copy_loop
    NOP
    JMP LR
    NOP
