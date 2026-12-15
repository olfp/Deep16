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
variable ld8 drop 0 ld8 !   \ bumped by every open/close/delete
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
  1 ld8 +!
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
  1 ld8 +!
  sd-ensure 0<> if drop -1 exit then
  0 37 bdos ;
: sdel ( addr len -- status )
  1 ld8 +!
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

\ ---- streamed FAT text loader (re-entrant) --------------------------------
\ A source may `need` another file from a top-level line (chessui pulls in
\ chess, its art and its sound; snake-full pulls in snake-simple). The BDOS
\ keeps one open file at a time, so a nested need queues the name, ends the
\ current evaluation at the token and resumes the parent by reopening and
\ skipping to the byte after the token once the child is done. The active
\ level's buffer is the shared slice-buf; lines are at most 128 bytes.
2 constant ld0
create ld1 ld0 13 * allot
variable ld2 drop -1 ld2 !
variable ld3 drop
variable ld4 drop
variable ld5 drop
variable ld6 drop -1 ld6 !
variable ld7 drop
variable ld8 drop 0 ld8 !
variable ld9 drop
variable lda drop
variable ldb drop
create ldc 10 ,
4 constant ldd
create lde ldd 13 * allot
variable ldf drop 0 ldf !
variable ldg drop 0 ldg !
: ldh ( -- a ) ld2 @ 13 * ld1 + ;
: ldi ( -- a ) slice-buf 8 cells + ;
: ldj ( a u rec -- )
  >r
  dup 12 min dup r@ !
  r> 1 cells + ( a u n dst )
  rot drop swap move ;
: ldk ( a u -- )
  ldg @ 1+ 3 and ldf @ = if 2drop exit then
  ldg @ 13 * lde + ldj
  ldg @ 1+ 3 and ldg ! ;
: ldl ( -- a u )
  ldf @ 13 * lde +
  ldf @ 1+ 3 and ldf !
  count ;
: ldm ( n -- )
  ld3 @ >r
  ld3 @ + dup ld3 !
  r> u< if 1 ld4 +! then ;
: ldn ( n -- )
  ld3 @ >r
  ld3 @ swap - dup ld3 !
  r> > if -1 ld4 +! then ;
: ldo ( n -- )
  lda @ >r
  lda @ swap - dup lda !
  r> > if -1 ldb +! then ;
: ldp ( -- )
  ld6 @ 0< 0= if ld6 @ sclose drop -1 ld6 ! then
  ld2 @ 1- ld2 ! ;
: sd-load-word ( a u -- )
  sd-need 0= if 2drop exit then
  ld2 @ 1+ ld0 < 0= if 2drop ." load: nesting too deep" cr exit then
  ld2 @ 1+ ld2 !
  ldh ldj
  ldh count find-out sfind
  0<> if ." load: not found: " ldh count type cr ldp exit then
  0 ld3 ! 0 ld4 ! 0 ld5 ! 0 ld9 !
  begin
    ld5 @ 2040 < if
      ld6 @ 0< ld7 @ ld8 @ <> or if
        ld6 @ 0< 0= if ld6 @ sclose drop -1 ld6 ! then
        ldh count 0 sopen
        dup 0< if drop ." load: open failed" cr ldp exit then
        dup ld6 ! drop
        ld8 @ ld7 !
        ld3 @ lda ! ld4 @ ldb !
        begin ldb @ 0> lda @ 0> or while
          ldb @ 0= if 2040 ld5 @ - lda @ min
          else 2040 ld5 @ - then
          >r
          ld6 @ ldi ld5 @ + r> sread
          dup 0> 0= if drop ." load: read failed" cr ldp exit then
          ldo
        repeat
      then
      ld6 @ ldi ld5 @ + 2040 ld5 @ - sread
      dup 0< if drop ." load: read failed" cr ldp exit then
      dup 0= if drop
        ld5 @ 0> if
          ldi ld5 @ evaluate-slice
          ld9 @ 0<> if
            ld5 @ ld9 @ - ldn
            0 ld5 ! 0 ld9 !
            ld6 @ 0< 0= if ld6 @ sclose drop -1 ld6 ! then
            begin ldf @ ldg @ <> while
              ld3 @ >r ld4 @ >r
              ldl sd-load-word
              r> ld4 ! r> ld3 !
            repeat
          else
            ldp exit
          then
        else
          ldp exit
        then
      then
      dup ld5 @ + ld5 !
      ldm
    then
    ld5 @ 0= if ldp exit then
    -1 lda !
    ld5 @ ldb !
    begin ldb @ 0> while
      ldb @ 1- ldb !
      ldb @ ldi + c@ ldc @ =
      if ldb @ lda ! 0 ldb ! then
    repeat
    lda @ 0< if
      ld5 @ 2040 < 0= if
        ." load: line longer than 128 bytes" cr ldp exit
      then
    else
      ld5 @ lda @ 1+ - dup 128 > if
        drop ." load: line longer than 128 bytes" cr ldp exit
      then drop
      ldi lda @ + 1 cells + c@ ldb !
      ldi lda @ 1+ evaluate-slice
      ld9 @ 0<> if
        ld5 @ ld9 @ - ldn
        0 ld5 ! 0 ld9 !
        ld6 @ 0< 0= if ld6 @ sclose drop -1 ld6 ! then
        begin ldf @ ldg @ <> while
          ld3 @ >r ld4 @ >r
          ldl sd-load-word
          r> ld4 ! r> ld3 !
        repeat
      else
        ldb @ ldi lda @ + 1 cells + c!
        ldi lda @ + 1 cells +
        ldi
        ld5 @ lda @ 1+ -
        dup ld5 !
        move
      then
    then
  again ;
: if-file ( a u -- a u' )
  2dup s" ." search if 2drop exit then 2drop
  over c@ 32 or 117 = over 9 = and if 2drop s" UTIL.FTH" exit then
  over c@ 32 or 103 = over 8 = and if 2drop s" GFX.FTH" exit then
  over c@ 32 or 115 = 2 pick 1+ c@ 32 or 100 = and over 12 = and if 2drop s" SDEXP.FTH" exit then
  over c@ 32 or 99 = over 9 = and if 2drop s" CHESSART.FTH" exit then
  over c@ 32 or 99 = over 11 = and if
    over 5 + c@ 32 or 117 = if 2drop s" CHESSART.FTH" else 2drop s" CHESSSND.FTH" then exit
  then
  swap lda !
  zbuf ldb !
  begin dup 0> while
    1-
    lda @ c@
    dup 45 = if drop
    else
      dup 96 > over 123 < and if 32 - then
      ldb @ zbuf 7 + < if
        ldb @ c!
        1 ldb +!
      else drop then
    then
    1 lda +!
  repeat
  drop
  ldb @ s" .FTH" rot swap move
  zbuf ldb @ zbuf - 4 + ;
: need-if ( a u -- )
  ." Loading " 2dup type cr
  if-file
  ld2 @ 0< if
    -1 0 41 bdos >r
    1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !
    sd-load-word
    r> 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !
  else
    ldk
    source drop >in @ + 0 swap c!
    >in @ ld9 !
  then ;
' need-if need-if-xt2 !

\ The save vector and the Forth `save` helper deliberately live in the
\ expansion, so this core stays below the 2-slice base-dict headroom. Lila
\ will call sopen/swrite/sclose directly; the Forth tool layer keeps sds.
