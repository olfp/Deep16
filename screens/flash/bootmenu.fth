\ screens/flash/bootmenu.fth - the one-line boot question.
\
\ Loaded by `boot-menu`, answered by `boot-ask`, and then removed again by
\ executing the marker xt it leaves in `boot-mark`. That keeps the question's
\ dictionary cost out of the Lila and Asm DICT deltas.
marker bootmenu-marker
0xF0066 constant boot-status
variable boot-frame drop
variable boot-count drop
variable boot-loop drop

\ Drain keys queued behind the menu key (a trailing Enter, typematic repeats).
\ The bound keeps a console whose key? is stuck from hanging the boot.
: boot-key? ( -- f )
  0xF000 seg-base!
  0xF0060 es@ 1 and 0<> ;
: boot-flush ( -- ) 16 0 do boot-key? if key drop then loop ;

\ Return the pressed key, or 0 for 0/Enter/timeout. The 5-second wait counts the
\ 0xF0066 frame toggle; a board without the status word (simulator/IDE) skips
\ the wait so its boot stays fast. The loop cap makes a stuck clock harmless.
: boot-key ( -- c )
  psram? 0= if 0 exit then
  0xF000 seg-base!
  boot-status es@ boot-frame !
  boot-frame @ 0= boot-frame @ 0xFFFF = or if
    boot-status es@ boot-frame !
    boot-frame @ 0= boot-frame @ 0xFFFF = or if 0 exit then
  then
  boot-key? if key dup 13 = over 0x30 = or if drop 0 then exit then
  0 boot-count ! 0 boot-loop !
  begin
    boot-key? if key dup 13 = over 0x30 = or if drop 0 then exit then
    boot-status es@ 2 and
    boot-frame @ 2 and <>
    if boot-status es@ boot-frame ! boot-count @ 1+ boot-count ! then
    boot-loop @ 1+ dup boot-loop ! 5000 > if 0 exit then
    boot-count @ 299 > if 0 exit then
  again ;

: boot-start ( -- )
  ." Starting "
  boot-choice @
  case
    1 of ." Forth+Asm" endof
    2 of ." Lila" endof
    3 of ." Games" endof
    ." Forth"
  endcase
  cr ;

: boot-ask ( -- )
  0 boot-choice !
  cr ." 0: Forth; 1: Forth+Asm; 2: Lila; 3: Games." cr
  boot-key
  boot-flush
  case
    49 of 1 boot-choice ! endof
    50 of 2 boot-choice ! endof
    51 of 3 boot-choice ! endof
  endcase
  boot-start ;

' bootmenu-marker boot-mark !
