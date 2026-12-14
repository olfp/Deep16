# Config-flash boot and the installer fallback

Status: **the tile build boots the D16D image from the on-board config flash
at `0x080000`.** The on-die 608 Kbit FLASH608K is no longer used by the tile
build; it remains only for the one-time installer fallback below.

## Flash layout

| Byte range | Contents | Protection |
|---|---|---|
| `0x000000`–`0x07FFFF` | FPGA configuration (the parsed `.fs` is ~434 KiB) | BP = `0x38` |
| `0x080000`–`0x09FFFF` | boot image: 64-word header + the flat image | writable |
| `0x0A0000`–`0x0DFFFF` | BF slices, 4 KB each, 64 slots max | writable |
| `0x0E0000`–`0x3FFFFF` | IF FAT12 volume (3.125 MiB) | writable |

The P25Q32H can protect the configuration area with `BP = 0x38`. The
development board normally stays unprotected, so slices and the IF volume are
writable; `cf-unprotect` is needed only before a full `flash:tile` on a
protected chip (the host `--unprotect-flash` flag is a no-op on this part, so
the script does not use it). The boot script defines `cf-protect` but does not
call it.

## Boot image

| Item | Value |
|---|---|
| Size | 76 KB = 608 Kbit = `0x13000` bytes |
| Header | 8 × 32-bit words at image words 0..7 |
| Header fields | magic `'D16F'` `0x44313646`, format 2, total 14,400 32-bit words, payload CRC-16/CCITT-FALSE, 13 table entries, generated header CRC, build id |
| Flat image | image words 64..14,399; two 16-bit CPU words per 32-bit flash word |
| Transport | mode-0 SPI `0x03` reads through the shared SPI master |

`scripts/make_image.mjs` writes:

- `image.flash.hex`: the 14,400 32-bit words the installer writes (header +
  flat image), one 32-bit word per line.
- `image.flash.bin`: the same words as the full 76 KB boot image, little-endian
  and `0xFF`-padded. `npm run flash:tile` writes it at config-flash `0x080000`.
  Format 2 is required for chapter staging; format 1 is the legacy flat/BIOS
  path only.

  The boot image stages only the BDOS read-slice core (entry, dispatch,
  `bdos_read_slice`, `slice_read`, SPI and abort helpers). The full BDOS
  chapter is the SYSTEM `bdos` slice at 2; `bd` in essentials
  reads it once after the editor source is consumed and copies it over
  segment `0x4000`. The core is
  replaced in place, so the flash header no longer grows when BDOS gains
  functions.

## Boot loader

`rtl/flash/flash_boot.sv` runs after the PSRAM controller's power-on init:

1. read the 8-word header through `boot_spi_read` and check
   magic/format/length;
2. copy 12,288 32-bit words as 24,576 PSRAM words while computing CRC-16;
3. copy the D16SEG data and BIOS blocks into PSRAM `0x10000`/`0x30000`;
4. compare the CRC; a bad header or CRC sets `boot_err` and holds the core
   (heartbeat steady, nothing boots);
5. hand the entry word (`0x0100`) to the cache path and release the core.

`boot_spi_read` drives the same `deep16_spi` master the CPU uses, while the
core is held in reset. One word is command `0x03`, a 24-bit address and four
data bytes; at DIV=0 (3.375 MHz SCK) the 12,352-word image takes about
**0.37 s** in the Verilator boot test. The on-die loader took about 0.18 s; the
extra ~0.2 s buys 15 CLS by deleting the 68-LUT on-die read controller and the
FLASH608K primitive.

## Slices in the config flash

The upper 2 MB holds the source/slice image at `0x200000` (sectors 512+):

```sh
npm run flash:slices       # node scripts/make_slices.mjs + openFPGALoader
# openFPGALoader -f --external-flash --file-type bin \
#   -o 0x200000 artifacts/image/slices.bin
```

