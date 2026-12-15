# FLASHSTATUS — config-flash occupancy

Status: **layout 2026-12-14** on the development board (PUYA P25Q32H,
32 Mbit = 4 MiB), with the D16D tile build of the same day. The parsed
bitstream occupies the first 434 KiB, the boot image sits at `0x080000`, the
BF slice pool uses 60 of its 64 slots at `0x0A0000`, and the IF FAT12 volume
fills `0x0E0000`–`0x3FFFFF`.

## ISA revision B (`LDI` zero-extension) — fit status 2026-12-15

The LDI change (!!ISAREV2.md Change B) is implemented in all four cores and in
the assembler, and the kernel, BIOS, FloatLib and every app are migrated. Its
one-line RTL edit (`imm_val = {1'b0, instr[14:0]}` instead of
`{instr[14], instr[14:0]}` in `deep16_core.sv` and `deep16_core3.sv`) does
**not** place in the GW1NR-9C, so the board bitstream and the flash were left
untouched and the new boot image must not be written next to the old
bitstream.

| netlist | LUT | ALU | logic cells | CLS | place |
|---|---:|---:|---:|---:|---|
| revision A (committed fit, 2026-12-14) | 6,608 | 853 | 8,529 | 4,299/4,320 | ok |
| revision B | 6,700 | 717 | 8,485 | 4,320 + 26 | 26 LUTs unplaced |
| revision B, `instr[15]` as the extension bit | 6,685 | 717 | 8,470 | 4,320 + 11 | 11 LUTs unplaced |
| revision B, timer compare/match removed (2026-12-15) | 6,614 | 883 | 8,565 | 4,312/4,320 (8 free) | ok |

The new netlist is 44 cells *smaller* in total but packs worse: the constant
zero in the LDI write data moves ~136 arithmetic cells from the ALU mapping to
LUTs, and the placer runs out of CLS pairs. All six `place_option` values (and
`route_option`, `-resource_sharing`, `-replicate_resources`, `-global_freq`,
`-opt_level`) were tried; the deficit is the same. `deep16_core.sv` is not
instantiated by the board build, so its edit does not matter here.

**To ship revision B on the board, reclaim ≥ 32 CLS first** (or revisit the
cell mapping with the next Gowin release). The JS, WASM and RTL-wasm cores,
the IDE and the whole test suite already run revision B; only the physical
board remains on revision A, with its matching old boot image.

The 2026-12-15 RTL change removes the unused timer compare/match hardware and
shares the timer prescaler between the millisecond and 15 kHz paths. The
scratch fit now places, routes and generates a bitstream at **4,312/4,320 CLS
(8 free)**; the board still has the revision-A bitstream until the tile build
is re-run and flashed.

## Flash layout

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| FPGA bitstream | `0x000000`–`0x06C80D` | 444,430 B (434 KiB) | parsed size of the ASCII `.fs` |
| free gap | `0x06C80E`–`0x07FFFF` | 79,858 B | below the boot image |
| boot image | `0x080000`–`0x09FFFF` | 128 KiB reserved, 76 KiB written | `0x13000`, 19 sectors |
| BF slices | `0x0A0000`–`0x0DFFFF` | 64 slots; 60 used | `0x3C000`, slices 0–59 |
| BF free | `0x0DC000`–`0x0DFFFF` | 16 KiB | 4 slots |
| IF FAT12 volume | `0x0E0000`–`0x3FFFFF` | 3,276,800 B (3.125 MiB) | 25 files, 467 clusters |

The bitstream `.fs` is 3,557,209 bytes of ASCII (1,240 binary data lines); its
parsed binary is 444,430 bytes. The boot image is 76 KiB of flash; the rest of
its 128 KiB window is `0xFF` padding.

| Measure | Bytes | Share of 4 MiB |
|---|---:|---:|
| bitstream | 444,430 | 10.60% |
| boot image (written) | 77,824 | 1.86% |
| BF slice image | 245,760 | 5.86% |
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
| 16 | base | 10 |
| 26 | util-dict (DICT) | 4 |
| 30 | asm-dict (DICT) | 1 |
| 31 | lila-dict (DICT) | 17 |
| 48 | lila-heap (HEAP) | 12 |
| | **total** | **60** |

`buildSlices` refuses a shipping image above 64 slices, so the layout cannot
silently grow into the IF base.

## Build and protection

- Boot image: format 2, 64-word header + 14,400 32-bit words, payload CRC-16
  `0x94a5`, build `f224d6439af02279`.
- Slice image: build `261214-1815 62247939`, manifest
  `artifacts/image/slices.manifest.json`.
- Tile fit (2026-12-14, with the R15 ALU-read fix): Logic 8,529/8,640
  (6,608 LUT + 853 ALU), CLS 4,305/4,320, BSRAM 26/26, registers
  2,904/6,771, DSP 0.5/10, rPLL 2/2. `dvi_pixel` closes at 84.794 MHz against
  74.250; all clocks TNS 0, with `place_option 1` / `route_option 2`.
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
`USERFLASH.md`). `flash:tile` still checks the tile asset stamp before writing.

## Sources

- `fpga/gowin/impl/pnr/deep16_board_tile_flash.rpt.txt` — fit (2026-12-14)
- `artifacts/image/slices.manifest.json`, `artifacts/image/image.manifest.json`
- `fpga/gowin/impl/pnr/deep16_board_tile_flash.fs` (ASCII bitstream)
