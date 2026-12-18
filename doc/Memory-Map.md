# Deep16 memory map

Status: **reference for the current tree**, measured 2026-10-24. Addresses of
kernel symbols drift whenever the kernel grows; the fixed hardware/BIOS/stack
addresses do not. Re-check `dict_free` and the boot-script address after a
kernel change (the assembler symbol dump is the source of truth).

This document covers:

* the CPU word-address space and segment model,
* the three builds (screen/IDE, D16MINI UART, D16nano tile),
* the D16nano/D16D fixed layout,
* MMIO (UART, keyboard, tile engine, cycle counter),
* PSRAM and the two flash devices.

All addresses are **16-bit word addresses**, not bytes, unless a section says
otherwise.

---

## 1. Address model

| Item | Value |
|---|---|
| Cell size | 16 bit |
| Physical address | 20 bit, `0x00000`–`0xFFFFF` |
| CPU-visible memory | 1,048,576 words = 2 MiB |
| Segment registers | 16-bit CS, DS, SS, ES (normal and shadow bank) |
| Physical address | `(segment << 4) + offset`, 20-bit result |
| Reset | `CS = 0xFFFF`, `PC = 0` → physical `0xFFFF0` (boot ROM) |
| Empty/unbacked read | `0xFFFF` (the halt word) |
| Unbacked write | dropped |

`0xFxxxx` addresses are non-cacheable MMIO. The boot ROM is a 16-word LUT at
`0xFFFF0`–`0xFFFFF`; the reset vector is its first word. The boot ROM zeroes
DS/SS, puts `0x0100` in R1, writes the entry at physical 0..2 and jumps to
`0000:0100`.

The vectors are physical `0x0000` (ILL), `0x0001` (hardware IRQ) and `0x0002`
(SWI); the kernel installs all three at run time. `0x0000`–`0x00FF` is the zero
page / boot staging area.

---

## 2. Build profiles

| | Screen / IDE | D16MINI (UART) | D16nano (tile) |
|---|---|---|---|
| CPU image | 1 MiB flat array | 24K-word image, PSRAM-backed | 24K-word config-flash image (1 MB), PSRAM-backed |
| BIOS entry | `0xF8000` | `0x5600` | `0x4A00` |
| Dictionary ceiling | `0x4000` | `0x5600` initially; PSRAM raises it to `0xFFF0` | `0x4A00` initially; PSRAM raises it to `0xFFF0` |
| Return stack top | `0x6F00` (grows down) | `0x5800` (grows down) | `0x5800` (grows down) |
| Data stack top | `0x7FF0` (grows down) | `0x5FF0` (grows down) | `0x5FF0` (grows down) |
| Display | `0xF1000` cell/attribute RAM | DVI text mirror, own cell RAM | `0xF1000` tilemap + tile engine |
| Console | UART `0xF0040` | UART `0xF0040` | UART `0xF0040` |
| Boot loader | none | `boot.fth` baked in image | `boot.fth` baked in image; `start`/modules from slices |
| D16D showcase | none | none | BIOS segment `0x4A00` (trampoline `0x334`, header `0x3E4`) |

The D16MINI and D16nano images both probe word **`0x6000`**. When it reads back,
the kernel moves `HERE` to `0x6000` and raises the dictionary ceiling to
`0xFFF0` (below the boot ROM), giving roughly 39,000 free words instead of the
few thousand in the 24K window.

Both stacks grow **down**. The flat 24K image puts the return stack top at
`0x5800`, only 144 words above the end of the D16MINI BIOS (`0x576F`) and 1,136
above the D16nano BIOS (`0x538F`): a deeply nested line can overwrite the BIOS.
The `D16SEG` build fixes the layout instead of the constant — see §4.4.

---

## 3. Common map

