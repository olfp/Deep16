\ screens/flash/sd-base.fth - the FAT file core, loaded into the base dict.
\
\ Lila and the on-demand expansion share this surface: mount, open, close,
\ read, write, delete and the directory walk. It uses only DS request and
\ record cells, never the raw-sector buffer, so it can stay small enough for
\ the base dictionary.
\
\ Load it after the BDOS chapter is installed:
\     s" sd-base" need   (then optionally s" sd-expansion" need)
\
\ The one-handle boundary is the BDOS's: fat_open keeps a single f_h_valid
\ record, so file operations are serialized. A future multi-handle API needs
\ a BDOS table, not a wider Forth surface.

create zbuf 32 cells allot
variable sd-inited drop
variable fat-mounted drop
create fat-req 3 cells allot
create find-req 2 cells allot
create find-out 16 cells allot

\ ( addr len -- addrZ ) copies at most 31 characters and appends a NUL.
: >z ( addr len -- addrZ )
  dup 31 > if drop 31 then
  dup >r
  zbuf swap move
  r@ zbuf + 0 swap c!
  r> drop
  zbuf ;

\ ---- mount --------------------------------------------------------------
: sd-init ( -- status )
  0 0 30 bdos
  dup 0= sd-inited !
  dup 0= if 0 fat-mounted ! then ;
: fat-mount ( -- status )
  -1 0 33 bdos
  dup 0= if 1 sd-inited ! 1 fat-mounted ! else 0 fat-mounted ! then ;
\ Bring the FAT volume up if needed; 0 = ready. BDOS 40 owns the 1 s
\ quiet period and the volume-serial comparison; this word owns the remount
\ policy. It is called before every file operation, so the check is one BDOS
\ call that returns immediately until the quiet period has passed.
: sd-ensure ( -- status )
  fat-mounted @ if
    -1 0 41 bdos 0= if
      0 0 40 bdos
      dup 0= if drop 0 exit then
      dup 1 = if
        drop
        0 fat-mounted !
        fat-mount
        exit
      then
      drop
      0 fat-mounted !
      0 sd-inited !
      -1 exit
    then
    0 exit
  then
  -1 0 41 bdos 0= if sd-inited @ 0= if sd-init ?dup if exit then then then
  fat-mount ;

: sd-need ( -- f )
  sd-ensure 0<> if ." SD: card not ready" cr 0 exit then 1 ;

\ ---- volume selection ---------------------------------------------------
\ BDOS 41 selects the FAT device (0 SD, 1 IF). Changing it invalidates any
\ open handle, so callers select once before a command, not mid-stream.
: fat-dev@ ( -- dev ) -1 0 41 bdos ;
: use-if ( -- )
  fat-dev@ 1 = if exit then
  1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited ! ;
: use-sd ( -- )
  fat-dev@ 0 = if exit then
  0 0 41 bdos drop 0 fat-mounted ! 0 sd-inited ! ;

\ ---- files --------------------------------------------------------------
variable op-m drop
: sopen ( addr len mode -- handle )
  op-m !
  sd-ensure 0<> if -1 exit then
  >z op-m @ 34 bdos
  dup 0< if
    drop
    0 fat-mounted !
    0 sd-inited !
    sd-ensure 0<> if -1 exit then
    zbuf op-m @ 34 bdos
  then ;
: sclose ( handle -- status )
  sd-ensure 0<> if drop -1 exit then
  0 37 bdos ;
: sdel ( addr len -- status )
  sd-ensure 0<> if 2drop -1 exit then
  >z 0 38 bdos
  dup if 0 fat-mounted ! 0 sd-inited ! then ;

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

\ ---- directory walk -----------------------------------------------------
: sfind ( addr len out -- r0 )
  >r >z
  sd-ensure ?dup if r> drop 2drop -1 exit then
  r> find-req 1 cells + !
  find-req !
  find-req 0 39 bdos ;

: snext ( out -- r0 )
  sd-ensure ?dup if drop drop -1 exit then
  find-req 1 cells + !
  0 find-req !
  find-req 0 39 bdos ;

