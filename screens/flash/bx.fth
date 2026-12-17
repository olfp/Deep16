\ screens/flash/bx.fth - the boot-helper words, merged into start.
\
\ `start` loads these before the boot path manager. `util-load` and
\ `asm-load` are the fallback paths when the matching DICT snapshot is
\ missing or stale.

: util-load ( -- )
  s" util-dict" load-dict 0= if
    s" utilities" need s" dev" need s" sd-expansion" need s" shell" need
  then
  s" shell-init" evaluate ;
: asm-load ( -- )
  s" asm-dict" load-dict 0= if s" asm" need then ;

\ Placeholder until shell.fth installs the interactive shell loop.
: shell-boot ;
