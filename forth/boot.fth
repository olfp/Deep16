\ forth/boot.fth - the baked D16MINI boot loader.
\
\ scripts/embed_forth.mjs bakes this file into asm/forth_nano.asm. The D16NANO
\ kernel uses forth/boot-nano.fth instead, which reads source slices through
\ BDOS. This loader contains the SPI-free cf-burst hookup, slice, screen, and
\ `need`. The first line loads slice 1 (start); the next lines bring up
\ essentials by name.  The editor is loaded on demand, not at boot.
\
\ `screen` reads the source one slice at a time and interprets it one line at a
\ time, so the text never sits in the dictionary and a chain can be as long as
\ the flash holds.  It returns to its caller, so a module load may also run
\ inside a colon word such as the boot menu.
\
\ The baked block has room for 941 cells (0x3C20..0x3FCC); the BDOS slice file
\ code starts at 0x3FCD. Every line of this file costs cells, so the loader is
\ written short.

create slice-buf 2049 cells allot
create slice-sec 0 ,
create slice-wp 0 ,
create sf-a 0 ,
create sf-l 0 ,
create en 0 , create es 0 ,
create boot-loaded 0 ,

\ The slice-less kernel still needs these names; start and base redefine the
\ real words when the config-flash objects are present.
: boot-once ;
: start-path ;

\ cf-burst remains the raw 4 KiB streaming primitive (0x2F49), but the boot
\ loader reads through BDOS function 11 so the copy and bus polling live in
\ the system layer. cf-burst stays available for the slice editor/tests.
create cf-burst-prim 0x2F49 ,
\ cf-burst ( sector buf -- )
: cf-burst cf-burst-prim execute ;

\ BDOS 7 writes one 4 KiB slice back to the config flash. The primitive at
\ 0x4988 erases the slice's sector and page-programs it from the buffer.
create slice-write-prim 0x4988 ,
\ slice-write ( src n u -- r )
: slice-write slice-write-prim execute ;

: slice ( n -- a )
  dup 0 224 within 0= if ." slice" cr drop slice-buf exit then
  dup slice-sec ! slice-buf bdos-slice
  slice-buf dup @ 0x8000 and slice-wp ! ;
: slice-valid? ( a -- f )
  @ dup 0xffff = if drop 0 exit then 0x7000 and 0x5000 = ;
: slice-type ( a -- t ) @ 0x7f and ;
: slice-link ( a -- n ) 1 cells + @ ;

\ A source slice holds 2040 characters, one per cell.  `screen` reads one
\ slice at a time into slice-buf and interprets its lines as they arrive, so
\ the source never sits in the dictionary: a chain can be as long as the flash
\ holds, and the dictionary keeps the room for the words the source defines.
\ The slicer cuts the chain on line boundaries, so a line is never split
\ across two slices.  `evaluate` inside a colon word works, and the compile
\ state survives from one evaluation to the next, so a definition that spans
\ a line - or a whole slice - is compiled as the one word it is.
\
\ The whole chain is walked by this one colon word, and that matters: the
\ kernel keeps the placeholders of `if`, `then`, `begin` and `do` on the
\ return stack while it compiles, so a definition that spans a line leaves
\ its placeholder there.  A word of ours that returned in between would pop
\ that placeholder instead of its own return address.  One colon word for the
\ whole chain means there is no return in between, and the placeholders stay
\ the source's own business.  The scan keeps its place in variables for the
\ same reason: a `do` loop of ours would put a frame on the return stack too,
\ where the source's `i` and `unloop` would find it.
\
\ es is the slice to load next and en the number of slices in the chain so far.
\ Both live in variables, not on the stack: the source runs on the same data
\ stack and may leave values there.
\
\ `evaluate-slice` runs the whole slice through the interpreter in one call.
\ The tokenizer treats LF as whitespace, so definitions may span lines, and
\ the primitive terminates the text itself. That is one native call per slice
\ instead of one `evaluate` copy per line.
\
\ One trap worth naming: `create` does not reserve the data cell the way
\ `variable` does - the next definition would land on top of it - so every
\ one of these words is written `create name 0 ,`.
: screen
  es ! 0 en !
  begin
    en @ 223 > if exit then
    es @ slice dup slice-valid? 0= if drop exit then drop
    slice-buf 8 cells + 2040 evaluate-slice
    slice-buf slice-link dup es ! 0xffff = if exit then
    en @ 1+ en !
  again ;

\ Compare a directory entry name with sf-a/sf-l, 12 packed bytes.
: slice-name= ( e -- f )
  12 0 do
    i sf-l @ < if sf-a @ i + c@ else 0 then
    over 2 cells + i 1 rshift cells + @
    i 1 and 0= if 0xff and else 8 rshift 0xff and then
    <> if drop 0 unloop exit then
  loop drop 1 ;

: slice-find ( a u -- n )
  sf-l ! sf-a !
  0 slice
  255 0 do
    dup i 8 * cells +
    dup 1 cells + @ ?dup if
      drop
      dup slice-name= if 1 cells + @ nip unloop exit then
    then drop
  loop drop 0xffff ;

\ A missing module is silent; the banner still comes up without slices.
\ A successful snapshot sets boot-loaded, so the source loads are no-ops.
\ base installs an IF reader here when a source has moved off BF.
create if-need-xt 0 ,
: need ( a u -- )
  boot-loaded @ if 2drop exit then
  2dup slice-find dup 0xffff = if
    drop if-need-xt @ ?dup if execute else 2drop then exit
  then
  >r 2drop ." Loading " sf-a @ sf-l @ type cr r> screen ;

\ start replaces this; it keeps a slice-less boot quiet.
: boot.msg ;

\ start carries the dict loader, the bx helpers and the boot path manager.
\ start-path runs at top level so the BDOS loader is not called from inside
\ the source-slice evaluator.
1 screen
start-path
