# Deep16 memory layout audit — where the system blocks live, and why they collide

Audited 2026-11-26 against the current tree. All addresses are **16-bit word
addresses** (not bytes) and are **offsets in a segment** unless the column says
*physical*. Physical address = `(segment << 4) + offset`, 20 bits, 1 Mi words.
`MEMMAP.md` is the broader MMIO/storage reference; this file is the compact
"who sits where / who calls whom / why do they keep hitting each other" table.

**Source of truth:** the `Deep16Assembler` symbol dump, not the hand-written
comments in `MEMMAP.md` (that file warns itself that `dict_free` and the boot
script drift). The D16nano numbers below were measured by assembling
`asm/forth_nano.asm` + `asm/softfloat.asm` + `asm/forth_float.asm` with
`DEFINES = { CONSOLE_UART, D16NANO, D16SEG, D16D, FPU_KERNEL, FPU_WORDS }`.

---

## 1. Quick table: the four subsystems

| Block | D16SIM (screen/IDE, 1 Mi) | D16MINI (archived, ignored) | D16nano (D16SEG/D16D, current board) | How it is entered |
|---|---|---|---|---|
| Vectors ILL / IRQ / SWI | `0x0000` / `0x0001` / `0x0002` | same | same, written through `CS=0` (`STS R1,CS,R2`) | hardware |
| Forth kernel code | `0x0100`–`0x2D49` | `0x0100`–`0x2F47` | `0x0100`–`0x2D49` (`swi_to_bios` `0x232`) | direct / threaded |
| Forth static data, `dict_free` | `0x3000`–`0x3BFB`, ceiling `0x4000` | `0x3000`–`0x3F5E`, ceiling `0x5600` | `FORTH.EXE` private `DS=0x6000`: `dict_free` `0x3FA5`, dictionary `0x3FA5`–`0xFB5F`, high headers `0xFB70`–`0xFFB3`; system `DS=0x1000` has shared high cells only | DS-relative |
| **BDOS** entry + jump table | `0x2D4A` / `0x2D59` | **none** (pre-split) | `0x0000` / `0x000F` in the dense `CS=0x4000` chapter | **far jump `JML R2`**, `R0`=fn, `R1`=arg, `R10:R11`=return CS:PC; 30 fns with D16NANO, 27 otherwise |
| BDOS scattered handlers | `0x4400`–`0x49FB` | – | dense chapter `0x0000`–`0x0725`; fns 27–29 `0x0236`/`0x02DE`/`0x034E`, `bdos_ps2_init` `0x0501`; staged in free flat words and copied to `0x40000` | chapter-relative jump table (`LDS R2, CS, R3`) |
| **BIOS** chapter | `0xF8000`–`0xF8156` (physical, `CS=0xF800`), 6 fns | `0x5600`–`0x576F`, 6 fns | dense `CS=0x3000:0x0000`–`0x0D4E` (3,407 words, origin 0, data `0x0030`, PS/2 layouts `0x00C4`, 28 fns); staged in free flat words and copied by format-2 table id 2 | **SWI** vector 2 → `swi_to_bios` (`0x3000:0`), shadow bank, `I=0` |
| **System/ILL** | `0x5000` (+ save area `0x5200`) | `0x5000` | dense `CS=0x3000:0x1000`–`0x1D94`; helpers at `0x1000`, `ill_handler` `0x1060`; flat vector 0 → `ill_trampoline` `0x4D24` → `CS=0x3000:0x1060` | vector 0, shadow bank |
| IRQ handler | `0x51A0` | `0x51A0` | `0x51A0` (vector 1, flat image) | vector 1 |
| **FloatLib / softfloat** | absent | absent | dense in the system chapter from `0x11E1`/`0x11F2` (`f_unpack`) through `0x1D94` (`fexp32` `0x1955`, `flog32` `0x1B89`); no flat `0x5800`/`0x6000` origin | from `ill_fpu`, PC-relative `LINK`/`JMP`; Forth direct calls import `i2f`/`u2f`/`f2i` |
| Forth float word surface | absent | absent | words `0x417D`–`0x42EF`, transcendentals `0x42EF`–`0x430F`, scanner/probe `0x3FE9`–`0x40E7`, build `0x6724`–`0x67C7`, `f.` cells `0x67C8`–`0x67D4`, parse `0x6800`–`0x6862`, tables `0x6900`/`0x6950`, low trampolines `0x2D3F`–`0x2D49` | Forth threading + trap words `0xFFF8`–`0xFFFE` |
| Return stack (down) | `0x6F00` | `0x5800` | DS `0x2FF0` → `0x2000` (4,080 frames) | `LD`/`ST` through DS |
| Data stack (down) | `0x7FF0` | `0x5FF0` | DS offset `0xF000` (64 K window; high headers above) | `SP` |
| Boot ROM | `0xFFFF0`–`0xFFFFF` | same | same | reset `CS=0xFFFF:0` |

