\ screens/flash/shellui.fth - interactive shell loop, loaded from IF at boot.
\ Unloaded with its marker when the user enters Forth.
variable sh-done drop
: help ( -- )
  ." commands: dir copy rename/ren delete/del run load list ted forth shell cls" cr ;

create sh-buf 129 cells allot
create sh-in 3 cells allot

: sh-save ( -- )
  save-input sh-in 2 cells + ! sh-in 1 cells + ! sh-in ! ;
: sh-restore ( -- )
  sh-in @ sh-in 1 cells + @ sh-in 2 cells + @ restore-input drop ;
: sh-line ( -- )
  sh-buf 127 accept
  dup 127 min dup sh-buf + 0 swap c!
  2drop
  0 sh-buf 2 restore-input drop ;
: sh-cmd ( a u -- )
  2dup s" dir" zc if 2drop dir exit then
  2dup s" copy" zc if 2drop copy exit then
  2dup s" rename" zc if 2drop rename exit then
  2dup s" ren" zc if 2drop ren exit then
  2dup s" delete" zc if 2drop delete exit then
  2dup s" del" zc if 2drop del exit then
  2dup s" run" zc if 2drop run exit then
  2dup s" load" zc if 2drop load exit then
  2dup s" list" zc if 2drop list exit then
  2dup s" ted" zc if 2drop ted exit then
  2dup s" help" zc if 2drop help exit then
  2dup s" cls" zc if 2drop cls exit then
  2dup s" forth" zc if 2drop forth 1 sh-done ! exit then
  2dup s" forth.exe" zc if 2drop forth 1 sh-done ! exit then
  2dup s" if:forth" zc if 2drop forth 1 sh-done ! exit then
  2dup s" if:forth.exe" zc if 2drop forth 1 sh-done ! exit then
  2dup s" shell" zc if 2drop exit then
  2dup shell-try if 2drop exit then
  ." unknown command: " type cr ;
: shell-boot ( -- )
  sh-save 0 sh-done !
  cls
  ." Deep16 shell" cr
  ." IF: default; type help for commands" cr
  begin
    ." shell> "
    sh-line cr
    bl word count
    dup 0= if 2drop else sh-cmd then
    sh-done @ if
      ." Hello DeepForth!" cr
      sh-restore
      exit
    then
  again ;
1 0xFA0A sys!
