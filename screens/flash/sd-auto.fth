\ screens/flash/sd-auto.fth - card-swap detection for the FAT layer.
\
\ Loaded after the plain SD surface:
\     s" dev" need   s" sd-card" need   s" sd-auto" need
\ It redefines the SD/FAT words (and their device hooks) with a small
\ per-volume table, so a card that is swapped or pulled between accesses is
\ noticed without unplugging anything or power-cycling the board.
\
\ Volume 0 is the removable SD card. Volume 1 is reserved for the on-board
\ configuration flash; there is no block device for it yet, so its words
\ answer "not ready" without disturbing volume 0.
\
\ Detection has two parts:
\   A. a failed I/O drops the cached mount and brings the volume up once
\      more before the operation is retried;
\   B. after a quiet period (1 s) the FAT32 volume serial at BPB byte 67 is
\      compared with the one recorded at mount time. A different serial (or
\      no readable BPB) means the card changed: remount before the access.
\
\ The mount itself is unchanged: SD init is BDOS 30, mount is 33.
\
\ Everything internal is named va-*. The public SD words are only aliases at
\ the end: redefining a word and then calling it again inside the same load
\ misses the new header in the kernel's header cache.

2 constant vol-max
create vol-tab vol-max 8 * cells allot
vol-tab vol-max 8 * cells 0 fill

\ Field layout, one 8-cell record per volume:
\   0 inited   1 mounted   2 serial-lo  3 serial-hi
\   4 part-lo  5 part-hi   6 last-probe tick   7 flags (bit 0: swappable)
: vol ( n -- a ) 8 * cells vol-tab + ;
1 0 vol 7 cells + !          \ volume 0 (SD) is removable
: vol-inited? ( v -- f ) vol @ 0<> ;
: vol-mounted? ( v -- f ) vol 1 cells + @ 0<> ;
: vol-swappable? ( v -- f ) vol 7 cells + @ 1 and 0<> ;

\ The board's 32-bit millisecond timer, low half. Only differences matter.
: vol-now ( -- n ) 0xF000 seg-base! 0x22 es@ ;

\ ---- init, mount state --------------------------------------------------
: vol-init ( v -- status )
  dup 0<> if drop -1 exit then
  drop
  0 0 30 bdos
  if
    0 0 vol !
    0 0 vol 1 cells + !
    -1
  else
    1 0 vol !
    0
  then ;

: vol-ensure-init ( v -- status )
  dup vol-inited? if drop 0 exit then
  vol-init ;

\ Drop the cached mount. The next access mounts again (which re-inits the
\ card in the BDOS), so a reseated card and a real card change look alike.
: vol-invalidate ( v -- ) vol 1 cells + 0 swap ! ;

\ ---- fingerprint: FAT32 volume serial and partition start --------------
variable vp-slo drop
variable vp-shi drop
variable vp-plo drop
variable vp-phi drop
variable vp-ok drop
variable vp-lo drop
variable vp-hi drop

\ A sector cell holds one byte, so a byte offset is also a cell offset.
: vbyte ( a -- n ) @ 0xFF and ;

: sd-read-raw ( lo hi -- n )
  vp-hi ! vp-lo !
  vp-lo @ sec-req !
  vp-hi @ sec-req 1 cells + !
  sd-buf sec-req 2 cells + !
  sec-req 0 31 bdos ;

: sd-write-raw ( lo hi -- n )
  vp-hi ! vp-lo !
  vp-lo @ sec-req !
  vp-hi @ sec-req 1 cells + !
  sd-buf sec-req 2 cells + !
  sec-req 0 32 bdos ;

