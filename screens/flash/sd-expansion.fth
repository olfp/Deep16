\ screens/flash/sd-expansion.fth - raw sectors, block cache and the SD tools.
\
\ Loaded after sd-base and dev on the non-Lila boots:
\     s" dev" need   s" sd-base" need   s" sd-expansion" need
\ Lila uses sd-base alone; this module adds the sector buffer, raw reads and
\ writes, the block cache, the console directory listing and the BF:/SD:
\ runner/loader/editor hooks.
\
\ The file core (open/read/write/close/delete/find/next) lives in sd-base and
\ is not redefined here.

0x8000 constant SD-SEG
: sd-base! ( -- ) SD-SEG seg-base! ;
: sd-io!   ( -- ) 0xF000 seg-base! ;
0 constant sd-big                  \ first cell of the staging area in SD-SEG

create sd-buf 512 cells allot      \ one sector: block cache and I/O staging
variable blk drop
-1 blk !

create sec-req 3 cells allot       \ { lba_lo, lba_hi, dst|src }

\ Raw sectors only need the card, not the filesystem.
: sd-ensure-init ( -- status )
  sd-inited @ if 0 exit then
  sd-init ;

\ ---- raw sectors: block, save-block -----------------------------------
: sd-read ( lba -- n )
  sd-ensure-init ?dup if drop drop -1 exit then
  sec-req !  0 sec-req 1 cells + !
  sd-buf sec-req 2 cells + !
  sec-req 0 31 bdos ;

: sd-write ( lba -- n )
  sd-ensure-init ?dup if drop drop -1 exit then
  sec-req !  0 sec-req 1 cells + !
  sd-buf sec-req 2 cells + !
  sec-req 0 32 bdos ;

: block ( n -- a )
  dup blk @ = if drop sd-buf exit then
  dup sd-read ?dup if ." SD read error " . cr sd-buf exit then
  dup blk ! drop sd-buf ;

: save-block ( -- n )    blk @ sd-write ;

\ ---- directory listing --------------------------------------------------
variable fat-ext drop
variable sd-col drop

\ Bring the card up once and report the same message the dispatcher uses.

\ The displayed 8.3 name is base (up to 8), a dot when there is an extension,
\ then the extension (up to 3). Matching walks that display form, so `pac*`
\ reaches PACMAN.BIN regardless of the extension.
: fat-base-len ( -- n )
  8 0 do
    find-out i + c@ 0x20 = if i unloop exit then
  loop 8 ;
: fat-ext-len ( -- n )
  3 0 do
    find-out 8 + i + c@ 0x20 = if i unloop exit then
  loop 3 ;
: fat-name-len ( -- n )
  fat-base-len
  fat-ext-len dup 0> if 1+ then
  + ;
: fat-name-char ( i -- c )
  dup fat-base-len < if
    find-out + c@ exit
  then
  fat-base-len -
  dup 0= if
    drop
    fat-ext-len 0> if 0x2e else 0 then exit
  then
  1-
  dup fat-ext-len < if find-out 8 + + c@ else drop 0 then ;
: fat-prefix? ( -- f )
  dir-pat-l @ 0 ?do
    i fat-name-char upc
    dir-pat-a @ i + c@ upc <> if 0 unloop exit then
  loop 1 ;
: fat-ext-match? ( -- f )
  dir-pat-l @ fat-ext-len <> if 0 exit then
  dir-pat-a @ dir-pat-l @ find-out 8 + fat-ext-len dir-ci= ;
: fat-match? ( -- f )
  dir-pat-mode @ case
    0 of fat-name-len dir-pat-l @ <> if 0 exit then fat-prefix? endof
    1 of fat-name-len dir-pat-l @ < if 0 exit then fat-prefix? endof
    2 of fat-ext-match? endof
    0
  endcase ;

: .fat-name ( a -- )
  dup 8 + c@ 0x20 <> over 9 + c@ 0x20 <> or
  over 10 + c@ 0x20 <> or fat-ext !
  8 0 do
    dup i + c@ dup 0x20 <> if emit else drop then
  loop
  fat-ext @ if 0x2e emit then
  11 8 do
    dup i + c@ dup 0x20 <> if emit else drop then
  loop
  drop ;

