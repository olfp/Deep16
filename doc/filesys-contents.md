# BF: and IF: contents after a fresh flash

Status: **current for the 2026-12-18 D16D tile build.** This note lists every
object on the config-flash slice store (`BF:`) and every file on the internal
FAT12 volume (`IF:`) after a fresh flash, in the order the board normally
uses them: kernel boot first, Forth and its startup dictionaries next, tools
and language modules on demand, then editors, games and samples.

See [`Bootshell.md`](Bootshell.md) for the boot path and shell commands,
[`D16ProgMan.md`](D16ProgMan.md) for the BIOS/BDOS calls, [`Forth.md`](Forth.md)
for the Forth words, and [`User-Flash.md`](User-Flash.md) /
[`../FLASHSTATUS.md`](../FLASHSTATUS.md) for the flash layout and build
procedure.

## Layout in one glance

- **BF:** `0x0A0000`–`0x0DFFFF`, 64 × 4 KiB slice slots. The shipping image
  uses 52 slots for the boot layer and leaves slots 52–63 erased for
  user-created BF files; all used slices are write-protected except the
  `start` chain. BF entries are slice chains addressed by name in slice 0
  (`directory`).
- **IF:** `0x0E0000`–`0x3FFFFF`, 3.125 MiB FAT12 volume with 45 8.3 files in
  the shipping build. It is writable; `IF:` is the default file device for the
  shell and Forth tools. All files have the FAT archive bit `0x20` except
  `TED.EXE`, which is `0xE0` (`ARCHIVE | SPECIAL | RESIDENT`).
- The **boot image** itself is at `0x080000` and is not a BF/IF file. It holds
  the minimal `asm/boot.asm` kernel, BIOS/system chapters and the BDOS
  read-slice core; it contains no Forth interpreter or dictionary. Forth is an
  ordinary application file, `IF:FORTH.EXE`.

File encodings on IF:

| Extension | Encoding |
|---|---|
| `.FTH` | Plain text, one character per byte, LF line ends; loaded by the Forth source loader |
| `.EXE` | Chunked `0xD16E` executable (version 1, checksum, entry segment/offset, up to 32 chunks); loaded by the shell `.EXE` loader |
| `.BIN` | Typed `0xD16F` binary object (header: magic, type, flags, word count, destination segment, payload words); loaded by `obj-load` |
| `.ULW` | Raw G.711 μ-law bytes, played by `sample-file` through the I2S player |
| `.HEP` | LILA heap snapshot: 18 metadata cells + 128 name-length cells + heap cells |

BF object types used here: `7` directory, `3` text, `13` system, `14` dict,
`15` heap, `4` binary. Continuation slices carry `0x80` in the type byte and
link to the next slice.

---

## 1. First use — kernel boot and native shell (BF:)

These are the only files touched before the interactive shell appears. The
boot kernel in the boot image starts with the staged BDOS read-slice core,
then loads the full BDOS chapter and the shell binary from BF.

| Path | Type / size | Purpose | When / by what |
|---|---|---|---|
| `BF:directory` | type 7, slice 0, 1 slice | Master BF catalog: 255 entries of 8 cells (`type+flags`, first slice, 12-character name). Maps names such as `bdos` and `shbin` to their first slice. | First BF structure read by BDOS lookup/slice calls and all BF tools. |
| `BF:bdos` | type 13 SYSTEM, slices 4–11, 8 slices, 16,300 words | Full 42-function BDOS/FAT chapter (`asm/bdos_block.asm`): BDOS entry, jump table, BF slice functions, SD/FAT12/FAT32 functions and media check. | `boot_bdos_load` in the boot kernel copies it into `CS=0x4000` at reset, before the banner or shell. |
| `BF:shbin` | type 4 BINARY, slices 47–51, 5 slices, 8,300 words, segment `0x9000` | Native assembly shell (`asm/shell.asm`): `shell> ` loop, device-prefix parsing, `dir`/`copy`/`rename`/`delete`/`run`/`load`/`list`/`ted`/`help`/`cls`/`forth`/`shell`, and the `.EXE`/special-slot loader. | Loaded by `boot_shell_prepare` via BDOS 2/3 and started at `0x9000:0x0000` (shipping boot path). |