### D16D `FORTH.EXE` split (2026-12-17)

The shipping D16D boot image is now built from the minimal `asm/boot.asm`
kernel: it has no Forth VM, dictionary, headers, boot script or float words.
The boot image's flat chapter holds only the vectors, IRQ handler, keyboard
ring, BDOS core loader and shell loader; the BIOS/system/BDOS chapters and the
format-2 table are unchanged in shape. Forth is shipped as the active-slot
executable `IF:FORTH.EXE`:

| Region | Address | Contents |
|---|---|---|
| Forth code | `CS=0x5000` | VM, built-in/colon code, float words; entry `0x0100`; assembler CS window `0x8000`–`0xFF00` of this segment |
| Forth private data | `DS=0x6000` | return stack `0x2000`–`0x2FFF`, data/dictionary from `dict_free=0x3FA5`, relocated headers `0xFB70`–`0xFFB3`; dictionary ceiling `0xFB60` |
| Forth data stack | `SS=0x2000` | top `0xF000` |
| Forth I/O | `ES=0xF000` | MMIO and echo cell |
| Resident system data | `DS=0x1000` | keyboard ring `0xF000`, `spi_caps` `0xFFC0`, `ps2_layout` `0xFFC1`, shell bridge `0xFA00..0xFA2F`; Forth accesses through `sys@`/`sys!` |

Only TED uses the special `0x7000`/`0x8000` slots; `FORTH.EXE` is an ordinary
archive-attribute active-slot EXE. The legacy resident kernel path in
`asm/forth_nano.asm` remains only as a test fallback and is not part of the
flashed D16D boot image.


Flat `D16NANO` without `D16SEG`/`D16D` is **not a built or flashed image**: no
script emits it — every image-producing command adds `D16D=1 D16SEG=1`
(`scripts/build_gowin_tile_flash.sh:21`, `scripts/flash_gowin_tile_flash.sh:39`,
`scripts/build_installer.sh:20`, `scripts/build_flash_boot_sim.sh:7`). It
survives only as a unit-test harness configuration
(`tests/ill-trap.test.js:15`, `tests/nano-uart-echo.test.js:14`,
`tests/tile-console.test.js:28`, `tests/ill-fpu.test.js:16`;
`tests/forth-float.test.js:29` even uses `D16SEG` without `D16D`). Its former
column values were kernel/data `0x0100`–`0x2D49`, `dict_free` `0x3FAF`,
BDOS `0x2D4A`, BIOS `0x4A00`, RP `0x5800`, SP `0x5FF0`; FloatLib was absent.
It is archived/ignored here, not a build profile.

D16nano extra fixed blocks in the flat image: showcase menu at image
`0x4A00`–`0x547F` (executed as `CS=0x04A0`), the free Pac-Man gap `0x4330`
(Pac-Man is a config-flash slice), and echo cell `0xF0064` (the one deliberate
word outside the image window). The PS/2 layout tables are no longer a flat
overlay at `0x6A90`: they live in BIOS data at `CS=0x3000:0x00C4`.

The one new owner outside the flat image is the LILA profile's heap: segment
`0xB000` (PSRAM, 65,536 cells) holds the tables of a session, and the profile
reaches it with `seg-base!` + `es@`/`es!` (`LUAHEAP.md`). Nothing else in the
system uses that segment; a board without RAM there cannot run the profile's
tables at all.

### 1.1 Measured D16nano symbols

