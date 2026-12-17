\ screens/flash/lilasd.fth - LILA text files on the FAT card.
\
\ LILA routes !load, !save and !edit through the load-cmd, save-cmd and
\ edit-cmd vectors, so this module can add the SD: branch without growing the
\ compiler. Load it after LILA; the FAT file core is in the base dictionary:
\     s" lila" need   s" lilasd" need

create l-sd-findout 16 cells allot
variable l-sd-n drop
variable l-sd-h drop

\ BF chain tools for !copy/!delete/!rename. Lila loads this module on demand.
variable cp1-a drop
variable cp1-u drop
variable cp1-d drop
variable cp2-a drop
variable cp2-u drop
variable cp2-d drop
variable l-rn-first drop
create l-bf-req 4 cells allot
variable l-bf-next drop
variable l-bf-prev drop
variable l-fr-op drop
variable l-fr-slice drop

: l-bf-free ( slice op -- r0 )
  l-fr-op ! l-fr-slice !
  l-fr-op @ l-bf-req !
  0 l-bf-req 1 cells + !
  l-fr-slice @ l-bf-req 2 cells + !
  0 l-bf-req 3 cells + !
  l-bf-req 0 8 bdos ;

: l-bf-remove ( first -- )
  dup l-rn-first !
  slice drop
  slice-buf 1 cells + @ l-bf-next !
  begin
    l-bf-next @ no-link <>
  while
    l-bf-next @ slice drop
    slice-buf 1 cells + @ l-bf-prev !
    l-bf-next @ 1 l-bf-free drop
    l-bf-prev @ l-bf-next !
  repeat
  l-rn-first @ 2 l-bf-free drop
  l-rn-first @ dir-remove ;

: l-bf-create ( namea namelen -- slice )
  >z 3 27 bdos ;

: l-bf-alloc ( namea namelen prev -- new )
  l-bf-prev !
  0 l-bf-req !
  >z l-bf-req 1 cells + !
  l-bf-prev @ l-bf-req 2 cells + !
  slice-buf l-bf-req 3 cells + !
  l-bf-req 0 8 bdos ;

: l-split-two ( -- f )
  l-aa @ l-an @ l-split
  l-vn @ 0= if 0 exit then
  l-an @ 0= if 0 exit then
  l-cva @ l-vn @ l-dev-prefix
  cp1-d ! cp1-u ! cp1-a !
  l-aa @ l-an @ l-dev-prefix
  cp2-d ! cp2-u ! cp2-a !
  1 ;

: l-rename-bf ( -- )
  cp2-u @ 12 > if ." ? a slice name is at most 12 characters" cr exit then
  cp1-a @ cp1-u @ find dup no-link = if
    drop ." no such slice: " cp1-a @ cp1-u @ type cr exit
  then
  dup l-rn-first !
  slice drop
  cp2-a @ cp2-u @ slice-name!
  slice-flush
  l-rn-first @ slice drop
  slice-buf 1 cells + @
  begin
    dup no-link <>
  while
    dup slice drop
    cp2-a @ cp2-u @ slice-name!
    slice-flush
    slice-buf 1 cells + @
  repeat drop
  l-rn-first @ dir-remove
  l-rn-first @ dir-add
  l-pgname l-pgnl @ cp1-a @ cp1-u @ compare 0= if
    cp2-a @ cp2-u @ l-set-name
  then
  ." renamed" cr ;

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

\ When loaded after LILA the dictionary is nearly full: keep the compiled
\ words out of the data-stack window (0xEF80..0xF000) rather than landing a
\ header there. Pad over the reserved window only when here is already close.
here 0xED60 > here 0xF000 < and if 0xF022 here - allot then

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

: l-upc ( c -- c )
  dup 0x61 0x7B within if 0x20 - then ;

