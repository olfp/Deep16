\ lila-native.fth - an on-device LILA compiler and bytecode VM.
\
\ `lila` is a session: it reads a line at a time from the console, tokenizes
\ it, parses it, emits bytecode into l-code and runs that bytecode on a small
\ VM.  The globals and the symbol table carry from line to line; an unfinished
\ statement asks for another line.
\
\ The profile is a Lua subset: globals, int and float literals, boolean
\ literals, string literals with escapes, unary minus, + - * / // % ^,
\ relationals, == ~=, .., parentheses, assignment, print(...), if / elseif /
\ else / end, while / do / end, `;` between the statements, length(...), and
\ -- comments.  A value is three cells ( value1 value2 tag ), tagged as in
\ archive/lila-host/value.fs.  The long form of this design lives in lila/LILANATIVE.md.

\ --- bytecode ---
 0 constant OP-PUSH
 1 constant OP-LOAD
 2 constant OP-STORE
 3 constant OP-ADD
 4 constant OP-SUB
 5 constant OP-MUL
 6 constant OP-DIV
 7 constant OP-NE
 8 constant OP-EQ
 9 constant OP-GE
10 constant OP-LT
11 constant OP-LE
12 constant OP-GT
13 constant OP-JMP
14 constant OP-JZ
15 constant OP-PRINT
16 constant OP-TAB
17 constant OP-EOL
18 constant OP-PUSHS
19 constant OP-CONCAT
20 constant OP-HALT
21 constant OP-NEG
22 constant OP-PUSHF
23 constant OP-POW
24 constant OP-IDIV
25 constant OP-MOD
26 constant OP-TNEW
27 constant OP-TGET
28 constant OP-TSET
29 constant OP-LEN
30 constant OP-COLLECT
31 constant OP-PUSHB
32 constant OP-JFALSY
33 constant OP-JTRUTHY
34 constant OP-POP1
35 constant OP-NOT
36 constant OP-BAND
37 constant OP-BOR
38 constant OP-BXOR
39 constant OP-BNOT
40 constant OP-SHL
41 constant OP-SHR
42 constant OP-CALL
43 constant OP-RET
44 constant OP-LGET
45 constant OP-LSET
46 constant OP-FUNC
47 constant OP-FORCHK
48 constant OP-ONE
49 constant OP-PRINTA
50 constant OP-ASSIGN
51 constant OP-VARARGS
52 constant OP-VARARG1
53 constant OP-SELECT
54 constant OP-FORSTEP
55 constant OP-TPACK
56 constant OP-LGETU
57 constant OP-LSETU
58 constant OP-CLOSURE
59 constant OP-PCALL

\ --- storage ---
\ The pending statement: the lines of a statement that is not finished
\ yet.  A line is at most 120 characters, and the cap leaves the room for
\ the longest line and the newline, so the buffer cannot overflow.
1321 constant l-src-max
1200 constant l-src-cap
variable l-src drop        \ the heap block of the pending source
variable l-src-n drop
\ One 16-byte name buffer per function depth: a nested function body may
\ define another name before the outer one is resolved.
create l-defbufs 9 16 * allot
create l-tgtbufs 9 16 * allot
create l-fnabufs 9 16 * allot
create l-callbuf 16 allot   \ a stable copy of a call name (used at once)
8 constant l-pmax
create l-pfb  l-pmax cells allot   \ protected-call frame base
create l-ppc  l-pmax cells allot   \ caller continuation PC
create l-pfp  l-pmax cells allot   \ caller frame
create l-pcb  l-pmax cells allot   \ caller code base
create l-pheap l-pmax cells allot  \ caller heap flag
create l-pkeep l-pmax cells allot  \ caller keep (0, 1 or 2)
variable l-pn drop                 \ the number of open protected calls
create l-lbuf 128 allot     \ the line that accept has just read
variable l-progline drop    \ the line of a program that is running, 0 at the prompt
variable l-perr drop        \ 1 when the last line of a program failed
variable l-pgpend drop      \ the pending flag of the last line of a program
variable l-ti drop
\ The tokens of the pending statement.  A statement of 1,800 characters
\ has room for 512 tokens of three characters and the spaces between
\ them, which is the shape of a long function body.
400 constant l-tok-max
\ The token arrays live in the kernel's slice buffer.  It holds 2,048 cells
\ and is used only while a slice is being read, never while a line is
\ compiled, and the tokens are recomputed from the source on every compile.
slice-buf constant l-tok-a
slice-buf l-tok-max + constant l-tok-n
slice-buf l-tok-max 2* + constant l-tok-k
variable l-ntok drop
variable l-pos drop
variable l-code drop       \ the heap block of the bytecode of the line
variable l-pc drop
variable l-cp drop
variable l-cblimit drop       \ the room of the line buffer: a thousand cells
create l-vstk 384 allot       \ the value stack of the VM: 128 values
variable l-vsp drop           \ the index of the top of it
\ The globals of a session: the name table and the three-cell slots.  The
\ limit is a single number here, so raising it is a one-line change.  The
\ plan's budget note says the free cells are tight; 128 names cost 2,240
\ cells more than the 16 of the first profile.
128 constant l-gmax
variable l-symblk drop     \ the heap block of the 128 global names
create l-sym-n l-gmax allot
create l-tnames 20 allot   \ ten heap strings: the type names and tostring's words
create l-typec 0 c, 1 c, 2 c, 3 c, 4 c, 1 c, 5 c,  \ tag -> type-name index
variable l-nsym drop
variable l-varsblk drop   \ the heap block of the 128 global values
variable l-bop drop
variable l-bright? drop
variable l-bprec drop
variable l-min drop
variable l-got drop
variable l-esc-seen drop
variable l-alen drop
variable l-sa drop
variable l-sn drop
variable c-tot drop
variable c-a1 drop
variable c-n1 drop
variable c-a2 drop
variable c-n2 drop
variable l-num-a drop
variable l-num-n drop
variable l-plo drop
variable l-phi drop
variable l-qlo drop
variable l-qhi drop
variable m-alo drop
variable m-ahi drop
variable m-blo drop
variable m-bhi drop
variable l-expr-xt drop
variable l-stmt-xt drop
variable l-save-nsym drop
variable l-aslot drop
variable l-jv drop           \ the slot of a short-circuit jump
variable l-bshort drop      \ the operator is and or or
variable l-rlo drop         \ the low half of a result
variable l-rhi drop         \ the high half of a result
variable l-shn drop         \ the count of a shift
variable l-shk drop         \ the count of the second half of a shift
variable l-nbrk drop        \ how many breaks there are
variable l-nlpb drop        \ how many loops are open
variable l-dst drop         \ where the value of a local goes
variable l-gjmp drop        \ the target of the check of a loop

\ --- the frames and the functions ---
\ The base of the current frame.  The top level has a frame as well, at
\ the base of the value stack, because the control variable of a for loop
\ is a local of it.  The base of the code that is running, and the flag
\ that says whether that code is in the heap (a function body) or in the
\ dictionary (the top level).
variable l-fp drop
variable l-cb drop
variable l-chheap? drop
\ The names of the locals of the function that is being compiled.  The
\ pool is shared by the nested functions: a nested function takes the
\ names above the ones of the function that holds it, and gives them
\ back when its body ends.
\ The name pool of the locals and the saved state of the enclosing
\ functions are needed only while a line is compiled.  A slice is read
\ before its lines are compiled, so the kernel's slice-buf is free then:
\ the arrays live past the tokens, which are already there.
slice-buf 3 l-tok-max * + constant l-lscratch
l-lscratch constant l-lsym  \ 32 names of 15 bytes
l-lsym 480 + constant l-lsym-n  \ the lengths of the names
l-lsym-n 32 + constant l-lsym-s \ the slots of the names
variable l-lnn drop         \ the top of the name pool
variable l-fnbase drop      \ the first name of the current function
l-lsym-s 32 + constant l-lsc \ the name base of every open scope
variable l-lscn drop        \ the top of the scope stack
variable l-nlocals drop     \ the number of locals of the current function
variable l-nfn drop         \ how deep the functions are nested
l-lsc 32 + constant l-ctx   \ the saved state of the outer functions
l-ctx 81 + constant l-brk   \ the slots of the break jumps
l-brk 64 + constant l-lbase \ the base of the break list of every open loop
l-lbase 32 + constant l-fv  \ the three values of the numeric for check
l-fv 9 + constant l-fnames  \ the tokens of the names of a generic for
l-fnames 8 + constant l-fpos \ where the slots of a local list are patched
variable l-ctxn drop
variable l-sl drop          \ the slot of the name that was found
variable l-fn drop          \ the name was found
variable l-na drop          \ the address of a name
variable l-nn drop          \ the length of a name
variable l-fna drop         \ the name of the control variable of a for loop
variable l-fnn drop         \ the length of that name
variable l-nn0 drop         \ the token of the first name of a generic for
variable l-nn1 drop         \ the number of the loop variables of a generic for
variable l-fh drop          \ the first slot of the hidden locals of a for
variable l-fs0 drop         \ the first slot of the loop variables of a for
variable l-lo drop          \ the first name of a range of the pool
variable l-hi2 drop         \ the end of that range
variable l-narg drop        \ the number of arguments of a call
variable l-nparams drop     \ the number of parameters of a function
variable l-bstart drop      \ the first cell of the body that is compiled
variable l-bn drop          \ the number of cells of that body
variable l-bblock drop      \ the code block of that body
variable l-bsrc drop        \ the body in the line buffer
variable l-bdst drop        \ the body in the heap
variable l-gfb drop         \ a frame of the collector's walk
variable l-gfp drop         \ the frame above it in the walk
variable l-gc drop          \ the caller of that frame
variable l-gco drop         \ the operand base of that caller
variable l-gv1 drop
variable l-gv2 drop
variable l-gcn drop         \ the number of cells of a code block
variable l-gcb drop         \ the code of a code block
variable l-mov drop         \ the number of cells to move
variable l-movd drop        \ where they go
variable l-movs drop        \ where they come from
variable l-walk drop        \ the token that a look ahead is at
variable l-keep drop        \ the keep flag of a call
variable l-fslot drop       \ the slot of a function that is defined
variable l-alocal drop      \ the target of an assignment is a local
\ The name of an assignment target and the name of a function that is
\ defined have to survive the code that follows them: the value of an
\ assignment is compiled before the target is resolved, and the body of
\ a function is compiled before the function is stored.  The saved
\ copies of the names live here.
variable l-tgta drop        \ the address of the name of a target
variable l-tgtn drop        \ the length of the name of a target
variable l-defa drop        \ the address of the name of a definition
variable l-defn drop        \ the length of the name of a definition
variable l-ctag drop        \ the tag of the value that is called
variable l-cblk drop        \ the code block of the value that is called
variable l-cnid drop        \ the native id of the value that is called
variable l-nloc drop        \ the number of locals of the frame that is called
variable l-fb drop          \ the base of the frame that is built
variable l-va drop          \ the address of a local
variable l-grpc drop        \ the return place of a frame
variable l-cfb drop         \ the base of the frame of the caller
variable l-gk drop          \ the flag of the code of a frame
variable l-gnl drop         \ the number of locals of a frame
variable l-nres drop        \ the number of values that are returned
variable l-nvar drop        \ the number of the varargs of the frame that is called
variable l-bcop drop        \ the opcode that is copied
variable l-bcp drop         \ the place in the body that is copied
variable l-func-xt drop     \ the xt of the anonymous function
variable l-call-xt drop     \ the xt of the argument list of a call
variable l-ccall drop       \ the value that an index gave is called
\ The groups of values: a run of cells on the value stack with a count.
\ The count lives in l-nres, and the group itself is never on the stack
\ as a value: it is the run of the cells that the count says.
variable l-just drop        \ what the last expression was: 0 a value,
                            \ 1 a call, 2 the varargs, 3 a group
variable l-callpos drop     \ the place of the call that may be patched
variable l-varpos drop      \ the place of the varargs that may be patched
variable l-nfix drop        \ the number of the values that are not in a group
variable l-npr drop         \ the number of the values that print has printed
variable l-gexp drop        \ the last value of a list is a group
variable l-ntgt drop        \ the number of the targets of an assignment
variable l-ndesc drop       \ the size of the region of the descriptors
variable l-nvarf drop       \ the function that is compiled takes varargs
variable l-ntot drop        \ the number of the values of a group
variable l-nret drop        \ the operand of a return
variable l-vvals drop       \ the base of the values of an assignment
variable l-vdesc drop       \ the base of the descriptors of an assignment
variable l-nsel drop        \ the number of the values that are selected
variable l-nsel2 drop       \ the number of the values that are skipped
variable l-nsel3 drop       \ the number of the values that are chosen
variable l-gsel drop        \ the form of a select: 0 the index, 1 the count

\ --- the heap ---
\ The heap lives in segment HEAP-SEG: 65,536 cells of PSRAM that no other
\ part of the system uses.  A heap address is the offset inside that
\ segment.  The access layer points ES at the heap, reads or writes a
\ cell, and points ES back at the I/O window.
\
\ Every setter takes the value first and the address second, like `!`.
0xB000 constant HEAP-SEG
0xF000 constant IO-SEG
0xFFF8 constant HEAP-END    \ the heap stops below this cell
-1 constant NIL-BLOCK      \ the end of a block list
1 constant HT-TABLE
2 constant HT-SLOTS
3 constant HT-STR
4 constant HT-CODE
6 constant HT-PROG      \ the program buffer: a root, the collector does not look inside
7 constant HT-ENV       \ a closure environment: values, scanned by the collector
8 constant HT-RAW       \ raw bytes (the global names): a root, not scanned
variable l-hp drop       \ the bump pointer: the next free header
variable l-hf drop       \ the free list: the head of the free blocks
variable l-hn drop       \ the payload size asked for
variable l-ht drop       \ the type of the block being allocated
variable l-hb drop       \ the block being handled
variable l-hc drop       \ the block being looked at
variable l-hprev drop    \ the previous block in a walk
variable l-hsucc drop    \ the successor of the block being handled
variable l-hr drop       \ the remainder of a split
variable l-hs drop       \ a slot array address
variable l-hcap drop     \ a new capacity
variable l-hx drop       \ a value for the bulk words
variable l-ha1 drop      \ the first address of a comparison
variable l-ha2 drop      \ the second address of a comparison
variable l-hn1 drop      \ the first length of a comparison
variable l-hn2 drop      \ the second length of a comparison
variable l-hused drop    \ the cells in use: the live blocks with their headers
variable l-gc? drop      \ the flag of the collector: 0 is off, -1 is on
variable l-gcfloor drop  \ the cells in use at the end of the last collection
variable l-gcthresh drop \ the cells in use that make the collector run
variable l-gcgrow drop   \ the cells the heap must grow by since the last run
variable l-gcp drop      \ the cursor of a walk over the bytecode or the blocks
variable l-gcf drop      \ the block that is being freed
variable l-gpf drop      \ the tail of the free list that the sweep builds
variable l-gpn drop      \ the head of the free list that the sweep builds
variable l-gct drop      \ the payload of the table that is marked
variable l-gcs drop      \ the slot array of the table that is marked
variable l-gcc drop      \ the capacity of the table that is marked
variable l-gci drop      \ the index of a slot
variable l-gci2 drop     \ the index of a slot, in a table that is marked
variable l-gslot drop    \ the slot that is marked
variable l-gop drop      \ the opcode that is read
variable l-gmb drop      \ the xt of gc-mark-block

: hget ( addr -- x ) HEAP-SEG seg-base! es@ IO-SEG seg-base! ;
: hset ( x addr -- ) HEAP-SEG seg-base! es! IO-SEG seg-base! ;

\ The bulk words point ES at the heap once for the whole loop instead of
\ twice per cell: a table that grows copies hundreds of cells, and the
\ segment change is the same price as the copy itself.  ES goes back to
\ the I/O window when the loop is done.  Nothing inside the loops throws,
\ so ES cannot be left pointing at the heap.
: hmove ( src dst n -- )
  HEAP-SEG seg-base!
  0 ?do over i + es@ over i + es! loop
  2drop
  IO-SEG seg-base! ;
: hfill ( addr n x -- ) l-hx ! 0 ?do l-hx @ over i + hset loop drop ;

\ A block is a four-cell header [next][size][mark][type] and a payload,
\ the same header the archived host prototype's collector used.  The first
\ cell held the link of the object list and is free now: the blocks tile the
\ room from 0 to the bump pointer, so the next block is at the end of this
\ one; a free block keeps the free list link in the first cell of its
\ payload.
: h-size@ ( header -- n ) 1+ hget ;
: h-size! ( n header -- ) 1+ hset ;
: h-type@ ( header -- n ) 3 + hget ;
: h-type! ( n header -- ) 3 + hset ;
: h-mark@ ( header -- n ) 2 + hget ;
: h-mark! ( n header -- ) 2 + hset ;
: h-free-next@ ( header -- n ) 4 + hget ;
: h-free-next! ( n header -- ) 4 + hset ;

\ The heap starts empty: the bump pointer is the first free header.
\ The globals go with it: a value that points into the heap would point
\ at nothing after the reset.
: h-init ( -- )
  0 l-hp ! NIL-BLOCK l-hf !
  0 l-hused ! 0 l-gcfloor !
  0 l-vsp !
  0 l-symblk !
  0 l-varsblk ! ;


\ Is there RAM in the heap segment?  Write a word and read it back.
: h-probe ( -- f )
  0x55AA HEAP-END hset
  HEAP-END hget 0x55AA = ;

\ The free list: the first block that fits.  The block is left in l-hb,
\ its predecessor in l-hprev (NIL-BLOCK when it was the head).  The walk
\ keeps its own cursor, so a block that does not fit leaves the list
\ alone.  The first block of the heap sits at address 0, so the end of a
\ list is NIL-BLOCK and not 0.
: h-find ( -- f )
  NIL-BLOCK l-hprev !
  l-hf @ l-hc !
  begin
    l-hc @ NIL-BLOCK = if false exit then
    l-hc @ l-hb !
    l-hb @ h-size@ l-hn @ u< 0= if true exit then
    l-hb @ l-hprev !
    l-hc @ h-free-next@ l-hc !
  again ;

\ Take the block in l-hb: it fits and leaves the free list.  A block that
\ is much bigger than needed is split, and the remainder takes its place
\ in the free list.
: h-take ( -- payload )
  l-hb @ h-free-next@ l-hsucc !
  l-hb @ h-size@ l-hn @ - 5 u< 0= if
    l-hb @ 4 + l-hn @ + l-hr !
    l-hb @ h-size@ l-hn @ - 4 - l-hr @ h-size!
    0 l-hr @ h-mark!
    0 l-hr @ h-type!
    l-hsucc @ l-hr @ h-free-next!
    l-hprev @ NIL-BLOCK = if
      l-hr @ l-hf !
    else
      l-hr @ l-hprev @ h-free-next!
    then
    l-hn @ l-hb @ h-size!
  else
    l-hprev @ NIL-BLOCK = if
      l-hsucc @ l-hf !
    else
      l-hsucc @ l-hprev @ h-free-next!
    then
  then
  0 l-hb @ 4 + hset
  0 l-hb @ h-mark!
  l-hb @ 4 + ;

\ No free block fits: take the next block from the bump pointer.  The
\ offsets are compared unsigned: the upper half of the segment is a
\ negative number in a signed cell.
: h-bump ( -- payload )
  l-hp @ 0xFFF4 u> if -34 throw then
  l-hn @ 0xFFF4 l-hp @ - u> if -34 throw then
  l-hp @ l-hb !
  l-hp @ 4 + l-hn @ + l-hp !
  l-hn @ l-hb @ h-size!
  0 l-hb @ h-mark!
  l-hb @ 4 + ;

\ The payload address of a block of n cells; -34 when the heap is full.
\ A block that is a little too big is used as it is: the room that is
\ left over stays with it, so the blocks keep on tiling the heap.
: halloc ( cells type -- payload )
  l-ht ! l-hn !
  l-hn @ 0= if 0 exit then
  h-find if h-take else h-bump then
  l-hb @ 3 + l-ht @ swap hset
  l-hb @ h-size@ 4 + l-hused +! ;

\ Give a block back.  The address is the payload, as halloc returned it.
\ The block goes onto the free list, where the next request for room
\ takes it again.
: hfree ( payload -- )
  4 - l-hb !
  0 l-hb @ h-type!
  0 l-hb @ h-mark!
  l-hf @ l-hb @ h-free-next!
  l-hb @ l-hf !
  l-hused @ l-hb @ h-size@ 4 + - l-hused ! ;

\ --- strings in the heap ---
\ A string is a heap block whose payload is the length followed by the bytes:
\ [length][bytes...].  The length cell is what lets the bytecode carry a
\ string in one cell: the operand is the payload address, and the runtime
\ reads the length from it.  The value of a string is (bytes, length, 3),
\ where the bytes are one cell past the length.

\ A block for a string of n bytes.
: h-str ( n -- payload ) 1+ HT-STR halloc ;

\ The 128 global names live in a raw heap block: this is cold data, touched
\ only while a name is declared or looked up.
: l-sym-init ( -- )
  15 l-gmax * HT-RAW halloc l-symblk ! ;

\ The global values live in an HT-ENV block, so the collector scans them.
: l-vars-init ( -- )
  l-gmax 3 * HT-ENV halloc l-varsblk !
  l-varsblk @ l-gmax 3 * 0 hfill ;

\ The source and the bytecode are mutable buffers, so they live in the heap
\ too.  Both are raw blocks: the source is bytes, and the bytecode is walked
\ by gc-mark-code for the literals and functions it holds.
: l-buffers-init ( -- )
  l-src-max HT-RAW halloc l-src !
  1024 HT-RAW halloc l-code ! ;

\ Print n bytes from the heap.  The kernel's `type` reads the dictionary, so
\ a string in the heap needs a loop of its own.  `emit` goes through the BIOS,
\ which leaves ES at the I/O segment on the board, so the heap segment is set
\ again before every byte.  `emit` masks with 0xFF, and a byte cell holds
\ 0..255, so the byte is printed as it is.
: h-print ( addr n -- )
  0 ?do
    HEAP-SEG seg-base!
    dup i + es@ emit
  loop drop
  IO-SEG seg-base! ;

\ Compare two strings in the heap.  The answer is 0 when they are equal and
\ non-zero otherwise; the caller only asks whether they are equal.  The
\ arguments come as the kernel's `compare` has them: the address and the
\ length of each string, so the stack holds (a1 n1 a2 n2).
: h-compare ( a1 n1 a2 n2 -- n )
  l-hn2 ! l-ha2 ! l-hn1 ! l-ha1 !
  HEAP-SEG seg-base!
  l-hn1 @ l-hn2 @ u< if l-hn1 @ else l-hn2 @ then
  0 ?do
    l-ha1 @ i + es@ l-ha2 @ i + es@ <> if
      unloop 1 IO-SEG seg-base! exit
    then
  loop
  l-hn1 @ l-hn2 @ -
  IO-SEG seg-base! ;

\ The order of two strings in the heap: the answer is negative when the
\ first is the smaller one, zero when they are the same and positive when
\ the first is the greater one.  The bytes are compared one by one, as
\ `compare` does, and the length decides when the bytes are the same.
: h-order ( a1 n1 a2 n2 -- n )
  l-hn2 ! l-ha2 ! l-hn1 ! l-ha1 !
  HEAP-SEG seg-base!
  l-hn1 @ l-hn2 @ u< if l-hn1 @ else l-hn2 @ then
  0 ?do
    l-ha1 @ i + es@ l-ha2 @ i + es@ 2dup <> if
      - 0< if unloop -1 IO-SEG seg-base! exit then
      unloop 1 IO-SEG seg-base! exit
    then
    2drop
  loop
  l-hn1 @ l-hn2 @ -
  IO-SEG seg-base! ;

\ --- tables ---
\ A table is a heap block whose payload is four cells: the capacity, the
\ address of the slot array, the number of entries and the flags.  The
\ slot array is a heap block of seven cells per slot: the key (three
\ cells), the value (three cells) and the occupied flag.  The address a
\ table value carries is the payload address of the table's block.
variable l-tb drop
variable l-tz drop
variable l-tt drop
variable l-k1 drop
variable l-k2 drop
variable l-kt drop
variable l-w1 drop
variable l-w2 drop
variable l-wt drop
variable l-ts drop
variable l-nid drop      \ the id of the native that is called
variable l-nativecall drop \ 1 when the last op-call was a native
variable l-gn drop       \ the number of the loop variables of a generic for
variable l-ga drop       \ the rest of a number that tonumber parses
variable l-gctl drop     \ the slot of the control variable of a generic for
variable l-pg drop       \ the payload of the program buffer
variable l-pg-cap drop   \ its capacity in cells
variable l-pg-used drop  \ the cells in use, the terminator included
variable l-pg-n drop     \ the number of its lines
variable l-pgoff drop    \ an offset in the program buffer
variable l-pgnum drop    \ a line number
variable l-pglen drop    \ a length
variable l-pgtmp drop    \ a temporary
variable l-pgold drop    \ the old length of a line
variable l-pgdelta drop  \ the change of the length of a line
variable l-hsrc drop     \ the source of a heap copy
variable l-hdst drop     \ its destination
variable l-hn drop       \ its length
variable l-hi drop       \ its cursor
variable l-pa drop       \ the base of a text that is being run
variable l-plen drop     \ its length
variable l-pi drop       \ the cursor in it
variable l-pj drop       \ the length of the line that starts there
variable l-pline drop    \ the number of the line that is running
variable l-pgcur drop    \ the slice that is being loaded
create l-pgname 12 allot  \ the name of the program: the slice it came from
variable l-pgnl drop      \ its length
variable l-quit drop      \ `!quit` asks the session to end
variable l-prompts drop   \ print the "L> " prompt (a test hook)
1 constant l-heap-version \ bump when the heap layout changes
variable l-lib? drop      \ the math/table prelude has been loaded
variable l-libblk drop    \ the prelude source while it is compiled
variable l-basehp drop    \ the heap pointer after a fresh session init
variable l-fresh? drop    \ no user line has run yet
variable l-heapleft drop  \ the cells left while a heap snapshot loads
variable l-heapnext drop  \ the next snapshot slice
create l-hmeta 18 cells allot \ the snapshot metadata while it loads
variable l-heap-init-xt drop \ reset a fresh session after a bad snapshot
variable l-ferr drop      \ the code of the last Forth throw
variable l-fd drop        \ the Forth depth at the start of `forth` or `tonumber`
variable l-fn drop        \ the number of arguments or results of `forth`
variable l-nup drop       \ the upvalues of the function being compiled
create l-ups 4 allot      \ the enclosing slot of each
variable l-upi drop       \ the place of an upvalue that was found
variable l-upf drop       \ whether it was found
variable l-rnup drop      \ the upvalues of the body that just ended
create l-rups 4 allot     \ its enclosing slots
variable l-upb drop       \ the closure block of the running frame
variable l-mvn drop       \ the number of the locals, in the runtime
variable l-envb drop      \ an environment block
variable l-psoff drop     \ the cursor of a save
variable l-mode drop     \ 1 runs a program, 0 lists it
variable l-cva drop      \ the verb of a command
variable l-vn drop       \ its length
variable l-aa drop       \ the argument of a command
variable l-an drop       \ its length
variable l-dev drop      \ 0 = BF slice, 1 = SD: FAT file
variable l-ta drop       \ the address while a line is trimmed
variable l-tn drop       \ its length while it is trimmed
variable l-ctb drop      \ the slot of the table of a constructor
variable l-ci drop       \ the index of the next array item of a constructor
variable l-ci2 drop      \ the first index of the values of TPACK
variable l-ni1 drop      \ the index of nexti
variable l-ni2 drop      \ the high half of the index of nexti
variable l-ni3 drop      \ the tag of the index of nexti
variable l-ct1 drop      \ the tag of the first operand of a concatenation
variable l-ct2 drop      \ the tag of the second operand

