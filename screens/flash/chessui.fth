\ chessui.fth - tile GUI front end for the chess slice.
\ Load with:  s" chessui" need   then run: chessui
\
\ First cut: art install + static chrome + the engine's start board.
\ The cursor sprite, transcript, clock and sound follow in later stages.
\ NEED is re-entrant now, so this slice pulls in its own engine and art pack;
\ the nested loads put this slice's text back before the next line runs.
s" chess" need
s" chessui-art" need

variable cui-file   variable cui-rank   variable cui-tone   variable cui-table
variable cui-row    variable cui-col    variable cui-r      variable cui-c
variable cui-slot   variable cui-col2
variable cui-ta     variable cui-tu     variable cui-tr     variable cui-tc
variable cui-tp
variable cui-fr     variable cui-fc0    variable cui-fc1    variable cui-fp
variable cui-ar     variable cui-ac0    variable cui-ac1    variable cui-at
variable cui-hl     variable cui-hr     variable cui-hc
variable cui-dtop   variable cui-dbot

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

: cui-value# ( v -- n )
  dup 0= if drop 0 exit then
  dup 0x80 and if 0x7f and 6 + then ;

: cui-square ( file rank -- )
  cui-rank ! cui-file !
  cui-rank @ 0x10 * cui-file @ + 0x22 + bp0 + c@
  cui-value#
  cui-file @ cui-rank @ cui-dark? if 1 else 0 then
  swap 2* + 8 * cells chess-cells 1 cells + + cui-table !
  2 0 do
    i cui-r !
    4 0 do
      i cui-c !
      cui-table @ cui-r @ 4 * cui-c @ + cells + @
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
    25 i 2* + cui-hl !
    cui-hl @ 1+ cui-hr !
    i 4 * 5 + cui-hc !
    cui-hl @ cui-row @ cui-hc @ cui-cell!
    cui-hr @ cui-row @ cui-hc @ 1+ cui-cell!
  loop ;

: cui-ranks ( -- )
  8 0 do
    8 i -
    dup 242 + cui-dtop !
    234 + cui-dbot !
    i 2* 3 + cui-row !
    cui-dtop @ cui-row @ 3 cui-cell!
    cui-dbot @ cui-row @ 1+ 3 cui-cell!
    cui-dtop @ cui-row @ 36 cui-cell!
    cui-dbot @ cui-row @ 1+ 36 cui-cell!
  loop ;

\ ---- chrome --------------------------------------------------------------
: cui-credit ( -- )
  s" Chess: Lennart Benschop & Jeff Fox / DeepForth port and GUI: DeepSeek"
  cui-tu ! cui-ta !
  23 cui-tr !
  80 cui-tu @ - 2 / cui-tc !
  0 cui-tp !
  cui-ta @ cui-tu @ cui-tr @ cui-tc @ cui-tp @ cui-type! ;

: cui-status ( -- )
  start c@ if s" White to move" else s" Black to move" then
  21 2 1 cui-type! ;

: cui-text ( -- )
  s" Deep16 Chess" 0 2 0 cui-type!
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
  cui-text ;

: cui-draw ( -- )
  0xF000 seg-base!
  cui-chrome
  cui-board
  cui-headers 2
  cui-headers 19
  cui-ranks
  cui-text ;

\ ---- engine hooks --------------------------------------------------------
: cui-color ( -- ) 1 compcolor ! ;
: cui-level ( -- ) 2 playlevel ! ;

' cui-draw is draw-board
' cui-color is ask-color
' cui-level is ask-level

: chessui-draw ( -- )
  cls
  chess-palette
  chess-art-install
  init
  cui-draw ;

: chessui ( -- )
  chessui-draw
  begin
    key
    dup [char] q = swap [char] Q = or
  until drop ;