| Symbol | Value | Symbol | Value |
|---|---:|---|---:|
| `forth_start` | `0x0100` | `bios_entry` | `CS=0x3000:0x0000` |
| `swi_to_bios` | `0x0232` | `BIOS_JTABLE` | `CS=0x3000:0x000E` |
| `scan_number_entry` | `0x1FF9` | `ill_trampoline` | `0x4D24` |
| `bdos_entry` | `CS=0x4000:0x0000` | `ill_handler` | `CS=0x3000:0x1060` |
| `BDOS_JTABLE` | `CS=0x4000:0x000F` | `irq_handler` | `0x51A0` |
| `sf_parse_tramp` | `0x2D3F` | `f_unpack` | `CS=0x3000:0x11F2` |
| `fpu_lit_tramp_end` | `0x2D49` | `ill_fpu` | `CS=0x3000` (system) |
| `dict_free` | `0x3FA3` | `fexp32` | `CS=0x3000:0x1955` |
| `fpu_words_base` / `end` | `0x417D` / `0x42F2` | `fpu_lib_end` | `CS=0x3000:0x1D94` |
| `fpu_trans_base` / `end` | `0x42F2` / `0x430F` | `ps2_decode` | `CS=0x3000:0x0BBE` |
| `scan_float` / `scan_float_probe` | `0x3FE9` / `0x40B8` | `ps2_layout` | `DS=0xFFC1` (cell); BIOS data `0x00C4` |

The format-2 chapter table is the single staging contract: 18 entries cover
the DS mirror (flat `0x3000..dict_free-1` -> `DS=0x1000`), the one dense BIOS
chunk (`CS=0x3000:0`), six system chunks (`CS=0x3000:0x1000..`), four BDOS core
windows (`CS=0x4000`), four relocated-header windows (`DS=0xFB70..`) and two
high-DS entries (`0xFFC0` two cells + keyboard ring `0xF000` 0x86 cells). The
BIOS and system chunks are staged into deterministic largest-free-run flat
windows; no code copies `0x4A00..` any more. Format 1 remains accepted for the
legacy flat-image path and performs no chapter copies. The installer stays at
14,400 words and the image fits the 28,672-word flat window.

---

## 2. Who calls whom — the actual ABI

| Caller → callee | Mechanism | Consequence for moving the callee |
|---|---|---|
| Forth → BIOS | SWI vector 2, `swi_to_bios`, shadow registers, returns with `RETI`, `I=0` inside handler | segment-independent; jump table is CS-relative already |
| Forth / menu / BIOS → BDOS | `JML` far jump, `R10:R11` return pair, preserves DS/SS/ES, clobbers R2–R9, `I=1` | **already relocatable in principle** — but the jump table holds absolute `CS=0` handler addresses and its scratch cells (`0x2F40`) are DS-relative |
| Forth float words → FloatLib | trap word `0xFFF8`–`0xFFFE` → vector 0 → flat trampoline `0x4D24` → `CS=0x3000:0x1060` → `ill_fpu` in the system chapter | register-only ABI (F0=R2:R3, F1=R4:R5, no stack, no DIV); division helpers import BIOS offsets |
| `s>f` / `f>s` / literal builder / `f.` → FloatLib | far-call shims in `forth_float.asm` use linker-imported `i2f`/`u2f`/`f2i` and system return cells | no flat `0x5800`/`0x6000` origins; the flat chapter imports from the system chapter |
| ILL → handler | system chapter `ill_return` uses `ill_save_sp`/`ill_pc_save_bios`; `ill_pc_save_bios` is a BIOS data cell at `CS=0x3000:0x004C` | BIOS/system stay in one `CS=0x3000` segment and access shared cells by chapter offset |
| Boot loader → segments | `flash_boot.sv` copies the flat image, then walks the format-2 chapter table (`seg<<4 + base`, src pair/flag/count) with no hardcoded ranges | the table is the single authority; BIOS is entry id 2 at `CS=0x3000:0`, system is id 6 chunks at `SYS_BASE=0x1000` |

---

## 3. Why we keep getting collisions

There is no linker. The assembler has `.org`, which **rewinds** the address
counter and silently overwrites whatever was emitted there. Fixed blocks are
hand-placed, and every time a routine grows it pushes into the next block's
address. The build has guards, but they are pairwise and after-the-fact.

