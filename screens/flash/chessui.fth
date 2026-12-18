\ chessui.fth - tile GUI front end for the chess slice.
\ Load with:  s" chessui" need   then run: chessui
\
\ M2: the engine hooks own all console I/O; this slice draws the board,
\ transcript and status, and asks for a move with a typed coordinate or a
\ sprite cursor (Enter selects source then destination, Tab scrolls the
\ transcript).  The computer reply, clock and sound follow in later stages.
\ NEED is re-entrant now, so this slice pulls in its own engine.  The GUI
\ art and sound cue data are packed in CHESSUI.BIN and loaded on first use,
\ because the binary reader cannot run inside the streaming text loader.
s" chess" need
decimal

\ ---- CHESSUI.BIN: packed art and sound data (segment 0xD000) -------------
\ Header 9 cells: magic, version, tile/slot/art/cell/hourglass/italic/sound
\ counts.  The offsets below match scripts/make_chessui_bin.mjs.
0xD000 constant chess-seg
0xD16C constant chess-magic
9 constant chess-slots
215 constant chess-art
6807 constant chess-cells
7015 constant chess-hourglass
8039 constant chess-italic
8551 constant chess-sound
variable cui-loaded
: cui-word@ ( off -- n )
  chess-seg seg-base! es@ 0xF000 seg-base! ;
variable cui-prev-dev
: cui-load ( -- )
  cui-loaded @ if exit then
  fat-dev@ cui-prev-dev !
  use-if
  s" chessui.bin" obj-load
  8 <> if ." chessui: bad asset" cr
    cui-prev-dev @ 0= if use-sd then exit then
  0 cui-word@ chess-magic <> if ." chessui: bad pack" cr
    cui-prev-dev @ 0= if use-sd then exit then
  1 cui-word@ 1 <> if ." chessui: bad version" cr
    cui-prev-dev @ 0= if use-sd then exit then
  cui-prev-dev @ 0= if use-sd then
  -1 cui-loaded ! ;

\ ---- art palette and tile installer --------------------------------------
: cui-sa! ( v off -- )
  dup 0x1000 and if
    0x1000 -
    swap
    0x200A gfx@ 0x1000 or 0x200A gfx!
    swap 0x3000 + gfx!
    0x200A gfx@ 0xEFFF and 0x200A gfx!
  else
    0x3000 + gfx!
  then ;

: chess-palette ( -- )
  0x00 0x6090 gfx!
  0x00 0x6091 gfx!
  0x24 0x6092 gfx!
  0x25 0x6093 gfx!
  0x48 0x6094 gfx!
  0x49 0x6095 gfx!
  0x4a 0x6096 gfx!
  0x6d 0x6097 gfx!
  0x6e 0x6098 gfx!
  0x91 0x6099 gfx!
  0x92 0x609a gfx!
  0xb7 0x609b gfx!
  0xdb 0x609c gfx!
  0xff 0x609d gfx!
  0xad 0x609e gfx!
  0xfa 0x609f gfx!
  0xFA 0x6080 gfx!  0x00 0x6081 gfx!
  0xAD 0x6082 gfx!  0xDB 0x6083 gfx! ;

variable cui-dest
variable cui-src
: chess-art-install ( -- )
  cui-load
  206 0 do
    chess-slots i + cui-word@ 32 * cui-dest !
    chess-art i 32 * + cui-src !
    32 0 do
      cui-src @ cui-word@ cui-dest @ i + cui-sa!
      1 cui-src +!
    loop
  loop ;

\ ---- sound cues ----------------------------------------------------------
\ The cue parameters live in CHESSUI.BIN at CHESS-SOUND; the counters and
\ mutable state stay in the dictionary.
variable sound-on?  -1 sound-on? !
variable sfx-done
variable sfx-move-count
variable sfx-error-count
variable sfx-tata-count
variable sfx-phase
variable sfx-freq
variable sfx-samples
variable sfx-span

: sfx-off ( -- ) 0 sfx-ctl! ;

: sfx-sample ( inc -- )
  sfx-phase @ + dup sfx-phase ! 0x8000 and
  if 0x1800 else 0x1800 negate then sfx! ;

: tone ( freq samples -- )
  sfx-samples ! sfx-freq !
  2 sfx-ctl!
  0 sfx-phase !
  sfx-freq @ 65536 21093 */
  sfx-samples @ 0 do dup sfx-sample loop drop
  0 sfx-ctl! ;

: sfx-move ( -- )
  1 sfx-move-count +!
  sound-on? @ if
    cui-load
    chess-sound cui-word@
    chess-sound 1+ cui-word@ tone
  then ;