| Range | Contents |
|---|---|
| `0x00000`–`0x00002` | boot entry staging / SWI vector (runtime; vector at 2) |
| `0x00000`–`0x000FF` | zero page, interrupt vector area |
| `0x00100` | `forth_start`, conventional program/kernel entry |
| `0x0E0000`–`0x0EFFFF` | sound window (segment `0xE000`): state, μ-law table and sample payload |
| `0x0F0020`–`0x0F002F` | timer: 32-bit ms counter, 15 kHz tick, status (D16nano) |
| `0x0F0040`–`0x0F004F` | UART console |
| `0x0F0060`–`0x0F0064` | keyboard FIFO / echo cell (build-specific) |
| `0x0F0068` | low 16 bits of the CPU cycle counter on the board (Flappy's bird pick); `0xF006A` is harness-only |
| `0x0F0080`–`0x0F008F` | SPI master: SD / external flash (D16nano) |
| `0x0F00A0`–`0x0F00AF` | I2S: DATA/CTRL/STATUS (D16nano) |
| `0x0F1000` | display window (screen RAM or tilemap, build-specific) |
| `0x0F2000`–`0x0F200E` | tile control registers (tile build only) |
| `0x0F3000`–`0x0F3FFF` | tile bank window, 128 tiles per page; control 5 bit 12 selects tiles 0–127/128–255 (tile build only) |
| `0x0F4000`–`0x0F57FF` | sprite pattern bank, all 24 groups (tile build only) |
| `0x0F6000`–`0x0F60FF` | OAM / palette window (tile build only) |
| `0x0F8000` | BIOS entry in the 1 MiB screen build |
| `0x0FFFF0`–`0x0FFFFF` | 16-word boot ROM |

Addresses in the `0x0Fxxxx` range that are not decoded by the selected build
read `0xFFFF`; stores are dropped. The D16MINI UART build has no framebuffer
(`0xF1000` is not backed); the DVI text mirror keeps its cells inside the DVI
block.

---

## 4. D16nano tile build (current board)

The D16nano uses a 24,576-word flat image (`0x0000`–`0x5FFF`) in the **config
flash at 1 MB** (`0x100000`), copied to PSRAM at boot by the SPI-master boot
loader. The dictionary then continues at `0x6000`.

| Range | Contents |
|---|---|
| `0x00000`–`0x000FF` | zero page / SWI vector staging |
| `0x00100`–`0x00474` | kernel block 1 (`forth_start`, built-ins, boot entry) |
| `0x00475`–`0x004F4` | BDOS 7: flash erase/page-program driver (`fd_wren`, `fd_wait`, `fd_cmd`, part of `fd_program`) |
| `0x004F5`–`0x004FF` | free |
| `0x00500`–`0x01FFF` | kernel block 2 (primitives, interpreter, compiler) |
| `0x02000`–`0x02FFF` | threading engine `next` and built-in word code |
| `0x03000`–`0x03FCC` | kernel data, boot script, built-in headers, `rp0_base` |
| `0x03FCD`–`0x0417C` | BDOS 27–29 `fcreate`/`fdelete`/`fsize` and `fd_pack` (D16NANO builds; the dictionary moves to PSRAM) |
| `0x0417D`–`0x043FF` | free |
| `0x04400`–`0x0444E` | `serial-read` Forth wrapper (`0x4400`) and its built-in header (`0x4440`) |
| `0x04460`–`0x045FF` | free (former `fitdemo` header, code and text; archived) |
| `0x04600`–`0x0461E` | `bdos-slice` Forth wrapper (`0x4600`) |
| `0x0461F`–`0x0463F` | `gfx@`/`gfx!`/`gfx-cp` wrappers (BDOS 24–26) |
| `0x04640` | `bdos-slice` built-in header |
| `0x0464E`–`0x04670` | BDOS 7: restore the caller's segments and return |
| `0x04680`–`0x046BF` | BDOS function 11 (`read-slice`) |
| `0x046C0`–`0x046DF` | `spi-ctrl!` / `spi-xfer` built-in headers |
| `0x04700`–`0x0477F` | `spi-ctrl!` (`0x4700`) and `spi-xfer` (`0x4740`) Forth wrappers |
| `0x04780`–`0x047BF` | BDOS function 12 (`spi_ctrl`) |
| `0x047C0`–`0x047FF` | BDOS function 13 (`spi_xfer`) |
| `0x04800`–`0x0483A` | BDOS function 10 (`serial_read`) |
| `0x0483B`–`0x048A8` | BDOS 7: the rest of `fd_program` |
| `0x048A9`–`0x048DF` | free |
| `0x048E0`–`0x048E1` | `serial_read` saved R10/R11 |
| `0x048E2`–`0x048FF` | free |
| `0x04900`–`0x04987` | BDOS 14–23: palette, I2S, SIC and sound-window helpers |
| `0x04988`–`0x04995` | `slice-write` primitive (Forth entry for BDOS 7) |
| `0x04996`–`0x0499F` | free |
| `0x049A0`–`0x049C2` | BDOS 24–26: `gfx-read`, `gfx-write`, `gfx-copy` |
| `0x049C3`–`0x049FB` | BDOS 7: `bdos_fwrite` entry |
| `0x049FC`–`0x049FF` | free |
| `0x04A00`–`0x04D33` | BIOS code (dispatch, console functions 0–6, D16D `gfx_back` menu return) |
| `0x04D34`–`0x04FE0` | D16D showcase menu block (sparse; magic at `0x04DE4`, entry `0x04D34`) |
| `0x04FE1`–`0x0519B` | free, then the ILL trap handler (DIV/DIV32) at `0x05000` |
| `0x0519C`–`0x0519F` | free |
| `0x051A0`–`0x052BF` | IRQ handler (hardware vector 1), including the audio pump |
| `0x052C0`–`0x052FF` | keyboard IRQ ring (`kbd_head`, `kbd_tail`, 32 cells) |
| `0x05300`–`0x053CE` | `divtest` code (`divtest_ok_str` at `0x532E`) + UART console mirror |
| `0x053CF`–`0x053FF` | free |
| `0x05400`–`0x0548D` | D16D BDOS bridge |
| `0x0548E`–`0x0548F` | free |
| `0x05490`–`0x055FE` | PS/2 host init + sender (BIOS functions 7 and 8) |
| `0x055FF` | free |
| `0x05600`–`0x056C6` | game sound effects + table (BIOS functions 9 and 10) |
| `0x056C7`–`0x05766` | free |
| `0x05767`–`0x057EF` | SFX table and state cells |
| `0x057E0`–`0x057E3` | PS/2 saved R5/R6/LR/count cells |
| `0x057E4`–`0x057EF` | BIOS f23: one atomic SIC write (`sic-enable!`/`sic-pending!`) |
| `0x057F0`–`0x057F9` | SFX saved R4-R12 cells + frame counter |
| `0x057FA`–`0x057FF` | free |
| `0x05800`–`0x05FEF` | Forth stacks: return stack from `0x5800` down, data stack from `0x5FF0` down |
| `0x05FF0`–`0x05FFF` | stack top cells / slack |
| `0x06000`–`0x0FFEF` | PSRAM dictionary, grows up from `0x6000`; Forth segment-0 ceiling `0xFFF0` |
| `0x10000`–`0x0FFFFF` | other 20-bit segments, unused by Forth; boot ROM at `0xFFFF0`–`0xFFFFF` |

### 4.1 Selected D16nano symbols (measured)

| Symbol | Address | Meaning |
|---|---|---|
| `forth_start` | `0x0100` | kernel entry |
| `sp0_base` | `0x3000` | data-stack base cell |
| `sp_top` | `0x3002` | data-stack top cell (`0x5FF0`) |
| `tib_kbd` | `0x3024` | 128-word keyboard line buffer |
| `ok_msg` | `0x30DE` | `" ok"` string |
| `h_divtest` | `0x37CD` | `divtest` dictionary header |
| `line_out` | `0x3812` | output-produced flag |
| `ill_pc_save` | `0x3816` | interrupted PC for the ILL handler |
| `active_handler` | `0x3822` | `catch` handler cell |
| `state_var` | `0x313D` | compiler state |
| `base_var` | `0x330A` | numeric base |
| `dp_var` | `0x3817` | dictionary pointer |
| `boot_script` | `0x3C14` | baked `forth/boot.fth` source |
| `boot_ptr` | `0x3010` | next boot-script line |
| `rp0_base` | `0x3001` | return-stack base cell (`0x5800` flat, `0x2FF0` D16SEG) |
| `dict_free` | `0x3FBA` | board dictionary base (D16BOARD); generic nano keeps the old PSRAM base |
| `bd_next` | `0x2FC7` | `fcreate`'s descending slice allocator |
| `bdos_fcreate` | `0x3FFC` | BDOS 27: allocate a slice and a directory entry |
| `bdos_fdelete` | `0x40AA` | BDOS 28: clear a directory entry by name |
| `bdos_fsize` | `0x411E` | BDOS 29: text/binary payload length |
| `bios_entry` | `CS=0x3000:0x0000` | dense BIOS chapter entry / dispatch (offset 0) |
| `irq_handler` | `0x51A0` | hardware IRQ (vector 1) handler (flat image) |
| `ill_handler` | `CS=0x3000:0x1060` | dense system chapter ILL handler (`SYS_ILL_HANDLER`); flat trampoline `0x4D24` |
| `word_divtest` | `0x5300` | `divtest` code |
| `divtest_ok_str` | `0x532E` | `divtest ok` string |
| `ps2_layout` | `DS=0xFFC1` | active PS/2 layout index cell (DE 0, US 1) |
| `ps2_save_r2` / `ps2_save_r9` | `CS=0x3000:0x0044` / `0x0045` | f5 state parked across the decoder |
| `ps2_decode` | `CS=0x3000:0x0BBE` | raw event -> ASCII decoder |
| PS/2 layout tables | `CS=0x3000:0x00C4` | `bios_ps2_layout`, `layoutWords()`: 2 × 256 words (DE/US) |
| `ps2_r5` | `CS=0x3000:0x0040` | PS/2 sender's saved R5/R6/LR/count cells |
| `sfx_sv` | `CS=0x3000:0x004D` | SFX saved R4-R12 cells; `sfx_frames` at `0x0056` |
| `word_serialread` | `0x4400` | machine-speed UART block read for XMODEM (delegates to BDOS 10 at `0x4800`) |
| `word_spi_ctrl` | `0x4700` | `spi-ctrl!`: BDOS function 12 (BIOS f20) |
| `word_spi_xfer` | `0x4740` | `spi-xfer`: BDOS function 13 (BIOS f21/f22) |
| `bd_count` | `0x2FB8` | cell count for BDOS 23 (`snd-cpy`), 26 (`gfx-cp`) and 7 (`fwrite`) |
| `bdos_fwrite` | `0x49C3` | BDOS 7: erase and program one 4 KiB slice |
| `word_slice_write` | `0x4988` | `slice-write ( src slice u -- r )`, the Forth entry for BDOS 7 |
| `bios_f23` | `CS=0x3000:0x072C` | atomic SIC write: `R1` = mask, `R2` = `0xB0`/`0xB2` |

The D16D showcase is now only the menu: a four-word header at `0x3E4`
(`0x0D16`, format 1, entry `0x334`), a trampoline at `0x334`, the menu code at
`0x500`, its `scene_init`/`draw_text` copies at `0x400` and a BDOS bridge at
`0xA00`. Flappy, Frogger and Pac-Man are type-4 slices in config flash; the
menu looks a name up (BDOS function 2), loads the slice (function 3) and
far-jumps to the segment the slice names with `R10`/`R11` as the return pair.

| App | Slice | Segment |
|---|---|---|
| Editor (native, EDITPLAN) | 21 | `0x0800` (code; data `0x0900`) |
| Pac-Man | 22–25 | `0x2000` |
| Flappy | 26–33 | `0x5000` |
| Frogger | 34–38 | `0x0600` |

The Frogger slice carries its own art: a tile pack at `0x1000` (magic
`0x0A57`, count, then index + 32 words per tile) and a sprite pack at
`0x2000` (magic `0x0A58`, count, then group + 256 words per 32x32 frame).
Its entry copies both into the `0xF3000` / `0xF4000` windows and the palette
into the art and sprite banks of set 2, so the baked `tilefont.hex` and
`birdsprite.hex` stay the menu's. The tile pack also carries the home-row
hedge and bay art at tiles 26–38. Code and state stay below `0x1000`
(`FROGGER_LIMIT`); the state block starts at `0xA00`, with the frog's x, lane,
hop counter, death countdown, filled bays, level, pause, game state, lives,
score, hi-score, extra-life flag, HUD flags and facing at `0xA30`–`0xA3F`.
Each of those blocks carries its tile art at segment offset `0x1000` (magic
`0x0A57`, tile count, then index + 32 words); the menu copies it into the tile
bank before entering the game, because the three art sets overlap (14 + 24 +
79 tiles in 79 usable slots). The bitstream bakes only the console font.

Pole is **developer-only** and is not in the default slice image. Build a
local image with
`node scripts/make_slices.mjs --with-pole` (or `npm run flash:slices:pole`),
then launch it with `s" pole" game-run`; the menu no longer binds R. It
carries its own raw art blocks at `0x1000`/`0x1400`/`0x2600` and copies
them in itself, because its tile block is not a `0x0A57` art pack and the
menu's standard tile copy skips it. Its segment layout is:

| Offset | Contents |
|---|---|
| `0x0000` | the slice entry |
| `0x0100`–`0x03FF` | the renderer and its helpers |
| `0x04B0`–`0x051F` | the state, the scratch cells and the band descriptors |
| `0x0520`–`0x053F` | the harness's own cells (the frame counter, the report helpers) |
| `0x0580`–`0x05BF` | the report strings |
| `0x0600`–`0x08FF` | the board/game driver and its helpers |
| `0x0A00`–`0x0AAF` | the curve, width, hill and sprite tables |
| `0x0B00`–`0x0B31` | `pole_dirty_prepare`, the dirty-redraw helper |
| `0x0C00`–`0x0C2F` | `pole_art_copy`, the bank copy |
| `0x1000`–`0x13FF` | the tile art: 32 tiles of 32 words (slots 96–127) |
| `0x1400`–`0x25FF` | the sprite art: 18 groups of 256 words (groups 0 and 17 = the player halves) |
| `0x2600`–`0x262F` | the palettes: the text, art and sprite banks of set 0 |

The tables moved out of `0x0400` because the renderer and the state helpers
grew past it; `pole_state.asm` holds `pole_dirty_prepare` at `0x0B00`, and the
art copy follows at `0x0C00` because the game driver reaches `0x08FF`.

The copy routine (`asm/pole/pole_art.asm`) moves the three blocks into the
tile bank at `0xF3C00` (tile 96), the sprite bank at `0xF4000` (group 0) and
the palette window at `0xF6080` (set 0, bank 0). It leaves the console font
(tiles 0–95) and the bird sprite (group 24) alone.

The `0x4350` gap is still free (`dict_free = 0x3FA3`), and the D16D BIOS owns
its code and data inside the dense `CS=0x3000:0x0000`–`0x0D4E` chapter: the
physics/PS/2/sound routines and their cells are chapter-relative, not in the
flat `0x4A00..` window. The legacy flat compatibility BIOS (non-D16D) still
uses the old `0x4A00` layout. Frogger is the
reference use of per-row scrolling (control 6): ten lanes each keep their own
coarse start and fine phase.

BIOS function 6 (`gfx`) checks the header,
parks the Forth R5/R6, jumps to the entry, and on return clears the
tilemap/scroll/OAM/cursor. The board's kernel calls it during boot, so the
menu is the power-on screen (Flappy, Pac-Man, Frogger, Forth, or Flappy
automatically after ten seconds).

### 4.2 D16nano stack cells

* `sp0_base` (`0x3000`) is the data-stack empty/base cell.
* `sp_top` (`0x3002`) holds `0x5FF0`; `SP` starts there and grows down.
* `rp0_base` (`0x3001`) holds `0x5800` in the flat map and `0x2FF0` in the
  `D16SEG` map. The flat map's return stack grows **down** from `0x5800` into
  the free tail `0x55D3`–`0x57FF`; the `D16SEG` build moves it to DS
  `0x2000`–`0x2FFF` and keeps it out of the BIOS gap entirely (§4.4).
* The flat stacks share the `0x5800`–`0x5FFF` window; a deep mixed recursion
  can collide, as on the other builds. The `D16SEG` build gives each stack its
  own window instead (§4.4).

### 4.3 D16nano dictionary

* Static image ends at `dict_free = 0x3FCD`; in D16NANO builds the file API occupies `0x3FCD`–`0x417C` and the dictionary lives in PSRAM. `0x417D`–`0x49FF` is the free gap
  before the BIOS at `0x4A00`.
* On PSRAM the boot probe moves `HERE` to `0x6000`; the runtime dictionary and
  the boot definitions (`free`, `mem`, `divtest` header, etc.)
  live there.
* The ceiling is `0xFFF0`; `free` reports about 39,212 words after the baked
  script definitions (the exact number depends on the script/word set).
* The D16D showcase is **not** in the dictionary; it is a fixed block in the
  BIOS segment of the image/PSRAM.
* The D16D `D16SEG` build takes its dictionary base from `dict_free`
  (`0x3FA3` today) and reports the remaining words in the high PSRAM window
  (§4.4).

### 4.4 Segmented map (`D16SEG`, current board)

`D16SEG` is defined in `fpga/gowin/d16tile_flash.sv`; the text and packed
builds keep the flat map above. `rtl/flash/flash_boot.sv` scatters the flat
image into these segments (the CRC covers the flash read; the read-back verify
was dropped for the read port):

| Segment | Physical | Contents |
|---|---|---|
| `CS=0x0000` | `0x00000` | minimal boot kernel (`asm/boot.asm`) with zero page/vectors, flat ILL trampoline `0x4D24`, IRQ handler `0x51A0`, BDOS/shell loader; flat-staged showcase `0x4A00`. No Forth VM/dictionary lives here. |
| `DS=0x1000` | `0x10000` | resident system data: keyboard ring `0xF000`–`0xF085`, `spi_caps`/`ps2_layout` `0xFFC0`–`0xFFC1`, shell bridge cells `0xFA00`–`0xFA2F` |
| `SS=0x2000` | `0x20000` | Forth data stack, top `0xF000` (64K word window) |
| `CS=0x5000` / `DS=0x6000` | `0x50000` / `0x60000` | `IF:FORTH.EXE` active-slot app: code at `CS=0x5000` entry `0x0100`, private dictionary at `DS=0x6000` (`0x3FA5`.. ceiling `0xFB60`, relocated headers `0xFB70`–`0xFFB3`), return stack `DS:0x2000`–`0x2FFF` |
| `CS=0x7000` / `DS=0x8000` | `0x70000` / `0x80000` | special app slot (TED only) |
| `CS=0x3000` | `0x30000` | BIOS chapter `0x0000`–`0x0D4E` (entry 0, data block `0x0030`, PS/2 layouts `0x00C4`), then the dense system chapter `0x1000`–`0x1D94` (`ill_handler` `0x1060`, softfloat `f_unpack` `0x11F2`, `fexp32` `0x1955`) |
| `CS=0x04A0` | `0x04A00` | D16D showcase menu (flat-staged; header `0x03E4`, entry `0x0334`) |
| `ES=0xF000` | `0xF0000` | MMIO, boot ROM `0xFFFF0`–`0xFFFFF` |

Within `DS=0x1000`:

| Offset | Contents |
|---|---|
| `0x0000`–`0x1FFF` | free: the SD driver keeps its sector buffer in the dictionary instead (`sd-buf`), so this window is still unclaimed |
| `0x2000`–`0x2FFF` | return stack, top `0x2FF0` down, 4,080 frames |
| `0x3000`–`0x434E` | kernel data, boot script, built-in headers (`rp0_base = 0x3001`) |
| `0x3FCD`–`0x417C` | BDOS 27–29 (`fcreate`/`fdelete`/`fsize`) in D16NANO builds |
| `0x417D`–`0x49FF` | free; the old Pac-Man gap. Pac-Man now lives in config flash and loads to segment `0x2000` |
| `0x4A00`–`0x57DC` | legacy flat compatibility BIOS only (non-D16D); the D16D BIOS is the separate `CS=0x3000` chapter |
| `0x3FA5`–`0xFB5F` | Forth private DS (`DS=0x6000`) dictionary, grows up; `0xFB70`–`0xFFB3` relocated headers. The system segment (`DS=0x1000`) keeps shared cells only; use `sys@`/`sys!` from Forth. |

Notes:

* The return stack is **not** a segment of its own: `docol`, `exit`, `>r`,
  `r>`, `r@`, `catch`/`throw` and the compile-time branches all reach it with
  `LD`/`ST` through DS, so it has to be a DS offset window. It must stay below
  `0x5800` because the dictionary grows up from there.
* The BIOS and ILL handlers run in the shadow bank with `SS=0`/`DS=0`, so both
  set `DS=0x1000` and `SS=0x2000` on entry.
* The SWI/ILL/IRQ vectors stay at physical `0`/`2`/`1` and are written through `CS=0`.
* The D16D showcase keeps its own `CS=0x04A0` (flat-staged at image `0x4A00`);
  BIOS function 6 far-jumps to its entry and the menu returns to
  `CS=0x3000:R12`; it never shares the BIOS segment.
* The D16D image requires `D16SEG` (the segmented kernel).  Pac-Man itself is
  not in the 24K image: it is a type-4 slice at config-flash `0x20B000`, loaded
  into segment `0x2000` at run time by `games.fth`.
* `tests/segmented.test.js` boots this map in the JS core (scatter + banner,
  1,000-deep recursion, `catch`/`throw`, 20,000 data-stack cells).

### 4.5 BIOS chapter contract (`D16D`, dense `CS=0x3000` chapter)

`asm/bios.asm` is an independently assemblable dense chapter with origin 0.
Its ABI pins are in `asm/bios_abi.inc`; `tests/bios-contract.test.js` pins
the standalone assembly, the 28 entry offsets, the data block and the embedded
PS/2 layouts.

| Offset / pin | Name | Meaning / owner |
|---:|---|---|
| `CS=0x3000:0x0000` | `bios_entry` (`BIOS_ENTRY=0`) | SWI entry and jump-table dispatch |
| `0x0030` | `bios_text_attr` (`BIOS_TEXT_ATTR`) | BIOS-owned console attribute cell; Forth reaches it via the `ES=0x3000` window and `reset-gfx` writes it there |
| `0x0031`–`0x003f` | `bios_out_*`, `bios_csi_*`, `bios_gs_*`, `bios_utx_lr` | BIOS-owned console/CSI/getstr/UART state |
| `0x0040`–`0x004b` | `ps2_*` state, `bios_ps2_layout_old` | BIOS-owned PS/2 sender/decoder state |
| `0x004c` | `ill_pc_save_bios` | interrupted-PC cell shared with the system chapter |
| `0x004d`–`0x0083` | `sfx_*` | BIOS-owned sound state/table |
| `0x0084` | `bios_pal_set` | default palette seed |
| `0x00c4` | `bios_ps2_layout` | embedded 2 × 256-word DE/US layout table (`layoutWords()`) |
| `0x02c4`–`0x0d4e` | function code | dense BIOS function span is 2,699 words; one format-2 entry (12-bit count max 4,095); `bios_f26` (`reset-audio`) at `0x0cef`, `bios_f27` (`cls`) at `0x0d1e` |
| `0x0896` / `0x0828` | `bios_div16_call` / `bios_sdiv32` | division helpers shared with the system chapter |
| `0x0bbe` | `ps2_decode` | raw PS/2 event -> ASCII decoder |
| `SYS_BASE=0x1000` | system chapter | `ill_handler` at `0x1060`, `i2f` at `0x1241`, `u2f` at `0x1280`, `f2i` at `0x1285`, `f_unpack` at `0x11f2`, `fexp32` at `0x1955`, `flog32` at `0x1b89`; span `0x1000`–`0x1d94` (3,477 words) |
| `SYS_ILL_HANDLER=0x1060` | vector 0 target | flat `ill_trampoline` at `0x4d24` far-jumps to `CS=0x3000:0x1060` |
| `BIOS_PS2_LAYOUT_CELL=0xFFC1` | shared system-DS cell (`DS=0x1000`) | Forth `layout!` writes via `sys!` (DE 0, US 1); BIOS reads it |
| `0x04A0` / `0x0334` / `0x03E4` | showcase segment / entry / header | menu stays flat-staged at image `0x4A00`, BIOS f6 far-jumps to `CS=0x04A0` |

The BIOS jump table (`BIOS_JTABLE`) holds these 28 chapter-relative offsets:

| # | Offset | Symbol | # | Offset | Symbol |
|---:|---:|---|---:|---:|---|
| 0 | `0x02C4` | `bios_f0` | 13 | `0x0508` | `bios_uart_ready` |
| 1 | `0x04B1` | `bios_f1` | 14 | `0x06C8` | `bios_f14` |
| 2 | `0x0520` | `bios_f2` | 15 | `0x0706` | `bios_f15` |
| 3 | `0x052B` | `bios_f3` | 16 | `0x06B3` | `bios_f16` |
| 4 | `0x0547` | `bios_f4` | 17 | `0x0676` | `bios_f17` |
| 5 | `0x05D4` | `bios_f5` | 18 | `0x067B` | `bios_f18` |
| 6 | `0x0567` | `bios_f6` | 19 | `0x0681` | `bios_f19` |
| 7 | `0x0744` | `bios_f7` | 20 | `0x0687` | `bios_f20` |
| 8 | `0x074F` | `bios_f8` | 21 | `0x0695` | `bios_f21` |
| 9 | `0x08AB` | `bios_sfx` | 22 | `0x069F` | `bios_f22` |
| 10 | `0x098B` | `bios_sfx_tick` | 23 | `0x072C` | `bios_f23` |
| 11 | `0x099E` | `bios_sfx_pump` | 24 | `0x0B3D` | `bios_f24` |
| 12 | `0x09F3` | `bios_kbd_read` | 25 | `0x0B61` | `bios_f25` |
| | | | 26 | `0x0CEF` | `bios_f26` (`reset-audio`) |
| | | | 27 | `0x0D1E` | `bios_f27` (`cls`) |

The format-2 table has 18 entries for the D16D image: 1 DS mirror, 1 BIOS,
6 system chunks, 4 BDOS core windows, 4 relocated-header windows and 2 high-DS
entries (the kernel's `spi_caps_old`/`ps2_layout_old` pair and the keyboard
ring). `flash_boot.sv` performs no hardcoded flat-range copies; format 1 is
flat-image-only.

---

## 5. D16MINI UART build

24,576-word image (`0x0000`–`0x5FFF`), PSRAM-backed; same boot-script/PSRAM
dictionary behaviour as D16nano, without the tile engine or D16D showcase.

| Range | Contents |
|---|---|
| `0x00000`–`0x000FF` | zero page / SWI vector |
| `0x00100`–`0x049D5` | kernel image + boot script + built-in headers (`dict_free = 0x49D6`) |
| `0x049D6`–`0x055FF` | dictionary / boot-script growth before BIOS |
| `0x05600`–`0x057FF` | BIOS (segment `0x0560`) |
| `0x05800`–`0x05FEF` | stacks: return `0x5800` down, data `0x5FF0` down |
| `0x06000`–`0x0FFEF` | PSRAM dictionary after the PSRAM probe; ceiling `0xFFF0` |
| `0x10000`–`0x0FFFFF` | other 20-bit segments, unused by Forth; boot ROM at `0xFFFF0` |
| `0x0F0040`–`0x0F0046` | UART |
| `0x0F1000` | **not used by the console kernel**; DVI text owns its own cell RAM |
| `0x0FFFF0`–`0x0FFFFF` | boot ROM |

Selected symbols: `dict_free 0x49D6`, `rp0_base 0x49D5`, `bios_entry 0x5600`,
`boot_script 0x3BBB`, `boot_ptr 0x3004`, `tib_kbd 0x3018`, `ok_msg 0x30D2`,
`active_handler 0x37D1`.

---

## 6. Screen / IDE build (1 MiB)

| Range | Contents |
|---|---|
| `0x00000`–`0x000FF` | zero page / SWI vector |
| `0x00100`–`0x03BB5` | kernel image + built-in headers (`dict_free = 0x3BB6`) |
| `0x03BB6`–`0x03FFF` | dictionary (ceiling `0x4000`) |
| `0x04000`–`0x06EFF` | free RAM |
| `0x06F00`–`0x07FF0` | stacks: return `0x6F00` up, data `0x7FF0` down |
| `0x0F0040`–`0x0F0046` | UART (core port) |
| `0x0F0060`/`0x0F0062` | keyboard FIFO |
| `0x0F0064` | echo flag (ordinary RAM in the 1 MiB build) |
| `0x0F1000`–`0x0F17CF` | 80×24 screen: 2,000 words, `{attribute, character}` |
| `0x0F8000` | BIOS entry (segment `0xF800`) |
| `0x0FFFF0`–`0x0FFFFF` | boot ROM |

Screen cell format: low byte `ATTR_MASK` character, high byte attribute
(`CURSOR_ATTR = 0x7000`); `SCR`/R8 holds `0x1000`, with `ES = 0xF000`, so the
cell array is addressed at `0xF1000`.

The screen build has no baked boot script (`CONSOLE_UART` off) and no PSRAM
dictionary move. Selected symbols: `dict_free 0x3BB6`, `rp0_base 0x3BB5`,
`bios_entry 0xF8000`, `tib_kbd 0x3012`, `ok_msg 0x30CC`,
`active_handler 0x37CB`.

---

## 7. MMIO

### 7.1 UART (`0xF0040`–`0xF004F`)

| Address | Name | Access | Meaning |
|---|---|---|---|
| `0xF0040` | `UART_STAT` | R | b0 RX ready, b1 TX ready, b2 RX overrun, b3 TX idle |
| `0xF0042` | `UART_DATA` | R/W | read pops RX; write pushes TX |
| `0xF0044` | `UART_DIV` | R/W | baud divisor; 115200 8N1 (value is build-clock dependent; 234 was the 27 MHz D16LIGHT value) |
| `0xF0046` | `UART_CTRL` | W | b0 reset RX FIFO, b1 reset TX FIFO |
| `0xF0048`–`0xF004F` | — | — | reserved |

The UART is 115200 8N1 on the board. `ES = 0xF000`, so the BIOS addresses these
as `0x0040`, `0x0042`, `0x0046`. The boot ROM/BIOS and the JS/WASM cores decode
the same addresses.

The **D16nano user-flash tile build** now has a one-byte TX holding register:
status bits b1 (TX ready) and b3 (TX idle) are live, and a write to
`UART_DATA` starts an 8N1 byte. The tile console remains the CPU's display;
the UART TX is a second output for a host terminal and for future X/YMODEM
transfers. The D16MINI text build keeps the 64-byte TX FIFO; the older packed
tile build stays RX-only.

### 7.2 Keyboard and echo

| Address | Name | Access | Meaning |
|---|---|---|---|
| `0xF0060` | `KBD_STATUS` | R | b0 data available |
| `0xF0062` | `KBD_DATA` | R | pop a key or a raw event |
| `0xF0064` | `ECHO_FLAG` | R/W | screen/keyboard echo |

The keyboard FIFO is 16 entries of 16 bits. On the D16nano board the PS/2
receiver (`rtl/ps2_rx.sv`) pushes a **raw make event**:

| Bits | Meaning |
|---|---|
| 15 | 1 = raw event, 0 = legacy ASCII in bits 7:0 |
| 14 | extended (`E0` prefix) |
| 13 | Caps Lock |
| 12 | Alt / AltGr |
| 11 | Ctrl |
| 10 | Shift |
| 9 | reserved (break, 0 today) |
| 8 | reserved |
| 7:0 | Set-2 make code |

The BIOS decoder (`ps2_decode`, `CS=0x3000:0x0BBE`) maps the event through the
BIOS data tables at `CS=0x3000:0x00C4`; DE is layout 0 and US is 1. The active index
is the word at DS `0xFFC1` on the D16D board (legacy flat fallback `0x57DC`).
An ASCII host, such
as the browser IDE or the WASM core, keeps pushing bytes with bit 15 clear and
the decoder passes them through. The menu calls the decoder directly; games
and `getch`/`getstr` reach it through BIOS. The PS/2 -> UART RX bridge and
control-6 bit 11 are gone, so the UART is the separate `serial`/XMODEM stream.
The old 2048 × 8 pROM is gone as well, freeing one BSRAM block.

`0xF0064` is ordinary RAM in the 1 MiB screen build but **not backed** on the
24K UART boards: reads return `0xFFFF`, writes are dropped. The D16nano kernel
keeps its console/quiet state in kernel cells (`boot_quiet`, `line_out`).

### 7.3 D16nano cycle counter and display status

| Address | Meaning |
|---|---|
| `0xF0066` | read-only display status: b0 `vblank`, b1 frame toggle, b2 S2 button, b3 UART RX ready, b4 synchronised raster toggle |
| `0xF0068` | low 16 bits of the 32-bit CPU cycle counter (read-only) |
| `0xF006A` | high 16 bits (read-only) |
| `0xF006C`–`0xF006F` | reserved |

`vblank` is the 30-line vertical blank level; the frame bit toggles once per
output frame. Both are synchronised from the pixel domain into the CPU domain.

This is the benchmark time base; it is not a writable register.

### 7.4 FiT tile engine (`D16nano`/`DVI_TILE`)

**FiT** (*Frogger inspired tile-based*) is the 82×26 tile/sprite layer: tilemap,
4bpp tile bank, 24 sprite groups, palette banks and text styles. The
programming guide is [`doc/FiT-Graphics-howto.md`](doc/FiT-Graphics-howto.md).

Each window has a fixed base; the CPU write is forwarded to the tile engine
and is also a normal PSRAM/Forth store at the same address.

| Address | Window | Contents |
|---|---|---|
| `0xF1000`–`0xF1853` | tilemap | 82×26 16-bit cells: mode 1 text `{1, pair[2:0], style[2:0], glyph[8:0]}`, mode 0 art `{0, tile[14:0]}`; visible 80×24 plus two margin columns and two margin rows; two banks |
| `0xF2000` | control 0 | `{row[4:0], col[6:0], enable}` cursor |
| `0xF2002` | control 1 | 26-row circular row offset (0..25); 24 visible rows |
| `0xF2004` | control 2 | smooth `scroll_x` (0..15), latched with control 4 at the frame boundary; 8 = centre for four-direction play |
| `0xF2006` | control 3 | smooth `scroll_y` (0..30); 15 = centre for four-direction play |
| `0xF2008` | control 4 | b0 write bank, b1 display bank (display bank and `scroll_x` swap at the render frame boundary) |
| `0xF200A` | control 5 | scene select: b7:2 OAM base descriptor 0–63, b10:8 palette set 0–7, b11 column scroll window enable (bound and side in control 6 row 31), b12 tile-bank CPU write page (0 = tiles 0–127, 1 = 128–255); b1:0 are ignored |
| `0xF200C` | control 6 | per-row fine scroll: `{en, row[4:0], fine[2:0]}`; latched at the frame boundary. Row 31 is not a tile row: it sets the scroll window `{col[6:0], side}`, where `side` 0 keeps columns `0..col` static (left panel) and 1 keeps the rest static (right panel) |
| `0xF200E` | control 7 | raster line compare 0..359 (`b9:0`); one SIC bit-3 pulse per frame |
| `0xF3000`–`0xF3FFF` | tile bank | CPU window over **128 of the 256 tiles** × 32 words (page in control 5 b12): 30 words of 8×15 4bpp, words 30–31 reserved (currently zero). Tiles 128–131 hold the German regular/italic glyph extras |
| `0xF4000`–`0xF57FF` | sprite bank | **all 24 groups** × 16 patterns × 16 words = 6,144 words, contiguous; the OAM group is absolute. Control 5 is a compatibility no-op. |
| `0xF6000`–`0xF607F` | OAM | 64 descriptors × 2 words: `w0={behind,vflip,hflip,free,enable,xsign,x[9:0]}`, `w1={group[4:0],free,y[9:0]}`. Visible slot `n` = descriptor `(base+n) mod 64` |
| `0xF6080`–`0xF627F` | palettes | 8 sets × 4 banks × 16 entries: set `s`, bank `b` (0 text, 1 art, 2 sprite, 3 spare), entry `e` at `0xF6080 + s*64 + b*16 + e`. Set 0 is the old text/art/sprite layout |
| rest of `0xF6280`–`0xF62FF` | — | reserved |

Tile cell convention: mode 0 (`bit 15 = 0`) is an art cell, where bits 14:0
are the tile index (`tile * 32` is the bank word) and the 4bpp pixel index
reads the art palette. The current 256-tile build uses bits 7:0 and requires
bits 14:8 to be zero. Mode 1 (`bit 15 = 1`) is a text cell:
`0x8000 | (pair << 12) | (style << 9) | (character - 0x20)`; `pix[0]` selects
paper (entry `2p`) or ink (entry `2p+1`) from the text bank. Bits 11:9 are
style: bit 2 is generated underline, bit 1 the bold smear and bit 0 the
italic 1-bit font page; the glyph index is in bits 8:0. Glyphs 0..95 address
the 1bpp pages at tile-bank word `32 + glyph*8 + page*768 + row/2`; the seven
German glyphs at slots 96..102 address `0x1000 + (glyph-96)*8 + page*0x40 +
row/2`. Tile 0 is the blank 32-word art tile and the baked art starts at
`0x0C00` (tile 96). The
console's current pair/style lives at `CS=0x3000:0x0030` (`bios_text_attr`,
reached through `bios-text-attr` / `text-attr@` / `text-attr!` in the Forth
surface), and the graphics words `PAL!`, `ART-PAL!`, `SPRITE-PAL!`, `ATTR`,
`STYLE`, `ATTR!`, `ATTR@` and `STYLE@` drive it.

