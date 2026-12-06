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
: sd-init ( -- status )       0 0 30 bdos ;
: fat-mount ( -- status )     0 0 33 bdos ;

\ ---- file handles -------------------------------------------------------
: sopen ( addr len mode -- handle )
  >r >z r> 34 bdos ;
: sclose ( handle -- status ) 0 37 bdos ;
: sdel ( addr len -- status ) >z 0 38 bdos ;

: sread ( handle dst len -- n )
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 35 bdos ;

: swrite ( handle src len -- n )
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 36 bdos ;

\ ---- directory lookup and listing --------------------------------------
\ sfind looks a name up; r0 = 0 found, 1 not found, -1 error. snext walks
\ the root, one entry per call.
: sfind ( addr len out -- r0 )
  >r >z
  r> find-req 1 cells + !
  find-req !
  find-req 0 39 bdos ;

: snext ( out -- r0 )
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
  8 11 do
    dup i + c@ dup 0x20 <> if emit else drop then
  loop
  drop ;

: sd-dir ( -- )
  begin
    find-out snext
    dup 0= if
      find-out .fat-name
      0x20 emit
      find-out 14 + @ find-out 15 + @ d.
      cr
      drop 0
    else
      drop -1
    then
  until ;

\ ---- raw sectors: block, save-block and include ------------------------
\ The block layer keeps one sector in sd-buf and re-reads when `blk` moves.
: sd-read ( lba -- n )
  sec-req !  0 sec-req 1 cells + !
  sd-buf sec-req 2 cells + !
  sec-req 0 31 bdos ;

: sd-write ( lba -- n )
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
