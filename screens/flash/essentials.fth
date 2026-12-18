\ screens/flash/essentials.fth - SPI/config flash and the directory/slice tools.
\ Loaded by name from the boot loader after start.

\ ---- SPI master: SD card CS0, config flash CS1 ----------------------------
\ New kernels expose the BDOS-backed spi-ctrl!/spi-xfer (functions 12/13,
\ BIOS f20..f22) and set the capability cell at DS 0xFFC0 on the PSRAM board
\ (the flat BSRAM image keeps the old 0x4D20 cell). An older boot image may
\ still be at 0x100000 while a newer slice image is written to 0x200000
\ (flash:slices), so define the same two words here when the kernel does not.
\ This keeps a slice-only update bootable instead of dying on the first line
\ with "undefined word: spi-ctrl!".
\ A top-level `if` does not skip interpreted source here, so install the
\ fallback from a colon word: it exits at run time on a kernel that has the
\ BDOS words, and otherwise defines them from strings.
: spi-install ( -- )
  0xFFC0 sys@ 0xD16C =  0x4D20 @ 0xD16C =  or if exit then
  s" 0x80 constant spi-ctrl  0x82 constant spi-stat  0x84 constant spi-data  0x86 constant spi-div" evaluate
  s" : spi-ctrl! ( control div -- ) spi-div es! spi-ctrl es! ;" evaluate
  s" : spi-xfer ( c -- c ) spi-data es! begin spi-stat es@ 1 and 0= until spi-data es@ 0xff and ;" evaluate ;
spi-install
\ The flat/nano tile build has no tile-row, but some source modules use it.
\ Define a no-op there so such a load compiles instead of stopping boot.
: row-install ( -- )
  0xFFC0 sys@ 0xD16C = if exit then
  s" : tile-row 2drop 2drop ;" evaluate ;
row-install
variable spi-ctrl-val drop
variable spi-div-val drop
: spi-program ( -- ) spi-ctrl-val @ spi-div-val @ spi-ctrl! ;
: spi-div! ( n -- ) spi-div-val ! spi-program ;
: cs! ( f -- )      3 and spi-ctrl-val ! spi-program ;
: spi> ( c -- c )   0xff and spi-xfer 0xff and ;
: spi! ( c -- )     spi> drop ;

\ ---- config flash, SPI CS1 ------------------------------------------------
: cf-addr ( sector off -- )
  over 4 rshift 0xff and spi!
  over 0xf and 4 lshift
  over 8 rshift 0xf and or spi!
  0xff and spi! drop ;
: cf-wren ( -- )    0 spi-div! 2 cs! 6 spi! 0 cs! ;
: cf-status ( -- b ) 0 spi-div! 2 cs! 5 spi! 0xff spi> 0 cs! ;
: cf-wait ( -- )    begin cf-status 1 and 0= until ;
: cf-id ( -- )
  0 spi-div!  2 cs! 0x9f spi!  hex 0xff spi> . 0xff spi> . 0xff spi> .
  decimal 0 cs! cr ;
: cf-protect ( -- ) cf-wren  2 cs! 1 spi! 0x38 spi!  0 cs! cf-wait ;
: cf-unprotect ( -- ) cf-wren  2 cs! 1 spi! 0x00 spi!  0 cs! cf-wait ;

\ The console attribute cell is BIOS-owned: 0x8000 | text pair << 12 |
\ style << 9, at CS=0x3000 offset 0x0030 (asm/bios_abi.inc BIOS_TEXT_ATTR).
\ Forth reaches it through the ES window; BIOS keeps it in its own data block.
0x0030 constant bios-text-attr

create dir-tmp 8 cells allot
variable game-mark drop
variable add-n drop
variable sn-a drop
variable sn-l drop

\ ---- directory and slice editor ------------------------------------------
: cf-read-burst ( sector -- ) slice-buf cf-burst ;
: slice-force ( -- ) slice-buf dup @ 0x7FFF and swap ! 0 slice-wp ! ;
: slice-create ( n t -- )
  swap slice swap 0x5000 or over !
  0xffff over 1 cells + !
  dup 2 cells + 6 0 fill  dup 8 cells + 2040 10 fill
  0 slice-wp ! drop ;