\ 900 -> 400 Hz over about 70 ms.
: sfx-error ( -- )
  1 sfx-error-count +!
  sound-on? @ if
    cui-load
    chess-sound 2 + cui-word@ sfx-freq !
    chess-sound 3 + cui-word@ sfx-span !
    chess-sound 4 + cui-word@ sfx-samples !
    2 sfx-ctl!
    0 sfx-phase !
    sfx-samples @ 0 do
      sfx-freq @ i sfx-span @ * sfx-samples @ / -
      65536 21093 */
      sfx-sample
    loop
    0 sfx-ctl!
  then ;

\ Two notes, about 250 ms total.
: sfx-tata ( -- )
  1 sfx-tata-count +!
  sound-on? @ if
    cui-load
    chess-sound 5 + cui-word@ chess-sound 6 + cui-word@ tone
    chess-sound 7 + cui-word@ chess-sound 8 + cui-word@ tone
  then ;

variable cui-file   variable cui-rank   variable cui-tone   variable cui-table
variable cui-row    variable cui-col    variable cui-r      variable cui-c
variable cui-slot   variable cui-col2
variable cui-ta     variable cui-tu     variable cui-tr     variable cui-tc
variable cui-tp
variable cui-fr     variable cui-fc0    variable cui-fc1    variable cui-fp
variable cui-ar     variable cui-ac0    variable cui-ac1    variable cui-at
variable cui-hl     variable cui-hr     variable cui-hc
variable cui-dtop   variable cui-dbot
variable cui-lastfrom variable cui-lastto variable cui-drawn?
variable cui-rpair variable cui-sbthumb variable cui-sbtop variable cui-sbmax
variable cui-flip? variable cui-setup-done?
variable cui-efile variable cui-erank
variable clockw variable clockb
variable cui-frame-last variable cui-frame-count variable cui-timeout
variable cui-ct-min variable cui-ct-sec variable cui-clock-col variable cui-clock-pair
variable cui-attract? variable cui-attract-req variable cui-setup-key

\ ---- input, transcript and sprite state -----------------------------------
variable cui-focus          \ 0 = board, 1 = transcript
variable cui-cfile variable cui-crank  \ cursor square (drawing reuses file/rank)
variable cui-scroll         \ transcript rows scrolled back from the newest
variable cui-total          \ plies recorded
variable cui-msrc            \ selected source square offset, 0 = none
variable cui-len            \ coordinate characters entered
variable cui-pending        \ a move was handed to PERSON and not yet accepted
variable cui-msg-a variable cui-msg-u
variable cui-mfrom variable cui-mto
variable cui-ant-phase      \ 1 or 2: which ants group the cursor shows
variable cui-ant-count
variable cui-spr-g
variable cui-thinking? variable cui-think-frame variable cui-think-count
variable cui-pair variable cui-ptop variable cui-mvply
variable cui-nnum variable cui-nrow
create cui-hist 1024 allot   \ 512 plies x (from,to)
create cui-phist 512 allot    \ 512 promotion pieces
create cui-mvbuf 8 allot

\ ---- tilemap / text helpers ---------------------------------------------
: cui-cell! ( tile row col -- ) swap 82 * + 0x1000 + es! ;

: cui-text! ( glyph row col pair -- )
  >r swap 82 * swap + 0x1000 + swap r> 12 lshift 0x8000 or or swap es! ;

: cui-type! ( a u row col pair -- )
  cui-tp ! cui-tc ! cui-tr ! cui-tu ! cui-ta !
  cui-tu @ 0 do
    cui-ta @ i + c@ 32 -
    cui-tr @ cui-tc @ i + cui-tp @ cui-text!
  loop ;

: cui-fill-text ( row c0 c1 pair -- )
  cui-fp ! cui-fc1 ! cui-fc0 ! cui-fr !
  cui-fc1 @ 1+ cui-fc0 @ do
    0 cui-fr @ i cui-fp @ cui-text!
  loop ;

: cui-fill-art ( row c0 c1 tile -- )
  cui-at ! cui-ac1 ! cui-ac0 ! cui-ar !
  cui-ac1 @ 1+ cui-ac0 @ do
    cui-at @ cui-ar @ i cui-cell!
  loop ;

\ ---- board ---------------------------------------------------------------
: cui-dark? ( file rank -- f ) 7 swap - + 1 and 0= ;