variable l-cp-sh drop
variable l-cp-dh drop
variable l-cp-n drop
variable l-cmp-a drop
variable l-cmp-u drop
variable l-cmp-b drop
variable l-cmp-v drop
create l-zbuf2 32 cells allot
create l-rename-req 2 cells allot
variable l-rn-a drop
variable l-rn-u drop

: l->z2 ( a n -- aZ )
  dup 31 > if drop 31 then
  dup >r
  l-zbuf2 swap move
  r@ l-zbuf2 + 0 swap c!
  r> drop
  l-zbuf2 ;

: l-same-name? ( a u b v -- f )
  l-cmp-v ! l-cmp-b ! l-cmp-u ! l-cmp-a !
  l-cmp-u @ l-cmp-v @ <> if 0 exit then
  l-cmp-u @ 0 ?do
    l-cmp-a @ i + c@ l-upc
    l-cmp-b @ i + c@ l-upc <> if 0 unloop exit then
  loop 1 ;

: l-sd-rename ( olda oldu newa newu -- r0 )
  l-rn-u ! l-rn-a !
  >z l-rename-req !
  l-rn-a @ l-rn-u @ l->z2 l-rename-req 1 cells + !
  l-rename-req 0 9 bdos ;

: l-sd-sd-copy ( -- )
  cp1-a @ cp1-u @ cp2-a @ cp2-u @ l-same-name?
  if ." copy: same file" cr exit then
  cp1-a @ cp1-u @ 0 sopen dup 0< if
    drop ." copy: open failed" cr exit
  then l-cp-sh !
  cp2-a @ cp2-u @ 1 sopen dup 0< if
    drop ." copy: create failed" cr l-cp-sh @ sclose drop exit
  then l-cp-dh !
  begin
    l-cp-sh @ slice-buf 512 sread dup l-cp-n ! 0>
  while
    l-cp-dh @ slice-buf l-cp-n @ swrite l-cp-n @ <> if
      ." copy: write failed" cr
      l-cp-sh @ sclose drop l-cp-dh @ sclose drop
      cp2-a @ cp2-u @ sdel drop exit
    then
  repeat
  l-cp-n @ 0< if
    ." copy: read failed" cr
    l-cp-sh @ sclose drop l-cp-dh @ sclose drop
    cp2-a @ cp2-u @ sdel drop exit
  then
  l-cp-sh @ sclose drop
  l-cp-dh @ sclose drop
  ." copied" cr ;

: l-bf-sd-copy ( -- )
  cp1-a @ cp1-u @ find dup no-link = if
    drop ." copy: slice not found" cr exit
  then l-rn-first !
  cp2-a @ cp2-u @ 1 sopen dup 0< if
    drop ." copy: create failed" cr exit
  then l-cp-dh !
  l-rn-first @ l-bf-next !
  begin
    l-bf-next @ no-link <>
  while
    l-bf-next @ slice drop
    slice-buf 1 cells + @ l-bf-prev !
    l-bf-prev @ no-link = if l-text-len else 2040 then l-cp-n !
    l-cp-dh @ slice-buf 8 cells + l-cp-n @ swrite l-cp-n @ <> if
      ." copy: write failed" cr l-cp-dh @ sclose drop
      cp2-a @ cp2-u @ sdel drop exit
    then
    l-bf-prev @ l-bf-next !
  repeat
  l-cp-dh @ sclose drop
  ." copied" cr ;

