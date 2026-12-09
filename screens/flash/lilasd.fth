\ screens/flash/lilasd.fth - LILA text files on the FAT card.
\
\ LILA routes !load, !save and !edit through the load-cmd, save-cmd and
\ edit-cmd vectors, so this module can add the SD: branch without growing the
\ compiler. Load it after LILA; the FAT file core is in the base dictionary:
\     s" lila" need   s" lilasd" need

create l-sd-findout 16 cells allot
variable l-sd-n drop
variable l-sd-h drop

: l-sd-prefix? ( -- f )
  l-an @ 2 > if
    l-aa @ c@ 0x20 or 0x73 =
    l-aa @ 1+ c@ 0x20 or 0x64 = and
    l-aa @ 2 + c@ 0x3a = and
  else 0 then ;

: l-sd-name ( -- a n ) l-aa @ 3 + l-an @ 3 - ;

\ Save the text staged at ( a u ) to the FAT name ( na nu ). The base core
\ has one open file at a time, so the sequence is open, write, close.
: l-sd-save ( a u na nu -- )
  2swap >r >r
  1 sopen
  dup 0< if drop r> r> 2drop ." save: open failed" cr exit then
  >r r> r> r>
  swrite drop
  0 sclose drop ;

\ Load a FAT text file ( a n -- ) into the program buffer. The file must fit
\ one slice-sized program, 2040 bytes; the compiler store is no larger.
: l-sd-load ( a n -- )
  dup 0= if 2drop ." ? a name: !load name" cr exit then
  dup 12 > if ." ? a slice name is at most 12 characters" cr 2drop exit then
  l-an ! l-aa !
  l-aa @ l-an @ l-sd-findout sfind 0<> if
    ." no such file: " l-aa @ l-an @ type cr exit
  then
  l-sd-findout 15 cells + @ 0<> if
    ." file is larger than 2040 bytes" cr exit
  then
  l-sd-findout 14 cells + @ dup 2040 > if
    drop ." file is larger than 2040 bytes" cr exit
  then
  l-sd-n !
  l-aa @ l-an @ 0 sopen dup 0< if
    drop ." load: open failed" cr exit
  then l-sd-h !
  l-sd-h @ slice-buf 8 cells + 2040 sread dup 0< if
    drop ." load: read failed" cr
    l-sd-h @ sclose drop exit
  then
  l-sd-n !
  l-sd-h @ sclose drop
  pg-clear
  1 l-pline !
  slice-buf 8 cells + l-sd-n @ l-parse-text
  l-aa @ l-an @ l-set-name
  1 l-dev ! ;

: l-cmd-load-sd ( -- )
  l-sd-prefix? if l-sd-name l-sd-load exit then
  l-an @ 0= l-dev @ 1 = and if
    l-pgname l-pgnl @ l-sd-load exit
  then
  l-cmd-load ;

: l-cmd-save-sd ( -- )
  l-sd-prefix? if
    l-sd-name
    dup 0= if 2drop ." ? a name: !save name" cr exit then
    dup 12 > if ." ? a slice name is at most 12 characters" cr 2drop exit then
    l-an ! l-aa !
    l-save-text
    slice-buf 8 cells + l-psoff @
    l-aa @ l-an @
    l-sd-save
    l-aa @ l-an @ l-set-name
    1 l-dev !
    ." saved " l-aa @ l-an @ type cr
    exit
  then
  l-an @ 0= l-dev @ 1 = and if
    l-pgnl @ 0= if ." ? a name: !save name" cr exit then
    l-save-text
    slice-buf 8 cells + l-psoff @
    l-pgname l-pgnl @
    l-sd-save
    ." saved " l-pgname l-pgnl @ type cr
    exit
  then
  l-cmd-save ;

: l-cmd-edit-sd ( -- )
  l-sd-prefix? if
    l-sd-name
    dup 0= if 2drop ." ? a name: !edit name" cr exit then
    dup 12 > if ." ? a slice name is at most 12 characters" cr 2drop exit then
    1 l-ted-start
    l-cmd-load-sd
    exit
  then
  l-an @ 0= l-dev @ 1 = and if
    l-pgnl @ 0= if ." ? a name: !edit name" cr exit then
    l-pgname l-pgnl @ 1 l-ted-start
    l-cmd-load-sd
    exit
  then
  l-cmd-edit ;

' l-cmd-load-sd load-cmd !
' l-cmd-save-sd save-cmd !
' l-cmd-edit-sd edit-cmd !