\ A flipped board is a 180-degree rotation: display file/rank map to the
\ engine's file/rank with 7-n on both axes.  The mapping is its own inverse.
: cui-flip-coord ( n -- n' ) cui-flip? @ if 7 swap - then ;

: cui-value# ( v -- n )
  dup 0= if drop 0 exit then
  dup 0x80 and if 0x7f and 6 + then ;

: cui-square ( file rank -- )
  cui-load
  cui-rank ! cui-file !
  cui-file @ cui-flip-coord cui-efile !
  cui-rank @ cui-flip-coord cui-erank !
  cui-erank @ 0x10 * cui-efile @ + 0x22 + bp0 + c@
  cui-value#
  cui-efile @ cui-erank @ cui-dark? if 1 else 0 then
  swap 2* + 8 * chess-cells + cui-table !
  2 0 do
    i cui-r !
    4 0 do
      i cui-c !
      cui-table @ cui-r @ 4 * cui-c @ + + cui-word@
      3 cui-rank @ 2* + cui-r @ +
      4 cui-file @ 4 * + cui-c @ +
      cui-cell!
    loop
  loop ;

: cui-board ( -- )
  8 0 do
    i cui-file !
    8 0 do
      i cui-rank !
      cui-file @ cui-rank @ cui-square
    loop
  loop ;

\ ---- labels --------------------------------------------------------------
: cui-headers ( row -- )
  cui-row !
  8 0 do
    i cui-flip? @ if 7 i - then
    25 swap 2* + cui-hl !
    cui-hl @ 1+ cui-hr !
    i 4 * 5 + cui-hc !
    cui-hl @ cui-row @ cui-hc @ cui-cell!
    cui-hr @ cui-row @ cui-hc @ 1+ cui-cell!
  loop ;

: cui-ranks ( -- )
  8 0 do
    cui-flip? @ if i 1+ else 8 i - then
    dup 242 + cui-dtop !
    234 + cui-dbot !
    i 2* 3 + cui-row !
    cui-dtop @ cui-row @ 3 cui-cell!
    cui-dbot @ cui-row @ 1+ 3 cui-cell!
    cui-dtop @ cui-row @ 36 cui-cell!
    cui-dbot @ cui-row @ 1+ 36 cui-cell!
  loop ;

\ ---- transcript ----------------------------------------------------------
: cui-pairs ( -- n ) cui-total @ 1+ 2 / ;

: cui-digit! ( d row col pair -- )
  >r rot 16 + rot rot r> cui-text! ;

: cui-movenum ( n row -- )
  cui-nrow ! cui-nnum !
  cui-nnum @ 10 < if
    0 cui-nrow @ 44 cui-rpair @ cui-text!
    0 cui-nrow @ 45 cui-rpair @ cui-text!
    cui-nnum @ cui-nrow @ 46 cui-rpair @ cui-digit!
  else
    cui-nnum @ 100 < if
      0 cui-nrow @ 44 cui-rpair @ cui-text!
      cui-nnum @ 10 / cui-nrow @ 45 cui-rpair @ cui-digit!
      cui-nnum @ 10 mod cui-nrow @ 46 cui-rpair @ cui-digit!
    else
      cui-nnum @ 100 / cui-nrow @ 44 cui-rpair @ cui-digit!
      cui-nnum @ 10 / 10 mod cui-nrow @ 45 cui-rpair @ cui-digit!
      cui-nnum @ 10 mod cui-nrow @ 46 cui-rpair @ cui-digit!
    then
  then
  [char] . 32 - cui-nrow @ 47 cui-rpair @ cui-text! ;

: cui-coord ( off a -- )
  >r
  dup 0x0f and 2 - [char] A + r@ c!
  dup 4 rshift 2 - [char] 8 swap - r> 1+ c!
  drop ;

: cui-mv-letter ( piece -- c )
  dup 2 = if drop [char] N exit then
  dup 3 = if drop [char] B exit then
  dup 4 = if drop [char] R exit then
  drop [char] Q ;

: cui-mv! ( ply -- a u )
  cui-mvply !
  cui-mvply @ 512 mod 2* cui-hist +
  dup c@ cui-mvbuf cui-coord
  dup 1+ c@ cui-mvbuf 3 + cui-coord
  drop
  [char] - cui-mvbuf 2 + c!
  cui-mvply @ 512 mod cui-phist + c@
  dup if
    [char] = cui-mvbuf 5 + c!
    cui-mv-letter cui-mvbuf 6 + c!
    cui-mvbuf 7
  else drop cui-mvbuf 5 then ;

: cui-hist! ( from to -- )
  cui-total @ 512 mod 2* cui-hist +
  >r
  r@ 1+ c!
  r> c!
  advance c@ cui-total @ 512 mod cui-phist + c! ;

: cui-scrollbar ( -- )
  19 0 do 0 i 3 + 78 0 cui-text! loop
  cui-pairs 0> if
    cui-pairs 19 > if
      cui-pairs 19 - cui-sbmax !
      19 19 * cui-pairs / 1 max cui-sbthumb !
      cui-scroll @ 0 max cui-sbmax min
      cui-sbmax @ swap -
      19 cui-sbthumb @ - *
      cui-sbmax @ / cui-sbtop !
      cui-sbthumb @ 0 do
        0 i cui-sbtop @ + 3 + 78 1 cui-text!
      loop
    else
      19 0 do 0 i 3 + 78 1 cui-text! loop
    then
  then ;

: cui-transcript ( -- )
  19 0 do i 3 + 44 77 0 cui-fill-text loop
  cui-pairs 19 - 0 max
  cui-scroll @ 0 max min cui-scroll !
  cui-pairs 19 - cui-scroll @ - 0 max cui-ptop !
  19 0 do
    cui-ptop @ i + cui-pair !
    cui-pair @ cui-pairs 1- = if 1 else 0 then cui-rpair !
    cui-pair @ 0< 0= cui-pair @ cui-pairs < and if
      cui-pair @ 1+ 3 i + cui-movenum
      cui-pair @ 2* cui-total @ < if
        cui-pair @ 2* cui-mv! 3 i + 49 cui-rpair @ cui-type!
      then
      cui-pair @ 2* 1+ cui-total @ < if
        cui-pair @ 2* 1+ cui-mv! 3 i + 55 cui-rpair @ cui-type!
      then
    then
  loop
  cui-scrollbar ;

\ ---- chrome --------------------------------------------------------------
: cui-credit ( -- )
  s" Chess: Lennart Benschop & Jeff Fox / DeepForth port and GUI: DeepSeek"
  cui-tu ! cui-ta !
  23 cui-tr !
  80 cui-tu @ - 2 / cui-tc !
  0 cui-tp !
  cui-ta @ cui-tu @ cui-tr @ cui-tc @ cui-tp @ cui-type! ;

: cui-message ( a u -- ) cui-msg-u ! cui-msg-a ! ;
: cui-clear-message ( -- ) 0 cui-msg-u ! ;

: cui-status ( -- )
  21 2 37 1 cui-fill-text
  cui-msg-u @ if
    cui-msg-a @ cui-msg-u @ 21 2 1 cui-type! exit
  then
  start c@ if s" White to move" else s" Black to move" then
  21 2 1 cui-type!
  check c@ if s"  Check!" 21 16 1 cui-type! then ;

\ ---- clock ---------------------------------------------------------------
: cui-frame ( -- n )
  0xF000 seg-base!
  0xF0066 es@ 2 and ;

: cui-clock-time ( clock col pair -- )
  cui-clock-pair ! cui-clock-col !
  dup 60 / cui-ct-min !  60 mod cui-ct-sec !
  cui-ct-min @ 10 /     0 cui-clock-col @     cui-clock-pair @ cui-digit!
  cui-ct-min @ 10 mod   0 cui-clock-col @ 1+  cui-clock-pair @ cui-digit!
  [char] : 32 -        0 cui-clock-col @ 2 + cui-clock-pair @ cui-text!
  cui-ct-sec @ 10 /     0 cui-clock-col @ 3 + cui-clock-pair @ cui-digit!
  cui-ct-sec @ 10 mod   0 cui-clock-col @ 4 + cui-clock-pair @ cui-digit! ;

: cui-clock ( -- )
  cui-attract? @ if exit then
  0 56 71 0 cui-fill-text
  start c@ if
    s" W " 0 56 1 cui-type!  clockw @ 58 1 cui-clock-time
    s" B " 0 65 0 cui-type!  clockb @ 67 0 cui-clock-time
  else
    s" W " 0 56 0 cui-type!  clockw @ 58 0 cui-clock-time
    s" B " 0 65 1 cui-type!  clockb @ 67 1 cui-clock-time
  then ;

: cui-clock-tick ( -- )
  cui-attract? @ if exit then
  endf @ 0= if
    cui-frame
    dup cui-frame-last @ <> if
      cui-frame-last !  1 cui-frame-count +!
      cui-frame-count @ 60 < 0= if
        0 cui-frame-count !
        start c@ if clockw @ 1- 0 max clockw ! else clockb @ 1- 0 max clockb ! then
        cui-clock
        clockw @ 0= if 1 cui-timeout ! -1 endf ! then
        clockb @ 0= if 2 cui-timeout ! -1 endf ! then
      then
    else drop then
  then ;

: cui-text ( -- )
  cui-attract? @ if
    s" Auto play - press any key to start" 0 22 1 cui-type!
  else
    s" Deep16 Chess" 0 2 0 cui-type!
    cui-clock
  then
  s" MOVE TRANSCRIPT" 1 44 1 cui-type!
  cui-status
  cui-credit ;

: cui-chrome ( -- )
  \ Dark screen background, then the three light panels.
  24 0 do  i 0 79 1 cui-fill-text  loop
  0 0 79 0 cui-fill-text
  1 0 79 1 cui-fill-text
  21 0 do  i 2 + 43 79 0 cui-fill-text  loop
  23 0 79 0 cui-fill-text
  21 2 41 1 cui-fill-text
  \ Light board frame; board and labels overwrite the inside.
  18 0 do  i 2 + 2 37 49 cui-fill-art  loop
  cui-headers 2
  cui-headers 19
  cui-ranks
  cui-transcript
  cui-text ;

\ The tile console's block cursor is a hardware overlay; the game draws its
\ own cursor, so keep the text cursor off while chessui runs.
: cui-cursor-off ( -- ) 0x2000 gfx@ 0xFFFE and 0x2000 gfx! ;
: cui-cursor-on  ( -- ) 0x2000 gfx@ 1 or     0x2000 gfx! ;

: cui-draw ( -- )
  0xF000 seg-base!
  cui-drawn? @ 0= if
    cui-chrome
    cui-board
    cui-headers 2
    cui-headers 19
    cui-ranks
    cui-text
    -1 cui-drawn? !
  else
    \ After the first frame only the two squares of the last move change.
    cui-lastfrom @ if
      cui-lastfrom @ 0x0f and 2 -  cui-lastfrom @ 4 rshift 2 -  cui-square
      cui-lastto @ 0x0f and 2 -    cui-lastto @ 4 rshift 2 -    cui-square
      0 cui-lastfrom !  0 cui-lastto !
    then
    cui-status
  then
  cui-clock
  cui-cursor-off ;

\ ---- sprite cursor -------------------------------------------------------
\ Groups 0..2 hold a solid border and two dashed (ants) borders.  A sprite
\ pixel index of 0 is transparent; index 1 uses the sprite palette's entry 1.
variable cui-pr variable cui-pc variable cui-bw
variable cui-srow variable cui-sword variable cui-scol variable cui-sg variable cui-sst

: cui-border? ( row col -- f )
  cui-pc ! cui-pr !
  cui-pr @ 30 < 0= if 0 exit then
  cui-pr @ 3 <
  cui-pr @ 27 < 0= or
  cui-pc @ 3 < or
  cui-pc @ 29 < 0= or ;

: cui-on? ( row col -- f )
  cui-border? 0= if 0 exit then
  cui-sst @ 0= if 1 exit then
  cui-pr @ cui-pc @ + cui-sst @ + 7 and 4 < ;

: cui-border-word ( col0 row -- w )
  cui-srow ! cui-scol !
  0 cui-bw !
  4 0 do
    cui-srow @ cui-scol @ i + cui-on? if
      1 i 4 * lshift cui-bw @ or cui-bw !
    then
  loop
  cui-bw @ ;

: cui-spr-clear ( -- )
  8 0 do
    256 0 do
      0 j 256 * i + 0x4000 + gfx!
    loop
  loop ;

: cui-spr-install ( -- )
  cui-spr-clear
  3 0 do
    i cui-sg !  i cui-sst !
    30 0 do
      i cui-srow !
      8 0 do
        i cui-sword !
        cui-sword @ 4 * cui-srow @ cui-border-word
        cui-sg @ 256 *
        cui-srow @ 3 rshift 64 *
        cui-sword @ 1 rshift 16 * +
        cui-srow @ 7 and 2* +
        cui-sword @ 1 and +
        + 0x4000 + gfx!
      loop
    loop
  loop ;

variable cui-hg-src variable cui-hg-dst
: cui-hourglass-install ( -- )
  \ The four frames are packed in CHESSUI.BIN (chess-hourglass), one
  \ 256-word sprite group each: a straight copy into groups 4..7.
  cui-load
  4 0 do
    i 4 + 256 * 0x4000 + cui-hg-dst !
    chess-hourglass i 256 * + cui-hg-src !
    256 0 do
      cui-hg-src @ i + cui-word@
      cui-hg-dst @ i + gfx!
    loop
  loop ;

\ ---- save/restore the text tiles and palette ------------------------------
\ The chess art overwrites the italic text tiles 25..40, the pair 0/1 text
\ palette and the scene/palette set.  Save them before installing the GUI and
\ put them back on exit so the prompt is not left with chess glyphs.
create cui-pal 4 allot
variable cui-scene-save

: cui-save-state ( -- )
  0xF000 seg-base!
  4 0 do 0x6080 i + gfx@ i cells cui-pal + ! loop
  0x200A gfx@ cui-scene-save ! ;

: cui-restore-state ( -- )
  cui-load
  0xF000 seg-base!
  16 0 do
    32 0 do
      chess-italic i 32 * j + + cui-word@
      25 i + 32 * j + 0x3000 + gfx!
    loop
  loop
  4 0 do i cells cui-pal + @ 0x6080 i + gfx! loop
  cui-scene-save @ 0x200A gfx! ;

: cui-sprite-palette ( -- )
  0x00 0x60A0 gfx!
  \ Solid red border: RGB332 0xE0 is red.  Index 0 stays transparent.
  0xE0 0x60A1 gfx!
  \ The hourglass uses sprite index 2, a warm white.
  0xFF 0x60A2 gfx! ;

: cui-scene ( -- )
  \ OAM base and palette set 0; preserve the other control-5 fields.
  0x200A gfx@ 0xF803 and 0x200A gfx! ;

: cui-oam! ( w0 w1 slot -- )
  oam-seg seg-base!
  2* >r
  r@ 1+ es!
  r> es!
  0xF000 seg-base! ;

: cui-show-thinking ( -- )
  584 0x0800 or
  cui-think-frame @ 4 + 11 lshift 32 or
  2 cui-oam! ;

: cui-hide-thinking ( -- )
  cui-thinking? @ if
    0 0 2 cui-oam!
    0 cui-thinking? !
  then ;


: cui-hide-cursor ( -- )
  0 0 0 cui-oam!
  0 0 1 cui-oam! ;

: cui-show-cursor ( group -- )
  cui-spr-g !
  cui-cfile @ 32 * 32 + 0x0800 or
  cui-spr-g @ 11 lshift
  cui-crank @ 30 * 45 + or
  0 cui-oam! ;

: cui-show-src ( -- )
  cui-msrc @ if
    cui-msrc @ 0x0f and 2 - cui-flip-coord 32 * 32 + 0x0800 or
    cui-msrc @ 4 rshift 2 - cui-flip-coord 30 * 45 +
    1 cui-oam!
  then ;

: cui-ants ( -- )
  cui-ant-phase @ 0= if 1 else 2 then
  dup cui-ant-phase ! cui-show-cursor ;

: cui-ant-tick ( -- )
  1 cui-ant-count +!
  \ The key poll is much faster than a frame; 16K polls is a visible step.
  cui-ant-count @ 16383 and 0= if cui-ants then ;

\ ---- move entry ----------------------------------------------------------
: cui-refresh-cursor ( -- )
  cui-msrc @ if cui-ants else 0 cui-show-cursor then ;

: cui-left ( -- )
  cui-focus @ 0= if
    cui-cfile @ 0> if -1 cui-cfile +! then
    cui-refresh-cursor
  then ;

: cui-right ( -- )
  cui-focus @ 0= if
    cui-cfile @ 7 < if 1 cui-cfile +! then
    cui-refresh-cursor
  then ;

: cui-up ( -- )
  cui-focus @ if
    cui-scroll @ 1+ cui-scroll ! cui-transcript
  else
    cui-crank @ 0> if -1 cui-crank +! then
    cui-refresh-cursor
  then ;

: cui-down ( -- )
  cui-focus @ if
    cui-scroll @ 0> if -1 cui-scroll +! then cui-transcript
  else
    cui-crank @ 7 < if 1 cui-crank +! then
    cui-refresh-cursor
  then ;

: cui-tab ( -- )
  cui-focus @ 0= if
    1 cui-focus !  0 0 0 cui-oam!  cui-transcript
  else
    0 cui-focus !  cui-refresh-cursor  cui-transcript
  then ;

: cui-square-off ( file rank -- off )
  cui-flip-coord 0x10 * swap cui-flip-coord + 0x22 + ;

: cui-pick ( -- )
  cui-cfile @ cui-crank @ cui-square-off
  dup bp0 + c@
  dup 0= if drop drop sfx-error exit then
  0x80 and start c@ = if
    cui-msrc ! cui-show-src cui-ants
  else drop sfx-error then ;

: cui-enter ( -- )
  cui-focus @ if exit then
  cui-msrc @ 0= if cui-pick exit then
  \ Destination selected: format the coordinate for PERSON and return.
  cui-msrc @
  cui-cfile @ cui-crank @ cui-square-off
  cui-mto ! cui-mfrom !
  cui-mfrom @ inputbuf cui-coord
  [char] - inputbuf 2 + c!
  cui-mto @ inputbuf 3 + cui-coord
  4 cui-len ! ;

: cui-esc ( -- )
  cui-msrc @ if
    0 cui-msrc !  0 0 1 cui-oam!  0 cui-show-cursor
  then ;

: cui-exit ( -- )
  cui-hide-thinking
  0 sound-on? !
  sfx-off
  cui-restore-state
  reset-gfx
  reset-audio
  cls
  quit ;

: cui-key ( -- c )
  begin
    key? if key exit then
    cui-clock-tick
    endf @ if 0 exit then
    cui-msrc @ if cui-focus @ 0= if cui-ant-tick then then
  again ;

: cui-clear-buf ( -- )
  bl inputbuf c!
  bl inputbuf 1+ c!
  [char] - inputbuf 2 + c!
  bl inputbuf 3 + c!
  bl inputbuf 4 + c! ;

: cui-show-typing ( -- )
  cui-clear-message
  21 2 37 1 cui-fill-text
  inputbuf 5 21 2 1 cui-type! ;

: cui-bufpos ( -- pos )
  cui-len @ 2 < if cui-len @ else cui-len @ 1+ then ;

: cui-put ( c -- )
  cui-bufpos inputbuf + c!
  1 cui-len +!
  cui-show-typing ;

: cui-typed ( c -- )
  cui-focus @ if drop exit then
  dup [char] - = if drop exit then
  upc
  dup [char] A [char] H 1+ within if
    cui-len @ dup 0= swap 2 = or if cui-put else drop then exit
  then
  dup [char] 1 [char] 8 1+ within if
    cui-len @ dup 1 = swap 3 = or if cui-put else drop then exit
  then
  drop ;

: cui-promo? ( c -- f )
  dup [char] Q = over [char] R = or over [char] B = or over [char] N = or
  swap 0x1b = or ;

: cui-ask-promotion ( -- c )
  s" Q R B N" 2 44 1 cui-type!
  begin key upc dup cui-promo? until
  2 44 51 0 cui-fill-text
  dup 0x1b = if drop 0 cui-pending ! 0 sfx-error then ;

: cui-promotion-prompt ( -- ) ;
: cui-promotion-echo ( c -- ) drop ;

: cui-ask-move ( -- )
  cui-pending @ if s" Invalid move" cui-message sfx-error else cui-clear-message then
  0 cui-focus !
  0 cui-msrc !
  0 0 1 cui-oam!
  0 cui-len !
  0 cui-ant-phase !
  cui-clear-buf
  cui-status
  0 cui-show-cursor
  begin
    cui-key
    case
      0x02 of cui-left endof
      0x06 of cui-right endof
      0x10 of cui-up endof
      0x0e of cui-down endof
      0x09 of cui-tab endof
      0x0d of cui-enter endof
      0x0a of cui-enter endof
      0x1b of cui-esc endof
      [char] q of cui-exit endof
      [char] Q of cui-exit endof
      cui-typed 0
    endcase
    endf @ if exit then
    cui-len @ 4 =
  until
  cui-hide-cursor
  cui-pending on ;

\ ---- engine hooks --------------------------------------------------------
: cui-color ( -- ) cui-setup-done? @ 0= if 1 compcolor ! then ;
: cui-level ( -- ) 2 playlevel ! ;

: cui-status-word? ( -- f )
  0xF000 seg-base!
  0xF0066 es@ dup 0= swap 0xFFFF = or 0= ;

: cui-setup-wait ( -- )
  \ 30 s of frame toggles, or a key.  A board without the status word (the
  \ raw simulator) just waits for a key.
  0 cui-frame-last !  0 cui-frame-count !
  begin
    key? if key upc cui-setup-key ! exit then
    cui-status-word? 0= if
      key upc cui-setup-key ! exit
    then
    cui-frame
    dup cui-frame-last @ <> if
      cui-frame-last !  1 cui-frame-count +!
    else drop then
    cui-frame-count @ 1800 < 0= if
      [char] A cui-setup-key ! exit
    then
  again ;

: cui-setup ( -- )
  cls
  0xF000 seg-base!
  cui-cursor-off
  s" DEEP16 CHESS" 8 34 1 cui-type!
  s" Choose your side" 10 31 0 cui-type!
  s" W   White" 12 32 0 cui-type!
  s" B   Black" 13 32 0 cui-type!
  s" R   Random" 14 32 0 cui-type!
  s" A   Attract" 15 32 0 cui-type!
  s" Q   Quit" 16 32 0 cui-type!
  cui-setup-wait
  cui-setup-key @
  dup [char] Q = if cui-restore-state reset-gfx reset-audio cls quit then
  dup [char] A = if -1 cui-attract-req ! -1 cui-setup-done? ! then
  dup [char] W = if 1 compcolor ! 0 cui-flip? ! then
  dup [char] B = if -1 compcolor ! -1 cui-flip? ! then
  dup [char] R = if
    rnd 1 and if 1 compcolor ! 0 cui-flip? ! else -1 compcolor ! -1 cui-flip? ! then
  then
  drop
  -1 cui-setup-done? !
  cui-cursor-off ;

: cui-show-move ( from to -- )
  cui-hide-thinking
  0 0 1 cui-oam!
  0 cui-pending !
  cui-clear-message
  2dup cui-lastto ! cui-lastfrom !
  cui-hist!
  1 cui-total +!
  cui-transcript
  sfx-move ;

: cui-thinking ( -- )
  cui-hide-cursor
  -1 cui-thinking? !
  0 cui-think-frame !
  0 cui-think-count !
  s" Thinking..." cui-message
  cui-status
  cui-show-thinking ;

: cui-thinking-tick ( -- )
  cui-clock-tick
  cui-thinking? @ if
    1 cui-think-count +!
    cui-think-count @ 0x0F and 0= if
      cui-think-frame @ 1+ 3 and cui-think-frame !
      cui-show-thinking
    then
  then ;

: cui-game-over ( -- )
  cui-hide-thinking
  cui-hide-cursor
  cui-timeout @ if
    cui-timeout @ 1 = if s" Time - Black wins" else s" Time - White wins" then
    cui-message
    cui-status
    exit
  then
  check c@ if
    start c@ if s" Checkmate - Black wins" else s" Checkmate - White wins" then
    sfx-done @ 0= if -1 sfx-done ! sfx-tata then
  else
    s" Stalemate"
  then
  cui-message
  cui-status ;

' cui-draw is draw-board
' cui-show-move is show-move
' cui-status is show-status
' cui-ask-move is ask-move
' cui-ask-promotion is ask-promotion
' cui-promotion-prompt is promotion-prompt
' cui-promotion-echo is promotion-echo
' cui-thinking is thinking
' cui-thinking-tick is search-tick
' cui-game-over is game-over
' cui-color is ask-color
' cui-level is ask-level

\ ---- launch --------------------------------------------------------------
: cui-reset ( -- )
  0 cui-focus !
  0 cui-scroll !
  0 cui-total !
  0 cui-msrc !
  0 cui-len !
  0 cui-pending !
  0 cui-msg-u !
  0 cui-ant-phase !
  0 cui-ant-count !
  0 cui-thinking? !
  0 cui-think-frame !
  0 cui-think-count !
  300 clockw !  300 clockb !
  0 cui-frame-last !  0 cui-frame-count !  0 cui-timeout !
  0 cui-attract? !
  0 sfx-done !
  0 sound-on? !
  0 sfx-move-count !  0 sfx-error-count !  0 sfx-tata-count !
  0 0 2 cui-oam!
  0 cui-drawn? !
  0 cui-lastfrom !
  0 cui-lastto !
  cui-flip? @ if 3 else 4 then cui-cfile !
  6 cui-crank ! ;

: chessui-draw ( -- )
  cls
  cui-load
  cui-reset
  cui-save-state
  sprites-off
  cui-scene
  chess-palette
  cui-sprite-palette
  chess-art-install
  cui-spr-install
  cui-hourglass-install
  cui-hide-cursor
  -1 sound-on? !
  init
  cui-draw ;

: cui-attract ( -- )
  -1 cui-attract? !
  cui-reset
  -1 cui-attract? !
  0 sound-on? !
  init
  2 playlevel !
  cui-draw
  begin
    endf @ 0= while
    compmove
    key? if key drop 0 cui-attract? ! exit then
  repeat
  0 cui-attract? ! ;

: chessui ( -- )
  begin
    cui-setup
    chessui-draw
    cui-attract-req @ if
      0 cui-attract-req !
      cui-attract
    else
      begin
        endf @ 0= while
        \ SETMOVE picks PERSON or COMPMOVE from START and COMPCOLOR; the
        \ engine's own dispatcher is the single source of truth.
        setmove
      repeat
      game-over
      begin key dup [char] q = swap [char] Q = or until
      0 sound-on? !
      sfx-off
      cui-restore-state
      reset-gfx
      reset-audio
      cls
      exit
    then
  again ;
