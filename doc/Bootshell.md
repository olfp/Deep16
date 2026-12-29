# Bootshell — boot, loading variants and the D16 shell

Status: **current for the 2026-12-17 D16D tile build.** This document covers
the boot path from the FPGA reset vector to the native shell, the loading
variants selected at build time and from the console, and the commands of the
resident shell (`asm/shell.asm`). The call-level BIOS/BDOS reference is
[`D16ProgMan.md`](D16ProgMan.md); the Forth word reference is
[`Forth.md`](Forth.md); flash geometry and build details are in
[`User-Flash.md`](User-Flash.md), [`FLASHSTATUS.md`](../FLASHSTATUS.md) and
[`FLASHFAT.md`](../FLASHFAT.md).

## 1. Storage and memory map

The on-board 4 MiB P25Q32H config flash holds four regions:

| Region | Byte range | Size | Contents |
|---|---:|---:|---|
| Bitstream | `0x000000`–`0x06C80D` | ~434 KiB | FPGA configuration `.fs`; gap to `0x07FFFF` |
| Boot image | `0x080000`–`0x09FFFF` | 128 KiB window | 76 KiB format-2 image (`0x13000` bytes), `0xFF` padded |
| BF slices | `0x0A0000`–`0x0DFFFF` | 64 × 4 KiB | slice catalog, boot modules, dictionaries and `shbin` |
| IF FAT12 | `0x0E0000`–`0x3FFFFF` | 3.125 MiB | writable internal FAT12 volume, 45 files / 752 clusters in the shipping build |

Slice `n` lives at `0x0A0000 + n*0x1000`. The shipping BF image fills 52 of
the 64 slots (the 64-slot window is written as 262,144 bytes, with the tail
erased); slots 52–63 are free for user-created BF files:

| Slices | Object | Contents |
|---:|---|---|
| 0 | `directory` | master catalog (write-protected) |
| 1–3 | `start` | `forth/start.fth` + dict loader + `bx` helpers + `start-tail.fth` |
| 4–11 | `bdos` | full 42-function BDOS/FAT chapter (`SYSTEM`, write-protected) |
| 12–15 | `boot-dict` | DICT snapshot of the base dictionary |
| 16–23 | `base` | source fallback: `essentials` + `sd-base` |
| 24–28 | `util-dict` | DICT delta: utilities, `dev`, `sd-expansion`, `shell` wrappers |
| 29 | `asm-dict` | DICT delta: the on-device assembler |
| 30–46 | `lila-dict` | DICT delta: the LILA compiler |
| 47–51 | `shbin` | native assembly shell binary (type-4, segment `0x9000`) |
| 52–63 | free | erased slots for BF `fcreate`/`falloc` (the Lila heap is `IF:LILA.HEP`) |

Every source, executable, sample, the LILA heap file and the packed graphics
assets live on the **IF** FAT12 volume as 8.3 files: `BASE.FTH`, `UTIL.FTH`,
`SHELL.FTH`, `SHELLUI.FTH`, `DEV.FTH`, `SDEXP.FTH`, `GFX.FTH`, `AUDIO.FTH`,
`GAMES.FTH`, `LILA.FTH`, `LILALIB.FTH`, `ASM.FTH`, the chess/snake sources,
`TED.EXE`, `PACMAN.EXE`, `FLAPPY.EXE`, `FROGGER.EXE`, `FORTH.EXE`,
`PING.ULW`, `SWOOSH.ULW`, `LILA.HEP` and `ASSETS.BIN`. `TED.EXE` carries FAT
attribute `0xE0` (`ARCHIVE | SPECIAL | RESIDENT`); the other `.EXE` files use
`0x20`.

Memory map during boot and shell operation:

| Block | Segment / address |
|---|---|
| Kernel code and vectors | `CS=0x0000` (entry `0x0100`) |
| Kernel data / dictionary | `DS=0x1000` |
| Forth data stack | `SS=0x2000`, stack top `0xF000` offset |
| Return stack | `DS:0x2000`–`0x2FFF` |
| BIOS + system chapter | `CS=0x3000:0x0000` (BIOS), `CS=0x3000:0x1000` (ILL/soft-float) |
| BDOS chapter | `CS=0x4000:0x0000` |
| Active `.EXE` slot | code `0x5000`, optional data `0x6000` |
| Special `.EXE` slot | code `0x7000`, data/stack `0x8000` |
| Native shell | `CS=DS=SS=0x9000`, stack below the data block |
| I/O window | `ES=0xF000` |
| LILA heap | `0xB000` in PSRAM |

## 2. Boot process