: slice-name! ( addr len -- )
  12 min dup sn-l ! drop sn-a !  6 0 do
    i 2* sn-l @ < if
      sn-a @ i 2* + c@
      i 2* 1+ sn-l @ < if sn-a @ i 2* 1+ + c@ 8 lshift or then
    else 0 then
    slice-buf 2 cells + i cells + !
  loop ;
: slice-flush ( -- )
  slice-wp @ if ." slice: write protected" cr exit then
  slice-buf slice-sec @ 2048 slice-write
  0< if ." slice: write failed" cr else ." slice written" cr then ;
: .name ( a -- )
  2 cells + 6 0 do
    dup i cells + @  ( a c )
    dup 0xff and dup 32 127 within if emit else drop then
    8 rshift dup 32 127 within if emit else drop then
  loop drop ;
: .slice-type ( n -- )
  case
    0  of ." EMPTY  " endof
    1  of ." TEST   " endof
    2  of ." SPRITE " endof
    3  of ." TEXT   " endof
    4  of ." BINARY " endof
    5  of ." PCM    " endof
    6  of ." FONT   " endof
    7  of ." DIR    " endof
    8  of ." PACKED " endof
    9  of ." RLL    " endof
    10 of ." ULAW   " endof
    11 of ." CHUNK  " endof
    12 of ." SCREEN " endof
    13 of ." SYSTEM " endof
    14 of ." DICT   " endof
    15 of ." HEAP   " endof
    ." ?      "
  endcase ;
: dir ( -- )
  cr ." type    slice  name" cr
  0 slice 255 0 do
    dup i 8 * cells +  ( a e )
    dup 1 cells + @ dup 0xffff <> if
      ."   " over @ 0xff and .slice-type ."  " dup 5 u.r  ."  " over .name cr
    then 2drop
  loop drop ;
: find ( addr len -- n ) slice-find ;

\ The boot image stages only read-slice. Replace that core with the full BDOS
\ from its binary slice. boot-once calls this before the menu, so save and
\ restore the source slice link: slice-find and slice reuse slice-buf.
variable bd-link drop
create need-if-xt2 0 ,
variable bd-left drop
variable bd-src drop
variable bd-dst drop
\
\ bd reads the `bdos` chapter through slice-buf. While a slice is being
\ evaluated, slice-buf *is* the source, so bd saves the source slice number
\ and re-reads that slice afterwards: the interpreter's place in the text is
\ still valid, and the caller's link is back in the header.
create bd-sec 0 ,
: bd-keep ( -- )
  bd-link @ slice-buf 1 cells + !
  bd-sec @ slice drop ;
\ Copy n words from bd-src to ES:bd-dst, advancing both cells. ES is 0x4000.
: bd-copy ( n -- )
  begin dup 0> while
    bd-src @ @ bd-dst @ es!
    bd-src @ cell+ bd-src !
    bd-dst @ cell+ bd-dst !
    1-
  repeat drop ;
: bd ( -- )
  slice-sec @ bd-sec !
  slice-buf 1 cells + @ bd-link !
  0xFFC0 sys@ 0xD16C <> if bd-keep exit then
  0x4000 seg-base! 0 es@ 0xF880 = 0= if
    0xF000 seg-base! bd-keep exit then
  0xF000 seg-base!
  s" bdos" slice-find dup 0xffff = if
    drop bd-keep exit then
  slice 8 cells + dup @ 0xD16B <> if
    drop bd-keep exit then
  dup 3 cells + @ bd-left !
  dup 5 cells + bd-src !
  drop
  0 bd-dst !
  0x4000 seg-base!
  bd-left @ 2035 min dup bd-copy bd-left @ swap - bd-left !
  slice-buf 1 cells + @
  begin dup 0xffff <> bd-left @ 0> and while
    dup slice 8 cells + bd-src !
    bd-left @ 2040 min dup bd-copy bd-left @ swap - bd-left !
    drop
    slice-buf 1 cells + @
  repeat drop
  0xF000 seg-base!
  bd-keep ;

