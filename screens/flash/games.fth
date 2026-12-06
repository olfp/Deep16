\ screens/flash/games.fth - the flash games menu.
\
\ Loaded on demand with `s" games" need`. Every type-4 slice whose directory
\ flags carry the game bit is listed; the menu numbers them in directory order
\ and runs the selected slice with `slice-run`. A game returns to this menu, and
\ 0 returns to the boot menu. `games-marker` lets boot-load remove the whole
\ module again by executing the marker xt in `game-mark`, so a following Asm or
\ Lila DICT delta still starts at the post-boot `here`.
\
\ A game is a type-4 binary slice; its payload is
\   cell 0  magic 'D16B' (0xD16B)
\   cell 1  format version (1)
\   cell 2  entry offset inside the load segment (must be 0 today)
\   cell 3  word count of the block
\   cell 4  load segment
\   cell 5+ the block words
\ Continuations are a raw payload and linked, so a game may span any number of
\ 4 KB slices. game-load copies the block into its segment and answers the
\ segment; slice-run far-calls the entry and returns to the interpreter. The
\ game itself copies the tile pack at 0x1000 into the tile bank on entry.

marker games-marker
0x0200 constant game-flag
variable game-count drop
variable game-sel drop
create game-name 12 cells allot

: game? ( e -- f )
  @ dup 0xff and 4 = swap game-flag and 0<> and ;
: .gname ( e -- ) .name ;

\ List the game-flagged entries. `slice` returns the directory at its first
\ entry, so no header offset is added.
: games-list ( -- )
  cls
  cr ." Games:" cr
  0 game-count !
  0 slice 255 0 do
    dup i 8 * cells +                 ( base e )
    dup game? if
      game-count @ 1+ dup game-count !
      ."  " . ."  " dup .gname cr
    then drop
  loop drop ;

\ The address of the nth game entry, or 0. n is 1-based in the menu.
: game-entry ( n -- e|0 )
  0 game-count ! 0 game-sel !
  0 slice 255 0 do
    dup i 8 * cells +                 ( n base e )
    dup game? if
      game-count @ 1+ game-count !
      game-count @ 3 pick = if dup game-sel ! then
    then drop
  loop 2drop game-sel @ ;

\ Copy the 12-byte name out of the directory and unpack it to one character
\ per cell, which is what slice-run/find compare.
: game-copy ( e -- )
  2 cells + game-name 6 unpack ;

: game-run ( n -- )
  game-entry dup 0= if drop ." game: not found" cr exit then
  game-copy
  game-name 12 slice-run ;

: games-menu ( -- )
  begin
    games-list
    ." 0: back; game? "
    key
    dup 0x30 = if drop exit then
    dup 0x31 0x39 within if 0x31 - 1+ game-run else drop then
  again ;

' games-marker game-mark !
