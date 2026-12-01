\ dict.fth - load a precompiled dictionary snapshot.
\
\ A snapshot is a fixed-address copy of the dictionary above `snapshot-base`,
\ captured by scripts/make_dicts.mjs for the exact board image. Loading it
\ skips the compiler; the source slices stay the fallback. Any mismatch is
\ silent: the boot then compiles essentials and edit as before.
\
\ Layout (DICT slice type 14, first slice payload):
\   0 magic 0xD1C7   1 version 1     2 kind 0       3 flags
\   4 dict-base      5 start-here    6 end-here     7 word count
\   8 prior head     9 head cell    10 head value  11 build lo
\  12 build hi      13 dict limit   14 init xt     15 data check 1
\  16 data check 2  17 meta check
\ Data starts at cell 18. Continuations carry 2040 cells from cell 8.
\
\ The metadata is copied out of slice-buf before the first continuation read:
\ every `slice` overwrites that buffer. The data guard is a pair of 16-bit
\ wrapping sums computed in Forth; a bitwise CRC costs more than the compile
\ it saves.

create snapshot-init 0 ,
create dict-err 0 ,
create dict-s1 0 ,
create dict-s2 0 ,
create meta 0 ,
create m-save 18 cells allot
create ds-left 0 ,
create ds-dst 0 ,
create ds-next 0 ,
create ds-n 0 ,
create dc1 0 ,
create dc2 0 ,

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

: ds-copy ( src dst n -- )
  dup ds-n !
  move
  ds-dst @ ds-n @ + ds-dst !
  ds-left @ ds-n @ - ds-left ! ;

: load-dict ( a u -- f )
  slice-find dup 0xffff = if drop 0 exit then
  slice dup 8 cells + meta !
  1 cells + @ ds-next !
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
  meta @ 10 cells + @ meta @ 5 cells + @ < if 11 dict-fail exit then
  meta @ 10 cells + @ meta @ 6 cells + @ 1- > if 12 dict-fail exit then
  image-id meta @ 12 cells + @ <> if drop 13 dict-fail exit then
  meta @ 11 cells + @ <> if 14 dict-fail exit then
  meta @ m-save 18 move
  m-save meta !
  meta @ 5 cells + @ ds-dst !
  meta @ 7 cells + @ ds-left !
  meta @ 18 cells + ds-dst @ meta @ 7 cells + @ 2022 min ds-copy
  begin
    ds-left @ 0>
  while
    ds-next @ 0xffff = if 15 dict-fail exit then
    ds-next @ slice
    dup 1 cells + @ ds-next !
    8 cells + ds-dst @ ds-left @ 2040 min ds-copy
  repeat
  ds-next @ 0xffff <> if 16 dict-fail exit then
  meta @ 5 cells + @ meta @ 7 cells + @ dict-sum
  over dict-s1 ! dup dict-s2 !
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

\ The baseline starts here: everything above is what a snapshot carries.
create snapshot-base 0 ,
here snapshot-base !