A 32×32 sprite is 16 8×8 tiles; `tile = group*16 + (row/8)*4 + column`.
Sprite palette index 0 is transparent; OAM bit 15 puts the sprite behind
background index 0; sprite 0 wins priority. OAM w0 bit 10 marks a negative
sprite x; the compositor biases both x and the beam position by +32, so a
sprite can cross the left edge and be clipped instead of vanishing.

The **DVI tile build** uses the tilemap at `0xF1000`. The **screen build** uses
the same address for its cell/attribute array; the two never coexist. The
**D16MINI UART** build does not back `0xF1000`.

### 7.5 Timer (`0xF0020`–`0xF002F`, D16nano)

A 32-bit millisecond counter and a 15 kHz tick (450 cycles at 6.75 MHz). The
tick drives SIC pending bit 1. The timer CTRL b2 IRQ-enable bit is still stored
but the SIC does not use it: the SIC ENABLE mask selects the source.

The former 32-bit compare and sticky match flag were removed to recover CLS on
the GW1NR-9C; no shipping software used them. The old compare addresses read
zero and ignore writes, and CTRL.b1 / STATUS.b0 are reserved zero.

| Address | Name | Access | Meaning |
|---|---|---|---|
| `0xF0020` | `TIMER_CTRL` | R/W | b0 enable, b1 reserved (0), b2 IRQ enable |
| `0xF0022` | `TIMER_VALUE_LO` | R | milliseconds, low 16 bits |
| `0xF0024` | `TIMER_VALUE_HI` | R | milliseconds, high 16 bits |
| `0xF0026` | reserved | R | 0 (former compare low) |
| `0xF0028` | reserved | R | 0 (former compare high) |
| `0xF002A` | `TIMER_STATUS` | R | b0 reserved (0), b1 running, b2 IRQ enable |

