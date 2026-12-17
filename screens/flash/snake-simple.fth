\ screens/flash/snake-simple.fth - Snake (phase 0 / POC), Forth.
\ Load: s" snake-simple" need   then run: snake
\ Board: 80x24 cells, 8x15 px each. One "double tile" = 2 cells (16x15 px).
\ Playfield: 38x22 double tiles inside a 1-double-tile border.
\
\ Keys: WASD / Ctrl-B/F/P/N to steer, Q to quit.

82 constant stride
4096 constant map-base
1 constant oy
2 constant ox
38 constant pw
22 constant ph

96 constant t-empty
97 constant t-border
98 constant t-body
99 constant t-head
100 constant t-food

variable dir      0 dir !
variable ndir     0 ndir !
variable slen     0 slen !
variable shead    0 shead !
variable stail    0 stail !
variable grow     0 grow !
variable foodx    0 foodx !
variable foody    0 foody !
variable score    0 score !
variable alive    0 alive !
variable seed     12345 seed !
variable nx       0 nx !
variable ny       0 ny !
variable tbase    0 tbase !
variable dtx     0 dtx !
variable dty     0 dty !
variable dtt     0 dtt !
variable cx      0 cx !
variable cy      0 cy !
variable si      0 si !
variable rowy    0 rowy !
variable lastf   0 lastf !

create sx 840 cells allot
create sy 840 cells allot

: rnd ( -- u ) seed @ 25173 * 13849 + dup seed ! 32767 and ;

: >map ( row col -- off ) swap stride * + map-base + ;
: cell! ( val row col -- ) >map scr! ;
: dt! ( tile px py -- )
  oy + dty !  2* ox + dtx !  dtt !
  dtt @ dty @ dtx @ cell!
  dtt @ dty @ dtx @ 1+ cell! ;

\ raw cell coordinates, for the border (it must not follow the playfield offset)
: bt! ( tile px py -- )
  dty !  2* dtx !  dtt !
  dtt @ dty @ dtx @ cell!
  dtt @ dty @ dtx @ 1+ cell! ;

: tword! ( val off -- ) 0x3000 + gfx! ;
: fill-tile ( color idx -- )
  dup 5 lshift tbase ! drop
  dup 4 lshift or dup 8 lshift or dup 12 lshift or
  30 0 do dup tbase @ i + tword! loop
  drop 0 tbase @ 30 + tword!  0 tbase @ 31 + tword! ;

: setup-tiles ( -- )
  0 t-empty  fill-tile
  4 t-border fill-tile
  2 t-body   fill-tile
  5 t-head   fill-tile
  3 t-food   fill-tile ;

: setup-pal ( -- )
  0x0000 0x6090 gfx!
  0x00FF 0x6091 gfx!
  0x0028 0x6092 gfx!
  0x00E0 0x6093 gfx!
  0x0049 0x6094 gfx!
  0x003C 0x6095 gfx!
  0x00F4 0x6096 gfx! ;

: draw-border ( -- )
  pw 2 + 0 do  t-border i 0 bt!  t-border i ph 1+ bt!  loop
  ph 0 do  t-border 0 i 1+ bt!  t-border pw 1+ i 1+ bt!  loop ;

: clear-field ( -- )
  ph 0 do
    i rowy !
    pw 0 do t-empty i rowy @ dt! loop
  loop ;

: snake@ ( i -- x y ) dup cells sx + @ swap cells sy + @ ;
: snake! ( x y i -- ) si ! si @ cells sy + ! si @ cells sx + ! ;
: seg@ ( k -- x y ) stail @ + 840 mod snake@ ;

: occ? ( x y -- f )
  cy ! cx !
  slen @ 0 do
    i seg@ cy @ = swap cx @ = and if -1 unloop exit then
  loop 0 ;

: draw-food ( -- )  t-food foodx @ foody @ dt! ;

: place-food ( -- )
  100 0 do
    rnd pw mod  rnd ph mod
    2dup occ? 0= if foody ! foodx ! draw-food unloop exit then
    2drop
  loop ;

: frame-wait ( -- )
  0xF000 seg-base!
  0x0066 es@ lastf !
  begin 0x0066 es@ lastf @ <> until ;

: wait-frames ( n -- ) 0 do frame-wait loop ;

: turn ( d -- )
  dup dir @ 2 + 3 and <> if ndir ! else drop then ;

: read-input ( -- )
  begin key? while
    key
    dup 0x51 = over 0x71 = or if drop 0 alive ! else
    dup 0x41 = over 0x61 = or if drop 2 turn else
    dup 0x44 = over 0x64 = or if drop 0 turn else
    dup 0x57 = over 0x77 = or if drop 3 turn else
    dup 0x53 = over 0x73 = or if drop 1 turn else
    dup 0x02 = if drop 2 turn else
    dup 0x06 = if drop 0 turn else
    dup 0x10 = if drop 3 turn else
    dup 0x0E = if drop 1 turn else
    drop
    then then then then then then then then then
  repeat ;

: step-head ( -- )
  shead @ snake@ ny ! nx !
  ndir @ dir !
  dir @ 0 = if nx @ 1+ nx ! then
  dir @ 1 = if ny @ 1+ ny ! then
  dir @ 2 = if nx @ 1- nx ! then
  dir @ 3 = if ny @ 1- ny ! then ;

: hit-wall? ( -- f ) nx @ 0 pw within 0= ny @ 0 ph within 0= or ;

: step ( -- )
  step-head
  hit-wall? if 0 alive ! exit then
  nx @ ny @ occ? if 0 alive ! exit then
  t-body shead @ snake@ dt!
  nx @ ny @ shead @ 1+ 840 mod dup shead ! snake!
  t-head nx @ ny @ dt!
  grow @ 0> if -1 grow +! 1 slen +!
  else
    t-empty stail @ snake@ dt!
    stail @ 1+ 840 mod stail !
  then
  nx @ foodx @ = ny @ foody @ = and if
    1 score +! 2 grow +! place-food
  then ;

: init-snake ( -- )
  3 slen ! 0 stail ! 0 grow ! 0 score ! 1 alive !
  0 dir ! 0 ndir !
  17 11 0 snake!
  18 11 1 snake!
  19 11 2 snake!
  2 shead !
  seed @ 0x0066 es@ xor 0x00B6 gfx@ xor seed ! ;

: draw-snake ( -- )
  slen @ 0 do t-body i seg@ dt! loop
  t-head shead @ snake@ dt! ;

: .game-over ( -- )
  0xF000 seg-base!
  0x8047 12 34 cell! 0x8041 12 35 cell! 0x804D 12 36 cell! 0x8045 12 37 cell!
  0x8020 12 38 cell!
  0x804F 12 39 cell! 0x8056 12 40 cell! 0x8045 12 41 cell! 0x8052 12 42 cell! ;

: snake ( -- )
  cls
  0xF000 seg-base!
  0 0x2006 gfx!
  setup-pal setup-tiles
  clear-field draw-border
  init-snake draw-snake place-food
  begin
    read-input
    alive @ if
      step
      6 wait-frames
    then
    alive @ 0=
  until
  .game-over
  begin key? 0= while frame-wait repeat key drop
  reset-gfx reset-audio cls ;