The BF `directory` is write-protected; the shell's own binary is also
write-protected and remains resident while apps run from IF.

---

## 2. Entering Forth — runtime and startup dictionaries

The native shell starts alone; Forth is loaded on demand by typing `forth`
or `FORTH.EXE` in the shell. The shell loads `IF:FORTH.EXE` through the normal
EXE loader, and that program's baked boot script reads the BF `start` chain
and restores the dictionary snapshots.

| Path | Type / size | Purpose | When / by what |
|---|---|---|---|
| `IF:FORTH.EXE` | `0xD16E`, 67,586 bytes | The complete DeepForth environment as an active-slot application: kernel (`asm/forth_nano.asm`), float words, boot script and dictionary code. Entry `0x5000:0x0100`, private data/dictionary at `DS=0x6000`; float/library helpers use the resident BIOS/system segments. `bye`/`shell` returns to the suspended native shell. | Loaded by the shell for `forth` or `FORTH.EXE`; its startup is what loads `start`, `boot-dict` and the startup dictionary deltas below. |
| `BF:start` | type 3 TEXT, slices 1–3, 3 slices (from `forth/start.fth` + `dict.fth` definitions + `bx.fth` + `start-tail.fth`) | Startup words and boot path manager: `start-mode` (shipping `1`), `dict-base`, `sys@`/`sys!`, `ver`, `free`, `mem`, `dict` loader, `start-path`, and the snapshot marker/baseline addresses. | Read by `FORTH.EXE`'s baked boot script with `1 screen`; `start-path` runs at the end of the chain. |
| `BF:boot-dict` | type 14 DICT, slices 12–15, 4 slices, 6,338 words | Precompiled snapshot of the base dictionary (`base`): baseline words at their fixed addresses, avoiding a source compile at every Forth start. Guarded by magic, version, dictionary bounds, `here`, wordlist head, `FORTH.EXE` build id and checksums. | Restored by `start-path` when `FORTH.EXE` starts; on success `boot-loaded` skips the `base` source compile. |
| `BF:base` | type 3 TEXT, slices 16–23, 8 slices (from `screens/flash/essentials.fth` + `screens/flash/sd-base.fth`) | Source fallback for the baseline dictionary: SPI/config-flash slice tools (`essentials`) and the FAT file core (`sd-base`: mount, open/close, read/write, delete, find/next). | Compiled only when `boot-dict` is missing, stale or corrupt; the normal start never executes this source. |
| `BF:util-dict` | type 14 DICT, slices 24–28, 5 slices, 8,827 words | Startup delta on top of `boot-dict`: utilities (`type-slice`/`list` and chain loader), device tools (`dev`), SD/IF expansion (`sd-expansion`) and Forth shell command wrappers (`shell`). | Loaded by `util-load` in `start-mode` 1 (shipping default) and 2; source fallback is `UTIL.FTH` + `DEV.FTH` + `SDEXP.FTH` + `SHELL.FTH`. |
| `BF:asm-dict` | type 14 DICT, slice 29, 1 slice, 1,301 words | Delta snapshot for the on-device `CODE ... END-CODE` assembler (`screens/flash/asm.fth`). | Loaded by `asm-load` in `start-mode` 2 (or manually with `s" asm-dict" load-dict`); `s" asm" need` loads the `ASM.FTH` source fallback. |

The LILA profile has its own later startup dictionaries and heap; see §5.

---

## 3. Forth-side tools and source fallbacks on IF:

These files are the text copies of the base/util modules and the small
utility modules. The BF snapshots above normally provide already-compiled
versions; IF holds the sources so the device can load, rebuild or fall back by
name, and so the exact shipping sources are visible through `IF:`.