The counter starts at reset with enable set. At 6.75 MHz the prescaler is 6750
cycles; the 32-bit count wraps after 49.7 days.

### 7.6 SPI master (`0xF0080`–`0xF008F`, D16nano)

One byte-wide mode-0 master, MSB first, with two active-low chip selects. The
protocol (SD commands, flash erase/program, CRC) is software.

| Address | Name | Access | Meaning |
|---|---|---|---|
| `0xF0080` | `SPI_CTRL` | R/W | b1:0 chip selects (1 = asserted; CS0 = SD, CS1 = external flash) |
| `0xF0082` | `SPI_STATUS` | R | b0 busy, b1 done, b3:2 chip selects |
| `0xF0084` | `SPI_DATA` | R/W | write a byte to start; read the byte received last |
| `0xF0086` | `SPI_DIV` | R/W | half-period divider; SCK = CPU clock / (2 × (DIV+1)) |

DIV resets to 0 (3.375 MHz at 6.75 MHz); write 8 for the ~375 kHz SD
initialisation clock. The SD socket is on pins 36 (SCK), 37 (MOSI), 38 (CS0),
39 (MISO); CS1 is pin 25 for an external flash. The on-board configuration
flash is not used.

The Forth side is the **SD driver** (`screens/flash/sd.fth`, loaded with `s" sd-card" need`): it
reaches these registers with `es@`/`es!` (ES = `0xF000`), bit-bangs CMD0, CMD8,
CMD55/ACMD41, CMD58 and CMD16 to identify the card, then CMD17/CMD24 for one
512-byte sector at a time. `sd-init`, `sd-read`, `sd-write`, `sd-buf`, `blk`,
`block`, `save-block` and `include` are documented in `FORTH.md`; the sector buffer is 512
cells of dictionary, one character per cell, so it is usable as text directly.
Sector numbers are 16 bits (32 MB of the card).


