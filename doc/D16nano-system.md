# Deep16 on the Tang Nano 9K (D16nano) — system guide

Status: describes the implementation in the working tree at 2026-12-17
(BIOS/BDOS chapters split, native resident shell). The behavioural reference remains
[`Deep16-Arch.md`](Deep16-Arch.md); this document explains how that
architecture is actually built on the board, where the implementation differs
from the specification, and how the keyboard, audio and FiT graphics
subsystems fit around the CPU.

The board is the **Sipeed Tang Nano 9K** (Gowin GW1NR-9). “D16nano” is the
board profile; “D16MINI” survives as the memory/board define used by the same
build. The current bitstream is the **config-flash tile build**, selected by
`fpga/gowin/d16tile_flash.sv`:

```systemverilog
`define GOWIN
`define D16MINI
`define PSRAM
`define DVI
`define DVI_TILE
`define USER_FLASH
`define D16NANO
`define D16_PERIPH
`define D16SEG
```

Two names recur:

* **D16nano** — the reduced `deep16_core3` CPU, 6.75 MHz, the PS/2 keyboard,
  I2S audio, timer, SPI, SIC and the FiT tile engine.
* **D16MINI** — the memory profile: the 28K boot window, the PSRAM
  dictionary and the DVI output. It is not a separate current board.

The older flat D16MINI text build and the 24K BSRAM builds are archived. The
tile build is the only board build that produces a persistent image.

---

## 1. System at a glance

```
                    ┌──────────────────────────────────────────────┐
  27 MHz oscillator │  clk_cpu = 27/4 = 6.75 MHz                   │
        ───────────►│  deep16_core3  (IF / ID / EX-commit)         │
                    │  16-bit words, 20-bit physical addresses     │
                    └───────────────┬──────────────────────────────┘
                                    │ fetch + data port (one shared read port)
                    ┌───────────────▼──────────────────────────────┐
                    │  deep16_psram_mem                            │
                    │  4 KB direct-mapped cache (1,024 × 2 words)  │
                    │  write-through, 2-word burst fill            │
                    └───────┬───────────────────────┬──────────────┘
                            │                       │
              ┌─────────────▼────────┐   ┌──────────▼──────────────┐
              │  PSRAM (HyperRAM)    │   │  Config flash (4 MB)     │
              │  51 MHz controller   │   │  bitstream 0             │
              │  serial word bridge  │   │  boot image 0x080000     │
              └──────────────────────┘   │  BF slices 0x0A0000      │
                                         │  IF FAT12  0x0E0000      │
                                         └──────────────────────────┘
                            │
        ┌───────────────────┼───────────────────┬───────────────────┐
        │                   │                   │                   │
  ┌─────▼─────┐      ┌──────▼──────┐     ┌──────▼──────┐     ┌──────▼──────┐
  │ FiT DVI   │      │ I2S + MAX   │     │ PS/2        │     │ UART / SPI  │
  │ 640×360   │      │ 98357A      │     │ keyboard    │     │ SD / flash  │
  │ 720p60    │      │ 21.09 kHz   │     │ Set-2       │     │ 115200 8N1  │
  └───────────┘      └─────────────┘     └─────────────┘     └─────────────┘
                            │
                    ┌───────▼────────┐
                    │ SIC 0xF00B0    │  raster > audio > timer > keyboard
                    │ one level IRQ  │
                    └────────────────┘
