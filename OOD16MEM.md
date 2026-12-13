# OOD16MEM — the segment audit for ood16

Status: audit rev 2, 2026-12-13. Rev 1 assumed ood16 shares the Forth image;
it does not — see §1. Answers §3 of `OOD16PLAN.md`. Companions:
`MEMFIXPLAN.md` (§2 target map, §3 chapter linker), `MEMMAP.md` (§8 PSRAM),
`LUAHEAP.md` (heap design), `asm/ted.asm` (in-segment workspace precedent).

Every number below is a 16-bit **word** address. Physical address is
`(segment << 4) + offset`, 20 bits, `0x00000`–`0xFFFFF`
(`MEMMAP.md:23`, `:625`).

## 0. The answer

| Use | Segment | Physical |
|---|---|---|
| Boot stub, vectors, entry at `0x0100` | `0x0000` | `0x00000` |
| System chapter: BIOS, ILL, FloatLib | `0x3000` | `0x30000` |
| BDOS | `0x4000` | `0x40000` |
| ood16 compiler + IDE code | **`0x9000`** | `0x90000` |
| ood16 workspace: gap buffer, AST, symbol tables | **`0xA000`** | `0xA0000` |
| spare workspace / spill | **`0xB000`** | `0xB0000` |
| User target code (`CS`) | **`0xC000`** | `0xC0000` |
| User data (`DS` = `SS`) | **`0xD000`** | `0xD0000` |
| Sound window (hardware) | `0xE000` | `0xE0000` |
| MMIO, console, tilemap, boot ROM (hardware) | `0xF000` | `0xF0000` |

Unclaimed and available: `0x0600`, `0x0800`, `0x0900`, `0x1000`, `0x2000`,
`0x5000`, `0x6000`, `0x7000`, `0x8000`. Nine more 64 K-word windows if any of
the above turns out to be too small.

## 1. The premise: ood16 is its own image

When ood16 runs, the machine is not running the Forth system. That removes
every runtime claim the previous audit found:

| Claim | In the Forth image | In the ood16 image |
|---|---|---|
| Forth kernel, `CS=0x0000:0x0100`–`0x2D49` | present | **absent** |
| Forth dictionary, `DS=0x1000` | present | **absent** |
| Data stack `SS=0x2000` | written at boot | **ood16 sets its own `SS`** |
| LILA heap, whole segment `0xB000` | present | **absent** — LILA does not run |
| ted, `DS=SS=0x9000`, 32 K-word gap buffer | present | **absent** |
| Frogger `0x0600`, Flappy `0x5000`, Pole `0x7000` | slices | **absent** |
| BDOS directory buffer `0x8000` | present | **absent** |
| BIOS + ILL + FloatLib, `CS=0x3000` | present | **kept** (§3) |
| BDOS, `CS=0x4000` | present | **kept** (§3) |

Nothing in the left column is entered by the right column. Segments `0x9000`,
`0xA000`, `0xB000`, `0xC000` and `0xD000` — which basis rev 1 either excluded
or had to negotiate for — are all unclaimed in the ood16 image.

**The map in the shared transcript was viable after all.** Its `0x9000` IDE /
`0xA000` workspace / `0xB000` target / `0xC000` heap fits below `0xE000` and
collides with nothing in a standalone image; every objection rev 1 raised was a
Forth-image claim. This audit keeps the shape and moves the user program up one
window — target `0xC000`, data `0xD000` — for two reasons: the linker protects
one contiguous range for the code the compiler writes, and `0xB000` becomes a
spare instead of the most valuable window being spent on something relocatable.

## 2. What is fixed, and cannot be negotiated

### 2.1 The reset entry is physical `0x0100`

The boot ROM writes the entry word at physical `0..2` and jumps to
`0x0000:0x0100` (`MEMMAP.md:35`). Segment `0x0000` therefore always belongs to
ood16's own stub, and the three vectors are installed by that stub. Nothing
does this on ood16's behalf — the Forth kernel's vector installation is part of
the chapter that ood16 drops.

Consequence: ood16 must route vector 0 (ILL) itself. In the Forth image the
chain is vector 0 → flat trampoline `0x4D24` → `CS=0x3000:0x0600`
(`MEMLAYOUT.md:174`); the trampoline is part of the dropped chapter. ood16's
stub installs vector 0 directly at `0x3000:0x0600` and keeps the soft-FPU
handling intact.

### 2.2 `0xE000` and `0xF000` are hardware

`0xE0000`–`0xEFFFF` is the sound window (`MEMMAP.md:78`); `0xFxxxx` is
non-cacheable MMIO — console `0xF0040`, tilemap `0xF1000`
(`js/deep16_ui_screen.js:8`), boot ROM `0xFFFF0`. The last usable data segment
is `0xD000`.

### 2.3 The image is scattered by a full-width chapter table

A chapter destination is `seg[15:0]` + `base[15:0]` (`scripts/make_image.mjs:483-487`),
and the loader already writes `CS=0x3000` and `CS=0x4000`. Placing chapters at
`0x9000`–`0xD000` is the same mechanism with different numbers, not new loader
work.

What *is* new: the current table's entries for `DS=0x1000` mirrors and the
staged system copy (`scripts/make_image.mjs:490-508`) are Forth bookkeeping.
An ood16 image supplies its own entry list, and the "flat image" payload pass
must not run, because there is no flat Forth image to copy.

## 3. The service base ood16 keeps

ood16 drops the interpreter, not the operating system. It keeps:

* **`CS=0x3000`** — BIOS (console, keyboard, PS/2), the ILL handler and
  soft-FP divide path, and FloatLib. ood16 needs all three: console output,
  division traps, `LONGINT`/`REAL` support.