\ The top-level effects of the source load, callable again after a snapshot
\ restore. It must not define words or allot: it runs after `here` is published.
\ The native boot loader has already replaced the staged read-slice core with
\ the full BDOS/FAT chapter before Forth starts, so boot-finish no longer
\ reads the `bdos` chain itself. `bd` stays available as a manual reload word.
: boot-finish ( -- )
  boot.msg
  need-if-xt2 @ if-need-xt ! ;
\ The source boot needs the same top-level effects as a snapshot restore.
: boot-once ( -- ) boot-loaded @ 0= if boot-finish then ;
' boot-finish snapshot-init !

0xFFFF constant no-link
5 constant game-hdr
0xF000 constant io-seg
variable gnext drop
variable goff drop
variable gleft drop
variable gseg drop
variable gentry drop
: gcopy ( a n -- )              \ copy n words from DS:a to ES:goff
  gseg @ seg-base!
  0 do
    dup @  goff @ es!
    goff @ 1+ goff !
    cell+
  loop drop
  io-seg seg-base! ;
: game-load ( a n -- seg )
  find dup no-link = if drop ." slice: not found" cr 0 exit then
  gnext !
  io-seg seg-base!
  gnext @ slice 8 cells +                    ( payload )
  dup @ 0xD16B <> if drop ." slice: bad header" cr 0 exit then
  dup 2 cells + @ gentry !
  dup 3 cells + @ gleft !
  dup 4 cells + @ gseg !
  0 goff !
  game-hdr cells +  gleft @ 2035 min          ( src n )
  dup gleft @ swap - gleft !
  gcopy
  gnext @ slice 1 cells + @ gnext !
  begin
    gleft @ 0>  gnext @ no-link <>  and
  while
    gnext @ slice 8 cells +                  ( src )
    2040 gleft @ min                         ( src n )
    dup gleft @ swap - gleft !
    gcopy
    gnext @ slice 1 cells + @ gnext !
  repeat
  io-seg seg-base!
  gseg @ ;

\ Hide every sprite: OAM holds 64 descriptors of two words each at 0xF600.
\ The boot path also clears OAM, so a reset cannot leave a game sprite behind;
\ the shell calls reset-gfx after an app/game returns to restore the graphics
\ scene, and cls clears the map when a prompt needs a blank screen.
0xF600 constant oam-seg
: sprites-off ( -- )
  oam-seg seg-base!
  128 0 do 0 i es! loop
  io-seg seg-base! ;
: slice-run ( a u -- )
  \ FORTH.EXE owns the active slots; app/game launching moved to the shell.
  2drop ." run: exit Forth (bye) to launch apps" cr ;
: run ( "name" -- ) bl word count slice-run ;
: ted ( -- ) s" ted" slice-run ;
: nedit ( -- ) ted ;
: load ( "name" -- ) bl word count need ;

: dir-add ( n -- )
  dup add-n ! slice  8 0 do dup i cells + @ dir-tmp i cells + ! loop drop
  0 slice drop slice-force 255 0 do
    slice-buf 8 cells + i 8 * cells +  ( e )
    dup 1 cells + @ 0xffff = if
      dir-tmp over 8 move
      dir-tmp @ 0x0fff and over !
      add-n @ over 1 cells + !
      drop slice-flush unloop exit
    then drop
  loop ;
: dir-remove ( n -- )
  0 slice drop slice-force 255 0 do
    slice-buf 8 cells + i 8 * cells +  ( n e )
    dup 1 cells + @ 2 pick = if
      dup 8 cells -1 fill 2drop slice-flush unloop exit
    then drop
  loop drop ;
: slice-alloc ( -- n )
  512 1 do i slice
    dup @ 0xffff = if drop i unloop exit then
    slice-valid? 0= if i unloop exit then
  loop 0 ;