```

Everything is word-addressed: one cell is 16 bits, not one byte. A “64 K
segment” is 64 Ki **words** (128 KiB of storage).

### 1.1 Clocks

| Clock | Frequency | Source / use |
|---|---:|---|
| Oscillator | 27 MHz | board pin 52 |
| `clk_cpu` | **6.75 MHz** | 27 MHz / 4 (`D16NANO`); the older 5-stage D16MINI text board used 13.5 MHz |
| `psram_clk` | 51 MHz | `psram_pll`, open-source HyperRAM controller |
| `dvi_pclk` | 74.25 MHz | 1280×720p60, 1650×750 total |
| `dvi_clk5` | 371.25 MHz | 5× serializer clock |
| `dvi_render_clk` | 24.75 MHz | 640×360 render side (5× serial / 15 = 24.75) |
| UART | 115200 8N1 | on-board USB bridge |
| I2S BCLK | 675 kHz | `clk_cpu / 10` |
| I2S LRCLK | 21.09375 kHz | BCLK / 32, 16-bit slots |

### 1.2 Where the code lives

| Area | File |
|---|---|
| CPU, 3-stage | `rtl/deep16_core3.sv` |
| CPU, 5-stage reference | `rtl/deep16_core.sv` |
| ALU / register file | `rtl/deep16_alu.sv`, `rtl/deep16_regfile.sv` |
| Top-level memory and MMIO decode | `rtl/deep16_top.sv` |
| PSRAM cache, loader, sequencer | `rtl/psram/deep16_psram_mem.sv` |
| PSRAM word bridge | `rtl/psram/psram_word_bridge.sv` |
| Spec 4 KB cache (built, **not wired**) | `rtl/deep16_cache.sv` |
| Board wrapper, clocks, PS/2/DVI/I2S wiring | `rtl/deep16_board.sv` |
| PS/2 receiver | `rtl/ps2_rx.sv` |
| I2S transmitter | `rtl/deep16_i2s.sv` |
| FiT tile engine | `rtl/dvi/dvi_tile.sv` |
| Flash loader | `rtl/flash/flash_boot.sv` |
| Kernel / BIOS / ILL / BDOS | `asm/forth_nano.asm`, `asm/bios.asm`, `asm/ill_block.asm`, `asm/bdos_block.asm` |
| Native resident shell | `asm/shell.asm` (`shbin`, BF slices 47–51) |
| Soft float | `asm/softfloat.asm` |
| Forth float surface | `asm/forth_float.asm` |
| PS/2 layouts | `scripts/make_ps2map.mjs` |
| FiT art / font / sprites | `scripts/make_tile_font.mjs`, `make_art.mjs`, `make_bird_sprite.mjs` |

---

## 2. Board, pinout and resources

### 2.1 Pin map used by the current build

| Function | FPGA pin | Header / note |
|---|---:|---|
| 27 MHz clock | 52 | oscillator |
| Reset S1 | — | active low |
| Button S2 | — | readable as `0xF0066` bit 2 |
| PS/2 CLK | 76 | J6 pin 11, 3.3 V side |
| PS/2 DATA | 77 | J6 pin 10, 3.3 V side |
| I2S BCLK | 25 | J5 pin 5, to MAX98357A BCLK |
| I2S LRCLK | 26 | J5 pin 6, to LRC |
| I2S DIN | 27 | J5 pin 7, to DIN |
| HDMI blue | 71 / 70 | p / n |
| HDMI green | 73 / 72 | p / n |
| HDMI red | 75 / 74 | p / n |
| HDMI clock | 69 / 68 | p / n |
| SD SCK / MOSI / CS / MISO | 36 / 37 / 38 / 39 | 3.3 V |
| External SPI flash CS1 | 25 | shares SCK/MOSI/MISO; not the config flash |
| Config flash MSPI | 59 / 61 / 62 / 60 | SCK / MOSI / MISO / CS, GPIO after DONE |

The PS/2 and I2S pins are 3.3 V. The PS/2 keyboard is 5 V and **must** go
through a bidirectional level shifter (BSS138, TXS0108E or equivalent); the
GW1NR-9 is not 5 V tolerant (3.75 V absolute maximum). Connect the keyboard
before power-up: PS/2 is not hot-plug, and some keyboards draw up to ~275 mA
from 5 V.

### 2.2 Resource snapshot

The last checked-in synthesis of the tile build (from
[`FiT-Graphics-howto.md`](FiT-Graphics-howto.md) §5.6) is:

| Resource | Used | Available | Free |
|---|---:|---:|---:|
| CLS | 4,239 | 4,320 | 81 |
| Logic | 8,369 | 8,640 | 271 |
| Registers | 2,821 | 6,771 | 3,950 |
| BSRAM | 26 | 26 | 0 |
| SSRAM | 178 | — | — |

The fit is tight: **BSRAM is full** and CLS has only ~2 % headroom. Any new
feature needs an area trade. Re-run `npm run synth:tile` before treating these
numbers as current. (CLS = Gowin configurable logic slices; BSRAM = the
GW1NR-9’s 26 block-RAM slices.)

---

## 3. Memory and address model

### 3.1 Address calculation

The architectural rule is the one in the manual (§2.2, §8.1), not the
`<< 16` typo that appears in §8.1 of the manual:

```
physical = (segment << 4) + offset          ; 20-bit result
```

`segment` and `offset` are 16-bit values. The 4-bit shift means the 64 Ki-word
windows overlap heavily; this is intentional. `CS` is used for instruction
fetch, `DS` for ordinary data, `SS`/`ES` when the instruction or the PSW selects
them. `LD`/`ST` use `DS` by default; `LDS`/`STS` name a segment explicitly.

| Item | Value |
|---|---|
| Cell | 16-bit word |
| Physical space | 20 bits, `0x00000`–`0xFFFFF` |
| CPU-visible memory | 1,048,576 words = 2 MiB |
| Reset | `CS=0xFFFF`, `PC=0` → physical `0xFFFF0` |
| Unbacked read | `0xFFFF` (the halt word) |
| Unbacked write | dropped |
| MMIO | `0xF0000`–`0xFFFFF` (the `0xFxxxx` page) |

The boot ROM is a 16-word LUT at `0xFFFF0`–`0xFFFFF`. It zeroes `DS`/`SS`,
loads `0x0100` into `R1`, writes the entry at physical 0..2, and jumps to
`0000:0100`.

### 3.2 Current D16nano map

The board image is loaded into PSRAM; the `D16SEG` kernel scatters it into the
segments below. Addresses are segment-relative unless marked physical.

| Segment | Physical | Contents |
|---|---|---|
| `CS=0x0000` | `0x00000` | vectors, zero page, Forth kernel `0x0100`–`0x2D49`, ILL/IRQ handlers, `divtest` |
| `DS=0x1000` | `0x10000` | kernel data/boot script `0x3000`–`0x3FA3`; dictionary from `0x3FA3`; return stack `0x2000`–`0x2FF0` |
| `SS=0x2000` | `0x20000` | Forth data stack, top offset `0xF000` |
| `CS=0x3000` | `0x30000` | dense BIOS chapter `0x0000`–`0x0D12`; dense system chapter `SYS_BASE=0x1000`–`0x1D94` (ILL handler `0x1060`, soft-float) |
| `CS=0x4000` | `0x40000` | BDOS entry, jump table and all 42 handlers (the full chapter is copied from BF `bdos`) |
| `CS=0x9000` | `0x90000` | native resident shell (`shbin`); `DS=SS=0x9000` while it runs |
| `CS=0xE000` | `0xE0000` | sound window (μ-law table and sample payload) |
| `ES=0xF000` | `0xF0000` | MMIO: tile engine, UART, keyboard, timer, SPI, I2S, SIC, boot ROM |

The optional LILA profile additionally uses segment `0xB000` (physical
`0xB0000`–`0xBFFFF`) as a 65,536-cell heap. The default D16D showcase/Kernel
image does not.

Important DS offsets on the board:

| Offset | Contents |
|---|---|
| `0x0000`–`0x1FFF` | free (SD sector buffers live in the dictionary) |
| `0x2000`–`0x2FF0` | return stack, growing down; ~4,080 frames |
| `0x3000`–`0x3FA3` | kernel data and the baked boot script |
| `0x3FA3`–`0xEF7F` | dictionary, growing up |
| `0xF000`–`0xF085` | keyboard/string block |
| `0xFB70`–`0xFFB7` | relocated headers |
| `0xFFC1` | active PS/2 layout index on the board |

The return stack is deliberately **not** its own segment: `docol`, `exit`,
`>r`, `r>`, `r@`, `catch`/`throw` and the compile-time branches all reach it
with `LD`/`ST` through `DS`. It must stay below the dictionary.

### 3.3 PSRAM, BSRAM and config flash

| Item | Value |
|---|---|
| PSRAM device | 64 Mbit HyperRAM package, die 0 used |
| PSRAM die | 4 MB = 2 M words |
| CPU-visible PSRAM window | `0x00000`–`0xFFFFF` (1 M words) |
| Boot image | 28,672 words (`0x0000`–`0x6FFF`), 14,400 32-bit flash words (76 KiB written) |
| Runtime dictionary | `DS=0x1000`, offsets `0x3FA3`–`0xEF7F` (physical `0x13FA3`–`0x1EF7F`), grows up |
| Boot ROM | `0x0FFFF0`–`0x0FFFFF` |
| Config flash | 4 MB (P25Q32H): bitstream at 0, boot image at `0x080000`, BF slices at `0x0A0000` (64 × 4 KiB), IF FAT12 at `0x0E0000`–`0x3FFFFF` |
| Boot image header | magic `'D16F'`, format 2, 14,400 32-bit words, CRC-16/CCITT-FALSE, 18 chapter-table entries |
| Boot image source | config flash (the `USER_FLASH` build has no BSRAM boot image) |

The loader (`rtl/flash/flash_boot.sv`) reads the image over the shared SPI
master at `0x080000`, copies it to PSRAM, computes the payload CRC and compares
it with the header, walks the format-2 chapter table (DS mirror, BIOS/system at
`CS=0x3000`, BDOS read-slice core at `CS=0x4000`, relocated headers and high-DS
cells), checks the entry word, then releases the core. A bad header, CRC or
entry word sets `boot_err` and holds the CPU in reset (steady heartbeat LED).
The on-die FLASH608K is no longer read by the tile build; it is only the
installer fallback.

In the `USER_FLASH` build there is **no BSRAM boot image**: the config flash is
the only image source. (The older non-`USER_FLASH` packed path used 16 BSRAM
blocks as a loader source and then copied them into PSRAM.) Stores go to PSRAM
through the cache; BSRAM holds the cache, the tile/sprite/palette banks, the FiT
line buffers and the I2S FIFO.

The flat `0x6000`–`0x6FFF` words are staging for the PS/2 decoder, the layout
tables and the soft-float copy; the runtime dictionary lives at `DS=0x1000`
offset `0x3FA3`, which is physical `0x13FA3`. They do not collide. The loader’s
28,672-word window and the DS dictionary are different physical regions.

### 3.4 MMIO map

| Address | Block |
|---|---|
| `0xF0020`–`0xF002F` | 32-bit millisecond timer, compare, status |
| `0xF0040`–`0xF004F` | UART: status, data, divisor, control |
| `0xF0060` / `0xF0062` | keyboard FIFO status / data |
| `0xF0064` | echo cell (ordinary RAM on the 1 MiB screen build; unbacked on the board, reads `0xFFFF`) |
| `0xF0066` | display status: b0 vblank, b1 frame toggle, b2 S2, b3 UART RX ready, b4 raster toggle |
| `0xF0068` | low 16 bits of the CPU cycle counter |
| `0xF006A` | high 16 bits (RTL harness only; the board keeps the low half) |
| `0xF0080`–`0xF008F` | SPI master: SD / external flash |
| `0xF00A0`–`0xF00AF` | I2S: data, control, status |
| `0xF00B0`–`0xF00BF` | SIC: pending, enable, status, scratch, raster |
| `0xF1000`–`0xF1853` | FiT tilemap, 82×26 cells |
| `0xF2000`–`0xF200E` | FiT controls 0–7 |
| `0xF3000`–`0xF3FFF` | tile bank window (128 tiles, paged) |
| `0xF4000`–`0xF57FF` | sprite pattern bank, 24 groups |
| `0xF6000`–`0xF607F` | OAM, 64 descriptors |
| `0xF6080`–`0xF627F` | palettes, 8 sets × 4 banks × 16 entries |

A store to a tile window is forwarded to the tile engine **and** written to the
PSRAM mirror at the same address, so software can read back what it wrote.
Stores to unbacked `0xFxxxx` addresses are dropped; reads return `0xFFFF`
unless the block is decoded.

---

## 4. CPU implementation

### 4.1 Architectural state (recap)

The full register and instruction reference is in
[`Deep16-Arch.md`](Deep16-Arch.md). The points that shape the implementation
are:

* `R0`–`R15`, 16 bits. `R12` = FP, `R13` = SP, `R14` = LR, `R15` = PC.
* `LDI` **always writes R0** and sign-extends its 15-bit field. The reachable
  set is `0x0000`–`0x3FFF` and `0xC000`–`0xFFFF`; the quarters `0x4000`–
  `0x7FFF` and `0x8000`–`0xBFFF` need `LDI` plus an `OR`/`LWI` recipe.
* Only the ALU and shift groups set NZVC. Loads, stores, branches, `SOP`
  moves, `SMV`, `SWI` and `RETI` leave the flags alone. A load cannot be
  followed directly by a conditional branch on the loaded value; use `CMP` or
  `TBC` first.
* Every conditional branch and `JMP`/`JML` has a **delay slot**. The next
  instruction executes whether or not the branch is taken.
* `JML Rx` encodes a far transfer in `Rx:Rx+1`, so `Rx` must be **even**.
* Only `R0`–`R3`, `R13` and `R14` are banked. `R4`–`R12` are shared between
  normal and shadow contexts.
* `SMV` reads the **inactive** bank. `SMV Rx, APC` is the exception: it reads
  the active architectural PC. The write form `SMV ARy, Rx` writes the
  inactive bank's `Ry`; this is how an ILL handler returns results to the
  interrupted `R0`–`R3`.
* `PSW` bits: N/Z/V/C = 0–3, I = 4, S = 5, SR = 6–9, DS = 10, ER = 11–14,
  DE = 15. `S=1` selects the shadow context.

#### Instruction formats at a glance

The manual’s tables are the encoding reference; this is only the shape a
decoder sees. The prefix is variable-length, which is why the extended
instructions start with runs of ones.

| Prefix | Group | Examples | Notes |
|---|---|---|---|
| `0` | `LDI` | `LDI 0x1234` | always `R0`; 15-bit sign-extended field |
| `10` | `LD`/`ST` | `LD R1, R2, 4` | 5-bit signed offset |
| `110` | ALU | `ADD`, `SUB`, `CMP`, `AND`, `OR`, `XOR`, shifts, `MUL` | NZVC |
| `1110` | conditional jump | `JZ`, `JNZ`, `JC`, `JNC`, `JN`, `JNN`, `JO`, `JNO` | delay slot |
| `11110` | `LDS`/`STS` | `LDS R1, DS, R2` | explicit segment |
| `111110` | `MOV` | `MOV R1, R2`, `LINK`, `JMP Rx` | `imm2` function select |
| `1111110` | `LSI` | `LSI R1, -3` | 5-bit immediate |
| `11111110` | `SMV` | `SMV R1, APC` | inactive bank; `APC` exception |
| `111111110` | `MVS` | `MVS R1, CS` | read/write segment register |
| `1111111110` | `SOP` | `INV`, `NEG`, `SPSW`, `LPSW` | single operand |
| `11111111110` | `SET`/`CLR` | `SET 4`, `CLR 5` | PSW bit index |
| `111111111110` | `JML` | `JML R2` | even register pair |
| `1111111111110` | `SYS` | `NOP`, `FSH`, `SWI`, `RETI`, `SETI`, `CLRI`, `SAPF`, `NIO` | system |
| `11111111111110` | `FPU_CORE` | `FADD`, `FMUL`, `FDIV`, `FSQRT` | trap |
| `111111111111110` | `FPU_EXT` | `FEXP`, `FLOG` | trap |
| `1111111111111110` | `FCMP` | `FCMP` | trap |
| `1111111111111111` | `HLT` | `HLT` | stops the fetch |

### 4.2 Two RTL cores, one ISA

| Core | Used by | Pipeline | Divider | Cache |
|---|---|---|---|---|
| `deep16_core.sv` | simulator, standard D16, D16MINI text | 5-stage IF/ID/EX/MEM/WB | hardware iterative | none in the core |
| `deep16_core3.sv` | **the Tang Nano 9K / D16nano board** | IF / ID / EX-commit, one instruction in flight | **none**; DIV/DIV32 trap | external, in `deep16_psram_mem` |

`deep16_top.sv` selects `core3` whenever `D16NANO` is defined. Both cores are
held to the JS/WASM behavioural models by `tests/rtl.test.js`, the 65,536-word
decode sweep and `tests/fuzz.test.js`. The board's choice is about **area**,
not a different instruction set: the reduced core removes the speculative
front end, the EX/MEM/WB forwarding network and the load-use interlock.

### 4.3 The 3-stage pipeline

`deep16_core3` is a three-stage in-order machine with **one instruction in
flight**:

```
F_FETCH  →  F_ID  →  F_EXEC  →  commit
             │         │
             │         ├─ F_LOAD   (wait for the data word)
             │         └─ F_STORE  (wait for the store acknowledge)
             │
             └─ interrupt boundary: a synthetic SWI replaces the decoded word
