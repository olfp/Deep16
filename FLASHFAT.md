# FLASHFAT — internal FAT (`if:`) and the final flash layout

Status: **implementation plan, 2026-12-10.** Companion documents:
`FATPLAN.md` (the existing FAT32 core), `FLASHSTATUS.md`, `USERFLASH.md`,
`MEMLAYOUT.md`, `FORTH.md`.

## Goal

Add a second filesystem device, `if:` (internal config flash), while keeping
BF slices as the system layer:

- `bf:` — slice image, system layer; content slices write-protected by the
  slice-header WP bit.
- `if:` — FAT12 superfloppy in the config flash, writable user volume.
- `sd:` — external SD card, FAT32, first MBR partition; no `S0:`–`S3:`.

One FAT core supports FAT12 and FAT32. FAT16 is not required.

## Final flash layout

| Region | Byte range | Size |
|---|---|---:|
| Bitstream | `0x000000`–`0x06C80D` | 434 KiB |
| Gap | `0x06C80E`–`0x07FFFF` | ~78 KiB |
| Boot image | `0x080000`–`0x09FFFF` | 128 KiB |
| BF slices | `0x0A0000`–`0x0DFFFF` | 64 slots / 256 KiB |
| IF FAT12 | `0x0E0000`–`0x3FFFFF` | 3.125 MiB |

Slice `n` is `0x0A0000 + n*4096`, sector `0xA0 + n`. IF starts at sector
`0xE00`.

The transition keeps the old 224-slot BF (`0x0A0000`–`0x17FFFF`) until the
content migration is complete. The final 64-slot cut is the last phase.

## BF contents after the plan

| BF object | Slices |
|---|---:|
| directory | 1 |
| `start` (start + dict loader + bx + mode manager) | 4 |
| `bdos` | 6 |
| `boot-dict` | 2 |
| `util-dict` | 4 |
| `asm-dict` | 1 |
| `lila-dict` | 17 |
| `base` (`essentials` + `sd-base`) | 8 |
| **total** | **43** |

FAT12 work may grow `bdos` by 1–2 slices; budget **45**. The 64-slot cut
leaves 19–21 spare slices.

If `base.fth` later moves to IF, BF drops to 35 (37 with FAT growth). That
needs the bootstrap work described below.

## Boot: `start-mode`, no boot menu

`start` is writable. Its first line selects the boot path:

```forth
1 constant start-mode
```

| `start-mode` | Path |
|---:|---|
| 0 | base only — used by `make_dicts` for the `boot-dict` capture |
| 1 | Shell: native `shbin`; `forth` loads `util-dict` and enters Forth |
| 2 | Forth+Asm: base + `util-dict` + `asm-dict` |
| 3 | Lila: base + `lila-dict` + `lila` |

At the end of `start`:

```forth
: start-path ( -- )
  s" boot-dict" load-dict if -1 boot-loaded ! then
  boot-loaded @ 0= if
    s" base" need
    snapshot-init @ ?dup if execute then
  then
  0 boot-loaded !
  start-mode 1 = if util-load then
  start-mode 2 = if util-load asm-load then
  start-mode 3 = if
    s" lila-dict" load-dict 0= if s" lila" need then
    s" lila" evaluate
  then ;
start-path
```

The baked boot script becomes `1 screen` followed by `start-path` at top level, so the BDOS loader is never called from inside the source-slice evaluator. `bootmenu`, `boot-ask`,
`boot-choice`, `u`, `be`, `boot-mark`, `boot-xt` and `game-mark` are removed.
`make_dicts` builds the same sources with `start-mode` 0, 1, 2 and 3 and
captures the matching profile.

## `base`: essentials + sd-base

`essentials` and `sd-base` become one `base` image object. The source stays
split in the repository for readability; the build concatenates them. The
compiled words are already in `boot-dict`; the source is only the fallback
for a missing, stale or corrupt snapshot.

Keeping `base` in BF is the safe choice for this pass. Moving it to IF
requires:

1. move `bd` (the BDOS loader) into `start`;
2. add a minimal FAT text reader to `start` (mount IF, open/read/close,
   evaluate chunks);