\ Hide system/hidden entries and the 8.3 alias macOS gives AppleDouble
\ metadata (._NAME -> _NAME~N.EXT).
: dir-skip? ( -- f )
  find-out 11 + @ 0x06 and if -1 exit then
  find-out c@ 0x5F <> if 0 exit then
  0
  11 0 do find-out i + c@ 0x7E = or loop
  0<> ;

\ One FAT cell: NAME padded to 12, one space, the size right-aligned in 8,
\ then five spaces. Three cells make 78 columns.
: sd-cell ( -- )
  fat-name-len 12 swap - 0 max >r
  fat-name-len 0 ?do i fat-name-char emit loop
  r> 0 ?do 0x20 emit loop
  0x20 emit
  find-out 14 + @ find-out 15 + @ 8 d.r
  5 0 do 0x20 emit loop ;

: sd-row ( -- )
  sd-cell
  sd-col @ 1+ dup sd-col ! 3 = if cr 0 sd-col ! then ;

: sd-dir-pattern ( a u -- )
  cr
  sd-need 0= if 2drop exit then
  dir-set-pattern if ." dir: bad wildcard" cr exit then
  0 sd-col !
  begin
    find-out snext
    dup 0= if
      drop
      dir-skip? 0= if
        fat-match? if sd-row then
      then
      0
    else
      drop -1
    then
  until
  sd-col @ 0<> if cr then ;

: sd-dir ( -- ) s" *" sd-dir-pattern ;

\ ---- copy and rename ------------------------------------------------------
\ `rename` is copy + delete for now. `copy` handles SD->SD, BF->SD and
\ SD->BF; BF->BF would overwrite both buffers, so it is refused. A BF source
\ is exported up to its text payload; a BF destination is a new TEXT slice and
\ must fit the 2040-cell payload.
variable cp-sh drop
variable cp-dh drop
variable cp-n drop
variable cp-ok drop
variable cp-a drop
variable cp-len drop
variable cp-first drop
variable cp-prev drop
variable cp-cur drop
variable cmp-a drop
variable cmp-u drop
variable cmp-b drop
variable cmp-v drop

: same-name? ( a u b v -- f )
  cmp-v ! cmp-b ! cmp-u ! cmp-a !
  cmp-u @ cmp-v @ <> if 0 exit then
  cmp-u @ 0 ?do
    cmp-a @ i + c@ upc
    cmp-b @ i + c@ upc <> if 0 unloop exit then
  loop 1 ;

: text-slice-len ( a -- n )
  2040
  begin dup 0> while
    2dup 1- 8 cells + + c@
    dup 10 = swap 0= or if 1- else nip exit then
  repeat nip ;

: slice-len ( a -- n )
  dup @ 0x7f and 3 = if text-slice-len else drop 2040 then ;

\ Rename needs a second NUL-terminated name buffer; the base core keeps only
\ one so the boot dictionary stays at two slices.
create zbuf2 32 cells allot
create rename-req 2 cells allot
variable rn-a drop
variable rn-u drop
: >z2 ( addr len -- addrZ )
  dup 31 > if drop 31 then
  dup >r
  zbuf2 swap move
  r@ zbuf2 + 0 swap c!
  r> drop
  zbuf2 ;
: srename ( olda oldu newa newu -- r0 )
  rn-u ! rn-a !
  >z rename-req !
  rn-a @ rn-u @ >z2 rename-req 1 cells + !
  sd-ensure ?dup if -1 exit then
  rename-req 0 9 bdos ;

