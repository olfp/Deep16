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

\ ---- BF directory grid ---------------------------------------------------
\ The catalog entry is 8 cells: type+flags, first slice, then six cells with
\ the 12-character name packed two per cell. The grid prints NAME/TYP START
\ in three 26-character columns; the same pattern parser serves the FAT side.
variable dir-pat-a drop
variable dir-pat-l drop
variable dir-pat-mode drop
variable dir-col drop
variable ci-a drop
variable ci-l1 drop
variable ci-b drop
variable ci-l2 drop

: alnum? ( c -- f )
  dup 0x30 0x39 within if drop 1 exit then
  upc 0x41 0x5a within ;

: dir-ci= ( a u b v -- f )
  ci-l2 ! ci-b ! ci-l1 ! ci-a !
  ci-l1 @ ci-l2 @ <> if 0 exit then
  ci-l1 @ 0 ?do
    ci-a @ i + c@ upc
    ci-b @ i + c@ upc <> if 0 unloop exit then
  loop 1 ;

\ 0 = exact, 1 = trailing-* prefix, 2 = leading-* type/extension suffix.
: dir-set-pattern ( a u -- f )
  over dir-pat-a !
  dup dir-pat-l !
  dup 0= if
    2drop 1 dir-pat-mode ! 0 exit
  then
  over c@ 0x2a = if
    dup 1 = if
      2drop 0 dir-pat-l ! 1 dir-pat-mode ! 0 exit
    then
    over 1+ c@ dup 0x2a = if drop 2drop -1 exit then
    alnum? if 2drop -1 exit then
    dup 2 < if 2drop -1 exit then
    over 2 + dir-pat-a !
    dup 2 - dir-pat-l !
    2drop
    2 dir-pat-mode !
    dir-pat-l @ 0 ?do
      dir-pat-a @ i + c@ 0x2a = if -1 unloop exit then
    loop
    0 exit
  then
  2dup + 1- c@ 0x2a = if
    1 dir-pat-mode ! dir-pat-l @ 1- dir-pat-l !
  else
    0 dir-pat-mode !
  then
  2drop
  dir-pat-l @ 0 ?do
    dir-pat-a @ i + c@ 0x2a = if -1 unloop exit then
  loop
  0 ;

create type-codes 48 cells allot
s" EMPTSTSPRTXTBINPCMSFNTDIRPCKRLLULWCHKSCRSYSDICHEP" type-codes swap move

: dir-type-num ( a u -- n )
  dup 3 <> if 2drop -1 exit then
  16 0 do
    2dup type-codes i 3 * + 3 dir-ci=
    if 2drop i unloop exit then
  loop
  2drop -1 ;

: dir-type-match? ( a -- f )
  dir-pat-a @ dir-pat-l @ dir-type-num
  dup 0< if drop drop 0 exit then
  swap @ 0xff and = ;

: dir-name-char ( a i -- c )
  dup 1 and >r
  2/ cells over 2 cells + + @
  r> if 8 rshift then
  0xff and nip ;

: dir-name-len ( a -- n )
  12
  begin dup 0> while
    2dup 1- dir-name-char 0<> if nip exit then
    1-
  repeat
  nip ;

: dir-prefix? ( a -- f )
  dir-pat-l @ 0 ?do
    dup i dir-name-char upc
    dir-pat-a @ i + c@ upc <> if drop 0 unloop exit then
  loop drop 1 ;

: dir-match? ( a -- f )
  dir-pat-mode @ case
    0 of dup dir-name-len dir-pat-l @ <> if drop 0 exit then dir-prefix? endof
    1 of dup dir-name-len dir-pat-l @ < if drop 0 exit then dir-prefix? endof
    2 of dir-type-match? endof
    drop 0
  endcase ;

: dir-name ( a -- )
  dup dir-name-len 0 ?do
    dup i dir-name-char emit
  loop drop ;

: dir-type3 ( t -- )
  case
    0  of ." EMP" endof
    1  of ." TST" endof
    2  of ." SPR" endof
    3  of ." TXT" endof
    4  of ." BIN" endof
    5  of ." PCM" endof
    6  of ." FNT" endof
    7  of ." DIR" endof
    8  of ." PCK" endof
    9  of ." RLL" endof
    10 of ." ULW" endof
    11 of ." CHK" endof
    12 of ." SCR" endof
    13 of ." SYS" endof
    14 of ." DIC" endof
    15 of ." HEP" endof
    ." ???"
  endcase ;