| # | Mechanism | Concrete evidence |
|---|---|---|
| 1 | **`.org` rewind = silent overwrite** | `tests/forth.test.js:33` ("silently overwrote `interpret_done` — the REPL hung"); `forth_nano.asm:4818` ("grew the interpreter by twenty words … silently overran it"); `forth_nano.asm:1405` (`0x0100` block vs `.org 0x0500`); `tests/segmented.test.js:960` (`gfx_back` ran into the ILL trampoline at `0x4CF4`) |
| 2 | **The working tree is fixing exactly this** | `forth_float.asm:1635` puts the literal trampolines at `0x2D3F` because `waqr_scan` owns `0x2D2F`–`0x2D38`; `forth_nano.asm` moved `bdos_word_call` from `0x18C3` to `0x1FC2` so `word_esstore`'s tail is whole; `scan_number_entry` is pinned at `0x1FF9`. The Phase 0 layout pass also moved `fitdemo`, `sfx_table`, `bios_f14/15` and `ill_pc_save_bios` into free runs (`MEMFIXPLAN.md`, Phase 0). |
| 3 | **Dictionary grows *up* into fixed blocks** | Static data ends at `dict_free=0x3FA3`; the dictionary now starts there. The high header/ring windows sit above the stack, and the showcase/BIOS chapters remain outside DS. `checkImage` checks the chapter entry/count and the relocated header ceiling. |
| 4 | **Return stack grows *down* into everything** | Flat nano puts RP at `0x5800`, only ~144 words above the nano BIOS end and 0 words above the FPU library start — hence `FPU && !D16SEG` is rejected ("the `0x5800` return stack would collide with the library", `make_image.mjs:118`). Historical segmented build had RP at `0x5FF0` with dictionary from `0x5800`: ~300 frames, `1000 deep` overwrote the running word and froze the board (`HARDWARE.md:302`). Both stacks share `0x5800`–`0x5FFF` in the flat map. |
| 5 | **Chapters are staged, not overlaid** | The D16D BIOS (`CS=0x3000:0`) and system chapter (`CS=0x3000:SYS_BASE=0x1000`) are linked as separate relative chapters, staged into deterministic free flat runs, and copied by the format-2 chapter table. The old flat `0x4A00` overlay is gone; only the showcase menu still uses the flat image at `0x4A00` (executed as `CS=0x04A0`). |
| 6 | **Sparse blocks planted over live words** | Showcase menu writes only into `0xFFFF` FILL gaps; `serial-read` once sat at `0x4E42` under the menu and xmodem died on the first SOH (`make_image.mjs:235`, `tests/d16d-image.test.js:71`). PS/2 layout table overwrites are rejected (`deep16_d16d_image.js:210`). |
| 7 | **Non-D16D `D16SEG` is currently invalid** | `checkImage`: `BIOS (5591 words) overruns the stacks`; the browser IDE builder still scatters it without calling `checkImage`. So "segmented" and "valid" are not the same thing today. |
| 8 | **Register clobbers masquerade as memory bugs** | R13 = SP used as a game horizon (`POLEPLAN.md:545`), UART BIOS clobbering R11 lost `r`'s sign (`ADVARCH.md:456`), `put_char` losing R1–R3 corrupted the boot-script cursor (`LAYERPLAN.md:65`), SWI/ILL had to save caller segments (`554a413`). Worth separating from genuine address collisions when triaging. |

Existing guardrails: `tests/forth.test.js` (`.org` overlap), `tests/bdos.test.js`
(kernel must stop before `0x2D4A`), `tests/segmented.test.js` (BIOS block
overlap), `tests/forth-float.test.js` (float blocks land only in free gaps),
`tests/d16d-image.test.js` (showcase vs live words), and
`scripts/make_image.mjs:checkImage` (bounds, out-of-window words, collisions).
They catch a collision only after someone added a new fixed block — they cannot
grow the next block automatically.

---

## 4. Assessment of the proposed split

> FloatLib only needs to be callable from the ILL handler and BDOS is far
> called, so they can all sit in their own (up to 64 K) segments and not
> interfere with Forth.

**Mostly yes, with three corrections.** Every segment is a 64 K-word window,
so there is plenty of room: dense BIOS 3,407 words (`0x0000`–`0x0D4E`) and the
dense system/ILL/FloatLib chapter 3,477 words (`0x1000`–`0x1D94`) share
`CS=0x3000`, BDOS ≈ 2 K words lives at `CS=0x4000`, and all of them fit in the
28 K flat window once staged by the chapter table. The 1 MiB D16SIM build does
not need this; the 24 K/28 K D16nano image does.

1. **BDOS is cleanest.** It is already a far `JML` target with a return pair,
   so callers need no changes. What must change: the absolute addresses in
   `BDOS_JTABLE` (`0x2D59`), the scattered handlers (`0x3FFC`–`0x417C`,
   `0x4400`–`0x49FB`, `0x1F78`), the DS-based scratch cells at `0x2F40`, and
   `bdos_load`'s segment bearing headers. Put them in one contiguous new
   segment (e.g. `CS=0x4000:0x0000..`) and the Forth dictionary can start
   right after `dict_free` instead of skipping to `0x5800`.
