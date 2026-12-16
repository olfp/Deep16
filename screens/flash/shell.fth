\ screens/flash/shell.fth - resident built-in shell and .EXE loader.
\ Commands: dir, copy, rename/ren, delete/del, run, load, list, ted.
\ The default file/execution device is IF:; explicit BF:, SD:, IF: select a
\ device. Unknown bare tokens are offered to shell-try by the kernel.

: upc ( c -- c ) dup 0x61 0x7B within if 0x20 - then ;
: zq ( c -- f )
  dup 0x30 0x39 within if drop 1 exit then
  upc 0x41 0x5B within ;
variable za drop
variable zb drop
variable zd drop
variable ze drop
variable zf drop
variable zg drop
variable zh drop
variable zi drop
: zc ( a u b v -- f )
  zi ! zh ! zg ! zf !
  zg @ zi @ <> if 0 exit then
  zg @ 0 ?do
    zf @ i + c@ upc zh @ i + c@ upc <> if 0 unloop exit then
  loop 1 ;

: zp ( a u -- f )
  over za ! dup zb !
  dup 0= if 2drop 0 zb ! 1 zd ! 0 exit then
  over c@ 0x2a = if
    dup 1 = if 2drop 0 zb ! 1 zd ! 0 exit then
    over 1+ c@ dup 0x2a = if drop 2drop -1 exit then
    zq if 2drop -1 exit then
    dup 2 < if 2drop -1 exit then
    over 2 + za ! dup 2 - zb !
    2drop 2 zd !
    zb @ 0 ?do
      za @ i + c@ 0x2a = if -1 unloop exit then
    loop 0 exit
  then
  2dup + 1- c@ 0x2a = if
    1 zd ! zb @ 1- zb !
  else 0 zd ! then
  2drop
  zb @ 0 ?do
    za @ i + c@ 0x2a = if -1 unloop exit then
  loop 0 ;

: zv ( a u -- a' u' dev )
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
variable zdf drop
: zs ( a u -- a u dev )
  zv dup 0< if drop 2 1 zdf ! else 0 zdf ! then ;
: za? ( attr -- f )
  dup 0x80 and if 0x40 and 0x40 = else drop 1 then ;
: zl ( dev -- )
  case 1 of use-sd endof 2 of use-if endof drop endcase ;

\ ---- FAT directory walk ------------------------------------------------
: zbl ( -- n )
  8 0 do find-out i + c@ 0x20 = if i unloop exit then loop 8 ;
: zel ( -- n )
  3 0 do find-out 8 + i + c@ 0x20 = if i unloop exit then loop 3 ;
: znl ( -- n )
  zbl zel dup 0> if 1+ then + ;
: znc ( i -- c )
  dup zbl < if find-out + c@ exit then
  zbl -
  dup 0= if drop zel 0> if 0x2e else 0 then exit then
  1-
  dup zel < if find-out 8 + + c@ else drop 0 then ;
: zpx ( -- f )
  zb @ 0 ?do
    i znc upc
    za @ i + c@ upc <> if 0 unloop exit then
  loop 1 ;
: zem ( -- f )
  zb @ zel <> if 0 exit then
  za @ zb @ find-out 8 + zel zc ;
: zm ( -- f )
  zd @ case
    0 of znl zb @ <> if 0 exit then zpx endof
    1 of znl zb @ < if 0 exit then zpx endof
    2 of zem endof
    0
  endcase ;
: zsk ( -- f )
  find-out 11 + @ 0x06 and if -1 exit then
  find-out c@ 0x5F <> if 0 exit then
  0 11 0 do find-out i + c@ 0x7E = or loop 0<> ;
: zce ( -- )
  znl 12 swap - 0 max >r
  znl 0 ?do i znc emit loop
  r> 0 ?do 0x20 emit loop
  0x20 emit
  find-out 14 + @ find-out 15 + @ 8 d.r
  5 0 do 0x20 emit loop ;
: zrw ( -- )
  zce
  ze @ 1+ dup ze ! 3 = if cr 0 ze ! then ;
: zfd ( a u -- )
  dup 0= if 2drop s" *" then
  zp if ." dir: bad wildcard" cr exit then
  cr 0 ze !
  sd-need 0= if exit then
  begin
    find-out snext dup 0= if
      drop
      zsk 0= if zm if zrw then then
      0
    else drop -1 then
  until
  ze @ 0<> if cr then ;

