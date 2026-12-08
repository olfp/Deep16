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

\ Publish the current head so the cache is cleared without moving the
\ dictionary; the catalog words must be visible to the next interpreter line.
variable util-head drop
here util-head 0 dict-publish