: dir-cell ( a -- )
  dup dir-name
  ." /" dup @ 0xff and dir-type3
  dup dir-name-len 4 + 18 swap - 0 max 0 ?do 0x20 emit loop
  dup 1 cells + @ 3 u.r
  5 0 do 0x20 emit loop
  drop ;

: dir-row ( a -- )
  dir-cell
  dir-col @ 1+ dup dir-col ! 3 = if cr 0 dir-col ! then ;

: bf-dir ( a u -- )
  dir-set-pattern if ." dir: bad wildcard" cr exit then
  cr 0 dir-col !
  0 slice 255 0 do
    dup i 8 * cells +
    dup 1 cells + @ 0xffff <> if
      dup dir-match? if dir-row else drop then
    else
      drop
    then
  loop drop
  dir-col @ 0<> if cr then ;

: dir ( "dev" -- )
  bl word count dup 0= if
    2drop s" *" bf-dir exit
  then
  dev-prefix
  dup 0< if drop bf-dir exit then
  dup 0= if drop bf-dir exit then
  drop sd-dir-xt @ execute ;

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

\ ted: optional BF target. The app reads the startup block at DS:0x2F00
\ before it runs; Lila writes the same block from its own code later.
: ted-clear ( -- )
  0x9000 seg-base!
  0 0x2F00 es!
  0xF000 seg-base! ;

: ted-start ( a u -- )
  0x9000 seg-base!
  0x2ED7 0x2F00 es!
  0 0x2F01 es!
  0 0x2F02 es!
  dup 0x2F03 es!
  dup 0 ?do
    over i + c@ 0x2F04 i + es!
  loop 2drop
  0xF000 seg-base! ;

: ted ( "name" -- )
  parse-target
  dup 0< if
    drop
    dup 0= if
      2drop ted-clear s" ted" slice-run exit
    then
    dup 12 > if
      ." ted: name too long" cr 2drop exit
    then
    2dup ted-start 2drop
    s" ted" slice-run exit
  then
  dup 1 = if
    ." ted: SD: is phase C" cr drop 2drop exit
  then
  drop
  dup 12 > if
    ." ted: name too long" cr 2drop exit
  then
  2dup ted-start 2drop
  s" ted" slice-run ;

\ ---- copy and rename ------------------------------------------------------
\ The file tools take two targets. `copy` accepts BF:/SD: on both sides;
\ `rename` is SD-to-SD for now and is implemented as copy + delete.
variable cp-src-a drop
variable cp-src-u drop
variable cp-src-d drop
variable cp-dst-a drop
variable cp-dst-u drop
variable cp-dst-d drop
variable cp-xt drop
variable rn-xt drop
variable tgt-a drop
variable tgt-u drop
variable tgt-d drop
create cp-src-buf 32 cells allot

: sd-unloaded6 ( a u d a u d -- ) 2drop 2drop 2drop sd-unloaded ;
' sd-unloaded6 cp-xt !
' sd-unloaded4 rn-xt !

: parse-one ( -- f )
  parse-target
  dup 0< if 2drop 0 exit then
  tgt-d ! tgt-u ! tgt-a ! 1 ;

: cp-save-src ( -- )
  tgt-d @ cp-src-d !
  tgt-u @ 31 min cp-src-u !
  tgt-a @ cp-src-buf tgt-u @ 31 min move
  cp-src-buf cp-src-a ! ;

: copy ( "src dst" -- )
  parse-one 0= if ." copy: use BF: or SD:" cr exit then
  cp-save-src
  parse-one 0= if ." copy: missing destination" cr exit then
  cp-src-a @ cp-src-u @ cp-src-d @
  tgt-a @ tgt-u @ tgt-d @
  cp-xt @ execute ;

: rename ( "old new" -- )
  parse-one 0= if ." rename: use BF: or SD:" cr exit then
  tgt-d @ 0= if ." rename: BF: not supported" cr exit then
  cp-save-src
  parse-one 0= if ." rename: missing new name" cr exit then
  tgt-d @ 0= if ." rename: BF: not supported" cr exit then
  cp-src-a @ cp-src-u @ tgt-a @ tgt-u @ rn-xt @ execute ;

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
