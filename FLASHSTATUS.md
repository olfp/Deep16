# FLASHSTATUS — config-flash occupancy

Status: **measured 2026-12-07** on the development board (PUYA P25Q32H,
32 Mbit = 4 MiB), with the D16D tile build of 2026-12-02 and the slice image
of 2026-12-08. The bitstream occupies the first 434 KiB, the boot image sits
at 1 MiB, and the slice pool uses 165 of its 512 slots.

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
image uses 165 slots (slices 0–164) and leaves 347 slots free.

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| slice image | `0x200000`–`0x2A4FFF` | 675,840 B (660 KiB) | `0xA5000`, 165 slices |
| free | `0x2A5000`–`0x3FFFFF` | 1,421,312 B (1.36 MiB) | `0x15B000`, 347 slots |

Slice 0 is the directory; the other 164 slices are the objects below.

| Slice | Object | Slices | KiB |
|---:|---|---:|---:|
| 0 | directory | 1 | 4 |
| 1 | start | 1 | 4 |
| 2 | bdos | 6 | 24 |
| 8 | dict | 2 | 8 |
| 10 | boot-dict (DICT) | 2 | 8 |
| 12 | essentials | 7 | 28 |
| 19 | bootmenu | 1 | 4 |
| 20 | games | 2 | 8 |
| 22 | flappy | 8 | 32 |
| 30 | frogger | 5 | 20 |
| 35 | pacman | 4 | 16 |
| 39 | asm-dict (DICT) | 1 | 4 |
| 40 | lila-dict (DICT) | 16 | 64 |
| 56 | edit | 8 | 32 |
| 64 | graphics | 2 | 8 |
| 66 | audio | 2 | 8 |
| 68 | sd-base | 2 | 8 |
| 70 | sd-expansion | 3 | 12 |
| 73 | sd-inc | 1 | 4 |
| 74 | dev | 2 | 8 |
| 76 | devedit | 1 | 4 |
| 77 | lilasd | 1 | 4 |
| 78 | hello | 1 | 4 |
| 79 | ping | 1 | 4 |
| 80 | swoosh | 6 | 24 |
| 86 | lila (compiler) | 59 | 236 |
| 145 | lila-lib | 3 | 12 |
| 148 | asm (Forth assembler) | 3 | 12 |
| 151 | ted | 2 | 8 |
| 153 | lila-heap (HEAP) | 12 | 48 |
| | **total** | **165** | **660** |

LILA is the largest consumer: 62 slices including its library and, with the
12-slice precompiled heap, 74 slices or 44.8% of the image. The editor is 8
slices; `ted` is a separate 2-slice app.

## Whole chip

| Measure | Bytes | Share of 4 MiB |
|---|---:|---:|
| used (reserved lower + slice image) | 1,198,094 | **28.57%** |
| free | 2,996,210 (2.86 MiB) | 71.43% |

## Build and protection

- Boot image: format 2, 64-word header + 14,400 32-bit words, payload CRC-16
  `0xddf6`, build `240f736835ac064f`.
- Slice image: build `261208-1256 38384bb6`, manifest
  `artifacts/image/slices.manifest.json`.
- Working tree: merge of `origin/main` `afbdd43` (the finished `ted` editor,
  the slice-511 bound and the precompiled Lila library heap) with the
  `sd-base`/`sd-expansion` split and the BDOS media check. The images above
  include both sides.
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