variable sd-flen drop
variable sd-cut drop
variable sd-fh drop
variable sd-n drop
create sd-tailb 128 cells allot
: sd-fbuf ( -- a ) slice-buf 8 cells + ;
\ A FAT text file is read in chunks and evaluated up to the last LF of each
\ chunk, the way `screen` evaluates a source slice. The scan and the tail copy
\ stay inline: the kernel keeps an open definition's control-flow placeholders
\ on the return stack, so no helper word may return between evaluations.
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
    -1 sd-cut !
    sd-flen @ sd-n !
    begin sd-n @ 0> while
      sd-n @ 1- sd-n !
      sd-n @ sd-fbuf + c@ 10 = if sd-n @ sd-cut ! 0 sd-n ! then
    repeat
    sd-cut @ 0< if
      sd-flen @ 2040 < 0= if
        sd-fh @ sclose drop ." load: line longer than 2040 bytes" cr exit
      then
    else
      sd-flen @ sd-cut @ 1+ - dup 128 > if
        drop sd-fh @ sclose drop ." load: line longer than 128 bytes" cr exit
      then
      drop
      0 sd-n !
      begin sd-n @ sd-flen @ sd-cut @ 1+ - < while
        sd-cut @ 1+ sd-n @ + sd-fbuf + c@
        sd-n @ sd-tailb + c!
        1 sd-n +!
      repeat
      sd-cut @ 1+ sd-n !
      begin sd-n @ 2040 < while
        10 sd-n @ sd-fbuf + c!
        1 sd-n +!
      repeat
      sd-fbuf 2040 evaluate-slice
      sd-flen @ sd-cut @ 1+ - sd-flen !
      0 sd-n !
      begin sd-n @ sd-flen @ < while
        sd-n @ sd-tailb + c@
        sd-n @ sd-fbuf + c!
        1 sd-n +!
      repeat
    then
  again ;

: if-file ( a u -- a u' )
  2dup s" base" compare 0= if 2drop s" BASE.FTH" exit then
  2dup s" utilities" compare 0= if 2drop s" UTIL.FTH" exit then
  2dup s" graphics" compare 0= if 2drop s" GFX.FTH" exit then
  2dup s" audio" compare 0= if 2drop s" AUDIO.FTH" exit then
  2dup s" games" compare 0= if 2drop s" GAMES.FTH" exit then
  2dup s" sd-expansion" compare 0= if 2drop s" SDEXP.FTH" exit then
  2dup s" sd-inc" compare 0= if 2drop s" SDINC.FTH" exit then
  2dup s" dev" compare 0= if 2drop s" DEV.FTH" exit then
  2dup s" lilasd" compare 0= if 2drop s" LILASD.FTH" exit then
  2dup s" hello" compare 0= if 2drop s" HELLO.FTH" exit then
  2dup s" snake-simple" compare 0= if 2drop s" SNAKESI.FTH" exit then
  2dup s" snake-pretty" compare 0= if 2drop s" SNAKEPR.FTH" exit then
  2dup s" snake-full" compare 0= if 2drop s" SNAKEFU.FTH" exit then
  2dup s" snake-art" compare 0= if 2drop s" SNAKEAR.FTH" exit then
  2dup s" lila" compare 0= if 2drop s" LILA.FTH" exit then
  2dup s" lila-lib" compare 0= if 2drop s" LILALIB.FTH" exit then
  2dup s" asm" compare 0= if 2drop s" ASM.FTH" exit then
  2dup s" chess" compare 0= if 2drop s" CHESS.FTH" exit then
  2dup s" chessui-art" compare 0= if 2drop s" CHESSART.FTH" exit then
  2dup s" chess-art" compare 0= if 2drop s" CHESSART.FTH" exit then
  2dup s" chess-sound" compare 0= if 2drop s" CHESSSND.FTH" exit then
  2dup s" chessui" compare 0= if 2drop s" CHESSUI.FTH" exit then
  2drop s" " ;
: need-if ( a u -- )
  ." Loading " 2dup type cr
  if-file dup 0= if 2drop ." need: no IF source" cr exit then
  -1 0 41 bdos >r
  1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !
  sd-load-word
  r> 0 41 bdos drop 0 fat-mounted ! 0 sd-inited ! ;
' need-if need-if-xt2 !

\ The save vector and the Forth `save` helper deliberately live in the
\ expansion, so this core stays below the 2-slice base-dict headroom. Lila
\ will call sopen/swrite/sclose directly; the Forth tool layer keeps sds.