3. load `base.fth` from IF when `boot-dict` fails.

That is a later optional phase.

## Write policy

No BDOS write guard. The header WP bit is the policy:

- every BF slice except the `start` chain is built with WP set;
- `start` and its continuations have WP clear;
- `slice-flush` refuses a WP slice; `slice-force` is the explicit override.

All allocation, creation and directory-update code stays for now:
`fcreate`, `fdelete`, `falloc`, `ffree`, `slice-create`, `slice-alloc`,
`dir-add`, `dir-remove`, `save-dict`, BF save/delete/copy and ted multi-slice
save. Removing that code is a later cleanup pass.

## FAT core

One BPB-driven core:

- FAT12: 12-bit packed entries, fixed root directory, no FSInfo, EOF `>= 0xFF8`.
- FAT32: existing 32-bit path, root cluster, FSInfo.
- Mount selects by cluster count; FAT16 is reported unsupported.
- SD remains FAT32 and the first MBR partition.
- IF is a FAT12 superfloppy at the IF base; no MBR.

IF geometry: 3.125 MiB, 1 KiB clusters, 128 root entries, two FATs. About
3,185 data clusters, safely below the FAT12 limit.

### IF block device

- `f_dev` in the FAT state and a `dev` cell in every open handle.
- Read: map LBA to the IF base; read the enclosing 4 KiB block.
- Write: read-modify-write the enclosing 4 KiB block; erase and page-program.
- 4 KiB write-back cache in the BDOS chapter (e.g. `CS:0x3000`), flushed on
  close, delete, mount and media check.
- Media check for IF returns ready immediately; SD keeps the serial check.

### Host image

`scripts/make_if_image.mjs` formats the FAT12 volume and adds text sources,
binaries, samples and assets. `flash:if` writes it at the IF base. No
formatter in the BDOS.

## Loaders and devices

- `dev-prefix`: `-1` none, `0` BF, `1` SD, `2` IF. Normalize `-1` to `0`;
  dispatch with one three-way `case`.
- `need-file`: read 2,040-byte chunks, cut at the last LF, carry the tail
  (max line 128), call `evaluate-slice`; repeat until EOF.
- `need` resolves BF or IF/SD; `load` stays a wrapper. Remove the 2,040-byte
  `sd-load-word` cap.
- Boot `need` stays BF-only; runtime `need` gets IF after the BDOS is up.
- `run if:` uses the existing arbitrary-size binary streamer.
- `copy`/`rename` select the volume from their targets. Copying between SD
  and IF is refused: switching FAT devices drops the open handles.
- `dir/list/save/delete/copy/rename/ted` accept IF.
- Lila wrappers accept IF.
- `l-load-heap` reads the HEAP file from IF/SD.
- `sample-start` reads ULAW from IF/SD only.
- Typed-object file header (`0xD16F`) and dispatcher for sprite/screen/
  RLE/font/packed/ULAW/DICT/HEAP.
- IF names are 8.3; use aliases or renamed files.

## Games and sd-inc

- Retire the games menu and `games.fth`; `run <dev>:<app>` is the only app path.
- Retire `sd-inc` and the raw-sector `include` workflow.
- The BF copies are gone. The IF volume still carries `GAMES.FTH`,
  `SDINC.FTH` and the snake demos as legacy text; no boot path loads them.
- Keep `sd-expansion` separate from `sd-base`; Lila does not load it.

## Phases

### Phase 0 — source shape and boot manager
- [x] Add `FLASHFAT.md`.
- [x] Build `base` from `essentials` + `sd-base`; remove separate objects.
- [x] Remove `bootmenu` and the boot-menu section of `essentials`.
- [x] Merge `bx` into `start`; keep `util-load`/`asm-load`.
- [x] Add `start-mode` and `start-path`; boot script is `1 screen` + `start-path`.
- [x] Update `make_dicts` to capture by `start-mode`.
- [x] Keep all allocation/creation/directory code.
- [x] Set WP on all BF slices except the `start` chain.

