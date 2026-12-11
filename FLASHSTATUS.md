# FLASHSTATUS — config-flash occupancy

Status: **layout revised 2026-12-10** on the development board (PUYA P25Q32H,
32 Mbit = 4 MiB), with the D16D tile build of 2026-12-02 and the slice image
of 2026-12-08. The bitstream occupies the first 434 KiB, the boot image sits
at 1 MiB, and the slice pool uses 197 of its 512 slots.

## Lower 2 MiB — bitstream and boot image

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| FPGA bitstream | `0x000000`–`0x06C80D` | 444,430 B (434 KiB) | parsed size of the ASCII `.fs`; 109 sectors rounded |
| free gap | `0x06C80E`–`0x0FFFFF` | 604,146 B (590 KiB) | inside the protected lower 2 MiB |
| boot image | `0x080000`–`0x09FFFF` | 128 KiB reserved, 76 KiB written | `0x13000`, 19 sectors |
| BF slices | `0x0A0000`–`0x17FFFF` | 224 slots transition | final cut `0x0A0000`–`0x0DFFFF` |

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

The BF slice area starts at `0x0A0000`. The transition keeps 224 slots; the final cut is 64 slots. The current
image uses 221 slots (slices 0–220) and leaves 3 of the 224 transition slots free.

| Region | Byte range | Size | Notes |
|---|---|---:|---|
| slice image | `0x0A0000`–`0x17CFFF` | 905,216 B (884 KiB) | `0xDD000`, 221 slices |
| free | `0x17D000`–`0x17FFFF` | 12,288 B | 3 slots |

Slice 0 is the directory; the other 196 slices are the objects below.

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
| 39 | util-dict (DICT) | 4 | 16 |
| 43 | asm-dict (DICT) | 1 | 4 |
| 44 | lila-dict (DICT) | 16 | 64 |
| 60 | utilities | 1 | 4 |
| 61 | bx | 1 | 4 |
| 62 | graphics | 2 | 8 |
| 64 | audio | 2 | 8 |
| 66 | sd-base | 2 | 8 |
| 68 | sd-expansion | 6 | 24 |
| 74 | sd-inc | 1 | 4 |
| 75 | dev | 5 | 20 |
| 80 | lilasd | 1 | 4 |
| 81 | hello | 1 | 4 |
| 82 | ping | 1 | 4 |
| 83 | swoosh | 6 | 24 |
| 89 | snake-simple | 3 | 12 |
| 92 | snake-pretty | 14 | 56 |
| 106 | snake-full | 1 | 4 |
| 107 | snake-art | 11 | 44 |
| 118 | lila (compiler) | 59 | 236 |
| 177 | lila-lib | 3 | 12 |
| 180 | asm (Forth assembler) | 3 | 12 |
| 183 | ted | 2 | 8 |
| 185 | lila-heap (HEAP) | 12 | 48 |
| | **total** | **197** | **788** |

LILA is the largest consumer: 62 slices including its library and, with the
12-slice precompiled heap, 74 slices or 37.6% of the image. The editor is 8
slices; `ted` is a separate 2-slice app.

## Whole chip

| Measure | Bytes | Share of 4 MiB |
|---|---:|---:|
| used (reserved lower + slice image) | 1,329,166 | **31.69%** |
| free | 2,865,138 (2.73 MiB) | 68.31% |

## Build and protection

- Boot image: format 2, 64-word header + 14,400 32-bit words, payload CRC-16
  `0xd98e`, build `fb1189232130eb41`.
- Slice image: build `261209-1016 d6cc8189`, manifest
  `artifacts/image/slices.manifest.json`.
- Working tree: merge of `origin/main` `afbdd43` (the finished `ted` editor,
  the slice-511 bound and the precompiled Lila library heap) with the
  `sd-base`/`sd-expansion` split, the BDOS media check, the new `utilities`
  slice (`edit` retired in favour of `ted`) and the `util-dict`/`asm-dict`
  boot profiles loaded by the `bx` helper. The images above include both
  sides.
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