The current image is 197 slices / 806,912 bytes, grouped boot-first:
directory 0, start 1, the write-protected SYSTEM `bdos` chapter 2–7, the
snapshot loader `dict` 8–9, the precompiled `boot-dict` 10–11, essentials
12–18 and the one-slice `bootmenu` 19. The games group follows at 20–38:
`games` 20–21, Flappy 22–29, Frogger 30–34, Pac-Man 35–38. The optional
modules are 39–196: `util-dict` 39–42, `asm-dict` 43, `lila-dict` 44–59,
`utilities` 60, the `bx` boot helper 61, graphics 62–63, audio 64–65,
`sd-base` 66–67, `sd-expansion` 68–73, `sd-inc` 74, dev 75–79, lilasd 80,
hello 81, the demo `ping` sample 82 and the 2-second `swoosh` sample 83–88,
the Snake set 89–117 (`snake-simple` 89–91, `snake-pretty` 92–105,
`snake-full` 106, `snake-art` 107–117), the on-device LILA compiler
118–176, `lila-lib` 177–179, `asm` 180–182, `ted` 183–184 and the
precompiled library heap `lila-heap` 185–196. The native `editor` slice is parked; its replacement
is `ted`, the type-4 app slice at 183–184, launched from Forth with `ted` (it
prompts for the text slice). The old `edit`/`devedit` source is retired;
`utilities` keeps only `type-slice` and `list`. The Pole harness is only in
the `--with-pole` image, which the default build leaves out.

The LILA compiler is a TEXT object, fifty-nine slices long after its
whole-line comments are dropped from the device slice. The boot loader's `screen` reads
one slice into `slice-buf` and hands the whole 2,040 cells to the kernel's
`evaluate-slice` in one call; the tokenizer treats LF as whitespace, so a
definition may span lines inside a slice. There is no line-length cap and no
copy of the text in the dictionary: a chain can be as long as the flash
holds. A definition may also span two slices, because `evaluate-slice` is a
primitive: it saves and restores the outer input, and no Forth call frame is
pushed between slices to sit above the compiler's control-flow placeholders.
(`bd` re-reads the caller's slice after it loads the BDOS chapter, because it
reads through the same buffer.)

The optional math/table prelude is loaded with `!lib` (no argument; it always
loads `lila-lib`). In a fresh Lila session the loop restores the prepared
`lila-heap` object (145–156) instead of compiling the three source slices;
the fixed-address snapshot holds the whole heap after `!lib`. Once the session
has run any line, the guard refuses the snapshot and the source path compiles
with a dot per line and a final `library loaded`. A missing or stale snapshot
falls back to that source path.

The loader's own footprint is the 2,049-cell `slice-buf` (one cell of NUL
room) and a handful of variables; the source text is interpreted out of the
buffer as it arrives.
The packed loader's own buffer is taken from the dictionary the first time a
packed slice is loaded, so a board that never loads one does not pay for it.
That gives the data stack back the room the old `text-buf` took: in the
D16SEG map the gap between the dictionary and the stack is 44,998 cells,
where the old loader left 12,257 of them free and the new one leaves 32,985.
(The old figure was measured before the kernel grew by 926 cells.)

The baked boot loader does `1 screen` (start), then loads the `dict` object
(the snapshot loader) and tries `boot-dict`. A good snapshot restores
essentials without running the compiler; `boot-finish` then prints the banner
and loads the BDOS chapter. A missing or stale snapshot falls back to
`s" essentials" need`; edit and the other modules are loaded on demand.
`dict` is a small TEXT object right after bdos, so the boot reaches it before
any module and module growth does not move it. `s" name" save-dict` captures
the running dictionary as a new DICT profile chain and reports its word and
slice counts; the old entry is removed after the new one is in place.
`npm run build:slices` regenerates the snapshot and the three module deltas
with the image; `npm run build:slices:source` writes the source-only image for
debugging. `dict-err` holds 0 after a restore, or the failing guard number when
the source path ran. The IDE loads the same `slices.bin` and takes the shipped
build id from `slices.manifest.json`, so the simulator boots the snapshot as
well; the transcript's "Config-flash slices loaded" entry means the id is in
place (assemble again if it arrived late).

After the baseline, `boot-menu` loads the one-slice `bootmenu` object, asks

```text
0: Forth; 1: Forth+Asm; 2: Lila; 3: Games.
```