### 2.1 Reset and flash loader

1. The CPU resets with `CS=0xFFFF`, `PC=0`, entering the 16-word boot ROM at
   `0xFFFF0`. The ROM zeroes `DS`/`SS` and jumps to `0000:0100`.
2. After the PSRAM controller powers up, `rtl/flash/flash_boot.sv` reads the
   8-word (64-word CPU space) header at flash `0x080000` through
   `boot_spi_read`, checks magic `'D16F'`, format 2 and length, and copies the
   flat image while computing CRC-16.
3. On a valid CRC it walks the format-2 chapter table and stages the DS
   mirror (`DS=0x1000`), the dense BIOS and system chapters at `CS=0x3000`, the
   four-window BDOS read-slice core at `CS=0x4000`, the relocated Forth
   headers and high-DS cells. A bad header or CRC sets `boot_err` and holds
   the core in reset.
4. The loader releases the core at entry `0x0100`.

The boot image carries only the BDOS read-slice core (entry, dispatch,
function 11, SPI/slice helpers). The full BDOS chapter is loaded natively in
step 2.3; no Forth word is involved.

### 2.2 Kernel bring-up

`forth_start` (`asm/forth_nano.asm`) sets the segments and stack, installs the
SWI/ILL/IRQ vectors, configures `PSW` with `ER=8`/`DE=1`, enables interrupts,
and sets the ILL save stack with SWI function `0xFF`. It then calls BIOS
`binit` (function 1), polls BIOS `ps2-step` (function 24) until the non-blocking
PS/2 setup is idle, clears all 64 OAM descriptors, and homes the cursor.

### 2.3 Native BDOS chapter load

On the D16D/D16SEG build the kernel runs `boot_bdos_load` before the shell or
the Forth boot script. It uses the staged BDOS read-slice core (function 11)
to read the BF `bdos` slice chain, validates the first slice header (magic
`0xD16B`, segment `0x4000`), and copies all 42 functions into `CS=0x4000`.
Missing or invalid `bdos` slices leave the staged read-slice core in place.

### 2.4 Native shell check and `start-mode`

`boot_shell_prepare` then looks up and loads the BF `shbin` binary into
segment `0x9000` (BDOS functions 2 and 3) and reads the first slice of
`start` to test its first line, `N start-mode`:

- **`start-mode = 1` (shipping default):** the kernel jumps to the native
  shell at `0x9000:0x0000` before running the Forth boot script. The shell
  clears the screen, prints `Deep16 shell` and
  `IF: default; type help for commands`, and waits at `shell> `.
- **`start-mode = 0, 2 or 3`:** the shell is skipped and the kernel proceeds
  directly to the baked Forth boot script.

The Forth boot script is generated from `forth/boot.fth` and baked into the
kernel image. At top level it executes `1 screen`, which loads the `start`
chain from BF (including `forth/start-tail.fth`), and then calls
`start-path`.

`start-path` restores `boot-dict` when the snapshot is valid, otherwise falls
back to the source object `base` (`essentials` + `sd-base`). It then clears
`boot-loaded` and acts on `start-mode`:

| `start-mode` | Result |
|---:|---|
| 0 | base only; used by `make_dicts` to capture `boot-dict` and by tests |
| 1 | native shell first; `forth` runs `util-load` (`util-dict`, or source fallback) and enters the Forth `> ` prompt |
| 2 | `util-load` + `asm-load` (`util-dict` + `asm-dict`, with source fallback); Forth `> ` prompt |
| 3 | restore `lila-dict` (or load `lila` source) and start the LILA session |

After `start-path`, any pending shell `load` line queued at DS `0xFA20` is
evaluated. A source fallback prints `Loading <name>`.

Entering Forth from the shell is a kernel return, not a fresh reset: the
native shell returns through `boot_shell_back`, the kernel resets the Forth
interpreter state (`DS`, `SS`, `ES`, `PSW`, stack, `>IN`, `TIB`), and resumes
at `boot_after_shell_check` so `start-path` runs for mode 1 (loading
`util-dict` and the Forth shell wrappers). The native shell stays resident;
typing `shell` at the Forth prompt re-enters it without reloading any source.

## 3. Loading variants

### 3.1 Build-time start modes

The first line of `forth/start.fth` selects the image's default path:

```forth
1 constant start-mode
```

`scripts/make_slices.mjs` rewrites that line for `buildSlices({ startMode })`;
`scripts/make_dicts.mjs` builds mode 0 to capture `boot-dict`, mode 1 to
capture `util-dict`, mode 2 for `asm-dict` and a fresh base boot for
`lila-dict`. A board image is changed to another mode by editing that line in
`forth/start.fth` and rebuilding/flashing slices; no boot menu exists.

