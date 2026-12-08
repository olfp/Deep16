\ screens/flash/sd.fth - SD card and FAT32, minimized and loaded on demand.
\
\ The card driver and the FAT32 core live in the BDOS chapter at CS=0x4000
\ (functions 30..39). This file is the Forth surface: the low-level FAT words,
\ the device-aware tools' SD hooks, and `sd-on`. It is loaded after dev:
\     s" dev" need   s" sd-card" need
\ The dictionary cost is kept small: one 512-cell sector buffer and the small
\ request/name records. The 6,144-cell staging area and the on-demand `include`
\ payload live in segment SD-SEG (0x8000), not in DS.
\
\ File names are passed as ( addr len ) and copied into a NUL-terminated
\ buffer; mode 0 opens for read, mode 1 overwrites or creates. Binaries for
\ `run` use the .BIN extension and start with the 0xD16B slice header.

0x8000 constant SD-SEG
: sd-base! ( -- ) SD-SEG seg-base! ;
: sd-io!   ( -- ) 0xF000 seg-base! ;
0 constant sd-big                  \ first cell of the staging area in SD-SEG

create sd-buf 512 cells allot      \ one sector: block cache and I/O staging
variable blk drop
-1 blk !

create sec-req 3 cells allot       \ { lba_lo, lba_hi, dst|src }
create fat-req 3 cells allot       \ { handle, dst|src, len }
create find-req 2 cells allot      \ { nameZ|0, out }
create find-out 16 cells allot     \ name[11], attr, clus lo/hi, size lo/hi
create zbuf 32 cells allot         \ NUL-terminated name staging

\ ---- name helper ---------------------------------------------------------
\ ( addr len -- addrZ ) copies at most 31 characters and appends a NUL.
: >z ( addr len -- addrZ )
  dup 31 > if drop 31 then
  dup >r
  zbuf swap move
  r@ zbuf + 0 swap c!
  r> drop
  zbuf ;

\ ---- status and mounting ------------------------------------------------
\ One card / one FAT volume. The flags let the file words bring the card up
\ on first use: a failed init clears them, so the next access retries.
variable sd-inited drop
variable fat-mounted drop

: sd-init ( -- status )
  0 0 30 bdos
  dup 0= sd-inited !
  dup 0= if 0 fat-mounted ! then ;
: fat-mount ( -- status )
  0 0 33 bdos
  dup 0= if 1 sd-inited ! 1 fat-mounted ! else 0 fat-mounted ! then ;
\ Bring the FAT volume up if needed; 0 = ready.
: sd-ensure ( -- status )
  fat-mounted @ if 0 exit then
  sd-inited @ 0= if sd-init ?dup if exit then then
  fat-mount ;
\ Raw sectors only need the card, not the filesystem.
: sd-ensure-init ( -- status )
  sd-inited @ if 0 exit then
  sd-init ;

\ ---- file handles -------------------------------------------------------
: sopen ( addr len mode -- handle )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  >r >z r> 34 bdos ;
: sclose ( handle -- status )
  sd-ensure ?dup if drop drop -1 exit then
  0 37 bdos ;
: sdel ( addr len -- status )
  sd-ensure ?dup if 2drop drop -1 exit then
  >z 0 38 bdos ;

: sread ( handle dst len -- n )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 35 bdos ;

: swrite ( handle src len -- n )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 36 bdos ;

\ ---- directory lookup and listing --------------------------------------
: sfind ( addr len out -- r0 )
  >r >z
  sd-ensure ?dup if r> drop drop -1 exit then
  r> find-req 1 cells + !
  find-req !
  find-req 0 39 bdos ;

: snext ( out -- r0 )
  sd-ensure ?dup if drop drop -1 exit then
  find-req 1 cells + !
  0 find-req !
  find-req 0 39 bdos ;

variable fat-ext drop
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

\ Hide the system/hidden entries and the 8.3 alias macOS gives its AppleDouble
\ metadata (._NAME -> _NAME~N.EXT). Real long names still show their alias.
: dir-skip? ( -- f )
  find-out 11 + @ 0x06 and if -1 exit then
  find-out c@ 0x5F <> if 0 exit then
  0
  11 0 do find-out i + c@ 0x7E = or loop
  0<> ;

