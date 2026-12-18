# Hardware notes

## PS/2 keyboard (receiver and host sender)

The board build has a PS/2 keyboard port in both directions. The receiver is
from 2026-10-27; the host sender was added 2026-11-06 for keyboards that need a
host init (the Periboard 409P). Board-verified: the boot init brings the
keyboard up with no typing, the console echoes PS/2 keys at the prompt, and
the board still boots to the prompt with no keyboard attached.

- **Receiver:** `rtl/ps2_rx.sv` — 2-FF synchronisers, 11-bit frame, odd parity,
  Set-2 make/break/extended decoding, Shift/Ctrl/Alt/Caps state. It emits a
  16-bit raw make event, not ASCII: bit 15 marks the event, bit 14 is the E0
  prefix, bits 13:10 are Caps/Alt/Ctrl/Shift, and bits 7:0 are the scan code.
- **Map (software):** the BIOS decoder in `asm/forth_nano.asm`
  (`ps2_decode`, image `0x699C`) maps the event through the layout tables at
  BIOS data at `CS=0x3000:0x00C4`. `scripts/make_ps2map.mjs` generates the tables; the default
  is **German QWERTZ** (index 0) and US QWERTY is index 1. y/z are at each
  other's US positions in DE, and the umlauts/ß carry their Latin-1 codes
  (`0xE4/0xF6/0xFC/0xDF`). Extended arrows/Home/End emit
  `C-B/C-F/C-P/C-N/C-A/C-E`; AltGr supplies `@ { [ ] } \ | ~` and the other
  German AltGr characters. The console drops C0 control bytes, so navigation
  keys cannot corrupt a line. The old 2048 × 8 BSRAM pROM is gone, so a new
  layout is data, not another pROM page. The first synthesis after the move
  still reports 26 SDPB (26/26); the pROM instance is gone, but the freed
  block has not shown up in the top-level count yet (see `PS2LAYOUT.md` §9).
  `layout!` writes the active index at DS `0xFFC1` on the board (and the old
  `0x57DC` cell on the generic/flat map).
- **Host sender and init (BIOS):** `ps2_send` and `ps2_init` live in
  `asm/forth_nano.asm` at BIOS `0x5490` (segment offset `0xA90`), not in a
  flash slice. `ps2_send` takes the byte in `R1` and sends start + 8 data bits
  LSB first + odd parity + stop with the keyboard's clock; it returns 1 when
  the keyboard clocked the frame and 0 when the start bit never produced a
  clock. `ps2_init` retries `0xFF` (reset) while the sender sees no keyboard
  clock (four attempts, ~0.3 s apart), then waits for ACK/BAT and sends
  `0xF4` (enable scanning) four times. The request holds CLK low for 400
  sender-loop iterations (>100 µs at 6.75 MHz, with margin). BIOS function 7
  exposes the sender and function 8 re-runs the init (`7`/`8` in the caller's
  `R0`, parameters in `R1`).
- **Boot init:** `binit` (BIOS function 1) calls `ps2_init` before the banner
  and the prompt, so the keyboard is scanning before the menu appears. The
  waits use D16nano cycle-counter ticks (`0xF006A` high word, ~9.7 ms each)
  for the ~0.3 s settle and the 1 s/0.4 s timeouts, but a present keyboard
  answers in milliseconds: the init watches the receiver's frame toggle
  (`0xF0066` bit 7) instead of sleeping through the whole window. A missing
  keyboard makes the sender time out and the boot continues. `cls` repeats
  `binit` (and therefore the init); BIOS function 8 does it without clearing
  the screen. The old Forth words and the `ps2host` slice are gone. A guard
  skips the init when `0xF0066` reads erased memory, which is how the JS core
  (no PS/2 model) presents it.
- **GPIO:** the two FPGA pads are open-drain `inout`s. Control 6 (`0x200C`)
  bits 9/10 pull CLK/DATA low (the tile engine ignores bits 15:9 and only uses
  bit 8); `0xF0066` bits 5/6 expose the synchronised levels for the software.
  Released lines go high through the external pull-up/level shifter.
