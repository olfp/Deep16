\ screens/flash/dev.fth - device-aware slice tools, loaded on demand.
\
\ The tool words already exist in essentials; this module redefines dir, run,
\ load and list to accept an optional BF:/SD: prefix and adds save and delete.
\ Editing is `ted`; the old full-screen editor slice is gone. This Forth
\ caches headers, so a redefinition only wins after the cache is cleared: the
\ flush at the end publishes the current head back to a scratch cell, which
\ makes dict-publish clear the cache without moving the dictionary.
\ Load it after utilities and before the FAT expansion:
\     s" utilities" need   s" dev" need   s" sd-expansion" need

\ ---- SD/FAT hook cells ---------------------------------------------------
\ dev is loaded before sd-expansion; the FAT tools install the real words
\ here. The save vector sds is owned by sd-base.
variable sd-dir-xt drop
variable sd-list-xt drop
variable sd-run-xt drop
variable sd-load-xt drop
variable sd-delete-xt drop
variable sds drop
: sd-unloaded ( -- ) ." SD: not loaded" cr ;
: sd-unloaded2 ( a u -- ) 2drop sd-unloaded ;
: sd-unloaded4 ( a u na nu -- ) 2drop 2drop sd-unloaded ;
' sd-unloaded sd-dir-xt !
' sd-unloaded2 sd-list-xt !
' sd-unloaded2 sd-run-xt !
' sd-unloaded2 sd-load-xt !
' sd-unloaded2 sd-delete-xt !
' sd-unloaded4 sds !

: upc ( c -- c )  dup 0x61 0x7B within if 0x20 - then ;
: dev-prefix ( addr len -- addr' len' dev )
  dup 3 < if -1 exit then
  over c@ upc 0x42 =
  2 pick 1+ c@ upc 0x46 = and
  2 pick 2 + c@ 0x3A = and
  if >r 3 + r> 3 - 0 exit then
  over c@ upc 0x53 =
  2 pick 1+ c@ upc 0x44 = and
  2 pick 2 + c@ 0x3A = and
  if >r 3 + r> 3 - 1 exit then
  -1 ;
: parse-target ( -- addr len dev )
  bl word count dup 0= if 2drop 0 0 -1 exit then
  dev-prefix ;

\ The upstream dir (no args) is captured before the dispatcher replaces it.
variable dir-bf-xt drop
' dir dir-bf-xt !
: dir ( "dev" -- )
  bl word count dup 0= if 2drop dir-bf-xt @ execute exit then
  dev-prefix
  dup 0< if ." dir: use BF: or SD:" cr 2drop drop exit then
  over 0<> if ." dir: no file name" cr 2drop drop exit then
  dup 0= if drop 2drop dir-bf-xt @ execute exit then
  drop 2drop sd-dir-xt @ execute ;

: bf-run ( a u -- ) slice-run ;
: run ( "name" -- )
  parse-target
  dup 0< if drop bf-run exit then
  dup 0= if drop bf-run exit then
  drop
  dup 0= if ." run: missing name" cr 2drop exit then
  sd-run-xt @ execute ;

: bf-load ( a u -- ) need ;
: load ( "name" -- )
  parse-target
  dup 0< if drop bf-load exit then
  dup 0= if drop bf-load exit then
  drop
  dup 0= if ." load: missing name" cr 2drop exit then
  sd-load-xt @ execute ;

\ list: the BF catalog reader is `type-slice` from utilities; SD uses the
\ expansion's page reader.
: bf-list ( a u -- ) find type-slice ;
: list ( "name" -- )
  parse-target
  dup 0< if drop bf-list exit then
  dup 0= if drop bf-list exit then
  drop
  dup 0= if ." list: missing name" cr 2drop exit then
  sd-list-xt @ execute ;

variable sv-a drop
variable sv-u drop
: bf-save ( a u na nu -- )
  2swap
  sv-u ! sv-a !
  find dup no-link = if drop ." save: not found" cr exit then
  >r
  r@ slice 8 cells +
  sv-a @
  sv-u @ 2040 min
  >r swap r> move
  r> drop
  slice-flush ;
: save ( a u "name" -- )
  parse-target
  dup 0< if drop bf-save exit then
  dup 0= if drop bf-save exit then
  drop
  dup 0= if ." save: missing name" cr 2drop 2drop exit then
  sds @ execute ;

: bf-delete ( na nu -- )
  find dup no-link = if drop ." delete: not found" cr exit then
  dir-remove ;
: delete ( "name" -- )
  parse-target
  dup 0< if drop bf-delete exit then
  dup 0= if drop bf-delete exit then
  drop
  dup 0= if ." delete: missing name" cr 2drop exit then
  sd-delete-xt @ execute ;

\ Flush the header cache so the redefinitions above are visible. Re-publishing
\ the current head to a scratch cell keeps the dictionary where it is.
variable dev-head drop
here dev-head 0 dict-publish