### 7.7 I2S and the SIC (`0xF00A0`–`0xF00BF`, D16nano)

`0xF00A0`–`0xF00AF` is the I2S block (DATA, CTRL, STATUS and the FIFO). The
SPI config-flash driver uses `0xF0080` and CS1.

The SIC at `0xF00B0` has one level IRQ into core3, with a fixed priority high
to low: raster, audio, timer, keyboard.

| Address | Name | Access | Meaning |
|---|---|---|---|
| `0xF00B0` | `SIC_PENDING` | R / W1C | b3 raster, b2 audio, b1 timer, b0 keyboard; write 1 clears |
| `0xF00B2` | `SIC_ENABLE` | R/W | source mask; IRQ = any pending & enable |
| `0xF00B4` | `SIC_STATUS` | R | b0 IRQ level, b1 any pending (ignores enable) |
| `0xF00B6` | `SIC_SCRATCH` | R/W | the ISR's timer counter (`ticks`) |
| `0xF00B8` | `SIC_RASTER` | R/W | the ISR's raster counter (`raster-ticks`) |

The hardware vector is `0x0001`; the kernel installs `irq_handler` (`0x51A0`)
there at boot. The handler services raster (bit 3), audio (bit 2), timer (bit 1)
and keyboard (bit 0) in that order; it clears the serviced bit and increments
`SIC_RASTER` or `SIC_SCRATCH`; the other pending bits stay set and re-enter
after `RETI`. The keyboard source is the PS/2 FIFO-ready level; the audio
source is the I2S FIFO-low level (below 31 samples). Forth words in the
graphics slice: `irq-on` (timer), `raster-line!` (control 7),
`raster-on`/`raster-off`, `irq-off`, `irq-clear` (mask), `ticks`,
`raster-ticks` and `irq?`.