```

The stages are sequential rather than overlapped, which is why the core is
small:

* **IF** presents `{active CS, active PC}` to the fetch port and waits for the
  registered read to match. A halt word (`0xFFFF` or an address outside the
  1 M-word space) stops the fetch and leaves the PC parked.
* **ID** decodes the instruction, computes the register read addresses, and
  captures all three operands from the register file — from the bank selected
  by `PSW.S`. Operand capture happens here, so EX does not read the register
  file.
* **EX** computes the complete next architectural state: ALU result, flags,
  PC, segment registers, delay-slot state, register writes, stores and the
  memory address. The state bundle is committed at the end of the cycle.
* A load issues its read in EX and commits one cycle later, or after the PSRAM
  transaction finishes. A store waits for `mem_store_ack`.

There is no forwarding network and no load-use interlock because there is no
younger instruction to forward from. The cost is throughput: every instruction
that touches memory pays the serialized memory latency, and the single read
port means a load also costs the fetch a cycle.

#### Fetch and memory interaction

The fetch port and the data port share **one** physical read port. When a load
takes it, the top asserts `if_preempted`; the core treats that cycle as a fetch
miss, holds the address and re-issues. The PSRAM path adds `mem_stall` while a
transaction is in flight, which freezes IF/ID/EX and lets the memory
sequencer drain.

This is the dominant performance effect on the board: a cache hit is a few CPU
cycles, a miss is a two-word PSRAM burst, and a cold straight-line fetch is a
PSRAM round trip. The measured CPI for the tile scroll workload is **4.28**
(core3), against 2.85 for the 5-stage core, in a harness with combinational
memory. At 6.75 MHz that would be roughly **1.58 M retired instructions/s** if
memory never stalled; on the board the PSRAM path can only make it slower.

#### Branches and delay slots

The architectural delay slot is preserved exactly. A branch arms
`delay_active`; the next instruction executes; the transfer is applied after
that slot, using the values the slot produced. A branch inside the slot
overrides the outer transfer; a not-taken branch in the slot drops it. This is
the behaviour the JS/WASM cores and the 5-stage core implement, and the
`tests/rtl.test.js` edge cases pin it.

The 3-stage core does **not** speculatively fetch the target, so it pays no
“branch penalty” in the classic sense; it simply fetches the slot and then the
target. The slot is still architecturally mandatory, so a compiler or
hand-written code must fill it (usually with `NOP`).

#### Interrupts and SWI

The SIC presents one level IRQ. At an instruction boundary in **ID**, the core
takes it if `PSW.I=1`, `PSW.S=0` and the instruction is not a delay slot. It
replaces the decoded word with a synthetic `SWI` (`0xFFF2`) and enters through
vector **1** instead of vector 2.

Entry is the normal shadow-context entry:

```
sPSW  ← PSW                  ; parked return PSW
PSW   ← 0x0020               ; S=1, I=0
sCS/sDS/sSS/sES ← 0
PC'   ← Mem[1]               ; IRQ vector word, read through the data port
```

The interrupted instruction's PC stays in the normal PC, so `RETI` re-runs the
instruction the IRQ interrupted. The vector word is fetched through the data
port exactly like a load into `R15`; the WB write patches the shadow PC.

`SWI` uses vector 2 and the same context switch, but does **not** check
`PSW.I`. That is why an `SWI` inside a handler is a double fault, and why the
IRQ handler runs with `I=0` and cannot nest on itself.

### 4.4 ILL traps

`ILL` replaces NMI at vector **0**. The trap is raised for three groups:

1. **DIV/DIV32 on the nano core** — the reduced core has no iterative divider.
2. **Undefined/reserved opcodes** — `NIO` (`0xFFF7`) and the reserved
   `0xFFF8`–`0xFFFE` range.
3. **FPU instructions** — `0xFFF8`–`0xFFFE`, dispatched by the handler to the
   soft-float library.

#### Entry sequence

The trap is taken in EX. It has the same shape as an `SWI`, but the vector is
0 and the interrupted PC is parked in the **shadow LR**:

```
sPSW  ← PSW
PSW   ← 0x0020               ; S=1, I=0, flags clear
sCS/sDS/sSS/sES ← 0
R14'  ← PC of the instruction after the trapped one
PC'   ← Mem[0]               ; ILL vector
```

The trap also clears `branch_taken` and `delay_active`, cancels the ALU
register write, and suppresses the flag update. The caller's `R0`–`R3` are left
in the normal bank; the handler reaches them with `SMV`.

The handler reads the trapped opcode at `[LR-1]`:

```asm
MOV  R3, LR          ; interrupted PC = word after the trapped instruction
SMV  R1, ACS         ; caller's CS
MVS  DS, R1
LD   R2, R3, -1      ; the trapped word
```

On the board the vector points at a small trampoline at flat `0x4D24`; the
trampoline far-jumps to the real handler in the system chapter at
`CS=0x3000:0x0600`. That keeps the division routines and the soft-float
library reachable in the same segment.

#### DIV/DIV32 trap

`div_needs_hw` in `deep16_core3.sv` traps only the cases the full core would
have sent to the iterative divider:

| Case | Behaviour |
|---|---|
| `DIV Rd, Rs`, `Rs != 0` | **traps**; handler emulates and writes `Rd` |
| `DIV Rd, Rs`, `Rs == 0` | no trap; ALU returns `0xFFFF`, `N=1`, `Z=0` |
| `DIV32 Rd, Rs`, `Rd` even, `Rs != 0` | **traps**; handler writes `Rd`/`Rd+1` |
| `DIV32 Rd, Rs`, `Rs == 0` | no trap; ALU fixed result |
| `DIV32 Rd, Rs`, `Rd` odd | no trap; ALU does not write, `N=1`, `C=1` |

The software divide is a restoring shift-and-subtract loop: 16 iterations for
`DIV`, 32 for `DIV32`, with signed magnitudes and a re-applied sign. The handler
saves the caller's `R4`–`R12`, gets the operands through the SMV dispatch
stubs, calls the BIOS division copy, writes the quotient/remainder back
through `SMV ARy`, restores the caller's registers, and returns with `RETI`.

The quotient's NZVC is delivered with `SAPF` before `RETI`:
`N = Q[15]`, `Z = (Q == 0)`, `V=C=0`. `R13`/`R14` destinations cannot be
written from the handler and are documented as unsupported.

#### Undefined-opcode and FPU trap

The `0xFFF8`–`0xFFFE` range is exactly the extended decode's `ext_id == 10`
(the `0xFFFF` halt word is caught before decode). `NIO` (`0xFFF7`) traps too.
If the handler does not recognise the word it restores the caller and returns,
so an unknown reserved word is a no-op, not a crash.

Inside the handler (`PSW.S=1`) any of these traps is a **double fault**. The
core resets its context, stops, sets the sticky halt flag and reports
`o_result=0`; on the board the halt LED shows it. The simulator reports the PC
and offending word instead of silently resetting.

### 4.5 FPU emulation

The FPU is **not hardware**. The ISA reserves seven words, and the ILL handler
emulates them with the integer ALU and the soft-float library. This is the
largest single piece of “CPU behaviour” on the board.

#### Encoding and register window

| Word | Operation | Semantics |
|---|---|---|
| `0xFFF8` | `FADD` | `F0 ← F0 + F1` |
| `0xFFF9` | `FMUL` | `F0 ← F0 × F1` |
| `0xFFFA` | `FDIV` | `F0 ← F0 / F1` |
| `0xFFFB` | `FSQRT` | `F0 ← sqrt(F0)` |
| `0xFFFC` | `FEXP` | `F0 ← exp(F0)` |
| `0xFFFD` | `FLOG` | `F0 ← ln(F0)` |
| `0xFFFE` | `FCMP` | compare `F0` and `F1`, deliver NZVC |
| `0xFFFF` | `HLT` | halt; never traps |

The window is fixed by the specification:

* `F0 = R2:R3` (high:low) — the accumulator. It is banked, so the caller's
  `F0` lives in the normal bank and the handler reaches it only through `SMV`.
* `F1 = R4:R5` — the operand. It is **shared**, not banked, so the handler must
  save and restore `R4`/`R5`.
* There are no `FSUB`, `FNEG`, `FABS` or conversion opcodes. `FSUB` is `FADD`
  with the sign of `F1` flipped; `FNEG`/`FABS` are bit operations; `i2f`,
  `u2f` and `f2i` are library calls.

#### Trap path

`ill_handler` checks `0xFFF8..0xFFFE` before the normal extended decode and
jumps to `ill_fpu`. The dispatch reads:

```asm
SMV R6, AR2        ; A high (caller F0 high)
SMV R7, AR3        ; A low
MOV R8, R4         ; B high (F1 shared)
MOV R9, R5         ; B low
```

It switches on the low bits of the opcode, calls `fadd32`/`fmul32`/`fdiv32`/
`fsqrt32`/`fcmp32`/`fexp32`/`flog32`, and writes the result back with
`SMV AR2, R6` / `SMV AR3, R7`. `FCMP` leaves `F0` alone and returns a flag
nibble in `R10`; the handler executes `SAPF` to copy that nibble into the
parked `sPSW`, so `RETI` restores the caller with the comparison flags.

The library is position-independent: all internal calls and tail jumps are
PC-relative. The flat image carries it at `0x5800`; the D16D loader copies the
same words to the BIOS segment at `CS=0x3000` offset `0x0E00` (and `fexp32`/
`flog32` to `0x1600`). No per-label fixup is needed.

#### Numeric policy

The implementation chooses a simple, deterministic IEEE-754 subset:

| Question | Choice |
|---|---|
| Format | IEEE-754 binary32 |
| Denormals | flush to signed zero on input and output |
| NaN | one canonical quiet NaN, `0x7FC00000` |
| Rounding | nearest, ties to even (`f_round` with guard/sticky) |
| Infinity | generated and consumed |
| Overflow/underflow exceptions | not signalled; saturate to ±inf / ±0 |

`f_unpack` / `f_pack` are the layer-1 helpers. `i2f` is exact for all 16-bit
inputs; `u2f` is used by the literal builder; `f2i` truncates and saturates.
`fadd32`/`fsub32` align the smaller operand and keep guard/sticky bits, with a
separate exact path for exponent differences below 24 and a half-ulp compare
for larger gaps. `fmul32` uses `MUL32` on 24×24 significands. `fdiv32` is a
24-step restoring fractional division; it does **not** use `DIV`/`DIV32`, so it
works on the nano core. `fsqrt32` is a digit-by-digit square root with a
remainder comparison.

`fexp32`/`flog32` are the large routines: Cody–Waite range reduction plus a
degree-7 Horner polynomial for `exp`, and an `atanh` series for `log`. They keep
the running value and coefficients unpacked and fold each `fmul24` product's
guard/sticky bits into the exact shift/add, so there is one `f_round` per term.
Measured accuracy is within **1 ulp for exp** and **2 ulp for log** on normal
results; dense cases near `log(1)` can reach 3 ulp, which is why the 2-ulp bound
is the tested contract.

#### Cost

Approximate cycles on the 6.75 MHz core3, including trap entry/exit where
applicable:

| Operation | Cycles | Time |
|---|---:|---:|
| Trap entry + exit | 100–150 | 15–22 µs |
| `FCMP` | 80–150 | 12–22 µs |
| `FADD` / `FSUB` | 250–450 | 37–67 µs |
| `FMUL` | 350–700 | 52–104 µs |
| `FDIV` | 700–1,400 | 104–207 µs |
| `FSQRT` | 900–1,800 | 133–267 µs |
| `FEXP` | 6,530–8,780 | 0.25–1.30 ms |
| `FLOG` | 1,670–7,840 | 0.25–1.16 ms |

The transcendental numbers are **measured** with
`scripts/bench_transcendental.mjs`; the arithmetic numbers are estimates from
`FPUEMUPLAN.md`. This is fine for teaching, demos and occasional math, not for
real-time control or audio-rate synthesis.

#### Size and Forth surface

`f_unpack` through `fsqrt_ret` occupies **1,816 words** at `0x5800`–`0x5F18`.
The dispatch and `fexp32`/`flog32` extend to `fpu_lib_end` at `0x6476`. The
Forth words live in the declared `0x417D` block and expose:

```
f+  f-  f*  f/  fsqrt  fnegate  fabs
f<  f=  f0<  s>f  f>s
f@  f!  fdup  fdrop  fswap  fover
f.  fexp  flog
```

Floats are two cells with the high half on top. Float literals are
`[-]digits[.digits][e[+/-]digits]`; interpreted they push two cells, compiled
they emit `LIT low LIT high`. `f.` prints a sign, the integer part and four
fractional digits, with scientific notation for very large or very small
values. Example:

```forth
1.5e0 2.25e0 f* f.      \ 3.3750
```

`R5` (`>IN`) and `R6` (`TIB`) are preserved across traps. `f-` flips the sign of
`F1` and uses `FADD`; `fnegate`/`fabs` flip/clear the sign bit; comparisons use
`FCMP` and capture the PSW with `LPSW` immediately. `s>f`/`f>s` call the library
directly because there is no conversion trap.

#### Limitations

* No `FSUB`/`FNEG`/`FABS`/conversion opcodes; these are software conventions.
* No FPU exception reporting; overflow/underflow flags do not exist.
* Denormals are flushed; NaN payloads are not propagated.
* The spec's CPU configuration register at `0xF0010` is not implemented; the
  address is ordinary unbacked I/O and reads `0xFFFF`.
* FPU traps cannot occur in the handler; a trap inside the handler is a reset.

### 4.6 Cache

There are two different things called “cache” in the tree; only one is on the
board.

#### The board cache: 4 KB in front of PSRAM

`rtl/psram/deep16_psram_mem.sv` contains the cache the CPU actually uses:

| Property | Value |
|---|---|
| Capacity | 4 KB = 2,048 words |
| Organisation | 1,024 lines × 2 words, direct-mapped |
| Tag | 9 bits + valid, stored in 1,024 × 16-bit tag words |
| Line size | **2 words** |
| Write policy | write-through, update-on-hit |
| Fill | one two-word PSRAM burst per miss |
| Flush | `FSH` clears every tag; boot clears them before the copy |
| Storage | 2 BSRAM blocks of data + 1 block of tags |

The two-word line is deliberate. The PSRAM controller returns one 16-bit word
per transaction unless asked for a burst; a longer line would make the first
pass through fresh code slower than the uncached machine, because the fill cost
would be paid up front for words that may never be used. A Forth inner
interpreter, number parser and stacks are tiny hot loops, so two-word lines
capture most of the reuse with a minimal cold-fill penalty.

A miss issues a two-word burst, writes both words into the cache on consecutive
cycles, and returns the requested word. A store updates the line if it is
present, then writes through to PSRAM. There is no dirty state and no
writeback: after a Forth compilation writes new code, the next fetch either
hits an updated line or misses and reads the new word from PSRAM. That is why
`FSH` only has to drop tags, not clean data.

`FSH` is the `SYS` sub-opcode 1 (`0xFFF1`). On the board the core pulses
`cache_flush` when `FSH` retires; the memory sequencer sets `flush_pending` and
clears the 1,024 tags over the next 1,024 CPU cycles. In the behavioural cores
`FSH` is architecturally transparent.

The cache sits in front of the serial word bridge, so a hit avoids the PSRAM
round trip but still costs the CPU-side handshake. `mem_stall` holds IF/ID/EX
while a transaction is outstanding. The tile windows keep a PSRAM mirror, and
MMIO reads are muxed above the PSRAM result, so a cached word never hides a
device register.

#### The spec cache: built but not wired

`rtl/deep16_cache.sv` implements the optional cache described in
`Deep16-Arch.md` §7.4: 256 lines × 8 words, direct-mapped, write-through,
physical tags, 1-cycle hit, 8-word block fill, `0xFxxxx` never cached, `FSH`
flushes all lines. It is linted and kept as the reference implementation, but
it is **not instantiated in the current top level**. The board uses the PSRAM
cache above because the bottleneck is the serial PSRAM transaction, not the
array access.

#### Practical effect

The cache is why the board is usable at 6.75 MHz. Without it, every fetch and
every data access would be a PSRAM round trip; with it, the interpreter’s hot
loop stays resident and cold code pays the fill once per two words. The
measured CPI of 4.28 comes from a combinational-memory harness, so the board’s
PSRAM and cache path can only add stalls; a workload that streams through fresh
memory will be slower.

### 4.7 Measured CPU performance

| Workload | Core | CPI | Notes |
|---|---|---:|---|
| Tile scroll ring, 8 left+up pairs | 5-stage | 2.85 | 680,392 cycles |
| Tile scroll ring, 8 left+up pairs | core3 | **4.28** | 1,023,909 cycles |
| One ring shift, core3 | core3 | ~63,994 cycles | ~9.5 ms at 6.75 MHz |

The core3 figures come from `tests/scroll4.test.js` with a temporary
combinational-memory harness; they exclude PSRAM and tile-FIFO stalls, so
board cost may be higher. Use them for relative planning, not as a hardware
benchmark.

---

## 5. PS/2 keyboard

### 5.1 Receive path

```
PS/2 pins (5 V, level-shifted to 3.3 V)
   │
   ▼
