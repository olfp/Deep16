\ screens/flash/sd-inc.fth - on-demand raw-sector source include.
\
\ `load sd:name` reads a FAT source file through the one-slice loader; this
\ module keeps the older raw-sector `include ( first count -- )` for sources
\ written directly to card sectors (make_screens.mjs). It is loaded on demand
\ with `s" sd-inc" need`, so its 11-sector payload buffer never takes space
\ from the always-loaded SD module.

create inc-buf 5632 cells allot   \ 11 sectors of source text

: include ( first count -- )
  dup 11 > if ." include: at most 11 sectors" cr 2drop exit then
  dup 512 * >r
  0 ?do
    -1 blk !
    dup i + sd-read drop
    sd-buf  inc-buf i 512 * +  512 move
  loop
  drop r>
  inc-buf swap included ;