\ ---- save the running dictionary as a new DICT chain ----------------------
\ save-dict ( a u -- ) captures [snapshot-base @, here) as a DICT profile.
\ The metadata records the baseline head, so a fresh boot can adopt it. The
\ chain is written first and the directory entry last; an entry of the same
\ name is removed afterwards, so a power loss leaves the old snapshot intact.
\ The state cells live in dict.fth below snapshot-base and are not captured.
: sd-set ( v i -- ) cells sd-meta + ! ;
: sd-name-copy ( a u -- )
  12 min dup sd-len !
  0 do
    dup i + c@ sd-name-buf i cells + c!
  loop drop ;
: sd-meta-build ( -- )
  0xD1C7 0 sd-set
  1 1 sd-set
  0 2 sd-set
  snapshot-init @ if 3 else 0 then 3 sd-set
  dict-base 4 sd-set
  snapshot-base @ 5 sd-set
  here 6 sd-set
  here snapshot-base @ - 7 sd-set
  snapshot-prior-head @ 8 sd-set
  snapshot-head-cell @ 9 sd-set
  snapshot-head-cell @ @ 10 sd-set
  image-id 12 sd-set 11 sd-set
  here unused + 13 sd-set
  snapshot-init @ 14 sd-set ;
: sd-checks ( -- )
  snapshot-base @ here snapshot-base @ - dict-sum
  16 sd-set 15 sd-set
  sd-meta 17 dict-sum nip 17 sd-set ;
: save-dict ( a u -- )
  sd-name-copy
  snapshot-base @ sd-start !
  here sd-end !
  sd-end @ sd-start @ - dup sd-count ! sd-left !
  sd-left @ 0 > 0= if ." save-dict: empty" cr exit then
  sd-start @ here > if ." save-dict: bad range" cr exit then
  sd-meta-build
  sd-name-buf sd-len @ slice-find sd-old !
  slice-alloc dup 0= if drop ." save-dict: no free slice" cr exit then
  sd-first !
  1 sd-slices !
  sd-first @ 14 slice-create
  sd-name-buf sd-len @ slice-name!
  sd-checks
  sd-meta slice-buf 8 cells + 18 move
  sd-start @ slice-buf 26 cells + sd-count @ 2022 min move
  slice-flush
  sd-first @ sd-prev !
  sd-start @ sd-count @ 2022 min + sd-start !
  sd-left @ sd-count @ 2022 min - sd-left !
  begin
    sd-left @ 0 >
  while
    slice-alloc dup 0= if drop ." save-dict: full" cr exit then
    sd-next !
    sd-prev @ slice drop
    sd-next @ slice-buf 1 cells + !
    slice-flush
    sd-next @ 14 slice-create
    sd-start @ slice-buf 8 cells + sd-left @ 2040 min move
    slice-flush
    sd-next @ sd-prev !
    sd-start @ sd-left @ 2040 min + sd-start !
    sd-left @ sd-left @ 2040 min - sd-left !
    sd-slices @ 1+ sd-slices !
  repeat
  sd-first @ dir-add
  sd-old @ 0xffff <> sd-old @ sd-first @ <> and if
    sd-old @ dir-remove
  then
  ." saved " sd-count @ . ." words in " sd-slices @ . ." slices" cr ;
: unpack ( src dst u -- )
  0 do
    over i cells + @
    dup 0xff and 2 pick i 2* cells + c!
    8 rshift 0xff and 1 pick i 2* 1+ cells + c!
  loop 2drop ;
\ A packed slice carries two characters per cell, so one slice holds twice the
\ text a TEXT slice does - but the loader takes one half at a time, and a
\ definition cannot span the two calls.  The unpacked half needs a buffer of
\ its own: the source is no longer copied into a text-buf.  `included` reads
\ that buffer a line at a time, so the load ends the line, as it always did.
\
\ The buffer is taken from the dictionary the first time a packed slice is
\ loaded.  A board that never loads one does not pay for it, and a board
\ that does pays for it once.
create p-buf 0 ,
: p-screen ( n which -- )
  dup 0 2 within 0= if ." p-screen: 0 or 1" cr 2drop exit then
  p-buf @ 0= if here p-buf ! 2040 cells allot then
  swap slice 8 cells + swap 1020 cells * +
  p-buf @ 1020 unpack p-buf @ 2040 included ;