\ --- static text fragments ---
create k-if    105 c, 102 c,
create k-then  116 c, 104 c, 101 c, 110 c,
create k-else  101 c, 108 c, 115 c, 101 c,
create k-elseif 101 c, 108 c, 115 c, 101 c, 105 c, 102 c,
create k-end   101 c, 110 c, 100 c,
create k-while 119 c, 104 c, 105 c, 108 c, 101 c,
create k-do    100 c, 111 c,
create k-print 112 c, 114 c, 105 c, 110 c, 116 c,
create k-and   97 c, 110 c, 100 c,
create k-or    111 c, 114 c,
create k-not   110 c, 111 c, 116 c,
create k-repeat 114 c, 101 c, 112 c, 101 c, 97 c, 116 c,
create k-for    102 c, 111 c, 114 c,
create k-in     105 c, 110 c,
create k-until 117 c, 110 c, 116 c, 105 c, 108 c,
create k-break 98 c, 114 c, 101 c, 97 c, 107 c,
create k-function 102 c, 117 c, 110 c, 99 c, 116 c, 105 c, 111 c, 110 c,
create k-local 108 c, 111 c, 99 c, 97 c, 108 c,
create k-return 114 c, 101 c, 116 c, 117 c, 114 c, 110 c,
create p-plus  43 c,
create p-minus 45 c,
create p-star  42 c,
create p-slash 47 c,
create p-dslash 47 c, 47 c,
create p-percent 37 c,
create p-caret 94 c,
create p-lt    60 c,
create p-gt    62 c,
create p-le    60 c, 61 c,
create p-ge    62 c, 61 c,
create p-eq    61 c, 61 c,
create p-set   61 c,
create p-ne    126 c, 61 c,
create p-tilde 126 c,
create p-amp   38 c,
create p-pipe  124 c,
create p-shl   60 c, 60 c,
create p-shr   62 c, 62 c,
create p-cat   46 c, 46 c,
create p-dot   46 c,
create s-pcall  112 c, 99 c, 97 c, 108 c, 108 c,
create p-lp    40 c,
create p-rp    41 c,
create p-comma 44 c,
create p-hash  35 c,
create p-semi  59 c,
create p-lb    91 c,
create p-rb    93 c,
create p-lc    123 c,
create p-rc    125 c,
create p-dots  46 c, 46 c, 46 c,
create m-lerr  76 c, 69 c, 82 c, 82 c,
create s-length 108 c, 101 c, 110 c, 103 c, 116 c, 104 c,
create s-select 115 c, 101 c, 108 c, 101 c, 99 c, 116 c,
create s-next  110 c, 101 c, 120 c, 116 c,
create s-pairs 112 c, 97 c, 105 c, 114 c, 115 c,
create s-ipairs 105 c, 112 c, 97 c, 105 c, 114 c, 115 c,
create s-nexti 110 c, 101 c, 120 c, 116 c, 105 c,
create s-log    108 c, 111 c, 103 c,
create s-substr 115 c, 117 c, 98 c, 115 c, 116 c, 114 c,
create s-far    102 c, 97 c, 114 c,
create s-peek   112 c, 101 c, 101 c, 107 c,
create s-poke   112 c, 111 c, 107 c, 101 c,
create s-ptr    112 c, 116 c, 114 c,
create s-forth  102 c, 111 c, 114 c, 116 c, 104 c,
create s-ferr   102 c, 108 c, 97 c, 115 c, 116 c, 101 c, 114 c, 114 c,
create s-type   116 c, 121 c, 112 c, 101 c,
create s-tostr  116 c, 111 c, 115 c, 116 c, 114 c, 105 c, 110 c, 103 c,
create s-tonum  116 c, 111 c, 110 c, 117 c, 109 c, 98 c, 101 c, 114 c,
create s-error  101 c, 114 c, 114 c, 111 c, 114 c,
create s-assert 97 c, 115 c, 115 c, 101 c, 114 c, 116 c,
create s-afail  97 c, 115 c, 115 c, 101 c, 114 c, 116 c, 105 c, 111 c, 110 c, 32 c, 102 c, 97 c, 105 c, 108 c, 101 c, 100 c,
create s-floor  102 c, 108 c, 111 c, 111 c, 114 c,
create s-ufloat 95 c, 105 c, 115 c, 102 c, 108 c, 111 c, 97 c, 116 c,
create s-ubyte  95 c, 98 c, 121 c, 116 c, 101 c,
create s-uchar  95 c, 99 c, 104 c, 97 c, 114 c,
create t-nil    110 c, 105 c, 108 c,
create t-num    110 c, 117 c, 109 c, 98 c, 101 c, 114 c,
create t-bool   98 c, 111 c, 111 c, 108 c, 101 c, 97 c, 110 c,
create t-str    115 c, 116 c, 114 c, 105 c, 110 c, 103 c,
create t-tab    116 c, 97 c, 98 c, 108 c, 101 c,
create t-fn     102 c, 117 c, 110 c, 99 c, 116 c, 105 c, 111 c, 110 c,
create t-ttab   60 c, 116 c, 97 c, 98 c, 108 c, 101 c, 62 c,
create t-tfn    60 c, 102 c, 117 c, 110 c, 99 c, 116 c, 105 c, 111 c, 110 c, 62 c,
create t-true   116 c, 114 c, 117 c, 101 c,
create t-false  102 c, 97 c, 108 c, 115 c, 101 c,
create l-tsrc
  t-nil , 3 , t-num , 6 , t-bool , 7 , t-str , 6 , t-tab , 5 , t-fn , 8 ,
  t-ttab , 7 , t-tfn , 10 , t-true , 4 , t-false , 5 ,
create s-run    114 c, 117 c, 110 c,
create s-list   108 c, 105 c, 115 c, 116 c,
create s-dir    100 c, 105 c, 114 c,
create s-help   104 c, 101 c, 108 c, 112 c,
create s-new    110 c, 101 c, 119 c,
create s-cancel 99 c, 97 c, 110 c, 99 c, 101 c, 108 c,
create s-quit   113 c, 117 c, 105 c, 116 c,
create s-load   108 c, 111 c, 97 c, 100 c,
create s-save   115 c, 97 c, 118 c, 101 c,
create s-rename 114 c, 101 c, 110 c, 97 c, 109 c, 101 c,
create s-edit   101 c, 100 c, 105 c, 116 c,
create s-copy   99 c, 111 c, 112 c, 121 c,
create s-delete 100 c, 101 c, 108 c, 101 c, 116 c, 101 c,
create s-renum  114 c, 101 c, 110 c, 117 c, 109 c, 98 c, 101 c, 114 c,
create s-lib    108 c, 105 c, 108 c, 97 c, 45 c, 108 c, 105 c, 98 c,
create s-libheap 108 c, 105 c, 108 c, 97 c, 45 c, 104 c, 101 c, 97 c, 112 c,
create s-libcmd 108 c, 105 c, 98 c,
create s-hash   35 c,

\ --- helpers ---
: l-err ( code -- )
  l-progline @ if l-progline @ . ." : " then
  m-lerr 4 type space . cr ;

: l-ws? ( c -- f )
  dup 32 = over 10 = or over 9 = or swap 13 = or ;
: l-digit? ( c -- f )
  dup 48 < 0= swap 58 < and ;
: l-lower? ( c -- f )
  dup 97 < 0= swap 123 < and ;
: l-upper? ( c -- f )
  dup 65 < 0= swap 91 < and ;
: l-id0? ( c -- f )
  dup l-lower? over l-upper? or swap 95 = or ;
: l-id? ( c -- f )
  dup l-id0? over l-digit? or nip ;
: l-src@ ( i -- c )
  dup l-src-n @ < 0= if drop 0 else l-src @ + hget then ;

\ Current token access; an empty stream means the statement is unfinished.
: l-eof? ( -- f ) l-pos @ l-ntok @ < 0= ;
\ The token text is copied out of the source heap into l-lbuf, because the
\ parser, the kernel's compare and evaluate, and the string decoder all take
\ dictionary addresses.
: l-defbuf ( -- a ) l-ctxn @ 16 * l-defbufs + ;
: l-tgtbuf ( -- a ) l-ctxn @ 16 * l-tgtbufs + ;
: l-fnabuf ( -- a ) l-ctxn @ 16 * l-fnabufs + ;

: l-defsave ( a n -- )
  dup l-defn !
  l-sn ! l-sa !
  l-sa @ l-defbuf l-sn @ cmove
  l-defbuf l-defa ! ;

: l-tgtsave ( a n -- )
  dup l-tgtn !
  l-sn ! l-sa !
  l-sa @ l-tgtbuf l-sn @ cmove
  l-tgtbuf l-tgta ! ;

: l-fnasave ( a n -- )
  dup l-fnn !
  l-sn ! l-sa !
  l-sa @ l-fnabuf l-sn @ cmove
  l-fnabuf l-fna ! ;

: l-tstart ( i -- a )
  dup l-tok-a + @ l-src @ + l-hsrc !
  l-tok-n + @ l-hn !
  l-hn @ 0 ?do
    l-hsrc @ i + hget l-lbuf i + c!
  loop
  l-lbuf ;
: l-tlen ( i -- n ) l-tok-n + @ ;
: l-cur ( -- a n ) l-eof? if l-lbuf 0 else l-pos @ l-tstart l-pos @ l-tlen then ;
: l-cur= ( ca cn -- f ) l-cur compare 0= ;
: l-op? ( ca cn -- f )
  l-eof? if 2drop false exit then
  l-pos @ l-tok-k + @ 4 <> if 2drop false exit then
  l-cur= ;
\ The token after the current one, when it is an operator: the `length`
\ call looks at the parenthesis that follows its name.
: l-next-op? ( ca cn -- f )
  l-pos @ 1+ l-ntok @ u< 0= if 2drop false exit then
  l-pos @ 1+ l-tok-k + @ 4 <> if 2drop false exit then
  l-pos @ 1+ l-tstart l-pos @ 1+ l-tlen compare 0= ;
\ The current token, when it is an operator and it is this one.  The
\ answer is false when the token is another one, so the word that asks
\ for it can go on with the token it did not get.
: l-cur-op? ( ca cn -- f )
  l-eof? if 2drop false exit then
  l-pos @ l-tok-k + @ 4 <> if 2drop false exit then
  l-cur compare 0= ;
\ A call is a name and a `(` directly after it, with no space between:
\ `f(1)`, not `f (1)`.  The tokenizer keeps the place of every token, so
\ the two are neighbours when the second one starts where the first one
\ ends.
: l-call? ( -- f )
  l-pos @ 1+ l-ntok @ u< 0= if false exit then
  l-pos @ 1+ l-tok-k + @ 4 <> if false exit then
  l-pos @ 1+ l-tok-a + @
  l-pos @ l-tok-a + @ l-pos @ l-tlen +
  <> if false exit then
  p-lp 1 l-pos @ 1+ l-tstart l-pos @ 1+ l-tlen compare 0= ;
: l-kind@ ( -- k ) l-pos @ l-tok-k + @ ;

\ l-want: the current token has to be the keyword; -23 at the end.
: l-want ( ca cn code -- )
  >r
  l-eof? if r> -23 throw then
  l-cur compare 0= if 1 l-pos +! r> drop exit then
  r> throw ;

: l-op! ( ca cn code -- )
  l-eof? if -23 throw then
  l-pos @ l-tok-k + @ 4 <> if throw then
  l-want ;

\ bytecode emission
\ The bytecode of a line has a room of its own: a line that asks for
\ more than the buffer holds is refused with -37, because a bytecode
\ that runs past the buffer would write over the symbol table.  The room
\ is a variable, so that a test can make a body run out of it; the room
\ of the buffer itself is the limit, so a larger number cannot overrun it.
: l-room? ( -- f ) l-cp @ l-cblimit @ 1024 min u< ;
: code, ( x -- ) l-room? 0= if -37 throw then l-cp @ l-code @ + hset 1 l-cp +! ;
: code2, ( x op -- ) code, code, ;
\ The opcode comes first, then the operands.  The operands are pushed
\ the other way round, so the last one is on the top of the stack.
: code3, ( x1 x2 op -- ) code, code, code, ;
: code4, ( x1 x2 x3 x4 op -- ) code, code, code, code, code, ;
: here-cp ( -- i ) l-cp @ ;
: l-patch ( slot -- ) here-cp swap l-code @ + hset ;
\ A jump reserves a cell for its target, and that cell has to be in the
\ buffer as well: the check of code, alone would let a jump at the end
\ of the buffer point past it.
: l-jslot ( -- slot ) l-room? 0= if -37 throw then l-cp @ 1 l-cp +! ;
: l-jz ( -- slot ) OP-JZ code, l-jslot ;
: l-jmp ( -- slot ) OP-JMP code, l-jslot ;

\ The size of an opcode: the cells that follow it.  The table has one
\ entry per opcode, and the walk of the bytecode needs it to find the
\ operands of the opcodes that have them.
create l-opsz
2 c, 1 c, 1 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c,
1 c, 1 c, 0 c, 0 c, 0 c, 1 c, 0 c, 0 c, 0 c, 2 c, 0 c, 0 c, 0 c,
0 c, 0 c, 0 c, 0 c, 0 c, 1 c,
1 c, 1 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c,
2 c, 1 c, 1 c, 1 c, 2 c,
2 c,
0 c, 1 c, 4 c, 0 c, 0 c, 1 c,
4 c, 0 c,
1 c, 1 c, 6 c, 3 c,

\ --- source input ---
\ The session prints "Lila ready." once and then reads lines without a
\ prompt.  `l-prompts` is a test hook: the console harness turns it on so
\ that it can tell when a line is done.
: l-prompt ( -- ) l-prompts @ if ." L> " then ;