- **Board pins:** FPGA **76 = CLK**, **77 = DATA**; on the J6 header that is
  **pin 11 = CLK**, **pin 10 = DATA**, both 3.3 V bank 1. +5 V is J6 pin 18,
  GND pin 23.
- **Power/interface:** the keyboard needs **5 V** and a mini-DIN-6
  socket/breakout. The GW1NR-9 is not 5 V tolerant (DS117 absolute maximum I/O
  voltage is 3.75 V). The level shifter must be **bidirectional** (BSS138,
  TXS0108E or equivalent): the FPGA pulls the 3.3 V side low, so a one-way
  5 V -> 3.3 V buffer is not enough. Open-collector pull-ups on the 5 V side
  are required as usual.
- **Receive integration:** the raw event is pushed into the architectural
  keyboard FIFO (`0xF0060`/`0xF0062`). BIOS `getch`/`getstr` and the games
  decode it; the menu calls the decoder directly because it runs inside the
  BIOS shadow bank. The old PS/2 -> UART RX bridge and control-6 bit 11 are
  gone: the serial UART is a separate stream, and the ASCII host path is the
  legacy byte with bit 15 clear.
- **Clock filter:** a PS/2 edge is accepted only after the clock line has been
  low for two consecutive 6.75 MHz samples, so a short ring from the level
  shifter cannot shift the rest of a frame.
- **FIFO and IRQ:** the keyboard FIFO is 16 entries; the IRQ handler drains it
  into a 32-entry ring in the kernel data window (`0x52C0`, head/tail at
  `0x52C0/0x52C1`) and BIOS function 12 decodes and pops the next character
  (0 when empty). The console reads the FIFO through BIOS; the IRQ ring is an
  optional API. The push and pop sides are clocked together: a key arriving in
  the same cycle as a console read updates both the tail and the head, so the
  count cannot drift and replay an old character.
  The UART RX FIFO is 16 bytes, enough for `serial` and the XMODEM byte
  stream (the tool loops per byte).
- **Area:** the pROM is gone, which is the point of the software decoder. The
  baseline was **4,293 / 4,320 CLS** and `25 SDPB + 1 pROM`; the first build
  after the move is **4,191 / 4,320 CLS**, logic 8,226 / 8,640, BSRAM
  26 SDPB. The freed block is still a follow-up. The sender and init are BIOS
  software (no CLS).
- **Tests:** `npm run sim:ps2` (pin-level raw receiver, no board);
  `tests/ps2map.test.js` pins the layout tables and the decoder reference;
  `tests/ps2-raw.test.js` boots the segmented image and types raw DE/US events
  through the real BIOS; `tests/ps2-bios.test.js` runs the BIOS reset/enable
  with a scripted keyboard and pins the ACK/BAT order and the no-keyboard
  timeout. The Periboard 409P is the reference board keyboard; the boot-retry
  timing is board-verified (2026-11-09).
- **Caveat:** PS/2 is not hot-plug. Connect the keyboard before power-up. Old
  keyboards can draw up to ~275 mA from 5 V; check the USB-C VBUS budget (the
  Periboard is about 30 mA).

## DVI tile renderer reset

The fill handshake's render-side state (`armed`, `free_seen`, `wr_buf` and
`ready_toggle`) is cleared on `rst_render` in `rtl/dvi/dvi_tile.sv`. The scan
side resets `ready_seen` and `free_toggle` on `rst_pixel`; if `ready_toggle`
kept a 1 from before a button reset, the first fill flipped it to 0, the
`ready_diff` compare stayed 0 and no line was ever accepted, so the picture
stayed black until a power cycle while the CPU and UART kept working.

## I2S audio (MAX98357A)

The tile build defines `D16_PERIPH` and drives the MAX98357A from the I2S
block at `0xF00A0`. The format is fixed: BCLK 675 kHz (6.75 MHz / 10), LRCLK
21.09375 kHz (BCLK / 32), 16-bit I2S, the same signed mono sample on both
slots. No MCLK and no I2C.