\ ---- delete / rename / copy -------------------------------------------
: delete ( "name" -- )
  bl word count dup 0= if 2drop ." delete: missing name" cr exit then
  zs
  dup 0= if drop bf-delete exit then
  dup 1 = if drop use-sd else drop use-if then
  sd-need 0= if 2drop exit then
  sdel drop ;
: del delete ;

create zz2 32 cells allot
create zrq 2 cells allot
: >z2 ( a u -- aZ )
  dup 31 > if drop 31 then
  dup >r zz2 swap move
  r@ zz2 + 0 swap c!
  r> drop zz2 ;
variable z1 drop
variable z2 drop
variable z3 drop
variable z4 drop
: zrr ( oa ou na nu -- r0 )
  z3 ! z4 ! z2 ! z1 !
  z1 @ z2 @ >z zrq !
  z4 @ z3 @ >z2 zrq 1 cells + !
  sd-need 0= if -1 exit then
  zrq 0 9 bdos ;

create zta 32 cells allot
variable ztu drop
variable ztd drop
create zsc 32 cells allot
variable zsl drop
variable zsd drop
: zps ( -- f )
  bl word count dup 0= if 2drop 0 exit then
  zs ( a u dev )
  ztd ! ( a u )
  dup 31 min dup ztu !
  >r drop r>
  zta swap move
  1 ;
: zss ( -- )
  ztu @ zsl ! ztd @ zsd !
  zta zsc zsl @ move ;
: zrn ( -- )
  zps 0= if ." rename: missing name" cr exit then
  zss
  zps 0= if ." rename: missing new name" cr exit then
  ztd @ zsd @ <> if
    ." rename: both names must be on one volume" cr exit
  then
  ztd @ 0= if ." rename: BF: not supported" cr exit then
  zsc zsl @ zta ztu @ zc if
    ." rename: same name" cr exit then
  ztd @ zl
  zsc zsl @ zta ztu @ zrr
  dup 0= if drop ." renamed" cr
  else dup 10 = if drop ." rename: destination exists" cr
  else ." rename failed: " . cr then then ;
: rename zrn ;
: ren zrn ;

: zcp ( -- )
  zps 0= if ." copy: missing name" cr exit then
  zss
  zps 0= if ." copy: missing destination" cr exit then
  zsc zsl @ zsd @ zta ztu @ ztd @ cp-xt @ execute ;
: copy zcp ;

\ ---- FAT text list -----------------------------------------------------
: zlf ( a u -- )
  sd-need 0= if 2drop exit then
  0 sopen dup 0< if drop ." list: open failed" cr exit then >r
  begin
    r@ slice-buf 512 sread dup 0>
  while
    0 ?do
      slice-buf i + c@
      dup 10 = if drop cr else dup 32 127 within if emit else drop then then
    loop
  repeat drop
  r> sclose drop ;

\ ---- .EXE loader and dispatch -----------------------------------------
create zfn 16 cells allot
variable zfl drop
variable zb1 drop
variable ze1 drop
variable zdt drop
variable zsa drop
variable zsu drop
variable xh drop
variable xp drop
variable xl drop
variable xe drop
variable xs drop
variable xk drop
variable xg drop
variable xo drop
variable xn drop
variable xnc drop
variable xes drop
variable xeo drop
variable zat drop
variable ztv drop
variable zst drop
variable xef drop

: zex ( a u -- f )
  zsu ! zsa ! 0 zfl ! 0 zb1 ! 0 ze1 ! 0 zdt !
  zsu @ 0= if 0 exit then
  zsu @ 12 > if 0 exit then
  zsu @ 0 do
    zsa @ i + c@ upc
    dup 0x2E = if
      drop
      zdt @ 0<> if 0 unloop exit then
      1 zdt !
      zfl @ zb1 !
      0x2E zfn zfl @ + c! 1 zfl +!
    else
      dup zq 0= if drop 0 unloop exit then
      zfn zfl @ + c! 1 zfl +!
      zdt @ if 1 ze1 +! then
    then
  loop
  zfl @ 0= if 0 exit then
  zdt @ 0= if
    zfl @ 8 > if 0 exit then
    0x2E zfn zfl @ + c! 1 zfl +!
    0x45 zfn zfl @ + c! 1 zfl +!
    0x58 zfn zfl @ + c! 1 zfl +!
    0x45 zfn zfl @ + c! 1 zfl +!
  else
    zb1 @ 1 9 within 0= if 0 exit then
    ze1 @ 1 4 within 0= if 0 exit then
    ze1 @ 3 <> if 0 exit then
    zfn zfl @ + 3 - c@ 0x45 <> if 0 exit then
    zfn zfl @ + 2 - c@ 0x58 <> if 0 exit then
    zfn zfl @ + 1 - c@ 0x45 <> if 0 exit then
  then 1 ;

