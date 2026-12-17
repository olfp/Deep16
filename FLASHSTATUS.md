# FLASHSTATUS — config-flash occupancy

Status: **layout and Phase 2–5 build 2026-12-17** (PUYA P25Q32H, 32 Mbit =
4 MiB), with the D16D tile build. The parsed bitstream occupies the first
434 KiB, the boot image sits at `0x080000`, the BF slice pool uses 63 of its
64 slots at `0x0A0000`, and the IF FAT12 volume fills `0x0E0000`–`0x3FFFFF`
with 33 files. Phase 2–5 (resident shell, IF `.EXE` packages, active/special
slots, Ted special call and FAT attributes) and the shell-first boot path are
validated in the host simulator and full test suite (1,287 tests pass); the board was not reflashed for this pass.

## ISA revision B (`LDI` zero-extension) — fit status 2026-12-15

The LDI change (!!ISAREV2.md Change B) is implemented in all four cores and in
the assembler, and the kernel, BIOS, FloatLib and every app are migrated. The
combined `main` build ships revision B with the unused timer compare/match
hardware removed and the timer prescaler shared between the millisecond and
15 kHz paths.

| netlist | LUT | ALU | logic cells | CLS | place |
|---|---:|---:|---:|---:|---|
| revision A (2026-12-14) | 6,608 | 853 | 8,529 | 4,299/4,320 | ok |
| revision B, timer compare/match removed (2026-12-15) | 6,614 | 883 | 8,565 | 4,312/4,320 (8 free) | ok |

The final 2026-12-15 tile build places, routes and generates a bitstream at
**4,312/4,320 CLS (8 free)**. Setup TNS is 0 and `dvi_pixel` closes at
86.871 MHz against 74.250 MHz. The source split (`asm/bios.asm`) keeps the
same image/BF layout; the Phase 1 native BDOS/FAT boot loader adds only
170 words in the free image tail at 0x6E80-0x6F29. The current kernel build is
`ce6aa3d24cdeb4c3` (payload CRC `0x8605`, 3,347 BIOS chapter words); it loads the
native `shbin` shell before Forth and carries the shell-cmd bridge, special
call-far metadata and the input-restore tokenizer mirrors, without moving the
image window. The JS, WASM and RTL-wasm cores, the IDE and the whole test suite
also run revision B.

## Flash layout

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| FPGA bitstream | `0x000000`–`0x06C80D` | 444,430 B (434 KiB) | parsed size of the ASCII `.fs` |
| free gap | `0x06C80E`–`0x07FFFF` | 79,858 B | below the boot image |
| boot image | `0x080000`–`0x09FFFF` | 128 KiB reserved, 76 KiB written | `0x13000`, 19 sectors |
| BF slices | `0x0A0000`–`0x0DFFFF` | 64 slots; 63 used | `0x3F000`, slices 0–62 |
| BF free | `0x0DF000`–`0x0DFFFF` | 4 KiB | 1 slot |
| IF FAT12 volume | `0x0E0000`–`0x3FFFFF` | 3,276,800 B (3.125 MiB) | 33 files, 682 clusters |

The bitstream `.fs` is 3,557,209 bytes of ASCII; its parsed binary is 444,430
bytes. The boot image is 76 KiB of flash; the rest of its 128 KiB window is
`0xFF` padding.

| Measure | Bytes | Share of 4 MiB |
|---|---:|---:|
| bitstream | 444,430 | 10.60% |
| boot image (written) | 77,824 | 1.86% |
| BF slice image | 258,048 | 6.15% |
| IF volume | 3,276,800 | 78.13% |
| used | 4,044,814 | **96.44%** |
| free | 149,490 | 3.56% |

## BF slice pool

The shipping image carries only the boot layer; apps, sources, samples and the
Lila heap file live on IF.

| Slice | Object | Slices |
|---:|---|---:|
| 0 | directory | 1 |
| 1 | start | 4 |
| 5 | bdos | 8 |
| 13 | boot-dict (DICT) | 3 |
| 16 | base | 8 |
| 24 | util-dict (DICT) | 5 |
| 29 | asm-dict (DICT) | 1 |
| 30 | lila-dict (DICT) | 17 |
| 47 | lila-heap (HEAP) | 12 |
| 59 | shbin (BINARY) | 4 |
| | **total** | **63** |

`buildSlices` refuses a shipping image above 64 slices, so the layout cannot
silently grow into the IF base.

## Phase 1: resident BDOS/FAT and native storage

The kernel now copies the full 42-function BDOS/FAT chapter from the BF
`bdos` slice chain (slices 5–12) at reset, before the banner and before any
Forth source runs. The boot image still carries only the four read-slice core
windows; the native loader (`boot_bdos_load`) replaces the old Forth `bd`
call in `boot-finish`, which remains available as a manual reload fallback. A
missing `bdos` entry leaves the staged core untouched.

Native BDOS tests cover the storage surface needed by the built-in shell:

- **IF (FAT12):** mount, `find`, create/write across clusters, remount, read
  back, rename (function 9), delete (38), and a two-handle copy through
  open/read/write/close (34/35/36/37).
- **SD (FAT32):** device select (41), SD init (30), mount (33), and the
  media-check (40) remount sequence after a card swap.
