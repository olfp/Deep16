\ dict.fth - load a precompiled dictionary snapshot.
\
\ A snapshot is a fixed-address copy of the dictionary above `snapshot-base`,
\ captured by scripts/make_dicts.mjs (or by `save-dict` on the board) for the
\ exact image. Loading it skips the compiler; the source slices stay the
\ fallback. Any mismatch is silent: the boot then compiles essentials and edit.
\
\ Layout (DICT slice type 14, first slice payload):
\   0 magic 0xD1C7   1 version 1     2 kind 0       3 flags
\   4 dict-base      5 start-here    6 end-here     7 word count
\   8 prior head     9 head cell    10 head value  11 build lo
\  12 build hi      13 dict limit   14 init xt     15 data check 1
\  16 data check 2  17 meta check
\ Data starts at cell 18. Continuations carry 2040 cells from cell 8.
\
\ `dict-copy` streams a continuation slice straight from the config flash into
\ the dictionary with `cf-burst`: the 8-cell header lands in a scratch just
\ below the destination (and is saved/restored), so no bounce buffer and no
\ `move`. The first slice is staged in `slice-buf` because a module delta starts
\ at the current `here`, not at `snapshot-base`; its 2022 payload words are
\ moved to `start_here` after the metadata checks.
\
\ The data guard is a pair of 16-bit wrapping sums computed in Forth; a bitwise
\ CRC costs more than the compile it saves.

create snapshot-init 0 ,
create dict-err 0 ,
create snapshot-base 0 ,
create snapshot-head-cell 0 ,
create snapshot-prior-head 0 ,
create meta 0 ,
create ds-left 0 ,
create ds-dst 0 ,
create ds-next 0 ,
create ds-head 0 ,
create d-save 8 cells allot
create dc1 0 ,
create dc2 0 ,

\ save-dict state. These live below snapshot-base, so a captured profile does
\ not contain the very cells the writer changes while it runs.
create sd-name 0 ,
create sd-len 0 ,
create sd-start 0 ,
create sd-end 0 ,
create sd-count 0 ,
create sd-left 0 ,
create sd-prev 0 ,
create sd-next 0 ,
create sd-first 0 ,
create sd-old 0 ,
create sd-slices 0 ,
create sd-meta 18 cells allot
create sd-name-buf 12 cells allot

: dict-fail ( n -- f )
  dict-err ! 0 ;

: dict-sum ( a u -- s1 s2 )
  0 dc1 ! 0 dc2 !
  ?dup if
    0 do
      dup @ dc1 +!
      dc1 @ dc2 +!
      cell+
    loop
  then
  drop
  dc1 @ dc2 @ ;

\ dict-copy ( sector dest -- ): the payload lands at dest, the 8-cell header
\ just below it. Those cells belong to the previous slice's data, so they are
\ saved and put back; the link is read from the header first.
: dict-copy ( sector dest -- )
  ds-dst !
  8 0 do
    ds-dst @ 8 cells - i cells + @
    d-save i cells + !
  loop
  ds-dst @ 8 cells - cf-burst
  ds-dst @ 8 cells - @ ds-head !
  ds-dst @ 7 cells - @ ds-next !
  8 0 do
    d-save i cells + @
    ds-dst @ 8 cells - i cells + !
  loop ;

: u-min ( a b -- min ) 2dup u< if drop else nip then ;
: u-min ( a b -- min ) 2dup u< if drop else nip then ;
: load-dict ( a u -- f )
  slice-find dup 0xffff = if drop 0 exit then
  dup 0xA0 + slice-buf cf-burst
  drop
  slice-buf 8 cells + meta !
  slice-buf 1 cells + @ ds-next !
  meta @ @ 0xD1C7 <> if 0 exit then
  meta @ 17 dict-sum meta @ 17 cells + @ <> if drop 2 dict-fail exit then
  drop
  meta @ 1 cells + @ 1 <> if 3 dict-fail exit then
  meta @ 2 cells + @ if 4 dict-fail exit then
  meta @ 4 cells + @ dict-base <> if 5 dict-fail exit then
  meta @ 13 cells + @ here unused + <> if 6 dict-fail exit then
  meta @ 5 cells + @ here <> if 7 dict-fail exit then
  meta @ 6 cells + @ meta @ 5 cells + @ - meta @ 7 cells + @ <> if 8 dict-fail exit then
  meta @ 6 cells + @ here unused + u> if 9 dict-fail exit then
  meta @ 9 cells + @ @ meta @ 8 cells + @ <> if 10 dict-fail exit then
  meta @ 10 cells + @ meta @ 5 cells + @ u< if 11 dict-fail exit then
  meta @ 10 cells + @ meta @ 6 cells + @ 1- u> if 12 dict-fail exit then
  image-id meta @ 12 cells + @ <> if drop 13 dict-fail exit then
  meta @ 11 cells + @ <> if 14 dict-fail exit then
  meta @ 7 cells + @ ds-left !
  meta @ 5 cells + @ ds-dst !
  \ The first slice is staged in slice-buf. Copy its 2022 payload words to
  \ start_here, then point ds-dst at the first continuation.
  meta @ 7 cells + @ 2022 u-min    ( n )
  slice-buf 26 cells +           ( n src )
  ds-dst @                       ( n src dst )
  rot                            ( src dst n )
  move
  meta @ 7 cells + @ 2022 u-min ds-dst +!
  2022 meta @ 7 cells + @ u-min ds-left @ swap - ds-left !
  begin
    ds-left @ 0>
  while
    ds-next @ 0xffff = if 15 dict-fail exit then
    ds-next @ 511 > if 15 dict-fail exit then
    ds-next @ 0xA0 + ds-dst @ dict-copy
    ds-head @ 0x7000 and 0x5000 <> if 15 dict-fail exit then
    ds-left @ 2040 u-min
    dup ds-dst +!
    ds-left @ swap - ds-left !
  repeat
  ds-next @ 0xffff <> if 16 dict-fail exit then
  meta @ 5 cells + @ meta @ 7 cells + @ dict-sum
  meta @ 16 cells + @ <> if drop 17 dict-fail exit then
  meta @ 15 cells + @ <> if 18 dict-fail exit then
  meta @ 6 cells + @ meta @ 9 cells + @ meta @ 10 cells + @ dict-publish
  meta @ 3 cells + @ 1 and if
    meta @ 14 cells + @ snapshot-init !
  then
  meta @ 3 cells + @ 1 and if
    meta @ 14 cells + @ execute
  then
  -1 ;

: boot-dict ( -- )
  s" boot-dict" load-dict if -1 boot-loaded ! then ;

\ The baseline starts here. The first slice is staged in slice-buf, so no
\ scratch cells are needed above snapshot-base.
marker snapshot-marker
' snapshot-marker 1 cells + @ snapshot-head-cell !
here snapshot-base !
snapshot-head-cell @ @ snapshot-prior-head !