: xby ( -- b )
  xp @ xl @ < 0= if
    xh @ 0< if 1 xe ! 0 exit then
    xh @ slice-buf 512 sread
    dup 0> if xl ! 0 xp !
    else drop 1 xe ! 0 exit then
  then
  slice-buf xp @ + c@
  1 xp +! ;
: xwd ( -- w ) xby xby 8 lshift or ;
: xws ( -- w ) xwd dup xs +! ;
: xbd ( -- f )
  xh @ 0< 0= if xh @ sclose drop then
  -1 xh ! 0xF000 seg-base! 0 ;
: xcp ( -- )
  xg @ seg-base!
  xn @ 0 ?do
    xe @ if leave then
    xws xe @ if drop leave then
    xo @ es! 1 xo +!
  loop
  0xF000 seg-base! ;
: xld ( -- f )
  0 xe ! 0 xs ! -1 xh !
  zfn zfl @ 0 sopen dup xh !
  0< if drop 0 exit then
  0 xp ! 0 xl !
  xwd 0xD16E <> if xbd exit then
  xwd 1 <> if xbd exit then
  xwd drop
  xwd xk !
  xwd xes !
  xwd xeo !
  xwd dup 0= if drop xbd exit then
  dup 32 > if drop xbd exit then xnc !
  0 xef !
  xnc @ 0 ?do
    xws xg !
    xws xo !
    xws xn !
    xe @ if xbd unloop exit then
    xg @ 0x5000 u< if xbd unloop exit then
    xg @ 0xF000 u< 0= if xbd unloop exit then
    xo @ xn @ + dup xo @ u< if drop xbd unloop exit then drop
    xg @ xes @ = if
      xeo @ xo @ u< 0= xeo @ xo @ xn @ + u< and if 1 xef ! then
    then
    xcp
    xe @ if xbd unloop exit then
  loop
  xe @ if xbd exit then
  xef @ 0= if xbd exit then
  xs @ xk @ <> if xbd exit then
  xh @ sclose drop -1 xh !
  1 ;
: zlk ( -- f )
  zfn zfl @ find-out sfind zst !
  zst @ 0<> if
    zst @ 1 = if 0 exit then
    zdf @ if 0 exit then
    sd-need drop -2 exit
  then
  find-out 11 + @ zat !
  zat @ za? if 1 else -1 then ;
: zgo ( -- f )
  xld 0= if
    ." " zfn zfl @ type ." : bad executable" cr 0 exit then
  xeo @ 0xFA01 !
  zat @ 0x40 and if 1 else 0 then 0xFA02 !
  xes @ call-far
  0 0xFA01 ! 0 0xFA02 !
  zat @ 0x40 and 0= if sprites-off then 1 ;
: zrf ( -- )
  zlk dup 0= if drop
    ." " zfn zfl @ type ." : not found" cr exit then
  dup -2 = if drop exit then
  dup 0< if drop
    ." " zfn zfl @ type ." : invalid attribute" cr exit then
  drop zgo drop ;
: zrb ( dev -- )
  zl zrf ;
: shell-try ( a u -- f )
  zs
  dup ztv !
  0= if slice-run 1 exit then
  zex 0= if 0 exit then
  ztv @ zrb
  1 ;

\ ---- commands ----------------------------------------------------------
: ztn ( a u -- )
  zsu ! zsa ! 0 zfl ! 0 zdt !
  zsu @ 0 do
    zsa @ i + c@ upc
    dup 0x2E = if 1 zdt ! then
    zfn zfl @ + c! 1 zfl +!
  loop
  zdt @ 0= if
    0x2E zfn zfl @ + c! 1 zfl +!
    0x46 zfn zfl @ + c! 1 zfl +!
    0x54 zfn zfl @ + c! 1 zfl +!
    0x48 zfn zfl @ + c! 1 zfl +!
  then ;
