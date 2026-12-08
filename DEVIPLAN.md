# DEVIPLAN — device specifiers for the slice tools

Status: **implemented, 2026-12-08.**

Goal: let the existing slice/file tools take an optional, case-insensitive
device prefix — `BF:` for the config-flash slice store and `SD:` for the
FAT32 root on the SD card — while keeping every bare name working exactly as
it does today (BF is the default).

```text
dir                 \ config-flash directory (unchanged)
dir BF:             \ explicit config-flash directory
dir SD:             \ FAT32 root listing
list hello          \ print the BF:hello slice text (unchanged)
list sd:prog.fth    \ print a FAT file
run sd:demo         \ load and run a FAT binary
load sd:util.fth    \ interpret a FAT source file
edit bf:notes       \ edit a config-flash text slice (unchanged)
```

## Implementation status (2026-12-08)

Status: **implemented** in worktree `fd2927/fat-sd` on `origin/main`
(`f378d98`). The always-loaded `essentials` source is unchanged, so the
LILA dictionary budget is preserved; every device feature is an on-demand
slice.

| file | change |
|---|---|
| `screens/flash/essentials.fth` | **unchanged** (keeps the LILA budget) |
| `screens/flash/dev.fth` | on-demand parser (`upc`, `dev-prefix`, `parse-target`), `dir`/`run`/`load`/`save`/`delete` dispatchers, SD hook cells, cache flush |
| `screens/flash/devedit.fth` | on-demand `list`/`edit` dispatchers, loaded after the editor |
| `screens/flash/sd.fth` | minimized on-demand FAT module: 512-cell `sd-buf`, `SD-SEG`/`sd-big` staging, lazy `sd-ensure`, `sd-on`, SD hooks, 2,040-byte `load` |
| `screens/flash/sd-inc.fth` | on-demand raw-sector `include` |
| `screens/flash/lilasd.fth` | LILA `!save sd:name`, loaded after LILA and the device tools |
| `lila/native/lila-native.fth` | `save-cmd` vector (one cell) so `lilasd` can add the SD branch |
| `screens/flash/edit.fth` | **unchanged** (the editor source layout is sensitive) |
| `scripts/make_slices.mjs` | `dev`, `devedit`, `lilasd`, `sd-inc` slices |
| `tests/segmented.test.js` | `sd-inc` include, device-prefix and `devedit` tests |
| `tests/fat-fixture.js` | shared sparse FAT32 volume builder (extracted from `fat.test.js`) |
| `tests/fat.test.js` | imports the shared fixture |
| `artifacts/image/*` | regenerated (150 slices) |

### The redefinition constraint

This Forth resolves a name through a header cache. A later `:` with the same
name is prepended to the wordlist, but lookups keep returning the cached old
header, so a module cannot simply redefine `dir`, `run`, `load`, `list` or
`edit`. `dict-publish` clears the cache; publishing the current head to a
scratch cell keeps the dictionary where it is:

```fth
variable dev-head drop
here dev-head 0 dict-publish
```

`dev`, `devedit` and `lilasd` end with that flush, which is why the device
dispatchers win without touching `essentials`. `lilasd` avoids the problem
entirely: LILA routes `!save` through the `save-cmd` vector, and `lilasd`
stores its `l-cmd-save-sd` xt there.

### Verification

- `tests/segmented.test.js`: **68 pass, 0 fail** (boot, catalog, editor, SD
  driver, `dir BF:`/`dir SD:`, `load sd:`, `devedit` `list`/`edit`, games,
  `call-far`).
- `tests/native-lila.test.js` + `tests/native-lila-slice.test.js`: **114 pass,
  0 fail**; LILA leaves **5,349 cells** (floor 5,300).
- Key suite (`fat`, `bdos`, `d16d-image`, `slices-binary`, `nano-boot`,
  `forth-float`, `linker`, `image`, `forth-dict`, `forth-save-dict`):
  **96 pass, 0 fail**.
- Flat image pin unchanged (`7e966d8479a6308c`, CRC `0x95e9`): all changes are
  slice-only.

### Bugs found and fixed during bring-up

