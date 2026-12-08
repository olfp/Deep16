\ screens/flash/sd.fth - SD card and FAT32 access through the BDOS.
\
\ The card itself is driven by the BDOS chapter at CS=0x4000. Everything here
\ is a thin Forth wrapper around functions 30..39; no SPI primitives are used
\ in this file, so `bdos` ( arg1 arg4 fn -- r0 ) in the kernel is the only
\ bridge. File names are passed as ( addr len ) and copied into a NUL-
\ terminated buffer; mode 0 opens for read, mode 1 overwrites or creates.

create sd-buf 6144 cells allot      \ staging sector + 11 include sectors
variable blk drop                   \ cached block number for `block`
-1 blk !

create sec-req 3 cells allot        \ { lba_lo, lba_hi, dst|src }
create fat-req 3 cells allot        \ { handle, dst|src, len }
create find-req 2 cells allot       \ { nameZ|0, out }
create find-out 16 cells allot      \ name[11], attr, clus lo/hi, size lo/hi
create zbuf 32 cells allot          \ NUL-terminated name staging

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
\ sfind looks a name up; r0 = 0 found, 1 not found, -1 error. snext walks
\ the root, one entry per call.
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

\ ---- raw sectors: block, save-block and include ------------------------
\ The block layer keeps one sector in sd-buf and re-reads when `blk` moves.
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

\ A screen is one 512-byte sector of text: lines separated by LF, padded
\ with LF. include reads count sectors into the staging area and then hands
\ the 11-sector payload to `included`. -1 blk ! drops the block cache.
: include ( first count -- )
  dup 11 > if ." include: at most 11 sectors" cr 2drop exit then
  dup 512 * >r
  0 ?do
    -1 blk !
    dup i + sd-read drop
    sd-buf  sd-buf 512 + i 512 * +  512 move
  loop
  drop r>
  sd-buf 512 + swap included ;

: sd ( -- )
  sd-init ?dup if ." SD init error " . else ." SD card ready" then cr ;