: sd-sd-copy ( -- )
  0 cp-ok !
  cp-src-a @ cp-src-u @ cp-dst-a @ cp-dst-u @ same-name?
  if ." copy: same file" cr exit then
  cp-src-a @ cp-src-u @ 0 sopen dup 0< if
    drop ." copy: open failed" cr exit
  then cp-sh !
  cp-dst-a @ cp-dst-u @ 1 sopen dup 0< if
    drop ." copy: create failed" cr cp-sh @ sclose drop exit
  then cp-dh !
  begin
    cp-sh @ sd-buf 512 sread dup cp-n ! 0>
  while
    cp-dh @ sd-buf cp-n @ swrite cp-n @ <> if
      ." copy: write failed" cr
      cp-sh @ sclose drop cp-dh @ sclose drop
      cp-dst-a @ cp-dst-u @ sdel drop exit
    then
  repeat
  cp-n @ 0< if
    ." copy: read failed" cr
    cp-sh @ sclose drop cp-dh @ sclose drop
    cp-dst-a @ cp-dst-u @ sdel drop exit
  then
  cp-sh @ sclose drop
  cp-dh @ sclose drop
  1 cp-ok ! ;

: bf-sd-copy ( -- )
  0 cp-ok !
  cp-src-a @ cp-src-u @ find dup 0xffff = if
    drop ." copy: slice not found" cr exit
  then
  cp-first !
  cp-dst-a @ cp-dst-u @ 1 sopen dup 0< if
    drop ." copy: create failed" cr exit
  then cp-dh !
  cp-first @ cp-cur !
  begin
    cp-cur @ no-link <>
  while
    cp-cur @ slice drop
    slice-buf 1 cells + @ cp-n !
    cp-n @ no-link = if
      slice-buf text-slice-len
    else
      2040
    then cp-len !
    cp-dh @ slice-buf 8 cells + cp-len @ swrite cp-len @ <> if
      ." copy: write failed" cr cp-dh @ sclose drop
      cp-dst-a @ cp-dst-u @ sdel drop exit
    then
    cp-n @ cp-cur !
  repeat
  cp-dh @ sclose drop
  1 cp-ok ! ;

: sd-bf-copy ( -- )
  0 cp-ok !
  cp-src-a @ cp-src-u @ find-out sfind 0<> if
    ." copy: file not found" cr exit
  then
  cp-dst-a @ cp-dst-u @ find dup no-link = if
    drop
  else
    bf-remove
  then
  cp-dst-a @ cp-dst-u @ bf-create dup no-link = if
    drop ." copy: create failed" cr exit
  then cp-first !
  cp-first @ slice drop
  0xFFFF slice-buf 1 cells + !
  cp-src-a @ cp-src-u @ 0 sopen dup 0< if
    drop cp-first @ bf-remove ." copy: open failed" cr exit
  then cp-sh !
  cp-sh @ slice-buf 8 cells + 2040 sread dup cp-n !
  0< if
    ." copy: read failed" cr cp-sh @ sclose drop
    cp-first @ bf-remove exit
  then
  slice-buf 8 cells + cp-n @ + 2040 cp-n @ - 10 fill
  slice-flush
  cp-first @ cp-prev !
  begin
    cp-sh @ slice-buf 8 cells + 2040 sread dup cp-n ! 0>
  while
    slice-buf 8 cells + cp-n @ + 2040 cp-n @ - 10 fill
    cp-dst-a @ cp-dst-u @ cp-prev @ bf-alloc
    dup no-link = if
      drop ." copy: chain full" cr cp-sh @ sclose drop
      cp-first @ bf-remove exit
    then
    cp-prev !
  repeat
  cp-n @ 0< if
    ." copy: read failed" cr cp-sh @ sclose drop
    cp-first @ bf-remove exit
  then
  cp-sh @ sclose drop
  1 cp-ok ! ;

: sd-copy-word ( a u srcdev a u dstdev -- )
  0 cp-ok !
  cp-dst-d ! cp-dst-u ! cp-dst-a !
  cp-src-d ! cp-src-u ! cp-src-a !
  cp-src-d @ 0= if
    cp-dst-d @ 0= if
      ." copy: BF to BF is not supported" cr
    else bf-sd-copy then
  else
    cp-dst-d @ 0= if sd-bf-copy else sd-sd-copy then
  then
  cp-ok @ if ." copied" cr then ;