| Path | Size | Purpose | When / by what |
|---|---:|---|---|
| `IF:BASE.FTH` | 15,244 B | Packed source of the baseline (`essentials` + `sd-base`, plus a build-id word). Same module set as `BF:base`, for `s" base" need`/`load base` and for rebuilding snapshots. | Used by the source fallback path or manually when `boot-dict` fails. |
| `IF:BX.FTH` | 540 B | Source of the boot helpers `util-load` and `asm-load`, already concatenated into `BF:start`; kept as the readable source/fallback copy. | Reference/source fallback; normal boot uses the copy inside `BF:start`. |
| `IF:UTIL.FTH` | 1,600 B | Source for `utilities`: `type-slice`, the re-entrant BF slice-chain loader and `need` word helpers. | Source fallback when `util-dict` is absent/stale; also loaded explicitly by `s" utilities" need`. |
| `IF:DEV.FTH` | 10,437 B | Source for `dev`: device-prefix parsing (`BF:`, `SD:`, `IF:`) and hook cells for the directory/copy/rename/delete/save/run/load tools. | Source fallback for `util-dict`; loaded with `s" dev" need`. |
| `IF:SDEXP.FTH` | 14,242 B | Source for `sd-expansion`: raw-sector buffer and `sd-read`/`sd-write`/`block`/`save-block`, FAT directory listing, `sd-copy-word`/`sd-rename-word`/`sd-list-word`/`sd-run-word`/`sd-save-word` and the BF/SD/IF hooks. | Source fallback for `util-dict`; loaded with `s" sd-expansion" need` on non-Lila starts. |
| `IF:SDINC.FTH` | 713 B | Optional `sd-inc` module: the legacy raw-sector `include ( first count -- )` loader for source text stored directly in card sectors. It allocates an 11-sector buffer only when loaded. | On demand with `s" sd-inc" need`; not needed for normal FAT files. |
| `IF:SHELL.FTH` | 2,892 B | Forth wrappers for the native shell command bodies (`dir`, `copy`, `rename`/`ren`, `delete`/`del`, `list`, `ted`, `help`, `cls`, `load`, etc.) via the kernel `shell-cmd` bridge. `load` stays Forth-side because it evaluates source; `run`/`forth`/`shell` now route to `bye`/the native shell because `FORTH.EXE` owns the active slot. | Loaded with `util-dict`; source fallback for `util-dict`; `shell-init` clears the old resident shell hook cells. |
| `IF:SHELLUI.FTH` | 1,793 B | Legacy Forth implementation of the interactive shell loop (older `shell-boot`/`sh-cmd` design). The current shell is the native BF `shbin`, so this file is not loaded by the boot path. | Historical source copy retained on IF; not used by current boot. |
| `IF:HELLO.FTH` | 366 B | Small demo source defining `hello`, which prints `hello from the user flash`. | `load hello` or `s" hello" need`; useful smoke test for the IF loader. |

---

## 4. On-demand platform modules (IF:)

| Path | Size | Purpose | When / by what |
|---|---:|---|---|
| `IF:ASM.FTH` | 5,813 B | On-device Deep16 assembler: `CODE name ... END-CODE` appends machine code to the `FORTH.EXE` code window (`0x8000`–`0xFF00`) and runs through normal `next`. | `s" asm" need`; source fallback for `BF:asm-dict`; used by assembler tests and CODEd words. |
| `IF:GFX.FTH` | 3,271 B | Graphics module (`graphics`): sprite-slice copy, SIC/raster IRQ helpers (`irq-on`, `raster-line!`, `raster-on`, `split!`), palette-bank helpers, scene select and I2S/beep helpers. | `s" graphics" need`; available to games/GUI code and interactive graphics experiments. |
| `IF:AUDIO.FTH` | 4,965 B | μ-law sample player (`audio`): 128-entry μ-law decode table, blocking `sample`, background `sample-start`/`sample-stop` and FAT-file `sample-file`, streaming through the `0xE000` sound window and I2S FIFO-low IRQ. | `s" audio" need`; needed before playing `PING.ULW`/`SWOOSH.ULW` with `sample-file`. |

---

## 5. LILA profile — optional language environment

`start-mode` 3 (or `s" lila" need` from Forth) starts the on-device LILA
compiler/VM. Its dictionary and heap are precompiled snapshots; the sources
and heap file on IF are the fallback/primary file copies.