\ Append a line and its newline to the pending source.  A source that
\ grows past the cap is dropped with -1.
\ Copy a line from the dictionary input into the source heap.
: l-src-copy ( a dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + c@ l-hdst @ i + es!
  loop
  IO-SEG seg-base! ;

: l-feed ( a n -- )
  l-sn ! l-sa !
  l-src-n @ l-src-cap > 0= if
    l-sa @ l-src @ l-src-n @ + l-sn @ l-src-copy
    10 l-src @ l-src-n @ + l-sn @ + hset
    l-src-n @ l-sn @ + 1+ l-src-n !
  then
  l-src-n @ l-src-cap > if -1 l-err 0 l-src-n ! then ;

\ Read one line into l-lbuf.  The line is dispatched by the session: a
\ command, a numbered program line, or LILA.
: l-read ( -- ) l-lbuf 120 accept l-got ! cr ;

\ --- tokenizer ---
: l-tok-add ( start len kind -- )
  l-ntok @ l-tok-max 1- > if -2 throw then
  l-ntok @ l-tok-k + !
  l-ntok @ l-tok-n + !
  l-ntok @ l-tok-a + !
  1 l-ntok +! ;
: l-skip-comment
  begin l-ti @ l-src-n @ < while
    l-ti @ l-src@ 10 = if 1 l-ti +! exit then
    1 l-ti +!
  repeat ;

\ An exponent marker: e or E, an optional sign and a digit.
: l-exp ( -- f )
  l-ti @ l-src@ dup 101 = swap 69 = or 0= if false exit then
  l-ti @ 1+ l-src@ dup 43 = over 45 = or if
    drop l-ti @ 2 + l-src@
  else
    drop l-ti @ 1+ l-src@
  then
  l-digit? 0= if false exit then
  1 l-ti +!
  l-ti @ l-src@ dup 45 = over 43 = or if drop 1 l-ti +! else drop then
  begin l-ti @ l-src@ l-digit? while
    1 l-ti +!
  repeat
  true ;

\ A number: digits, maybe a point with fraction digits, maybe an exponent.
: l-scan-number
  l-ti @ >r
  begin l-ti @ l-src@ l-digit? while
    1 l-ti +!
  repeat
  1 l-alen !
  l-ti @ l-src@ 46 = l-ti @ 1+ l-src@ l-digit? and if
    1 l-ti +!
    begin l-ti @ l-src@ l-digit? while
      1 l-ti +!
    repeat
    5 l-alen !
  then
  l-exp if 5 l-alen ! then
  r@ l-ti @ r@ - l-alen @ l-tok-add r> drop ;
: l-scan-name
  l-ti @ >r
  begin l-ti @ l-src-n @ < while
    l-ti @ l-src@ l-id? 0= if
      r@ l-ti @ r@ - 2 l-tok-add r> drop exit then
    1 l-ti +!
  repeat
  r@ l-ti @ r@ - 2 l-tok-add r> drop ;
: l-scan-string
  l-ti @ 1+ l-ti !
  l-ti @ >r
  0 l-esc-seen !
  begin l-ti @ l-src-n @ < while
    l-ti @ l-src@
    dup 34 = if
      drop
      r@ l-ti @ r@ - 3 l-tok-add
      r> drop 1 l-ti +! exit
    then
    dup 10 = if
      drop
      l-esc-seen @ if -5 throw then
      -3 throw
    then
    dup 92 = if
      drop
      l-ti @ 1+ l-src-n @ < 0= if -4 throw then
      l-ti @ 1+ l-src@ 10 = if -4 throw then
      1 l-esc-seen !
      2 l-ti +!
    else
      drop 1 l-ti +!
    then
  repeat
  -5 throw ;
: l-2nd= ( c -- f ) l-ti @ 1+ l-src@ = ;
\ The next character is one of two: `<` is followed by `=` or by `<`, and
\ `>` is followed by `=` or by `>`.  The two candidates are the ones the
\ operator can grow into: `<<`, `>>`, `<=` and `>=`.
: l-pair? ( c -- f )
  dup 60 = if drop l-ti @ 1+ l-src@ dup 61 = swap 60 = or exit then
  dup 62 = if drop l-ti @ 1+ l-src@ dup 61 = swap 62 = or exit then
  dup 61 = if drop 61 l-2nd= exit then
  dup 126 = if drop 61 l-2nd= exit then
  dup 46 = if drop 46 l-2nd= exit then
  dup 47 = if drop 47 l-2nd= exit then
  drop false ;
: l-token ( -- )
  l-ti @ l-src@
  dup l-ws? if drop 1 l-ti +! exit then
  dup 45 = if
    l-ti @ 1+ l-src@ 45 = if drop l-skip-comment exit then
    drop l-ti @ 1 4 l-tok-add 1 l-ti +! exit
  then
  dup 46 = if                   \ the varargs: three dots
    l-ti @ 1+ l-src@ 46 = if
      l-ti @ 2 + l-src@ 46 = if
        drop
        l-ti @ 3 4 l-tok-add 3 l-ti +! exit then
    then
  then
  dup l-digit? if drop l-scan-number exit then
  dup l-id0? if drop l-scan-name exit then
  dup 34 = if drop l-scan-string exit then
  dup l-pair? if
    drop l-ti @ 2 4 l-tok-add 2 l-ti +! exit then
  drop l-ti @ 1 4 l-tok-add 1 l-ti +! ;
: l-tokenize
  0 l-ntok ! 0 l-ti !
  begin l-ti @ l-src-n @ < while l-token repeat ;

\ --- symbol table ---
: l-sym-addr ( i -- a ) 15 * l-symblk @ + ;
: l-sym-len@ ( i -- n ) l-sym-n + @ ;

\ Copy a DS name into the heap.
: h-copy-in ( a dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + c@ l-hdst @ i + es!
  loop
  IO-SEG seg-base! ;

\ Copy a byte string from DS into a new heap block.  The value is the
\ string's three cells: the bytes, the length and the tag.
: t-name ( a n -- v1 v2 )
  dup l-gn !
  over l-gv1 !
  l-gv2 !
  drop
  l-gn @ h-str l-va !
  l-gn @ l-va @ hset
  l-gv1 @ l-va @ 1+ l-gn @ h-copy-in
  l-va @ 1+ l-gv2 @ ;

: l-tnames-init ( -- )
  0 l-ti !
  begin l-ti @ 10 < while
    l-tsrc l-ti @ 2* + @
    l-tsrc l-ti @ 2* + 1+ @
    t-name swap
    l-tnames l-ti @ 2* + !
    l-tnames l-ti @ 2* + 1+ !
    1 l-ti +!
  repeat ;

\ Compare a DS name with a name in the heap.  The lengths are the same, so
\ the caller has already checked that.  ES goes back to the console segment
\ whatever the answer is.
: h-name= ( a n haddr -- f )
  l-hdst ! l-hn ! l-hsrc !
  true l-gv1 !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + c@ l-hdst @ i + es@ <> if 0 l-gv1 ! then
  loop
  IO-SEG seg-base!
  l-gv1 @ ;

\ The reserved words cannot be names: they are the words of the language
\ itself.  The device has no namespaces, so a reserved word cannot be a
\ global either.  The words that are only structural (`if`, `while`, `do`,
\ `print`) are not in the list: they are read as the start of a statement
\ and never as a name.
: l-eq? ( a n ca cn -- f ) compare 0= ;
: l-reserved? ( a n -- f )
  dup 3 = if
    2dup k-and 3 l-eq? if 2drop true exit then
    2dup k-not 3 l-eq? if 2drop true exit then
    2dup k-for 3 l-eq? if 2drop true exit then
    2drop false exit then
  dup 2 = if 2dup k-or 2 l-eq? if 2drop true exit then
    2dup k-in 2 l-eq? if 2drop true exit then
    2drop false exit then
  dup 5 = if
    2dup k-break 5 l-eq? if 2drop true exit then
    2dup k-until 5 l-eq? if 2drop true exit then
    2dup k-local 5 l-eq? if 2drop true exit then
    2drop false exit then
  dup 6 = if
    2dup k-repeat 6 l-eq? if 2drop true exit then
    2dup k-return 6 l-eq? if 2drop true exit then
    2drop false exit then
  dup 8 = if 2dup k-function 8 l-eq? if 2drop true exit then
    2drop false exit then
  2drop false ;

: l-slot ( a n -- slot )
  l-sn ! l-sa !
  l-sn @ 15 > if -6 throw then
  l-sa @ l-sn @ l-reserved? if -54 throw then
  l-nsym @ 0 ?do
    l-sn @ i l-sym-len@ = if
      l-sa @ l-sn @ i l-sym-addr h-name= if
        i unloop exit
      then
    then
  loop
  l-nsym @ l-gmax 1- > if -6 throw then
  l-nsym @ >r
  l-sa @ r@ l-sym-addr l-sn @ h-copy-in
  l-sn @ r@ l-sym-n + !
  r> 1 l-nsym +! ;

\ --- the locals of a function ---
\ The names of the locals live in a pool that the nested functions share:
\ a nested function takes the names above the ones of the function that
\ holds it, and gives them back when its body ends.  The name that a
\ program sees is the last one of the pool with that text, so the search
\ runs from the top of the pool down to the first name of the function.
: l-find-in ( a n lo hi -- f )
  l-hi2 ! l-lo ! l-sn ! l-sa !
  0 l-sl ! false l-fn !
  l-hi2 @ l-lo @ > 0= if false exit then
  l-hi2 @ l-lo @ ?do
    l-sn @ i l-lsym-n + @ = if
      l-sa @ l-sn @ i 15 * l-lsym + i l-lsym-n + @ compare 0= if
        i l-lsym-s + @ l-sl !
        true l-fn !
      then
    then
  loop
  l-fn @ ;
: l-find-local ( a n -- f ) l-fnbase @ l-lnn @ l-find-in ;
: l-find-parent ( a n -- f )
  l-ctxn @ 0= if 2drop false exit then
  l-ctxn @ 1- 9 * l-ctx + 5 + @ l-fnbase @ l-find-in ;
\ A name is a local of the function that is being compiled, or a global.
\ The locals of the function that holds this one are not seen: a nested
\ function has no access to them until the closures of B8.
\ A name is loaded or stored from the frame, from the closure environment
\ of a nested function, or from the globals.
: l-emit-load ( -- )
  l-alocal @ 1 = if l-fslot @ OP-LGET code2, else
  l-alocal @ 2 = if l-fslot @ OP-LGETU code2, else
  l-fslot @ OP-LOAD code2, then then ;
: l-emit-store ( -- )
  l-alocal @ 1 = if l-fslot @ OP-LSET code2, else
  l-alocal @ 2 = if l-fslot @ OP-LSETU code2, else
  l-fslot @ OP-STORE code2, then then ;

\ The place of an upvalue that is already captured: ( -- i f ).
: l-ups-find ( -- i f )
  0 l-upi ! 0 l-upf !
  l-nup @ 0> if l-ups 0 + @ l-sl @ = if 0 l-upi ! 1 l-upf ! then then
  l-nup @ 1 > if l-ups 1 + @ l-sl @ = if 1 l-upi ! 1 l-upf ! then then
  l-nup @ 2 > if l-ups 2 + @ l-sl @ = if 2 l-upi ! 1 l-upf ! then then
  l-nup @ 3 > if l-ups 3 + @ l-sl @ = if 3 l-upi ! 1 l-upf ! then then
  l-upi @ l-upf @ ;

: l-resolve-near ( a n -- f )
  l-nn ! l-na !
  l-na @ l-nn @ l-find-local if
    l-sl @ l-fslot ! 1 l-alocal ! true exit then
  l-na @ l-nn @ l-find-parent if
    \ the same enclosing local is captured once: a read and a write of
    \ the name share the cell of the environment
    l-ups-find if
      l-fslot ! 2 l-alocal ! true exit then
    drop                      \ the place of the search, when it found none
    l-nup @ 3 > if -45 throw then
    l-sl @ l-nup @ l-ups + !
    1 l-nup +!
    l-nup @ 1- l-fslot ! 2 l-alocal ! true exit then
  false ;

: l-resolve ( a n -- slot kind )
  l-nn ! l-na !
  l-na @ l-nn @ l-resolve-near if l-fslot @ l-alocal @ exit then
  l-na @ l-nn @ l-slot 0 ;
\ A local takes the next slot of the frame.  The name goes into the pool
\ and is found by the search above.
: l-declare ( a n -- slot )
  l-sn ! l-sa !
  l-sn @ 15 > if -45 throw then
  l-lnn @ 31 > if -45 throw then
  l-sa @ l-sn @ l-reserved? if -54 throw then
  l-sa @ l-lnn @ 15 * l-lsym + l-sn @ cmove
  l-sn @ l-lnn @ l-lsym-n + !
  l-nlocals @ l-lnn @ l-lsym-s + !
  1 l-nlocals +!
  l-lnn @ 1+ l-lnn !
  l-nlocals @ 1- ;
\ A block opens a scope: the names that are declared in it die with it.
: l-scope-open ( -- )
  l-lscn @ 31 > if -45 throw then
  l-lnn @ l-lscn @ l-lsc + !
  1 l-lscn +! ;
: l-scope-close ( -- )
  l-lscn @ 0= if exit then
  l-lscn @ 1- l-lsc + @ l-lnn !
  l-lscn @ 1- l-lscn ! ;
\ The state of a function that is saved while a nested one is compiled:
\ the pools, the locals, the breaks, the loops, the first name of the
\ function, how deep the functions are nested and the name of the
\ function that is being defined.  The name waits here because the body
\ of a function may define a function of its own.
: l-ctx-push ( -- )
  l-ctxn @ 8 > if -45 throw then
  l-lnn @ l-ctxn @ 9 * l-ctx + !
  l-lscn @ l-ctxn @ 9 * l-ctx + 1+ !
  l-nlocals @ l-ctxn @ 9 * l-ctx + 2 + !
  l-nbrk @ l-ctxn @ 9 * l-ctx + 3 + !
  l-nlpb @ l-ctxn @ 9 * l-ctx + 4 + !
  l-fnbase @ l-ctxn @ 9 * l-ctx + 5 + !
  l-nfn @ l-ctxn @ 9 * l-ctx + 6 + !
  l-defa @ l-ctxn @ 9 * l-ctx + 7 + !
  l-defn @ l-ctxn @ 9 * l-ctx + 8 + !
  1 l-ctxn +! ;
: l-ctx-pop ( -- )
  l-ctxn @ 0= if exit then
  l-ctxn @ 1- 9 * l-ctx + @ l-lnn !
  l-ctxn @ 1- 9 * l-ctx + 1+ @ l-lscn !
  l-ctxn @ 1- 9 * l-ctx + 2 + @ l-nlocals !
  l-ctxn @ 1- 9 * l-ctx + 3 + @ l-nbrk !
  l-ctxn @ 1- 9 * l-ctx + 4 + @ l-nlpb !
  l-ctxn @ 1- 9 * l-ctx + 5 + @ l-fnbase !
  l-ctxn @ 1- 9 * l-ctx + 6 + @ l-nfn !
  l-ctxn @ 1- 9 * l-ctx + 7 + @ l-defa !
  l-ctxn @ 1- 9 * l-ctx + 8 + @ l-defn !
  l-ctxn @ 1- l-ctxn ! ;

\ --- string escapes ---
\ The table maps an escape letter to its byte; 0 means not an escape.  The
\ index is the letter minus 97.
\ The decoder runs twice over a literal: once to count the bytes and once to
\ write them, because the heap block has to be the exact size of the string.
\ l-emit? says which pass it is, and l-so is the address of the next byte to
\ write.  In the counting pass nothing is written and ES is not touched.
variable l-emit? drop
variable l-so drop
variable l-sb drop
create l-esct 7 c, 8 c, 0 c, 0 c, 0 c, 12 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 0 c, 10 c, 0 c, 0 c, 0 c, 13 c, 0 c, 9 c, 0 c, 11 c,
: l-esc-simple ( c -- b )
  97 - dup 0 < if drop 0 exit then
  dup 22 < if l-esct + c@ else drop 0 then ;
: l-hex ( c -- n f )
  dup 48 58 within if 48 - true exit then
  dup 65 71 within if 55 - true exit then
  dup 97 103 within if 87 - true exit then
  drop 0 false ;
: l-esc-emit ( byte -- )
  l-emit? @ if l-so @ es! l-so @ 1+ l-so ! else drop then
  c-tot @ 1+ c-tot ! ;
: l-esc-advance ( n -- ) c-n2 @ + c-n2 ! ;
\ UTF-8: the leading byte first, then the continuation bytes.
: l-u8 ( cp -- )
  dup 0x7f u> if
    dup 0x7ff u> if
      dup 12 rshift 0x0f and 0xe0 or l-esc-emit
      dup 6 rshift 0x3f and 0x80 or l-esc-emit
      0x3f and 0x80 or l-esc-emit
    else
      dup 6 rshift 0x1f and 0xc0 or l-esc-emit
      0x3f and 0x80 or l-esc-emit
    then
  else
    l-esc-emit
  then ;
\ One backslash escape, starting at the backslash in c-n2.
: l-esc ( -- )
  c-n2 @ 1+ c-n1 @ < 0= if -4 throw then
  c-a1 @ c-n2 @ 1+ + c@ l-got !
  l-got @ dup 34 = over 39 = or over 92 = or if
    l-esc-emit 2 l-esc-advance exit
  then
  drop
  l-got @ l-esc-simple dup if
    l-esc-emit 2 l-esc-advance exit
  then
  drop
  l-got @ 120 = if
    c-n2 @ 3 + c-n1 @ < 0= if -4 throw then
    c-a1 @ c-n2 @ 2 + + c@ l-hex 0= if -4 throw then
    c-a1 @ c-n2 @ 3 + + c@ l-hex 0= if -4 throw then
    swap 16 * + l-esc-emit 4 l-esc-advance exit
  then
  l-got @ 122 = if
    2 l-esc-advance
    begin c-n2 @ c-n1 @ < while
      c-a1 @ c-n2 @ + c@
      dup l-ws? over 11 = or swap 12 = or
      if 1 l-esc-advance else exit then
    repeat exit
  then
  l-got @ 117 = if
    c-n2 @ 2 + c-n1 @ < 0= if -4 throw then
    c-a1 @ c-n2 @ 2 + + c@ 123 <> if -4 throw then
    0 c-a2 ! 0 l-qlo ! 0 l-qhi !
    3 l-esc-advance
    begin l-qhi @ 0= c-n2 @ c-n1 @ < and while
      c-a1 @ c-n2 @ + c@
      dup 125 = if
        drop
        l-qlo @ 0= if -4 throw then
        c-a2 @ l-u8
        1 l-esc-advance
        -1 l-qhi !
      else
        l-hex 0= if -4 throw then
        c-a2 @ 0x0fff u> if -4 throw then
        c-a2 @ 16 * + c-a2 !
        l-qlo @ 1+ l-qlo !
        1 l-esc-advance
      then
    repeat
    l-qhi @ 0= if -4 throw then
    exit
  then
  l-got @ 48 58 within if
    l-got @ 48 - c-a2 ! 1 l-qlo ! -1 l-qhi !
    2 l-esc-advance
    begin l-qhi @ 0<> l-qlo @ 3 < and c-n2 @ c-n1 @ < and while
      c-a1 @ c-n2 @ + c@
      dup 48 58 within if
        c-a2 @ 10 * swap 48 - + c-a2 !
        l-qlo @ 1+ l-qlo !
        1 l-esc-advance
      else
        drop 0 l-qhi !
      then
    repeat
    c-a2 @ 255 > if -4 throw then
    c-a2 @ l-esc-emit
    exit
  then
  -4 throw ;
\ Decode the escapes of the source into the output.  The source is c-a1/c-n1
\ and the cursor is c-n2; c-tot counts the bytes that came out.
: l-astr-decode ( -- )
  0 c-tot !
  0 c-n2 !
  begin c-n2 @ c-n1 @ < while
    c-a1 @ c-n2 @ + c@
    dup 92 = if
      drop l-esc
    else
      l-esc-emit
      1 l-esc-advance
    then
  repeat ;

\ Compile a string into the heap: a block of [length][bytes...].  The first
\ pass counts the bytes, so the block is exactly the size of the string.
: l-astr ( a n -- addr )
  c-n1 ! c-a1 !
  false l-emit? !
  l-astr-decode
  c-tot @ h-str l-sb !
  true l-emit? !
  l-sb @ 1+ l-so !
  HEAP-SEG seg-base!
  l-astr-decode
  c-tot @ l-sb @ es!
  IO-SEG seg-base!
  l-sb @ ;

\ --- parser ---
\ Multiply an unsigned 32-bit pair by ten; a carry out is -22.
: l-10* ( lo hi -- lo' hi' )
  swap 10 um* rot 10 um*
  l-qhi ! l-qlo ! l-phi ! l-plo !
  l-qhi @ 0<> if -22 throw then
  l-phi @ l-qlo @ +
  dup l-phi @ u< if -22 throw then
  l-plo @ swap ;

\ Accumulate into a 32-bit pair; reject what the payload cannot hold.
: l-num ( a n -- lo hi )
  l-num-n ! l-num-a !
  0 0
  l-num-n @ 0 ?do
    l-10*
    l-num-a @ i + c@ 48 - 0 d+
  loop
  dup 0< if -22 throw then ;
: l-expr0 ( -- ) 0 l-expr-xt @ execute ;

\ What the last expression was.  A call may give several values and the
\ varargs are a group of values, so the compiler has to know which of the
\ two it has: the last expression of a list of values may give all of
\ them, the others give one.  The state lives in l-just: 0 is a plain
\ value, 1 a call, 2 the varargs and 3 a group that is on the stack.
: l-fix1 ( -- )
  \ the expression gives one value: a group is adjusted to its first
  l-just @ 2 = if
    OP-VARARG1 l-varpos @ l-code @ + hset
  then
  l-just @ 3 = if
    OP-ONE code,
  then
  0 l-just ! ;

: l-fixall ( -- )
  \ the expression may give all of its values: a call keeps all of them
  l-just @ 1 = if
    2 l-callpos @ l-code @ + 2 + hset
  then
  l-just @ 0<> if 3 l-just ! then ;

\ The varargs: the arguments that the call gave beyond the parameters
\ of the function.  They are a group of values, and the group is on the
\ stack when the expression is the last of a list.
: l-vararg ( -- )
  l-nvarf @ 0= if -47 throw then
  here-cp l-varpos !
  OP-VARARGS code,
  2 l-just ! ;

\ A call that may keep all of its values: the place of the opcode is
\ kept, so that the flag of the call can be patched later.
: l-call-at ( -- ) here-cp 3 - l-callpos ! 1 l-just ! ;

\ A list of values: the arguments of a call, the values of a return or
\ the values of an assignment.  The last expression of the list may give
\ several values, the earlier ones give one each.  The number of the
\ values that are not in a group is left in l-nfix, and l-gexp says that
\ the last value is a group.
: l-vlist ( -- )
  0 l-nfix !
  0 l-gexp !
  begin
    l-expr0
    p-comma 1 l-op? if
      l-fix1
      1 l-nfix +!
      1 l-pos +!
      p-rp 1 l-cur-op? if -39 throw then
    else
      l-fixall
      l-just @ 3 = if 1 l-gexp ! else 1 l-nfix +! then
      exit
    then
  again ;

\ The argument list of a call: ( expr, expr, ... ).  The count of the
\ arguments is left in l-narg.  A trailing comma is not allowed.  The
\ count is negative when the last argument is a group of values: the
\ number of the fixed arguments is its negation less one.
: l-call-args ( -- )
  p-lp 1 -38 l-op!
  l-nfix @ >r l-gexp @ >r     \ the list that holds this call keeps its own
  p-rp 1 l-cur-op? if
    1 l-pos +! 0 l-narg !
    r> l-gexp ! r> l-nfix ! exit
  then
  l-vlist
  p-rp 1 -39 l-op!
  l-gexp @ if l-nfix @ 1+ negate l-narg ! else l-nfix @ l-narg ! then
  r> l-gexp ! r> l-nfix ! ;

\ The `length` call: the length of a string or the border of a table.
: l-len-call ( -- )
  2 l-pos +!              \ the name and the parenthesis
  l-expr0
  l-fix1
  p-rp 1 -10 l-op!
  OP-LEN code, ;

\ The native select: select(n, ...) gives the varargs from the n-th on
\ and select("#", ...) gives the number of the varargs.  The index is
\ negative when it counts from the end, and an index of zero is -48.
\ The varargs are the ones of the function that is being compiled, so
\ the function has to take them (-47).
: l-sel-call ( -- )
  2 l-pos +!              \ the name and the parenthesis
  l-nvarf @ 0= if -47 throw then
  l-eof? if -23 throw then
  l-kind@ 3 = if          \ the count: the string "#"
    l-pos @ l-tstart l-pos @ l-tlen s-hash 1 compare 0= if
      1 l-pos +!
      p-comma 1 l-op? if 1 l-pos +! else -39 throw then
      l-eof? if -23 throw then
      p-dots 3 l-op? if 1 l-pos +! else -39 throw then
      p-rp 1 -39 l-op!
      1 OP-SELECT code2,
      0 l-just !
      exit
    then
  then
  l-expr0                \ the index
  l-fix1
  p-comma 1 l-op? if 1 l-pos +! else -39 throw then
  l-eof? if -23 throw then
  p-dots 3 l-op? if 1 l-pos +! else -39 throw then
  p-rp 1 -39 l-op!
  0 OP-SELECT code2,
  3 l-just ! ;

\ The anonymous function is a value, and its body is compiled by a word
\ that comes later, so the call goes through the xt of that word.  The
\ word takes nothing off the stack, so nothing is left on it either.
: l-func-call ( -- ) l-func-xt @ execute ;

\ A float literal goes through the kernel's own number scanner.
\ A table constructor: {} or a list of fields.  The array items take the
\ indices 1, 2, ... in the order they are written, and a record field takes
\ its name.  The table is kept in a hidden local, so every field is a TSET
\ on the same table.  A field may be the last one and give several values:
\ the values then fill the array part from the current index on.
: l-field-key? ( -- f )
  l-kind@ 2 = if p-set 1 l-next-op? else false then ;

: l-ctor ( -- )
  l-nlocals @ l-ctb !
  1 l-nlocals +!
  l-nlocals @ 3 * 9 + 1024 > if -45 throw then
  OP-TNEW code,
  l-ctb @ OP-LSET code2,
  1 l-ci !
  begin
    p-rc 1 l-cur-op? if
      1 l-pos +!
      l-ctb @ OP-LGET code2,
      0 l-just !
      exit
    then
    l-field-key? if              \ name = value
      l-ctb @ OP-LGET code2,
      l-pos @ l-tstart l-pos @ l-tlen l-astr l-sb !
      l-sb @ OP-PUSHS code2,
      1 l-pos +!
      p-set 1 -21 l-op!
      l-ctb @ >r l-ci @ >r
      l-expr0
      r> l-ci ! r> l-ctb !
      l-fix1
      OP-TSET code,
    else                         \ a value at the next index
      l-ctb @ OP-LGET code2,
      l-ci @ 0 OP-PUSH code, swap code, code,
      l-ctb @ >r l-ci @ >r
      l-expr0
      r> l-ci ! r> l-ctb !
      p-comma 1 l-cur-op? if
        l-fix1
        OP-TSET code,
        1 l-ci +!
      else
        l-fixall
        l-just @ 3 = if
          OP-TPACK code,
          0 l-just !
          p-rc 1 -27 l-op!
          l-ctb @ OP-LGET code2,
          0 l-just !
          exit
        then
        OP-TSET code,
        1 l-ci +!
      then
    then
    p-comma 1 l-op? if 1 l-pos +! else
      l-ctb @ OP-LGET code2,
      0 l-just !
      p-rc 1 -27 l-op! exit
    then
  again ;

: l-primary0 ( -- )
  l-eof? if -23 throw then
  l-kind@
  dup 1 = if drop
    l-pos @ l-tstart l-pos @ l-tlen l-num
    OP-PUSH code, swap code, code,
    1 l-pos +! 0 l-just ! exit then
  dup 5 = if drop
    l-pos @ l-tstart l-pos @ l-tlen evaluate
    OP-PUSHF code, swap code, code,
    1 l-pos +! 0 l-just ! exit then
  dup 3 = if drop
    l-pos @ l-tstart l-pos @ l-tlen l-astr
    OP-PUSHS code2, 1 l-pos +! 0 l-just ! exit then
  dup 2 = if drop
    l-pos @ l-tstart l-pos @ l-tlen l-sn ! l-sa !
    l-sn @ 4 = if                \ the literal `true`
      l-sa @ l-sn @ t-true 4 compare 0= if
        -1 OP-PUSHB code2, 1 l-pos +! 0 l-just ! exit then
    then
    l-sn @ 5 = if                \ the literal `false`
      l-sa @ l-sn @ t-false 5 compare 0= if
        0 OP-PUSHB code2, 1 l-pos +! 0 l-just ! exit then
    then
    l-sn @ 8 = if                \ the anonymous function
      l-sa @ l-sn @ k-function 8 compare 0= if
        l-func-call exit then
    then
    l-sn @ 5 = if                \ pcall(f, ...)
      l-sa @ l-sn @ s-pcall 5 compare 0= if
        l-call? if
          1 l-pos +!
          l-call-args
          1 l-keep !
          l-keep @ l-narg @ 1- OP-PCALL code3,
          l-call-at
          exit
        then
      then
    then
    \ a local of the function, or an upvalue of a nested one
    l-sa @ l-sn @ l-resolve-near if
      l-call? if
        1 l-pos +!
        l-emit-load
        l-call-args
        1 l-keep !
        l-keep @ l-narg @ OP-CALL code3,
        l-call-at
      else
        l-emit-load
        1 l-pos +!
        0 l-just !
      then
      exit then
    \ the call `length(x)`
    l-sn @ 6 = if
      l-sa @ l-sn @ s-length 6 compare 0= if
        p-lp 1 l-next-op? if l-len-call exit then
      then
    then
    \ the call `select(n, ...)`
    l-sn @ 6 = if
      l-sa @ l-sn @ s-select 6 compare 0= if
        p-lp 1 l-next-op? if l-sel-call exit then
      then
    then
    \ a global
    l-sa @ l-sn @ l-slot l-fslot !
    l-call? if
      1 l-pos +!                \ the name
      l-fslot @ OP-LOAD code2,
      l-call-args
      1 l-keep !
      l-keep @ l-narg @ OP-CALL code3,
      l-call-at
    else
      l-fslot @ OP-LOAD code2,
      1 l-pos +!
      0 l-just !
    then
    exit then
  drop
  p-dots 3 l-op? if              \ the varargs
    1 l-pos +!
    l-vararg
    exit then
  p-lc 1 l-op? if                \ the table constructor
    1 l-pos +!
    p-rc 1 l-cur-op? if
      1 l-pos +!
      OP-TNEW code,
      0 l-just !
      exit
    then
    l-ctor
    exit then
  p-lp 1 -9 l-op!                 \ -23 at the end, -9 for anything else
  l-expr0
  l-fix1
  p-rp 1 -10 l-op! ;               \ -23 at the end, -10 for anything else

\ A primary with the table index: t[key].  The key is a whole expression,
\ so it is parsed with the parser's own state; that state is saved and
\ put back, because the key would otherwise change the precedence the
\ outer expression is parsed with.  The index may be chained: t[a][b].
: l-dot-key ( -- )
  1 l-pos +!                      \ the dot
  l-pos @ l-tok-k + @ 2 <> if -20 throw then
  l-pos @ l-tstart l-pos @ l-tlen l-astr OP-PUSHS code2,
  1 l-pos +! ;

\ One index in an expression: [key] or .name, always read.
: l-index-read ( -- )
  p-lb 1 l-op? if
    1 l-pos +!
    l-min @ >r l-bop @ >r
    l-expr0
    r> l-bop ! r> l-min !
    l-fix1
    p-rb 1 -28 l-op!
    OP-TGET code,
  else
    p-dot 1 l-op? if l-dot-key OP-TGET code, else -9 throw then
  then ;

\ The value that the index gives may be called: t[a](x).
: l-primary ( -- )
  l-primary0
  begin
    p-lb 1 l-op? p-dot 1 l-op? or if
      l-index-read
      0 l-just !
      p-lp 1 l-cur-op? l-ccall !   \ a call of the value that the index gives
      l-ccall @ if
        l-call-args
        1 l-keep !
        l-keep @ l-narg @ OP-CALL code3,
        l-call-at
      then
    else
      exit
    then
  again ;

\ The operand of a unary operator.  The power binds tighter than the
\ unary operators, so -2^2 is -(2^2).
: l-operand ( -- )
  l-min @ >r l-bop @ >r
  12 l-expr-xt @ execute
  r> l-bop ! r> l-min ! ;

\ Unary minus binds looser than the power: -2^2 is -(2^2).  The `not` is
\ a boolean, and it binds as tight as the other unary operators.
: l-unary ( -- )
  k-not 3 l-cur= if
    1 l-pos +!
    l-operand
    l-fix1
    OP-NOT code,
  else p-minus 1 l-op? if
    1 l-pos +!
    l-operand
    l-fix1
    OP-NEG code,
  else p-tilde 1 l-op? if       \ the bitwise complement
    1 l-pos +!
    l-operand
    l-fix1
    OP-BNOT code,
  else p-hash 1 l-op? if         \ the length or the border
    1 l-pos +!
    l-operand
    l-fix1
    OP-LEN code,
  else l-primary then then then then ;

: l-setop ( prec op right -- prec ) l-bright? ! l-bop ! 0 l-bshort ! ;

\ The operators of Lua 5.4, from the loosest to the tightest: or, and,
\ the comparisons, the bitwise operators, the shifts, the concatenation,
\ the sums, the products, the unary operators and the power.
: l-binop ( -- prec )
  l-pos @ l-ntok @ < 0= if 0 exit then
  k-or 2 l-cur= if 1 2 l-bshort ! 0 l-bright? ! exit then
  k-and 3 l-cur= if 2 1 l-bshort ! 0 l-bright? ! exit then
  p-caret  1 l-op? if 12 OP-POW  1 l-setop exit then
  p-dslash 2 l-op? if 10 OP-IDIV 0 l-setop exit then
  p-percent 1 l-op? if 10 OP-MOD 0 l-setop exit then
  p-slash  1 l-op? if 10 OP-DIV  0 l-setop exit then
  p-cat   2 l-op? if 8 OP-CONCAT 1 l-setop exit then
  p-eq    2 l-op? if 3 OP-EQ 0 l-setop exit then
  p-ne    2 l-op? if 3 OP-NE 0 l-setop exit then
  p-lt    1 l-op? if 3 OP-LT 0 l-setop exit then
  p-le    2 l-op? if 3 OP-LE 0 l-setop exit then
  p-ge    2 l-op? if 3 OP-GE 0 l-setop exit then
  p-gt    1 l-op? if 3 OP-GT 0 l-setop exit then
  p-pipe  1 l-op? if 4 OP-BOR  0 l-setop exit then
  p-tilde 1 l-op? if 5 OP-BXOR 0 l-setop exit then
  p-amp   1 l-op? if 6 OP-BAND 0 l-setop exit then
  p-shl   2 l-op? if 7 OP-SHL  0 l-setop exit then
  p-shr   2 l-op? if 7 OP-SHR  0 l-setop exit then
  p-plus  1 l-op? if 9 OP-ADD 0 l-setop exit then
  p-minus 1 l-op? if 9 OP-SUB 0 l-setop exit then
  p-star  1 l-op? if 10 OP-MUL 0 l-setop exit then
  0 ;

\ The expression: a sequence of operators and their right operands.  The
\ `and` and the `or` are short-circuit: the jump keeps the left value when
\ it decides, so the right operand is only run when it is needed.
: l-expr ( min -- )
  l-min !
  l-unary
  begin
    l-binop
    dup 0<> over l-min @ < 0= and
  while
    l-bprec !
    1 l-pos +!
    l-fix1                 \ the left operand gives one value
    l-bshort @ 0= if
      l-bright? @ if l-bprec @ else l-bprec @ 1+ then
      l-min @ >r
      l-bop @ >r
      l-bshort @ >r
      recurse
      r> l-bshort ! r> l-bop ! r> l-min !
      l-fix1               \ the right operand gives one value
      l-bop @ code,
    else
      l-bshort @ 1 = if OP-JFALSY else OP-JTRUTHY then code,
      l-jslot l-jv !
      OP-POP1 code,
      l-bright? @ if l-bprec @ else l-bprec @ 1+ then
      l-min @ >r
      l-bop @ >r
      l-bshort @ >r
      l-jv @ >r                 \ the slot of this jump: the right operand
      l-bright? @ >r             \ may have jumps of its own
      recurse
      r> l-bright? ! r> l-jv ! r> l-bshort ! r> l-bop ! r> l-min !
      l-fix1               \ the right operand gives one value
      l-jv @ l-patch
    then
    0 l-just !              \ the operator gives a plain value
  repeat drop ;
' l-expr l-expr-xt !

\ --- statements ---
\ A literal is not a name: it cannot be the target of an assignment.
: l-notlit? ( a n -- a n f )
  2dup t-true 4 compare 0= if drop drop false exit then
  2dup t-false 5 compare 0= if drop drop false exit then
  true ;

\ The descriptor of a target: a value on the stack with the kind of the
\ place (0 a global, 1 a local, 2 an indexed place) and the slot.
: l-desc ( kind slot -- ) OP-PUSH code, swap code, code, ;

\ An index of an assignment target: [key], and while another `[` follows,
\ the place is read so that the next key indexes into it.  The table is
\ on the stack when this word starts; the key is on the stack when it
\ ends, and the table is still below it.  So `t[a][b] = v` reads t[a]
\ first and leaves the table and the key of the last step.
\ The target side of an indexed place: leave the table and the final key
\ on the stack.  A deeper place is read as it is walked.
: l-index ( -- )
  begin
    p-lb 1 l-op? p-dot 1 l-op? or if
      p-lb 1 l-op? if
        1 l-pos +!
        l-min @ >r l-bop @ >r
        l-expr0
        r> l-bop ! r> l-min !
        l-fix1
        p-rb 1 -28 l-op!
      else
        l-dot-key
      then
      p-lb 1 l-op? p-dot 1 l-op? or if
        OP-TGET code,
      else exit then
    else exit then
  again ;

\ The target of a multiple assignment: a name, a local or an indexed
\ place.  The descriptor of the target goes on the stack, and the table
\ and the key of an indexed place are evaluated before the values.
: l-target ( -- )
  l-pos @ l-tstart l-pos @ l-tlen l-notlit? 0= if -21 throw then
  l-tgtsave            \ the name of the target
  1 l-pos +!
  p-lb 1 l-op? p-dot 1 l-op? or if   \ a table slot: t[key]
    l-tgta @ l-tgtn @ l-resolve l-alocal ! l-fslot !
    2 0 l-desc                   \ the kind of an indexed place
    l-emit-load
    l-index
    6 l-ndesc +!
  else
    l-tgta @ l-tgtn @ l-resolve l-alocal ! l-fslot !
    l-alocal @ 0= if 0 l-fslot @ l-desc else l-alocal @ l-fslot @ l-desc then
  then ;

\ The multiple assignment: a, b = ... .  The targets are compiled first:
\ the table and the key of an indexed place are evaluated before the
\ values, as in the single assignment.  The descriptors of the targets
\ and the values are on the stack when ASSIGN runs.
: l-massign ( -- )
  0 l-ntgt !
  0 l-ndesc !
  l-target
  1 l-ntgt +!
  3 l-ndesc +!
  begin
    p-comma 1 l-op? if
      1 l-pos +!
      l-target
      1 l-ntgt +!
      3 l-ndesc +!
    else
      p-set 1 -21 l-op!                \ -23 at the end, -21 for anything else
      l-vlist
      l-gexp @ l-nfix @ l-ndesc @ l-ntgt @ OP-ASSIGN code4,
      exit
    then
  again ;

\ The token i equals the string, when it is an operator.
: l-tok= ( i a n -- f )
  rot dup >r l-tstart r@ l-tlen compare 0= r> drop ;

\ The statement is a multiple assignment when a comma of its own comes
\ before the `=`: the commas inside the parentheses or the brackets of a
\ target belong to an index or to a call, not to the list of the targets,
\ and the operators of an index are tokens of their own as well.
: l-massign? ( -- f )
  l-pos @ l-walk !
  0                              \ the depth of the brackets and parentheses
  begin
    l-walk @ l-ntok @ u<
  while
    dup 0= if                    \ only the tokens of the top level matter
      l-walk @ p-comma 1 l-tok= if drop true exit then
      l-walk @ p-set 1 l-tok= if drop false exit then
    then
    l-walk @ p-lb 1 l-tok= l-walk @ p-lc 1 l-tok= or
    l-walk @ p-lp 1 l-tok= or if 1+ then
    l-walk @ p-rb 1 l-tok= l-walk @ p-rc 1 l-tok= or
    l-walk @ p-rp 1 l-tok= or if 1- then
    1 l-walk +!
  repeat
  drop false ;

: l-assign ( -- )
  l-massign? if l-massign exit then
  l-pos @ l-tstart l-pos @ l-tlen l-notlit? 0= if -21 throw then
  l-tgtsave            \ the name of the target
  1 l-pos +!
  p-lb 1 l-op? p-dot 1 l-op? or if   \ a table slot: t[key] = value
    l-tgta @ l-tgtn @ l-resolve l-alocal ! l-fslot !
    l-emit-load
    l-index
    p-lp 1 l-op? if             \ a call of the element: t[key](x)
      OP-TGET code,
      l-call-args
      0 l-keep !
      l-keep @ l-narg @ OP-CALL code3,
      0 l-just !
    else
      p-set 1 -21 l-op!                \ -23 at the end, -21 for anything else
      l-expr0
      l-fix1
      OP-TSET code,
    then
  else
    p-set 1 -21 l-op!                \ -23 at the end, -21 for anything else
    \ the target is resolved after the value is compiled: the
    \ compilation may resolve a name of its own
    l-expr0
    l-fix1
    l-tgta @ l-tgtn @ l-resolve l-alocal ! l-fslot !
    l-emit-store
  then ;

\ The print statement: print(a, b, c).  The values are printed with a
\ tab between them.  The last value may be a group of values, and then
\ all of them are printed.  The loop that reads the values is left with
\ an exit, so the closing parenthesis and the end of the line are
\ checked in the last turn of the loop.
: l-print ( -- )
  1 l-pos +!
  p-lp 1 -19 l-op!                 \ -23 at the end, -19 for anything else
  0 l-npr !
  p-rp 1 l-cur-op? if              \ print() is an empty line
    1 l-pos +!
    OP-EOL code,
    exit
  then
  l-expr0
  begin
    \ the tab goes before a value, so that a group that turns out to be
    \ empty leaves no tab behind
    p-comma 1 l-op? if
      l-fix1
      l-npr @ 0> if OP-TAB code, then
      OP-PRINT code,
      1 l-npr +!
      1 l-pos +!
      l-expr0
    else
      l-fixall
      \ a group is printed whole, and the count of the values that came
      \ before it says whether the group needs a tab of its own
      l-just @ 3 = if
        l-npr @ OP-PRINTA code2,
      else
        l-npr @ 0> if OP-TAB code, then
        OP-PRINT code,
      then
      p-rp 1 -20 l-op!             \ -23 at the end, -20 for anything else
      OP-EOL code,
      exit
    then
  again ;

\ A semicolon separates the statements of a line.  It is skipped before
\ every statement, so an empty statement is not an error.
: l-skip-semi ( -- )
  begin
    p-semi 1 l-op? 0= if exit then
    1 l-pos +!
  again ;

\ The loops that are open, and the jumps of the breaks inside them.  A
\ loop remembers where the list of its breaks starts, so the breaks of the
\ loop are patched when it ends.  A break outside a loop is -43.
: l-loop-open ( -- )
  l-nlpb @ 32 > if -37 throw then
  l-nbrk @ l-nlpb @ l-lbase + !
  1 l-nlpb +! ;
: l-loop-close ( -- )
  l-nlpb @ 0= if exit then
  l-nbrk @
  l-nlpb @ 1- l-lbase + @
  ?do l-brk i + @ l-patch loop
  l-nlpb @ 1- l-lbase + @ l-nbrk !
  l-nlpb @ 1- l-nlpb ! ;
: l-break-stmt ( -- )
  l-nlpb @ 0= if -43 throw then
  l-nbrk @ 64 > if -37 throw then
  1 l-pos +!
  OP-JMP code,
  l-jslot l-brk l-nbrk @ + !
  1 l-nbrk +! ;

: l-block0 ( -- )
  begin
    l-skip-semi
    l-pos @ l-ntok @ < 0= if exit then
    k-end 3 l-cur= if exit then
    k-else 4 l-cur= if exit then
    k-elseif 6 l-cur= if exit then
    k-until 5 l-cur= if exit then
    l-stmt-xt @ execute
  again ;
\ A block opens a scope: the locals that are declared in it die with it.
: l-block ( -- ) l-scope-open l-block0 l-scope-close ;

\ --- the functions ---
\ The parameters of a function are the first locals of its frame, so
\ they are declared before the body is compiled.  The list may end with
\ the varargs: the arguments beyond the parameters.
: l-params ( -- )
  p-lp 1 -38 l-op!
  0 l-nparams !
  0 l-nvarf !
  p-rp 1 l-cur-op? if 1 l-pos +! exit then
  begin
    p-dots 3 l-cur-op? if          \ the varargs end the list
      1 l-pos +!
      1 l-nvarf !
      p-rp 1 -39 l-op!
      exit
    then
    l-eof? if -23 throw then
    l-kind@ 2 <> if -13 throw then
    l-pos @ l-tstart l-pos @ l-tlen l-declare drop
    1 l-nparams +!
    1 l-pos +!
    p-comma 1 l-op? if
      1 l-pos +!
      p-rp 1 l-cur-op? if -39 throw then
    else
      p-rp 1 -39 l-op!
      exit
    then
  again ;

\ The opcodes whose operand is a place in the bytecode.
: l-jump? ( op -- f )
  dup OP-JMP = if drop true exit then
  dup OP-JZ = if drop true exit then
  dup OP-JFALSY = if drop true exit then
  dup OP-FORCHK = if drop true exit then
  dup OP-FORSTEP = if drop true exit then
  OP-JTRUTHY = ;

\ The operands that follow the target of a jump and that are not
\ rebased: the slot of a numeric for, and the first slot and the count
\ of a generic for.
: l-extra-ops ( op -- n )
  dup OP-FORCHK = if drop 1 exit then
  OP-FORSTEP = if 3 else 0 then ;

\ Copy the body of a function into a code block in the heap.  The block
\ holds the number of the locals, the number of the parameters, the
\ number of the cells of the code and the code itself.  The jump targets
\ of the body are places in the line buffer, so they are rebased when
\ they are copied.
: l-code-copy ( -- )
  l-cp @ l-bstart @ - l-gcn !
  3 l-gcn @ + HT-CODE halloc l-bblock !
  l-nlocals @ l-bblock @ hset
  l-nparams @ l-bblock @ 1+ hset
  l-gcn @ l-bblock @ 2 + hset
  l-bstart @ l-bcp !
  l-bblock @ 3 + l-gcb !
  begin l-bcp @ l-cp @ < while
    l-code @ l-bcp @ + hget l-bcop !
    l-bcop @ l-gcb @ hset
    1 l-bcp +! 1 l-gcb +!
    l-bcop @ l-jump? if
      l-code @ l-bcp @ + hget l-bstart @ - l-gcb @ hset
      1 l-bcp +! 1 l-gcb +!
      l-bcop @ l-extra-ops l-mov !
      l-mov @ 0 ?do
        l-code @ l-bcp @ + hget l-gcb @ hset
        1 l-bcp +! 1 l-gcb +!
      loop
    else
      l-bcop @ l-opsz + c@ l-mov !
      l-mov @ 0 > if
        l-mov @ 0 ?do
          l-code @ l-bcp @ + hget l-gcb @ hset
          1 l-bcp +! 1 l-gcb +!
        loop
      then
    then
  repeat ;

\ The body of a function.  It is compiled into the tail of the line
\ buffer and copied into a code block; the line buffer is then as it
\ was, so the code of the function costs the line no room of its own.
\ The state of the compiler is saved around the body: the body may be
\ compiled in the middle of a list of values of the outer function, and
\ it has a state of its own.  The state goes on the data stack: the
\ return stack holds the return address of the definition, and the body
\ may leave a definition with an exit.
: l-func-body ( -- )
  l-just @ l-callpos @ l-varpos @ l-nfix @
  l-gexp @ l-ntgt @ l-ndesc @ l-nvarf @ l-nparams @
  l-bstart @ l-nup @ l-ups 0 + @ l-ups 1 + @ l-ups 2 + @ l-ups 3 + @
  l-cp @ l-bstart !
  l-ctx-push
  l-lnn @ l-fnbase !
  0 l-nlocals ! 0 l-lscn ! 0 l-nbrk ! 0 l-nlpb !
  0 l-nup !
  1 l-nfn +!
  l-params
  l-scope-open
  l-block0
  l-scope-close
  0 OP-RET code2,           \ a function without a return gives nil
  l-code-copy
  l-ctx-pop
  l-bstart @ l-cp !         \ the code of the enclosing body continues there
  l-nup @ l-rnup !
  l-ups 0 + @ l-rups 0 + !
  l-ups 1 + @ l-rups 1 + !
  l-ups 2 + @ l-rups 2 + !
  l-ups 3 + @ l-rups 3 + !
  l-ups 3 + ! l-ups 2 + ! l-ups 1 + ! l-ups 0 + ! l-nup ! l-bstart !
  l-nparams ! l-nvarf ! l-ndesc ! l-ntgt ! l-gexp !
  l-nfix ! l-varpos ! l-callpos ! l-just !
  k-end 3 -40 l-want ;

\ The value of a function body: FUNC for a function that captures nothing,
\ CLOSURE for the one that reads the enclosing locals.
: l-emit-func ( -- )
  l-rnup @ 0= if
    0 l-bblock @ OP-FUNC code3,
  else
    OP-CLOSURE code,
    l-bblock @ code,
    l-rnup @ code,
    l-rups 0 + @ code,
    l-rups 1 + @ code,
    l-rups 2 + @ code,
    l-rups 3 + @ code,
  then ;

\ The anonymous function: a value that holds the code block.
: l-func-value ( -- )
  1 l-pos +!
  l-func-body
  l-emit-func
  0 l-just ! ;

' l-func-value l-func-xt !

\ The function statement: function name(params) body end.  The name is
\ a global, as in Lua.  The body is compiled before the function is
\ stored, and the body may assign to a name of its own, so the name of
\ the function is kept aside and resolved at the end.
: l-func-stmt ( -- )
  1 l-pos +!
  l-eof? if -23 throw then
  l-kind@ 2 <> if -13 throw then
  l-pos @ l-tstart l-pos @ l-tlen l-reserved? if -54 throw then
  l-pos @ l-tstart l-pos @ l-tlen l-defsave
  1 l-pos +!
  l-func-body
  l-emit-func
  l-defa @ l-defn @ l-resolve l-alocal ! l-fslot !
  l-emit-store ;

\ The local function statement: local function name(params) body end.
\ The name is declared after the body: a nested function does not see
\ the locals of the function that holds it, so the name of the local
\ function is not visible in its own body either.
: l-local-func ( -- )
  1 l-pos +!                \ the name of the function
  l-eof? if -23 throw then
  l-kind@ 2 <> if -13 throw then
  l-pos @ l-tstart l-pos @ l-tlen l-defsave
  1 l-pos +!
  l-func-body
  l-emit-func
  l-defa @ l-defn @ l-declare l-fslot !
  l-fslot @ OP-LSET code2, ;

\ The local statement: local x or local x = expr.  The expression is
\ parsed before the name is declared, so `local x = x + 1` reads the
\ outer x.
\ A name of a generic `for`: the token index is returned, and the text is
\ still in the source, so it can be declared after the expression list.
: l-forname ( -- i )
  l-eof? if -23 throw then
  l-kind@ 2 <> if -13 throw then
  l-pos @ l-tstart l-pos @ l-tlen l-reserved? if -54 throw then
  l-pos @ 1 l-pos +! ;

: l-local-stmt ( -- )
  1 l-pos +!
  l-nfn @ 0 = if -44 throw then
  k-function 8 l-cur= if l-local-func exit then
  l-eof? if -23 throw then
  l-forname l-nn0 !
  0 l-nn1 !
  begin
    p-comma 1 l-op?
  while
    1 l-pos +!
    l-nn1 @ 8 > if -45 throw then
    l-forname l-nn1 @ l-fnames + !
    1 l-nn1 +!
  repeat
  p-set 1 l-op? if
    1 l-pos +!
    \ the descriptors first, with a placeholder slot that is patched once
    \ the names have their slots
    l-nn1 @ 1+ 0 ?do
      here-cp 2 + i l-fpos + !
      1 0 l-desc
    loop
    l-vlist
    l-gexp @ l-nfix @
    l-nn1 @ 1+ 3 * l-nn1 @ 1+ OP-ASSIGN code4,
    0 l-just !
    l-nn0 @ l-tstart l-nn0 @ l-tlen l-declare l-fslot !
    l-fslot @ 0 l-fpos + @ l-code @ + hset
    l-nn1 @ 0 ?do
      l-fnames i + @ l-tstart l-fnames i + @ l-tlen l-declare l-fslot !
      l-fslot @ i 1+ l-fpos + @ l-code @ + hset
    loop
  else
    l-nn0 @ l-tstart l-nn0 @ l-tlen l-declare l-fslot !
    l-fslot @ 32 + OP-LSET code2,
    l-nn1 @ 0 ?do
      l-fnames i + @ l-tstart l-fnames i + @ l-tlen l-declare l-fslot !
      l-fslot @ 32 + OP-LSET code2,
    loop
  then ;

\ The return statement: return, return expr or return expr, expr.
: l-return-stmt ( -- )
  1 l-pos +!
  l-nfn @ 0 = if -42 throw then
  l-eof? if 0 OP-RET code2, exit then
  p-semi 1 l-op? if 0 OP-RET code2, exit then
  k-end 3 l-cur= if 0 OP-RET code2, exit then
  k-else 4 l-cur= if 0 OP-RET code2, exit then
  k-elseif 6 l-cur= if 0 OP-RET code2, exit then
  k-until 5 l-cur= if 0 OP-RET code2, exit then
  l-vlist
  l-gexp @ if
    l-nfix @ 1+ negate OP-RET code2,
  else
    l-nfix @ OP-RET code2,
  then ;

\ The numeric for loop: for name = e1, e2 [, e3] do ... end.  The control
\ variable is a local of the body, and the limit and the step are two
\ hidden locals right after it.  The bounds are evaluated once and the
\ loop is inclusive, as in Lua.
\ The loop keeps the three locals of the frame: the control variable that
\ the program sees, the limit and the step.  The control variable is the
\ counter of the loop: the body may change it, and the change counts for
\ the next iteration, as in the host prototype.
\ The generic `for`: for a, b in explist do ... end.  The expression list
\ gives the iterator, the state and the first control value; they live in
\ three hidden locals, which are declared before the visible names so that
\ the expression list is evaluated in the enclosing scope.  The loop
\ variables are locals of the body.  FORSTEP reads the results of the call
\ and ends the loop when the first one is nil.
: l-forin-stmt ( -- )
  0 l-nn1 !
  begin
    p-comma 1 l-op?
  while
    1 l-pos +!
    l-nn1 @ 8 > if -45 throw then
    l-forname l-nn1 @ l-fnames + !
    1 l-nn1 +!
  repeat
  k-in 2 -56 l-want
  l-scope-open
  l-nlocals @ l-fh !
  1 l-nlocals +! 1 l-nlocals +! 1 l-nlocals +!   \ iterator, state, control
  1 l-fh @ l-desc
  1 l-fh @ 1+ l-desc
  1 l-fh @ 2 + l-desc
  l-vlist
  l-gexp @ l-nfix @ 9 3 OP-ASSIGN code4,
  0 l-just !
  k-do 2 -16 l-want
  l-nn0 @ l-tstart l-nn0 @ l-tlen l-declare l-fs0 !
  l-nn1 @ 0 ?do
    l-fnames i + @ l-tstart l-fnames i + @ l-tlen l-declare drop
  loop
  l-nlocals @ 3 * 9 + 1024 > if -45 throw then
  here-cp
  l-fh @ OP-LGET code2,
  l-fh @ 1+ OP-LGET code2,
  l-fh @ 2 + OP-LGET code2,
  2 2 OP-CALL code3,
  OP-FORSTEP code,
  l-jslot
  l-fs0 @ code,
  l-nn1 @ 1+ code,
  l-fh @ 2 + code,
  >r
  l-loop-open
  l-block
  OP-JMP code,
  code,
  l-loop-close
  r> l-patch
  l-scope-close
  k-end 3 -17 l-want ;        \ -23 at the end, -17 for anything else

: l-for-stmt ( -- )
  1 l-pos +!
  l-forname l-nn0 !
  p-set 1 l-op? if
    l-nn0 @ l-tstart l-nn0 @ l-tlen l-fnasave
    1 l-pos +!
    l-expr0                    \ the first value
    l-fix1
    p-comma 1 l-op? if 1 l-pos +! else -39 throw then
    l-expr0                    \ the limit
    l-fix1
    p-comma 1 l-op? if
      1 l-pos +!
      l-expr0                \ the step
      l-fix1
    else
      1 0 OP-PUSH code, swap code, code,   \ the step is one
    then
    k-do 2 -16 l-want
    l-scope-open
    l-fna @ l-fnn @ l-declare l-fslot !    \ the control variable
    1 l-nlocals +! 1 l-nlocals +!        \ the limit and the step are hidden
    l-nlocals @ 3 * 9 + 1024 > if -45 throw then
    l-fslot @ 2 + OP-LSET code2,          \ the step
    l-fslot @ 1 + OP-LSET code2,          \ the limit
    l-fslot @ OP-LSET code2,              \ the control variable
    here-cp                    \ the top of the loop
    OP-FORCHK code,
    l-jslot                    \ the slot of the target of the check
    l-fslot @ code,            \ the slot of the control variable
    \ The slot of the control variable goes on the data stack: the body
    \ may open a loop of its own, and the increment of this loop is
    \ compiled after the body.  The stack of the compiler is balanced, so
    \ the three copies are still there when the body is done.
    l-fslot @ l-fslot @ l-fslot @
    l-loop-open
    l-block
    \ the increment: the control variable plus the step
    OP-LGET code2,
    2 + OP-LGET code2,
    OP-ADD code,
    OP-LSET code2,
    OP-JMP code,
    >r
    code,
    r> l-patch
    l-loop-close
    l-scope-close
    k-end 3 -17 l-want       \ -23 at the end, -17 for anything else
  else
    l-forin-stmt
  then ;

\ A call as a statement: the results are dropped.
: l-call-stmt ( -- )
  l-pos @ l-tstart l-pos @ l-tlen
  l-sn ! l-sa !
  l-sa @ l-callbuf l-sn @ cmove
  l-callbuf l-sa !
  l-sn @ 6 = if
    l-sa @ l-sn @ s-length 6 compare 0= if
      p-lp 1 l-next-op? if l-len-call exit then
    then
    l-sa @ l-sn @ s-select 6 compare 0= if
      p-lp 1 l-next-op? if
        l-sel-call
        l-just @ 3 = if OP-ONE code, then
        OP-POP1 code,
        exit
      then
    then
  then
  l-sn @ 5 = if
    l-sa @ l-sn @ s-pcall 5 compare 0= if
      1 l-pos +!
      l-call-args
      0 l-keep !
      l-keep @ l-narg @ 1- OP-PCALL code3,
      0 l-just !
      exit
    then
  then
  l-sa @ l-sn @ l-resolve l-alocal ! l-fslot !
  l-emit-load
  1 l-pos +!                    \ the name
  l-call-args
  0 l-keep !
  l-keep @ l-narg @ OP-CALL code3,
  0 l-just ! ;

\ One arm of an if chain: the condition, the `then`, the block, and then
\ either the next arm or the `else` block.  The false jump of an arm goes
\ to the next test, and the jump over the arm goes to the end of the
\ chain.
: l-if-part ( -- )
  l-expr0
  l-fix1
  l-jz
  k-then 4 -14 l-want              \ -23 at the end, -14 for anything else
  l-block
  k-elseif 6 l-cur= if
    1 l-pos +!
    l-jmp
    swap l-patch
    l-if-part
    l-patch
  else
    k-else 4 l-cur= if
      1 l-pos +!
      l-jmp
      swap l-patch
      l-block
      l-patch
    else l-patch then
  then ;

: l-if-stmt ( -- )
  1 l-pos +!
  l-if-part
  k-end 3 -15 l-want ;             \ -23 at the end, -15 for anything else

: l-while-stmt ( -- )
  1 l-pos +!
  here-cp
  l-expr0
  l-fix1
  l-jz
  k-do 2 -16 l-want                \ -23 at the end, -16 for anything else
  l-loop-open
  l-block
  OP-JMP code,
  >r
  code,
  r> l-patch
  l-loop-close
  k-end 3 -17 l-want ;             \ -23 at the end, -17 for anything else

\ repeat ... until: the body runs at least once, and the condition ends
\ the loop when it is true.  The condition sees the locals of the body,
\ so the scope of the body is closed after the condition is parsed.
: l-repeat-stmt ( -- )
  1 l-pos +!
  here-cp                \ the top of the loop, on the data stack: a
  l-loop-open            \ repeat inside a repeat keeps its own top
  l-scope-open
  l-block0
  k-until 5 -55 l-want             \ -23 at the end, -55 for anything else
  l-expr0
  l-fix1
  l-scope-close
  OP-JZ code,
  code,                \ the top of the loop is the target of the jump
  l-loop-close ;

: l-do-stmt ( -- )
  1 l-pos +!
  l-block
  k-end 3 -18 l-want ;             \ -23 at the end, -18 for anything else

: l-stmt0 ( -- )
  l-eof? if -23 throw then
  l-kind@ 2 <> if -13 throw then
  p-set 1 l-next-op? if            \ the target of an assignment is a name,
    l-pos @ l-tstart l-pos @ l-tlen l-reserved? if -54 throw then
  then
  k-if    2 l-cur= if l-if-stmt exit then
  k-while 5 l-cur= if l-while-stmt exit then
  k-do    2 l-cur= if l-do-stmt exit then
  k-repeat 6 l-cur= if l-repeat-stmt exit then
  k-for    3 l-cur= if l-for-stmt exit then
  k-break 5 l-cur= if l-break-stmt exit then
  k-print 5 l-cur= if l-print exit then
  k-function 8 l-cur= if l-func-stmt exit then
  k-local 5 l-cur= if l-local-stmt exit then
  k-return 6 l-cur= if l-return-stmt exit then
  l-call? if l-call-stmt exit then
  l-assign ;

\ Every statement ends with a collection point.  The stack is empty there,
\ so the collector can mark the roots without looking at it.
: l-stmt ( -- ) l-stmt0 OP-COLLECT code, ;

: l-program ( -- )
  begin l-skip-semi l-pos @ l-ntok @ < while l-stmt repeat
  OP-HALT code, ;

' l-stmt l-stmt-xt !

\ --- VM ---
\ The values of the VM live in the profile's own stack, not on the Forth
\ data stack.  The collector has to see the values that are alive (the
\ kernel has no sp@), and the frames of the calls need a home of their
\ own.  A value is three cells, (value1 value2 tag), with the tag on top.
: v-push ( v1 v2 tag -- )
  l-vsp @ 1021 > if -46 throw then
  >r >r
  l-vsp @ l-vstk + ! 1 l-vsp +!
  r> l-vsp @ l-vstk + ! 1 l-vsp +!
  r> l-vsp @ l-vstk + ! 1 l-vsp +! ;

: v-nil ( -- ) 0 0 0 v-push 1 l-nres ! ;
: v-pop ( -- v1 v2 tag )
  l-vsp @ 3 < if -46 throw then
  l-vsp @ 3 - l-vsp !
  l-vsp @ l-vstk + @
  l-vsp @ 1+ l-vstk + @
  l-vsp @ 2 + l-vstk + @ ;

: v-peek ( -- v1 v2 tag )
  l-vsp @ 3 < if -46 throw then
  l-vsp @ 3 - l-vstk + @
  l-vsp @ 2 - l-vstk + @
  l-vsp @ 1 - l-vstk + @ ;

: v-drop ( -- )
  l-vsp @ 3 < if -46 throw then
  l-vsp @ 3 - l-vsp ! ;

\ The cell of the code that is running.  The code of the top level is
\ in the line buffer and the code of a function is in the heap, so the
\ cell comes from one or the other.
: c-fetch ( off -- x )
  l-chheap? @ if l-cb @ swap + hget else l-cb @ + @ then ;

: vnum ( lo hi -- lo hi 1 ) 1 ;
: vbool ( f -- b 0 2 ) if -1 else 0 then 0 2 ;

\ Multiply two 32-bit pairs modulo 2^32.
: d* ( alo ahi blo bhi -- lo hi )
  m-bhi ! m-blo ! m-ahi ! m-alo !
  m-alo @ m-blo @ um*
  m-alo @ m-bhi @ um* drop +
  m-ahi @ m-blo @ um* drop + ;

: v-load ( slot -- )
  3 * l-varsblk @ + l-va !
  HEAP-SEG seg-base!
  l-va @ es@ l-va @ 1+ es@ l-va @ 2 + es@
  IO-SEG seg-base! ;
: v-store ( p1 p2 tag slot -- )
  3 * l-varsblk @ + l-va !
  HEAP-SEG seg-base!
  l-va @ 2 + es!
  l-va @ 1+ es!
  l-va @ es!
  IO-SEG seg-base! ;
\ Lua truthiness: only nil and false are falsy.
: v-falsy? ( v1 v2 tag -- f )
  dup 0 = if drop 2drop true exit then
  dup 2 = if drop drop 0= exit then
  drop 2drop false ;
: v-print ( v1 v2 tag -- )
  dup 5 = if drop f. exit then
  dup 1 = if drop 0 d.r exit then
  dup 3 = if drop h-print exit then
  dup 2 = if drop drop if t-true 4 type else t-false 5 type then exit then
  dup 4 = if drop 2drop t-ttab 7 type exit then
  dup 6 = if drop 2drop t-tfn 10 type exit then
  drop 2drop t-nil 3 type ;
\ A string literal is one cell in the bytecode: the address of the block in
\ the heap.  The length is the first cell of the block, and the bytes are
\ the cells after it.
: vpushs ( a -- a+1 len 3 ) dup hget swap 1+ swap 3 ;
\ The concatenation of two strings is a new block in the heap.  Both
\ operands have to be strings: the archived host prototype raised "cannot
\ concatenate these values" for anything else, and the native profile says
\ so with -36.
: v-concat ( -- )
  v-peek
  dup l-ct2 ! drop
  l-ct2 @ 3 <> if -36 throw then
  c-n2 ! c-a2 !
  v-drop
  v-peek
  dup l-ct1 ! drop
  l-ct1 @ 3 <> if -36 throw then
  c-n1 ! c-a1 !
  v-drop
  c-n1 @ c-n2 @ + c-tot !
  c-tot @ h-str l-sb !
  c-tot @ l-sb @ hset
  c-a1 @ l-sb @ 1+ c-n1 @ hmove
  c-a2 @ l-sb @ 1+ c-n1 @ + c-n2 @ hmove
  l-sb @ 1+ c-tot @ 3 v-push ;

\ --- tables ---
\ A key matches a slot when the tags are the same and the payloads are
\ equal: a number by its 32-bit value, a string by its bytes, a boolean
\ by its flag, and a table or a float by its payload, which gives
\ identity semantics for tables.
: t-cap@ ( table -- n ) hget ;
: t-cap! ( n table -- ) hset ;
: t-slots@ ( table -- n ) 1+ hget ;
: t-slots! ( n table -- ) 1+ hset ;
: t-count@ ( table -- n ) 2 + hget ;
: t-count! ( n table -- ) 2 + hset ;

: t-key? ( slot -- f )
  l-ts !
  l-ts @ 2 + hget l-kt @ <> if false exit then
  l-kt @ 1 = if
    l-ts @ hget l-ts @ 1+ hget l-k1 @ l-k2 @ d= exit
  then
  l-kt @ 3 = if
    l-ts @ hget l-ts @ 1+ hget l-k1 @ l-k2 @ h-compare 0= exit
  then
  l-kt @ 2 = if
    l-ts @ hget l-k1 @ = exit
  then
  l-ts @ hget l-k1 @ = ;

\ The slot with the key, or false.  Every slot is looked at, so a slot
\ that was freed by a delete does not hide the keys behind it.  The slot
\ is left in l-ts; only the flag comes back.
: t-find ( table -- f )
  l-tb !
  l-tb @ t-cap@ 0 ?do
    l-tb @ t-slots@ i 7 * + l-ts !
    l-ts @ 6 + hget if
      l-ts @ t-key? if unloop true exit then
    then
  loop
  false ;

\ The first free slot, or false.  The slot is left in l-ts.
: t-free ( table -- f )
  l-tb !
  l-tb @ t-cap@ 0 ?do
    l-tb @ t-slots@ i 7 * + l-ts !
    l-ts @ 6 + hget 0= if unloop true exit then
  loop
  false ;

\ A slot is seven cells: the key, the value and the occupied flag.
: t-setk ( slot -- )
  dup l-k1 @ swap hset
  dup 1+ l-k2 @ swap hset
  dup 2 + l-kt @ swap hset
  dup 6 + 1 swap hset
  drop ;

: t-setv ( slot -- )
  dup 3 + l-w1 @ swap hset
  dup 4 + l-w2 @ swap hset
  dup 5 + l-wt @ swap hset
  drop ;

\ Clear the occupied flag of every slot of the array in l-hs.  Only the
\ flag has to be cleared: a slot that is not occupied is never read, and
\ the key and the value of a slot are written when the slot is taken.
\ The heap hands out memory that was used before, so the flags of a
\ fresh slot array have to be reset.
: t-clear ( n -- )
  HEAP-SEG seg-base!
  0 ?do 0 l-hs @ i 7 * + 6 + es! loop
  IO-SEG seg-base! ;

\ The table grows: twice the capacity, the slots copied over, the old
\ array given back to the heap.
: t-grow ( table -- )
  l-tb !
  l-tb @ t-cap@ 2* l-hcap !
  l-hcap @ 8 < if 8 l-hcap ! then
  l-hcap @ 7 * HT-SLOTS halloc l-hs !
  l-hcap @ t-clear
  l-tb @ t-slots@ l-hs @ l-tb @ t-cap@ 7 * hmove
  l-tb @ t-slots@ hfree
  l-hcap @ l-tb @ t-cap!
  l-hs @ l-tb @ t-slots! ;

\ The border: the largest n such that the keys 1..n are all there.
: t-border ( table -- n )
  l-tz !
  0 l-k1 !
  begin
    1 l-k1 +!
    0 l-k2 ! 1 l-kt !
    l-tz @ t-find 0= until
  l-k1 @ 1- ;

\ --- the native functions ---
\ A native function is a function value whose code block is 0: the id of
\ the native is the second cell.  A native takes its arguments from the
\ value stack and leaves its results there, and the count of the results
\ is in l-nres; the call handler trims them the way the keep flag says.
\
\ next(t, k): the next key of the table and its value, in the order of the
\ slots.  A nil key starts at the first slot, and a key that is not in the
\ table is -50.
: n-next ( -- )
  v-pop l-kt ! l-k2 ! l-k1 !
  v-pop l-tt ! l-tz ! l-tb !
  l-tt @ 4 <> if -49 throw then
  l-kt @ 0= if
    0 l-gci !
  else
    l-tb @ t-find 0= if -50 throw then
    l-ts @ l-tb @ t-slots@ - 7 / 1+ l-gci !
  then
  begin
    l-gci @ l-tb @ t-cap@ u<
  while
    l-tb @ t-slots@ l-gci @ 7 * + l-ts !
    l-ts @ 6 + hget if
      l-ts @ hget l-ts @ 1+ hget l-ts @ 2 + hget v-push
      l-ts @ 3 + hget l-ts @ 4 + hget l-ts @ 5 + hget v-push
      2 l-nres !
      exit
    then
    1 l-gci +!
  repeat
  0 0 0 v-push
  1 l-nres ! ;

\ nexti(t, i): the value at i+1 and i+1, or nil.  It is the iterator that
\ ipairs uses, and it stops at the first hole.
: n-nexti ( -- )
  v-pop l-ni3 ! l-ni2 ! l-ni1 !
  v-pop l-tt ! l-tz ! l-tb !
  l-tt @ 4 <> if -49 throw then
  l-ni3 @ 1 <> if -26 throw then
  l-ni2 @ 0<> if -26 throw then
  l-ni1 @ 1+ l-ni1 !
  l-ni1 @ l-k1 ! 0 l-k2 ! 1 l-kt !
  l-tb @ t-find if
    l-ni1 @ 0 1 v-push
    l-ts @ 3 + hget l-ts @ 4 + hget l-ts @ 5 + hget v-push
    2 l-nres !
  else
    0 0 0 v-push
    1 l-nres !
  then ;

\ pairs(t): the iterator, the table and nil.
: n-pairs ( -- )
  v-pop l-tt ! l-tz ! l-tb !
  l-tt @ 4 <> if -49 throw then
  0 1 6 v-push
  l-tb @ l-tz @ l-tt @ v-push
  0 0 0 v-push
  3 l-nres ! ;

\ ipairs(t): the array iterator, the table and zero.
: n-ipairs ( -- )
  v-pop l-tt ! l-tz ! l-tb !
  l-tt @ 4 <> if -49 throw then
  0 4 6 v-push
  l-tb @ l-tz @ l-tt @ v-push
  0 0 1 v-push
  3 l-nres ! ;

\ --- the collector ---
\ The collector is the archived host prototype's mark and sweep with one
\ change: the roots are known exactly.  At a statement boundary the value
\ stack is empty, so the roots are the globals of the session and the
\ string literals of the line that is running.  A value says what it points
\ at: a string points at its bytes, a table at its payload.
\
\ The mark is precise: a block is marked when a value points at it, and a
\ table is scanned when it is marked.  The sweep walks the heap by
\ address, gives the blocks that were not marked back to the free list and
\ clears the marks of the ones that stay.
\
\ The collector runs between the statements of a line, so a value that is
\ still on the value stack is never lost: the stack is empty there.

\ Mark a value: a string points at its bytes, a table at its payload,
\ a function at the code block that holds its body.
: gc-mark-value ( v1 v2 tag -- )
  dup 3 = if drop drop 5 - l-gmb @ execute exit then
  dup 4 = if drop drop 4 - l-gmb @ execute exit then
  dup 6 = if
    drop                        \ the code block and its environment
    over 0<> if
      over 4 - l-gmb @ execute
      dup 0<> if 4 - l-gmb @ execute then
    then
    drop drop
    exit
  then
  drop drop drop ;

\ Mark a table: its slot array is a block of its own, and every slot that
\ is taken holds a key and a value that may point at a block.  A slot may
\ hold a table, and marking that table marks its slots in turn: the state
\ of the table that is marked is therefore kept on the return stack while
\ the slots are walked.
: gc-mark-table ( header -- )
  dup 4 + l-gct !           \ the payload of the table
  l-gct @ 1+ hget l-gcs !  \ the slot array
  l-gcs @ 4 - l-gmb @ execute
  l-gct @ hget l-gcc !     \ the capacity
  0 l-gci2 !
  begin l-gci2 @ l-gcc @ < while
    l-gcs @ l-gci2 @ 7 * + l-gslot !
    l-gslot @ 6 + hget if
      l-gct @ >r l-gcs @ >r l-gcc @ >r l-gci2 @ >r l-gslot @ >r
      r@ hget r@ 1+ hget r@ 2 + hget gc-mark-value
      r@ 3 + hget r@ 4 + hget r@ 5 + hget gc-mark-value
      r> l-gslot ! r> l-gci2 ! r> l-gcc ! r> l-gcs ! r> l-gct !
    then
    1 l-gci2 +!
  repeat
  drop ;

\ Mark a code block: the string literals of the body are the operands
\ of the PUSHS instructions, and the code blocks of the functions that
\ the body defines are the operands of the FUNC instructions.  The
\ cursor l-bcp is the place in the payload of the block, so the code
\ runs from the third cell to the third cell plus its length.
: gc-mark-code-block ( header -- )
  4 + l-gcb !
  l-gcb @ 2 + hget l-gcn !
  3 l-bcp !
  begin l-bcp @ 3 l-gcn @ + < while
    l-gcb @ l-bcp @ + hget l-bcop !
    l-bcop @ OP-PUSHS = if
      l-gcb @ l-bcp @ 1+ + hget 4 - l-gmb @ execute
    then
    l-bcop @ OP-FUNC = l-bcop @ OP-CLOSURE = or if
      l-gcb @ l-bcp @ 1+ + hget 4 - l-gmb @ execute
    then
    l-bcp @ 1+ l-bcop @ l-opsz + c@ + l-bcp !
  repeat ;

\ Mark a block.  A block that is marked already is left alone: that is what
\ keeps a table that holds itself from running in circles.  A header that
\ is not inside the heap is not a block: the mark phase does not follow
\ it.
: gc-mark-env ( header -- )
  dup 4 + l-gct !
  h-size@ 3 / l-gcc !
  0 l-gci2 !
  begin l-gci2 @ l-gcc @ < while
    l-gct @ l-gci2 @ 3 * + l-gslot !
    l-gslot @ hget l-gslot @ 1+ hget l-gslot @ 2 + hget gc-mark-value
    1 l-gci2 +!
  repeat ;

: gc-mark-block ( header -- )
  dup l-hp @ u< 0= if drop exit then
  dup h-mark@ if drop exit then
  1 over h-mark!
  dup h-type@ HT-TABLE = if gc-mark-table else
    dup h-type@ HT-CODE = if gc-mark-code-block else
      dup h-type@ HT-ENV = if gc-mark-env else drop then
    then
  then ;

' gc-mark-block l-gmb !

\ The globals of the session are the roots.
: gc-mark-globals ( -- )
  l-varsblk @ 0<> if l-varsblk @ 4 - l-gmb @ execute then ;

\ The string literals of the line are the other roots.  They live in the
\ bytecode as the operand of OP-PUSHS, so the bytecode is walked with the
\ table of the opcode sizes.  A function that the line defines is a root
\ too: its code block is the operand of the FUNC instruction.
: gc-mark-code ( -- )
  0 l-gcp !
  begin l-gcp @ l-cp @ < while
    l-code @ l-gcp @ + hget l-gop !
    l-gop @ OP-PUSHS = if
      l-code @ l-gcp @ 1+ + hget 4 - l-gmb @ execute
    then
    l-gop @ OP-FUNC = l-gop @ OP-CLOSURE = or if
      l-code @ l-gcp @ 1+ + hget 4 - l-gmb @ execute
    then
    l-gcp @ 1+ l-gop @ l-opsz + c@ + l-gcp !
  repeat ;

\ The value stack is a root as well: every frame holds the code block of
\ the function that runs and its locals, and the operands between the
\ frames are values.  The frames are chained by the base of the caller
\ in the third cell of the header.
: gc-mark-range ( -- )      \ the values from l-gc to l-gco
  begin
    l-gc @ l-gco @ < 0= if exit then
    l-gc @ l-vstk + @ l-gv1 !
    l-gc @ 1+ l-vstk + @ l-gv2 !
    l-gc @ 2 + l-vstk + @ l-ctag !
    l-gv1 @ l-gv2 @ l-ctag @ gc-mark-value
    l-gc @ 3 + l-gc !
  again ;

: gc-mark-stack ( -- )
  l-vsp @ l-gfp !
  l-fp @ l-gfb !
  begin
    l-gfb @ 0< if exit then
    \ the code block of the frame: the code of the top level is in the
    \ line buffer and not in the heap, and the collector walks that code
    \ with gc-mark-code, so the block is not marked here
    l-gfb @ 2 + l-vstk + @ 8 and 0= if
      l-gfb @ 1+ l-vstk + @ 7 - l-gmb @ execute
    then
    \ the locals of the frame
    l-gfb @ 4 + l-vstk + @ l-gnl !
    l-gnl @ 0 ?do
      l-gfb @ 6 + i 3 * + l-vstk + @ l-gv1 !
      l-gfb @ 7 + i 3 * + l-vstk + @ l-gv2 !
      l-gfb @ 8 + i 3 * + l-vstk + @ l-ctag !
      l-gv1 @ l-gv2 @ l-ctag @ gc-mark-value
    loop
    \ the closure block of the frame is a block of its own
    l-gfb @ 6 + 3 l-gfb @ 4 + l-vstk + @ * + l-vstk + @ dup if
      4 - l-gmb @ execute
    else drop then
    \ the varargs of the frame are values as well
    l-gfb @ 5 + l-vstk + @ l-gnl !
    l-gnl @ 0 ?do
      l-gfb @ 9 + 3 l-gfb @ 4 + l-vstk + @ * + i 3 * + l-vstk + @ l-gv1 !
      l-gfb @ 10 + 3 l-gfb @ 4 + l-vstk + @ * + i 3 * + l-vstk + @ l-gv2 !
      l-gfb @ 11 + 3 l-gfb @ 4 + l-vstk + @ * + i 3 * + l-vstk + @ l-ctag !
      l-gv1 @ l-gv2 @ l-ctag @ gc-mark-value
    loop
    \ the operands of the frame are the values above its locals and
    \ below the frame that it called, so the frame above has to be
    \ known before the range can be marked
    l-gfb @ 9 + 3 l-gfb @ 4 + l-vstk + @ * + 3 l-gnl @ * + l-gc !
    l-gfp @ l-gco !
    gc-mark-range
    \ the caller of the frame is the next one of the walk
    l-gfb @ 3 + l-vstk + @ l-gco !
    l-gfb @ l-gfp !
    l-gco @ l-gfb !
  again
  \ the operands of the top level are below the outermost frame
  0 l-gc !
  l-gfp @ l-gco !
  gc-mark-range ;

\ Put the block in l-gcf on the free list that the sweep builds.  The list is
\ built in address order: l-gpn is its head and l-gpf its tail, so a block
\ that follows the tail can be merged into it.  Two blocks that follow each
\ other are merged into one: the room of a heap that is used again has to
\ stay in one piece, or the strings that grow in a loop never fit again.
: gc-free ( -- )
  l-gpf @ NIL-BLOCK = if
    NIL-BLOCK l-gcf @ h-free-next!
    l-gcf @ l-gpn !
    l-gcf @ l-gpf !
  else
    l-gpf @ l-gpf @ h-size@ 4 + + l-gcf @ = if
      l-gpf @ h-size@ l-gcf @ h-size@ 4 + + l-gpf @ h-size!
    else
      NIL-BLOCK l-gcf @ h-free-next!
      l-gcf @ l-gpf @ h-free-next!
      l-gcf @ l-gpf !
    then
  then
  0 l-gcf @ h-mark!
  0 l-gcf @ h-type! ;

\ The sweep: the blocks that were not marked go back to the free list, the
\ others lose their mark.  The heap is walked by address: the blocks tile
\ the room from 0 to the bump pointer, so the next block is at the end of
\ this one.
: gc-sweep ( -- )
  0 l-gcp !
  NIL-BLOCK l-gpf !
  NIL-BLOCK l-gpn !
  begin
    l-gcp @ l-hp @ u< 0= if l-gpn @ l-hf ! exit then
    l-gcp @ h-type@ 0= if
      l-gcp @ l-gcf ! gc-free
    else
      l-gcp @ h-mark@ if
        0 l-gcp @ h-mark!
      else
        l-hused @ l-gcp @ h-size@ 4 + - l-hused !
        l-gcp @ l-gcf ! gc-free
      then
    then
    l-gcp @ l-gcp @ h-size@ 4 + + l-gcp !
  again ;

\ One collection: mark the roots, then sweep.
: gc-collect ( -- )
  gc-mark-globals
  l-symblk @ 0<> if l-symblk @ 4 - l-gmb @ execute then
  l-libblk @ 0<> if l-libblk @ 4 - l-gmb @ execute then
  0 l-gci !
  begin l-gci @ 10 < while
    l-tnames l-gci @ 2* + @
    l-tnames l-gci @ 2* + 1+ @
    3 gc-mark-value
    1 l-gci +!
  repeat
  l-src @ 0<> if l-src @ 4 - l-gmb @ execute then
  l-code @ 0<> if l-code @ 4 - l-gmb @ execute then
  gc-mark-stack
  gc-mark-code
  l-pg @ 0<> if l-pg @ 4 - l-gmb @ execute then
  gc-sweep
  l-hused @ l-gcfloor ! ;

\ The collection runs when the heap is three quarters full.  The second
\ test keeps a heap that is full of live data from being swept again and
\ again: after a collection the heap has to grow by a quarter before the
\ next one.  The cells in use are compared unsigned: a heap of more than
\ 32 K cells has a negative number in a signed cell.  The two numbers are
\ variables, so that the tests can make the collector run at a chosen
\ moment: a program that needs a collection in the middle of a function
\ cannot fill three quarters of the segment on its own.
: gc-maybe ( -- )
  l-hused @ l-gcthresh @ u< if exit then
  l-hused @ l-gcfloor @ - l-gcgrow @ u< if exit then
  gc-collect ;

\ --- floats ---
\ A float is a pair of cells, the low half of the IEEE single first.  The
\ operands of a binary operator are A (m-alo m-ahi, tag l-plo) and B
\ (m-blo m-bhi, tag l-phi); an int is converted with v-i2f.
: v-i2f ( lo hi -- flo fhi )
  c-a1 !
  dup 32768 and c-n2 !
  c-n2 @ -
  s>f
  c-n2 @ if 0x0000 0x4700 f+ then
  0x0000 0x4780
  c-a1 @ s>f
  f* f+ ;

\ The floor of a float: f>s truncates toward zero, so one is taken off.
: v-ffloor ( flo fhi -- t )
  2dup f>s >r
  2dup r@ s>f f<
  if 2drop r> 1- else 2drop r> then ;

: v-fa ( -- flo fhi )
  m-alo @ m-ahi @ l-plo @ 5 = if exit then v-i2f ;
: v-fb ( -- flo fhi )
  m-blo @ m-bhi @ l-phi @ 5 = if exit then v-i2f ;

\ The natural logarithm.  An integer is converted to a float, a float is
\ used as it is, and the result is a float.  The kernel's `flog` works on
\ the two-cell float that the VM already uses.
: n-log ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 = if
    l-gv1 @ l-gv2 @ v-i2f
  else
    l-ctag @ 5 <> if -26 throw then
    l-gv1 @ l-gv2 @
  then
  flog 5 v-push
  1 l-nres ! ;

\ An index of substr: a 32-bit integer as a signed 16-bit cell.  A normal
\ negative index (-1 is the last byte) fits; a value outside the range is
\ clamped to the nearer end.
: n-int16 ( -- n )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-gv2 @ 0= if l-gv1 @ exit then
  l-gv2 @ -1 = if
    l-gv1 @ 32768 u< if -32768 else l-gv1 @ 65536 - then exit
  then
  l-gv2 @ 0< if -32768 else 65535 then ;

\ substr(s, i [, j]): the bytes from i through j, 1-based, with negative
\ indices counting from the end.  The range is clamped, and an empty range
\ gives an empty string.  A missing j is the end of the string.  The
\ result is a new heap block, so it survives the source string.
: n-substr ( -- )
  l-narg @ 0< if -26 throw then
  l-narg @ 2 < if -26 throw then
  l-narg @ 3 > if -26 throw then
  l-narg @ 3 = if n-int16 l-mvn ! then
  n-int16 l-mov !
  v-pop l-wt ! l-w2 ! l-w1 !
  l-wt @ 3 <> if -26 throw then
  l-w2 @ l-fv 6 + !
  l-narg @ 3 <> if l-w2 @ l-mvn ! then
  l-mov @ 0< if
    l-w2 @ l-mov @ + 1+ l-mov !
  then
  l-mov @ 1 < if 1 l-mov ! then
  l-mvn @ 0< if
    l-w2 @ l-mvn @ + 1+ l-mvn !
  then
  l-mvn @ l-w2 @ > if l-w2 @ l-mvn ! then
  l-mvn @ l-mov @ - 1+ l-fv 7 + !
  l-fv 7 + @ 0< if 0 l-fv 7 + ! then
  l-fv 7 + @ h-str l-fv 8 + !
  l-fv 7 + @ l-fv 8 + @ hset
  l-w1 @ l-mov @ + 1- l-fv 8 + @ 1+ l-fv 7 + @ hmove
  l-fv 8 + @ 1+ l-fv 7 + @ 3 v-push
  1 l-nres ! ;

\ Copy bytes from the heap into the dictionary.  `forth` needs the name as
\ a counted string that `find` can read.
: h-copy-out ( src dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + es@ l-hdst @ i + c!
  loop
  IO-SEG seg-base! ;

\ A far address is segment:offset.  These two helpers do the ES switch and
\ always put ES back on the console segment.
: far@ ( seg off -- x )
  swap seg-base! es@ IO-SEG seg-base! ;
: far! ( x seg off -- )
  >r seg-base! r> es! IO-SEG seg-base! ;

\ far(seg, off): pack a segment and an offset into a 32-bit integer.
: n-far ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-gv2 @ 0<> if -58 throw then
  l-gv1 @ l-w2 !
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-gv2 @ 0<> if -58 throw then
  l-w2 @ l-gv1 @ 1 v-push
  1 l-nres ! ;

\ peek(a): the 16-bit cell at a far address.
: n-peek ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-gv2 @ l-gv1 @ far@ 0 1 v-push
  1 l-nres ! ;

\ poke(a, v): write the low 16 bits of v at a far address.
: n-poke ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-gv1 @ l-w1 !
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 <> if -26 throw then
  l-w1 @ l-gv2 @ l-gv1 @ far!
  0 l-nres ! ;

\ ptr(x): the far address of a string's bytes, a table's payload or a
\ function's code block, in the heap segment.
: n-ptr ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 3 = l-ctag @ 4 = or l-ctag @ 6 = or 0= if -26 throw then
  l-gv1 @ 0= if -26 throw then
  l-gv1 @ HEAP-SEG 1 v-push
  1 l-nres ! ;

\ forth("name", args...): find the word, push the 16-bit arguments, run it
\ under catch, and return every cell it left as a group.  A throw is -60
\ and its code is available from flasterr().
: n-forth ( -- )
  l-narg @ 0< if -26 throw then
  l-narg @ 1 < if -26 throw then
  l-fb @ 3 + l-vstk + @ l-w1 !
  l-fb @ 4 + l-vstk + @ l-w2 !
  l-fb @ 5 + l-vstk + @ l-wt !
  l-wt @ 3 <> if -26 throw then
  l-w2 @ 0= if -41 throw then
  l-w2 @ 15 > if -41 throw then
  \ `find` in this kernel leaves one cell, not the xt and a flag.  The
  \ tick parses the name from a line, so evaluate "' name" and take the xt.
  39 l-lbuf c!
  32 l-lbuf 1+ c!
  l-w1 @ l-lbuf 2 + l-w2 @ h-copy-out
  depth l-fd !
  l-lbuf l-w2 @ 2 + evaluate
  depth l-fd @ - 1 <> if
    depth l-fd @ - dup 0> if 0 ?do drop loop else drop then
    -41 throw
  then
  l-w1 !
  depth l-fd !
  l-narg @ 1- l-fn !
  l-fn @ 0 ?do
    l-fb @ 6 + i 3 * + l-vstk + @ l-gv1 !
    l-fb @ 7 + i 3 * + l-vstk + @ l-gv2 !
    l-fb @ 8 + i 3 * + l-vstk + @ l-ctag !
    l-ctag @ 1 <> if -26 throw then
    l-gv2 @ 0<> if l-gv2 @ -1 <> if -26 throw then then
    l-gv1 @
  loop
  l-w1 @ catch
  dup 0= if
    drop
    depth l-fd @ - l-fn !
    l-fb @ l-vsp !
    l-fn @ 0 ?do
      l-fn @ 1- i - pick
      0 1 v-push
    loop
    l-fn @ 0 ?do drop loop
    l-fn @ l-nres !
    0 l-ferr !
  else
    l-ferr !
    depth l-fd @ - dup 0> if 0 ?do drop loop else drop then
    l-fb @ l-vsp !
    -60 throw
  then ;

: n-flasterr ( -- )
  l-ferr @ dup 32768 and if -1 else 0 then 1 v-push
  1 l-nres ! ;

: n-type ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ dup 7 u< if l-typec + c@ else drop -26 throw then
  dup 2* l-tnames + @ swap 2* 1+ l-tnames + @ 3 v-push
  1 l-nres ! ;

: n-tostring ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 3 = if
    l-gv1 @ l-gv2 @ 3 v-push 1 l-nres ! exit then
  l-ctag @ 1 = if
    <# l-gv1 @ l-gv2 @ dabs #s
    l-gv2 @ 0< if 45 hold then
    #> t-name 3 v-push 1 l-nres ! exit then
  l-ctag @ 0 = if 0 else
    l-ctag @ 2 = if l-gv1 @ 0= if 9 else 8 then else
      l-ctag @ 4 = if 6 else
        l-ctag @ 6 = if 7 else -26 throw then then then then
  dup 2* l-tnames + @ swap 2* 1+ l-tnames + @ 3 v-push
  1 l-nres ! ;

: n-tonumber ( -- )
  depth l-fd !
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 = if l-gv1 @ l-gv2 @ 1 v-push 1 l-nres ! exit then
  l-ctag @ 5 = if l-gv1 @ l-gv2 @ 5 v-push 1 l-nres ! exit then
  l-ctag @ 3 <> if v-nil exit then
  l-gv2 @ 0= if v-nil exit then
  l-gv2 @ 120 > if v-nil exit then
  l-gv1 @ l-lbuf l-gv2 @ h-copy-out
  0 l-mov ! 0 l-mvn !
  l-lbuf c@ 45 = if 1 l-mov ! 1 l-mvn ! else
    l-lbuf c@ 43 = if 1 l-mvn ! then then
  l-gv2 @ l-mvn @ - 0= if v-nil exit then
  0 l-gci !
  begin l-gci @ l-gv2 @ l-mvn @ - < while
    l-lbuf l-mvn @ + l-gci @ + c@ l-digit? 0= if v-nil exit then
    1 l-gci +!
  repeat
  l-lbuf l-mvn @ + l-gv2 @ l-mvn @ - ['] l-num catch
  ?dup if
    drop
    begin depth l-fd @ > while drop repeat
    v-nil exit
  then
  l-gv2 ! l-gv1 !
  l-mov @ if l-gv1 @ l-gv2 @ dnegate l-gv2 ! l-gv1 ! then
  l-gv1 @ l-gv2 @ 1 v-push 1 l-nres ! ;

: n-error ( -- )
  v-pop
  l-pn @ 0= if v-print cr else 2drop drop then
  -61 throw ;

: n-assert ( -- )
  l-narg @ 2 = if
    v-pop l-wt ! l-w2 ! l-w1 !
  else
    0 l-wt ! 0 l-w2 ! 0 l-w1 !
  then
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-gv1 @ l-gv2 @ l-ctag @ v-falsy? if
    l-pn @ 0= if
      l-narg @ 2 = if l-w1 @ l-w2 @ l-wt @ v-print else s-afail 16 type then
      cr
    then
    -61 throw
  then
  0 l-nres ! ;

: n-floor ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 1 = if l-gv1 @ l-gv2 @ 1 v-push 1 l-nres ! exit then
  l-ctag @ 5 <> if -26 throw then
  l-gv1 @ l-gv2 @ v-ffloor
  dup 0< if -1 else 0 then 1 v-push 1 l-nres ! ;

\ The float predicate: true for tag 5 and false for everything else.  The
\ prelude uses it to send a float to its formatter and the other values to
\ the native `tostring`.
: n-isfloat ( -- )
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 5 = if -1 else 0 then 0 2 v-push
  1 l-nres ! ;

\ byte(s [, i]): one byte of a string, or nil when the index is outside.
: n-byte ( -- )
  l-narg @ 1 < if -26 throw then
  l-narg @ 2 > if -26 throw then
  l-narg @ 2 = if
    v-pop l-ctag ! l-gv2 ! l-gv1 !
    l-ctag @ 1 <> if -26 throw then
    l-gv1 @ l-mov !
  else 1 l-mov ! then
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ 3 <> if -26 throw then
  l-mov @ 0< if l-gv2 @ l-mov @ + 1+ l-mov ! then
  l-mov @ 0< l-mov @ l-gv2 @ > or if v-nil exit then
  l-gv1 @ l-mov @ 1- + hget 0 1 v-push
  1 l-nres ! ;

\ char(n, ...): a string of the bytes given.
: n-char ( -- )
  l-narg @ 0< if -26 throw then
  l-narg @ h-str l-sb !
  l-narg @ 0 ?do
    v-pop l-ctag ! l-gv2 ! l-gv1 !
    l-ctag @ 1 <> if -26 throw then
    l-gv1 @ 0< l-gv1 @ 255 > or if -26 throw then
    l-gv1 @ l-sb @ 1+ l-narg @ 1- i - + hset
  loop
  l-narg @ l-sb @ hset
  l-sb @ 1+ l-narg @ 3 v-push
  1 l-nres ! ;


\ Take the two operands off the value stack and check that both are numbers.
\ The first operand is the deeper one: the compiler emits the left operand
\ first, so it lies below the right one.
: v-take-any ( -- )
  l-vsp @ 6 < if -46 throw then
  l-vsp @ 6 - l-vstk + @ m-alo !
  l-vsp @ 5 - l-vstk + @ m-ahi !
  l-vsp @ 4 - l-vstk + @ l-plo !
  l-vsp @ 3 - l-vstk + @ m-blo !
  l-vsp @ 2 - l-vstk + @ m-bhi !
  l-vsp @ 1 - l-vstk + @ l-phi !
  l-vsp @ 6 - l-vsp ! ;
: v-take ( -- )
  v-take-any
  l-plo @ 1 = l-plo @ 5 = or l-phi @ 1 = l-phi @ 5 = or and 0= if -26 throw then ;

: v-fdiv ( -- flo fhi )
  m-blo @ 0= m-bhi @ 0= and if -24 throw then
  v-fa v-fb f/ ;

\ The quotient as a whole number: it has to fit in a signed cell.
: v-qt ( -- t )
  v-fdiv
  fdup 0x0000 0x4700 f< 0= if -25 throw then
  fdup 0x0000 0xC700 f< if -25 throw then
  v-ffloor ;

\ The arithmetic operators share a word: the opcode picks the kernel float
\ word or the 32-bit word.
create l-fops ' f+ , ' f- , ' f* ,
create l-iops ' d+ , ' d- , ' d* ,
: op-arith
  v-take
  l-pc @ c-fetch 3 - l-qlo !
  l-plo @ 5 = l-phi @ 5 = or l-qlo @ 3 = or l-qhi !
  l-qlo @ 3 = if v-fdiv else
    l-qhi @ if l-fops else l-iops then l-qlo @ + @ >r
    l-qhi @ if v-fa v-fb else m-alo @ m-ahi @ m-blo @ m-bhi @ then
    r> execute
  then
  l-qhi @ if 5 else 1 then
  v-push
  1 l-pc +! ;

\ The six comparisons share a word: the opcode picks the test and whether
\ to swap the operands.  Two strings are compared by their bytes: the
\ order is a signed number and zero is the other operand, so the same
\ test answers the question.  Two booleans are equal or they are not,
\ and only the equality is defined, as in Lua.
create l-fcmp ' f= , ' f< ,
create l-icmp ' d= , ' d< ,
: op-cmp
  v-take-any
  l-pc @ c-fetch l-qlo !
  l-plo @ 3 = l-phi @ 3 = and if
    m-alo @ m-ahi @ m-blo @ m-bhi @ h-order
    m-alo !
    m-alo @ 0< if -1 else 0 then m-ahi !
    0 m-blo ! 0 m-bhi !
    1 l-plo ! 1 l-phi !
  else
    l-plo @ 2 = l-phi @ 2 = and if
      l-qlo @ 8 > if -26 throw then
      m-alo @ 0< if -1 else 0 then m-ahi !
      m-blo @ 0< if -1 else 0 then m-bhi !
      1 l-plo ! 1 l-phi !
    else
      l-plo @ 6 = l-phi @ 6 = and if
        l-qlo @ 8 > if -26 throw then
        \ the identity of a function is its code block and its closure
        \ environment; the answer goes into the low word of the first
        \ operand, and the rest is cleared
        m-alo @ m-blo @ = m-ahi @ m-bhi @ = and if 0 else 1 then m-alo !
        0 m-ahi ! 0 m-blo ! 0 m-bhi !
        1 l-plo ! 1 l-phi !
      else
        l-plo @ 0 = l-phi @ 0 = or if
          l-qlo @ 7 = l-qlo @ 8 = or 0= if -26 throw then
          l-plo @ 0 = l-phi @ 0 = and if
            0 m-alo ! 0 m-ahi ! 0 m-blo ! 0 m-bhi !
          else
            1 m-alo ! 0 m-ahi ! 0 m-blo ! 0 m-bhi !
          then
          1 l-plo ! 1 l-phi !
        else
          l-plo @ 1 = l-plo @ 5 = or l-phi @ 1 = l-phi @ 5 = or and 0= if -26 throw then
        then
      then
    then
  then
  l-plo @ 5 = l-phi @ 5 = or l-qhi !
  l-qlo @ 8 > if 1 else 0 then c-tot !
  l-qhi @ if v-fa v-fb else m-alo @ m-ahi @ m-blo @ m-bhi @ then
  l-qlo @ 10 > if 2swap then
  l-qhi @ if l-fcmp else l-icmp then c-tot @ + @ execute
  dup l-qlo @ 1 and if 0= swap drop else drop then
  vbool v-push 1 l-pc +! ;

\ The power is a float in Lua.  An integer exponent up to 64 is a chain
\ of multiplications; anything else goes through exp and log.
: op-pow
  v-take
  l-phi @ 1 = m-bhi @ 0= and m-blo @ 65 u< and if
    0x0000 0x3F80
    m-blo @ 0 ?do
      v-fa f*
    loop
  else
    v-fa flog
    v-fb f*
    fexp
  then
  5 v-push 1 l-pc +! ;

: op-idiv
  v-take
  v-qt c-a2 !
  l-plo @ 1 = l-phi @ 1 = and if
    c-a2 @ s>d vnum
  else
    c-a2 @ s>f 5
  then
  v-push
  1 l-pc +! ;

\ The remainder is the dividend less the floor of the quotient times the divisor.
: op-mod
  v-take
  v-qt c-a2 !
  l-plo @ 1 = l-phi @ 1 = and if
    m-alo @ m-ahi @
    c-a2 @ s>d
    m-blo @ m-bhi @ d*
    d- vnum
  else
    v-fa
    c-a2 @ s>f
    v-fb f*
    f- 5
  then
  v-push
  1 l-pc +! ;

: op-push
  l-pc @ 1+ c-fetch
  l-pc @ 2 + c-fetch
  1 v-push
  3 l-pc +! ;
\ A boolean literal: the operand is the flag, and the value is a boolean.
: op-pushb
  l-pc @ 1+ c-fetch if -1 else 0 then 0 2 v-push
  2 l-pc +! ;
: op-load  l-pc @ 1+ c-fetch v-load v-push 2 l-pc +! ;
: op-store v-pop l-pc @ 1+ c-fetch v-store 2 l-pc +! ;
: op-jmp l-pc @ 1+ c-fetch l-pc ! ;
: op-jz
  v-peek v-falsy? >r
  v-drop
  l-pc @ 1+ c-fetch
  r> if l-pc ! else drop 2 l-pc +! then ;
\ The jumps of the short-circuit operators.  The value stays on the
\ stack, so the jump can use it as the result of the expression.
: op-jfalsy
  v-peek v-falsy? >r
  l-pc @ 1+ c-fetch
  r> if l-pc ! else drop 2 l-pc +! then ;
: op-jtruthy
  v-peek v-falsy? >r
  l-pc @ 1+ c-fetch
  r> 0= if l-pc ! else drop 2 l-pc +! then ;
: op-pop1 v-drop 1 l-pc +! ;
\ The `not` is a boolean: it is the negation of the truth of the value.
: op-not
  v-pop v-falsy? if -1 else 0 then 0 2 v-push 1 l-pc +! ;
: op-print v-pop v-print 1 l-pc +! ;
: op-tab 9 emit 1 l-pc +! ;
: op-eol cr 1 l-pc +! ;
: op-pushs l-pc @ 1+ c-fetch vpushs v-push 2 l-pc +! ;
: op-concat v-concat 1 l-pc +! ;
: op-pushf
  l-pc @ 1+ c-fetch
  l-pc @ 2 + c-fetch
  5 v-push 3 l-pc +! ;
: op-neg
  v-pop dup 5 = if drop fnegate 5 else drop dnegate vnum then
  v-push 1 l-pc +! ;

\ --- the functions ---
\ The frame of a call lives on the value stack.  Its header is six
\ cells: the place to come back to, the base of the code that is
\ running, the flag of the frame, the base of the frame of the caller
\ (-1 at the top level), the number of the locals and the number of the
\ varargs.  The flag has four bits: the first says that the code is in
\ the heap (the body of a function), the next two say what to do with
\ the results of the call (0 drops them, 1 keeps the first one, 2 keeps
\ them all) and the last says that the frame is the top level, whose code
\ is in the line buffer.  The locals follow the header, three cells each,
\ the varargs after them, and the operands of the frame above those.
\ The count of the arguments is negative when the last argument is a
\ group: the count of the group is in l-nres and the count of the
\ operands is the number of the fixed arguments.
: op-call
  l-pc @ 1+ c-fetch l-narg !
  l-pc @ 2 + c-fetch l-keep !
  l-narg @ 0< if
    l-narg @ negate 1- l-narg !
    l-nres @ l-narg @ + l-narg !
  then
  l-vsp @ 3 l-narg @ 1+ * - l-fb !
  l-fb @ 2 + l-vstk + @ l-ctag !
  l-ctag @ 6 <> if -41 throw then
  l-fb @ l-vstk + @ l-cblk !
  l-fb @ 1+ l-vstk + @ l-upb !
  l-cblk @ 0= if
    1 l-nativecall !
    \ a native function: its id is in the second cell, and its arguments
    \ are above the callee.  A native leaves its results on the stack and
    \ the keep flag of the call trims them.
    l-fb @ 1+ l-vstk + @ l-nid !
    l-fb @ 2 + l-vstk + @ 1 rshift 3 and l-keep !
    l-nid @ 1 = if n-next then
    l-nid @ 2 = if n-pairs then
    l-nid @ 3 = if n-ipairs then
    l-nid @ 4 = if n-nexti then
    l-nid @ 5 = if n-log then
    l-nid @ 6 = if n-substr then
    l-nid @ 7 = if n-far then
    l-nid @ 8 = if n-peek then
    l-nid @ 9 = if n-poke then
    l-nid @ 10 = if n-ptr then
    l-nid @ 11 = if n-forth then
    l-nid @ 12 = if n-flasterr then
    l-nid @ 13 = if n-type then
    l-nid @ 14 = if n-tostring then
    l-nid @ 15 = if n-tonumber then
    l-nid @ 16 = if n-error then
    l-nid @ 17 = if n-assert then
    l-nid @ 18 = if n-floor then
    l-nid @ 19 = if n-isfloat then
    l-nid @ 20 = if n-byte then
    l-nid @ 21 = if n-char then
    l-keep @ 0= if
      l-fb @ l-vsp !
    else
      l-nres @ 0= if 0 0 0 v-push 1 l-nres ! then
      l-keep @ 1 = if 1 l-nres ! then
      l-vsp @ 3 l-nres @ * - l-va !
      l-nres @ 0 ?do
        l-va @ i 3 * + l-vstk + @ l-fb @ i 3 * + l-vstk + !
        l-va @ i 3 * + 1+ l-vstk + @ l-fb @ i 3 * + 1+ l-vstk + !
        l-va @ i 3 * + 2 + l-vstk + @ l-fb @ i 3 * + 2 + l-vstk + !
      loop
      l-fb @ 3 l-nres @ * + l-vsp !
    then
    3 l-pc +!
    exit
  then
  0 l-nativecall !
  l-cblk @ hget l-nloc !
  l-cblk @ 1+ hget l-nparams !
  l-narg @ l-nparams @ - l-nvar !     \ the number of the varargs
  l-nvar @ 0< if 0 l-nvar ! then
  l-fb @ 6 + 3 l-narg @ * + 1024 > if -46 throw then
  l-fb @ 6 + 3 l-nloc @ * + 3 + 3 l-nvar @ * + 1024 > if -46 throw then
  \ the arguments move up three cells, so the header has its room
  \ The source of an argument is at fb + 3 + 3 * mov and its place in
  \ the frame is at fb + 6 + 3 * mov, or in the vararg area when the
  \ argument is beyond the parameters.  The constants go into the base
  \ before the multiply: `a @ 3 b @ 3 * +` would leave the base on the
  \ stack and the store would write the base instead of the value.
  l-narg @ 0 ?do
    l-narg @ 1- i - l-mov !
    l-fb @ 3 + l-mov @ 3 * + l-vstk + @ l-gv1 !
    l-fb @ 4 + l-mov @ 3 * + l-vstk + @ l-gv2 !
    l-fb @ 5 + l-mov @ 3 * + l-vstk + @ l-ctag !
    l-mov @ l-nparams @ < if
      l-gv1 @ l-fb @ 6 + l-mov @ 3 * + l-vstk + !
      l-gv2 @ l-fb @ 7 + l-mov @ 3 * + l-vstk + !
      l-ctag @ l-fb @ 8 + l-mov @ 3 * + l-vstk + !
    else
      l-gv1 @ l-fb @ 9 + 3 l-nloc @ * + l-mov @ l-nparams @ - 3 * + l-vstk + !
      l-gv2 @ l-fb @ 10 + 3 l-nloc @ * + l-mov @ l-nparams @ - 3 * + l-vstk + !
      l-ctag @ l-fb @ 11 + 3 l-nloc @ * + l-mov @ l-nparams @ - 3 * + l-vstk + !
    then
  loop
  \ the header of the frame
  l-pc @ 3 + l-fb @ l-vstk + !
  l-cblk @ 3 + l-fb @ 1+ l-vstk + !
  1 l-keep @ 2 * + l-fb @ 2 + l-vstk + !
  l-fp @ l-fb @ 3 + l-vstk + !
  l-nloc @ l-fb @ 4 + l-vstk + !
  l-nvar @ l-fb @ 5 + l-vstk + !
  \ the hidden local after the locals: the closure block of the frame
  l-upb @ l-fb @ 6 + 3 l-nloc @ * + l-vstk + !
  0 l-fb @ 7 + 3 l-nloc @ * + l-vstk + !
  7 l-fb @ 8 + 3 l-nloc @ * + l-vstk + !
  \ the locals that have no argument are nil
  l-narg @ l-nparams @ min l-mov !
  l-mov @ l-nloc @ < if
    l-nloc @ l-mov @ ?do
      0 l-fb @ 6 + i 3 * + l-vstk + !
      0 l-fb @ 7 + i 3 * + l-vstk + !
      0 l-fb @ 8 + i 3 * + l-vstk + !
    loop
  then
  \ the frame of the call is the frame that runs now
  l-fb @ 9 + 3 l-nloc @ * + 3 l-nvar @ * + l-vsp !
  l-cblk @ 3 + l-cb !
  1 l-chheap? !
  0 l-pc !
  l-fb @ l-fp ! ;

\ The return: the value goes down to the base of the frame, and the
\ caller takes over again.  The flag of the call says what to do with
\ the results: none, the first one only, or all of them.  The operand
\ of the return is negative when the last value is a group: the count
\ of the group is in l-nres and the number of the fixed values is the
\ negation of the operand less one.
\ --- protected calls ---
\ A pcall record saves the caller state and the base of the function value,
\ so an error can drop the protected frame and resume the caller.
: l-pcall-save ( -- )
  l-pn @ l-pmax u< 0= if -46 throw then
  l-pc @ 3 + l-ppc l-pn @ cells + !
  l-fp @ l-pfp l-pn @ cells + !
  l-cb @ l-pcb l-pn @ cells + !
  l-chheap? @ l-pheap l-pn @ cells + !
  l-pc @ 2 + c-fetch l-pkeep l-pn @ cells + !
  l-pc @ 1+ c-fetch l-narg !
  l-narg @ 0< if
    l-narg @ negate 1- l-narg !
    l-nres @ l-narg @ + l-narg !
  then
  l-vsp @ 3 l-narg @ 1+ * - l-pfb l-pn @ cells + !
  1 l-pn +! ;

\ Insert true before the results of a protected call that returned normally.
: l-pcall-ret-success ( -- )
  l-pn @ 1- l-mov !
  l-pfb l-mov @ cells + @ l-va !
  l-pkeep l-mov @ cells + @ l-movd !
  l-ntot @ l-movs !
  l-movd @ 0= if
    l-va @ l-vsp ! 0 l-nres !
  else
    l-movd @ 1 = if
      -1 l-va @ l-vstk + ! 0 l-va @ l-vstk + 1+ ! 2 l-va @ l-vstk + 2 + !
      l-va @ 3 + l-vsp ! 1 l-nres !
    else
      l-movs @ 0 ?do
        l-movs @ 1- i - l-mov !
        l-va @ l-mov @ 3 * + l-vstk + @ l-gv1 !
        l-va @ l-mov @ 3 * + 1+ l-vstk + @ l-gv2 !
        l-va @ l-mov @ 3 * + 2 + l-vstk + @ l-ctag !
        l-gv1 @ l-va @ l-mov @ 3 * + 3 + l-vstk + !
        l-gv2 @ l-va @ l-mov @ 3 * + 4 + l-vstk + !
        l-ctag @ l-va @ l-mov @ 3 * + 5 + l-vstk + !
      loop
      -1 l-va @ l-vstk + ! 0 l-va @ l-vstk + 1+ ! 2 l-va @ l-vstk + 2 + !
      l-va @ 3 l-movs @ 1+ * + l-vsp !
      l-movs @ 1+ l-nres !
    then
  then
  -1 l-pn +! ;

\ The native path returns inside op-call, so it is finished here.
: l-pcall-native-success ( -- )
  l-pn @ 1- l-mov !
  l-pfb l-mov @ cells + @ l-va !
  l-pkeep l-mov @ cells + @ l-movd !
  l-nres @ l-movs !
  l-movd @ 0= if
    l-va @ l-vsp ! 0 l-nres !
  else
    l-movd @ 1 = if
      l-va @ l-vsp ! -1 l-va @ l-vstk + ! 0 l-va @ l-vstk + 1+ ! 2 l-va @ l-vstk + 2 + !
      l-va @ 3 + l-vsp ! 1 l-nres !
    else
      l-movs @ 0 ?do
        l-movs @ 1- i - l-mov !
        l-va @ l-mov @ 3 * + l-vstk + @ l-gv1 !
        l-va @ l-mov @ 3 * + 1+ l-vstk + @ l-gv2 !
        l-va @ l-mov @ 3 * + 2 + l-vstk + @ l-ctag !
        l-gv1 @ l-va @ l-mov @ 3 * + 3 + l-vstk + !
        l-gv2 @ l-va @ l-mov @ 3 * + 4 + l-vstk + !
        l-ctag @ l-va @ l-mov @ 3 * + 5 + l-vstk + !
      loop
      -1 l-va @ l-vstk + ! 0 l-va @ l-vstk + 1+ ! 2 l-va @ l-vstk + 2 + !
      l-va @ 3 l-movs @ 1+ * + l-vsp !
      l-movs @ 1+ l-nres !
    then
  then
  -1 l-pn +! ;

\ Return false and the error code, drop the protected frame, and resume.
: l-pcall-fail ( code -- )
  l-movd !
  l-pn @ 1- l-mov !
  l-pfb l-mov @ cells + @ l-va !
  l-pkeep l-mov @ cells + @ l-movs !
  l-va @ l-vsp !
  0 0 2 v-push
  l-movd @ s>d vnum v-push
  l-movs @ 0= if
    l-va @ l-vsp ! 0 l-nres !
  else
    l-movs @ 1 = if
      l-va @ 3 + l-vsp ! 1 l-nres !
    else
      l-va @ 6 + l-vsp ! 2 l-nres !
    then
  then
  l-ppc l-mov @ cells + @ l-pc !
  l-pfp l-mov @ cells + @ l-fp !
  l-fp @ l-fb !
  l-pcb l-mov @ cells + @ l-cb !
  l-pheap l-mov @ cells + @ l-chheap? !
  -1 l-pn +! ;

: op-pcall ( -- )
  l-pcall-save
  op-call
  l-pn @ 0> l-nativecall @ and if
    l-pcall-native-success
  then ;

: op-ret
  l-pc @ 1+ c-fetch l-nret !
  l-nret @ 0< if
    l-nret @ negate 1- l-nret !      \ the fixed values
    l-nret @ l-nres @ + l-ntot !   \ the fixed values and the group
  else
    l-nret @ l-ntot !
  then
  l-fp @ l-fb !
  l-fb @ l-vstk + @ l-grpc !
  l-fb @ 3 + l-vstk + @ l-cfb !
  l-fb @ 2 + l-vstk + @ l-gk !
  l-gk @ 1 rshift 3 and l-keep !
  l-keep @ 0= if
    l-fb @ l-vsp !                 \ the results are dropped
  else
    l-keep @ 2 = if
      \ all the results are kept: they move down over the frame.  The
      \ place of a result is always above the frame and the header is six
      \ cells, so the destination is below the source and the values go
      \ from the first to the last: a copy the other way would read a
      \ place that it has already written.
      l-vsp @ 3 l-ntot @ * - l-va !
      l-ntot @ 0 ?do
        i l-mov !
        l-va @ l-mov @ 3 * + l-vstk + @ l-gv1 !
        l-va @ l-mov @ 3 * + 1+ l-vstk + @ l-gv2 !
        l-va @ l-mov @ 3 * + 2 + l-vstk + @ l-ctag !
        l-gv1 @ l-fb @ l-mov @ 3 * + l-vstk + !
        l-gv2 @ l-fb @ l-mov @ 3 * + 1+ l-vstk + !
        l-ctag @ l-fb @ l-mov @ 3 * + 2 + l-vstk + !
      loop
      l-fb @ 3 l-ntot @ * + l-vsp !
    else
      l-ntot @ 0= if
        0 l-fb @ l-vstk + !
        0 l-fb @ 1 + l-vstk + !
        0 l-fb @ 2 + l-vstk + !
      else
        l-vsp @ 3 l-ntot @ * - l-va !
        l-va @ l-vstk + @ l-gv1 !
        l-va @ 1+ l-vstk + @ l-gv2 !
        l-va @ 2 + l-vstk + @ l-ctag !
        l-gv1 @ l-fb @ l-vstk + !
        l-gv2 @ l-fb @ 1 + l-vstk + !
        l-ctag @ l-fb @ 2 + l-vstk + !
      then
      l-fb @ 3 + l-vsp !
    then
  then
  l-keep @ 2 = if l-ntot @ l-nres ! then
  l-pn @ 0> if
    l-pfb l-pn @ 1- cells + @ l-fb @ = if l-pcall-ret-success then
  then
  l-grpc @ l-pc !
  l-cfb @ 0< if
    l-code @ l-cb !
    1 l-chheap? !
    -1 l-fp !
  else
    l-cfb @ 1+ l-vstk + @ l-cb !
    l-cfb @ 2 + l-vstk + @ 1 and l-chheap? !
    l-cfb @ l-fp !
  then ;

\ A local of the frame: the slot says how far down the frame it is.
: op-lget
  l-pc @ 1+ c-fetch l-mov !
  l-fp @ 6 + 3 l-mov @ * + l-vstk + @ l-gv1 !
  l-fp @ 7 + 3 l-mov @ * + l-vstk + @ l-gv2 !
  l-fp @ 8 + 3 l-mov @ * + l-vstk + @ l-ctag !
  l-gv1 @ l-gv2 @ l-ctag @ v-push
  2 l-pc +! ;

\ A local of the frame is set.  The value comes off the stack, or the
\ local is nil when the slot is thirty-two or more.
: op-lset
  l-pc @ 1+ c-fetch l-mov !
  l-mov @ 32 u< if
    v-pop l-ctag ! l-gv2 ! l-gv1 !
  else
    0 l-ctag ! 0 l-gv2 ! 0 l-gv1 !
    l-mov @ 32 - l-mov !
  then
  l-gv1 @ l-fp @ 6 + 3 l-mov @ * + l-vstk + !
  l-gv2 @ l-fp @ 7 + 3 l-mov @ * + l-vstk + !
  l-ctag @ l-fp @ 8 + 3 l-mov @ * + l-vstk + !
  2 l-pc +! ;

\ A function value: the code block and the native id (0 for LILA).  A
\ closure copies the values of the enclosing locals that its body reads
\ into an environment block, and carries it in the id cell.
: op-func
  l-pc @ 1+ c-fetch l-gv1 !
  l-pc @ 2 + c-fetch l-gv2 !
  l-gv1 @ l-gv2 @ 6 v-push
  3 l-pc +! ;

: op-closure
  l-pc @ 1+ c-fetch l-gv1 !
  l-pc @ 2 + c-fetch l-nup !
  3 l-nup @ * HT-ENV halloc l-envb !
  l-nup @ 0 ?do
    l-pc @ 3 + i + c-fetch l-mov !
    l-fp @ 6 + 3 l-mov @ * + l-vstk + @ l-gv1 !
    l-fp @ 7 + 3 l-mov @ * + l-vstk + @ l-gv2 !
    l-fp @ 8 + 3 l-mov @ * + l-vstk + @ l-ctag !
    l-gv1 @ l-envb @ i 3 * + hset
    l-gv2 @ l-envb @ i 3 * + 1+ hset
    l-ctag @ l-envb @ i 3 * + 2 + hset
  loop
  l-pc @ 1+ c-fetch l-gv1 !
  l-gv1 @ l-envb @ 6 v-push
  7 l-pc +! ;

\ The environment of the running frame: the hidden local after its locals.
: v-up ( -- a )
  l-fp @ 4 + l-vstk + @ l-mvn !
  l-fp @ 6 + 3 l-mvn @ * + l-vstk + @ ;

: op-lgetu
  v-up l-pc @ 1+ c-fetch 3 * + l-va !
  l-va @ hget l-va @ 1+ hget l-va @ 2 + hget v-push
  2 l-pc +! ;

: op-lsetu
  v-up l-pc @ 1+ c-fetch 3 * + l-va !
  v-pop l-ctag ! l-gv2 ! l-gv1 !
  l-ctag @ l-va @ 2 + hset
  l-gv2 @ l-va @ 1+ hset
  l-gv1 @ l-va @ hset
  2 l-pc +! ;

\ A local of the frame, read into three cells: the low half, the high half
\ and the tag.
: l-loc@ ( slot dst -- )
  l-dst ! l-mov !
  l-fp @ 6 + 3 l-mov @ * + l-vstk + @ l-dst @ !
  l-fp @ 7 + 3 l-mov @ * + l-vstk + @ l-dst @ 1+ !
  l-fp @ 8 + 3 l-mov @ * + l-vstk + @ l-dst @ 2 + ! ;

\ The check of a numeric for loop.  The control variable, the limit and the
\ step are the three locals of the loop: the control variable is the one
\ that the program sees and the other two are hidden right after it.  The
\ bounds and the step have to be integers (-51) and the step cannot be
\ zero (-52).  The loop ends when the control variable has passed the
\ limit: the step says in which direction.
: op-forchk
  l-pc @ 1+ c-fetch l-gjmp !      \ the target
  l-pc @ 2 + c-fetch 1+ l-fv 3 + l-loc@     \ the limit
  l-fv 5 + @ 1 <> if -51 throw then
  l-pc @ 2 + c-fetch 2 + l-fv 6 + l-loc@     \ the step
  l-fv 8 + @ 1 <> if -51 throw then
  l-pc @ 2 + c-fetch l-fv l-loc@             \ the control variable
  l-fv 2 + @ 1 <> if -51 throw then
  l-fv 6 + @ 0= l-fv 7 + @ 0= and if -52 throw then
  l-fv 7 + @ 0< if
    \ a negative step: the loop ends when the control is below the limit
    l-fv @ l-fv 1 + @ l-fv 3 + @ l-fv 4 + @ d<
    if l-gjmp @ l-pc ! exit then
  else
    \ a positive step: the loop ends when the control is above the limit
    l-fv 3 + @ l-fv 4 + @ l-fv @ l-fv 1 + @ d<
    if l-gjmp @ l-pc ! exit then
  then
  3 l-pc +! ;

: op-halt ;

\ --- the groups of values ---
\ A group of values is a run of cells on the value stack, and its count
\ is in l-nres.  The group is not a value of its own: it is the run of
\ the cells that the count says.
\ The first value of a group: the group is cut down to one value.
: op-one
  l-nres @ 0= if
    0 0 0 v-push                 \ the first value of an empty group is nil
  else
    l-vsp @ 3 l-nres @ * - 3 + l-vsp !
  then
  1 l-nres !
  1 l-pc +! ;

\ The varargs of the frame: the arguments that are beyond the
\ parameters.  They are a group of values.
: op-varargs
  l-fp @ 4 + l-vstk + @ l-gv1 !    \ the number of the locals
  l-fp @ 5 + l-vstk + @ l-gv2 !    \ the number of the varargs
  l-gv2 @ 0 ?do
    l-fp @ 9 + 3 l-gv1 @ * + i 3 * + l-va !
    l-va @ l-vstk + @
    l-va @ 1+ l-vstk + @
    l-va @ 2 + l-vstk + @
    v-push
  loop
  l-gv2 @ l-nres !
  1 l-pc +! ;

\ The first vararg of the frame, or nil when there is none.
: op-vararg1
  l-fp @ 4 + l-vstk + @ l-gv1 !    \ the number of the locals
  l-fp @ 5 + l-vstk + @ l-gv2 !    \ the number of the varargs
  l-gv2 @ 0= if
    0 0 0 v-push
  else
    l-fp @ 9 + 3 l-gv1 @ * + l-va !
    l-va @ l-vstk + @
    l-va @ 1+ l-vstk + @
    l-va @ 2 + l-vstk + @
    v-push
  then
  1 l-pc +! ;

\ The values of a group are printed, with a tab between them.  The
\ operand says how many values were printed before the group, so the
\ first value of the group gets a tab of its own unless it comes first
\ and an empty group prints nothing.
: op-printa
  l-pc @ 1+ c-fetch l-gv1 !
  l-vsp @ 3 l-nres @ * - l-va !
  l-nres @ 0 ?do
    i 0> l-gv1 @ 0> or if 9 emit then
    l-va @ i 3 * + l-vstk + @
    l-va @ i 3 * + 1+ l-vstk + @
    l-va @ i 3 * + 2 + l-vstk + @
    v-print
  loop
  2 l-pc +! ;

\ The native select: select(n, ...) gives the varargs from the n-th on
\ and select("#", ...) gives the number of the varargs.  The index is
\ negative when it counts from the end, and an index of zero is -48.
\ The index is a 32-bit number, and the count of the varargs is small,
\ so the index is checked against it before it is used.
: op-select
  l-pc @ 1+ c-fetch l-gsel !     \ the form: 0 the index, 1 the count
  l-gsel @ 1 = if
    l-fp @ 5 + l-vstk + @ 0 1 v-push    \ the number of the varargs
    2 l-pc +!
    exit
  then
  v-pop l-nsel3 ! l-nsel2 ! l-nsel !  \ the index: the low half, the high half, the tag
  l-nsel3 @ 1 <> if -26 throw then
  l-fp @ 4 + l-vstk + @ l-gv1 !    \ the number of the locals
  l-fp @ 5 + l-vstk + @ l-gv2 !    \ the number of the varargs
  l-nsel @ l-nsel2 @ 0 0 d< if     \ a negative index counts from the end
    l-nsel @ l-nsel2 @ dnegate l-nsel2 ! l-nsel !
    l-nsel2 @ 0<> if -48 throw then
    l-nsel @ l-gv2 @ u> if -48 throw then
    l-nsel @ l-nsel3 !             \ the number of the values that are chosen
    l-gv2 @ l-nsel @ - l-mov !     \ the first value that is chosen
  else
    l-nsel @ l-nsel2 @ 0 0 d= if -48 throw then
    l-nsel2 @ 0<> if -48 throw then
    \ an index past the last vararg chooses nothing, as in Lua: the index
    \ of one more than the count is the empty list
    l-gv2 @ 1+ l-nsel @ u< if l-gv2 @ 1+ l-nsel ! then
    l-gv2 @ l-nsel @ - 1+ l-nsel3 !  \ the number of the values that are chosen
    l-nsel @ 1- l-mov !              \ the first value that is chosen
  then
  l-nsel3 @ 0 ?do
    l-fp @ 9 + 3 l-gv1 @ * + l-mov @ 3 * + i 3 * + l-va !
    l-va @ l-vstk + @
    l-va @ 1+ l-vstk + @
    l-va @ 2 + l-vstk + @
    v-push
  loop
  l-nsel3 @ l-nres !
  2 l-pc +! ;

\ The collector runs between the statements.  The flag turns it off for a
\ program that wants the heap to grow without a sweep.
: op-collect l-gc? @ if gc-maybe then 1 l-pc +! ;

\ Store a value into a local of the frame: ( v1 v2 tag slot -- ).
: l-set-local ( v1 v2 tag slot -- )
  3 * l-fp @ 6 + + l-vstk + >r
  r@ 2 + ! r@ 1+ ! r@ ! r> drop ;

\ The step of a generic for.  The results of the iterator are a group on
\ the value stack.  The first result is the new control value: when it is
\ nil the loop ends.  Otherwise the results are the loop variables, and
\ the control goes into the hidden local after them.
: op-forstep
  l-pc @ 1+ c-fetch l-gjmp !
  l-pc @ 2 + c-fetch l-mov !
  l-pc @ 3 + c-fetch l-gn !
  l-pc @ 4 + c-fetch l-gctl !
  l-nres @ l-ntot !
  l-vsp @ 3 l-ntot @ * - l-va !
  l-ntot @ 0= if
    l-va @ l-vsp !
    l-gjmp @ l-pc ! exit
  then
  l-va @ 2 + l-vstk + @ 0= if
    l-va @ l-vsp !
    l-gjmp @ l-pc ! exit
  then
  l-gn @ 0 ?do
    i l-ntot @ u< if
      l-va @ i 3 * + l-vstk + @
      l-va @ i 3 * + 1+ l-vstk + @
      l-va @ i 3 * + 2 + l-vstk + @
    else
      0 0 0
    then
    l-mov @ i + l-set-local
  loop
  l-va @ l-vstk + @ l-va @ 1+ l-vstk + @ l-va @ 2 + l-vstk + @
  l-gctl @ l-set-local
  l-va @ l-vsp !
  0 l-nres !
  5 l-pc +! ;

\ --- the table opcodes ---
\ A new table takes a block from the heap and a slot array of eight
\ slots.  The value of a table is (block 0 table).
: op-tnew
  8 7 * HT-SLOTS halloc l-hs !
  8 t-clear
  4 HT-TABLE halloc l-tb !
  8 l-tb @ t-cap!
  l-hs @ l-tb @ t-slots!
  0 l-tb @ t-count!
  0 l-tb @ 3 + hset
  l-tb @ 0 4 v-push
  1 l-pc +! ;

\ t[key]: the table and the key are on the stack, the value comes back.
: op-tget
  v-pop l-kt ! l-k2 ! l-k1 !
  v-pop l-tt ! l-tz ! l-tb !
  l-tt @ 4 <> if -29 throw then
  l-kt @ 0 = if -30 throw then
  l-tb @ t-find if
    l-ts @ 3 + hget l-w1 ! l-ts @ 4 + hget l-w2 ! l-ts @ 5 + hget l-wt !
    l-w1 @ l-w2 @ l-wt @ v-push
  else
    0 0 0 v-push
  then
  1 l-pc +! ;

\ t[key] = value: a nil value deletes the key, as in Lua.  The value,
\ the key and the table are given, and the store is done.
: v-tset0 ( w1 w2 wt k1 k2 kt tb tz tt -- )
  l-tt ! l-tz ! l-tb !
  l-kt ! l-k2 ! l-k1 !
  l-wt ! l-w2 ! l-w1 !
  l-tt @ 4 <> if -29 throw then
  l-kt @ 0 = if -30 throw then
  l-wt @ 0 = if
    l-tb @ t-find if
      0 l-ts @ 6 + hset
      l-tb @ t-count@ 1- l-tb @ t-count!
    then
  else
    l-tb @ t-find if
      l-ts @ t-setv
    else
      l-tb @ t-count@ l-tb @ t-cap@ dup 4 / - u< 0= if l-tb @ t-grow then
      l-tb @ t-free if
        l-ts @ t-setk
        l-ts @ t-setv
        l-tb @ t-count@ 1+ l-tb @ t-count!
      else
        -34 throw
      then
    then
  then ;

: op-tset
  v-pop v-pop v-pop v-tset0
  1 l-pc +! ;

\ The values of the last field of a constructor: the stack holds the table,
\ the first key and then the group.  Every value of the group goes into the
\ array part at the key and the ones after it.
: op-tpack
  l-nres @ l-ntot !
  l-vsp @ 3 l-ntot @ 2 + * - l-va !
  l-va @ l-vstk + @ l-tb !
  l-va @ 1+ l-vstk + @ l-tz !
  l-va @ 2 + l-vstk + @ l-tt !
  l-va @ 3 + l-vstk + @ l-ci2 !
  l-ntot @ 0 ?do
    l-va @ 6 + i 3 * + l-vstk + @ l-w1 !
    l-va @ 6 + i 3 * + 1+ l-vstk + @ l-w2 !
    l-va @ 6 + i 3 * + 2 + l-vstk + @ l-wt !
    l-ci2 @ i + l-k1 ! 0 l-k2 ! 1 l-kt !
    l-w1 @ l-w2 @ l-wt @ l-k1 @ l-k2 @ l-kt @
    l-tb @ l-tz @ l-tt @ v-tset0
  loop
  l-va @ l-vsp !
  0 l-nres !
  1 l-pc +! ;

\ The multiple assignment: the descriptors of the targets and the values
\ are on the stack.  The descriptor of a target is three cells: the kind
\ of the place (0 a global, 1 a local, 2 an indexed place) and the slot.
\ The table and the key of an indexed place follow its descriptor.
\ A target that has no value gets nil, and the values that no target
\ takes are dropped.
: op-assign
  l-pc @ 1+ c-fetch l-ntgt !      \ the number of the targets
  l-pc @ 2 + c-fetch l-ndesc !    \ the size of the region of the descriptors
  l-pc @ 3 + c-fetch l-nfix !     \ the number of the fixed values
  l-pc @ 4 + c-fetch l-gexp !     \ the last value is a group
  l-gexp @ if l-nfix @ l-nres @ + else l-nfix @ then l-ntot !
  l-vsp @ 3 l-ntot @ * - l-vvals !   \ the base of the values
  l-vvals @ l-ndesc @ - l-vdesc !    \ the base of the descriptors
  0 l-mov !                     \ the place of the target in the region
  l-ntgt @ 0 ?do
    l-vdesc @ l-mov @ + l-vstk + @ l-gv1 !     \ the kind of the place
    l-vdesc @ l-mov @ 1+ + l-vstk + @ l-gv2 !  \ the slot of the place
    i l-ntot @ u< if                          \ the target has a value
      l-vvals @ i 3 * + l-vstk + @ l-w1 !
      l-vvals @ i 3 * + 1+ l-vstk + @ l-w2 !
      l-vvals @ i 3 * + 2 + l-vstk + @ l-wt !
    else
      0 l-w1 ! 0 l-w2 ! 0 l-wt !
    then
    l-gv1 @ 2 = if
      \ an indexed place: the table and the key are in the region
      l-vdesc @ l-mov @ 3 + + l-vstk + @ l-tb !
      l-vdesc @ l-mov @ 4 + + l-vstk + @ l-tz !
      l-vdesc @ l-mov @ 5 + + l-vstk + @ l-tt !
      l-vdesc @ l-mov @ 6 + + l-vstk + @ l-k1 !
      l-vdesc @ l-mov @ 7 + + l-vstk + @ l-k2 !
      l-vdesc @ l-mov @ 8 + + l-vstk + @ l-kt !
      l-w1 @ l-w2 @ l-wt @ l-k1 @ l-k2 @ l-kt @
      l-tb @ l-tz @ l-tt @ v-tset0
      9 l-mov +!
    else
      l-gv1 @ 1 = if
        \ a local of the frame
        l-w1 @ l-fp @ 6 + 3 l-gv2 @ * + l-vstk + !
        l-w2 @ l-fp @ 7 + 3 l-gv2 @ * + l-vstk + !
        l-wt @ l-fp @ 8 + 3 l-gv2 @ * + l-vstk + !
      else
        l-gv1 @ 3 = if
          \ an upvalue of the closure
          v-up l-gv2 @ 3 * + l-va !
          l-wt @ l-va @ 2 + hset
          l-w2 @ l-va @ 1+ hset
          l-w1 @ l-va @ hset
        else
          \ a global
          l-w1 @ l-w2 @ l-wt @ l-gv2 @ v-store
        then
      then
      3 l-mov +!
    then
  loop
  \ the region of the descriptors and the values go away
  l-vsp @ l-ndesc @ - 3 l-ntot @ * - l-vsp !
  5 l-pc +! ;

\ #s is the length of a string, #t the border of a table.
: op-len
  v-pop dup 3 = if drop nip 0 1 v-push 1 l-pc +! exit then
  dup 4 = if
    drop drop t-border 0 1 v-push 1 l-pc +! exit
  then
  drop 2drop -33 throw ;

\ --- the bitwise operators ---
\ The bitwise operators work on the 32-bit integers only, so a float is
\ -26.  The halves are combined apart, because the kernel's bit words
\ work on a single cell.
: v-take-int ( -- )
  v-take-any
  l-plo @ 1 <> if -26 throw then
  l-phi @ 1 <> if -26 throw then ;
: op-band
  v-take-int
  m-alo @ m-blo @ and m-ahi @ m-bhi @ and vnum v-push 1 l-pc +! ;
: op-bor
  v-take-int
  m-alo @ m-blo @ or m-ahi @ m-bhi @ or vnum v-push 1 l-pc +! ;
: op-bxor
  v-take-int
  m-alo @ m-blo @ xor m-ahi @ m-bhi @ xor vnum v-push 1 l-pc +! ;
\ The complement is the complement of the two halves: -x-1.
: op-bnot
  v-pop dup 1 = 0= if drop 2drop -26 throw then
  drop invert swap invert swap vnum v-push 1 l-pc +! ;

\ The shift: the count is taken modulo 32, as in Lua, and the result wraps
\ around the 32 bits.  The halves move apart, and the bits that cross the
\ border are the ones of the other half.
: op-shl
  v-take-int
  m-blo @ 31 and l-shn !
  l-shn @ 16 < if
    \ the low half shifts up and loses what does not fit; the bits that
    \ cross the border move into the high half
    m-alo @ l-shn @ lshift l-rlo !
    m-ahi @ l-shn @ lshift
    m-alo @ 16 l-shn @ - rshift
    or l-rhi !
  else
    \ sixteen or more: the low half moves up whole, and what it leaves
    \ behind is the high half
    l-shn @ 16 - l-shk !
    0 l-rlo !
    m-alo @ l-shk @ lshift l-rhi !
  then
  l-rlo @ l-rhi @ vnum v-push 1 l-pc +! ;
: op-shr
  v-take-int
  m-blo @ 31 and l-shn !
  l-shn @ 16 < if
    m-alo @ l-shn @ rshift
    m-ahi @ 16 l-shn @ - lshift
    or l-rlo !
    m-ahi @ l-shn @ rshift l-rhi !
  else
    l-shn @ 16 - l-shk !
    m-ahi @ l-shk @ rshift l-rlo !
    0 l-rhi !
  then
  l-rlo @ l-rhi @ vnum v-push 1 l-pc +! ;

create l-ops
' op-push , ' op-load , ' op-store , ' op-arith , ' op-arith , ' op-arith ,
' op-arith , ' op-cmp , ' op-cmp , ' op-cmp , ' op-cmp , ' op-cmp , ' op-cmp ,
' op-jmp , ' op-jz , ' op-print , ' op-tab , ' op-eol , ' op-pushs ,
' op-concat , ' op-halt , ' op-neg , ' op-pushf , ' op-pow , ' op-idiv ,
' op-mod , ' op-tnew , ' op-tget , ' op-tset , ' op-len , ' op-collect ,
' op-pushb , ' op-jfalsy , ' op-jtruthy , ' op-pop1 , ' op-not ,
' op-band , ' op-bor , ' op-bxor , ' op-bnot , ' op-shl , ' op-shr ,
' op-call , ' op-ret , ' op-lget , ' op-lset , ' op-func ,
' op-forchk , ' op-one , ' op-printa , ' op-assign , ' op-varargs ,
' op-vararg1 , ' op-select , ' op-forstep , ' op-tpack ,
' op-lgetu , ' op-lsetu , ' op-closure , ' op-pcall ,

\ The heap is not reset between the lines of a session: a string in a
\ global has to survive the next line.
\
\ The top level has a frame as well: the control variable of a for loop
\ is a local of it, and a local lives in the frame of the function that
\ holds it.  The header of the frame is five cells, the same as the header
\ of a call, but the code of the top level is in the line buffer and not
\ in the heap, so the flag of the frame says so.
: l-exec ( -- )
  begin
    l-pc @ c-fetch
    dup OP-HALT = if drop exit then
    dup l-ops + @ swap drop execute
  again ;

: l-run ( -- )
  0 l-pc ! 0 l-vsp !
  l-code @ l-cb !
  1 l-chheap? !
  0 l-fb !
  0 l-fb @ l-vstk + !              \ the place to come back to
  l-code @ l-fb @ 1+ l-vstk + !      \ the base of the code
  9 l-fb @ 2 + l-vstk + !          \ the flag: this is the top level, in the heap
  -1 l-fb @ 3 + l-vstk + !         \ the caller: there is none
  l-nlocals @ l-fb @ 4 + l-vstk + ! \ the number of the locals
  0 l-fb @ 5 + l-vstk + !          \ the number of the varargs
  l-nlocals @ 0 ?do
    0 l-fb @ 6 + i 3 * + l-vstk + !
    0 l-fb @ 7 + i 3 * + l-vstk + !
    0 l-fb @ 8 + i 3 * + l-vstk + !
  loop
  0 l-fb @ 6 + 3 l-nlocals @ * + l-vstk + !
  0 l-fb @ 7 + 3 l-nlocals @ * + l-vstk + !
  7 l-fb @ 8 + 3 l-nlocals @ * + l-vstk + !
  9 3 l-nlocals @ * + l-vsp !
  0 l-fp !
  l-exec ;

\ --- top level ---
\ A session keeps the symbol table and the globals from line to line.

: l-compile ( -- )
  0 l-pos ! 0 l-cp ! 0 l-ntok ! 0 l-ti !
  0 l-nbrk ! 0 l-nlpb !
  0 l-lnn ! 0 l-fnbase ! 0 l-lscn ! 0 l-nlocals ! 0 l-nfn ! 0 l-ctxn !
  0 l-just ! 0 l-nvarf !
  l-tokenize
  l-program ;

\ Compile and run the pending source.  The flag is true when the source
\ ended in the middle of a statement.  A failed compile gives the symbol
\ table back; the strings it made stay in the heap, because the collector
\ does not run while a line is compiled.  A failed run keeps the symbol
\ table.
: l-pending ( -- f )
  l-nsym @ l-save-nsym !
  ['] l-compile catch ?dup if
    l-save-nsym @ l-nsym !
    dup -23 = if drop true exit then
    l-err 1 l-perr !
  else
    ['] l-run catch
    begin ?dup while
      l-pn @ 0> if
        l-pcall-fail
        ['] l-exec catch
      else
        l-err 1 l-perr !
        0
      then
    repeat
  then
  0 l-src-n !
  false ;

\ --- the program buffer ---
\ A line typed with a number in front goes into the program buffer instead
\ of running.  A record is the number, the length and the characters, and a
\ zero number ends the buffer.  The numbers are the ones the user typed; a
\ slice is numbered 10, 20, 30 when it is listed or loaded.
: pg-addr ( off -- a ) l-pg @ + ;
: pg-num@ ( off -- n ) pg-addr hget ;
: pg-len@ ( off -- n ) 1+ pg-addr hget ;
\ Copy a line into the dictionary, where the compiler and `type` read it.
: pg-copy ( off -- a n )
  dup pg-len@ 120 min l-pglen !
  l-pglen @ 0 ?do
    dup 2 + i + pg-addr hget l-lbuf i + c!
  loop
  drop l-lbuf l-pglen @ ;
: pg-next ( off -- off' ) dup pg-len@ 2 + + ;
: pg-clear ( -- ) 0 l-pg @ hset 1 l-pg-used ! 0 l-pg-n ! ;
: pg-init ( -- )
  256 HT-PROG halloc l-pg !
  256 l-pg-cap !
  pg-clear ;

: pg-grow ( need -- )
  l-pgnum !
  begin l-pg-cap @ l-pgnum @ u< while l-pg-cap @ 2* l-pg-cap ! repeat
  l-pg-cap @ HT-PROG halloc l-pgtmp !
  l-pg @ l-pgtmp @ l-pg-used @ hmove
  l-pg @ hfree
  l-pgtmp @ l-pg ! ;

\ The room for the cells asked for; a buffer past the size of a slice is
\ -57, so a program always fits in a text slice.
: pg-room ( extra -- )
  l-pg-used @ + dup 2296 u> if drop -57 throw then
  dup l-pg-cap @ u> if pg-grow else drop then ;

\ Copy from the dictionary into the heap: the text of a line comes from
\ l-lbuf or from a slice, and both are in the dictionary.
: hmove-in ( src dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + c@ l-hdst @ i + es!
  loop
  IO-SEG seg-base! ;

\ Copy raw heap cells from the dictionary to the heap.  The snapshot keeps a
\ cell per heap cell, not a character per cell.
: hmove-cells ( src dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  HEAP-SEG seg-base!
  l-hn @ 0 ?do
    l-hsrc @ i + @ l-hdst @ i + es!
  loop
  IO-SEG seg-base! ;

\ A copy that goes from the end, for a move that goes up.  It keeps its
\ own variables: the caller's are still needed after the move.
: hmove-back ( src dst n -- )
  l-hn ! l-hdst ! l-hsrc !
  l-hn @ 0 ?do
    l-hn @ 1- i - l-hi !
    l-hsrc @ l-pg @ + l-hi @ + hget
    l-hdst @ l-pg @ + l-hi @ + hset
  loop ;

\ The offset of the first record whose number is not below num.
: pg-seek ( num -- off )
  l-pgnum !
  0
  begin
    dup pg-num@ dup 0<> over l-pgnum @ u< and
  while
    drop dup pg-len@ 2 + +
  repeat
  drop ;

\ Insert, replace or delete a line.  A length of zero deletes.
: pg-put ( num a n -- )
  l-pglen ! l-pgtmp ! l-pgnum !
  l-pgnum @ pg-seek l-pgoff !
  l-pgoff @ pg-num@ l-pgnum @ = if
    l-pgoff @ pg-len@ l-pgold !
    l-pglen @ 0= if
      \ delete the record
      l-pgoff @ 2 + l-pgold @ + l-pg @ +
      l-pgoff @ l-pg @ +
      l-pg-used @ l-pgoff @ - l-pgold @ - 2 - hmove
      l-pg-used @ l-pgold @ - 2 - l-pg-used !
      -1 l-pg-n +!
    else
      l-pglen @ l-pgold @ - l-pgdelta !
      l-pgdelta @ 0> if
        l-pgdelta @ pg-room
        l-pgoff @ 2 + l-pgold @ + l-pgoff @ 2 + l-pglen @ +
        l-pg-used @ l-pgoff @ - l-pgold @ - 2 - hmove-back
      else
        l-pgoff @ 2 + l-pgold @ + l-pg @ +
        l-pgoff @ 2 + l-pglen @ + l-pg @ +
        l-pg-used @ l-pgoff @ - l-pgold @ - 2 - hmove
      then
      l-pgdelta @ l-pg-used +!
      l-pgnum @ l-pgoff @ pg-addr hset
      l-pglen @ l-pgoff @ 1+ pg-addr hset
      l-pgtmp @ l-pgoff @ 2 + pg-addr l-pglen @ hmove-in
    then
  else
    l-pg-n @ 127 > if -57 throw then
    l-pglen @ 2 + pg-room
    l-pgoff @ l-pgoff @ 2 + l-pglen @ +
    l-pg-used @ l-pgoff @ - hmove-back
    l-pgnum @ l-pgoff @ pg-addr hset
    l-pglen @ l-pgoff @ 1+ pg-addr hset
    l-pgtmp @ l-pgoff @ 2 + pg-addr l-pglen @ hmove-in
    l-pglen @ 2 + l-pg-used +!
    1 l-pg-n +!
  then ;

\ List the buffer (mode 0) or run it (mode 1).  The line number goes to the
\ error message.
: l-buffer ( -- )
  0 l-pgoff !
  begin
    l-pgoff @ pg-num@ dup 0<> l-perr @ 0= and
  while
    drop
    l-pgoff @ pg-num@ l-progline !
    l-mode @ if
      l-pgoff @ pg-copy l-feed
      l-perr @ 0= if l-pending l-pgpend ! then
    else
      l-progline @ 5 .r space space
      l-pgoff @ pg-copy type cr
    then
    l-pgoff @ pg-next l-pgoff !
  repeat drop ;

: l-run-prog ( -- )
  0 l-perr ! 0 l-pgpend ! 1 l-mode ! l-buffer
  l-perr @ 0= if l-pgpend @ if -23 l-err then then
  0 l-progline ! ;

: l-list-prog ( -- ) 0 l-perr ! 0 l-mode ! l-buffer ;

\ --- a text slice as a program ---
\ The text of a slice is LF-separated lines padded with LFs; the length ends
\ at the last line.  A slice is read into the program buffer, numbered 10, 20,
\ 30, so `!run`, `!list` and (later) `!save` all work on the same object.
: l-text-len ( -- n )
  2040
  begin
    dup 0> while
    dup 1- slice-buf 8 cells + + c@ 10 <> if exit then
    1-
  repeat ;

: l-parse-text ( a n -- )
  l-plen ! l-pa !
  0 l-pi !
  begin l-pi @ l-plen @ < while
    0 l-pj !
    begin
      l-pi @ l-pj @ + l-plen @ <
      l-pa @ l-pi @ + l-pj @ + c@ 10 <> and
    while 1 l-pj +! repeat
    l-pline @ 10 * l-pa @ l-pi @ + l-pj @ pg-put
    1 l-pline +!
    l-pi @ l-pj @ + 1+ l-pi !
  repeat ;

: l-load ( n -- )
  pg-clear
  1 l-pline !
  l-pgcur !
  begin
    l-pgcur @ 0xffff <>
  while
    l-pgcur @ slice drop
    slice-buf 8 cells + l-text-len l-parse-text
    slice-buf slice-link l-pgcur !
  repeat ;

\ The library prelude is a text slice compiled into heap code at session
\ start.  A board with an older flash has no slice and simply starts without
\ the prelude.
: l-lib ( -- )
  s-lib 8 slice-find
  dup 0< if drop cr exit then
  l-pgcur !
  1 l-lib? !
  0 l-src-n ! 0 l-perr !
  begin l-pgcur @ 0xffff <> while
    l-pgcur @ slice drop
    slice-buf slice-link l-pgcur !
    l-text-len l-plen !
    l-plen @ 0> if
      l-plen @ HT-RAW halloc l-libblk !
      slice-buf 8 cells + l-libblk @ l-plen @ hmove-in
      0 l-pi !
      begin l-pi @ l-plen @ < while
        0 l-pj !
        HEAP-SEG seg-base!
        begin
          l-pi @ l-pj @ + l-plen @ <
          l-libblk @ l-pi @ + l-pj @ + es@ 10 <> and
        while 1 l-pj +! repeat
        0 l-gci !
        begin l-gci @ l-pj @ < while
          l-libblk @ l-pi @ + l-gci @ + es@ l-lbuf l-gci @ + c!
          1 l-gci +!
        repeat
        IO-SEG seg-base!
        l-lbuf l-pj @ l-feed
        l-pending drop
        ." ."
        l-perr @ if 0 l-lib? ! 0 l-perr ! then
        l-pi @ l-pj @ + 1+ l-pi !
      repeat
      l-libblk @ hfree 0 l-libblk !
    then
  repeat
  cr
  0 l-src-n ! 0 l-perr ! 0 l-progline ! ;

\ A fresh session may load the precompiled library heap.  The snapshot is a
\ fixed-address copy of the whole heap, so it is only valid when the session
\ has not allocated or defined anything yet; l-fresh? and l-basehp enforce
\ that.  A bad snapshot resets the fresh session before the source fallback.
: l-heap-fail ( -- 0 )
  0 l-lib? !
  l-heap-init-xt @ ?dup if execute then
  0 ;

: l-load-heap-slice ( -- f )
  s-libheap 9 slice-find
  dup 0xffff = if drop 0 exit then
  slice drop
  slice-buf 8 cells + l-hmeta 18 cells move
  l-hmeta @ 0xD1C8 <> if l-heap-fail exit then
  l-hmeta 1 cells + @ l-heap-version <> if l-heap-fail exit then
  l-hmeta 4 cells + @ 0xB000 <> if l-heap-fail exit then
  l-hmeta 5 cells + @ l-basehp @ <> if l-heap-fail exit then
  l-hp @ l-basehp @ <> if l-heap-fail exit then
  l-hmeta 6 cells + @ l-hmeta 7 cells + @ <> if l-heap-fail exit then
  l-hmeta 6 cells + @ 0xFFF8 u> if l-heap-fail exit then
  l-hmeta 12 cells + @ l-symblk @ <> if l-heap-fail exit then
  l-hmeta 13 cells + @ l-varsblk @ <> if l-heap-fail exit then
  l-hmeta 14 cells + @ l-src @ <> if l-heap-fail exit then
  l-hmeta 15 cells + @ l-code @ <> if l-heap-fail exit then
  image-id l-hmeta 17 cells + @ <> if l-heap-fail exit then
  l-hmeta 16 cells + @ <> if l-heap-fail exit then
  l-hmeta 6 cells + @ l-heapleft !
  slice-buf 26 cells + l-sym-n 128 cells move
  0 l-hdst !
  l-heapleft @ 1894 min dup l-hn !
  slice-buf 154 cells + l-hdst @ rot hmove-cells
  l-hn @ l-hdst +!
  l-hn @ l-heapleft @ swap - l-heapleft !
  slice-buf 1 cells + @ l-heapnext !
  begin l-heapleft @ 0> while
    l-heapnext @ 0xffff = if l-heap-fail exit then
    l-heapnext @ 512 > if l-heap-fail exit then
    l-heapnext @ slice drop
    l-heapleft @ 2040 min dup l-hn !
    slice-buf 8 cells + l-hdst @ rot hmove-cells
    l-hn @ l-hdst +!
    l-hn @ l-heapleft @ swap - l-heapleft !
    slice-buf 1 cells + @ l-heapnext !
  repeat
  l-heapnext @ 0xffff <> if l-heap-fail exit then
  l-hmeta 3 cells + @ l-nsym !
  l-hmeta 6 cells + @ l-hp !
  l-hmeta 8 cells + @ l-hused !
  l-hmeta 9 cells + @ l-hf !
  l-hmeta 10 cells + @ l-gcfloor !
  0 l-src-n ! 0 l-perr ! 0 l-progline !
  1 l-lib? !
  -1 ;


create l-hname 76 c, 73 c, 76 c, 65 c, 46 c, 72 c, 69 c, 80 c,
variable l-hfh drop variable l-hcnt drop variable l-hgot drop
variable l-hd drop variable l-hleft drop variable l-hwords drop
variable l-hprev drop
: l-habort ( -- 0 ) l-hfh @ ?dup if sclose drop then l-hprev @ 0 41 bdos drop 0 fat-mounted ! 0 sd-inited ! 0 ;
: l-hread ( n -- f )
  l-hcnt ! 0 l-hgot !
  begin l-hgot @ l-hcnt @ < while
    l-hfh @ slice-buf 8 cells + l-hgot @ + l-hcnt @ l-hgot @ - sread
    dup 0< if drop -1 exit then
    dup 0= if drop -1 exit then
    l-hgot @ + l-hgot !
  repeat 0 ;
: l-hpack ( n -- )
  2/ 0 ?do
    slice-buf 8 cells + i 2* + c@
    slice-buf 8 cells + i 2* 1+ + c@ 8 lshift or
    slice-buf 8 cells + i cells + !
  loop ;
: l-load-heap-fat ( -- f )
  0 l-hfh !
  -1 0 41 bdos l-hprev !
  1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !
  sd-ensure 0<> if l-habort exit then
  l-hname 8 find-out sfind 0<> if l-habort exit then
  l-hname 8 0 sopen dup 0< if drop l-habort exit then
  l-hfh !
  292 l-hread if l-habort exit then
  292 l-hpack
  slice-buf 8 cells + l-hmeta 18 cells move
  l-hmeta @ 0xD1C8 <> if l-habort exit then
  l-hmeta 1 cells + @ l-heap-version <> if l-habort exit then
  l-hmeta 4 cells + @ 0xB000 <> if l-habort exit then
  l-hmeta 5 cells + @ l-basehp @ <> if l-habort exit then
  l-hp @ l-basehp @ <> if l-habort exit then
  l-hmeta 6 cells + @ l-hmeta 7 cells + @ <> if l-habort exit then
  l-hmeta 6 cells + @ 0xFFF8 u> if l-habort exit then
  l-hmeta 12 cells + @ l-symblk @ <> if l-habort exit then
  l-hmeta 13 cells + @ l-varsblk @ <> if l-habort exit then
  l-hmeta 14 cells + @ l-src @ <> if l-habort exit then
  l-hmeta 15 cells + @ l-code @ <> if l-habort exit then
  image-id l-hmeta 17 cells + @ <> if l-habort exit then
  l-hmeta 16 cells + @ <> if l-habort exit then
  slice-buf 8 cells + 18 cells + l-sym-n 128 cells move
  l-hmeta 6 cells + @ l-hleft !
  0 l-hd !
  begin l-hleft @ 0> while
    l-hleft @ 512 min dup l-hwords !
    dup 2* l-hread if l-habort exit then
    2* l-hpack
    slice-buf 8 cells + l-hd @ l-hwords @ hmove-cells
    l-hwords @ l-hd +!
    l-hwords @ l-hleft @ swap - l-hleft !
  repeat
  l-hfh @ sclose drop 0 l-hfh !
  l-hprev @ 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !
  l-hmeta 3 cells + @ l-nsym !
  l-hmeta 6 cells + @ l-hp !
  l-hmeta 8 cells + @ l-hused !
  l-hmeta 9 cells + @ l-hf !
  l-hmeta 10 cells + @ l-gcfloor !
  0 l-src-n ! 0 l-perr ! 0 l-progline ! 1 l-lib? ! -1 ;
: l-load-heap ( -- f )
  l-load-heap-fat if -1 exit then
  l-load-heap-slice ;

\ --- the name of the program and saving it ---
\ The name of the program is the slice it came from or the one it was saved
\ to.  `!save` with no name writes back to it.
: l-set-name ( a n -- )
  12 min dup l-pgnl ! 0 ?do dup i + c@ l-pgname i + c! loop drop ;

\ Copy the text of the buffer into the payload of slice-buf, with an LF after
\ every line.  slice-create has already padded it with LFs.
: l-save-text ( -- )
  0 l-psoff !
  0 l-pgoff !
  begin l-pgoff @ pg-num@ dup 0<> while
    drop
    l-pgoff @ pg-copy nip l-pglen !
    l-pglen @ 0 ?do
      l-lbuf i + c@ slice-buf 8 cells + l-psoff @ + i + c!
    loop
    l-pglen @ l-psoff +!
    l-psoff @ 2040 < if 10 slice-buf 8 cells + l-psoff @ + c! 1 l-psoff +! then
    l-pgoff @ pg-next l-pgoff !
  repeat drop ;

\ Write the buffer into slice n as a TEXT slice named l-pgname.
: l-save ( n -- )
  3 slice-create
  l-pgname l-pgnl @ slice-name!
  l-save-text
  slice-flush ;

\ --- device prefix and the ted launcher ---
\ BF: and SD: are accepted case-insensitively. A bare name keeps the old
\ behavior: BF. -1 means no prefix, 0 BF:, 1 SD:.
: l-dev-prefix ( a n -- a' n' dev )
  dup 3 < if -1 exit then
  over c@ 0x20 or 0x62 =
  2 pick 1+ c@ 0x20 or 0x66 = and
  2 pick 2 + c@ 0x3a = and
  if >r 3 + r> 3 - 0 exit then
  over c@ 0x20 or 0x73 =
  2 pick 1+ c@ 0x20 or 0x64 = and
  2 pick 2 + c@ 0x3a = and
  if >r 3 + r> 3 - 1 exit then
  -1 ;

\ Write the app startup block and run ted. The device is 0 for BF, 1 for SD.
: l-ted-start ( a n dev -- )
  0x9000 seg-base!
  0x2ED7 0x2F00 es!
  0x2F01 es!
  0 0x2F02 es!
  dup 0x2F03 es!
  dup 0 ?do
    over i + c@ 0x2F04 i + es!
  loop 2drop
  0xF000 seg-base!
  s" ted" slice-run ;

\ --- the commands ---
: l-trim ( a n -- a n )
  l-tn ! l-ta !
  begin l-tn @ 0> l-ta @ c@ 32 = and while
    1 l-ta +! -1 l-tn +!
  repeat
  begin l-tn @ 0> l-ta @ l-tn @ + 1- c@ 32 = and while
    -1 l-tn +!
  repeat
  l-ta @ l-tn @ ;

\ Split the command line into the verb and the argument.
: l-split ( a n -- )
  l-an ! l-aa !
  l-aa @ l-an @ l-trim l-an ! l-aa !
  l-aa @ l-cva !
  0 l-vn !
  begin
    l-vn @ l-an @ < l-aa @ l-vn @ + c@ 32 <> and
  while 1 l-vn +! repeat
  l-aa @ l-vn @ + l-an @ l-vn @ - l-trim l-an ! l-aa ! ;

: l-help ( -- )
  cr
  ." !run !list !load !save !copy !delete !rename !edit !renumber" cr
  ." !dir !new !lib !cancel !quit !help" cr
  ." a line with a number is a program line: 10 x = 1" cr ;

: l-named ( -- n )
  l-aa @ l-an @ find dup 0xffff = if
    ." no such slice: " l-aa @ l-an @ type cr
  then ;

: l-cmd-run ( -- )
  l-an @ 0> if
    l-named dup 0xffff = if drop else
      dup l-load drop
      l-aa @ l-an @ l-set-name
      l-run-prog
    then
  else
    l-run-prog
  then ;

: l-cmd-list ( -- )
  l-an @ 0> if
    l-named dup 0xffff = if drop else
      dup l-load drop
      l-aa @ l-an @ l-set-name
      l-list-prog
    then
  else
    l-list-prog
  then ;

: l-cmd-load ( -- )
  l-aa @ l-an @ l-dev-prefix
  dup 1 = if drop 2drop ." ? SD: needs lilasd" cr exit then
  drop
  0 l-dev !
  dup 0= if ." ? a name: !load name" cr 2drop exit then
  l-an ! l-aa !
  l-aa @ l-an @ l-set-name
  l-pgname l-pgnl @ find dup 0xffff = if
    drop ." no such slice: " l-pgname l-pgnl @ type cr exit
  then
  l-load ;

create load-cmd ' l-cmd-load ,

: l-cmd-save ( -- )
  l-aa @ l-an @ l-dev-prefix
  dup 1 = if drop 2drop ." ? SD: needs lilasd" cr exit then
  drop
  l-an ! l-aa !
  0 l-dev !
  l-an @ 12 > if ." ? a slice name is at most 12 characters" cr exit then
  l-an @ 0> if l-aa @ l-an @ l-set-name then
  l-pgnl @ 0= if ." ? a name: !save name" cr exit then
  l-pgname l-pgnl @ find dup 0xffff = if
    drop
    slice-alloc dup 0= if drop ." no free slice" cr exit then
    dup l-save
    dir-add
  else
    l-save
  then
  ." saved " l-pgname l-pgnl @ type cr ;

create save-cmd ' l-cmd-save ,

: l-cmd-rename ( -- )
  l-aa @ l-an @ l-split
  l-vn @ 0= if ." ? !rename from to" cr exit then
  l-an @ 0= if ." ? !rename from to" cr exit then
  l-an @ 12 > if ." ? a slice name is at most 12 characters" cr exit then
  l-cva @ l-vn @ find dup no-link = if
    drop ." no such slice: " l-cva @ l-vn @ type cr exit
  then
  dup slice drop
  l-aa @ l-an @ slice-name!
  slice-flush
  dup dir-remove
  dir-add
  l-pgname l-pgnl @ l-cva @ l-vn @ compare 0= if
    l-aa @ l-an @ l-set-name
  then
  ." renamed" cr ;

create rename-cmd ' l-cmd-rename ,

: l-cmd-copy ( -- ) ." ? copy: load lilasd" cr ;
create copy-cmd ' l-cmd-copy ,

: l-cmd-delete ( -- ) ." ? delete: load lilasd" cr ;
create delete-cmd ' l-cmd-delete ,

: l-cmd-edit ( -- )
  l-aa @ l-an @ l-dev-prefix
  dup 1 = if drop 2drop ." ? SD: needs lilasd" cr exit then
  drop
  0 l-dev !
  dup 0= if
    2drop
    l-pgnl @ 0= if
      0 0 0 l-ted-start exit
    then
    l-pgname l-pgnl @
    over l-aa ! dup l-an !
    0 l-ted-start
    l-cmd-load
    exit
  then
  dup 12 > if ." ? a slice name is at most 12 characters" cr 2drop exit then
  over l-aa ! dup l-an !
  0 l-ted-start
  l-cmd-load ;

create edit-cmd ' l-cmd-edit ,

: l-cmd-renumber ( -- )
  10 l-pgnum !
  0 l-pgoff !
  begin l-pgoff @ pg-num@ dup 0<> while
    drop
    l-pgnum @ l-pgoff @ pg-addr hset
    l-pgnum @ 10 + l-pgnum !
    l-pgoff @ pg-next l-pgoff !
  repeat drop
  ." renumbered" cr ;

: l-cmd-new ( -- ) pg-clear 0 l-pgnl ! ;
: l-cmd-lib ( -- )
  l-lib? @ if ." library is loaded" cr exit then
  ." Loading lila-lib" cr
  l-fresh? @ if l-load-heap if ." library loaded" cr exit then then
  l-lib
  l-lib? @ if ." library loaded" cr then ;
: l-cmd-cancel ( -- ) 0 l-src-n ! 0 l-perr ! ." cancelled" cr ;
: l-cmd-quit ( -- ) 1 l-quit ! ;

: l-command0 ( -- )
  l-lbuf 1+ l-got @ 1- l-split
  l-vn @ 0= if l-help exit then
  l-cva @ l-vn @ s-run 3 compare 0= if l-cmd-run exit then
  l-cva @ l-vn @ s-list 4 compare 0= if l-cmd-list exit then
  l-cva @ l-vn @ s-load 4 compare 0= if load-cmd @ execute exit then
  l-cva @ l-vn @ s-save 4 compare 0= if save-cmd @ execute exit then
  l-cva @ l-vn @ s-copy 4 compare 0= if copy-cmd @ execute exit then
  l-cva @ l-vn @ s-delete 6 compare 0= if delete-cmd @ execute exit then
  l-cva @ l-vn @ s-rename 6 compare 0= if rename-cmd @ execute exit then
  l-cva @ l-vn @ s-edit 4 compare 0= if edit-cmd @ execute exit then
  l-cva @ l-vn @ s-renum 8 compare 0= if l-cmd-renumber exit then
  l-cva @ l-vn @ s-dir 3 compare 0= if dir exit then
  l-cva @ l-vn @ s-help 4 compare 0= if l-help exit then
  l-cva @ l-vn @ s-new 3 compare 0= if l-cmd-new exit then
  l-cva @ l-vn @ s-libcmd 3 compare 0= if l-cmd-lib exit then
  l-cva @ l-vn @ s-cancel 6 compare 0= if l-cmd-cancel exit then
  l-cva @ l-vn @ s-quit 4 compare 0= if l-cmd-quit exit then
  ." ? " l-cva @ l-vn @ type cr ;

: l-command ( -- ) ['] l-command0 catch ?dup if l-err then ;

\ A line that starts with a number is a program line: 10 x = 1 inserts or
\ replaces line 10, and a line of just the number deletes it.
: l-edit ( -- )
  0 l-pi !
  0 l-pgnum !
  begin
    l-pi @ l-got @ <
    l-lbuf l-pi @ + c@ l-digit? and
  while
    l-pgnum @ 10 * l-lbuf l-pi @ + c@ 48 - + l-pgnum !
    1 l-pi +!
  repeat
  l-pgnum @ 0= if ." ? a line number first" cr exit then
  l-pi @ l-got @ < if
    l-lbuf l-pi @ + c@ 32 <> if ." ? a space after the line number" cr exit then
  then
  begin
    l-pi @ l-got @ < l-lbuf l-pi @ + c@ 32 = and
  while 1 l-pi +! repeat
  l-pgnum @ l-lbuf l-pi @ + l-got @ l-pi @ - pg-put ;

\ A command, a numbered line, or LILA.  The flag says whether the line
\ goes to the compiler.
: l-dispatch ( -- f )
  l-got @ 0= if false exit then
  l-lbuf c@ 33 = if l-command false exit then
  l-lbuf c@ l-digit? if l-edit false exit then
  l-lbuf l-got @ l-feed true ;

\ The natives are globals of the session: `next`, `pairs`, `ipairs` and
\ `nexti` are values, so a program can pass them around, and a program that
\ assigns one of the names shadows the native with a value of its own.
: l-native-store ( a n id -- )
  l-nid ! l-slot >r
  0 l-nid @ 6 r> v-store ;

: l-native-globals ( -- )
  s-next 4 1 l-native-store
  s-pairs 5 2 l-native-store
  s-ipairs 6 3 l-native-store
  s-nexti 5 4 l-native-store
  s-log 3 5 l-native-store
  s-substr 6 6 l-native-store
  s-far 3 7 l-native-store
  s-peek 4 8 l-native-store
  s-poke 4 9 l-native-store
  s-ptr 3 10 l-native-store
  s-forth 5 11 l-native-store
  s-ferr 8 12 l-native-store
  s-type 4 13 l-native-store
  s-tostr 8 14 l-native-store
  s-tonum 8 15 l-native-store
  s-error 5 16 l-native-store
  s-assert 6 17 l-native-store
  s-floor 5 18 l-native-store
  s-ufloat 8 19 l-native-store
  s-ubyte 5 20 l-native-store
  s-uchar 5 21 l-native-store ;

\ Reset the heap and the session blocks.  Called at session start and again
\ when a bad library snapshot has already touched the heap.
: l-heap-init ( -- )
  0 l-nsym ! 0 l-src-n ! 0 l-pn !
  0 l-progline ! 0 l-perr ! 0 l-pgnl !
  h-init
  l-sym-init
  l-tnames-init
  l-vars-init
  l-buffers-init
  l-native-globals
  pg-init
  l-hp @ l-basehp !
  0 l-lib? ! ;
' l-heap-init l-heap-init-xt !

\ The session itself: the tables and the strings live as long as the session
\ does.  The heap is empty at the start of a session, and the tables and the
\ strings of the last session are gone with it.  A board without RAM in the
\ heap segment cannot have tables or strings at all.
: l-session ( -- )
  decimal
  h-probe 0= if -35 l-err exit then
  l-heap-init
  -1 l-fresh? !
  0 l-quit !
  ." Lila ready." cr
  begin
    l-prompt
    l-read
    l-got @ 0= if
      \ an empty line is not a quit: a pending statement is -23 and stays
      l-src-n @ 0> if -23 l-err then
    else
      l-dispatch if l-pending drop then
    then
    0 l-fresh? !
    l-quit @ if
      l-pg @ 0<> if l-pg @ hfree 0 l-pg ! then
      ." Lila ended. Type lila to start again." cr
      exit
    then
  again ;

\ --- the flag of the collector ---
\ The collector is part of the profile, but it can be turned off.  The
\ flag is set at the DeepForth prompt before a session starts:
\   lila-gc off      the heap grows, nothing is reclaimed
\   lila-gc on       the collector runs between the statements
\ The word takes the name of the flag and runs it, so `on` and `off` are
\ the two names and `true` and `false` work as well.  The flag stays as
\ it is until it is set again.
: on ( -- ) -1 ;
: off ( -- ) 0 ;
: lila-gc ( -- )
  bl word
  dup @
  dup 0= if drop drop exit then
  swap 1+ swap
  evaluate
  l-gc? ! ;

\ The collector is on by default, and the heap starts empty.  The two
\ numbers that say when it runs are three quarters of the segment and a
\ quarter of it again.
-1 l-gc? !
49152 l-gcthresh !
16384 l-gcgrow !
1024 l-cblimit !
h-init

: lila ( -- )
  cr
  l-session ;

cr