### Phase 1 — layout and bitstream
- [x] Boot image `0x080000`–`0x09FFFF`, 128 KiB (reserved; file remains 76 KiB).
- [x] BF base `0x0A0000`, sector `0xA0`, 224 transition slots.
- [x] RTL `boot_spi_read BASE = 24'h080000`; update testbenches.
- [x] `SCREEN_BASE`, `sl_a`, `fd_cmd_b2`, `dict.fth`, tests.
- [x] Rebuild/reflash the bitstream; boot the current image (2026-12-14).

### Phase 2 — FAT core and IF block device
- [x] FAT12/32 generalized core: FAT12 mount, fixed root directory, 12-bit FAT get, IF sector read.
- [x] IF write path and 4 KiB write-back cache (flush on close).
- [x] FAT12 fixtures and IF mount/open tests; chain-read test parked on handle selection.
- [x] Host IF image builder (`scripts/make_if_image.mjs`, `tests/if-image.test.js`).

### Phase 3 — start manager and read-only BF
- [x] Verify `start-mode` 0/1/2/3.
- [x] Verify `boot-dict` restore and source fallback.
- [x] Verify WP bits and writable test-image mode (`wp: false`).
- [x] Keep the 224-slot BF.

### Phase 4 — IF routing and loaders
- [x] `dir`, `list`, `load`, `save`, `delete` and `ted` on `if:`.
- [x] FAT12 create (packed 12-bit FAT writes, both copies) and delete persist.
- [x] `ted if:` loads and saves through the active FAT device.
- [x] `run if:` from a FAT app file (app files are little-endian words).
- [x] FAT text streams past one 2,040-byte buffer, cut at the last LF.
- [x] μ-law files: `sample-file` streams a raw ULAW file into the sound window
      (the slice form stays as `sample-start`/`sample-slice`).
- [x] Typed-object loader `obj-load` (0xD16F): header check, payload copy to
      the header's segment, and a far call for a BINARY object.
- [x] Every source, app, sample, the Lila heap and the graphics asset words are
      written as FAT files by `build:slices` (`artifacts/if/`, then `if.bin`).
- [x] The snake demo sources moved off BF (BF 180 slices); they are IF text.
- [x] `l-load-heap` restores `LILA.HEP` from the IF volume (BF chain still
      accepted as a fallback for older images).
- [x] `need` reads a moved source from IF via `need-if`/`if-need-xt`; the
      vector is reinstalled after a snapshot boot (`need-if-xt2`).
- [x] Move the remaining sources/apps/games/samples/assets to IF; the shipping
      BF image is 64 slices (start, bdos, dicts, base, heap, shbin).
- [x] `run`/`ted` load apps from IF; `ted` selects the target volume from the
      launcher's startup block.
- [x] Retired the BF copies of `sd-inc` and the games menu.
- [x] `sd-load-word` moved to `sd-base`; the FAT text reader is balanced and
      handles definitions spanning chunks.

### Phase 5 — final cut
- [x] BF to 64 slots (shipping image 63; `buildSlices` refuses >64).
- [x] IF at `0x0E0000`–`0x3FFFFF` (unchanged geometry).
- [x] Rebuild/flash the bitstream and the IF image on the board (2026-12-14).
- [x] Full suite and docs; board boot verified.

## Progress

Phase 0: complete. 1,206 tests pass.
Phase 1: complete, including the bitstream rebuild and board boot (2026-12-14).
Phase 2: complete.
Phase 3: complete. Shipping BF is WP except the start chain; write tests use a writable image.
Phase 4: complete; the content cut and the final 60-slice image boot on the board.
Phase 5: complete.

### Resident shell, IF .EXE and special slots (2026-12-16)

The resident shell is the native assembly binary `asm/shell.asm` (`shbin` in
BF slices 59–62, segment `0x9000`), loaded by the kernel before Forth. It
provides the `shell> ` loop and `dir`, `copy`, `rename`/`ren`,
`delete`/`del`, `run`, `load`, `list`, `ted`, `help`, `cls`, `forth` and
`shell`. `screens/flash/shell.fth` is the Forth wrapper layer loaded with
`util-dict`: its command words call the native implementations through the
kernel `shell-cmd` primitive (`0x9000:0x0010`), and `load` stays Forth-side
because it evaluates source. Unknown top-level tokens are still offered to
the hook (`DS:0xFA00`) after normal Forth lookup; built-in commands win and
`shell-try` invokes native `run` for `.EXE` names. The default device is
`IF:`; explicit `BF:`, `IF:` and `SD:` prefixes and wildcard directory modes
are unchanged, with BF slice fallback when the IF volume is absent.