and waits five seconds for a key; `0`, Enter or the timeout selects plain
Forth. The question words are removed again before a module load, so their
dictionary cost does not reduce the Lila profile. The `bx` helper then loads
`util-dict` (the `utilities`, `dev` and `sd-expansion` words) for choices 0
and 1, and `asm-dict` as well for choice 1; `2` loads `lila-dict` and enters
the Lila session directly, and `3` opens the games menu. Each delta falls back
to its source object (`s" asm" need`, `s" lila" need`) if it is missing or
stale. `boot-modules` records what a saved snapshot already carries, so a
profile captured at the prompt is not loaded a second time. `graphics`,
`audio`, `games` and the other device modules remain on-demand: `s" graphics"
need`, `s" games" need`, `s" sd-inc" need` and `s" lilasd" need`, each printing
`Loading <name>`.
`sd-base` is pre-loaded in the boot dictionary: it provides the FAT file core
(mount, open, close, read, write, delete, find/next) for Forth and Lila.
`utilities` keeps `type-slice`/`list`; the old full-screen `edit` slice and its
`devedit` dispatcher are gone, and `ted` is the editor. `dev` installs the
`BF:`/`SD:` tool dispatchers; `sd-expansion` adds the raw-sector buffer, the
block cache, the directory listing and the console hooks. BDOS function 40
owns the one-second volume-serial check and remounts through the normal FAT
mount; there is no separate `sd-auto` module.
`30 screen` (or `s" hello" find screen`) loads the hello test source. The
sample player is loaded on demand: `s" audio" need`, then
`s" swoosh" find sample` plays the 2-second 11.10 kHz μ-law demo (blocking).
`s" swoosh" find sample-start` plays it in the background from the sound
window and returns at once; `sample-stop` stops it. `s" ping" find sample` is
the short one-slice demo. `xmodem` receives a CRC file; its message says
`Press key to abort`, and any PS/2 key cancels the transfer and sends `CAN`
twice to the sender. `s" lila" need` still loads the on-device LILA compiler
from source.

Flappy, Frogger and Pac-Man carry the new game flag (directory/header flag bit
1, `0x0200`) and are listed by the games menu in alphabetical order. Bit 0
stays the app flag. A future game only needs the game flag set in
`make_slices`; the ULAW rate also uses flag bits, so the menu also requires
type `BINARY`. The PS/2 host sender is no longer a slice: it lives in the
BIOS, and `binit` initialises the keyboard before the menu (BIOS function 8
and the `cls` word repeat it without a slice load).

Each game slice carries its own tile pack at segment offset `0x1000`
(`0x0A57`, count, then index + 32 words per tile). The three art sets overlap
in the tile bank, so the menu copies the chosen pack into `0xF3000` before it
enters the game; the baked bank holds only the console font.

The development board runs **unprotected** (`cf-status` reads 0); the boot
script defines `cf-protect` but does not call it. If you do not re-arm the
block protect, the fast flash paths below need no `cf-unprotect`. If you do
call `cf-protect`, a later **full** `npm run flash:tile` (which rewrites the
bitstream at 0 and the boot image at `0x080000`) needs `cf-unprotect` first;
`npm run flash:slices` only touches the unprotected region above the
configuration area.

## Flash (tested)

```sh
cd /Users/olf/Projects/Trae/Deep16/Deep16

# Fast paths (no bitstream, no cf-unprotect on an unprotected board):
npm run flash:slices       # slice area at 0x0A0000 + the IF volume
npm run flash:image        # boot image at 0x080000 + slices + IF

# Full path, only when the RTL/bitstream changed:
npm run synth:tile         # .fs + image.flash.bin
npm run flash:tile         # .fs + boot image + slices

# If the board is protected (cf-status != 0), run cf-unprotect first for the
# full path.  --unprotect-flash is a no-op on this chip, so the script no
# longer passes it.
# power-cycle after flashing.
```

What `flash:tile` runs:

```sh
openFPGALoader -f fpga/gowin/impl/pnr/deep16_board_tile_flash.fs
openFPGALoader -f --external-flash --file-type bin \
  -o 0x080000 artifacts/image/image.flash.bin
bash scripts/flash_slices.sh        # slices at 0x0A0000, IF at 0x0E0000
```

The IF volume is the slow part of a slice flash (3.1 MiB over BSCAN). The
volume allocates files from the start and zero-fills the unused tail, so
`flash_slices.sh` compares `if.bin` with a copy of the bytes last written
(`artifacts/image/.if.flashed.bin`) and rewrites only the prefix up to the
last change, rounded to a 4 KB sector. An identical image is skipped, and an
edit near the start of the volume costs one or two sectors instead of the
whole volume. Set `IF_FULL=1` to force a complete rewrite after a failed or
interrupted flash.

