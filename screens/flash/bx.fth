\ screens/flash/bx.fth - the Forth boot helper: utilities, dev, sd-expansion.
\
\ Loaded by the boot script after the boot question, only for choices 0 and 1.
\ It is deliberately outside boot-dict: the base dictionary stays the
\ essentials + sd-base pair. The source is part of util-dict's profile.

: util-load ( -- )
  s" util-dict" load-dict 0= if
    s" utilities" need s" dev" need s" sd-expansion" need
  then ;
: asm-load ( -- )
  s" asm-dict" load-dict 0= if s" asm" need then ;
: be ( -- )
  boot-choice @ 0 2 within if
    boot-modules @ 1 and 0= if util-load 1 boot-modules +! then
    boot-choice @ 1 = boot-modules @ 2 and 0= and if
      asm-load 2 boot-modules +!
    then
  then ;

variable bx-end drop
here bx-end !
