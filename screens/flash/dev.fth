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
  over c@ upc 0x49 =
  2 pick 1+ c@ upc 0x46 = and
  2 pick 2 + c@ 0x3A = and
  if >r 3 + r> 3 - 2 exit then
  -1 ;
: dev-fat ( dev -- dev' )
  dup 2 = if drop 1 use-if exit then
  dup 1 = if drop 1 use-sd exit then
  drop 0 ;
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
  ." /" dup @ 0x7f and dir-type3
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
  dev-prefix dev-fat
  dup 0< if drop bf-dir exit then
  dup 0= if drop bf-dir exit then
  drop
  dup 0= if 2drop s" *" sd-dir-xt @ execute exit then
  sd-dir-xt @ execute ;

: bf-run ( a u -- ) slice-run ;
: run ( "name" -- )
  parse-target dev-fat
  dup 0< if drop bf-run exit then
  dup 0= if drop bf-run exit then
  drop
  dup 0= if ." run: missing name" cr 2drop exit then
  sd-run-xt @ execute ;

: bf-load ( a u -- )
  \ The user asked for this one, so load it even when boot-loaded says the
  \ snapshot covered the boot modules: a soft reset can leave that flag set
  \ and NEED then returns without a word. CHAIN walks the object by its
  \ slice links, so a bad continuation index cannot stop it halfway.
  2dup slice-find
  dup 0xffff = if
    drop
    if-need-xt @ ?dup if execute
    else ." load: no slice " type cr then
    exit
  then
  >r 2drop r>
  >r ." Loading " sf-a @ sf-l @ type cr r> chain ;

: load ( "name" -- )
  parse-target dev-fat
  dup 0< if drop bf-load exit then
  dup 0= if drop bf-load exit then
  drop
  dup 0= if ." load: missing name" cr 2drop exit then
  sd-load-xt @ execute ;

\ list: the BF catalog reader is `type-slice` from utilities; SD uses the
\ expansion's page reader.
: bf-list ( a u -- ) find type-slice ;
: list ( "name" -- )
  parse-target dev-fat
  dup 0< if drop bf-list exit then
  dup 0= if drop bf-list exit then
  drop
  dup 0= if ." list: missing name" cr 2drop exit then
  sd-list-xt @ execute ;

\ ted: optional BF or SD target. The app reads the startup block at DS:0x2F00
\ before it runs; Lila writes the same block from its own code later.
: ted-clear ( -- )
  0x9000 seg-base!
  0 0x2F00 es!
  0xF000 seg-base! ;

: ted-start ( a u dev -- )
  0x9000 seg-base!
  0x2ED7 0x2F00 es!
  0x2F01 es!
  0 0x2F02 es!
  dup 0x2F03 es!
  dup 0 ?do
    over i + c@ 0x2F04 i + es!
  loop 2drop
  0xF000 seg-base! ;

: ted ( "name" -- )
  parse-target              ( a u dev )
  dup 0< if drop 0 then     \ a bare name is a BF target
  over 0= if
    dup 0= if
      2drop drop ted-clear
      use-if s" TED.BIN" sd-run-xt @ execute exit
    then
    ." ted: missing SD file name" cr 2drop drop exit
  then
  over 12 > if
    ." ted: name too long" cr 2drop drop exit
  then
  \ The editor itself lives on IF; the startup block carries 1 (SD) or
  \ 2 (IF) so the app can select the target volume itself.
  ted-start
  use-if s" TED.BIN" sd-run-xt @ execute ;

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
  tgt-d @ cp-src-d @ <> if
    ." rename: both names must be on one volume" cr exit
  then
  tgt-d @ 2 = if use-if else use-sd then
  cp-src-a @ cp-src-u @ tgt-a @ tgt-u @ rn-xt @ execute ;

variable sv-a drop
variable sv-u drop
variable sv-ra drop
variable sv-ru drop
create bf-req 4 cells allot
variable bf-prev drop
variable bf-next drop
variable bf-cur drop
variable bf-first drop
variable bf-off drop
variable bf-n drop

\ BDOS 8: append a continuation after prev, using slice-buf as the image.
: bf-alloc ( namea namelen prev -- new )
  bf-prev !
  0 bf-req !
  >z bf-req 1 cells + !
  bf-prev @ bf-req 2 cells + !
  slice-buf bf-req 3 cells + !
  bf-req 0 8 bdos ;

: bffree ( slice -- r0 )
  1 bf-req !
  0 bf-req 1 cells + !
  bf-req 2 cells + !
  0 bf-req 3 cells + !
  bf-req 0 8 bdos ;

\ Free any slice, including a file's first slice (BDOS 8 op 2).
: bffree-any ( slice -- r0 )
  2 bf-req !
  0 bf-req 1 cells + !
  bf-req 2 cells + !
  0 bf-req 3 cells + !
  bf-req 0 8 bdos ;

\ Free a whole chain: the continuations through BDOS 8, then the first
\ slice's own header. dir-remove drops the directory entry.
: bf-free-chain ( first -- )
  dup bf-first !
  slice drop
  slice-buf 1 cells + @ bf-next !
  begin
    bf-next @ no-link <>
  while
    bf-next @ slice drop
    slice-buf 1 cells + @ bf-cur !
    bf-next @ bffree drop
    bf-cur @ bf-next !
  repeat
  bf-first @ bffree-any drop ;

: bf-remove ( first -- )
  dup bf-free-chain
  dir-remove ;

\ fcreate with a TEXT type; returns the new first slice or 0xFFFF.
: bf-create ( namea namelen -- slice )
  >z 3 27 bdos ;

\ Fill slice-buf's payload from bf-off and return the count written.
: bf-chunk ( off -- n )
  bf-off !
  sv-u @ bf-off @ - 2040 min
  dup bf-n !
  sv-a @ bf-off @ +  slice-buf 8 cells +  bf-n @ move
  slice-buf 8 cells + bf-n @ +  2040 bf-n @ -  10 fill ;

: bf-save ( a u na nu -- )
  2swap                       \ na nu a u
  sv-u ! sv-a !               \ na nu
  over sv-ra !                \ keep the name across the old-file scan
  dup sv-ru !
  find dup no-link = if drop else bf-remove then
  sv-ra @ sv-ru @ bf-create
  dup no-link = if drop ." save: create failed" cr exit then
  dup bf-first !
  slice drop
  0xFFFF slice-buf 1 cells + !
  0 bf-chunk drop
  slice-flush
  bf-first @ bf-prev !
  2040 bf-off !
  begin
    bf-off @ sv-u @ <
  while
    bf-off @ bf-chunk drop
    sv-ra @ sv-ru @ bf-prev @ bf-alloc
    dup no-link = if drop ." save: chain full" cr exit then
    bf-prev !
    bf-off @ 2040 + bf-off !
  repeat ;
: save ( a u "name" -- )
  parse-target dev-fat
  dup 0< if drop bf-save exit then
  dup 0= if drop bf-save exit then
  drop
  dup 0= if ." save: missing name" cr 2drop 2drop exit then
  sds @ execute ;

: bf-delete ( na nu -- )
  find dup no-link = if drop ." delete: not found" cr exit then
  bf-remove ;
: delete ( "name" -- )
  parse-target dev-fat
  dup 0< if drop bf-delete exit then
  dup 0= if drop bf-delete exit then
  drop
  dup 0= if ." delete: missing name" cr 2drop exit then
  sd-delete-xt @ execute ;

\ Flush the header cache so the redefinitions above are visible. Re-publishing
\ the current head to a scratch cell keeps the dictionary where it is.
variable dev-head drop
here dev-head 0 dict-publish