The audio player in `audio.fth` uses the `0xE000` sound window:

| Window cell | Meaning |
|---|---|
| `0x00` | run flag |
| `0x01` | loop flag |
| `0x02` | sample position |
| `0x03` | sample end (4080 for one slice) |
| `0x04` | burst count (32 source samples per IRQ) |
| `0x08`–`0x87` | 128-cell μ-law magnitude table |
| `0x100`– | packed μ-law bytes, two samples per cell |

`sample-start` copies the slice and table into the window, sets `CTRL` to
enable + FIFO-low IRQ and returns; `irq_audio` fills 64 FIFO words per burst
and pushes each 11.10 kHz source sample twice. `sample-stop` clears the run
flag, resets the FIFO and clears SIC enable bit 2.
---

## 8. PSRAM and storage

### 8.1 CPU-visible PSRAM

| Item | Value |
|---|---|
| Device | HyperRAM, 64 Mbit package, only die 0 used |
| Physical die | 4 MB = 2 M words |
| CPU-visible window | `0x00000`–`0xFFFFF`, 1 M words = 2 MB |
| Boot image | D16MINI flat `0x00000`–`0x05FFF` (24,576 words); D16D flat window `0x00000`–`0x06FFF` (28,672 words) |
| D16D showcase | flat image `0x04A00`–`0x057E9`, executed as `CS=0x04A0` |
| Runtime dictionary | D16D `FORTH.EXE` private `DS=0x6000`: `0x3FA5`–`0xFB5F`; D16MINI flat probe `0x06000`; ceiling `0xFFF0` |
| Boot ROM | `0x0FFFF0`–`0x0FFFFF` |
| Unmapped PSRAM | the upper 1 M words of die 0 are not in the 20-bit CPU window |

