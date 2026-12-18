# Deep16

A 16-bit RISC ISA with a browser-based assembler, disassembler and simulator
("DeepWeb IDE" / "DeepCode"), and **three interchangeable CPU cores** that
implement it:

| Core | What it is | Speed (µs per retired instruction) |
|---|---|---|
| **JS** | `js/deep16_simulator.js`, the behavioural reference | 0.04 |
| **WASM** | `wasm/deep16-wasm/`, Rust port for speed | 0.04 |
| **RTL** | `rtl/`, SystemVerilog → Verilator → WASM, a real 5-stage pipeline with a 4KB cache | 1.15 native / 2.6 in the browser |

The JS core is the golden reference: the other two are held to it, and
`tests/rtl.test.js` compares all three instruction by instruction. The RTL core
is a *microarchitecture*, not a second behaviour model — it is ~28× slower than
the behavioural cores even compiled natively, which is the price of being
cycle-accurate, and buys structure rather than speed.

Written as a personal architecture project between late November and mid
December 2025 and left unfinished. This repository is the result of picking it
back up: the core is real and works, several bugs are fixed, and the gaps are
documented below instead of being papered over.

## Running the IDE

The IDE is a static page; no build step is needed because both `wasm/pkg/` and
`rtl/pkg/` are committed.

```sh
python3 -m http.server 8000
# open http://localhost:8000/
```

A plain file:// open will not work: the WASM modules have to be fetched over
HTTP. Without a server the IDE falls back to the JavaScript core.

Pick the core from the settings cog in the header. Switching mirrors the current
machine state into the newly selected core, so the assembled program and the
register contents survive the change. The choice is remembered in
`localStorage`.

The front end shows the **Tiles** screen only: the D16nano FiT engine renders a
640x360 canvas. The simulator also models the I2S FIFO at `0xF00A0`: the first
Run click starts a Web Audio sink, and game sounds from BIOS 9/10 and the
μ-law sample player are audible. Stop or Reset suspends the sink. The **Screen Demo** and **String Demo** examples write FiT text
cells into the 82x26 map at `0xF1000`. **DeepForth** builds the generic nano
console with `CONSOLE_UART`, `D16NANO`, `D16SEG` and `CONSOLE_PS2`: console
output stays on the tile screen while browser keystrokes enter through the
D16nano PS/2 keyboard FIFO, the same route as on the board. **D16D Showcase
(tiles)** uses the board-image defines and boots into the showcase menu and
Flappy; graphics come from the simulated config flash. The old **Screen** (the
`0xF1000` text buffer) and **Terminal** (the UART view) front ends are gone from
the IDE; their code is kept in `archive/frontend-serial-text/`. The canonical
live kernel is `asm/forth_nano.asm`; `asm/forth.asm` is a compatibility symlink
to it. The retired standalone UART kernel is preserved at `archive/forth.asm`
and its legacy behavior is still covered by the `uart-*` tests.

The same renderer runs headlessly:

```sh
npm run render:tile -- --scene=menu --frames=1
npm run render:tile -- --scene=flappy --frames=5
npm run render:tile -- --scene=console --frames=1
# PNGs land in artifacts/tile/
```

It uses a deterministic 0x1000-step frame clock; graphics are the flash blob
built by `npm run assets:gfx`, not a video ROM.

To rebuild either compiled core after changing its source:

```sh
npm run build:wasm        # Rust core; needs rustup + wasm-pack
npm run build:rtl:wasm    # RTL core; needs verilator + emscripten
npm run build:rtl         # RTL core, native binary (obj_dir/deep16_rtl)
```

**If you change anything under `rtl/`, re-run `npm run build:rtl:wasm`.**
`rtl/pkg/` is committed, so without the rebuild the tests silently exercise
the previous model.

## Tests

```sh
npm test                        # the whole suite, ~4 min on a single core
node --test tests/rtl.test.js   # just the RTL core (~36 s)
```

Coverage, by file:

| File | What it pins |
|---|---|
| `assembler.test.js` | every encoding, `LDI` range, bit-index immediates |
| `disassembler.test.js` | round trip over all 32768 `LDI` patterns |
| `cores.test.js` | JS↔WASM agreement, `MUL32`/`DIV32` pair semantics |
| `shadow.test.js` | the shadow-register bank across contexts |
| `flags.test.js` | NZVC, including the carry heuristic |
| `mov-imm2.test.js` | the `imm2` function selector |
| `examples.test.js` | every program in `asm/` |
| `forth.test.js` | the Forth kernel, including the keyboard port |
| `wasm-state.test.js` | WASM core state round trips |
| `uart.test.js` | the JS core's UART port (`0xF0040`/`0xF0042`) |
| `uart-kernel.test.js` | the serial kernel end to end on the JS core |
| `rtl-uart.test.js` | the same kernel on the RTL core, stepped **and** in free-run |
| `console-parity.test.js` | the banner, a typed line and a backspace byte-identical on JS, WASM and RTL |
| `image.test.js` | the D16MINI boot image: content, `0xFFFF` fill, BIOS address, the one MMIO word kept out |
| **`rtl.test.js`** | **three-way parity, decode sweep, the pipeline** |
| **`fuzz.test.js`** | **random *programs* against all three cores** |
| `ui-core.test.js`, `ui-stats.test.js` | the IDE's core selection and counter line |
| `tile-engine.test.js` | the FiT engine: tilemap, text/art, sprites, palettes, scroll, latch |
| `tile-store-hook.test.js` | video-window stores routed to the engine |
| `tile-clock.test.js`, `ui-tiles.test.js` | `0xF0066` status, 60 Hz clock, Tiles mode/canvas |
| `d16d-image.test.js`, `ui-d16d.test.js` | browser D16D image = `buildImage()`, segmented scatter, real nano/D16D boots |
| `flash-assets.test.js` | generated graphics flash blob and loader |
| `showcase-render.test.js` | deterministic headless menu/Flappy/console PNGs |

Two of those earn their keep differently. `rtl.test.js` runs a **decode sweep**
— every one of the 65536 instruction words, from four register/PSW seeds, each
executed in isolation and compared against the JS core.

`fuzz.test.js` covers what a sweep structurally cannot: it generates random
*programs* and compares after every step, because every real core bug found
while building the pipeline was a property of a *sequence*, not of a word — the
shadow-bank bypass only appeared inside a handler, the keyboard FIFO pop only
while a program polled for keys. It asserts that at least one program entered
the shadow bank and one took a non-sequential path, and prints the actual
counts. Deepen it with `FUZZ_SEEDS=500 FUZZ_STEPS=1000`.

Two more checks are not part of `npm test`:

```sh
npm run sweep:rtl    # 524288 word executions, 4 seeds — must report 0
npm run trace:rtl -- asm/forth_nano.asm 200 --keys "1 2 + .\n"
node scripts/bench.mjs   # MIPS of all three cores
```

## The D16MINI board build (Tang Nano 9K) — 1.1