* **`CS=0x4000`** — BDOS, entered by `JML R2` with `R0`=fn, `R1`=arg and
  `R10:R11` for the return pair (`MEMLAYOUT.md` §1). Under `D16D` the chapter
  jump table is the only dispatcher (`asm/bdos_block.asm:3-18`), so BDOS does
  not require the Forth kernel to be resident.

This is a decision, not an assumption (2026-12-13): **ood16 builds on BIOS and
BDOS.** That makes M2 a binding layer over the `JML R2` ABI rather than a
driver-writing milestone, and it sets the rule that a library feature needs a
BDOS call to exist — ood16 does not grow its own FAT or console driver.

## 4. Why the user program gets the top two windows

The single-segment data model needs exactly two run-time windows that the
compiler cannot share with its own working set, because M3/M4 run the compiler
and the user program simultaneously.

* **User code at `0xC000`.** 64 K words = 128 KiB of target code, above the
  transcript's 32–48 K-word estimate. The constant pool lives in this segment,
  so `LDS Rx, CS, …` reaches it without a far call.
* **User data at `0xD000`, `DS = SS`.** Static globals emitted first, heap
  growing up, stack growing down from `0xFFFF`. This is the layout
  `LUAHEAP.md` §5.4 chooses for its own segment — an up-growing heap and a
  down-growing stack in one 64 K window — and it is why the stack/heap
  compare is a frame-prologue rule (COL-08), not a later hardening pass.
* **Compiler at `0x9000`/`0xA000`.** Code and workspace separated so a runaway
  AST cannot overwrite the emitter. ted is the precedent that a 32 K-word gap
  buffer and compiler-shaped state fit one segment (`asm/ted.asm:18-26`).
* **`0xB000` spare.** Cheap to reserve now; expensive to reclaim once the
  workspace layout is fixed.

Two consequences the compiler must respect:

1. Emitting into `CS=0xC000` requires `ES`, not `CS`. `STS` takes a segment
   selector and `ES` is one of the four (`rtl/deep16_core.sv:857-861`), so the
   emitter points `ES` at `0xC000` for a write burst. `CS`-relative stores
   cannot reach it.
2. `DS` and `SS` carry the same value, so "stack segment" is a number, not an
   isolation mechanism. The guard is the compare in (4.2).

## 5. On record: what rev 1 got wrong, and why it still matters

Rev 1 excluded `0x9000` because ted owns it, `0xB000` because LILA owns it, and
could not find four free windows. All three findings are correct **for that
image** and are kept here so nobody re-reclaims a segment in a build where the
Forth system is still resident:

* `0x9000` — ted, `DS=SS=0x9000`, gap buffer `0x4000`–`0xBFFF`, stack top
  `0xD000` (`asm/ted.asm:10`, `:18-26`; shipped by `scripts/make_slices.mjs:321`).
  This is also why `MEMFIXPLAN.md:94`'s "ILL can move to `CS=0x9000`" was not
  available: ted got there first.
* `0xB000` — LILA heap, the whole segment (`LUAHEAP.md:377`).
* `0x2000` — written as `SS` at boot but never dereferenced, because the core
  addresses the data stack DS-relative (`asm/forth_nano.asm:138-139`,
  `MEMFIXPLAN.md:646`). `LUAHEAP.md:493`'s "`0x2000` (Pac-Man)" is stale:
  Pac-Man is `CS=0x0433` → physical `0x4330` (`scripts/make_showcase.mjs:39-40`).

A future "ood16 as a slice" variant would inherit all three constraints. The
standalone image does not.

Also still true: **`MEMFIXPLAN.md:686` claims the linker rejects a chapter that
overlaps a reserved segment, and it does not** — `js/deep16_linker.js` and
`scripts/link_image.mjs` carry no reserved-segment list. Every rule in this
document is prose until one exists.

## 6. What must be added so the map stays true

1. A segment-ownership table in `js/deep16_linker.js` for the ood16 image —
   exactly §0 — so a chapter that lands on `0x3000`, `0x4000`, `0xE000` or
   `0xF000` fails the build.
2. A test that boots the ood16 image in `js/deep16_simulator.js`, writes to
   `0x9000:0`, `0xA000:0`, `0xC000:0` and `0xD000:0`, and asserts each is
   backed and that `0xE0000` and `0xF1000` are untouched.
   `tests/ill-trap.test.js` is the model: boot, patch, assert.
3. A stack/heap guard in the frame prologue, with a fixture that exhausts the
   heap and must trap rather than wrap the `0xD000` window.
4. A vector-installation test: after ood16's stub runs, vector 0 must reach
   `0x3000:0x0600` without the dropped trampoline.

## 7. How to re-derive this

* Chapter destinations and scatters: `scripts/make_image.mjs:483-508`.
* Fixed hardware: `MEMMAP.md` §1 (address model, boot ROM) and §8 (PSRAM).
* Service chapters: `asm/bdos_block.asm:3-18` (BDOS is self-dispatching under
  `D16D`), `MEMFIXPLAN.md:72-73` (system and BDOS chapter contents).
* Slice claims in the Forth image: the `DS=SS=` header comment of each slice.
* Backing: PSRAM window is the full 1 M words (`MEMMAP.md:625`), so every
  segment in §0 is backed on the board; the simulator allocates
  `new Array(1048576)` (`js/deep16_simulator.js:375`) and translates
  `(segment << 4) + offset` for every access (`:633`), so the same segmented
  image runs in the simulation IDE and on D16nano.