Executables are `.EXE` files on IF in the chunked `0xD16E` format: magic,
version, flags, a 16-bit checksum over the chunk descriptors and payload,
entry segment/offset and up to 32 `{segment, offset, count, words}` chunks.
The loader validates the header, entry point, segment bounds and truncation
before copying into the active slot (`0x5000`, data `0x6000`) or a special
slot and far-calling it. `FORTH.EXE` is a valid active-slot image with code
at `0x5000` and a data chunk at `0x6000`; `PACMAN.EXE`, `FLAPPY.EXE` and
`FROGGER.EXE` share the active slot (`CS=DS=0x5000`). `TED.EXE` is special:
the FAT attribute byte carries `0x40` SPECIAL and `0x80` RESIDENT/CALLABLE
(archive stays `0x20`, so Ted is `0xE0`); `0x80` without `0x40` is rejected.
Special `.EXE`s are discovered from the attribute, not a kernel table, and
`call-far` runs them with `CS=0x7000`, `DS=SS=0x8000` and a separate stack,
restoring the caller's active slot and data stack.

BDOS open/create accepts an optional attribute byte in the mode word's high
byte, and close/update preserves it. Shell copy uses it to copy the source
attribute; rename keeps the entry attribute; `dir` hides only the FAT
hidden/system bits (`0x06`), not `0x40`/`0x80`. Rename and delete flush the
IF cache before returning so entries survive a remount. The IF flash flush
now calls the page programmer without the slice-header bit-15 write-protect
check, which cannot apply to raw disk sectors and previously dropped a
block-first sector whose first word had bit 15 set (also affecting copy and
write `swrite`).

Phase 4 work found two FAT defects:

- The IF block cache changed `f_if_block` *before* flushing, so a dirty block
  was written to the next block's flash address. The flush now runs first and
  the new block waits in `f_if_next`.
- `fat_mark_deleted` kept the directory entry index in R7 across
  `fat_read_b`/`fat_write_b`, which use R7 as their sector pointer, so the
  delete mark landed at `BUF_B + 0x8000`. The index now lives in `f_mark_idx`.
  A fixed FAT12 root also no longer walks back past sector 0 looking for LFN
  entries. App files are little-endian words, so `run` rebuilds each word
  from the one-byte-per-cell FAT read instead of reading a cell per word.

### Migration attempt: 2026-12-14

The full content cut was tried: `content: false` on the shipping image puts
start/bdos/dicts/base/heap first and drops every source/app/sample, leaving
**60 BF slices** (heap chain included) and a 25-file IF volume. `need` was
wired to a `need-if` reader in `sd-base` (`if-need-xt` cell in the kernel),
and `load`/`need` then read the sources from IF.

Blocker: the streamed IF text reader (`sd-load-word`, evaluate-slice per
chunk) leaves the interpreter stack unbalanced and corrupts definitions that
span chunks once the compiler has open control-flow placeholders on the
return stack. Loading the 60-slice Lila source that way left 120 cells on the
data stack and broke later `!lib`/`lilasd` runs. BF-first loading does not
have this problem, which is why `need` still finds `lila` on BF.

The attempt was reverted; the tree stays at the green state (1,225 tests,
1,224 pass, 1 skipped) with the IF content and loaders staged. To finish the
cut: make the IF reader evaluate whole line-runs without returning to a Forth
helper between `evaluate-slice` calls (a single `screen`-style walk), or keep
`lila` as a BF source and cut the remaining content only.

### Focused fix: streamed text reader (2026-12-14)

The blocker above is fixed. `sd-load-word` now lives in `sd-base` (the
`need` fallback needs it before `sd-expansion`, which may itself be on IF) and
two defects are gone:

- the tail count was left on the data stack once per chunk (a long file
  drifted the stack by two cells per chunk);
