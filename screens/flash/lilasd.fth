\ screens/flash/lilasd.fth - LILA `!save sd:name`, loaded on demand.
\
\ LILA routes !save through the `save-cmd` vector so this module can add the
\ SD branch without growing the compiler. Load it after LILA; the FAT file
\ core is in the base dictionary:
\     s" lila" need   s" lilasd" need

\ Save the text staged at ( a u ) to the FAT name ( na nu ). The base core
\ has one open file at a time, so the sequence is open, write, close.
: l-sd-save ( a u na nu -- )
  2swap >r >r
  1 sopen
  dup 0< if drop r> r> 2drop ." save: open failed" cr exit then
  >r r> r> r>
  swrite drop
  0 sclose drop ;

: l-cmd-save-sd ( -- )
  l-an @ 3 > if
    l-aa @ c@ 0x20 or 0x73 =
    l-aa @ 1+ c@ 0x20 or 0x64 = and
    l-aa @ 2 + c@ 0x3a = and
    if
      l-save-text
      slice-buf 8 cells + l-psoff @
      l-aa @ 3 + l-an @ 3 -
      l-sd-save
      exit
    then
  then
  l-cmd-save ;

' l-cmd-save-sd save-cmd !
