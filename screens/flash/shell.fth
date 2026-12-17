\ screens/flash/shell.fth - Forth command wrappers for the native shell.
\ The interactive shell and its commands live in asm/shell.asm (shbin).
\ These words call the same command bodies through kernel shell-cmd so the
\ state, messages and device routing stay identical before and after `forth`.
\ `load` stays a Forth word because it evaluates Forth source.

: upc ( c -- c ) dup 0x61 0x7B within if 0x20 - then ;
: zq ( c -- f )
  dup 0x30 0x39 within if drop 1 exit then
  upc 0x41 0x5B within ;

create zfn 16 cells allot
variable zfl drop
variable zb1 drop
variable ze1 drop
variable zdt drop
variable zsa drop
variable zsu drop
variable zdf drop
variable z1 drop
variable z2 drop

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
: zs ( a u -- a u dev )
  zv dup 0< if drop 2 1 zdf ! else 0 zdf ! then ;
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
: zbf? ( a u -- f )
  find dup no-link = if drop 0 else drop 1 then ;
: zhas? ( a u -- f )
  find-out sfind 0= ;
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

\ ---- native shell reuse ------------------------------------------------
: dir 1 shell-cmd ;
: copy 2 shell-cmd ;
: rename 3 shell-cmd ;
: ren 3 shell-cmd ;
: delete 4 shell-cmd ;
: del 4 shell-cmd ;
variable ztv drop
variable zvin drop
: zdot? ( a u -- f )
  0 ?do dup i + c@ 0x2E = if drop 1 unloop exit then loop drop 0 ;
: run ( "name" -- )
  >in @ zvin !
  bl word count dup 0= if
    2drop ." run: missing name" cr exit then
  zs
  dup 0= if drop bf-run exit then
  dup ztv ! drop
  zex if
    zvin @ source drop 2 restore-input drop
    5 shell-cmd exit
  then
  zsa @ zsu @ zdot? if
    ztv @ 1 = if use-sd else use-if then
    zsa @ zsu @ sd-run-xt @ execute exit
  then
  ." run: bad name" cr ;
: list 7 shell-cmd ;
: ted 8 shell-cmd ;
: help 9 shell-cmd ;
: forth 12 shell-cmd ;

: shell ( -- )
  0 0xFA01 ! 0 0xFA02 !
  0x9000 call-far
  0xFA20 @ ?dup if 0xFA22 swap evaluate 0 0xFA20 ! then ;

: shell-try ( a u -- f )
  dup 3 < 0= if
    over c@ upc 0x42 =
    2 pick 1+ c@ upc 0x46 = and
    2 pick 2 + c@ 0x3A = and
    if 2drop 5 shell-cmd 1 exit then
  then
  zex 0= if 0 exit then
  5 shell-cmd
  1 ;

: shell-init ( -- )
  ['] shell-try 0xFA00 !
  0 0xFA01 ! 0 0xFA02 ! 0 0xFA0A ! ;
shell-init