- **BF slice catalog:** directory read (1), lookup (2), fcreate (27),
  falloc/ffree (8), and fdelete (28). The shell composes BF delete/copy from
  these primitives plus slice read/write (11/7); BF rename uses the same
  directory-entry and slice-header rewrite unless rejected at command parse.

## Phase 2–5: resident shell, IF .EXE and special slots

The kernel loads the native shell binary `shbin` (BF slices 59–62, type-4
binary at segment `0x9000`) before any Forth source runs. Its interactive loop
and commands (`dir`, `copy`, `rename`/`ren`, `delete`/`del`, `run`, `load`,
`list`, `ted`, `help`, `cls`, `forth`, `shell`) are in `asm/shell.asm` — see
[`doc/Boitshell.md`](doc/Boitshell.md); the
default device is `IF:`, explicit `BF:`, `IF:` and `SD:` prefixes work, and
the `IF:` directory/run/list fall back to BF slices when the IF volume is
absent. `screens/flash/shell.fth` is the Forth-side wrapper layer: the Forth
names call the same native commands through the kernel `shell-cmd` bridge
(`0x9000:0x0010`), while `load` remains Forth because it evaluates source.
The resident hook (`DS:0xFA00`) still offers unknown top-level tokens to
`shell-try`, which now invokes native `run` for `.EXE` names.

Start-mode 1 boots into the native shell (`shell> `, banner `Deep16 shell`),
without loading Forth. The kernel starts the Forth boot script only when the
user types `forth`: it prints `Hello DeepForth!` and enters the normal Forth
`> ` prompt. `shell` at the Forth prompt call-fars back into the native shell
without reloading any source; `forth` returns to Forth. Native `load` records
the line and defers Forth loading until the boot script can evaluate it.

Forth sources, apps, samples and assets live on IF as FAT12 files. Executables
use the chunked `0xD16E` format (version 1, checksum, entry segment/offset,
up to 32 segments); the loader validates magic, version, checksum, entry
point, segment bounds and truncation, then loads chunks into the active slot
(`0x5000`, optional data `0x6000`) or a special slot and returns to the
shell. `FORTH.EXE` is a valid active-slot image, and the games
(`PACMAN.EXE`, `FLAPPY.EXE`, `FROGGER.EXE`) share `CS=DS=0x5000`.

`TED.EXE` is tagged with FAT attribute `0xE0` (archive `0x20` + special
`0x40` + resident/callable `0x80`); `0x80` without `0x40` is rejected. Any
`.EXE` with the special bit is discovered generically and called through
`call-far` with `CS=0x7000`, `DS=SS=0x8000` and its own stack, preserving the
caller's active slot, data stack and kernel state. Copy and rename preserve
the attribute byte; copy, delete and rename flush the IF write-back cache so
the change survives a remount. The flash writer skips the slice-header
write-protect check for raw IF cache sectors, including sectors whose first
word has bit 15 set.

## Build and protection

- Boot image: format 2, 64-word header + 14,400 32-bit words, payload CRC-16
  `0x8605`, build `ce6aa3d24cdeb4c3` (the native Phase 1 BDOS/FAT loader lives
  in the 0x6E80-0x6F29 free kernel gap; the shell loader uses 0x40E7, the
  `shell-cmd` word 0x48A1 and its header 0x4433, the native shell its own
  0x9000 segment and the shell hook/call-far metadata the free DS gap at
  0xFA00+ / kernel 0x2E80 block).
- Slice image: build `261217-1246 4d26cb7b`, 63 slices / 258,048 bytes,
  manifest `artifacts/image/slices.manifest.json`; the IF volume is 33 files /
  682 clusters in `artifacts/image/if.bin`.
- Tile fit (2026-12-15, merged `main` with LDI rev B and timer CLS
  recovery): Logic 8,565/8,640 (6,614 LUT + 883 ALU), CLS 4,312/4,320 (8
  free), BSRAM 26/26, registers 2,862/6,771, DSP 0.5/10, rPLL 2/2.
  `dvi_pixel` closes at 86.871 MHz against 74.250; setup TNS 0, with the
  single clk/clk_cpu clock-crossing hold endpoint reported by the tool.
- The P25Q32H configuration area can be protected with `BP = 0x38`. The
  development board normally stays unprotected (`BP = 0`); `cf-unprotect` is
  needed only before a full `flash:tile` on a protected chip.

## Flashing

```sh
npm run flash:slices   # slices at 0x0A0000 + incremental IF at 0x0E0000
npm run flash:image    # boot image at 0x080000 + slices + IF
npm run flash:tile     # bitstream + boot image + slices + IF
```

The scripts build and write only; they do not read the flash back. The IF write
compares the new image with a copy of the bytes last written and rewrites only
the prefix up to the last change, rounded to a 4 KB sector (see
[`doc/User-Flash.md`](doc/User-Flash.md)). `flash:tile` still checks the tile
asset stamp before writing.

## Sources

- `fpga/gowin/impl/pnr/deep16_board_tile_flash.rpt.txt` — fit (2026-12-15)
- `artifacts/image/slices.manifest.json`, `artifacts/image/image.manifest.json`
- `fpga/gowin/impl/pnr/deep16_board_tile_flash.fs` (ASCII bitstream)