- `dev-prefix` used `over` after pushing a flag; switched to `2 pick`.
- `dir` at end-of-line leaked the empty token's address; now `2drop`.
- `sd.fth` used `0<=`, which this dialect does not define; the whole module
  stopped compiling at that line, so its hooks never installed. Replaced with
  `0< over 0= or`.
- `sd-save-word` did `swap` before `swrite`, so it wrote from the length as an
  address (corrupting the machine). Removed the `swap`.

### Deferred

- A Forth-level FAT fixture test for `save`/`load`/`run`/`delete`: `dir SD:`
  works against a populated volume, but the BDOS write path (`swrite`/
  `sclose`) hangs in the segmented harness with the JS fixture. The BDOS
  itself is covered by `tests/fat.test.js`; the Forth routing is covered up
  to the SD hook.
- `edit SD:` is a deliberate stub (`sd-edit-word` prints "not available yet").
- Boot-time always-load: adding the load to the baked boot script overran the
  pinned BDOS cell and left return-stack frames; the module stays on demand
  (`s" dev" need s" sd-card" need`). It still fits with LILA.

## 0. Fit with LILA (measured 2026-12-07)

Booted the D16D image with the FPU words, the config-flash slices and the
current boot chain, then measured `free` (words left between `here` and the
dictionary limit):

| state | free |
|---|---|
| baseline (no LILA) | 36,773 |
| after `s" lila" need` (source LILA) | 5,365 |
| full `sd.fth` (6,944 words, of which 6,144 are `sd-buf`) | does not fit |
| minimized set (FAT core + tools, no 6,144-cell buffer) | ~900–1,400 words → ~3.9–4.5k free |

So the current full `sd.fth` **cannot** be always-loaded with LILA: it needs
about 6.9k words and LILA leaves only 5.4k. A minimized module does fit, with
room to spare. The minimized module therefore:

* keeps the FAT core and the `dir`/`list`/`load`/`run`/`save`/`delete` tools;
* drops the 6,144-cell `sd-buf` staging buffer;
* keeps `block`/`save-block` with a single-sector (512-cell) buffer;
* moves the raw-sector `include` (11-sector buffer, 5,632 cells) to an
  on-demand `sd-inc` module;
* streams `list`/`run` through `slice-buf` and caps `load` at one 2,040-byte
  slice, so no large source buffer is needed.

## 0.1 Buffer segment (proposed 2026-12-07)

The DS segment is the pressure point: the dictionary grows upward from
`dict_base 0x3000`, and the LILA session leaves only ~5.4k words. The 6,144
words of `sd-buf` are the largest single allocation in `sd.fth`; moving it out
of DS is the cleanest way to keep the full SD module rather than a reduced one.

The board already uses this pattern: LILA keeps its tables in segment
`0xB000` and reaches them with `seg-base!` + `es@`/`es!`. Use the same shape
for the SD buffers:

| segment | owner |
|---:|---|
| `0x0000` | kernel (CS) |
| `0x1000` | dictionary (DS) |
| `0x2000` | Pac-Man / return stack |
| `0x3000` | BIOS |
| `0x4000` | BDOS chapter |
| `0x5000` | Flappy |
| `0x0600` | Frogger |
| `0x0800` | editor code (DS/SS `0x9000`) |
| `0x7000` | Pole (developer build) |
| `0x9000` | editor data |
| `0xB000` | LILA heap |
| `0xE000` | sound window |
| `0xF000` | I/O |
| **`0x8000`** | **free: SD buffer segment (`SD-SEG`)** |

`SD-SEG` (physical `0x80000`) is unused by the image, the games and LILA.
It gives 65,536 cells of buffer space, so `sd-big` never competes with the
dictionary again.

Design:

```forth
0x8000 constant SD-SEG
: sd-base! ( -- ) SD-SEG seg-base! ;   \ then es@/es! access the buffer
```

- `sd-big` (6,144 cells) and the `list`/`run`/`load` chunk buffers live in
  `SD-SEG`.
- `block`/`save-block` keep the Forth-facing semantics: `block` returns a
  **512-cell DS cache** (`blk-buf`); on a miss it copies the sector from
  `SD-SEG:blk` to `blk-buf`, and `save-block` copies `blk-buf` back before
  writing. `c@`/`c!`/`move` keep working on the returned address.