\ Read LBA 0, follow an MBR FAT32 partition when there is one, then read the
\ BPB at byte 67 for the volume serial. vp-ok is 0 when there is no usable
\ fingerprint (no card, no signature, unreadable sector).
: sd-fingerprint ( -- )
  0 vp-ok !
  0 vol-ensure-init 0<> if exit then
  0 0 sd-read-raw if exit then
  sd-buf 510 + vbyte 0x55 <>
  sd-buf 511 + vbyte 0xAA <> or if exit then
  sd-buf 450 + vbyte dup 0x0B = swap 0x0C = or if
    sd-buf 454 + vbyte
      sd-buf 455 + vbyte 8 lshift or vp-plo !
    sd-buf 456 + vbyte
      sd-buf 457 + vbyte 8 lshift or vp-phi !
  else
    0 vp-plo !
    0 vp-phi !
  then
  vp-plo @ vp-phi @ sd-read-raw if exit then
  sd-buf 510 + vbyte 0x55 <>
  sd-buf 511 + vbyte 0xAA <> or if exit then
  sd-buf 67 + vbyte
    sd-buf 68 + vbyte 8 lshift or vp-slo !
  sd-buf 69 + vbyte
    sd-buf 70 + vbyte 8 lshift or vp-shi !
  1 vp-ok !
  -1 blk ! ;

\ ---- mount, probe -------------------------------------------------------
: vol-stamp ( v -- ) vol-now swap vol 6 cells + ! ;

: vol-mount ( v -- status )
  dup 0<> if drop -1 exit then
  drop
  sd-fingerprint
  vp-ok @ 0= if -1 exit then
  0 0 33 bdos
  if
    0 0 vol 1 cells + !
    -1
  else
    1 0 vol !
    1 0 vol 1 cells + !
    vp-slo @ 0 vol 2 cells + !
    vp-shi @ 0 vol 3 cells + !
    vp-plo @ 0 vol 4 cells + !
    vp-phi @ 0 vol 5 cells + !
    vol-now 0 vol 6 cells + !
    0
  then ;

\ True when the card's fingerprint differs from the one at mount time, or
\ when no fingerprint can be read at all.
: vol-probe ( v -- f )
  dup 0<> if drop -1 exit then
  dup vol-stamp
  sd-fingerprint
  vp-ok @ 0= if drop -1 exit then
  dup vol 2 cells + @ vp-slo @ <>
  over vol 3 cells + @ vp-shi @ <> or
  over vol 4 cells + @ vp-plo @ <> or
  over vol 5 cells + @ vp-phi @ <> or
  swap drop ;

: vol-due? ( v -- f )
  vol-now swap vol 6 cells + @ -
  1000 u< 0= ;

: vol-ensure ( v -- status )
  dup vol-mounted? if
    dup vol-due? if
      dup vol-swappable? if
        dup vol-probe if dup vol-invalidate then
      then
    then
    dup vol-mounted? if drop 0 exit then
  then
  dup vol-ensure-init ?dup if
    nip exit
  then
  vol-mount ;

\ A failed operation may mean the card moved. Drop the mount and bring it up
\ once; true tells the caller it is worth retrying the operation.
: vol-recover ( v -- f )
  dup vol-invalidate
  vol-mount 0= ;

\ ---- the SD surface, now volume aware --------------------------------
: va-init ( -- status ) 0 vol-init ;
: va-mount ( -- status ) 0 vol-mount ;
: va-ensure-init ( -- status )
  0 vol-ensure-init dup if
    drop
    0 vol-invalidate
    0 vol-ensure-init
  then ;
: va-ensure ( -- status )
  0 vol-ensure dup if
    drop
    0 vol-invalidate
    0 vol-ensure
  then ;

variable op-a drop
variable op-u drop
variable op-m drop
variable op-h drop
variable op-d drop
variable op-l drop

: va-open ( a u mode -- handle )
  op-m ! op-u ! op-a !
  va-ensure 0<> if -1 exit then
  op-a @ op-u @ op-m @ >r >z r> 34 bdos
  dup 0< if
    drop
    0 vol-recover if
      op-a @ op-u @ op-m @ >r >z r> 34 bdos
    else -1 then
  then ;

: va-close ( handle -- status )
  op-h !
  va-ensure 0<> if -1 exit then
  op-h @ 0 37 bdos
  dup if
    drop
    0 vol-recover if op-h @ 0 37 bdos else -1 then
  then ;

: va-del ( a u -- status )
  op-u ! op-a !
  va-ensure 0<> if -1 exit then
  op-a @ op-u @ >z 0 38 bdos
  dup if
    drop
    0 vol-recover if op-a @ op-u @ >z 0 38 bdos else -1 then
  then ;