: l-sd-bf-copy ( -- )
  cp2-a @ cp2-u @ find dup no-link = if
    drop
  else
    l-bf-remove
  then
  cp2-a @ cp2-u @ l-bf-create dup no-link = if
    drop ." copy: create failed" cr exit
  then l-rn-first !
  cp1-a @ cp1-u @ 0 sopen dup 0< if
    drop l-rn-first @ l-bf-remove ." copy: open failed" cr exit
  then l-cp-sh !
  l-rn-first @ slice drop
  l-cp-sh @ slice-buf 8 cells + 2040 sread dup l-cp-n ! 0< if
    ." copy: read failed" cr l-cp-sh @ sclose drop
    l-rn-first @ l-bf-remove exit
  then
  slice-buf 8 cells + l-cp-n @ + 2040 l-cp-n @ - 10 fill
  slice-flush
  l-rn-first @ l-bf-prev !
  begin
    l-cp-sh @ slice-buf 8 cells + 2040 sread dup l-cp-n ! 0>
  while
    slice-buf 8 cells + l-cp-n @ + 2040 l-cp-n @ - 10 fill
    cp2-a @ cp2-u @ l-bf-prev @ l-bf-alloc
    dup no-link = if
      drop ." copy: chain full" cr l-cp-sh @ sclose drop
      l-rn-first @ l-bf-remove exit
    then
    l-bf-prev !
  repeat
  l-cp-n @ 0< if
    ." copy: read failed" cr l-cp-sh @ sclose drop
    l-rn-first @ l-bf-remove exit
  then
  l-cp-sh @ sclose drop
  ." copied" cr ;

: l-file-copy ( -- )
  cp1-d @ 1 = cp2-d @ 1 = and if l-sd-sd-copy exit then
  cp1-d @ 1 <> cp2-d @ 1 <> and if
    ." copy: BF to BF is not supported" cr exit
  then
  cp1-d @ 1 = if l-sd-bf-copy else l-bf-sd-copy then ;

: l-cmd-copy-sd ( -- )
  l-split-two 0= if ." ? !copy source destination" cr exit then
  l-file-copy ;

: l-cmd-delete-bf ( -- )
  l-aa @ l-an @ l-dev-prefix
  dup 1 = if drop 2drop ." ? SD: needs lilasd" cr exit then
  drop
  dup 0= if ." ? a name: !delete name" cr 2drop exit then
  l-an ! l-aa !
  l-aa @ l-an @ find dup no-link = if
    drop ." no such slice: " l-aa @ l-an @ type cr exit
  then
  l-bf-remove
  ." deleted " l-aa @ l-an @ type cr ;

: l-cmd-delete-sd ( -- )
  l-aa @ l-an @ l-dev-prefix
  dup 1 = if
    drop
    dup 0= if ." ? a name: !delete name" cr 2drop exit then
    l-an ! l-aa !
    l-aa @ l-an @ sdel 0= if
      ." deleted " l-aa @ l-an @ type cr
    else
      ." no such file: " l-aa @ l-an @ type cr
    then
    exit
  then
  drop
  2drop
  l-an @ 0= l-dev @ 1 = and if
    l-pgnl @ 0= if ." ? a name: !delete name" cr exit then
    l-pgname l-pgnl @ sdel 0= if
      ." deleted " l-pgname l-pgnl @ type cr
    else
      ." no such file: " l-pgname l-pgnl @ type cr
    then
    exit
  then
  l-cmd-delete-bf ;

: l-cmd-rename-sd ( -- )
  l-split-two 0= if ." ? !rename from to" cr exit then
  cp1-d @ 1 = cp2-d @ 1 = and if
    cp1-a @ cp1-u @ cp2-a @ cp2-u @ l-sd-rename
    dup 0= if
      drop
      cp1-a @ cp1-u @ l-pgname l-pgnl @ compare 0= if
        cp2-a @ cp2-u @ l-set-name
      then
      ." renamed" cr
    else
      dup 10 = if
        drop ." rename: destination exists" cr
      else
        ." rename failed: " . cr
      then
    then
    exit
  then
  cp1-d @ 1 = cp2-d @ 1 = or if
    ." rename: both files must be on the same device" cr exit
  then
  l-rename-bf ;

' l-cmd-load-sd load-cmd !
' l-cmd-save-sd save-cmd !
' l-cmd-copy-sd copy-cmd !
' l-cmd-delete-sd delete-cmd !
' l-cmd-rename-sd rename-cmd !
' l-cmd-edit-sd edit-cmd !