- the backward LF scan stopped at the first LF when the helper was converted
  to a `begin` loop, so the tail could exceed the 128-cell save buffer.

The scan and the tail save/restore are inline in the one `sd-load-word` colon
word, the evaluated text ends at the last LF of each chunk, and the data stack
is balanced after a load. `tests/fat-forth.test.js` now loads a definition
whose `if` spans three 2040-byte chunks and checks both its result and a zero
stack depth.

### Content cut and board boot (2026-12-14)

The cut is on. The shipping image is **60 BF slices** (directory, start, bdos,
the four dictionaries, base and the 12-slice Lila heap); every source, app,
sample, `LILA.HEP` and the graphics asset words are FAT files on the 3.125 MiB
IF volume (25 files). The bitstream was rebuilt with the boot copy at
`0x080000` and flashed with the IF image; the board boots and the directed
checks pass: boot banner, `dir`, `dir if:`, `run if:pacman.bin`.

Two device-selection defects surfaced only after the cut, because boot now
leaves the FAT device on IF:

- `dev-fat` switched to IF for an `if:` target but never re-selected SD for an
  `sd:` target, so `dir sd:`, `list sd:`, `run sd:`, `load sd:` and `save sd:`
  read the IF volume after any IF command. `use-sd` now re-selects the card.
- `copy`/`rename` used the selected volume for both FAT sides. They now select
  the volume from their targets. A copy between two different FAT volumes is
  refused with a clear message: BDOS 41 invalidates the open handles when the
  device changes, so IF-to-SD streaming would need a buffered copy.

`flash_slices.sh` now writes only the changed IF prefix (compare with a local
copy of the bytes last written, round up to a 4 KB sector); a source edit near
the start of the volume costs a few sectors instead of 3.1 MiB. `IF_FULL=1`
forces a full rewrite.

### FAT12 write fixes on the board (2026-12-14)

The board exposed two FAT12 defects that the host tests had missed because the
shipped volume never needed a multi-cluster guest write:

- `fat12_set` masked the shifted odd-cluster entry with `0x0FFF`. The shifted
  value needs `0xFFF0`, so the top nibble was lost and an end marker `0xFFF`
  became `0x0FF`. The mask now preserves the 12-bit window.
- the shared chain walk expects the FAT32 end marker (`0x0FFFFFF8..0xFFFFFFF`):
  high word `0x0FFF` plus a carry when `8` is added to the low word. FAT12
  `0xFF8..0xFFF` never satisfied the carry, so `0xFFF` looked like cluster
  4095 and a write stopped after the first cluster. `fat12_get` now normalizes
  FAT12 end-of-chain to `0x0FFFFFFF`.

A 3 KB `copy if:...` and a 2 KB `save if:...` are byte-exact with a regression
test. `ted if:` saved a file, it survived a reboot, and the SD copy fix was
confirmed on the board.

### Board follow-up: R15 probe, FAT12 straddle, chess content (2026-12-14)

- The temporary R15 probe (`r15ok`, then BDOS function 42 / `r15-test`) was
  removed once the corrected core was confirmed on the board.
- FAT12 entries are 12 bits, so the entry for an odd cluster can start at byte
  511 of a FAT sector and span the next sector. `fat12_get`/`fat12_set` read or
  wrote the second byte past the sector buffer; files whose chain crosses
  cluster 341 (the new 78 KB `CHESSART.FTH`) read zeros after cluster 341. Both
  paths now load the next sector into `FAT_BUF_B` (DS:512, adjacent to
  `FAT_BUF_A`) and write it back for both FAT copies.
- `defer`/`is`/`[is]` from `main`'s `forth/start.fth` and the TO return fix
  were added; the chess sources (`chess`, `chessui`) are on IF as CHESS.FTH
  and CHESSUI.FTH. Their art and sound cue data is packed in CHESSUI.BIN and
  loaded by `obj-load` at run time. The re-entrant IF loader (7638632) queues
  nested `need`s and resumes the parent by offset, so `chessui` after `chess`
  loads with its engine; the loader wrapper now saves `>in` on the return
  stack so a single nested need cannot clobber the outer prompt's offset.