- `sd-read`/`sd-write` copy through a 512-cell DS staging buffer (or the
  existing `slice-buf`) and then to/from `SD-SEG` with `es@`/`es!`.
- `include` is the one place the segment does **not** remove all pressure:
  the payload has to be contiguous for `included`, which is DS-addressed. Two
  choices:
  1. keep `include` on-demand with its 5,632-cell DS payload (fine when LILA
     is not loaded); or
  2. stream `include` through a small DS line buffer and the segment, carrying
     partial lines across sector boundaries (no large DS buffer).
- `list`/`run` stream through a 512-cell DS staging buffer, so they never need
  a large allocation.
- `save` takes its buffer from the caller (LILA's `slice-buf`), so it needs no
  segment buffer itself.

Effect on the fit:

| configuration | DS cost | fits with LILA? |
|---|---:|---|
| full `sd.fth`, buffer in DS | ~6.9k | no |
| full `sd.fth`, `sd-big` in `SD-SEG` + 512 block cache + 512 stage | ~1.8k | yes (if `include` is streamed or on-demand) |
| minimized set, buffers in DS or segment | ~0.9–1.4k | yes |

The segment is therefore **not required** for the minimized set, but it is the
right way to keep the full `block`/`include` surface with LILA and to leave
headroom for future file work. It also gives the `include` buffer a home when
a raw-sector source is used in a LILA session.

Trade-off: ES is a shared register. Any word that uses `es@`/`es!` must leave
ES at `0xF000` (the I/O segment) for the console and SPI code, exactly as the
LILA heap does (`HEAP-SEG seg-base! ... IO-SEG seg-base!`). The SD words
follow the same discipline.

## 1. Scope

Tools that currently reach the config-flash slice directory by name or number:

| word | where | current meaning |
|---|---|---|
| `dir` | `essentials.fth` | print the slice directory |
| `list` | `edit.fth` | find a named text slice and print it |
| `edit` | `edit.fth` | find a named text slice and edit it |
| `run` | `essentials.fth` | find a named binary slice, load it, `call-far` |
| `load` | `essentials.fth` | find a named module slice and interpret it (`need`) |
| `find` | `essentials.fth` | name → slice number (low level) |
| `need` | `boot.fth` | module loader used by the boot and `load` |
| `screen` | `boot.fth` | load a slice chain by number |
| `dir-add` / `dir-remove` / `slice-alloc` / `save-dict` / `load-dict` / `p-screen` | various | directory/format internals |

**In scope:** `dir`, `list`, `edit`, `run`, `load`.
**Out of scope (v1):** `find`, `need`, `screen`, `dir-add`, `dir-remove`,
`slice-alloc`, `save-dict`, `load-dict`, `p-screen`. They are either low-level,
numeric, or format-management words with no sensible SD counterpart. Document
that they remain BF-only.

`ted`/`nedit` keep using the built-in `ted` slice; no device argument.

## 2. Syntax

A device specifier is two ASCII letters and a colon, matched case-insensitively:

| specifier | device |
|---|---|
| `BF:` / `bf:` / `Bf:` | config-flash slice store (default) |
| `SD:` / `sd:` / `Sd:` | FAT32 root on the SD card |

**File names always carry the prefix attached**: `list sd:prog.fth`,
`run bf:demo.bin`, `save sd:out.bin`. There is no space between the specifier
and the name, and `list SD: prog.fth` is a usage error.

`dir` is the one tool that takes no name, so its argument is the bare device
token: `dir`, `dir BF:`, `dir SD:`. `dir SD:name` is a usage error.

A bare token (no `BF:`/`SD:` prefix) keeps the current BF behaviour. A name
that genuinely begins with `sd:`/`bf:` is shadowed; this is accepted and
documented (the prefix is a reserved leading form).

The minimized SD module is always loaded, so `SD:` is available from the
first prompt. `sd-on` mounts the card on demand.

## 3. Parsing helpers

Add a small, shared block to `essentials.fth` (it loads before `edit.fth`):

```forth
\ ASCII uppercase, no-op for non-letters.
: upc ( c -- c )  dup 0x61 0x7B within if 0x20 - then ;

\ ( addr len -- dev addr' len' )
\ dev: -1 = no prefix, 0 = BF, 1 = SD. The prefix is stripped.
: dev-prefix ( addr len -- dev addr' len' ) ... ;

\ Read the next token and resolve a device prefix.
\ ( -- dev addr len ) dev: -1 = bare name, 0 = BF, 1 = SD
: parse-target ( -- dev addr len ) ... ;
```

`parse-target` reads one name token:
- empty token → `( -1 0 0 )` (no name);
- `SD:` / `BF:` with an empty remainder → the name is missing; the caller
  prints a usage error;
- otherwise → `dev addr len` with the prefix stripped.

`dir` calls `dev-prefix` directly, because its argument is the device token
(no file name).

`dev-prefix` compares the first three characters with `upc`, so `SD:`, `sd:`
and `sD:` are all accepted, and never touches the name after the colon.

## 4. Dispatch and the SD load-order problem

`essentials.fth` and `edit.fth` are loaded at boot; `sd.fth` is loaded on
demand with `s" sd-card" need`. The tools cannot reference `sd-dir`, `sopen`
and friends at compile time because those words may not exist yet.

Use **execution-token hooks** (this Forth has `execute` but no `defer`):

```forth
variable sd-dir-xt
variable sd-list-xt
variable sd-edit-xt
variable sd-run-xt
variable sd-load-xt

: sd-unloaded ( ... -- )
  ." SD: run  s\" sd-card\" need  first" cr ;

' sd-unloaded sd-dir-xt !   ' sd-unloaded sd-list-xt !
' sd-unloaded sd-edit-xt !  ' sd-unloaded sd-run-xt !
' sd-unloaded sd-load-xt !
```

`essentials.fth` defines the variables and `dir`, `run`, `load`; `edit.fth`
defines `list`, `edit` and reuses the same helpers. At the end of `sd.fth`,
install the real words:

```forth
' sd-dir-word  sd-dir-xt !
' sd-list-word sd-list-xt !
' sd-edit-word sd-edit-xt !
' sd-run-word  sd-run-xt !
' sd-load-word sd-load-xt !
```

Each hook has a simple stack effect:

| hook | effect |
|---|---|
| `sd-dir-xt` | `( -- )` |
| `sd-list-xt` | `( addr len -- )` |
| `sd-edit-xt` | `( addr len -- )` |
| `sd-run-xt` | `( addr len -- )` |
| `sd-load-xt` | `( addr len -- )` |

This keeps the boot unchanged (no SD dictionary cost until needed) and gives a
clear message before the module is loaded.

## 5. Lazy SD setup

The minimized `sd.fth` is always loaded, but the card is not touched until
the first `SD:` operation or an explicit `sd-on`. Both go through one
idempotent setup word:

```forth
variable sd-ready
: sd-ensure ( -- f )
  sd-ready @ if 1 exit then
  sd-init 0= if
    fat-mount 0= if 1 sd-ready ! 1 exit then
  then 0 ;
: sd-on ( -- )  sd-ensure 0= if ." SD: card not ready" cr then ;
```

Each `sd-*-word` starts with `sd-ensure 0= if exit then` and prints the failing
stage (init) or `fat-mount` error. A failure does not poison the flag, so the
next call retries. `sd-on` is the user-facing convenience word: it loads
nothing extra (the module is in the boot dictionary) and mounts the card once.

## 6. Per-tool behaviour

### 6.1 `dir`

```forth
: dir ( "dev" -- )
  bl word count dup 0= if drop bf-dir exit then
  dev-prefix
  dup 0< if ." dir: use BF: or SD:" cr 2drop drop exit then
  dup 0= if drop bf-dir exit then
  drop  sd-dir-xt @ execute ;
```

- `dir` / `dir BF:` → existing `dir` body (rename it `bf-dir`).
- `dir SD:` → `sd-dir` (already prints 8.3 name and 32-bit size).
- `dir <name>` → usage error (no name is accepted).
- `dir SD:name` → usage error.

Optionally give `sd-dir` a header line (`name` / `size`) so `dir SD:` matches
the shape of `dir`.

### 6.2 `list`

```forth
: list ( "name" -- )
  parse-target
  dup 0< if drop bf-list exit then
  dup 0= if drop bf-list exit then
  drop  sd-list-xt @ execute ;
```

- `list name` / `list BF:name` → current behaviour (`find type-slice`).
- `list SD:name` → find the FAT file, open read, stream its bytes to the
  console with the same pagination as `type-slice` (`-- more --` after 23
  lines), close.
- Not found / open error / empty name → one clear line.

Implementation notes:
- Factor the paginator out of `type-slice` into `type-buf ( addr len -- )` and
  have `type-slice` call it with the slice payload; `sd-list-word` calls it per
  chunk.
- Read in chunks (e.g. 256 bytes) into a small `create list-buf 256 cells
  allot`; the FAT layer already copies one chunk per call.
- A 32-bit file size is streamed, so `list` has no file-size cap.

### 6.3 `run`

- `run name` / `run BF:name` → current `slice-run` (binary slice + `call-far`).
- `run SD:name.bin` → read a **binary payload** file and `call-far`.

Binary only for now: `run` does not interpret source files. Programs on the
card use the `.BIN` extension (8.3, so `demo.bin` or `DEMO.BIN`); `run sd:demo`
without the extension is not special-cased and will simply not find a file.
For source, use `load`.

File format: the same payload the binary slice carries, starting with the
`0xD16B` magic:

| word | meaning |
|---|---|
| 0 | magic `0xD16B` |
| 2 | entry offset |
| 3 | payload word count |
| 4 | load segment |
| 5.. | code |

`sd-run-word` streams the file into the segment:
1. `sfind` to get the size and confirm it exists; `sopen` read.
2. Read the 10-byte header into a small buffer; validate the magic and that
   `payload words` fits the segment.
3. Copy the header words (5) plus the payload to `segment:` in chunks read via
   `sread`, using `es!` like `game-load`.
4. `call-far` to the entry.

Cap: the file must fit the target segment (the same limit as a binary slice);
report if the declared word count exceeds the file or the segment window.

### 6.4 `load`

- `load name` / `load BF:name` → current `need` (module slice).
- `load SD:name` → read a Forth source file and interpret it.

Implementation:
1. `sfind` for existence/size, `sopen` read.
2. Read up to **2,040 bytes** (one source slice) into `slice-buf 8 cells +`
   and call `evaluate-slice`; close.
3. A larger file is rejected with a clear message. This keeps the always-loaded
   module free of the 5.5 KiB source buffer; the on-demand `sd-inc` module
   still provides the raw-sector `include` for larger sources.

`load` is the SD analogue of `need`, not of `run`. It does not define a module
directory entry; it simply interprets source.

### 6.5 `edit`

Stubbed for now (decision 2). `edit name` / `edit BF:name` keeps the current
`text-edit`. `edit SD:name` prints:

```text
edit SD: not available yet (BF: only)
```

`ted`/`nedit` are unchanged and keep using the built-in `ted` slice. When the
editor learns to write FAT files, `sd-edit-word` is the place to plug it in;
the hook is already installed.

### 6.6 `save`

`save ( addr len "name" -- )` writes `len` bytes from the caller's address to
the named target. This is the **buffer form**: the caller (or LILA) supplies
the buffer, not a fixed global.

- `save bf:name` → find the slice, copy up to 2,040 bytes into its payload and
  `slice-flush` (the BF directory entry must already exist).
- `save sd:name.ext` → `sopen` mode 1 (create/truncate), `swrite`, `sclose`.

```forth
pad 100 save sd:out.bin
```

**LILA `!save` integration.** LILA already builds the program text in
`slice-buf 8 cells +`, with the length in `l-psoff` (`l-save-text`). The SD
branch of `l-cmd-save` therefore calls the same primitive directly:

```forth
\ l-cmd-save's sd: branch
l-save-text
slice-buf 8 cells + l-psoff @ save sd:<name>
```

The BF branch keeps the current `slice-alloc` / `l-save` / `dir-add` path.
`l-save-text` is unchanged; only the destination changes. This is why the
buffer form is the right shape rather than a `save <name>` that writes some
implicit Forth buffer.

### 6.7 `delete`

`delete ( "name" -- )` removes a target:

- `delete bf:name` → `find` the slice, `dir-remove` it.
- `delete sd:name.ext` → `sdel` the FAT file.

A missing target reports `delete: not found: <name>` and changes nothing.

## 7. Error handling

| situation | message |
|---|---|
| SD module not loaded | `SD: run  s" sd-card" need  first` |
| `sd-init` failed | `SD: card init error <stage>` |
| `fat-mount` failed | `SD: no FAT32 volume` (mount code via a new `( -- code )` helper if desired) |
| missing name after `SD:` | `list: missing name` (tool name included) |
| `dir` with a name | `dir: use BF: or SD:` |
| file not found | `<tool>: not found: <name>` |
| file too large for `load` | `load: file is larger than 11 sectors` |
| `run` file without magic | `run: not a binary (0xD16B)` |
| read/write I/O error | `<tool>: I/O error <code>` |

The existing BF errors are unchanged.

## 8. Compatibility and risks

- **Bare names** keep the BF meaning; no existing script changes.
- **`dir` with no argument** keeps the BF directory. `dir` now consumes an
  optional token, so it should be the last word on a line (or followed by
  `BF:`/`SD:`); a stray word after `dir` is a usage error instead of being
  interpreted as the next command.
- **Prefix shadowing:** a BF slice literally named `sd:foo` becomes
  unreachable through the tool. Accepted; the leading `xx:` form is reserved.
- **Standalone `SD:` token:** `list SD: name` consumes two tokens. If a user
  types `list SD:` intending a file named `SD:`, they get the missing-name
  error; that is the intended reserved behaviour.
- **Dictionary cost:** the parser and five hook cells add a few dozen cells to
  `essentials`/`edit`. The boot banner currently reports ~29k free; this is
  negligible. `sd.fth` adds the hook bodies only when loaded.
- **Interpreter input:** all tools parse their tokens at the start (the
  existing `bl word count` pattern) and then do their work, so the FAT reads
  never run with the caller's input half-consumed. Do **not** call `need`
  from inside a tool; `sd.fth` is loaded by the user (or a wrapper) at top
  level.
- **Block cache:** `list SD:`/`load SD:` use their own buffers and do not
  disturb `blk`/`sd-buf` block caching. If `load` reuses `sd-buf`, document it
  and invalidate `blk` (`-1 blk !`) afterwards.

## 9. Implementation steps

1. **`essentials.fth`**
   - Add `upc`, `dev-prefix`, `parse-target`, the six hook variables
     (`sd-dir/list/edit/run/load/save/delete`) and `sd-unloaded`.
   - Rename the existing `dir` body to `bf-dir`; add the dispatching `dir`.
   - Rename the current `run` body to `bf-run`; add the dispatching `run`.
   - Rename the current `load` body to `bf-load`; add the dispatching `load`.
   - Add `save` and `delete` with BF bodies.
2. **`edit.fth`**
   - Rename `list`/`edit` bodies to `bf-list`/`bf-edit`; add dispatching
     `list`/`edit` using `parse-target`.
   - Factor `type-buf` out of `type-slice`.
3. **`sd.fth` (always loaded)**
   - Drop `sd-buf 6144 cells`; keep a 512-cell `sd-buf`/block cache for
     `block`/`save-block` and the 512-cell sector staging.
   - Reserve `SD-SEG 0x8000`, add `sd-base!` and the `sd-big` region for the
     on-demand `sd-inc` staging; keep ES back at `0xF000` after every use.
   - Move `include` and its 11-sector payload to a new on-demand `sd-inc.fth`
     (it may use `SD-SEG` for staging and a DS payload when loaded, or stream
     later).
   - Add `sd-ready`, `sd-ensure` and `sd-on`.
   - Add `sd-list-word` (chunked, paginated), `sd-load-word` (one 2,040-byte
     `slice-buf` chunk), `sd-run-word` (streamed binary + `call-far`),
     `sd-save-word`, `sd-delete-word`, and the `sd-edit` stub.
   - Install the hooks at the end.
4. **Boot**: add `s" sd-card" need` to `forth/boot.fth` after
   `s" essentials" need`, then regenerate the embedded boot block with
   `scripts/embed_forth.mjs`. Keep the script under the 2,040-character cap.
5. **`screens/flash/sd-inc.fth`**: the raw-sector `include` (5,632-cell
   buffer) as an on-demand slice; add it to `make_slices.mjs`.
6. **Tests** (see §10), then regenerate `artifacts/image` and the DICT
   snapshot (`node scripts/make_dicts.mjs`), refresh the image pin.
7. **Docs** (see §11).

Recommended commit split:
- `forth: device prefixes for dir/list/run/load/save/delete` (parser + BF
  dispatch + stubs).
- `sd: minimized always-loaded FAT module and SD: hooks`.
- `sd: move include to an on-demand slice`.
- `boot: load sd-card with the kernel`.
- `tests/docs`.

## 10. Tests

Unit/parser (Forth REPL, no card):
- `s" sd:foo" dev-prefix` → SD, `foo`; `s" Sd:foo"` → SD; `s" bf:foo"` →
  BF; `s" foo"` → none; `s" SD:"` → SD with an empty name.
- Bare `dir`, `dir BF:` produce the same output (byte-equal capture).
- Bare `list hello`, `run demo`, `load module`, `save`/`delete` still work.
- `dir SD:name` and `list SD: name` are usage errors.

SD tools (segmented/console harness with the sparse FAT fixture):
- Reuse the fixture from `tests/fat.test.js` (extract it to a small helper so
  both tests share it).
- Boot (sd-card is already loaded), fill `sim.sdCard.sectors`.
- `dir SD:` lists `HELLO.TXT` and `BIG.BIN` with their sizes.
- `list SD:HELLO.TXT` prints `HELLO`; a multi-cluster text file prints in full.
- `load SD:PROG.FTH` defines a word and the prompt returns; a >2,040-byte file
  is rejected with the size message.
- `save sd:OUT.BIN` after putting bytes on the stack writes a file, and
  `run SD:DEMO.BIN` loads a tiny binary payload, runs it, and returns.
- `delete SD:NEW.TXT` removes the file; `dir SD:` no longer lists it.
- `list SD:NOPE.TXT`, `run SD:HELLO.TXT` (not a binary), `delete SD:NOPE.TXT`
  report the errors.
- The on-demand `sd-inc` module still provides `include` for raw sectors.

Regression:
- `tests/segmented.test.js` (`dir`, `load hello`, `run`/pacman, editor).
- The precompiled boot-dict snapshot is regenerated; `tests/forth-dict`.
- Full suite.

## 11. Documentation

- `FORTH.md`: a short “Device specifiers” subsection before the SD/FAT table,
  with the `BF:`/`SD:` syntax, the attached/standalone forms, the tool matrix,
  and the note that `find`/`need`/`screen` and directory-management words stay
  BF-only. Update the `list`/`run`/`load`/`dir` rows.
- `HARDWARE.md`: one sentence in the SD section that the slice tools accept
  `SD:`/`BF:` when the SD module is loaded.
- `DEVIPLAN.md`: this file (design record).

## 12. Decisions (confirmed 2026-12-07)

| question | decision |
|---|---|
| `run SD:` format | binary only; `.BIN` files, no source fallback |
| `edit SD:` | stub first; `edit`/`ted` still BF / built-in only |
| spaces in a file specifier | no; `list sd:name`, never `list SD: name` |
| `dir` with a name | usage error |
| lazy load | `sd-card` is always loaded; `sd-on` mounts on demand |
| minimized set | `dir`, `load`, `save`, `list`, `run`, `delete` |
| `save` stack effect | `save ( addr len "name" -- )` |
| `include` | moved to an on-demand `sd-inc` module with the 5.5 KiB buffer |
| `block`/`save-block` | kept in the always-loaded module with a 512-cell buffer |

The only remaining design choice at implementation time is the exact
pagination/chunk size for `list` (256 bytes is the recommendation) and the
exact printed wording of the error lines.