: va-read ( h d l -- n )
  op-l ! op-d ! op-h !
  va-ensure 0<> if -1 exit then
  op-h @ op-d @ op-l @
  fat-req 2 cells + ! fat-req 1 cells + ! fat-req !
  fat-req 0 35 bdos
  dup 0< if
    drop
    0 vol-recover if
      op-h @ op-d @ op-l @
      fat-req 2 cells + ! fat-req 1 cells + ! fat-req !
      fat-req 0 35 bdos
    else -1 then
  then ;

: va-write ( h s l -- n )
  op-l ! op-d ! op-h !
  va-ensure 0<> if -1 exit then
  op-h @ op-d @ op-l @
  fat-req 2 cells + ! fat-req 1 cells + ! fat-req !
  fat-req 0 36 bdos
  dup 0< if
    drop
    0 vol-recover if
      op-h @ op-d @ op-l @
      fat-req 2 cells + ! fat-req 1 cells + ! fat-req !
      fat-req 0 36 bdos
    else -1 then
  then ;

\ Lookup failure is a normal answer (the file may simply be absent), so these
\ two only make sure the volume is up; they do not remount on a miss.
: va-find ( a u out -- r0 )
  op-m ! op-u ! op-a !
  va-ensure 0<> if -1 exit then
  op-a @ op-u @ >z op-m @ find-req 1 cells + !
  find-req !
  find-req 0 39 bdos ;

: va-next ( out -- r0 )
  op-m !
  va-ensure 0<> if -1 exit then
  op-m @ find-req 1 cells + !
  0 find-req !
  find-req 0 39 bdos ;

: va-dir ( -- )
  cr
  va-ensure ?dup if ." SD: " . cr exit then
  begin
    find-out va-next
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

\ ---- raw sectors, block cache ------------------------------------------
: va-read-lba ( lo hi -- n )
  va-ensure-init 0<> if 2drop -1 exit then
  sd-read-raw ;

: va-write-lba ( lo hi -- n )
  va-ensure-init 0<> if 2drop -1 exit then
  sd-write-raw ;

: va-rdsec ( lba -- n )
  op-m !
  op-m @ 0 va-read-lba
  dup if
    drop
    0 vol-recover if op-m @ 0 va-read-lba else -1 then
  then ;

: va-wrsec ( lba -- n )
  op-m !
  op-m @ 0 va-write-lba
  dup if
    drop
    0 vol-recover if op-m @ 0 va-write-lba else -1 then
  then ;

: va-block ( n -- a )
  dup blk @ = if drop sd-buf exit then
  dup va-rdsec ?dup if ." SD read error " . cr sd-buf exit then
  dup blk ! drop sd-buf ;

: va-save-block ( -- n ) blk @ va-wrsec ;

\ ---- status words -------------------------------------------------------
: va-need ( -- f )
  va-ensure 0<> if ." SD: card not ready" cr 0 exit then 1 ;

: va-on ( -- )
  va-ensure 0<> if ." SD: card not ready" cr then ;

: va-sd ( -- )
  va-init ?dup if ." SD init error " . else ." SD card ready" then cr ;

\ ---- device-tool hooks (same surface as sd.fth, new words) ------------
: va-list ( a u -- )
  va-need 0= if 2drop exit then
  2dup find-out va-find
  0<> if ." list: not found: " 2dup type cr 2drop exit then
  0 va-open dup 0< if drop ." list: open failed" cr exit then
  >r
  begin
    r@ sd-buf 512 va-read dup 0>
  while
    sd-buf swap type-buf
  repeat drop
  r> va-close drop ;

variable sd-slen drop
: va-load ( a u -- )
  va-need 0= if 2drop exit then
  2dup find-out va-find
  0<> if ." load: not found: " 2dup type cr 2drop exit then
  find-out 14 + @ dup 2040 > if
    drop ." load: file is larger than 2040 bytes" cr 2drop exit
  then
  sd-slen !
  0 va-open dup 0< if drop ." load: open failed" cr exit then
  >r
  r@ slice-buf 8 cells + sd-slen @ va-read drop
  r> va-close drop
  sd-slen @ 0> if
    slice-buf 8 cells + sd-slen @ evaluate-slice
  then ;