| Flag | Region | Persistent |
|---|---|---|
| `-m` | FPGA SRAM | no (runs until power-off) |
| `-f <build>.fs` | FPGA configuration at 0 | **yes** |
| `-o 0x080000 image.flash.bin` | boot image | **yes** |
| `-o 0x0A0000 slices.bin` | source slices (64 slots) | **yes** |
| `-o 0x0E0000 if.bin` | IF FAT12 volume | **yes** |
| `programmer_cli --run 13` | external config flash (Gowin CLI path) | yes, but openFPGALoader is the tested route |

## Installer fallback (on-die FLASH608K)

`rtl/flash/flash_installer.sv` is a standalone top with the `image.flash.hex`
ROM. It has no CPU and no PSRAM: it erases the pages it needs, programs the
image (12,352 words) and compares all of them. LEDs are active low: 0 blinks
while working, 1 steady = PASS, 2 steady = FAIL.

```sh
openFPGALoader -m fpga/gowin/impl/pnr/deep16_installer.fs   # LED1 steady = PASS
```

The Gowin Programmer GUI is an alternative, not the tested route. Do **not**
write the 444 KB tile bitstream into the 608 Kbit user flash: it does not fit.

## D16D tile image

The tile build uses the same 24K flat image as the console, but `D16SEG`
scatters it: `CS=0` flat code, `DS=0x1000` data and dictionary (base `0x3FBA`),
`SS=0x2000` stack, and `CS=0x3000` for the BIOS/demo and soft-float library
copied from image `0x4A00..0x5FFF`. The flat image is 48 KB; the rest of the
76 KB boot image is `0xFF`.

## Simulation

```sh
npm run sim:flashboot   # full loader: header, CRC, flat/DS/BIOS copies
npm run sim:bootspi     # 0x03 reader through the real SPI master
npm run sim:installer   # on-die installer fallback
```

`sim:flashboot` preloads `image.flash.hex`, answers the SPI reads, models the
PSRAM writes and checks the entry word, the flat image and both D16SEG copies.

## Fit

| Build | BSRAM | CLS | Logic |
|---|---:|---:|---:|
| **tile config-flash + D16D (2 Dec 2026)** | **26/26** | **4,290/4,320** | **8,513/8,640** |
| installer (one-time) | 26/26 | 3,445/4,320 | 6,679/8,640 |

The logic count is 6,611 LUT, 834 ALU, 178 SSRAM; the 2,888 registers use 43%
of the 6,771 flops. **30 CLS and 127 logic cells remain free**. The boot move
freed **15 CLS** over the 4,294/4,320 timer build: the on-die read controller
and the FLASH608K primitive are gone, and the loader reuses the SPI master.

## Files

```
rtl/flash/boot_spi_read.sv       config-flash 0x03 reader (shares the SPI master)
rtl/flash/flash_boot.sv          boot copy + CRC + D16SEG scatter
rtl/flash/flash608k_ctrl.sv      on-die installer read/program/erase
rtl/flash/flash_installer.sv     one-time installer top
rtl/sim/flash_boot_tb.sv         full loader + PSRAM write model
rtl/sim/boot_spi_tb.sv           reader + SPI master + flash model
scripts/flash_gowin_tile_flash.sh config + boot image + slices
artifacts/image/image.flash.hex  installer ROM, 12,352 32-bit words
artifacts/image/image.flash.bin  76 KB boot image for 0x080000
artifacts/image/if.bin          3.125 MiB IF FAT12 volume
```

## If the board looks dead

The FPGA is not bricked by this design. Recover with the same one-command, or
with JTAG:

```sh
openFPGALoader --detect                       # should show GW1N(R)-9C
openFPGALoader -m fpga/gowin/impl/pnr/deep16_board_tile_flash.fs  # tile in SRAM
npm run flash:tile                                               # persist all three
```

The build holds the core on a bad header/CRC (LED0 steady lit), so no UART and
no DVI is expected — that is not a brick. If the config flash was overwritten,
run the installer fallback above (LED1 steady = PASS).

## HDMI +5V caveat (observed on the board)

With the monitor connected, the board's power LED went out; unplugging HDMI
restored it. The monitor is loading or back-feeding the HDMI +5V pin, which is
independent of this RTL. Use USB power, try another monitor/cable or an HDMI
cable with the +5V wire removed, and unplug HDMI first if the power LED drops.