`D16MINI 1.1` is the machine that runs on the board: the Forth kernel on the RTL
core, backed by the Tang Nano 9K's embedded **64 Mbit HyperRAM**, with the console
on the on-board USB-UART and a black-and-white mirror of it on the HDMI
connector. It is a second build of the same RTL, selected by `` `ifdef D16MINI ``.

What is in it:

- **Memory.** 1,048,576 words (2 MiB) of PSRAM through the open-source
  controller at 51 MHz. The CPU runs at 13.5 MHz (27 MHz / 2). At power-on the
  loader expands the range-packed image (16 BSRAM blocks instead of 24) into
  PSRAM, **walks the whole 24,576-word window back and compares** it with the
  packed source, re-copying once on a mismatch, then releases the core (37 ms).
- **Cache.** 512 lines x 2 words, direct-mapped, write-through with update on
  hit, in front of the word-at-a-time bridge. Two BSRAM blocks: 1,024 words of
  data and 512 tags.
- **Dictionary in PSRAM.** The kernel probes word `0x6000` at boot; when it
  reads back, `HERE` moves there and the ceiling becomes `0xFFF0` (the top of
  segment 0, below the boot ROM), leaving about **39,000 free words** instead of
  the 2,116 of the BSRAM window. One image serves both boards: the BSRAM build
  fails the probe and keeps the old layout.
- **Console.** 115200 8N1, received through a synchronised pin and a 64-byte
  SSRAM FIFO; the terminal is homed and cleared (`ESC[H ESC[2J ESC[3J`) before the
  banner, and the prompt is printed once the baked boot script has compiled.
- **Screen.** A hardware terminal mirror listens to the same `uart_txd` and
  scans an 80 x 24 cell image (8 x 15 cells, 640 x 360 centred in 640 x 480 @
  60) as black-and-white DVI. It parses the ANSI the kernel emits, scrolls with a
  circular row offset and draws a block cursor. Two BSRAM blocks; no CPU cost and
  no PSRAM traffic. `ver` works as usual, and `doc/Forth.md` has the word list.
- **Resources.** The tile build: Logic 8,369 / 8,640 (97 %), CLS 4,239 / 4,320
  (98 %), registers 2,821 / 6,771, **BSRAM 26/26** (five-block tilemap + 8
  tilefont + 6 sprite + 2 cache data + cache tags + line buffers + scene +
  I2S FIFO), 0 setup violations.
- **Archived:** the 24K BSRAM builds (`synth:board`, `synth:flash`,
  `synth:tile:packed`) and their `sim:board`/`sim:flash` regressions are retired;
  see `archive/24k-bsram/README.md`. The tile build is the board.
- **Config-flash FiT graphics build (verified, persistent).** The tile layer is
  named **FiT** (*Frogger inspired tile-based*). `npm run synth:tile`
  builds the tile bitstream and the 24K boot image; the on-board 4 MB config
  flash holds the bitstream at 0, the boot image at 0x080000, up to 64
  4 KB BF slices at 0x0A0000 and the 3.125 MiB IF volume at 0x0E0000. Run
  `cf-unprotect` on the board first if the block protect is armed
  (`--unprotect-flash` does not clear this chip's BP), then
  `npm run flash:tile` writes all four with openFPGALoader. See
  [`doc/User-Flash.md`](doc/User-Flash.md) and `ADVARCH.md`.

Build and flash (vendor toolchain for the bitstream):

```sh
npm run synth:tile    # Gowin: image + bitstream (deep16_board_tile_flash.fs)
npm run flash:tile    # write the bitstream, 1 MB boot image and slices
```

The tile/device image is built from the canonical `asm/forth_nano.asm` with
`D16NANO=1 D16D=1 D16SEG=1`. Plain `npm run image` preserves the retired
D16MINI image layout and builds the archived standalone kernel at
`archive/forth.asm`.

Without a board, `npm test` runs the segmented map and the SD driver in the JS
core (`tests/segmented.test.js`): the scattered image, the data and return
stacks, and the SD driver against a byte-level card model. `BOOT_DIAG=1 npm run image` adds a one-line
bring-up diagnostic (probe result and the script's first bytes).

The earlier BRAM-only machine is preserved at tag **`v0.13.5mhz`**: 24 BSRAM
blocks, the kernel baked into the bitstream, no loader and no PSRAM.

**Versions.** DeepForth, the BIOS and the FPGA are versioned separately from the
next bump; the planned `ver` word prints all three (`DeepForth x.y  BIOS x.y
 FPGA x.y`). See [`VERSIONING.md`](VERSIONING.md) for the rule, the tuple
format and the single-source generator.

## Architecture in one page

- **Registers** `R0`–`R15`, `R15` is the PC. 16-bit words.
- **Memory** 20-bit address space, 1M words. Segmented via `CS`/`DS`/`SS`/`ES`,
  effective address `phys = (segment << 4) + offset`.
- **Shadow registers** `R0`, `R1`, `R2`, `R3`, `R13`, `R14`, plus `PSW`/`PC` and
  the four segment registers, swapped in while `PSW` bit 5 is set (handler
  context) and restored on return. `R4`–`R12` are **not** shadowed — they
  belong to both contexts. All three cores implement the same banking.
- **Instructions** are 16 bits, with variable-length opcode prefixes: `0`
  is `LDI`, `10` is LD/ST, `110` is the ALU and shift group, `111` prefixes the
  control-flow, system and extended instructions.
- **I/O** 80×25 text screen memory-mapped at `0xF1000`, keyboard on
  `0xF0060`/`0xF0062`.
- **Startup** a 16-word ROM at `0xFFFF0` zeroes `DS`/`SS`, builds `0x0100` in
  `R1`, and jumps there, so programs conventionally start at `0x0100`.

Full reference: [`doc/Deep16-Arch.md`](doc/Deep16-Arch.md).
Programming guide: [`doc/Deep16-Prog-Man.md`](doc/Deep16-Prog-Man.md).

> **Output rule (hardware portability).** Every character the kernel prints goes
> through the BIOS `putch` (function 2), and every kernel routine that prints
> reaches it through the `put_char` / `emit` path. `putch` is the single place
> output reaches the outside world — it drives the memory-mapped screen today
> and a UART on hardware, and that swap must not need a change anywhere else.
> So do **not** write the screen buffer (`ES:SCR`) from output code. The
> exceptions are the screen-specific words (`scr@`, `scr!`, `cls`) and
> full-screen graphics programs like `hanoi` or `snake`, which address the
> framebuffer on purpose and simply have no UART equivalent.

## Layout

```
index.html            the IDE
js/                   assembler, disassembler, simulator, UI
wasm/deep16-wasm/     Rust core (mirrors js/deep16_simulator.js)
wasm/pkg/             built WASM, committed on purpose - the IDE loads it
rtl/                  SystemVerilog core: core, regfile, cache, pkg glue
rtl/deep16_cache.sv   4KB unified cache (spec 7.4)
rtl/pkg/              Verilator+Emscripten output, committed like wasm/pkg
rtl/sim/              C harness driving the model from tests and the IDE
asm/                  example programs, incl. a Forth kernel
doc/                  current documentation
book/                 the book sources, EPUB/Kindle builds
old/                  earlier documents and prototypes, kept for reference
scripts/              bench, decode sweep, trace diff
tests/                the test suite
```

Further reading: [`doc/Deep16-RTL.md`](doc/Deep16-RTL.md) documents the RTL
core's microarchitecture, debug bus and verification tooling;
[`doc/FiT-Graphics-howto.md`](doc/FiT-Graphics-howto.md) explains the tile,
text and sprite graphics of the D16nano build; [`doc/D16ProgMan.md`](doc/D16ProgMan.md)
is the BIOS and BDOS call reference; [`doc/Bootshell.md`](doc/Bootshell.md)
documents the boot process, loading variants and shell commands;
[`doc/filesys-contents.md`](doc/filesys-contents.md) lists the `BF:` and `IF:`
contents after a fresh flash; and
[`doc/Forth.md`](doc/Forth.md) is the DeepForth manual. The plan that
built it, [`VERILOG.md`](archive/VERILOG.md), and the Forth block-store design,
[`FLASHPLAN.md`](archive/FLASHPLAN.md), are archived; the current plan inventory
is in [`STATUS.md`](STATUS.md#pläne-und-revisionsdokumente-im-repo-root).

## State of the project

`archive/deep16_project_summary.md` is the author's original status document and
claims "PRODUCTION READY". That is aspirational marketing text, not a status
report.

What works today: all three cores agree, the assembler and disassembler round
trip, all shipped examples assemble and run, and the canonical Forth kernel in
`asm/forth_nano.asm` is a working REPL — including interactive keyboard input,
on all three cores. (`asm/forth.asm` is a compatibility symlink to it.) The
RTL core is verified across the entire instruction space:
the decode sweep reports 0 divergences over 524288 executions from four seeds,
and random programs agree step for step.

Known gaps, all verified rather than assumed:

- **The FPU does not exist.** `doc/Deep16-FPU.md` specifies 732 lines of it;
  no core contains a line of floating-point code.
- **ILL trap: DIV/DIV32 only, D16nano only.** The reduced core3 traps
  DIV/DIV32 (the full D16 keeps the hardware divider); the D16nano kernel
  installs a vector-0 handler in `asm/forth_nano.asm` that emulates them with
  the software divide. The general undefined-opcode/FPU trap and the full-D16
  trap are still missing (`doc/Deep16-Arch.md` §3.2/§4.7).
- **Hardware-interrupt handling exists only in the JS core.** The JS core has
  `handleHardwareInterrupt()`; `lib.rs` and the RTL core have neither, so
  generated interrupts behave differently. Everything a program triggers
  itself — SWI, the keyboard, the Forth kernel — works everywhere.
- **The core counters are desktop-only.** The IDE shows CPI, stalls, flushes and
  the cache hit rate next to the run indicator, with a short form for narrow
  screens. The short form is not yet visible on phones — see
  `archive/VERILOG.md`, "Risiken / offene Punkte".
- **Documentation versions** v2.0 through v5.2 once coexisted. `doc/` is now the
  single current version; `old/` holds the rest.

Known ISA quirks that are not bugs: `LDI` always targets `R0` regardless of
what you write, and `MUL32`/`DIV32` require an *even* destination register
because the 32-bit value lives in the pair `R[d]:R[d+1]`. Writing `MUL32 R14, x`
therefore overwrites the PC.

Two things the assembler enforces from `doc/Deep16-Arch.md` §3.7 that older
examples do not: `AND` has no immediate form (slot `110 00111` belongs to
`CLRB`, so `AND R1, 3` is rejected - load a mask and use `AND Rd, Rs`), and
the immediates of `OR`/`XOR`/`TBC`/`TBS`/`CLRB` are bit *indexes* 0-15, not
values: `OR R1, 3` sets bit 3, not bits 0 and 1.