rtl/ps2_rx.sv
   • 2-FF synchronisers on CLK and DATA
   • 11-bit frame: start, 8 data LSB-first, odd parity, stop
   • samples on the falling edge of the synchronised clock
   • 2 ms timeout resynchronises a clock that stops mid-frame
   • Set-2 state: break 0xF0, extended 0xE0, Shift/Ctrl/Alt/Caps
   • a clock edge is accepted only after CLK has been low for two
     consecutive 6.75 MHz samples
   │
   │ one-cycle raw make event
   ▼
kbd FIFO 16 × 16 bits at 0xF0060 / 0xF0062
   │
   ├─ BIOS f4 getch / f5 getstr / f12 kbd-read → ps2_decode → ASCII
   ├─ showcase menu → ps2_decode directly
   └─ games → BIOS f4 through SWI
```

The receiver is receive-only in the keyboard direction; the FPGA never drives
the PS/2 clock or data lines during normal typing. The host-init path described
below is the exception, and it uses the open-drain pads deliberately.

### 5.2 Raw event format

One word per **make** event; modifier, prefix and break frames update receiver
state but do not push an event. Key-up is not part of the software contract.

| Bits | Meaning |
|---|---|
| 15 | 1 = raw event, 0 = legacy ASCII in bits 7:0 |
| 14 | extended (`E0` prefix) |
| 13 | Caps Lock state |
| 12 | Alt / AltGr state |
| 11 | Ctrl state |
| 10 | Shift state |
| 9 | reserved (break, 0 today) |
| 8 | reserved (0) |
| 7:0 | Set-2 make code |

Keeping the modifier snapshot in the event means the software decoder needs no
separate state machine for Shift/Ctrl/Alt/Caps, and a layout change is only a
table change. ASCII hosts (the browser IDE and the WASM core) push bytes with
bit 15 clear; the decoder passes them through.

### 5.3 FIFO and IRQ

The hardware FIFO is 16 entries. The SIC keyboard source is the FIFO-ready
level. `irq_keyboard` drains the FIFO into a 32-cell ring in the kernel data
window (DS `0xF000` on the board); BIOS f12 pops and decodes one character.
The push and pop sides are clocked together, so a key arriving in the same
cycle as a console read updates both the tail and the head.

`key?` reports “FIFO has data”, not “FIFO has a decodable character”. An
unmapped key (F1, for example) can make `key?` true once; the following `key`
consumes it and keeps waiting.

### 5.4 Software decoder and layouts

`ps2_decode` lives in the boot image at word `0x699C`; the layout tables start
in BIOS data at `CS=0x3000:0x00C4`. Another layout is data, not RTL: `scripts/make_ps2map.mjs`
generates two 128-word halves per layout:

| Offset | Contents |
|---|---|
| `+0x000` | `plain[128]`: low byte unshifted, high byte shifted |
| `+0x080` | `alt[128]`: low byte AltGr, high byte AltGr+Shift |

Each layout entry is 256 words. The current build ships **German QWERTZ**
(index 0) and **US QWERTY** (index 1). The active index is DS `0xFFC1` on the
board (the older flat map used `0x57DC`); an erased or stale value is clamped
to 0.

Decode order:

1. `bit15 == 0` → return `event & 0xFF` (legacy ASCII).
2. `code >= 0x80` → return 0.
3. Extended → fixed navigation table: arrows and Home/End produce
   `C-B/C-F/C-P/C-N/C-A/C-E`.
4. Read the active layout.
5. Read `plain[code]`; if Alt/AltGr is down and `alt[code]` is non-zero,
   use that instead.
6. Letters: Shift and Caps cancel; Ctrl maps `a..z` to `0x01..0x1A` and
   Latin-1 letters to 0.
7. Non-letters: Shift selects the shifted byte.
8. Unmapped key → 0; the caller consumes it and tries the next event.

German QWERTZ places y/z at each other’s US positions and carries
`Ä Ö Ü ß ä ö ü` as Latin-1 bytes `0xC4/0xD6/0xDC/0xDF/0xE4/0xF6/0xFC`; the FiT
console maps them through glyph slots 96–102. AltGr supplies
`@ { [ ] } \ | ~` and the other German AltGr characters.

Forth:

```forth
0 layout!      \ German
1 layout!      \ US
```

### 5.5 Host init

Some keyboards need a host init before they scan. The BIOS contains a bit-level
sender:

* `ps2_send` takes a byte in `R1` and sends start + 8 data bits LSB first +
  odd parity + stop, clocked by the keyboard. It returns 1 if the keyboard
  clocked the frame and 0 if the start bit never produced a clock.
* `ps2_init` retries `0xFF` (reset) while the sender sees no keyboard clock
  (four attempts, ~0.3 s apart), waits for ACK/BAT, then sends `0xF4` (enable
  scanning) four times.
* BIOS function 7 exposes the sender; function 8 re-runs the init; function 24
  performs one bounded pump step and returns the setup state.
* The reset path calls `ps2_wait_boot` (BIOS f24) until the setup is idle
  before the banner. The waits use the millisecond timer and watch the
  receiver’s frame toggle (`0xF0066` bit 7) instead of sleeping through the
  whole window. A missing keyboard times out and the boot continues.

The open-drain pads are controlled through tile control 6 (`0x200C`) bits 9/10
(pull CLK/DATA low); the tile engine ignores bits 15:9 and uses only bit 8.
`0xF0066` bits 5/6 expose the synchronised levels. The board pins are FPGA 76
(CLK) and 77 (DATA), J6 pin 11 and 10.

### 5.6 Verification and caveats

`npm run sim:ps2` drives the receiver at pin level. `tests/ps2map.test.js`
pins the layout tables and the reference decoder; `tests/ps2-raw.test.js`
boots the segmented image and types raw DE/US events through the real BIOS;
`tests/ps2-bios.test.js` pins the reset/enable ACK/BAT order and the
no-keyboard timeout. Board-verified 2026-11-09 with a Periboard 409P.

PS/2 is not hot-plug. The keyboard needs 5 V and a bidirectional level shifter;
a one-way 5 V → 3.3 V buffer is not enough because the FPGA pulls the 3.3 V
side low. The keyboard can draw up to ~275 mA; check the USB-C VBUS budget.

---

## 6. I2S audio

### 6.1 The block

`rtl/deep16_i2s.sv` is a 128-sample FIFO feeding a standard I2S serialiser.
The format is fixed:

* BCLK = `clk_cpu / 10` = **675 kHz**
* LRCLK = BCLK / 32 = **21.09375 kHz**
* 16-bit I2S, signed mono, the same sample on both slots
* no MCLK, no I2C

| Address | Access | Meaning |
|---|---|---|
| `0xF00A0` | W | push a signed 16-bit sample |
| `0xF00A0` | R | FIFO level, 0–128 |
| `0xF00A2` | W | control: b0 enable, b1 reset (self-clearing), b2 loop, b3 IRQ enable |
| `0xF00A4` | R | status: b0 empty, b1 full, b2 low, b3 underrun, b4 enable, b5 IRQ |

The FIFO is a plain array with one write port and one registered read port; it
maps to one BSRAM slice. The read pointer advances on the left-channel
boundary, one sample per frame; the right channel repeats the same sample. The
IRQ mark is **31 samples**, chosen because `used < 32` is the top two pointer
bits and needs no full comparator. A 32-source-sample burst lifts the level
well clear of the mark.

The FIFO-low IRQ is a SIC source (bit 2). Underrun is sticky until a control
reset. The serialiser stops BCLK/LRCLK when disabled.

### 6.2 SIC

The **SIC** (System Interrupt Controller) is the single interrupt concentrator:

| Address | Access | Meaning |
|---|---|---|
| `0xF00B0` | R / W1C | pending: b3 raster, b2 audio, b1 timer, b0 keyboard |
| `0xF00B2` | R/W | source mask; IRQ = any pending & enable |
| `0xF00B4` | R | b0 IRQ level, b1 any pending (ignores enable) |
| `0xF00B6` | R/W | ISR timer tick counter |
| `0xF00B8` | R/W | ISR raster counter |

One level IRQ into core3, fixed priority high to low:
**raster > audio > timer > keyboard**. The handler services the highest pending
source, clears the serviced bit and increments the matching counter; other
pending bits stay set and re-enter after `RETI`. The hardware vector is
`0x0001`; the kernel installs `irq_handler` (`0x51A0`) there at boot.

### 6.3 Software: effects and samples

The BIOS exposes three sound calls for games:

| # | Call | Inputs | Behaviour |
|---|---|---|---|
| 9 | `sfx` | `R1` = effect 1..8, `R2` = frames | start/stop a 128-sample effect; 0 or >8 stops |
| 10 | `sfx-tick` | — | one frame of the duration counter; disables the FIFO at zero |
| 11 | `sfx-pump` | — | push one generated noise sample when the FIFO has room |

Effects: flap (noise puff), score (880→1320), death (880→220), waka
(220/330), eat (660), hop (412), splash (824), rise (440→1100). All are
128-sample loops at 21.09375 kHz; the generator saves and restores the shared
registers.

The sample player in `screens/flash/audio.fth` streams longer material from
linked type-`0x0A` slices. Each slice is 2,040 cells of packed μ-law bytes, two
samples per cell. The player copies the 128-cell magnitude table and the
payload into the `0xE000` sound window, then the audio IRQ fills the FIFO:

```
0x00 run, 0x01 loop, 0x02 pos, 0x03 end, 0x04 burst count
0x08..0x87 128-cell μ-law magnitude table
0x100..     packed μ-law bytes, two samples per cell
```

Each burst is 32 source samples, pushed twice to match the 21.09 kHz frame rate
(64 FIFO words). `sample-start` / `sample-stop` run in the background;
`sample` is the blocking demo. `sample-stop` clears the run flag, resets the
FIFO and clears SIC enable bit 2.

Forth:

```text
sound        \ I2S level 0, status 0
beep         \ 164.8 Hz square, looped in the FIFO
sfx-off
sample       \ load a sample slice first
```

### 6.4 Wiring and caveats

| MAX98357A | D16 |
|---|---|
| Vin | 3.3 V (or 5 V; the breakout accepts 3.3–5 V logic) |
| GND | GND (J6 pin 23) |
| BCLK | J5 pin 5 / FPGA 25 |
| LRC | J5 pin 6 / FPGA 26 |
| DIN | J5 pin 7 / FPGA 27 |
| SD | leave open (1 MΩ pull-up enables it; mono on both slots) |
| GAIN | leave open for 9 dB; 100 kΩ to Vin = 3 dB; Vin direct = 6 dB |
| OUT+ / OUT− | 4–8 Ω speaker, no coupling capacitor |

Start with 3.3 V and an 8 Ω speaker: the amp is ~0.8 W there and the board
regulator has an easier time. 5 V gives more volume but the USB-C supply must
handle the peaks. The GAIN strap does **not** reduce gain when tied to GND:
GND direct is 12 dB, 100 kΩ to GND is 15 dB.

The 21.09 kHz frame rate is a consequence of integer clock division:
`BCLK = 6.75 MHz / N` and `BCLK = 32 × fs` leaves no integer divider for 44.1
or 48 kHz. Pre-rendered 48 kHz material would play ~2.6 semitones flat at
26.37 kHz or ~1.6 sharp at 42.19 kHz; recorded audio needs a retuned sample set
or the companion. The current tile build was board-verified 2026-11-09 with an
Adafruit MAX98357A breakout at 3.3 V and an 8 Ω speaker.

---

## 7. FiT graphics

**FiT** (*Frogger inspired tile-based*) is the D16nano display layer: a
640×360 tile console with 8×15 cells, 4bpp art tiles, eight text colour pairs,
three font styles, hardware scrolling and 24 groups of 32×32 sprite frames.
The same frame is sent to HDMI as **1280×720p60**, each source pixel shown as a
2×2 block.

The engine is `rtl/dvi/dvi_tile.sv`; the programming guide is
[`FiT-Graphics-howto.md`](FiT-Graphics-howto.md). The older `dvi_text` build is
a black-and-white terminal and has no tile bank, palette or sprites.

### 7.1 Pipeline

```
tilemap cell → tile bank fetch → palette lookup → line buffer → DVI scan
```

While line N is scanned out, line N+1 is composed from the tilemap and tile
bank into the other line buffer. The scan side is a plain 640-byte read, so a
palette lookup can never stall the pixel clock. A cell is 8×15 pixels; the
tilemap stores tile addresses, never pixel data.

The CPU sees the tile engine as word-addressed windows. A write goes to the
tile engine and to the PSRAM mirror at the same address. A 16-entry FIFO
crosses from the 6.75 MHz CPU domain to the 24.75 MHz render domain; the
renderer drains one entry per render clock, and a dropped entry at full is a
renderer glitch, not memory corruption.

Display timing:

* 1280×720p60, 1650×750 total, 74.25 MHz pixel clock.
* Render side 640×360 at 24.75 MHz (1,100 clocks = 44.44 µs = two output
  lines).
* The scan side reads each line buffer twice horizontally and shows each
  source line on two output lines, so every source pixel is a 2×2 block.

### 7.2 Memory windows

| Address | Contents |
|---|---|
| `0xF1000`–`0xF1853` | tilemap, 82×26 16-bit cells; two banks selected by control 4 |
| `0xF2000` | control 0: cursor `{row[4:0], col[6:0], enable}` |
| `0xF2002` | control 1: 26-row circular row offset |
| `0xF2004` | control 2: smooth `scroll_x` 0..15 |
| `0xF2006` | control 3: smooth `scroll_y` 0..30 |
| `0xF2008` | control 4: b0 write bank, b1 display bank |
| `0xF200A` | control 5: scene select: palette set 0..7, OAM base 0..63, b11 column scroll, b12 tile-bank CPU page |
| `0xF200C` | control 6: per-row fine scroll, row 31 = scroll window `{col, side}` |
| `0xF200E` | control 7: raster line compare 0..359 |
| `0xF3000`–`0xF3FFF` | tile bank, 128 tiles × 32 words; control 5 b12 selects page |
| `0xF4000`–`0xF57FF` | sprite bank, all 24 groups × 16 patterns × 16 words |
| `0xF6000`–`0xF607F` | OAM, 64 descriptors × 2 words |
| `0xF6080`–`0xF627F` | 8 palette sets × 4 banks × 16 RGB332 entries |

The visible area is 80×24 cells. The tilemap is 82×26: columns 80–81 and rows
24–25 are scroll margins. A four-direction game normally centres its window at
columns 1–80 and rows 1–24.

### 7.3 Cells, tiles and text

A cell is 16 bits:

| Bits | Field |
|---|---|
| 15 | 0 = art tile, 1 = text |
| 14:12 | text pair 0..7 (mode 1 only) |
| 11:9 | text style (mode 1 only) |
| 8:0 | art tile index / glyph index |

An art cell uses bits 14:0 as the tile index; the current 256-tile build uses
bits 7:0 and requires the upper bits to be zero. A text cell is
`0x8000 | (pair << 12) | (style << 9) | (glyph)`. Glyphs 0..95 are the regular
or italic 1bpp pages; German extras are slots 96..102.

The tile bank holds 256 tiles of 32 words:

* 30 words of 8×15 4bpp pixels; words 30–31 reserved.
* Text pages: regular at `0x020`, italic at `0x320`, 96 glyphs × 8 words each.
* German extras at `0x1000`/`0x1040`.
* Baked art slots 96–127 at `0x0C00`; free art slots 49–95 and 128–255.

Art tiles are opaque; pixel index 0 is a colour. Text cells use paper/ink from
the 16-entry text bank. Sprite pixel 0 is transparent.

Styles are bits 11:9: bit 2 underline (row 14 forced to ink), bit 1 bold (smear
ink one pixel right, reset at the cell boundary), bit 0 italic (second font
page). Styles combine.

### 7.4 Scrolling and raster effects

There are three independent mechanisms:

1. **Terminal row offset** (control 1). The terminal uses 0..25 as a 26-row
   ring; a line feed increments the offset instead of copying rows.
2. **Smooth global scroll** (controls 2/3). `scroll_x` is a 4-bit pixel offset
   (coarse column = `>> 3`, fine phase = `& 7`); `scroll_y` is 0..30 and shifts
   the glyph row with carry into the next map row.
3. **Per-row fine scroll** (control 6). One 3-bit phase per map row, written to
   the next table and latched at the frame boundary. Row 31 is not a tile row:
   it sets the column scroll window used for a fixed HUD panel.

The tilemap has two banks (control 4). Draw into the back bank, then set the
display bank and the matching `scroll_x` together; both latch at the frame
boundary. `scroll_y` is not part of that latch, so write it in vblank.

Control 7 compares the raster line and produces one SIC bit-3 pulse per frame.
That is the primitive for a stable raster split: the IRQ writes control 5
(scene/palette) at line A, then rewrites control 7 to line B, and restores the
scene at B. Two stores per frame.

For the usual one-way scroller, prefer a full back-buffer redraw when the phase
wraps (16 pixels horizontally, 30 vertically) over shifting the whole 82×26
map. The ring shift costs ~64,000 core3 cycles per shift (~9.5 ms at 6.75 MHz);
the redraw path is roughly 4× cheaper per pixel.

### 7.5 Sprites

Eight visible 32×32 sprites, 4bpp, chosen from 24 pattern groups and composited
over the tilemap. Each sprite is 16 8×8 patterns of 16 words; one group is 256
words.

OAM is two words per descriptor:

| Word | Bits | Field |
|---|---|---|
| `w0` | 15 | behind (only over background pixel 0) |
| | 14 | V flip |
| | 13 | H flip |
| | 12 | free |
| | 11 | enable |
| | 10 | negative x |
| | 9:0 | x |
| `w1` | 15:11 | group 0..23 (24..31 disables) |
| | 10 | free |
| | 9:0 | y |

`w1` carries group and y in one word: moving a sprite means writing
`(group << 11) | y`, not a bare `y` store.

Control 5 selects a scene: palette set (bits 10:8) and OAM base descriptor
(bits 7:2). Visible slot `n` reads descriptor `(base + n) mod 64`, so 64
descriptors hold eight scenes of eight sprites. One store swaps OAM and palette
together. The base is latched at line-loader start; the palette set applies
from the next pixel. That is the raster-split primitive.

Sprite 0 wins: the compositor combines slots 7 down to 0, and a lower number
replaces a higher one. `behind` only matters against the tilemap; for an art
background a behind sprite is hidden where the art pixel index is non-zero.
Negative x is stored as `1024 + x` with w0 bit 10 set, so a sprite can cross
the left edge and clip instead of vanishing.

### 7.6 Software surface

The BIOS `gfx` call (function 6) clears OAM and restores the console. BDOS
functions 24–26 provide `gfx@`, `gfx!` and `gfx-cp`. The Forth graphics slice
adds:

```forth
pal!  art-pal!  sprite-pal!        \ pair colours
attr  style  attr!  attr@  style@  \ console pair/style
scene!  oam-base!  pal-set!        \ control 5
row-scroll!  row-scroll-off        \ control 6
raster-line!  raster-on  raster-off  split!  split-off
irq-on  irq-off  irq-clear  ticks  raster-ticks  irq?
```

Example:

```forth
0x1C 0xFC 3 pal!      \ pair 3: green paper, yellow ink
3 attr                \ use pair 3 for the console
4 style               \ underline
```

### 7.7 Timing and resource notes

* `0xF0066` bit 1 toggles once per frame; wait for a change before updating OAM,
  the map bank or the scroll registers.
* A tile write crosses the 16-entry FIFO and affects lines composed after it.
  Do not assume it is visible in the same scanline.
* Palette writes are not frame-latched; change them during vblank or at a
  screen transition.
* The engine costs five BSRAM blocks for the two tilemap banks, plus the tile
  bank, sprite bank, palettes, line buffers and scene registers. The current
  build is 26/26 BSRAM; there is no free block for a larger sprite bank without
  a trade.

---

## 8. Software stack and boot

### 8.1 Boot flow

1. Reset: `CS=0xFFFF`, `PC=0` → physical `0xFFFF0` boot ROM.
2. The ROM zeroes DS/SS, loads `0x0100` into `R1`, writes the entry at physical
   0..2, and jumps to `0000:0100`.
3. The config-flash loader (`rtl/flash/flash_boot.sv`) has already copied the
   flat image and the format-2 chapter table into PSRAM: DS mirror, dense BIOS
   and system chapters at `CS=0x3000`, the four-window BDOS read-slice core at
   `CS=0x4000`, relocated headers and high-DS cells.
4. The kernel starts at `0x0100`, installs the SWI/ILL/IRQ vectors, configures
   `PSW` (`ER=8`, `DE=1`), sets the ILL save stack, calls BIOS `binit`, polls
   BIOS `ps2-step` (f24) until the PS/2 setup is idle, clears the OAM
   descriptors and homes the tile cursor. On PSRAM the `D16BOARD` path sets
   `HERE` and the dictionary base to `dict_free` with ceiling DS `0xEF80`.
5. `boot_bdos_load` copies the full 42-function BDOS/FAT chapter from the BF
   `bdos` slice chain (slices 5–12) into `CS=0x4000`; a missing/invalid chain
   leaves the staged read-slice core.
6. `boot_shell_prepare` loads the BF `shbin` binary into segment `0x9000` and
   checks the first line of the BF `start` slice (`start-mode`). With mode 1
   (shipping default) the kernel enters the native shell before the Forth boot
   script; typing `forth` returns to the kernel continuation and runs the
   script. Modes 0, 2 and 3 skip the shell. The baked boot script runs
   `1 screen` (the `start` chain) then `start-path`, which restores
   `boot-dict` or compiles `base`, then loads `util-dict`/`asm-dict`/
   `lila-dict` or their source fallbacks according to `start-mode`.
7. `SWI` dispatches through `bios_entry`; the console is the FiT tile screen
   with the PS/2 keyboard, and the shell or Forth REPL awaits input. See
   [`Bootshell.md`](Bootshell.md) for the full sequence and variants.

### 8.2 BIOS and BDOS

The BIOS is entered with `SWI` (vector 2). The function number is in the
caller’s `R0`; parameters in `R1`..`R3`; the answer comes back in the handler’s
`R0`, read with `SMV Rx, AR0`. The handler runs in the shadow bank with
`I=0`. The D16D BIOS has 27 functions (`BIOS_FN_COUNT=27`, 0..26); the
call-level table and chapter offsets are in
[`D16ProgMan.md`](D16ProgMan.md). Functions used by the board include:

| # | Name | Purpose |
|---:|---|---|
| 0 | `bver` | version |
| 1 | `binit` | init console/keyboard, clear screen |
| 2 | `putch` | one character |
| 3 | `putstr` | NUL-terminated string |
| 4 | `getch` | decoded key or `0xFFFF` |
| 5 | `getstr` | line input |
| 6 | `gfx` | run the D16D showcase menu (returns to console) |
| 7 | `ps2-send` | PS/2 host sender |
| 8 | `ps2-init` | re-run keyboard init |
| 9 | `sfx` | start/stop an effect |
| 10 | `sfx-tick` | one frame of sound duration |
| 11 | `sfx-pump` | stream noise |
| 12 | `kbd-read` | pop/decoded keyboard ring |
| 14 | `i2s` | I2S register access |
| 15 | `sic` | SIC register access |
| 20–22 | `spi-ctrl`, `spi-start`, `spi-poll` | SPI master |
| 24 | `ps2-step` | one PS/2 setup step |
| 25 | `reset-gfx` | restore graphics state without clearing the map |
| 26 | `reset-audio` | stop audio sources and clear sound state |
| 27 | `cls` | clear both tilemap banks and home the console |

BDOS is a far call, not an `SWI`: jump to `CS=0x4000, PC=0`, with `R0` =
function, `R1`/`R4` = arguments, and `R10:R11` = return `CS:PC`. It preserves
`DS`/`SS`/`ES` and may clobber `R2`–`R9`. The D16D chapter has **42 functions
(0..41)**: 0..29 are the base/slice calls (8 = BF `falloc`/`ffree`, 9 = FAT
short-name rename), 30..41 are the SD/FAT layer and FAT device select, and
24..26 are the graphics register helpers. The detailed table, request layouts
and error codes are in [`D16ProgMan.md`](D16ProgMan.md).

### 8.3 Kernel, BF slices and IF files

The canonical kernel is `asm/forth_nano.asm` (a working Forth REPL with
interactive keyboard input on all three cores), with the dense BIOS chapter in
`asm/bios.asm`, the ILL/soft-float system chapter in `asm/ill_block.asm` +
`asm/softfloat.asm`, the BDOS chapter in `asm/bdos_block.asm`, and the native
resident shell in `asm/shell.asm`. The board image adds:

* the ILL/FPU system chapter and soft-float library,
* the PS/2 decoder and layout tables,
* the D16D showcase menu (callable through BIOS f6, not a boot step),
* the BDOS chapter and native shell `shbin`.

The config flash holds BF slices at `0x0A0000` (64 × 4 KB; the shipping image
uses 52 slices for the boot layer: directory, `start`, `bdos`, `boot-dict`,
`base`, `util-dict`, `asm-dict`, `lila-dict`, `shbin`; slots 52–63 are free
for user BF files) and the IF FAT12 volume at `0x0E0000`–`0x3FFFFF`. Sources,
apps, samples, assets and `LILA.HEP` live on IF as 8.3 files. The native shell provides `dir`, `list`, `copy`,
`rename`/`ren`, `delete`/`del`, `run`, `load`, `ted`, `help`, `cls`, `forth`
and `shell` with `IF:` as the default device and explicit `BF:`/`IF:`/`SD:`
prefixes; the Forth prompt wraps the same native commands. Since the 2026-12-16
consolidation the old BF content slices and the boot menu are gone; games
(`PACMAN.EXE`, `FLAPPY.EXE`, `FROGGER.EXE`) are chunked `0xD16E`
executables on IF. See [`Bootshell.md`](Bootshell.md).

The SD card is a separate FAT32 store over the SPI master (functions 30..41);
the FAT core supports root-only 8.3 names, two handles, media-check/remount,
and create/overwrite/extend/delete for both SD and IF.

### 8.4 D16D showcase

The D16D tile build is the persistent config-flash image. The showcase menu
and its Flappy/Pac-Man/Frogger/Pole content remain as the BIOS f6 demo path
and as game sources, while the board boots to the native shell (or
Forth/Lila by `start-mode`). The tile build is the reference for the FiT
engine and the PS/2/audio paths; it is a format-2 config-flash image with the
kernel, dense BIOS/system chapters, BDOS chapter and staged BDOS core.

---

## 9. Build, flash and test

### 9.1 Build and flash

The board bitstream needs the Gowin vendor toolchain. On the current
development machine it is at `/Applications/GowinIDE.app`; override with
`GOWIN_APP` if needed.

```sh
npm run synth:tile      # image + bitstream: deep16_board_tile_flash.fs
npm run flash:tile      # bitstream + boot image + slices + IF, then power-cycle
```

`synth:tile` runs `scripts/build_gowin_tile_flash.sh`, which:

1. builds the image with `D16NANO=1 D16D=1 D16SEG=1`,
2. runs `fpga/gowin/build_tile_flash.tcl`,
3. stamps the graphics assets (`tilefont.hex`, bird sprites, palettes, font).

`flash:tile` writes the bitstream at flash 0, the boot image at `0x080000`,
the BF slices at `0x0A0000` and the IF volume at `0x0E0000` with
`openFPGALoader`. The P25Q32H configuration area can be protected with
`BP = 0x38`; the development board normally runs unprotected (`cf-status`
reads 0). If it is protected, run `cf-unprotect` on the running console first
for a full `flash:tile` (the block protect does not cover the BF/IF regions).
Power-cycle after flashing.

For a simulator-only image:

```sh
D16NANO=1 D16D=1 D16SEG=1 node scripts/make_image.mjs
```

### 9.2 Tests

The whole suite:

```sh
npm test
```

Board-relevant subsets and simulations:

```sh
npm run sim:ps2        # PS/2 receiver at pin level
npm run sim:i2s        # I2S serialiser and FIFO
npm run sim:dvi:tile   # FiT tilemap, text/art, sprites, palettes, scroll
npm run sim:ill:core3  # core3 ILL/DIV/FPU trap
npm run sim:irq        # core3 IRQ entry
npm run sim:sic        # SIC priority and pending
npm run sim:flashboot  # config-flash loader
npm run sim:spi        # SPI master
npm run sim:timer      # millisecond timer
npm run sweep:rtl      # all 65,536 instruction words, four seeds
npm run trace:rtl -- asm/forth_nano.asm 200 --keys "1 2 + .\n"
```

Software coverage that matters for this system:

| Test | Pins |
|---|---|
| `ill-trap.test.js` | DIV/DIV32 trap, flags, double fault |
| `ill-fpu.test.js` | FPU trap on the flat nano kernel |
| `d16d-fpu.test.js` | FPU through the BIOS-segment copy, flat copy poisoned |
| `softfloat.test.js` | conversions, FADD/FSUB/FMUL/FDIV/FSQRT/FCMP vectors |
| `transcendental.test.js` | `fexp32`/`flog32` accuracy |
| `forth-float.test.js` | every Forth float word, literals, `f.` |
| `ps2-raw.test.js` / `ps2-bios.test.js` | receiver and host init |
| `ps2map.test.js` | layout tables and reference decoder |
| `i2s.test.js` / `i2s-sic-bios.test.js` | I2S registers, FIFO, SIC path |
| `sfx-bios.test.js` | BIOS effects |
| `tile-engine.test.js` / `tile-store-hook.test.js` | FiT windows and stores |
| `showcase-*.test.js` | palette/OAM/animation agreements |
| `scroll4.test.js` | ring-scroll cost and behaviour |
| `d16d-image.test.js` / `flash-assets.test.js` | image and graphics blob |

---

## 10. Limits and documentation cautions

### 10.1 Current limits

* **CPU throughput**: 3-stage, one instruction in flight, 6.75 MHz, CPI ~4.28
  on the tile scroll workload. The core is chosen for area.
* **No hardware divider**: DIV/DIV32 trap to software; `R13`/`R14`
  destinations are unsupported.
* **FPU is emulated**: FADD is hundreds of cycles; FEXP/FLOG are milliseconds.
  No exception flags, denormals flush, canonical NaN.
* **Cache**: 4 KB, 2-word lines, direct-mapped. Streaming workloads miss
  often; there is no prefetch.
* **Memory**: 1 M words of CPU-visible space; the upper 1 M words of the PSRAM
  die are outside the 20-bit window.
* **FPGA**: BSRAM 26/26, CLS ~98 %. New features need an area trade.
* **PS/2**: not hot-plug; 5 V level shifter required.
* **I2S**: fixed 21.09 kHz frame, no 44.1/48 kHz integer divider; no MCLK.
* **DVI**: 1280×720p60 only; 640×360 source, 2×2 scaling.
* **Double fault**: an ILL inside a handler resets the context and stops the
  core.

### 10.2 Where the documents and the tree differ

Code and tests are authoritative. The main discrepancies a reader will hit:

| Document | Says | Current tree |
|---|---|---|
| `README.md` | board CPU 13.5 MHz, cache 512 lines × 2 | `D16NANO` core3 at 6.75 MHz; PSRAM cache 1,024 lines × 2 (4 KB) |
| `doc/Deep16-Arch.md` §1.2 | 5-stage pipeline on the board | board uses the 3-stage `core3`; 5-stage remains the simulator/reference core |
| `doc/Deep16-Arch.md` §7.4 | optional 4 KB unified cache (256×8) | `deep16_cache.sv` is built but not wired; the board uses the PSRAM cache |
| `doc/Deep16-Arch.md` §8.1 | `PA = (seg << 16) + off` | implementation uses `(seg << 4) + off` |
| `doc/Deep16-FPU.md` §2.3 | CPU config register at `0xF0010` | not implemented; reads `0xFFFF` |
| `doc/Deep16-FPU.md` §5.3 | `XOR R4, 0x8000`, `AND R2, 0x7FFF` | invalid encodings; use `XOR R4, 15`, `CLRB R2, 15` |
| `PS2LAYOUT.md` | active layout at DS `0x57DC`, up to five layouts | board uses DS `0xFFC1`; two layouts (DE, US) |
| `doc/Memory-Map.md` §8.2 | 24,576-word boot image | loader window is 28,672 words (`0x0000`–`0x6FFF`) |
| `doc/Hardware.md` | `binit` calls `ps2_init` before the banner | current reset path uses BIOS f24 `ps2-step` until idle; f8 re-runs init |

The last row is a moving target: the PS/2 init was made non-blocking for the
board so a missing keyboard cannot stall the boot. The externally visible
contract is unchanged: the keyboard is scanning before the prompt, and a
missing keyboard times out.

---

## 11. References

* [`Deep16-Arch.md`](Deep16-Arch.md) — ISA, registers, PSW, interrupts, delay
  slots, memory model.
* [`Deep16-FPU.md`](Deep16-FPU.md) — FPU encoding and fixed register window.
* [`FPUEMUPLAN.md`](../FPUEMUPLAN.md) — ILL trap, `SAPF`, soft-float layering,
  costs, tests.
* [`FLOATIMPL.md`](../FLOATIMPL.md) — conversion and arithmetic implementation
  notes.
* [`FiT-Graphics-howto.md`](FiT-Graphics-howto.md) — tilemap, text, scrolling,
  sprites, raster.
* [`../PS2LAYOUT.md`](../PS2LAYOUT.md) — PS/2 raw event transport and decoder
  design.
* [`Hardware.md`](Hardware.md) — PS/2, I2S, timer, SPI, SD, board
  measurements.
* [`Memory-Map.md`](Memory-Map.md) — address map, MMIO, PSRAM, flash.
* [`Memory-Layout.md`](Memory-Layout.md) — segment audit and collision history.
* [`D16ProgMan.md`](D16ProgMan.md) — BIOS/BDOS call reference.
* [`Bootshell.md`](Bootshell.md) — boot flow, loading variants and shell
  commands.
* [`Forth.md`](Forth.md) — Forth words, including graphics, sound and float.
* [`../rtl/dvi/README.md`](../rtl/dvi/README.md) — DVI timing, TMDS, pins.
* [`../rtl/psram/README.md`](../rtl/psram/README.md) — PSRAM controller and
  bridge.
* [`User-Flash.md`](User-Flash.md) — config-flash layout and flashing.