The 24K image is copied from the config-flash boot image into PSRAM `0x0000`–
`0x5FFF`; the loader checks the image CRC. The dictionary probe at `0x6000`
moves `HERE` into PSRAM; on a non-PSRAM/BSRAM-only build the probe fails and
the dictionary stays below the BIOS.

### 8.2 Boot image (config flash, 1 MB)

| Item | Value |
|---|---|
| Flash byte range | `0x100000`–`0x112FFF` (76 KB = 608 Kbit) |
| Header | 8 × 32-bit words at image words 0..7 |
| Header fields | magic `'D16F'` `0x44313646`, format 2, total 14,400 32-bit words, payload CRC, 8 table entries (BIOS chapter at `CS=0x3000` base 0, system chapter at `CS=0x3000:SYS_BASE`, 4 BDOS core windows, 2 high-DS windows), header CRC field, build id |
| Flat image | image words 64..12,351; two 16-bit CPU words per 32-bit flash word |
| Remainder | `0xFF` |
| Transport | mode-0 SPI `0x03` reads through the shared SPI master at boot |

The loader reads the header, copies the flat image while computing CRC-16,
then applies the format-2 chapter table (DS mirror, BIOS and system at
`CS=0x3000`, BDOS core at `CS=0x4000`, relocated headers and high-DS cells),
rechecks completion and hands `0x0100` to the core. A bad header or CRC sets
`boot_err` and holds the core (LED heartbeat steady). The on-die FLASH608K
read controller was deleted; the on-die flash is now only the installer
fallback (below).

