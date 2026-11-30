# TODO implementation report

Status: draft, 2026-11-29
Source: `TODO.md` (uncommitted user list)

This report checks each TODO item against the current tree and proposes an
implementation order. It is not a commitment to do everything; the last
section recommends what to defer.

## Summary

| # | TODO item | Feasibility | Size | Recommendation |
|---|---|---|---|---|
| 1 | Slice loading/compiling is slower | Good; needs measurement | Medium | Benchmark, then batch `evaluate` calls |
| 2 | `free` should print, not push | Easy | Small | Do first; keep a value-returning word for internal use |
| 3 | Where is `echo_flag` used / needed | Already answered | None | Keep it; document it |
| 4 | Remaining image gaps | Mostly structural | Analysis | Do not chase; explain below |
| 5 | Remove start menu, boot to Forth | Easy | Small | Do after the low-risk shell work |
| 6 | `dir` should show slice type as text | Easy | Small | Add a name table to `essentials.fth` |
| 7 | `run` word for games/binary slices | Easy once `games` is loaded | Small | Add `run` to `games.fth` |
| 8 | `load` word for source slices | Already exists as `need` | Small | Add a thin `load` alias |
| 9 | Save/load precompiled dictionaries | Possible but tightly image-coupled | Large | Defer; prototype only after 1 and 10 |
| 10 | Slice-DOS commands | Medium; low-level pieces exist | Medium | Build a small command set on `dir-add/remove` |
| 11 | PSRAM boot-script test is obsolete | Yes, archived path | Small | Remove/retarget the archived test |

## 1. Slice loading and compiling speed

Current behaviour is in `forth/boot.fth:85` (`screen`):

- One slice is read into `slice-buf`.
- `search` finds one line at a time.
- Each line is passed to `evaluate`.

`evaluate` itself rejects anything over 128 characters
(`asm/forth_nano.asm:6940`), so a whole 2,040-character slice cannot be passed
in one call. The remote boot work measured 5.5 M -> 7.9 M steps for the same
script; the extra work is mostly the per-line `evaluate` setup and the
Forth-level line loop.

Possible improvements, in order:

1. Add a repeatable benchmark that reports simulator steps for:
   - boot to the prompt;
   - `s" essentials" need`;
   - `s" lila" need`.
2. Batch **complete source lines** into one `evaluate` call while the batch is
   at most 128 characters. The slicer already cuts on line boundaries and
   lines are at most 128 characters. Definitions that span a batch boundary
   should keep compiling because compile state is global; verify this with a
   definition that crosses a batch.
3. If batching changes error reporting or cross-line definitions, fall back to
   one line per `evaluate`.
4. If the remaining cost is the Forth-level `search` loop, add a small native
   kernel word that returns the next line range, or interpret a line range
   directly, rather than calling `evaluate` for every line.

Acceptance:

- Boot and `need` step counts are measured before and after.
- A definition spanning multiple source lines and slices still compiles.
- The full suite stays green.
- The line limit and the "error stops the load" behaviour stay unchanged.

## 2. Make `free` print instead of pushing a double

Current definition is `forth/start.fth:15`:

```forth
: free ( -- d )    unused 0 ;
```

It is used as `free d.` in `boot.msg` and `mem`, and in
`tests/boot-script.test.js`. `unused` remains available for code that needs the
number.

Proposed shape:

```forth
: free ( -- )    unused u. ;
```

Then update:

- `boot.msg` and `mem` in `forth/start.fth` from `free d.` to `free`.
- `tests/boot-script.test.js` to call `free` and `unused u.` separately.
- Any docs that show `free d.`.

If keeping a value-returning word is useful for scripts, add a clearly named
`free#` (or `free-value`) and make `free` the printing form. Do not make
`free` both print and push.

## 3. `echo_flag`

`echo_flag` is at `ES:0x0064` (`asm/forth_nano.asm:40`, `.org 0x0064`). It is
outside the banked image on purpose, so it survives reset and is not part of
the 0x7000-word image.

Current users:

- `word_echo` (`echo`, around `asm/forth_nano.asm:5390`)
- `echo?` (around `:5403`)
- `read_line`/keyboard input echo (around `:5247`, `:5275`)
- The serial-mirror words in `screens/flash/edit.fth` use the same cell's
  bit 7 (`echo-flag` constant `0x64`, `mirror-on`/`mirror-off`)
- Boot initializes it to 1 (`:164`)

It is needed. Removing it would remove echo on/off, `echo?`, and the UART
mirror bit. Recommendation: keep it, document that bit 7 is the serial mirror
and that `echo` currently stores the whole cell, and add it to the relevant
memory-map documentation.

One small inconsistency is worth a follow-up: `word_echo` stores the whole
cell (`STS R2, ES, R7`), so calling `echo` while the serial mirror is on
clears bit 7; `echo?` reads the whole cell. Either preserve bit 7 in `echo`
or split the two flags into documented bits. This is a behaviour fix, not a
reason to remove the cell.

## 4. Remaining image gaps

The final D16D flat image has about 87 FILL runs. The large runs (at least 32
words) in the current image are approximately:

```text
0x18C6-0x18E6   33
0x430F-0x43FF  241
0x4719-0x473F   39
0x4759-0x477F   39
0x4787-0x47BF   57
0x47DB-0x47FF   37
0x48A9-0x48DF   55
0x4EBD-0x4EDF   35
0x576D-0x578F   35
```

They are structural, not accidental:

- Fixed `.org` blocks for BDOS/BIOS/SPI/serial/FD routines and their stage
  windows; moving one block changes absolute symbols used elsewhere.
- The 0x430F–0x43FF run is the space between the FPU transcendental words and
  the fixed serial-read block at 0x4400.
- 0x4EBD–0x4EDF sits between the showcase/ILL area and the BIOS functions.
- 0x576D–0x578F is between the PS/2 keyboard routine and the BIOS data cells.

Importantly, these are `CS=0` flat-code gaps. The Forth dictionary now lives in
DS `0x3FC4`–`0xEF80`, and the high header/data windows are at `0xFB80` and
above, so these flat gaps do not cost dictionary words. Reclaiming them would
mean moving fixed code and updating symbols/stage windows for very little gain.
Recommendation: document them and leave them unless a concrete feature needs
the room.

## 5. Remove the start menu and boot to Forth

Current boot flow in `asm/forth_nano.asm`:

- `ps2_init_back` falls through to `d16d_menu`.
- `d16d_menu` calls BIOS function 6 (the showcase menu) and loops.
- `Q` reaches `d16d_menu_done` -> `d16d_exit` -> `d16d_menu_boot` -> banner.

`gfx` (`word_gfx`, around `:5064`) starts the menu from Forth and returns to
the interpreter; it can stay.

Proposed change:

- Branch from `ps2_init_back` directly to `d16d_menu_boot` (banner/prompt).
- Leave `d16d_menu`, the game-request loop and `gfx` intact so games are still
  reachable with `gfx`.
- Update the tests that expect the menu at reset
  (`tests/segmented-showcase.test.js` and any `showcase-boot` expectation) to
  expect the Forth prompt instead, and add a `gfx` test that still enters the
  menu.
- Update boot-flow docs.

This is an image-only change; no RTL or bitstream change.

## 6. Show slice type as text in `dir`

`dir` currently prints the low byte of the slice header with `4 u.r`
(`screens/flash/essentials.fth:78`). The type codes are defined in
`scripts/make_slices.mjs:33`:

```text
0 EMPTY, 1 TEST, 2 SPRITE, 3 TEXT, 4 BINARY, 5 PCM, 6 FONT,
7 DIRECTORY, 8 PACKED, 9 RLL, 10 ULAW, 11 CHUNK, 12 SCREEN
```

Add a small name table or `case` word in `essentials.fth` and print a fixed
width name instead of the number. Keep the header and column alignment; update
the directory tests that currently match a numeric type.

## 7. `run` for games and binary slices