| Path | Type / size | Purpose | When / by what |
|---|---|---|---|
| `BF:lila-dict` | type 14 DICT, slices 30–46, 17 slices, 33,403 words | Precompiled LILA compiler/VM delta (`lila-native.fth`) on top of the base dictionary, with `init_xt = h-init` so the heap resets after restore. | Loaded by `start-path` in `start-mode` 3 (or manually with `s" lila-dict" load-dict`); the source fallback `LILA.FTH` is loaded by `s" lila" need`. |
| `BF:free` | slices 52–63, 12 erased slots | Free BF slots for user-created files via `fcreate`/`falloc`. | The prepared LILA heap is `IF:LILA.HEP`; the old BF `lila-heap` copy is omitted from the shipping image. |
| `IF:LILA.FTH` | 123,010 B text | Stripped source of the native LILA compiler and bytecode VM (`lila/native/lila-native.fth`), defining the `lila` session, lexer/parser/compiler, heap/GC and VM. | Loaded when `lila-dict` is not used or explicitly with `s" lila" need`; streamed from IF in ~61 × 2,040-byte source chunks. |
| `IF:LILA.HEP` | 47,994 B heap file | Primary file form of the prepared LILA library heap snapshot: 18 meta cells, 128 name-length cells and the heap cells captured after `!lib`. Checked against the `FORTH.EXE` build id/version. | `l-load-heap` reads this IF file first; if absent or invalid it falls back to compiling `lila-lib` (no BF heap slice is shipped). |
| `IF:LILALIB.FTH` | 5,769 B text | Optional library prelude compiled by `!lib` (`math`, `string`, `table`, `pcall`, etc.). | `!lib` in LILA; source fallback when neither heap snapshot can be restored. |
| `IF:LILASD.FTH` | 10,682 B text | LILA file-tool extension (`s" lilasd" need` after `s" lila" need`): installs the SD/IF/BF branches for `!load`, `!save`, `!edit`, `!copy`, `!delete` and `!rename`. | Loaded on demand inside LILA; uses the `sd-base` FAT core and BF slice tools. |

---

## 6. Editor, games and applications

All `.EXE` files are chunked `0xD16E` executables launched from the native
shell with `run name` or by typing the bare application name. `FORTH.EXE`
(§2) is the active-slot application for the Forth environment; the games use
the same active slot. `TED.EXE` is the one special/resident executable.