### 8.3 FPGA configuration flash

The `.fs` bitstream (e.g. `deep16_board_tile_flash.fs`) goes to the **external
SPI configuration flash** at byte 0 with `openFPGALoader -f`. The boot image is
written at `0x100000` with `--external-flash -o 0x100000`; the slices follow at
`0x200000`. The CPU reaches the flash only through the SPI master (CS1), not
as memory.

The 2 MB block protect (BP = `0x38`) covers the bitstream and the boot image;
the upper 2 MB (slices) stays writable. `openFPGALoader --unprotect-flash` does
not clear this P25Q32H's BP, so run `cf-unprotect` on the board first
(`cf-status` must read 0); `npm run flash:tile` then writes all three and the
boot script's `cf-protect` re-arms the guard. The script verifies the
`0x100000` image after writing.

The on-die FLASH608K is still available to the installer bitstream
(`npm run installer:tile` / `sim:installer`), but the tile build no longer
reads it.

The upper, writable 2 MB of the config flash (`0x200000`–`0x3FFFFF`, sectors
512–1023) is the **slice area**:

| byte range | contents |
|---|---|
| `0x200000` + `n × 0x1000` | slice `n`, 4 KB = 2048 cells |
| `0x200000` | slice 0: the master directory |
| `0x201000` | slice 1: `start.fth` (banner, `free`, `mem`) |
| `0x202000`–`0x204FFF` | slices 2–4: `essentials.fth` (SPI/config flash, `dir`/`find`, slice editor) |
| `0x205000`–`0x20BFFF` | slices 5–11: `edit.fth` (block and text editors) |
| `0x20C000`–`0x20DFFF` | slices 12–13: `graphics.fth` (SIC/raster, scene, palettes, I2S, sprites) |
| `0x20E000`–`0x20FFFF` | slices 14–15: `audio.fth` (μ-law player) |
| `0x210000`–`0x211FFF` | slices 16–17: `games.fth` (the flash game loader) |
| `0x212000`–`0x214FFF` | slices 18–20: `sd.fth` (loaded with `s" sd-card" need`) |
| `0x215000` | slice 21: the native editor (1928 words, segment `0x0800`) |
| `0x216000`–`0x219FFF` | slices 22–25: Pac-Man (8064 words incl. its tile pack, segment `0x2000`) |
| `0x21A000`–`0x221FFF` | slices 26–33: Flappy (4560 words incl. pack, segment `0x5000`) |
| `0x222000`–`0x226FFF` | slices 34–38: Frogger (9993 words incl. its tile and sprite packs, segment `0x0600`) |
| `0x227000` | slice 39: `hello.fth` |
| `0x228000` | slice 40: `ping` μ-law sample |
| `0x229000`–`0x22EFFF` | slices 41–46: `swoosh` 2-second μ-law sample (linked) |
| `0x22F000`–`0x238FFF` | slices 47–56: `lila` (the on-device LILA compiler) |

`scripts/make_slices.mjs` builds `artifacts/image/slices.bin`;
`npm run flash:slices` writes it at `0x200000`. The lower 2 MB (bitstream and
the reserved kernel region) stays under BP = `0x38`, so a slice write cannot
touch it.

### 8.4 BSRAM (physical, not the CPU map)

The PSRAM board stores the **range-packed** 16K-word boot image in BSRAM plus
the PSRAM tag cache, UART FIFO, and the tile/sprite banks. The BRAM-only
D16MINI variant uses 24K words of BSRAM as CPU memory (`0x0000`–`0x5FFF`).
These are physical allocations; the CPU sees PSRAM at the addresses above.

---

## 9. Vectors and boot flow

1. Reset: `CS=0xFFFF`, `PC=0` → `0xFFFF0` boot ROM.
2. Boot ROM zeroes DS/SS, loads `0x0100` into R1, writes the entry at physical
   0..2, jumps to `0000:0100`.
3. Kernel starts at `0x0100`, installs the SWI vector at `0x0002`, clears the
   console, probes `0x6000` for PSRAM, and moves `HERE`/the dictionary if present.
4. The baked boot script at `boot_script` is interpreted from `boot_ptr`; its
   definitions (`free`, `mem`, and the D16nano `divtest` header) are added
   to the dictionary.
5. REPL/BIOS: SWI dispatches through `bios_entry` (0 bver, 1 binit, 2 putch,
   3 putstr, 4 getch, 5 getstr, 6 gfx on D16D).
6. ILL trap: `deep16_core3` raises the trap for DIV/DIV32; the D16nano handler at
   `0x5000` emulates the divide, saves the caller's PC in `ill_pc_save`
   (`0x37E4`), and returns. `divtest` at `0x5300` checks it.

---

## 10. Fill and unbacked addresses

* RAM/PSRAM outside the image is `0xFFFF` (halt word) on the simulation and the
  loaded PSRAM; the image loader is responsible for the 24K window.
* A read of an address the selected board does not back returns `0xFFFF`.
* A store to an unbacked `0xFxxxx` address is dropped.
* `0xF0064` is the notable build difference: ordinary RAM on the 1 MiB screen
  build, unbacked on the 24K UART boards.
* The boot ROM at `0xFFFF0` is a LUT; it is not part of the image and cannot be
  overwritten.

---

## 11. Simulation notes (not hardware)

These describe the browser/headless model, not the board:

* `0xF0066` is host-driven on the JS core: the IDE's 60 Hz tile clock writes
  `sim.tileStatus` (b0 vblank, b1 frame toggle, b2 S2, b3 UART ready). If no
  host value is set, the ordinary memory word is read, so tests can poke it.
* The simulation tile engine matches the hardware windows: **all 128 tile
  slots** and **all 24 sprite groups** are writable, and OAM/palette live at
  `0xF6000`. Font, art, sprites and palettes load from a simulated config-flash
  blob through those windows; the runtime board loader is still open.
* Control 5 selects the scene: bits 10:8 the palette set, bits 7:2 the OAM
  base descriptor, bits 1:0 ignored (formerly the sprite page). One
  store swaps OAM and palette together; set 0 and base 0 are the old
  behaviour, so existing images are unchanged.
* `0xF0068`/`0xF006A` remain the D16nano cycle counter. Tile rendering does not
  change the instruction-set memory map.
