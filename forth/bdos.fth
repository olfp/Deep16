\ forth/bdos.fth - load the full BDOS chapter from its binary slice.
\
\ The boot image only stages read-slice. This word runs in kernel Forth, so
\ it can overwrite segment 0x4000 with the full chapter. On the flat/generic
\ builds 0xFFC0 has no magic and this is a no-op.
: bdos-load ( -- )
  0xFFC0 @ 0xD16C <> if exit then
  s" bdos" slice-find dup 0xffff = if drop exit then
  slice 8 cells + dup @ 0xD16B <> if drop exit then
  dup 3 cells + @ 2040 min 0x4000 seg-base!
  over 5 cells + swap 0 do dup @ i es! cell+ loop 2drop
  0xF000 seg-base! ;