| MAX98357A pin | D16 |
|---|---|
| Vin | 3.3 V (or 5 V; the breakout accepts 3.3–5 V logic) |
| GND | GND (J6 pin 23) |
| BCLK | J5 pin 5 / FPGA 25 |
| LRC | J5 pin 6 / FPGA 26 |
| DIN | J5 pin 7 / FPGA 27 |
| SD | leave open (the breakout's 1 MΩ pull-up enables it; mono is on both slots) |
| GAIN | leave open for 9 dB; 100 kΩ to Vin = 3 dB, Vin direct = 6 dB |
| OUT+ / OUT− | 4–8 Ω speaker, no coupling capacitor |

Start with 3.3 V and an 8 Ω speaker: the amp is ~0.8 W there and the board's
regulator has an easier time. 5 V from J6 pin 18 gives more volume but the
USB-C supply must handle peaks. The MAX98357A GAIN strap does **not** reduce
gain when tied to GND: GND direct is 12 dB, 100 kΩ to GND is 15 dB; use Vin
for the lower settings.

At the Forth prompt:

```text
sound        \ I2S level 0  status 0
beep         \ 164.8 Hz square, looped in the hardware FIFO
sfx-off
```

`sound` proves the MMIO block answers; `beep` proves BCLK/LRCLK/DIN. If the
registers answer but there is no sound, check the amp's Vin/GND, the SD
voltage (below 0.16 V is shutdown; tie SD to Vin to force left/enabled), the
speaker on OUT+/OUT−, and the three I2S pins with a scope or logic analyser.
Board-verified 2026-11-09: `beep` audible through an Adafruit MAX98357A
breakout at 3.3 V with an 8 Ω speaker, GAIN and SD left open. The FIFO-low IRQ
is an output but is not wired into the SIC yet. The games use BIOS functions 9
(start an effect) and 10 (one tick per frame) for short 128-sample effects:
Flappy death, Pac-Man waka/ghost/death, and a Frogger low-time warning. Flappy's
flap (effect 1, mode 3) instead streams: function 9 seeds a 16-bit LFSR and an
envelope, and function 11, called from Flappy's frame-wait loop, pushes one
low-passed sample at a time whenever the FIFO has room. Four frames then give a
single ~66 ms filtered-noise puff with a fast attack and exponential decay,
instead of a 6 ms buffer repeating at 165 Hz. The five Flappy WAVs are staged in
`assets/audio/flappy/` but are not converted or used by the build yet;
`SOFTPCM.md` has the planned sample player for them, music and voices.

## Timer, SPI and UART TX (implemented 2026-10-27)

These are built only in the **D16nano tile/config-flash** build (`D16NANO` plus
`D16_PERIPH`); the older D16MINI text build is already at 4,305/4,320 CLS and
does not instantiate them. The packed-image tile experiment stays RX-only and
does not define `D16_PERIPH`.

- **Timer — `rtl/deep16_timer.sv`, `0xF0020`–`0xF002F`.** A 32-bit
  millisecond counter and a 15 kHz tick (450 cycles at 6.75 MHz) that drives
  SIC pending bit 1. The IRQ-enable bit is stored; the SIC ENABLE mask selects
  the source. The former 32-bit compare and sticky match flag were removed to
  recover CLS for the GW1NR-9C; no shipping software used them. The old compare
  addresses (`0x26`/`0x28`) read zero and ignore writes, and CTRL.b1 /
  STATUS.b0 are reserved zero. Registers: CTRL `0x20`, VALUE low/high
  `0x22`/`0x24`, STATUS `0x2A`.
- **SPI — `rtl/deep16_spi.sv`, `0xF0080`–`0xF008F`.** One byte-wide mode-0
  master, 8 bits MSB first, programmable half-period divider, two active-low
  chip selects. Registers: CTRL `0x80` (CS bits), STATUS `0x82` (busy, done,
  CS), DATA `0x84` (write starts, read returns the byte received), DIV `0x86`.
  SCK = CPU clock / (2 × (DIV+1)); DIV 0 is 3.375 MHz at 6.75 MHz, DIV 8 is
  ~375 kHz for SD initialisation. The SD protocol, flash commands and CRC live
  in software.
- **Pins.** SD socket: **36 SCK, 37 MOSI, 38 CS, 39 MISO**, 3.3 V. A separate
  external SPI flash can share SCK/MOSI/MISO and use **25** as its CS; the
  on-board configuration flash is deliberately **not** used. All are 3.3 V
  bank pins.
- **UART TX.** The D16nano UART now has a **one-byte TX holding register** (the
  64-byte RX FIFO stays). Status bit 1 (TX ready) and bit 3 (TX idle) are live;
  a write to `0xF0042` starts an 8N1 byte at the fixed baud divisor. This is the
  path for future X/YMODEM host transfers. The tile console still owns the
  screen; the UART TX is a second output, not a replacement.
- **Current tile build** (29 Oct 2026, after the raster source and per-row
  fine scroll): CLS **4,281 / 4,320 (39 free)**, LUT 6,560 + 769 ALU,
  FF 3,012, BSRAM 24 / 26, SSRAM 184; `dvi_pixel` **78.262 MHz**,
  `dvi_render` **30.343 MHz**, `psram_clk` **77.841 MHz**, `clk_cpu` 15.345,
  all clocks TNS 0 (`place_option 0`, `route_option 1`).
- **Measured cost** (tile/config-flash build, 28 Oct 2026, after PS/2, timer, SPI,
  UART TX, the three-bird sprite bank, the segmented map and the flash read
  port): Logic 8,283 / 8,640 (96 %), CLS **4,237 / 4,320** (**99 %, 83 free**),
  registers 2,985 / 6,771, BSRAM 23 / 26, I/O 26 / 71. The tile build closes
  `dvi_pixel` at 79.292 MHz (TNS 0) with place 0 / route 1.
- **Tests:** `npm run sim:timer`, `npm run sim:spi`, `npm run sim:uarttx`;
  `npm test` is the CPU suite. The 24K BSRAM builds (and `sim:board`) are
  retired - see `archive/24k-bsram/README.md`.
- **Not in this slice:** timer interrupt / SIC, an SD or flash protocol in
  hardware, and the external flash chip itself. The timer and SPI are polled.
  The SPI master is verified with a loopback; the SD protocol is now software,
  below.

## SD card driver (software, 2026-10-28)

The SD card needs no new RTL: `rtl/deep16_spi.sv` is a byte master and the
protocol is the **Forth driver in `screens/flash/sd.fth`** (loaded with `s" sd-card" need`), so it
costs zero CLS and is testable in the JS core.

> **Update (FAT32).** The byte-level SD driver and the FAT32 filesystem now
> live in the BDOS chapter at `CS=0x4000`, BDOS functions 30..39
> (`asm/bdos_block.asm`). `sd.fth` is a thin wrapper over the kernel word
> `bdos ( arg1 arg4 fn -- r0 )` and adds `fat-mount`, `sd-dir`, `sfind`,
> `sopen`, `sread`, `swrite`, `sclose` and `sdel`. `sd-init`, `sd-read`,
> `sd-write`, `block`, `save-block`, `include` and `blk` keep their old shapes
> (`sd-init` returns `0` or the failing stage; `sd-read`/`sd-write` return `0`
> on success). The FAT layer is root-only, 8.3 short names, one handle, and
> supports create, overwrite/truncate, extend and delete. The full chapter is
> staged from five `bdos` slices by `bd`, so the FAT words work only after the
> chapter is loaded. The paragraphs below describe the original Forth driver
> and remain useful for the protocol details.

- **Registers and segment.** The SPI registers are ES-relative (ES = `0xF000`),
  so two kernel primitives were added for Forth: **`es@` ( off -- x )** and
  **`es!` ( x off -- )**. They are the only kernel change; everything else is
  boot-script Forth. `es@`/`es!` exist in both kernels (`forth.asm` and
  `forth_nano.asm`).
- **Identification** at **~100 kHz** (`sd-clk`, default 32 — one step below
  the 400 kHz the spec allows): 80 clocks with CS high, then CMD0, retried
  three times with a fresh 80-clock preamble because the first command after
  power-up is the one that fails on some cards; then CMD8 (with the `0x1AA`
  echo), the init poll, CMD58 (OCR, CCS → block vs byte addressing) and CMD16
  (512-byte blocks). Then the divider goes to 0 (3.375 MHz). Every command is
  framed by its own CS low→high edge. `sd-clk @` is the knob — `32 sd-clk !
  sd` re-runs it at another divider with no rebuild.
- **The init poll** tries the three ways a card can be brought out of idle:
  ACMD41 with HCS=1 (SDHC/SDXC), ACMD41 with HCS=0 (SDSC v1, which rejects the
  high-capacity bit), then CMD1 (MMC, which has no ACMD41). Each is bounded at
  1,024 tries and gives up as soon as the card stops answering, so a dead card
  reports in about a second instead of hanging.
- **Words** (all documented in `FORTH.md`): `sd` (report the card),
  `sd-init`, `sd-read ( sector -- n )`, `sd-write ( sector -- n )`, `sd-buf`,
  `blk`, `block ( sector -- addr )` (read on a miss), `save-block`.
  `sd-init` returns `0` when ready, otherwise the stage that failed:
  1 CMD0, 2 the CMD8 echo, 3 ACMD41, 4 CMD58, 5 the read token, 6 the write
  response. CMD8 is optional (a v1 card ignores it; CMD58's CCS picks block or
  byte addressing), every command gets its own CS edge, and `sd-r1 @` holds the
  raw byte the card sent in that stage, so `255` means nothing was on the bus.
- **Sector size and reach.** One 512-byte sector per call, held as **512
  characters, one per cell**, in a dictionary buffer (`sd-buf`, 512 words of
  `free`). Sector numbers are 16 bits: 32 MB of the card, which is also what a
  Forth block system asks for.
- **Image cost.** The boot script is now baked packed, **two characters per
  cell** (`embed_forth.mjs`, the assembler's `.string`), and `read_line`
  unpacks a line into `tib_kbd`; that halved the script's data-section cost and
  paid for the SD driver. Tile build after the SD driver: `dict_free 0x45E0`
  (1,056 words before the BIOS at `0x4A00`). Adding the flash `screen` code and
  its 2,048-cell unpack buffer moves it to `dict_free 0x471F`, so 737 words
  remain before the BIOS; the runtime dictionary reports `free` 32,578. The
  flat D16MINI builds are archived. Resources at that point:
  Logic 8,483 / 8,640, CLS **4,314 / 4,320**. The loader's read-back verify was
  then dropped and the flash read port added: 4,237 CLS, 8,283 logic.
- **Tests.** `tests/segmented.test.js` boots the segmented image in the JS core
  against a byte-level SD model (`SdCard` in `js/deep16_simulator.js`, wired to
  the SPI registers at `0xF0080`): identification, a sector written and read
  back, `block`'s cache and `save-block`, and a card that never answers (the
  driver reports `SD init error 1` instead of hanging). The model answers
  CMD0/8/55/41/58/16/17/24 and reports SDHC; the RTL master keeps its own
  loopback test (`npm run sim:spi`).
- **Source from the card.** `include ( first count -- )` reads `count` 512-byte
  sectors and hands them to `included`, so a source file is a run of sectors:
  lines separated by LF, the tail padded with LF. The starfield now lives on the
  card (`screens/starfield.fth`, seven sectors) instead of in the image; its
  load line is `1 7 include`. `scripts/make_screens.mjs` pads one or more `.fth`
  files into a sector-aligned blob, prints each file's `first count` and the
  `dd` line that writes it to the card. Up to 11 sectors (5.5 KiB) per include;
  the payload sits above a staging sector in `sd-buf`, so a read never
  overwrites a sector already moved into place. A load cannot be looped over:
  `included` ends the line it was called from, which is why one call takes the
  whole run.
- **Board test.** On the running console run `cf-unprotect` and confirm
  `cf-status hex . decimal` reads 0, then `npm run flash:tile` (power-cycle
  after), then:

  ```text
  sd                  \ SD card ready
  0 sd-init . cr      \ 0
  sd-r1 @ . cr        \ 0
  ```
  If it reports a stage, `sd-r1 @ .` says what the card answered and
  `8 sd-clk ! sd` / `64 sd-clk ! sd` change the identification clock.
  ```text
  65 sd-buf c! 5 sd-buf 1+ c! 3 sd-write . cr    \ 0
  0 sd-buf c! 0 sd-buf 1+ c!
  3 sd-read . cr                                  \ 0
  sd-buf c@ . sd-buf 1+ c@ . cr                   \ 65 5
  ```
  `block`/`save-block` behave the same way; `blk` holds the sector in the
  buffer (`-1` before the first `block`).
- **FAT32:** the BDOS chapter reads the BPB (MBR type `0x0B`/`0x0C` or a
  superfloppy), validates the geometry, maintains the FSInfo free count and
  allocation hint, and walks/extends the cluster chain. Directories are the
  root cluster only; long names are skipped on read and their entries are
  removed with the short entry on delete. Allocation and writes use both FAT
  copies. Arithmetic uses shifts and 32-bit cell pairs, never `DIV`/`DIV32`
  (the nano core traps those to the ILL handler).
- **Not yet:** more than one open handle, subdirectories, long-name creation,
  `format`, and 32-bit sector numbers.

## Segment-base split (`D16SEG`, second slice)

The tile/config-flash build enables the segmented map with `` `define D16SEG ``
in `d16tile_flash.sv`. The text and packed builds keep the old flat map.

- **Kernel code:** `CS=0`, code at `0x0100`; ILL/divtest code also in `CS=0`
  at `0x5000`/`0x5300`.
- **Kernel data + dictionary:** `DS=0x1000`.
  - `0x0000..0x1FFF` — SD block/sector buffers, still unused.
  - `0x2000..0x2FFF` — return stack, top `0x2FF0` down, 4,080 frames.
  - `0x3000..0x49F8` — kernel data and the boot script.
  - `0x4A00..0x57DC` — flat BIOS/showcase; the board DS mirror stops at `0x3FB9`.
  - `0x3FBA..0xEF7F` — dictionary, with relocated headers at `0xFB80` and the keyboard/string block at `0xF000`.
- **Data stack:** `SS=0x2000` offset top `0xF000` on the board, 64K word window. The BIOS and ILL
  handlers set their shadow `SS` to `0x2000` before using the caller's stack.
- **Return stack:** a DS offset window at `0x2FF0` down. It cannot be a segment
  of its own: every return-stack access is `LD`/`ST` through DS, so it has to
  stay a DS offset. It also has to stay *below* the dictionary (`0x3FBA` on the board, grows
  up). The first segmented build kept it at `0x5FF0` with the dictionary
  starting at `0x5800`; that left only ~300 calls of headroom, so
  `1000 deep` overwrote the word it was running and froze the machine.
- **BIOS code:** `CS=0x3000`, copied by the loader from the flat image's
  `0x4A00..0x5FFF` to `0x30000..0x315FF`; SWI target `0x3000:0`. The tail
  after the BIOS/demo data is the soft-float library at `0x5800`; BIOS/demo
  data is in `DS=0x1000`; the D16D demo still uses the flat segment-0 data
  copy at `DS=0x04A0`, and the BIOS f6 restores `DS=0x1000` on return.
- **Vectors:** SWI/ILL vectors are written through `CS=0` to physical 0/2;
  they cannot use the new DS.
- **Loader:** `flash_boot` writes the flat image, the `DS=0x1000` data copy,
  and the `0x3000` BIOS/demo copy. The CRC covers the flash read; the read-back
  verify was dropped; the CPU read port it paid for was removed again in
  phase 2a. The extra logic is gated by `D16SEG`; the text build's loader is
  unchanged.
- **Measured tile build (28 Oct phase-1 image):** Logic 8,283 / 8,640
  (96 %), CLS 4,237 / 4,320 (99 %, 83 free), registers 2,985 / 6,771,
  BSRAM 23 / 26, I/O 26 / 71. The config-flash bridge adds the mux/pins:
  4,274 / 46 free in the flashed phase-1 build. Phase 2a (code only) is
  4,259 / 61 free but its dvi_pixel placement is 65.973 MHz; it is not flashed.
- **Simulation:** `tests/segmented.test.js` scatters the image the way
  `flash_boot` does and boots it in the JS core: banner, `free`, arithmetic,
  1,000-deep recursion, `catch`/`throw`, and 20,000 cells on the data stack.
  It is the only coverage of this map without the board.
- **Hardware status:** the previous slice (data/dictionary segment) booted on
  the board, ran Flappy, `1 2 + .`, `ver` and the UART, and reported `free`
  41,260 — but `1000 deep` froze, which is the return-stack/dictionary
  collision above. The return-stack move is source-only and needs the next
  board test.
  `flash:tile` must regenerate the user image with `D16SEG=1`; it now does.
  If `free` still reports 39,212, the old flat user image is still in the
  on-die flash even though the segmented bitstream is loaded.
- **Done:** the SD driver/block layer, `include`, the config-flash SPI
  bring-up (JEDEC ID, BP=2 MB, sector program/read) and the 4 KB slice layer.
  The on-die flash CPU read port was removed in phase 2a; the boot image now
  lives in the config flash at 1 MB, and the on-die FLASH608K is only the
  installer fallback.

## USB keyboard attachment (alternative)

For attaching a USB keyboard to the Tang Nano 9K without a separate
microcontroller, consider the **usb_hid_host** FPGA core:

- Repo: https://github.com/nand2mario/usb_hid_host
- Compact USB HID host core supporting **keyboards, mice, and gamepads**.
- **No CPU required** — all-in-one design; reports keystrokes directly.
- Small footprint: **< 300 LUTs, < 250 registers, 1 BRAM block** — fits the
  Tang Nano 9K budget (and is much lighter than a Pi Pico / external MCU).
- Vendor-agnostic Verilog; includes a Tang Nano 9K/20K sample project.
- Also has a companion **usb_host_pmod** board for pmod-style connections.

Integration: add `usb_hid_host.v`, `usb_hid_host_rom.v`, and
`usb_hid_host_rom.hex` to the build, wire the USB data lines to a free
header/pmod, and feed the reported key codes into the existing keyboard
FIFO (`0xF0060`/`0xF0062`) — keeping the ASCII/scan-code contract the
BIOS and Forth kernel already expect.

This is the preferred lightweight alternative to an external USB-host MCU
(Pi Pico, STM32, etc.) for the standalone DVI + keyboard build.

## Serial stream: `serial` and `xmodem`

The D16D console is the tile screen and the PS/2 keyboard. The UART
(`0xF0040` status, `0xF0042` data) is a separate byte stream, not the console;
the simulator/tests define `CONSOLE_MIRROR` so they capture every console
byte. On the board, two independent flags reach the UART:

- `mirror-on` / `mirror-off` (base dictionary) set ECHO_FLAG bit 7, which makes
  the Forth kernel `put_char` also send console output to the serial stream.
  That is a capture aid, and it separates a console-input fault from a DVI
  display fault: the same text appears on both.
- The resident shell also polls the UART when no PS/2 key is pending; the
  first UART byte sets ECHO_FLAG bit 6, and BIOS f2 (`uart_tx_keep`) mirrors
  tile-console output while bit 6 is set. This lets `ood16/hw-smoke.mjs` drive
  the shell and `.EXE` smoke tests over USB serial. Bits 6 and 7 are separate
  so shell and Forth mirrors do not duplicate bytes.
- `serial` (base dictionary, loaded at boot without an extension slice) polls
  the UART, echoes printable input and CR/LF back to the serial port, and
  interprets each line with `evaluate` until Ctrl-D (`catch` reports a bad
  line and the session continues). The typed echo goes to the serial stream
  only; while a line is evaluated the tool sets ECHO_FLAG bit 7 so `uart_tx`
  mirrors the results and errors to the serial stream as well. The echo cell
  is outside the boot image window, so `forth_start` writes the initial 1
  before the first console byte.
- `xmodem` (base dictionary) receives an XMODEM-CRC file into the free
  dictionary space above `here`, trims the 0x1A and NUL padding, advances
  `here` past the source, and runs it with `included`. Status and the byte
  count are printed on the DVI console; the serial stream stays binary.
- The UART TX is one byte deep; every ACK/NAK polls TX-ready. The RX FIFO is
  16 bytes, so the receiver reads each byte as it arrives; no 1K blocks.
- Planned expansions: write received files to config-flash source slices or
  SD sectors (`include`/`block`), and an XMODEM sender.