### 3.2 Device prefixes and default volume

The native shell and the Forth tool wrappers use the same device names:

| Prefix | Volume | Notes |
|---|---|---|
| *(none)* | `IF:` | default for shell commands and Forth `load`/`run`/`dir`/`list`/`save` |
| `IF:` | internal FAT12 config-flash volume | writable; `0x0E0000`–`0x3FFFFF` |
| `SD:` | external FAT32 SD card | writable; first MBR partition; media-checked |
| `BF:` | config-flash slice catalog | system/boot layer; mostly write-protected |

If the default `IF:` volume is absent or cannot mount, `dir`, `list` and
`run` with no explicit prefix fall back to the BF slice catalog. Explicit
`IF:`/`SD:`/`BF:` never silently fall back. `BDOS 41` selects the active FAT
device (`0` = SD, `1` = IF); changing it invalidates open FAT handles.

### 3.3 Source and dictionary loading

| Mechanism | Default | Behaviour |
|---|---|---|
| `boot-dict` | BF DICT | fixed-address snapshot restored by `start-path`; guards magic, version, dictionary bounds, `here`, wordlist head, image build id and checksums |
| `base` | BF TEXT | source fallback if `boot-dict` is missing/stale; `essentials` + `sd-base` |
| `util-dict` | BF DICT | delta with utilities, `dev`, `sd-expansion` and the Forth shell command wrappers; source fallback `utilities`/`dev`/`sd-expansion`/`shell` |
| `asm-dict` | BF DICT | delta for the on-device assembler; source fallback `asm` |
| `lila-dict` | BF DICT | delta for the LILA compiler; source fallback `lila`, then start Lila |
| `LILA.HEP` | IF file | prepared LILA library heap restored for a fresh session; source fallback compiles `lila-lib` (the BF HEAP fallback is not shipped so BF user slots stay free) |

At the Forth prompt:

- `s" name" need` loads a BF slice chain by name and falls back to an IF text
  file through `need-if` (`if-need-xt`) when the slice is absent. A nested
  `need` inside sampled source is re-entrant; depth is limited to two nested
  levels and reports `chain: too deep` beyond that.
- `load <name>` is the user-facing Forth loader. It parses the next token,
  selects `IF:` by default (or an explicit `BF:`/`IF:`/`SD:` prefix), tries
  the FAT file (appending `.FTH` when no dot is present), then falls back to
  BF slices; a miss prints `load: not found: <NAME>.FTH`. At the initial
  native shell prompt, `load <name>` queues the whole line and returns to the
  kernel; the Forth boot path evaluates it once Forth starts.
- `s" name" save-dict` captures the running dictionary as a new DICT profile
  chain (BF) and reports word/slice counts; the old entry is replaced after
  the new chain is written.
- `screen ( n -- )` remains the BF slice-chain interpreter used at boot for
  `start` and for BF source slices; the shipping image keeps only boot-layer
  slices in BF, while the content sources are on IF.
- `s" graphics" need`, `s" audio" need`, `s" games" need`, `s" sd-inc" need`
  and `s" lilasd" need` remain on-demand module loads. `base` already
  provides the SD/FAT core in `sd-base`; `dev` and `sd-expansion` are loaded
  with `util-dict` in start modes 1 and 2.

### 3.4 Executables (`.EXE`) and slots

The IF volume's `*.EXE` files use the chunked `0xD16E` format, version 1:

| Header word | Field |
|---:|---|
| 0 | magic `0xD16E` |
| 1 | version `1` |
| 2 | flags |
| 3 | 16-bit wrapping checksum over the chunk descriptors and payload |
| 4 | entry segment |
| 5 | entry offset |
| 6 | chunk count (up to 32) |
| then, per chunk | segment, offset, word count, payload words (little-endian) |

The shell validates magic, version, checksum, entry point, segment bounds and
truncation before copying chunks. Loading variants:

- **Active slot:** default `.EXE`s chunk into `CS=0x5000` and optional data at
  `0x6000` (`FORTH.EXE`, `PACMAN.EXE`, `FLAPPY.EXE`, `FROGGER.EXE`). The shell
  preserves the resident shell, kernel state and caller's stack around the far
  call, then restores the console scene (BIOS f25 `reset-gfx`) after an
  ordinary active app.