| Path | Type / size | Purpose | When / by what |
|---|---|---|---|
| `IF:TED.EXE` | `0xD16E`, 7,646 B, FAT attr `0xE0` | The full-screen text editor (`asm/ted.asm`). Runs in the special slot `CS=0x7000`, `DS=SS=0x8000` with its own stack; edits a BF TEXT chain (`ted BF:name`) or an IF/SD FAT file (`ted IF:NAME.TXT`, `ted SD:NAME.TXT`); no name starts an unnamed buffer. Receives the launcher startup block at `DS:0x2F00`. | Launched by shell `ted` or `run TED.EXE`; returns to the shell on exit. |
| `IF:PACMAN.EXE` | `0xD16E`, 15,636 B | Pac-Man game application, chunked into the shared active slot (`CS=0x5000`, optional data `0x6000`). | `PACMAN` or `run PACMAN` from the native shell (or another shell capable of launching `.EXE`s). |
| `IF:FLAPPY.EXE` | `0xD16E`, 28,692 B | Flappy game application, active-slot executable; includes its tile/art data in the application image. | `FLAPPY` or `run FLAPPY.EXE` from the native shell. |
| `IF:FROGGER.EXE` | `0xD16E`, 20,006 B | Frogger game application, active-slot executable; includes its tile/art data. | `FROGGER` or `run FROGGER.EXE` from the native shell. |
| `IF:GAMES.FTH` | 989 B text | Legacy BF-slice games menu (`s" games" need`): scans BF type-4 entries with the game flag and runs one by slice. The shipping BF image has no content/game slices, so games are launched as `.EXE` files from the shell; this file is retained for developer content builds/legacy source. | Not loaded by the normal shipping boot; explicit `s" games" need` only. |
| `IF:SNAKESI.FTH` | 5,099 B text | Snake phase 0 / proof-of-concept Forth game (`snake-simple`). Board is 38×22 double tiles; basic single-tile movement and WASD/arrow controls. | Forth prompt: `s" snake-simple" need` then `snake`. |
| `IF:SNAKEPR.FTH` | 52,240 B text | Snake phase 1 (`snake-pretty`): smoother populated art, nicer tiles/fruit variants, sound effects; includes its own art/audio code. | Forth prompt: `s" snake-pretty" need` then `snake`. |
| `IF:SNAKEFU.FTH` | 76,379 B text | Snake phase 3 (`snake-full`): full game with pre-rendered 4-pixel phase head/tail tiles for gliding motion, levels/obstacles/score and bundled art. | Forth prompt: `s" snake-full" need` then `snake`. |
| `IF:SNAKEAR.FTH` | 43,202 B text | Standalone Snake procedural art-tile source (`snake-art`), separate from the full game files; the pretty/full game files also embed their own art, so this is for art reuse/custom builds. | Loaded explicitly (`s" snake-art" need` or `load SNAKEAR.FTH`) when working on art. |
| `IF:CHESS.FTH` | 26,105 B text | The Forth chess engine (`CHESS.F` port by Lennart Benschop/Jeff Fox): move generation, rules, levels, search and deferred GUI hooks. | `s" chess" need`; normally pulled in by `CHESSUI.FTH`, or loaded alone for the text engine. |
| `IF:CHESSUI.FTH` | 26,862 B text | Tile GUI front end for chess (`chessui`): draws board/transcript/status/clock, handles cursor/typed moves, timeouts, promotion and sound cues. Automatically does `s" chess" need`; loads `CHESSUI.BIN` on first use. | `s" chessui" need` then `chessui` (or `chessui-draw` for the static screen). |
| `IF:CHESSUI.BIN` | `0xD16F` typed PACKED (type 8), 17,130 B | Packed chess GUI asset loaded by `CHESSUI.FTH` through `obj-load` into segment `0xD000`: header (`0xD16C`, version 1), 206 tile slots, 206 × 32 art words, 208 cell-map cells, 4 hourglass frames, 512 italic restore words and 9 sound-cue words. Replaces the former separate chess art/sound text sources. | Loaded on first chess GUI use (`cui-load`); not a Forth source file. |

The shipping IF volume contains no `ASSETS.BIN`, `FITDEMO.BIN`,
`CHESSART.FTH` or `CHESSSND.FTH`. The retired `fitdemo` pack is archived at
`archive/fitdemo/FITDEMO.BIN` and chess art/sound data now lives inside
`CHESSUI.BIN`.

---

## 7. Samples and final files

These two raw μ-law files are the last content on IF and are played only
after loading `AUDIO.FTH`.

| Path | Size | Purpose | When / by what |
|---|---:|---|---|
| `IF:PING.ULW` | 2,442 B | Short raw G.711 μ-law ping sample; useful quick audio check and used by `sample-file`/slice tests. | `s" audio" need` then `s" PING.ULW" sample-file`; uses the active FAT device (`IF:` default). |
| `IF:SWOOSH.ULW` | 22,311 B | Two-second raw G.711 μ-law swoosh sample; streams the full file into the `0xE000` sound window and plays in the background from the I2S FIFO-low IRQ. `sample-stop` stops it. | `s" audio" need` then `s" SWOOSH.ULW" sample-file`; the old BF `swoosh` slice is not part of the shipping boot layer. |

## Regenerating and flashing

The builders derive the two stores from the same manifests:

- `scripts/make_slices.mjs` packs BF objects and the content metadata;
- `scripts/make_dicts.mjs` captures `boot-dict`, `util-dict`, `asm-dict`,
  `lila-dict` and the `LILA.HEP` heap snapshot, and writes the IF content/image;
- `scripts/make_if_content.mjs` maps sources/apps/samples/heap/files to the
  8.3 names above and `scripts/make_if_image.mjs` formats the FAT12 volume.

```sh
npm run build:slices       # rebuild dictionaries, BF slices, IF content and image
npm run build:if           # rebuild IF image from existing content files
npm run flash:slices       # write BF slices at 0x0A0000 + incremental IF at 0x0E0000
npm run flash:image        # boot image at 0x080000 + slices + IF
npm run flash:tile         # bitstream + boot image + slices + IF
```