`game-run` already exists in `screens/flash/games.fth:58`:

```forth
: game-run ( a n -- ) game-load call-far ;
```

It is only available after `s" games" need`. Add:

```forth
: run ( "name" -- )    bl word count find game-run ;
```

in `essentials.fth`, and replace `nedit` with:

```forth
: nedit ( -- )    s" editor" run ;
```

Then this works after loading the games module:

```forth
s" games" need
run flappy
run pacman
run frogger
```

Do not silently load `games` from `run`: that would make `run` depend on a
module that is not loaded and would obscure the boot cost. Document the single
`s" games" need` prerequisite.

## 8. `load` for source slices

The functionality already exists as `need` in `forth/boot.fth:121`:

```forth
s" editor" need
```

Add a thin alias in `screens/flash/essentials.fth` (the boot script block is full):

```forth
: load ( "name" -- )    bl word count need ;
```

Then `load editor` and `load essentials` work from the prompt. `need` keeps the
`Loading …` message and `screen` semantics. Do not add a second implementation
of source loading.

## 9. Save/load precompiled dictionaries

Feasible, but not cheap. The dictionary is in DS `0x3FC4`–`here`, with the
built-in headers in the high window. A snapshot would have to:

- save the dictionary range and its end pointer;
- store it somewhere persistent (config-flash binary slices or a reserved
  area) with a length and checksum;
- restore it into DS before the dictionary is used;
- reject a snapshot from a different kernel/image because compiled words
  contain absolute xts and thread addresses.

That is a new persistence format tied to the image, not just a Forth word.
Recommendation: defer until the loader is faster and slice-DOS can safely
write objects. If pursued, start with a single-image, same-version
`save-dict`/`load-dict` prototype behind a guard, and document that it is not
portable across kernel rebuilds.

## 10. Slice-DOS commands

The low-level pieces already exist:

- `slice`, `slice-valid?`, `slice-type`, `slice-link`
- `slice-create`, `slice-name!`, `slice-flush`
- `dir`, `dir-add`, `dir-remove`, `slice-alloc`
- BDOS 27/28/29 (`fcreate`/`fdelete`/`fsize`)

A user-facing command set could be:

```text
slices                      list (alias of dir)
slice-new <type> <name>     allocate and add a directory entry
slice-delete <name>         clear the entry and free the chain
slice-copy <src> <dst>      copy payload and add an entry
slice-rename <old> <new>    update a directory entry
slice-size <name>           print payload length
```

Implementation notes:

- Every write must go through the protected `slice-flush`/`slice-write`
  path.
- Deleting must clear every slice in a linked chain, not only the directory
  entry.
- Add tests for write protection, full directory, and multi-slice chains.
- Keep the low-level words; the new commands are wrappers.

## 11. Remove the obsolete PSRAM boot-script test

`tests/boot-script.test.js` boots `archive/forth.asm` (the old flat kernel)
and exercises the PSRAM/flat boot path. The board now uses the canonical
D16D/D16SEG image and the BRAM-only build is archived.

Recommendation:

- Remove `tests/boot-script.test.js`.
- Keep the `scripts/embed_forth.mjs --check` assertion in
  `tests/nano-boot.test.js` (it already exists there).
- Move any still-useful `free`/`mem`/`key?` assertions to the canonical
  segmented/nano tests before deleting the file.

## Suggested order

1. Low-risk shell work: `free` printing, `dir` type names, `load`, `run`.
2. Remove the boot menu and update the boot-flow tests.
3. Delete/retarget the archived boot-script test.
4. Benchmark and improve the slice loader; only then consider slice-DOS.
5. Slice-DOS command set.
6. Precompiled dictionaries last, as a guarded prototype.

## Open decisions

- `free` output format: just the number, or `NNNNN free`? The plan assumes a
  single printed value and keeps `unused` for code.
- `run` should require `s" games" need` explicitly; do not auto-load.
- `load` should be an alias for `need`, not a second loader.
- Slice-DOS should not gain a menu until the command names and deletion
  semantics are settled.