- **Special slot:** a FAT attribute with bit 6 (`0x40`) marks a special
  executable; bit 7 (`0x80`) must accompany it. `TED.EXE` is `0xE0`. Special
  executables are discovered from the attribute, not a table, and run with
  `CS=0x7000`, `DS=SS=0x8000` and a private stack; `call-far` restores the
  caller's active-slot contents and stack afterwards. Attribute `0x80` without
  `0x40` is rejected with `invalid attribute`.
- **BF binary:** `run BF:<name>` uses the BF slice loader (`BDOS 2` lookup and
  `BDOS 3` load) for a type-4 binary block, then far-calls it and resets the
  graphics scene.
- **Bare name resolution:** from the native shell, an unknown command is
  tried as an `.EXE` on default `IF:` (`.EXE` appended); a miss prints
  `<NAME>.EXE: not found`. From the Forth prompt, normal dictionary lookup
  runs first; an unknown top-level token is offered to the resident shell hook
  (`shell-try`), which accepts a valid `.EXE` name or `BF:` target. Built-in
  shell commands such as `dir` win over an identically named `DIR.EXE` unless
  the file is named explicitly (`DIR.EXE`).
- **`FORTH.EXE`:** a valid active-slot image (`0x5000` + data chunk at
  `0x6000`) used for the IF executable set; the actual Forth interpreter and
  shell remain resident, so running it returns cleanly to the prompt.

### 3.5 Forth/Lila switching

- From the shell, `forth` prints `Hello DeepForth!` and leaves the native
  shell to the kernel continuation; mode 1 then loads `util-dict` and enters
  Forth.
- From Forth, `shell` call-fars to `0x9000:0x0000` directly; no source is
  reloaded. The Forth wrappers are still loaded, and their commands use the
  kernel `shell-cmd` bridge (`0x9000:0x0010`) to run the same native command
  bodies, with `load` kept Forth-side because it evaluates source.
- Lila starts only from `start-mode` 3 (or by loading `lila` from Forth);
  `!lib` loads `lila-lib`, and a fresh session restores the prepared
  heap snapshot from `IF:LILA.HEP` (there is no BF `lila-heap` slice in the
  shipping image; BF slots 52–63 are free for user BF files).

## 4. Shell command reference

The resident shell (`asm/shell.asm`) reads one line, uppercases tokens, and
dispatches on the first token. Commands are case-insensitive. It prints
`shell> ` and leaves the prompt up after errors.

| Command | Syntax | Action |
|---|---|---|
| `help` | `help` | prints `commands: dir copy rename/ren delete/del run load list ted forth shell cls` |
| `dir` | `dir [pattern]` | lists default `IF:`; explicit `BF:`, `IF:` or `SD:` selects a volume. FAT rows show `NAME SIZE` in three columns, BF rows show `NAME/TYP START`. No pattern lists all. Patterns are case-insensitive: trailing `*` is a prefix match (`dir TED*`, `dir IF:*.EXE`); `*` alone lists all; `*.EXT`, `*/TYP` or `*-TYP` select by extension/type; any other `*` reports `dir: bad wildcard`. Bare `dir` with no IF mount falls back to BF. |
| `list` | `list <name>` | prints a text file (default `IF:`, or `BF:` slice, `IF:`/`SD:` FAT file). On FAT, a name without a dot gets `.FTH` appended; on BF the name is lowercased and looked up in the slice catalog. Missing file prints `list: not found: <name>`. |
| `copy` | `copy <src> <dst>` | copies within one FAT volume (`IF:`→`IF:` or `SD:`→`SD:`), preserving the FAT attribute byte; two independent handles are used. `copy: same file` for equal names, `copy: invalid attribute` for bad special bits, `copy: BF to BF is not supported` for BF or mixed BF/FAT targets, and `copy: source and destination are on different FAT volumes` for SD↔IF. Success prints `copied`. |
| `rename`, `ren` | `rename <old> <new>` | renames a short 8.3 entry in place on one FAT volume via BDOS 9; attributes and data are kept. BF and cross-volume renames are refused (`rename: BF: not supported`, `rename: both names must be on one volume`); existing destination prints `rename: destination exists`; success prints `renamed`. |
| `delete`, `del` | `delete <name>` | deletes a FAT file on `IF:`/`SD:` (chain and directory entry, flushing the IF cache) or clears a BF slice directory entry via BDOS 28. A missing argument prints `delete: missing name`; a successful delete prints nothing (the Forth wrapper returns to `ok`). |
| `run` | `run <name>` | runs an `.EXE` (default `IF:`, bare name gets `.EXE`) or a `BF:` type-4 binary. In the native shell it validates the executable and runs it in the active or special slot; missing prints `<NAME>.EXE: not found`, bad syntax `run: bad name`, malformed file `: bad executable`. The Forth `run` wrapper also routes legacy FAT app files (`0xD16B`) through `sd-run-word`; `obj-load` handles typed `0xD16F` objects. |
| `load` | `load <name>` | loads and evaluates Forth source (default `IF:`, explicit `BF:`/`IF:`/`SD:`). In the initial shell this queues the line for the Forth boot path; the Forth `load` word performs the evaluation. |
| `ted` | `ted [name]` | launches `TED.EXE` in the special slot. No name opens an unnamed buffer; `ted IF:NAME.TXT` / `ted SD:NAME.TXT` edits a FAT file; `ted BF:name` edits a BF TEXT chain. The launcher passes a startup block at `DS:0x2F00` (`magic 0x2ED7`, device, flags, length, name). |
| `forth` | `forth` | leaves the shell and enters Forth (`Hello DeepForth!`, then the `> ` prompt after `util-dict` loads in mode 1). |
| `shell` | `shell` | no-op inside the native shell; at the Forth prompt (or via the Forth wrapper) returns to the resident shell without reloading it. |
| `cls` | `cls` | clears the tile console and homes the cursor (BIOS `binit`). |

