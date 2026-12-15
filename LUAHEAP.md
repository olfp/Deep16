# LUAHEAP — a heap for the native LILA profile

*Status: E1, E2, E3 and E5 are done (2026-11-28 and 2026-11-29) — the
allocator, the growing tables, the strings and the collector are in
`lila/native/lila-native.fth`, and the tests are in
`tests/native-lila-heap.test.js` and `tests/native-lila-noram.test.js`. The
documentation sweep (E4) came with E1, E2 and E3. The decisions in §8 were
taken on the same day; §4.1 and §5.3 record what the implementation turned
out to need.*

## 1. The problem

Before the heap, the native LILA profile (`lila/native/lila-native.fth`) had
none. Everything it needed was a static pool, reserved when the compiler was
loaded:

| pool | size | the limit it imposes |
|---|---|---|
| `l-arena` (string literals) | 500 cells | `-7` when it is full |
| `l-rstr` (concatenations) | 200 cells | `-11` when it is full |
| `l-tslot` (table slots) | 448 cells = 8 tables × 8 slots × 7 cells | `-32` (a ninth table), `-31` (a ninth entry) |
| `l-code` (bytecode) | 1,024 cells | the token cap |
| `l-sym` / `l-vars` | 256 / 48 cells | `-6` (a seventeenth name) |

The table bounds are the ones that bite: **eight tables, eight entries each** is
less than a first non-trivial program needs. The point of this plan is a heap,
so that a table grows until the memory runs out and no further. The table pool
is gone as of E2 (§4.2) and the string pools are gone as of E3 (§4.3): the
strings live in the heap as well, and `-7` and `-11` are gone with them.

The archived host prototype did not have this problem: it allocated strings,
table headers, bucket arrays, frames and closures with `allocate` and
reclaimed them
with a conservative mark-sweep collector (`archive/lila-host/gc.fs`). DeepForth has neither
`allocate` nor `sp@` (`lila/VIOLATIONS.md` items 1 and 4), so the native
profile cannot simply copy the archived host prototype's design.

## 2. The target

**D16nano** is the `D16D` + `D16SEG` build — the `D16BOARD` define that
`scripts/make_image.mjs:122` derives. It is the only live target; the flat
model is archived (`MEMLAYOUT.md:19,35-45`). The live board carries
HyperRAM/PSRAM: the boot probes for it (`asm/forth_nano.asm:581-591`) and,
finding it, puts the dictionary at `dict_free`, the ceiling at `0xEF80` and
the data stack top at `0xF000` (`asm/forth_nano.asm:592-606`).

Measured on the image `tests/native-lila-harness.js` boots. That image is
assembled with `{D16D, CONSOLE_MIRROR}`; assembling the board's define set
(`D16NANO` + `D16SEG` + `D16D` + FPU) gives the same `dict_free` and the same
ceiling, so the figures below are the board's:

| | value |
|---|---|
| dictionary base (`dict_free`) | `0x3FBA` |
| dictionary ceiling | `0xEF80` |
| data stack top (`sp0_base`) | `0xF000` |
| the gap the dictionary and the data stack share | **44,998 cells** |
| `here` after the boot | `0x6EA7` |
| `here` after `s" lila" need` | `0x91B0` before the heap, `0x91C2` with it, `0x9561` with the collector, `0x9B54` with the language batch, `0xA073` with the value stack batch, `0xA672` with the operators batch, `0xBC5A` with the functions batch, `0xBF17` with the numeric `for` batch, `0xC9DD` with the multiple values batch, `0xD2AB` with the globals batch, `0xD2B2` with the nested assignment batch, `0xD821` with the generic `for` batch, `0xD9F1` with the table constructors batch, `0xE21A` with the source buffers batch, `0xE865` with the environment batch, `0xEB27` with the closures batch, `0xEB50` with the session batch, `0xECE6` with the library batch, `0xEF1D` with the device batch, `0xE830` with the heap-name batch, `0xD2AB` with the buffer/editor batch, **`0xD8DE` with the protected-call batch** |
| free cells after the compiler is loaded | 23,998 after E3, 23,071 after E5, 21,556 after the language batch, 20,237 after the value stack batch, 18,702 after the operators batch, 13,094 after the functions batch, 12,393 after the numeric `for` batch, 9,635 after the multiple values batch, 7,381 after the globals batch, 7,374 after the nested assignment batch, 5,983 after the generic `for` batch, 5,519 after the table constructors batch, 3,430 after the source buffers batch, 1,819 after the environment batch, 1,113 after the closures batch, 1,072 after the session batch, 666 after the library batch, 99 after the device batch, 1,872 after the heap-name batch, 7,381 with the buffer/editor batch, **5,794 with the protected-call batch** |

