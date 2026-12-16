\ forth/start-tail.fth - the boot path manager and snapshot baseline.
\
\ `start-mode` is the first line of forth/start.fth:
\   0 base only, 1 Forth, 2 Forth+Asm, 3 Lila.
\ The manager runs at the end of the start chain, after dict and bx are
\ defined. The marker block sets snapshot-base after every word that must not
\ be part of the boot-dict snapshot; the boot-dict chain covers base only.

: start-path ( -- )
  s" boot-dict" load-dict if -1 boot-loaded ! then
  boot-loaded @ 0= if
    s" base" need
    snapshot-init @ ?dup if execute then
  then
  0 boot-loaded !
  start-mode 1 = if util-load then
  start-mode 2 = if util-load asm-load then
  start-mode 3 = if
    s" lila-dict" load-dict 0= if s" lila" need then
    s" lila" evaluate
  then
  0xFA20 @ ?dup if
    dup 128 u< if 0xFA22 swap evaluate then
  then ;

marker snapshot-marker
' snapshot-marker 1 cells + @ snapshot-head-cell !
here snapshot-base !
snapshot-head-cell @ @ snapshot-prior-head !