: sd-rename-word ( olda oldu newa newu -- )
  cp-dst-u ! cp-dst-a ! cp-src-u ! cp-src-a !
  cp-src-a @ cp-src-u @ cp-dst-a @ cp-dst-u @ same-name?
  if ." rename: same name" cr exit then
  cp-src-a @ cp-src-u @ cp-dst-a @ cp-dst-u @ srename
  dup 0= if
    drop ." renamed" cr
  else
    dup 10 = if
      drop ." rename: destination exists" cr
    else
      ." rename failed: " . cr
    then
  then ;

\ ---- status words -------------------------------------------------------
: sd-on ( -- )
  sd-ensure 0<> if ." SD: card not ready" cr then ;

: sd ( -- )
  sd-init ?dup if ." SD init error " . else ." SD card ready" then cr ;

\ ---- Forth save vector (installed into dev's sds cell) -----------------
variable save-h drop
: sd-save-word ( a u na nu -- )
  sd-need 0= if 2drop 2drop exit then
  2swap >r >r
  1 sopen save-h !
  save-h @ 0< if
    r> r> 2drop ." save: open failed" cr exit
  then
  save-h @ r> r> swrite drop
  save-h @ sclose drop ;

\ ---- console tool hooks ------------------------------------------------
variable tb-a drop
variable tb-n drop
variable tb-lines drop
: type-buf ( a n -- )
  tb-n ! tb-a !
  0 tb-lines !
  tb-n @ 0 ?do
    tb-a @ i + c@
    dup 10 = if
      drop cr 1 tb-lines +!
      tb-lines @ 23 = if
        i 1+ tb-n @ < if ." -- more --" key drop cr 0 tb-lines ! then
      then
    else
      dup 32 127 within if emit else drop then
    then
  loop ;

: sd-list-word ( a u -- )
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." list: not found: " 2dup type cr 2drop exit then
  0 sopen dup 0< if drop ." list: open failed" cr exit then
  >r
  begin
    r@ sd-buf 512 sread dup 0>
  while
    sd-buf swap type-buf
  repeat drop
  r> sclose drop ;

variable sd-flen drop
variable sd-cut drop
variable sd-fh drop
: sd-fbuf ( -- a ) slice-buf 8 cells + ;
\ Move the unterminated tail of the buffer back to its start.
: sd-tail ( -- )
  sd-flen @ sd-cut @ 1+ - dup 0= if drop 0 sd-flen ! exit then
  dup sd-flen !
  0 ?do
    sd-cut @ 1+ i + sd-fbuf + c@
    i sd-fbuf + c!
  loop ;
: sd-last-lf ( -- )
  -1 sd-cut !
  sd-flen @ 0 ?do
    sd-flen @ 1+ i - 1- dup sd-fbuf + c@ 10 = if
      sd-cut ! leave
    then drop
  loop ;
\ A FAT text file is read in chunks and evaluated up to the last LF of
\ each chunk, so a definition may span chunks and a file may exceed one
\ buffer. The unterminated tail waits at the front of the buffer for the
\ next read. The handle lives in a variable: evaluate-slice re-enters the
\ interpreter and does not preserve a return-stack copy.
: sd-load-word ( a u -- )
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." load: not found: " 2dup type cr 2drop exit then
  0 sopen dup 0< if drop ." load: open failed" cr exit then
  sd-fh !
  0 sd-flen !
  begin
    sd-fh @ sd-fbuf sd-flen @ + 2040 sd-flen @ - sread
    dup 0< if
      drop sd-fh @ sclose drop ." load: read failed" cr exit
    then
    dup 0= if
      drop
      sd-flen @ 0> if sd-fbuf sd-flen @ evaluate-slice then
      sd-fh @ sclose drop exit
    then
    sd-flen @ + sd-flen !
    sd-last-lf
    sd-cut @ 0< if
      \ No LF yet: keep reading unless the buffer is full. The final chunk
      \ may legitimately end without a newline.
      sd-flen @ 2040 < 0= if
        sd-fh @ sclose drop ." load: line longer than 2040 bytes" cr exit
      then
    else
      \ evaluate-slice writes a NUL at buf+u, which must not land on the
      \ carried tail: stop at the LF itself, not one past it.
      sd-cut @ sd-fbuf swap evaluate-slice
      sd-tail
    then
  again ;

variable sd-rleft drop
variable sd-rseg drop
variable sd-roff drop
variable sd-rchunk drop
\ sread delivers one byte per cell; an app file is little-endian words.
: sd-w@ ( n -- w )
  dup 2* sd-buf + c@
  swap 2* 1+ sd-buf + c@ 8 lshift or ;
: sd-run-word ( a u -- )
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." run: not found: " 2dup type cr 2drop exit then
  0 sopen dup 0< if drop ." run: open failed" cr exit then
  >r
  r@ sd-buf 10 sread drop
  0 sd-w@ 0xD16B <> if
    r> sclose drop ." run: not a binary (0xD16B)" cr exit
  then
  3 sd-w@ sd-rleft !
  4 sd-w@ sd-rseg !
  sd-rseg @ seg-base!
  0 sd-roff !
  begin sd-rleft @ 0> while
    sd-rleft @ 2* 512 min sd-rchunk !
    r@ sd-buf sd-rchunk @ sread
    dup 0< over 0= or if drop r> sclose drop ." run: short file" cr sd-io! exit then
    2/ dup >r
    0 ?do
      i sd-w@ sd-roff @ es!
      1 sd-roff +!
    loop
    r> sd-rleft @ swap - sd-rleft !
  repeat
  r> sclose drop
  sd-io!
  sd-rseg @ call-far
  sprites-off ;

\ ---- typed-object files ------------------------------------------------
\ Header: 0xD16F, type, flags, word count, destination segment, then the
\ payload words (little-endian). obj-load copies the payload to the segment
\ and returns the type; a BINARY (type 4) is far-called like `run`.
variable ob-h drop
variable ob-type drop
variable ob-flags drop
variable ob-left drop
variable ob-seg drop
variable ob-off drop
variable ob-n drop
: ob-word ( i -- w )
  2* slice-buf 8 cells + +
  dup c@ swap 1+ c@ 8 lshift or ;
: obj-load ( a u -- type )
  sd-need 0= if 2drop -1 exit then
  2dup find-out sfind 0<> if
    ." obj: not found: " 2dup type cr 2drop -1 exit
  then
  0 sopen dup 0< if drop ." obj: open failed" cr -1 exit then
  >r
  r@ slice-buf 8 cells + 10 sread drop
  0 ob-word 0xD16F <> if
    r> sclose drop ." obj: bad header" cr -1 exit
  then
  1 ob-word ob-type !
  2 ob-word ob-flags !
  3 ob-word ob-left !
  4 ob-word ob-seg !
  ob-seg @ seg-base!
  0 ob-off !
  begin ob-left @ 0> while
    r@ slice-buf 8 cells + ob-left @ 2* 2040 min sread
    dup 0< if
      drop r> sclose drop ." obj: read failed" cr 0xF000 seg-base! -1 exit
    then
    dup 0= if
      drop r> sclose drop ." obj: short file" cr 0xF000 seg-base! -1 exit
    then
    dup 2/ 0 ?do
      slice-buf 8 cells + i 2* + c@
      slice-buf 8 cells + i 2* 1+ + c@ 8 lshift or
      ob-off @ es!
      1 ob-off +!
    loop
    2/ ob-left @ swap - ob-left !
  repeat
  r> sclose drop
  0xF000 seg-base!
  ob-type @ dup 4 = if
    drop ob-seg @ call-far
  then
  ob-type @ ;

: sd-delete-word ( a u -- )
  sd-need 0= if 2drop exit then
  sdel drop ;


\ Install the hooks now that the words exist. sds is owned by sd-base.
' sd-dir-pattern sd-dir-xt !
' sd-list-word sd-list-xt !
' sd-run-word  sd-run-xt !
' sd-load-word sd-load-xt !
' sd-save-word sds !
' sd-delete-word sd-delete-xt !
' sd-copy-word cp-xt !
' sd-rename-word rn-xt !