variable sd-rleft drop
variable sd-rseg drop
variable sd-roff drop
variable sd-rchunk drop
: va-run ( a u -- )
  va-need 0= if 2drop exit then
  2dup find-out va-find
  0<> if ." run: not found: " 2dup type cr 2drop exit then
  0 va-open dup 0< if drop ." run: open failed" cr exit then
  >r
  r@ sd-buf 10 va-read drop
  sd-buf @ 0xD16B <> if
    r> va-close drop ." run: not a binary (0xD16B)" cr exit
  then
  sd-buf 3 cells + @ sd-rleft !
  sd-buf 4 cells + @ sd-rseg !
  sd-rseg @ seg-base!
  0 sd-roff !
  begin sd-rleft @ 0> while
    sd-rleft @ 512 min sd-rchunk !
    r@ sd-buf sd-rchunk @ va-read
    dup 0< over 0= or if drop r> va-close drop ." run: short file" cr sd-io! exit then
    dup 2/ >r
    0 ?do
      sd-buf i cells + @ sd-roff @ es!
      1 sd-roff +!
    loop
    r> sd-rleft @ swap - sd-rleft !
  repeat
  r> va-close drop
  sd-io!
  sd-rseg @ call-far
  sprites-off ;

variable save-h drop
: va-save ( a u na nu -- )
  va-need 0= if 2drop 2drop exit then
  2swap >r >r
  1 va-open save-h !
  save-h @ 0< if
    r> r> 2drop ." save: open failed" cr exit
  then
  save-h @ r> r> va-write drop
  save-h @ va-close drop ;

: va-delete ( a u -- )
  va-need 0= if 2drop exit then
  va-del drop ;

: va-edit ( a u -- )
  2drop ." edit SD: not available yet (BF: only)" cr ;

: va-dir-word ( -- ) va-need 0= if exit then va-dir ;

\ ---- publish the redefinitions, then point the device hooks at them ------
: sd-init ( -- status ) va-init ;
: fat-mount ( -- status ) va-mount ;
: sd-ensure-init ( -- status ) va-ensure-init ;
: sd-ensure ( -- status ) va-ensure ;
: sopen ( a u mode -- handle ) va-open ;
: sclose ( handle -- status ) va-close ;
: sdel ( a u -- status ) va-del ;
: sread ( h d l -- n ) va-read ;
: swrite ( h s l -- n ) va-write ;
: sfind ( a u out -- r0 ) va-find ;
: snext ( out -- r0 ) va-next ;
: sd-dir ( -- ) va-dir ;
: sd-read ( lba -- n ) va-rdsec ;
: sd-write ( lba -- n ) va-wrsec ;
: block ( n -- a ) va-block ;
: save-block ( -- n ) va-save-block ;
: sd-need ( -- f ) va-need ;
: sd-on ( -- ) va-on ;
: sd ( -- ) va-sd ;
: sd-dir-word ( -- ) va-dir-word ;
: sd-list-word ( a u -- ) va-list ;
: sd-load-word ( a u -- ) va-load ;
: sd-run-word ( a u -- ) va-run ;
: sd-save-word ( a u na nu -- ) va-save ;
: sd-delete-word ( a u -- ) va-delete ;
: sd-edit-word ( a u -- ) va-edit ;

: sd-install1 ( -- ) s" ' sd-dir-word sd-dir-xt !" evaluate ;
: sd-install2 ( -- ) s" ' sd-list-word sd-list-xt !" evaluate ;
: sd-install3 ( -- ) s" ' sd-edit-word sd-edit-xt !" evaluate ;
: sd-install4 ( -- ) s" ' sd-run-word sd-run-xt !" evaluate ;
: sd-install5 ( -- ) s" ' sd-load-word sd-load-xt !" evaluate ;
: sd-install6 ( -- ) s" ' sd-save-word sds !" evaluate ;
: sd-install7 ( -- ) s" ' sd-delete-word sd-delete-xt !" evaluate ;
variable auto-head drop
here auto-head 0 dict-publish
' sd-install1 catch drop
' sd-install2 catch drop
' sd-install3 catch drop
' sd-install4 catch drop
' sd-install5 catch drop
' sd-install6 catch drop
' sd-install7 catch drop