Unknown commands are tried as `.EXE` names on default `IF:`; for example
`depth . cr` in the shell reports `DEPTH.EXE: not found` and stays in the
shell. From the Forth prompt, the shell command words are wrappers over the
same native bodies; their command IDs are:

| ID | Word(s) | ID | Word(s) |
|---:|---|---:|---|
| 1 | `dir` | 7 | `list` |
| 2 | `copy` | 8 | `ted` |
| 3 | `rename` / `ren` | 9 | `help` |
| 4 | `delete` / `del` | 10 | `shell` |
| 5 | `run` | 11 | `cls` |
| 6 | `load` (native command) | 12 | `forth` |

## 5. Examples

```text
shell> help
shell> dir
shell> dir IF:*.EXE
shell> dir BF:
shell> dir SD:FROG*
shell> list IF:HELLO.FTH
shell> copy IF:TED.EXE IF:TED2.EXE
shell> ren IF:TED2.EXE IF:ED2.EXE
shell> delete IF:ED2.EXE
shell> run FROGGER
shell> ted IF:NOTES.TXT
shell> load IF:CHESSUI.FTH
shell> forth
> 1 2 + . cr
3  ok
> shell
shell>
```

At the Forth prompt the same file tools are ordinary words, e.g.
`s" persist-if" save IF:PERSIST.TXT`, `list IF:PERSIST.TXT`,
`delete IF:PERSIST.TXT`, `s" HELLO.FTH" need`, and `s" graphics" need`.
`save` remains a Forth word (it saves a buffer as a BF TEXT chain or a FAT
file; default `IF:`, explicit `BF:`/`IF:`/`SD:`).

## 6. Build and test entry points

```sh
npm run build:slices        # rebuild boot-dict + util/asm/lila deltas + IF content/image
npm run build:slices:source # source-only BF image for debugging/fallback tests
npm run flash:slices        # BF slices at 0x0A0000 + incremental IF at 0x0E0000
npm run flash:image         # boot image at 0x080000 + slices + IF
npm run flash:tile          # bitstream + boot image + slices + IF
npm run synth:tile          # Gowin bitstream + image
```

Relevant tests:

- `tests/shell-boot.test.js` — shell boot, `help`, `dir IF:*.EXE`, unknown
  command, `forth`/`shell` round trip.
- `tests/resident-bdos.test.js` — native BDOS chapter load before banner.
- `tests/boot-menu.test.js` — `start-mode` 1/2/3 behavior.
- `tests/fat-forth.test.js` — IF/SD commands, `.EXE` loader, special slot,
  shell errors.
- `tests/native-storage.test.js` — native BDOS/FAT/BF calls.
- `tests/chain-loader.test.js` — `load`/`need` re-entrant chains.

## 7. Related documents

- [`D16ProgMan.md`](D16ProgMan.md) — BIOS (`0..26`) and BDOS (`0..41`)
  call reference.
- [`Forth.md`](Forth.md) — DeepForth words and the Forth-side tool layer.
- [`User-Flash.md`](User-Flash.md) — config-flash layout, flashing and
  installer fallback.
- [`Memory-Map.md`](Memory-Map.md) — full memory and segment map.
- [`../FLASHSTATUS.md`](../FLASHSTATUS.md) — occupancy and phase history.
- [`../FLASHFAT.md`](../FLASHFAT.md) — BF/IF design and migration record.