: sd-dir ( -- )
  cr
  sd-ensure ?dup if ." SD: " . cr exit then
  begin
    find-out snext
    dup 0= if
      drop
      dir-skip? 0= if
        find-out .fat-name
        0x20 emit
        find-out 14 + @ find-out 15 + @ d.
        cr
      then
      0
    else
      drop -1
    then
  until ;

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

\ ---- lazy mount ---------------------------------------------------------
: sd-need ( -- f )
  sd-ensure 0<> if ." SD: card not ready" cr 0 exit then 1 ;
: sd-on ( -- )
  sd-ensure 0<> if ." SD: card not ready" cr then ;

: sd ( -- )
  sd-init ?dup if ." SD init error " . else ." SD card ready" then cr ;

\ Paginated text output for the SD list hook.
variable tb-a drop
variable tb-n drop
variable tb-lines drop
: type-buf ( a n -- )
  tb-n ! tb-a !
  0 tb-lines !
  0 tb-n @ ?do
    tb-a @ i + c@
    dup 32 127 within if emit
    else
      dup 10 = if
        cr 1 tb-lines +!
        tb-lines @ 23 = if
          i 1+ tb-n @ < if ." -- more --" key drop cr 0 tb-lines ! then
        then
      then
    then
    drop
  loop ;

\ ---- device-tool hooks --------------------------------------------------
\ Paginated list: stream the file through sd-buf and type-buf.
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

\ Source load: one 2,040-byte slice buffer, interpreted by evaluate-slice.
variable sd-slen drop
: sd-load-word ( a u -- )
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." load: not found: " 2dup type cr 2drop exit then
  find-out 14 + @ dup 2040 > if
    drop ." load: file is larger than 2040 bytes" cr 2drop exit
  then
  sd-slen !
  0 sopen dup 0< if drop ." load: open failed" cr exit then
  >r
  r@ slice-buf 8 cells + sd-slen @ sread drop
  r> sclose drop
  sd-slen @ 0> if
    slice-buf 8 cells + sd-slen @ evaluate-slice
  then ;

\ Binary run: the file is the same 0xD16B payload a type-4 slice carries.
variable sd-rleft drop
variable sd-rseg drop
variable sd-roff drop
variable sd-rchunk drop
: sd-run-word ( a u -- )
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." run: not found: " 2dup type cr 2drop exit then
  0 sopen dup 0< if drop ." run: open failed" cr exit then
  >r
  r@ sd-buf 10 sread drop
  sd-buf @ 0xD16B <> if
    r> sclose drop ." run: not a binary (0xD16B)" cr exit
  then
  sd-buf 3 cells + @ sd-rleft !
  sd-buf 4 cells + @ sd-rseg !
  sd-rseg @ seg-base!
  0 sd-roff !
  begin sd-rleft @ 0> while
    sd-rleft @ 512 min sd-rchunk !
    r@ sd-buf sd-rchunk @ sread
    dup 0< over 0= or if drop r> sclose drop ." run: short file" cr sd-io! exit then
    dup 2/ >r
    0 ?do
      sd-buf i cells + @ sd-roff @ es!
      1 sd-roff +!
    loop
    r> sd-rleft @ swap - sd-rleft !
  repeat
  r> sclose drop
  sd-io!
  sd-rseg @ call-far
  sprites-off ;

\ Save: ( a u na nu -- ) writes the caller's buffer to the named file.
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

: sd-delete-word ( a u -- )
  sd-need 0= if 2drop exit then
  sdel drop ;

: sd-edit-word ( a u -- )
  2drop ." edit SD: not available yet (BF: only)" cr ;

\ Install the hooks now that the words exist.
: sd-dir-word ( -- ) sd-need 0= if exit then sd-dir ;
' sd-dir-word sd-dir-xt !
' sd-list-word sd-list-xt !
' sd-edit-word sd-edit-xt !
' sd-run-word  sd-run-xt !
' sd-load-word sd-load-xt !
' sd-save-word sds !
' sd-delete-word sd-delete-xt !