\ ---- serial console and XMODEM (recovered from the retired edit slice) ----
: u 0xF000 seg-base! ;
: serial-emit ( c -- ) u begin 0x40 es@ 2 and until 0x42 es! ;
: serial-key ( -- c ) u begin 0x40 es@ 1 and until 0x42 es@ 0xff and ;
: mirror-on ( -- ) u 0x64 es@ 0x80 or 0x64 es! ;
: mirror-off ( -- ) u 0x64 es@ 0x7f and 0x64 es! ;
variable sl drop variable xl drop variable xk drop variable xh drop variable xa drop variable xf drop
: serial ( -- )
  ." serial: interpreted, Ctrl-D exits" cr
  0 sl !
  mirror-on ." ser> " mirror-off
  begin
    begin u 0x40 es@ 1 and 0<> if serial-key 1 else key? if key 1 else 0 then then until
    dup 4 = if drop cr exit then
    dup 13 = over 10 = or if
      drop cr 13 serial-emit 10 serial-emit
      u 0x64 es@ >r mirror-on
      pad sl @ ['] evaluate catch ?dup if ." serial: error " . cr else ." ok" cr then
      u r> 0x64 es!
      0 sl !
      mirror-on ." ser> " mirror-off
    else
      dup 8 = over 0x7f = or if
        drop sl @ if 8 emit 32 emit 8 emit sl @ 1- sl ! then
      else
        dup 32 127 within if
          dup emit sl @ 128 < if pad sl @ + c! sl @ 1+ sl ! else drop then
        else drop then
      then
    then
  again ;
: crc-block ( a u -- crc )
  0 swap 0 ?do over i + c@ 8 lshift xor
  8 0 do dup 0x8000 and if 1 lshift 0x1021 xor else 1 lshift then loop
  0xffff and loop nip ;
: x-ack ( -- ) 6 serial-emit ;
: x-nak ( -- ) 0x15 serial-emit ;
: x-recv ( -- )
  begin
    xa @ if exit then
    key? if key drop 1 xa ! exit then
    u 0x40 es@ 1 and 0<> if
      serial-key
      dup 1 = if drop 0 xh !
        here xl @ + 128 + dup 66 serial-read
        dup 66 <> if 2drop 1 xa ! exit then drop
        dup 66 + xf ! xf @ 66 unpack
        xf @ c@ xf @ 1+ c@ 0xff xor <> if x-nak exit then
        xl @ 128 + unused 1024 - u> if x-nak exit then
        xf @ 2 + 128 crc-block
        xf @ 130 + c@ 8 lshift xf @ 131 + c@ or <>
        if x-nak exit then
        xf @ c@ xk @ =
        if xf @ 2 + here xl @ + 128 move
          xl @ 128 + xl !
          xk @ 1+ 0xff and xk !
          ." ." x-ack
        else
          xf @ c@ xk @ 1- 0xff and = if ." =" x-ack else x-nak then
        then
        exit
      then
      dup 4 = if xh @ 0= if drop x-ack 2 xa ! exit then then drop
    then
  again ;
: xmodem ( -- )
  16 0 do key? if key drop then loop
  u 1 0x46 es!
  1 xk ! 1 xh ! 0 xa ! 0 xl !
  ." xmodem: receiving (CRC). Press key to abort" cr
  0x43 serial-emit
  begin xa @ 0= while x-recv repeat
  xa @ 1 = if 0x18 serial-emit 0x18 serial-emit ." xmodem: aborted" cr exit then
  begin xl @ if here xl @ + 1- c@ dup 0x1a = swap 0 = or else false then while xl @ 1- xl ! repeat
  xl @ allot cr ." xmodem: " xl @ . ." bytes" cr
  here xl @ - xl @ included ;
