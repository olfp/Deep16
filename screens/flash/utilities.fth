\ screens/flash/utilities.fth - the catalog readers that outlived the editor.
\
\ `ted` replaced the old full-screen editor, but the slice catalog still needs
\ a quiet listing of a source slice. Loaded by the Forth boot variants:
\     s" utilities" need
\ It is the source fallback for the precompiled `util-dict` chain.

variable ts-lines drop
variable ts-a drop
variable ts-last drop

\ The last non-padding LF in a 2,040-cell slice buffer.
: slice-last ( a -- n )
  2040
  begin
    dup 0= if nip exit then
    1-
    2dup + c@ 10 =
  while repeat
  1+ nip ;

: type-slice ( n -- )
  dup 0 512 within 0= if ." type-slice: 0..511" cr drop exit then
  slice dup slice-valid? 0= if
    drop ." type-slice: no slice" cr exit
  then
  8 cells + dup ts-a ! slice-last ts-last !
  cr 0 ts-lines !
  ts-last @ 1+ 0 do
    ts-a @ i + c@
    dup 32 127 within if
      emit
    else
      dup 10 = if
        cr
        1 ts-lines +!
        ts-lines @ 23 = if
          i 1+ ts-last @ < if
            ." -- more --"
            key drop cr
            0 ts-lines !
          then
        then
      then
      drop
    then
  loop
  cr ;

: list ( "name" -- ) bl word count find type-slice ;

\ ---- re-entrant chain loader --------------------------------------------
\ The kernel SCREEN evaluates each slice in place in slice-buf.  A nested
\ NEED would load the next slice into that same buffer and destroy the text
\ the outer slice is still reading.  The first level evaluates in place; a
\ nested NEED reloads the outer slice when it is done, because SLICE-FIND
\ (it reads the master directory through slice-buf) and CHAIN both overwrite
\ the buffer.  TIB still points at slice-buf and evaluate-slice has already
\ restored the outer >IN, so the text is all that has to come back.  Two
\ levels cover a slice that loads one dependency; deeper nesting reports an
\ error instead of silently corrupting the source.  The loop lives in its own
\ word so an early EXIT returns to CHAIN, which still drops the depth.
variable chain-depth drop 0 chain-depth !
create need-in 2 cells allot
create chain-cur 2 cells allot
create chain-next 2 cells allot

: chain-loop ( -- )
  begin
    chain-depth @ 1- cells chain-cur + @
    dup 512 u< 0= if drop exit then
    slice drop
    slice-buf @ 0x7f and 3 <> if exit then
    ." ."
    \ Keep CHAIN-CUR on the slice being evaluated: a nested NEED reloads it
    \ from that index.  The link only becomes the next index afterwards.
    slice-buf slice-link chain-depth @ 1- cells chain-next + !
    slice-buf 8 cells + 2040 evaluate-slice
    chain-depth @ 1- cells chain-next + @ chain-depth @ 1- cells chain-cur + !
  again ;

: chain ( first -- )
  chain-depth @ 2 < if
    chain-depth @ 1+ chain-depth !
    chain-depth @ 1- cells chain-cur + !
    chain-loop
    cr
    chain-depth @ 1- chain-depth !
  else
    drop ." chain: too deep" cr
  then ;

: need ( a u -- )
  boot-loaded @ if 2drop exit then
  \ Refuse a third level before SLICE-FIND: the lookup itself reads the
  \ directory through slice-buf and would destroy the text still running.
  chain-depth @ 2 < 0= if 2drop ." chain: too deep" cr exit then
  \ The nested evaluation moves the `>in` mirror past the outer text, and
  \ returning to the interpreter would then adopt that stale offset.  Keep
  \ the outer offset and put the mirror back when the load is done.
  >in @ chain-depth @ cells need-in + !
  2dup slice-find dup 0xffff = if
    drop
    if-need-xt @ ?dup if execute else 2drop then
  else
    >r 2drop ." Loading " sf-a @ sf-l @ type cr r> chain
  then
  \ The lookup and any load ran through slice-buf; reload the slice the
  \ outer interpreter is still reading.
  chain-depth @ 1 = if chain-cur @ slice drop then
  chain-depth @ cells need-in + @ >in ! ;

: load ( "name" -- )
  \ LOAD is NEED without the boot-loaded shortcut: a load the user typed must
  \ run even when the snapshot covered the boot modules, and a miss should not
  \ look like a success. The lookup and the load go through the same
  \ re-entrant CHAIN path, so a slice that LOADs a dependency gets the same
  \ nested-slice protection NEED gives.
  bl word count
  \ Refuse a third level before SLICE-FIND for the same reason NEED does: the
  \ lookup itself reads the directory through slice-buf.
  chain-depth @ 2 < 0= if 2drop ." chain: too deep" cr exit then
  >in @ chain-depth @ cells need-in + !
  2dup slice-find
  dup 0xffff = if
    drop ." load: no slice " type cr
  else
    >r 2drop r>
    >r ." Loading " sf-a @ sf-l @ type cr r> chain
  then
  \ The lookup and any load ran through slice-buf; reload the slice the outer
  \ interpreter is still reading, exactly as NEED does.
  chain-depth @ 1 = if chain-cur @ slice drop then
  chain-depth @ cells need-in + @ >in ! ;


\ Publish the current head so the cache is cleared without moving the
\ dictionary; the catalog words must be visible to the next interpreter line.
variable util-head drop
here util-head 0 dict-publish