: zraw ( a u -- ) z2 ! z1 ! ;
: zdot? ( a u -- f )
  0 ?do dup i + c@ 0x2E = if drop 1 unloop exit then loop drop 0 ;
: zbf? ( a u -- f )
  find dup no-link = if drop 0 else drop 1 then ;
: zhas? ( a u -- f )
  find-out sfind 0= ;
: run ( "name" -- )
  bl word count dup 0= if 2drop ." run: missing name" cr exit then
  zs
  dup 0= if drop bf-run exit then
  dup ztv ! drop
  zex if
    ztv @ zl
    zlk
    dup 0= if drop
      zdf @ zsa @ zsu @ zbf? and if
        zsa @ zsu @ bf-run exit
      then
      ." " zfn zfl @ type ." : not found" cr exit
    then
    dup -2 = if drop exit then
    dup 0< if drop
      ." " zfn zfl @ type ." : invalid attribute" cr exit
    then
    drop zgo drop exit
  then
  zsa @ zsu @ zdot? if
    ztv @ zl zsa @ zsu @ sd-run-xt @ execute exit
  then
  ." run: bad name" cr ;
: zdl ( a u dev -- )
  dup 0= if drop bf-load exit then
  dup 1 = if drop use-sd else drop use-if then
  zraw
  zdf @ 0= if
    ." Loading " z1 @ z2 @ type cr z1 @ z2 @ sd-load-word exit then
  z1 @ z2 @ zhas? if
    ." Loading " z1 @ z2 @ type cr z1 @ z2 @ sd-load-word exit then
  z1 @ z2 @ ztn
  zfn zfl @ zhas? if
    ." Loading " z1 @ z2 @ type cr zfn zfl @ sd-load-word exit then
  z1 @ z2 @ zbf? if z1 @ z2 @ bf-load exit then
  ." load: not found: " zfn zfl @ type cr ;
: load ( "name" -- )
  bl word count dup 0= if 2drop ." load: missing name" cr exit then
  zs zdl ;
: zds ( a u dev -- )
  dup 0= if drop bf-list exit then
  dup 1 = if drop use-sd else drop use-if then
  zraw
  zdf @ 0= if z1 @ z2 @ zlf exit then
  z1 @ z2 @ zhas? if z1 @ z2 @ zlf exit then
  z1 @ z2 @ ztn
  zfn zfl @ zhas? if zfn zfl @ zlf exit then
  z1 @ z2 @ zbf? if z1 @ z2 @ bf-list exit then
  ." list: not found: " z1 @ z2 @ type cr ;
: list ( "name" -- )
  bl word count dup 0= if 2drop ." list: missing name" cr exit then
  zs zds ;
: zdr ( a u dev -- )
  dup 0= if drop bf-dir exit then
  dup 1 = if drop use-sd zfd exit then
  drop use-if
  zdf @ if sd-ensure 0<> if bf-dir exit then then
  zfd ;
: dir ( "arg" -- )
  bl word count dup 0= if
    2drop s" *" 2 1 zdf ! zdr exit then
  zs zdr ;

\ ---- interactive shell loader -------------------------------------------
\ The shell command loop is kept in SHELLUI.FTH on IF and compiled into the
\ main dictionary only while the shell runs. Entering Forth executes the
\ marker and gives the cells back, so a large Forth program (chessui) still
\ fits; typing `shell` at the Forth prompt reloads it.
\ 0xFA0A holds the shellui-loaded flag (the gap before the relocated headers).
: shell ( -- )
  0xFA0A @ 0= if
    s" marker sui" evaluate
    s" shellui" need
    0xFA0A @ 0= if s" sui" evaluate exit then
  then
  s" shell-boot" evaluate
  s" sui" evaluate
  0 0xFA0A ! ;

\ ---- TED launcher ------------------------------------------------------
\ ted-clear and ted-start are provided by dev.fth.
: ted ( "target"? -- )
  bl word count dup 0= if
    2drop ted-clear
    s" TED.EXE" zex drop 2 zrb exit
  then
  zs ted-start
  s" TED.EXE" zex drop 2 zrb ;
: forth ( -- )
  fat-dev@ >r
  s" FORTH.EXE" zex drop 2 zrb
  r> if use-if else use-sd then ;

: shell-init ( -- )
  ['] shell-try 0xFA00 !
  0 0xFA01 ! 0 0xFA02 ! 0 0xFA0A ! ;
shell-init