2. **FloatLib is register-only and position-independent** and now follows the
   dense system chapter (`f_unpack` `0x11F2`, `fexp32` `0x1955`, `flog32`
   `0x1B89`); `asm/softfloat.asm` uses `SYS_RELATIVE` instead of fixed
   `0x5800`/`0x6000` origins. `s>f`, `f>s`, the literal builder and `f.` use
   far-call shims importing `i2f`/`u2f`/`f2i` and the system return cells from
   the linker.
3. **The return stack cannot be a segment.** Every access is `LD`/`ST` through
   DS (`docol`, `exit`, `>r`, `r>`, `catch`), so it must stay a DS offset window
   below the dictionary — it is already at DS `0x2000`–`0x2FFF`. The data
   stack *is* its own segment (`SS=0x2000`). So "all of them in their own
   segments" holds for BIOS, BDOS, ILL and FloatLib, not for the return stack.

The D16D ILL trampoline at flat `0x4D24` remains the documented vector-0 stub:
it far-jumps to `CS=0x3000:SYS_ILL_HANDLER` (`0x1060`), where the dense system
handler can reach the BIOS division routines by chapter offset. The SWI vector
2 stub `swi_to_bios` far-jumps to `CS=0x3000:0`. The flash loader performs one
table-driven copy pass for the DS, BIOS, system and BDOS destinations.

### Implemented D16D chapter map

| Segment | Physical | Contents |
|---|---|---|
| `CS=0x0000` | `0x00000` | vectors `0..2`, minimal boot kernel (`asm/boot.asm`), flat ILL trampoline `0x4D24`, IRQ handler `0x51A0`, flat-staged showcase `0x4A00` |
| `DS=0x1000` | `0x10000` | system data: shared shell bridge `0xFA00..0xFA2F`, keyboard ring `0xF000`–`0xF085`, high cells `0xFFC0`–`0xFFC1`; no Forth dictionary (Forth private DS is `0x6000`) |
| `SS=0x2000` | `0x20000` | Forth data stack, top `0xF000` |
| `CS=0x5000` / `DS=0x6000` | `0x50000` / `0x60000` | loaded `FORTH.EXE`: code and private data/dictionary (dictionary ceiling `0xFB60`) |
| `CS=0x3000` | `0x30000` | BIOS chapter `0x0000`–`0x0D4E`; dense system chapter `0x1000`–`0x1D94` (`ill_handler` `0x1060`, softfloat `f_unpack` `0x11F2`, `fexp32` `0x1955`, `flog32` `0x1B89`) |
| `CS=0x04A0` | `0x04A00` | D16D showcase menu (flat-staged; header `0x03E4`, entry `0x0334`) |
| `CS=0x4000` | `0x40000` | BDOS entry, jump table and handlers |
| `ES=0xF000` | `0xF0000` | MMIO, echo cell `0xF0064`, boot ROM |
| `CS=0xE000` | `0xE0000` | sound window |

### What implementing it touches

- `asm/forth_nano.asm` (BDOS table/handlers, ILL entry, BIOS base constants,
  `PSRAM_BASE_HI`, `RSTACK_TOP` stays), `asm/softfloat.asm` (ILL return),
  `asm/forth_float.asm` (direct `i2f`/`f2i` sites),
- `scripts/make_image.mjs` / `js/deep16_d16d_image.js` (chapter link, staging,
  format-2 table and `scatterD16SEG`), `rtl/flash/flash_boot.sv` (table-driven
  copy; no hardcoded `0x4A00` windows), `asm/bios.asm`, `asm/ill_block.asm`,
  `asm/bios_abi.inc`, `asm/bios_compat.asm`, `tests/bios-contract.test.js`,
- tests: `tests/bdos.test.js`, `tests/d16d-fpu.test.js` (poisons flat
  `0x5000`–`0x6FFF` to prove the BIOS copy ran), `tests/segmented.test.js`,
  `tests/forth-float.test.js`, `tests/d16d-image.test.js`.
- The assembler has no relocation pass: either assemble each segment with its
  own origin and emit a load map, or keep PC-relative code and relocate only
  the absolute jump tables/scratch-cell references.

The collision policy remains: keep every fixed block in the free window behind
an explicit occupancy test (`checkImage` rejects duplicate writes, chapter
overlaps and staging collisions), never grow a block into a hand-placed
`.org`, and treat `checkImage` failures as hard build errors including in the
browser IDE.
