# FLASHSTATUS — config-flash occupancy

Status: **measured 2026-12-07** on the development board (PUYA P25Q32H,
32 Mbit = 4 MiB), with the D16D tile build of 2026-12-02 and the slice image
of 2026-12-07. The bitstream occupies the first 434 KiB, the boot image sits
at 1 MiB, and the slice pool uses 144 of its 512 slots.

## Lower 2 MiB — bitstream and boot image

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| FPGA bitstream | `0x000000`–`0x06C80D` | 444,430 B (434 KiB) | parsed size of the ASCII `.fs`; 109 sectors rounded |
| free gap | `0x06C80E`–`0x0FFFFF` | 604,146 B (590 KiB) | inside the protected lower 2 MiB |
| boot image | `0x100000`–`0x112FFF` | 77,824 B (76 KiB) written | `0x13000`, 19 sectors |
| free tail | `0x113000`–`0x1FFFFF` | 970,752 B (948 KiB) | inside the protected lower 2 MiB |

The boot image is 76 KiB of flash but only 57,399 bytes through
`0x10E036` are meaningful (50,146 are non-`0xFF`); the rest is `0xFF`
padding. The bitstream `.fs` is 3,557,209 bytes of ASCII (1,240 binary data
lines); its parsed binary is 444,430 bytes.

| Measure | Bytes | Share of 2 MiB |
|---|---:|---:|
| reserved (bitstream + full boot write) | 522,254 | **24.90%** |
| content (bitstream + meaningful boot) | 501,829 | **23.93%** |
| free | 1,574,898 (1.50 MiB) | 75.10% |

## Upper 2 MiB — slice pool

The slice area is `0x200000`–`0x3FFFFF`: 512 slots of 4 KiB. The current
image uses 144 slots (slices 0–143) and leaves 368 slots free.

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| slice image | `0x200000`–`0x28FFFF` | 589,824 B (576 KiB) | `0x90000`, 144 slices |
| free | `0x290000`–`0x3FFFFF` | 1,507,328 B (1.44 MiB) | `0x170000`, 368 slots |

Slice 0 is the directory; the other 143 slices are the objects below.

| Slice | Object | Slices | KiB |
|---:|---|---:|---:|
| 0 | directory | 1 | 4 |
| 1 | start | 1 | 4 |
| 2 | bdos | 5 | 20 |
| 7 | dict | 2 | 8 |
| 9 | boot-dict (DICT) | 2 | 8 |
| 11 | essentials | 7 | 28 |
| 18 | bootmenu | 1 | 4 |
| 19 | games | 2 | 8 |
| 21 | flappy | 8 | 32 |
| 29 | frogger | 5 | 20 |
| 34 | pacman | 4 | 16 |
| 38 | asm-dict (DICT) | 1 | 4 |
| 39 | lila-dict (DICT) | 16 | 64 |
| 55 | edit | 8 | 32 |
| 63 | graphics | 2 | 8 |
| 65 | audio | 2 | 8 |
| 67 | sd | 3 | 12 |
| 70 | hello | 1 | 4 |
| 71 | ping | 1 | 4 |
| 72 | swoosh | 6 | 24 |
| 78 | lila (compiler) | 58 | 232 |
| 136 | lila-lib | 3 | 12 |
| 139 | asm (Forth assembler) | 3 | 12 |
| 142 | ted | 2 | 8 |
| | **total** | **144** | **576** |

LILA is the largest consumer: 61 slices including its library, 42.4% of the
image. The editor is 8 slices; `ted` is a separate 2-slice app.

## Whole chip

| Measure | Bytes | Share of 4 MiB |
|---|---:|---:|
| used (reserved lower + slice image) | 1,112,078 | **26.51%** |
| free | 3,082,226 (2.94 MiB) | 73.49% |

## Build and protection

- Boot image: format 2, 64-word header + 14,400 32-bit words, payload CRC-16
  `0xdc9c`, build `857b2a09a902fe21`.
- Slice image: build `261207-0817 54c41114`, manifest
  `artifacts/image/slices.manifest.json`.
- Working tree: `7676d97` plus the uncommitted boot-menu feedback,
  `sd-dir`/auto-mount and PS/2 init fixes. The images above include all three.
- The P25Q32H `BP = 0x38` setting protects the lower 2 MiB (bitstream and
  boot image); the slice pool sits above it. The development board is
  normally left unprotected (`BP = 0`); `cf-unprotect` is needed only before
  a full `flash:tile` on a protected chip.

## Flashing

```sh
npm run flash:slices   # slice image at 0x200000
npm run flash:image    # boot image at 0x100000 + slices
npm run flash:tile     # bitstream + boot image + slices
```

The scripts no longer read the flash back or compare dumps; they build and
write only. `flash:tile` still checks the tile asset stamp before writing.

## Sources

- `fpga/gowin/impl/pnr/deep16_board_tile_flash.rpt.txt` — fit (2026-12-02):
  CLS 4,290/4,320, Logic 8,513/8,640 (6,611 LUT, 834 ALU, 178 SSRAM),
  BSRAM 26/26, registers 2,888/6,771, DSP 0.5/10, rPLL 2/2.
- `artifacts/image/slices.manifest.json`, `artifacts/image/image.manifest.json`
- `fpga/gowin/impl/pnr/deep16_board_tile_flash.fs` (ASCII bitstream)