> The E3 and E5 figures were measured before the kernel grew by 926 cells
> (the quick-win words of `forth/start.fth` and `screens/flash/essentials.fth`,
> and the staged BDOS chapter).
> They are kept as they were measured; the last column is the current tree.
> The kernel grows from time to time, and the figures of this table move with
> it; the last column was measured at the protected-call batch (B16): the names
> moved to a 1,924-cell raw block, the values to a 384-cell `HT-ENV` block,
> the source and bytecode to `HT-RAW` blocks, and the dictionary has 5,794
> cells free after the load. The protected-call records are six fixed arrays
> of eight cells; they save no heap pointer of their own, because the caller's
> frame is still below the protected call on the value stack.

> The prose in `MEMLAYOUT.md`, `MEMMAP.md`, `HARDWARE.md` and `MEMFIXPLAN.md`
> said `dict_free = 0x3FC4`. The assembled value is `0x3FBA`, ten words lower
> (the phase-5b relocation moved the keyboard block out of the way); those
> documents have been corrected. This file uses the assembled value.

The data stack really is in the same segment as the dictionary: the kernel
sets `DS = 0x1000` and `SS = 0x2000` (`asm/forth_nano.asm:136-139`), but the
stack lives in **DS** — a push lands at `DS:0xEFFE`, not in `SS`
(`sp0_base = 0xF000`, and `MEMFIXPLAN.md:23-25` is wrong about this). The
dictionary grows up from `0x3FBA`, the stack grows down from `0xF000`, and
they meet in the 44,998 cells between.

## 3. What was measured, and what it decides

Measured with the simulator (`tests/native-lila-harness.js`), on the layout
above:

| measurement | value |
|---|---|
| peak data-stack depth during the boot | **15 cells** |
| peak data-stack depth while loading the compiler | **15 cells** |
| peak data-stack depth during an 8-entry table program | **12 cells** |
| cost of one LILA line (compile + run) | **~41 k steps** |
| cost of creating a table | ~54 k steps |
| cost of an insert | ~95 k steps |
| cost of a lookup of the first key | ~89 k steps |
| cost of a lookup of the last key of a 100-entry table | ~260 k steps |
| cost of one scanned slot | ~1.7 k steps |
| cost of an empty collection | ~22 k steps |
| cost of the sweep, per block in the heap | ~3.8 k steps |
| cost of the mark, per occupied table slot | ~4.0 k steps |

The first three rows are the stack; the rest are the steps the simulator
counts. A line is compiled and run in one go, so its ~41 k steps are mostly
the work of the Forth compiler itself; the table costs are on top of that.

Three consequences:

1. **The stack needs tens of cells, not 24,016.** Give it 1,000 (67× the
   measured peak, and enough for the kernel's `1000 deep` test) and the rest
   of the gap — about 23,000 cells — is the heap's or the dictionary's.
2. **Hashing is not needed yet.** The archived host prototype hashed because
   its per-operation cost
   is negligible. Here a lookup scans the slots at ~1.7 k steps each, so a
   lookup in a table of a thousand entries costs ~1.7 M steps — forty lines.
   That is worth a hash eventually, but the tables on the device are small (a
   table of a thousand entries takes 7,000 cells of the 65,536), and the linear
   scan needs no rehash on delete and much less code.
3. **The per-line cost dominates the heap.** Any heap access that costs a few
   hundred steps is invisible next to a 41 k-step line. That is what makes the
   slower, segment-relative heap of §5 affordable.

## 4. The design

### 4.1 The heap

A cell-granular allocator with a bump pointer and a free list. The heap lives
in **segment `0xB000`** — the whole segment, 65,536 cells (§5.4). Its
metadata (the bump pointer, the free-list head) are ordinary Forth variables
in DS; the *blocks* live in the segment.

- `halloc ( cells type -- payload )` — bump, or the first free block that fits;
- `hfree ( payload -- )` — return a block to the free list;
- `hget ( addr -- x )`, `hset ( x addr -- )` — the access path (§5.3);
- `hmove ( src dst n -- )`, `hfill ( addr n x -- )` — bulk operations;
- `h-init ( -- )` — the session reset (`lila` restarts).

An address is the 16-bit offset inside the segment. The value ABI has no room
for a segment number, so the segment is implicit: every access goes through
the heap's own segment (§5.3).

Every object carries the archived host prototype's four-cell header,
`[next][size][mark][type]`
(`archive/lila-host/gc.fs:9-12`), so the object list is already there and a collector can
be added later without changing the representation. `mark` is unused until
then; the heap keeps the object list anyway, because a free list needs the
size and the link. The type cell says what a block is: `1` a table, `2` a slot
array, `3` a string, `0` a free block.

**What E5 changed.** The collector of §4.4 needs to walk every block of the
heap, and the object list of E1 was not enough for that: it held the *live*
blocks only, and a free block was not on it. The list is therefore gone, and
the blocks **tile the room from 0 to the bump pointer** instead: the next
block is at the end of this one, so the heap can be walked by address. The
first cell of the header, which held the link of the object list, is free
now; a free block keeps the link of the free list in the first cell of its
payload. The header is still four cells, and still the archived host
prototype's header, so the
representation did not change — only the way the blocks are linked.

**No kernel word was needed.** §5.2 assumed that the heap would need a new
`seg@`/`seg!` primitive pair, because `LDS`/`STS` address memory through a
*two-bit* segment field and so cannot name an arbitrary segment. But `ES` is
one of the four they can name, and `seg-base!` (`asm/forth_nano.asm:10796`)
points `ES` at **any** segment. The access layer is therefore plain Forth:

```forth
0xB000 constant HEAP-SEG
0xF000 constant IO-SEG
: hget ( addr -- x ) HEAP-SEG seg-base! es@ IO-SEG seg-base! ;
: hset ( x addr -- ) HEAP-SEG seg-base! es! IO-SEG seg-base! ;
```

`es@` and `es!` are the kernel's own words (`asm/forth_nano.asm:10873-10913`),
so the heap costs no kernel code at all — which matters, because the board's
logic budget has 127 cells to spare (§5.2) and the FPU fix of §5.3 had to
find its room in the system chapter.

The bulk words (`hmove`, `hfill`) point `ES` at the heap once for the whole
loop instead of twice per cell: a table that grows copies hundreds of cells,
and the segment change costs as much as the copy. Nothing inside those loops
throws, so `ES` cannot be left pointing at the heap.

**Why a heap and a collector.** Growth needs *allocate a bigger slot array*
and *free the old one*, and the old array belongs to exactly one table, so an
explicit free is safe. What is *not* safe is freeing a table when it is
dropped: `a = b` aliases one table under two names, so freeing on overwrite
would free a live table. A dropped table therefore **leaks its four-cell
header** until a collector says otherwise — and the collector of §4.4 is now
there: it reclaims the blocks that nothing points at, and the archived host
prototype's
non-moving mark-sweep (`archive/lila-host/gc.fs`) ports directly: stable addresses, no
pointer fix-ups, and the tagged `(value1 value2 tag)` ABI untouched. The
collector is **optional** (`lila-gc off`), because a program that knows what
it drops may want the heap to grow without a sweep.

### 4.2 Growing tables

The table value stays `(address, 0, tag 4)`, but the address is now the
*payload* of a heap block, and the block carries the archived host prototype's
four-cell header:

```
header:  [ next ][ size ][ mark ][ type ]                   4 cells
payload: [ capacity ][ slots ][ count ][ flags ]            4 cells
slot:    [ k1 ][ k2 ][ ktag ][ v1 ][ v2 ][ vtag ][ occupied ] 7 cells
```

- `op-tnew` allocates a table block and an initial slot array of eight slots.
  The value of a table is the payload address of the table block, so a table
  value and a slot array address are both plain heap offsets.
- `op-tget` reads the payload to find the slots.
- `op-tset` inserts; when the table is 75 % full it **grows**: allocate twice
  the capacity, copy the occupied slots, free the old array. The 75 % threshold
  is the archived host prototype's (`archive/lila-host/hash.fs:173`). The capacity starts at eight slots and
  doubles: the seventh entry grows the table to sixteen slots, the thirteenth
  to thirty-two.
- Assigning nil clears the `occupied` flag. The archived host prototype rebuilt
  the whole
  bucket array on a delete (`archive/lila-host/hash.fs:139-154`) because open addressing
  breaks its probe chains; a linear scan has no chains, so the native side
  does not rebuild.
- `t-find`, `t-free` and `t-border` walk the capacity instead of a constant.
- `create l-tslot 448 allot` goes away.
- `-31` (table full) and `-32` (too many tables) disappear; the limit becomes
  the heap, and two new error codes report it: **`-34`** (the heap is full)
  and **`-35`** (the segment has no RAM at all).

**Only the occupied flags of a fresh slot array are cleared.** The heap hands
out memory that was used before, so a new slot array holds the keys and the
values of an older table — but a slot whose flag is clear is never read, and
the key and the value of a slot are written when the slot is taken. Clearing
the eight flags of a new table instead of its 56 cells is seven times less
work, and a table that grows clears the flags of the new array before it
copies the old slots over it.

**What still limits a session.** The heap holds about 960 tables, but the
symbol table of the profile holds sixteen names, so a *named* table is still
bounded by that (`-6` for the seventeenth name). The bound that bit before —
eight entries per table — is gone.

### 4.3 Strings (the same heap)

The two arenas (`l-arena` 500, `l-rstr` 200 cells) moved onto the same heap in
E3: a literal allocates an object, a concatenation allocates an object, and
`-7` and `-11` disappeared with them. A string value is `(bytes, length,
tag 3)`, which is exactly the shape a heap object wants.

The shape of a string in the heap:

```
header:  [ next ][ size ][ mark ][ type ]                   4 cells
payload: [ length ][ bytes ... ]                       1 + n cells
```

- The value of a string is the address of the bytes and their length, as in
  the archived host prototype
  (`archive/lila-host/value.fs`), so the bytes are one cell past the length.
- The bytecode operand is the address of the *payload*, so the runtime reads
  the length from the first cell of the block. A second operand cell would
  not fit: the bytecode buffer is 1,024 cells and the token cap is 256.
- The literal is compiled in two passes: the first counts the decoded bytes,
  the second writes them, so the block is exactly the size of the string.
- The kernel's `type` and `compare` read the dictionary and cannot reach the
  heap, so the profile prints and compares the bytes itself (`h-print`,
  `h-compare`).
- A concatenation needs two strings. The archived host prototype raised
  "cannot concatenate
  these values" for anything else, and the native profile says **`-36`**. The
  old profile had no type check at all: it copied whatever the two operands
  pointed at, so a concatenation of a number and a string produced garbage.
- The two arenas are gone, so the compiler *shrank* by 530 cells: 700 cells of
  pool against 170 cells of new code.

### 4.4 The collector (E5)

The collector is the archived host prototype's mark and sweep with three
changes — the first two
were planned, the third was not:

- `sp@` does not exist; the live stack range is `depth` cells below
  `sp0_base`, so the scan would need one new kernel word (`sp-base`) — **not
  needed**: the collector runs at a *statement boundary*, where the value stack
  is empty, so the roots are known exactly;
- `defer` does not exist (`lila/VIOLATIONS.md` item 2), so the object-type
  dispatch is nested `if`s on the type cell — as planned;
- the archived host prototype's `gc-mark-cell` walks the whole object list for every candidate
  cell — O(objects × stack cells) — **not needed**: the mark is *precise*, so
  a candidate is marked in O(1).

**Where it runs.** The compiler emits a collection point after every
statement (the opcode `COLLECT`, 30), the same place the archived host
prototype emitted
`lila-gc-maybe` after every statement (`archive/lila-host/compiler.fs:2032`). The
value stack is empty there, so nothing that is still in use can be lost. A
collection point inside a loop body is emitted for every iteration of the
loop.

**The roots.** The globals of the session (128 names, three cells each, in the
`HT-ENV` block `l-varsblk`), the pending source (`l-src`, `HT-RAW`), the
bytecode of the line (`l-code`, `HT-RAW`), the string literals of the line that is running,
the code blocks that the line defines and the chain of the frames of the
calls. The literals live in the bytecode as the operand of `PUSHS`, so the
bytecode is walked with a table of the opcode sizes — one entry per opcode, 60
of them. The frames live on the value stack, and the collector walks them
from the innermost out: every frame holds the code block of the function that
runs and its locals.

The values of the VM live in the profile's own stack (`l-vstk`, 384 cells),
not on the Forth data stack, so the collector does not have to look at the
Forth stack at all: the stack is empty where the collector runs, and the
compiler's own temporaries are gone long before that.

**The mark.** A value says what it points at: a string (tag 3) at its bytes,
a table (tag 4) at its payload, a function (tag 6) at its code block. A block
that is marked already is left alone,
which is what keeps a table that holds itself from running in circles. A
table that is marked has its slot array marked and its *occupied* slots
scanned — a key and a value each — so a deleted key does not keep its value
alive. A table may hold a table, so the state of the table that is marked is
kept on the return stack while its slots are walked.

**The sweep.** The heap is walked by address (§4.1): the blocks tile the room
from 0 to the bump pointer, so the next block is at the end of this one. A
block that was not marked goes back to the free list, the others lose their
mark. Two free blocks that follow each other are **merged into one** — the
room of a heap that is used again has to stay in one piece, or the strings
that grow in a loop never fit again and the heap fills up anyway.

**When it runs.** When the cells in use reach 75 % of the segment (49,152 of
65,536), the same threshold as the table growth. A quarter of the segment
(16,384 cells) has to be used again before the next collection, so a heap
that is full of live data is not swept again and again. The cells in use are
counted **unsigned**: a heap of more than 32 K cells has a negative number in
a signed cell.

**The flag.** `lila-gc off` and `lila-gc on` at the DeepForth prompt, before a
session. A session now starts with a **1,924-cell raw block** for the 128
global names. It is a root of the collector and is not scanned: it holds
bytes, not values. The global values live in an **`HT-ENV` block**
(`l-varsblk`, 384 cells); `v-load` and `v-store` switch to the heap segment
for each access, and `gc-mark-globals` marks the block, so the collector
scans the values.

The collector is **on** by default; the flag makes it optional. The
word takes the name of the flag and runs it, so `true` and `false` work as
well.

**What it costs**, measured on the simulator: an empty collection is ~22 k
steps, the sweep is ~3.8 k steps per block in the heap and the mark is ~4.0 k
steps per occupied table slot. A collection over a heap with a hundred-entry
table costs ~465 k steps, about ten lines. The collector itself is 927
dictionary cells and one opcode.

**What it does not do.** The mark is precise, so it sees only what a global,
a table slot, the bytecode or a frame of the value stack points at. A value
that is only on the data stack when the collection happens would be lost — but
the stack is empty at a statement boundary, so there is no such value. The
collector does not run
while a line is *compiled*, so the literals of a line that fails to compile
stay in the heap until the next collection.

## 5. Where should the heap live?

Two candidates: **inside the DS gap** (the 24,016 free cells) or **in a
segment of its own**. The exploration below says the hardware allows the
second one without touching the RTL, the ISA, the loader or the bitstream —
but it is not free of consequences.

### 5.1 The two candidates

| | A: in the DS gap | B: its own segment |
|---|---|---|
| size | ~23,000 cells (24,016 minus the stack's 1,000) | **65,536 cells — the whole of `0xB000`** (physical `0xB0000`–`0xBFFFF`) |
| access | plain `@` / `!` — the fastest path there is | segment-relative: ES must point at the heap |
| new kernel code | none | none — `seg-base!` + `es@`/`es!` reach it from Forth (§5.2) |
| what it leaves to the dictionary | ~23,000 cells | the whole 44,998-cell gap minus the stack |
| BSRAM-only builds | works | no RAM there — the heap must be optional |
| loader, image, FPGA | untouched | untouched (see §5.2) |

### 5.2 What the hardware allows

- **The RAM is there.** On the PSRAM board every normal fetch, load and store
  goes to the PSRAM bridge (`rtl/deep16_top.sv:525-591`,
  `rtl/psram/deep16_psram_mem.sv:436-532`); the local block RAM is only the
  packed image (`rtl/deep16_top.sv:115-121`). The CPU window is 1 Mi words
  (`MEMMAP.md:21-32`), so segment `0xB000` is ordinary writable PSRAM. **No
  RTL change.**
- **The ISA is enough, and so is the kernel.** `MVS` writes any segment
  register (`MVS ES, R1`) and reads one back (`MVS R7, ES`), and
  `LDS`/`STS` address memory through a segment register — but their segment
  field is **two bits** (`js/deep16_assembler.js:1166-1168`,
  `book/anhang.md:158-159`): they reach only CS, DS, SS and ES, never an
  arbitrary segment such as `0xB000`. `ES` is one of the four, and the
  kernel's `seg-base!` (`asm/forth_nano.asm:10796`) points it at **any**
  segment, so the heap needs no new primitive: `seg-base!` + `es@`/`es!`
  reach `0xB000` from Forth. **No ISA change and no kernel change.**
  (one `LDI` reaches `0x0000–0x7FFF` and `0xB000` is two words —
  `LDI 0x5800; MOV R0, R0 << 1` — but a Forth literal is a full 16-bit word,
  so the Forth side does not care.)
- **The loader does not need to know.** A heap that the allocator initializes
  at runtime needs no image content and no table entry. A heap that the
  *loader* staged would need one: the format-2 chapter table is **exactly
  full** — 18 entries of 3 words in a 64-word header (`rtl/flash/flash_boot.sv:44`,
  `MAX_ENTRIES = 18`), and the generated table already has 18
  (`scripts/make_image.mjs:474-493`: 2 + 9 BDOS windows + 4 header ranges + 3
  high cells; `MEMFIXPLAN.md:615-622` calls it "the header capacity"). A
  nineteenth entry does not fit. The
  table's fields are also narrow: the segment is 4 bits
  (`ent_seg <= f_rdata[15:12]`, `rtl/flash/flash_boot.sv:309`) and the count
  is 12 bits (`:80`), so a copy is at most 4,095 words and only segments
  `0x0`–`0xF` are expressible — `0xB000` is, an arbitrary segment is not.
  **The flat payload is also fixed** at 28,672 words
  (`rtl/flash/flash_boot.sv:40`), so the image cannot grow without a format
  change.
- **The bitstream does not change.** A runtime-only heap adds no RTL, so the
  FPGA budget is untouched — which matters, because the tile build is at
  **4,320 / 4,320 CLS** (no margin) and 8,513 / 8,640 logic
  (`MEMFIXPLAN.md:615-622`). A loader-format change would need a fresh fit.
- **There is room in the flat image for the kernel code.** The assembled image
  has ~7,600 words in runs of 32 or more that are still fill or zero; some of
  those runs are reserved (the showcase menu's fill gaps, the PS/2 layout
  tables). The largest usable ones are `0x19FA`–`0x1E87` (1,166 words) and
  `0x699C`–`0x6FFF` (1,636, partly the PS/2 tables). The runs at `0x2E05`,
  `0x40E8`, `0x67D5`, `0x5FE3`, `0x688B`, `0x6A85` and `0x52C0` are spoken
  for: they are the phase-4a sources for the BDOS and system chapters.
- **PSRAM powers up undefined.** Nothing in the controller clears the array
  (`rtl/psram/psram_controller.v` has an initialization delay and no sweep)
  and the loader copies only what the image holds. The allocator must write
  its own metadata, and every block it hands out must be initialized before
  it is read: a fresh slot array has its occupied flags cleared, so the stale
  keys and values the array may hold are never looked at.

### 5.3 What the segment costs

- **ES is the I/O segment.** The kernel sets `ES = 0xF000` at boot
  (`asm/forth_nano.asm:155-157`) and the console and the SD driver need it.
  A heap access in ES means pointing ES at the heap and putting it back: the
  profile's `hget`/`hset` do that around every access, and the bulk words do
  it around the whole loop. The kernel's REPL puts `ES` back at the start of
  every line anyway (`asm/forth_nano.asm:1538-1541`), so a line that changed
  it does no harm.
- **The FPU's far-return stub needed a fix.** `fpu_sys_f2i_ret`
  (`asm/ill_block.asm`) read the saved return PC from `ES:0x2F36` — the
  kernel's cell — but it took whatever ES the caller had left. The `i2f` stub
  already pointed ES at segment 0 itself; the `f2i` stub now does the same.
  Without it, a float-to-integer conversion reads the return PC from the wrong
  segment: ES is the I/O window (`0xF000`) after a heap access, and the heap
  points it at `0xB000` while it copies a slot array.
  The stub is still **nine words** long: it reuses R2 (which already holds the
  far-return segment 0) to point ES at segment 0 and addresses the kernel cell
  through R0 instead of R3. It cannot grow — the chapter is staged into the
  flat image at `0x4A00` + offset, and the showcase menu's code starts at flat
  `0x4EB0` (chapter offset `0x4B0`), so the last word of the far-return stubs
  has to stay at offset `0x4AF`, the end of the hole the dispatch helpers use
  (`asm/ill_block.asm:460-466`).
- **There is no ES-relative bulk move.** `move`, `cmove` and `fill` are
  DS-relative; copying a slot array or a string inside the heap needs a new
  word (`hmove` above).
- **Every cell access becomes a call.** The LILA VM reads and writes slot
  cells with `@` and `!` today. With the heap elsewhere, each of those
  becomes `hget`/`hset`, and an `hget` is three kernel calls (`seg-base!`,
  `es@`, `seg-base!`). At ~300 steps per access and ~4 accesses per scanned
  slot, a 1,000-entry scan is ~1.7 M steps — forty lines (§3). That is
  affordable, but it is not free, and it is what makes a hash worth having
  for the big tables.
- **A pointer is one 16-bit cell.** The value ABI has no room for a segment
  number, so the heap must live in one known segment and every access must go
  through the heap's segment. A heap that spanned two segments would not fit
  the ABI at all.
- **Only the PSRAM board has the RAM.** A BSRAM build has 16,384 or 24,576
  words of block RAM and reads fill outside it
  (`rtl/deep16_top.sv:104-149,485-520`); the heap has to be refused or
  emulated there. The profile refuses it: the session probes the segment
  (writes `0x55AA` at its last cell and reads it back) and reports `-35` when
  the RAM is not there.

### 5.4 The decision

**The heap goes straight into segment `0xB000`, the whole segment: 65,536
cells.** The access layer (`hget`, `hset`, `hmove`, `hfill`) is its only
interface, so the LILA VM never knows where the heap lives — and the access
layer is plain Forth, with no new kernel word (§4.1).

- **The dictionary keeps the whole gap.** With the heap out of DS, the
  dictionary and the data stack no longer compete for the same 44,998 cells.
  The dictionary is the other thing that will grow — functions, closures,
  frames and a standard library will take the compiler well past its present
  10,774 cells — and it can only grow inside that gap.
- **The segment is free.** `0x2000` (Pac-Man), `0x5000` (Flappy), `0x0600`
  (Frogger), `0x7000` (Pole) and `0x8000` (the BDOS directory buffer) are
  taken (`MEMFIXPLAN.md:20-22`), `0x9000` and `0xA000` are documented as the
  candidates for moving ILL and FloatLib into segments of their own
  (`MEMFIXPLAN.md:94-96`), and `0xF000` is the I/O window the kernel points
  ES at. `0xB000`–`0xE000` are free.
- **The cost is the access path.** Every cell access becomes a kernel call
  (§5.3): ~1.7 M steps for a 1,000-entry scan, forty lines (§3). Affordable,
  and the reason a linear scan still beats hashing for the small tables the
  device can hold.
- **A BSRAM-only build has no RAM at `0xB000`** (§5.3); the heap has to be
  refused or emulated there. The native profile's target is the PSRAM
  D16nano.
- The heap is **not** in the image and **not** in the loader's chapter table:
  the allocator initializes it at runtime (§5.2).

## 6. The stages

One commit each, on the branch `exp/heap`, merged into `main` by pull request
#4 (`a767d37` the heap and the tables, `c80c0be` the strings, `fdb2172` the
collector).

| stage | work | acceptance | state |
|---|---|---|---|
| **E0** | the measurements of §3, re-run and recorded | this file | done |
| **E1** | the allocator and its access layer on segment `0xB000`, plus `tests/native-lila-heap.test.js` and `tests/native-lila-noram.test.js`: alloc, free, reuse, split, reset, exhaustion, a segment without RAM | the free list returns blocks; exhaustion is a clean error (`-34`); a board without RAM is refused (`-35`); the data stack is back at depth 0; the console still works (ES is restored) | done |
| **E2** | growing tables (§4.2): the header, growth at 75 %, delete and reinsert, identity semantics, the nested-read and nested-assignment rules unchanged | a 20-entry table and twelve tables work; the 19 parity programs still match `lua5.4` 5.4.8; the `-31`/`-32` tests become growth tests | done |
| **E3** | strings on the heap (§4.3) | `-7` and `-11` are gone; the string programs still match | done |
| **E4** | the verdict and the documentation, which came with E1, E2 and E3: `LILASTATUS`, `lila/LILANATIVE.md`, `lila/native/README.md`, `LUAPARITY`, and the budget figures re-measured | the numbers in the docs match the board | done |
| **E5** | the collector (§4.4): the collection point after every statement, the precise mark, the sweep by address with the merging of free blocks, and the flag `lila-gc off`/`on` | a dropped table is reclaimed; a table that is in use stays; what a table holds stays; the loop that grows a string runs with the collector on and reports `-34` with it off | done |

### 6.1 What E1, E2, E3 and E5 changed

- **No kernel word.** The access layer is `seg-base!` + `es@`/`es!` (§4.1).
- **One kernel fix:** the FPU's `f2i` far-return stub points ES at segment 0
  itself, like the `i2f` stub already did (§5.3). The stub is still nine
  words long, so the chapter keeps its place in the flat image; the CRC pin in
  `tests/linker.test.js` moved with the words.
- **The profile grew by 824 lines** (1,034 → 1,858) and the table pool and the
  two string pools are gone. The heap batch took 451 of the lines and the
  language batch the other 108, the value stack 49 and the operators the last
  216. The functions batch took 674 more and the numeric `for` batch 134, so
  the profile is 2,666 lines now.
  `here` after
  `s" lila" need` is `0xBF17` and
  **12,393 cells** of the dictionary are still free (§2); the language batch
  took 589 of them for the boolean literals, the semicolon, the elseif chain,
  the string comparison and `length()`, the value stack took 1,319 more,
  the operators 1,535, the functions 4,747 and the numeric `for` 701.
- **The costs of the heap, measured:** a table of eight slots takes ~54 k
  steps to create, an insert ~95 k, and a lookup ~89 k; a lookup of the last
  key of a hundred-entry table ~260 k, because the scan is linear. A line of
  LILA costs ~41 k steps, so the heap is a visible part of a line but not
  more than a few times it.
- **The costs of the collector, measured:** an empty collection is ~22 k
  steps, the sweep is ~3.8 k steps per block and the mark ~4.0 k steps per
  occupied table slot (§4.4).
- **The tests:** `tests/native-lila-heap.test.js` (twenty-nine tests: growth at
  75 %, alloc/free/reuse, the split of a block, the float path, the FPU with a
  stray ES, the depth, the console, `-34` at the allocator level and in a
  session, the strings of a session, the strings as table keys, the refusal of
  a concatenation that is not between two strings (`-36`), the full heap with a
  string in it, the eight collector tests, the check of the bytecode
  buffer and the two collector tests of the frames) and
  `tests/native-lila-noram.test.js` (two tests: `-35` and the console).
  The FPU test is the regression test for the `f2i` stub of §5.3: it leaves
  ES pointing at the heap segment and then converts a float back to an
  integer. Without the fix the stub reads the return PC from the wrong
  segment and the machine dies.

## 7. Risks

- **The heap and the dictionary no longer share cells** (§5.4) — the heap is
  in `0xB000`, the dictionary in the DS gap. The price is the access path
  (§5.3), not the room.
- **A leak is a leak until the collector runs.** A dropped table keeps its
  block until the next collection, and a collection only happens when the heap
  is three quarters full. A session that creates thousands of tables and never
  fills the heap does not get its memory back until the session ends — the
  collector of §4.4 is the answer, but it is not a young collection.
- **The first fit is not the best fit.** The free list is first fit; tables
  grow by doubling, so the blocks are large and few. If fragmentation shows
  up, the free list can sort or coalesce — the sweep of §4.4 already merges
  the free blocks that follow each other, but a block that is given back with
  `hfree` (the old slot array of a table that grows) is not merged until the
  next sweep.
- **The loader's table is full.** Any future *boot-loaded* chunk needs a
  format change, and the FPGA has no CLS margin (§5.2).
- **The flat image's free runs are spoken for** in places (§5.2): new kernel
  code has to be placed carefully, and the phase-0 audit's duplicate-label
  and `.org` overlap checks must stay green.
- **The per-line cost of ~41 k steps is the scale of everything** (§3). It is
  not this plan's problem, but it is what makes this plan affordable, and it
  is what will make a LILA program feel slow. The collector is the one thing
  that costs a *part* of a line: about half a line when the heap is empty,
  and up to ten lines when the heap holds a hundred-entry table (§4.4).

## 8. The decisions taken

1. **Heap size**: the whole segment — **65,536 cells** in `0xB000`.
2. **Heap placement**: **straight to segment `0xB000`**, not the DS gap. The
   dictionary keeps the whole 44,998-cell gap.
3. **Strings**: a **separate batch** after the tables (§4.3) — done, and the
   strings live in the same heap.
4. **Growth threshold**: **75 %**, parity with the archived host prototype
   (`archive/lila-host/hash.fs:173`).
5. **Dropped tables may leak their header**: yes — the collector stays
   optional (§4.4), and it is on by default. A session that creates thousands
   of tables exhausts the 64 K heap between two collections; that is the
   price of a collector that only runs when the heap is three quarters full.

## 9. References

- the profile: `lila/native/lila-native.fth` (the heap `:92-291`, the
  collector `:1036-1185`, the tables `:941-1034`, the strings `:257-310`,
  the table opcodes `:1330-1390`, the session `:1410-1453`)
- the archived host prototype: `archive/lila-host/gc.fs` (the collector),
  `archive/lila-host/hash.fs:116-176` (growth and
  delete), `archive/lila-host/value.fs` (the value ABI)
- the kernel: `asm/forth_nano.asm` (segments `:136-139`, the PSRAM probe
  `:581-606`, `seg-base!` `:10796`, `es@`/`es!` `:10873-10913`,
  `depth` `:6104`, `unused` `:9258`)
- the FPU: `asm/ill_block.asm` (`fpu_sys_i2f_ret` and `fpu_sys_f2i_ret`,
  the two far-return stubs)
- the machine: `MEMLAYOUT.md` (the live audit), `MEMFIXPLAN.md` (the phases
  and the FPGA budget), `MEMMAP.md` (the address model)
- the hardware: `rtl/deep16_top.sv`, `rtl/psram/`, `rtl/flash/flash_boot.sv`
- the tools: `tests/native-lila-harness.js` (the simulator harness),
  `tests/native-lila-heap.test.js`, `tests/native-lila-noram.test.js`,
  `js/deep16_simulator.js`, `js/deep16_linker.js`, `js/deep16_d16d_image.js`
