# BIOSGAPS — state of the BIOS separation and what remains

Status: **original findings after syncing `be7404a`; updated after syncing
963b7bd.** Main commit 963b7bd has since landed the segment-relative BIOS
chapter (`asm/bios.asm`, entry offset 0, own data and embedded PS/2 tables),
the `asm/bios_abi.inc` cross-chapter contract, the dense `SYS_RELATIVE` system
chapter at `CS=0x3000:0x1000`, the non-D16D flat compatibility file
(`asm/bios_compat.asm`), and chapter-aware placement in `tests/helpers.js`
(`placeBios`/`placeSys`), the image builders and tests. The ood16 harness now
uses those helpers instead of the flat `0x4A00..` copy. The sections below
record the earlier gap analysis; the remaining ood16 work is the standalone
image/linker ownership and boot/vector story, not making `asm/bios.asm` itself
segment-relative.

Base main `be7404a`; BIOS split landed on main in `afdeaf5`,
with `.include` plumbing in `4676a7e`. This note records what is already
separated and what still blocks treating BIOS as an independent
`CS=0x3000` chapter for ood16.

## 0. Short version

The BIOS is now a separate **source file**:

- `asm/bios.asm` (3,948 lines) owns the BIOS entry/jump table, screen/UART
  console, D16D graphics/sound/keyboard/PS/2 calls, glyph helper and BIOS
  state cells.
- `asm/forth_nano.asm` includes it textually with
  `.include "asm/bios.asm"` (around line 16,757).
- The assembler gained `.include` expansion in `js/deep16_assembler.js`.
  Node callers use `scripts/asm_source.mjs` (`makeIncludeResolver`), wired into
  `tests/helpers.js`, `scripts/make_image.mjs`, `scripts/make_dicts.mjs`,
  `scripts/link_image.mjs`, `scripts/render_tile.mjs`, `tests/dict-harness.js`,
  and the image/linker helpers. The browser IDE supplies an `includeFiles` map
  instead of filesystem access.

That is a **source separation only**. BIOS is still assembled as part of the
flat kernel image at `.org 0x4A00` (or `0xF8000` for non-UART), then copied by
the image loader into `CS=0x3000`. It is not yet independently relocatable or
self-contained, so it is not yet what ood16's own image needs.

## 1. What works today

- `asm/forth_nano.asm` assembles through the include-aware path; the generated
  flat image still has BIOS at the old flat addresses.
- `scripts/make_image.mjs` passes `resolveInclude: makeIncludeResolver(ROOT)` to
  the linker, and the browser IDE passes `includeFiles: { 'asm/bios.asm': ... }`.
- `ood16/run-asm.mjs` uses `tests/helpers.js`'s `assemble()`, which now resolves
  includes by default. Its app-slice boot still works after the sync (the
  merged main also brought ISA revision B; `OPV16.LoadConst` and
  `ood16/stubs/RtStub.asm` were updated to the zero-extended LDI recipe).
- Verified on the synced tree: `IfRoundTrip` (`--if`), `SdRoundTrip` (`--sd`),
  `FilesRoundTrip` (`--slice`), `Hello`, `OutTest`, `ImportOut` and `GcTest`
  all pass after recompiling with the updated voc backend.

## 2. Gaps that remain

### 2.1 BIOS still has a flat origin and flat-base arithmetic

`asm/bios.asm` is not segment-relative:

- It still emits `.org 0x4A00` for `CONSOLE_UART` builds (and `.org 0xF8000`
  otherwise).
- `BIOS_BASE` is `bios_entry`; many internal transfers and the jump table still
  use flat-base deltas such as `LDI bios_unknown - BIOS_BASE` and
  `.word bios_fN - BIOS_BASE`. `bios_entry` is at the flat origin rather than
  an independent chapter's offset 0.
- `scripts/make_image.mjs` still checks `img.biosEntry === BIOS_BASE`
  (`0x4A00`/`0x5600`) and measures `biosWords` from `sym.bios_entry` to the
  window limit.
- `asm/ill_block.asm` is separately assembled with `.org 0x0600`, but its
  cross-chapter constants are still flat copy offsets: `BIOS_BASE = 0x4A00`,
  `ill_pc_save_bios = 0x57DF`, `ill_fpu`, `bios_div16_call`, `bios_sdiv32`.
  `scripts/make_image.mjs` builds the system chapter from `ill_block.asm` plus
  `systemSoftfloat(...)`, which rewrites flat `.org 0x5800`/`0x6000` to
  `0x0E00`/`0x1600`.

Closing this needs a segment-relative BIOS source (entry at offset 0 for
`CS=0x3000`) or relocation-capable chapter link, with a compatibility flat
wrapper if the current Forth image still needs the old layout during the
transition.

### 2.2 BIOS and kernel still share labels and data

The BIOS block still references three labels defined in the kernel part of
`asm/forth_nano.asm`:

| BIOS reference | Kernel definition |
|---|---|
| `utx_lr` | `asm/forth_nano.asm:2529` |
| `gs_active` | `asm/forth_nano.asm:4334` |
| `text_attr` | `asm/forth_nano.asm:4352` |

Conversely, the kernel and its console/PS2 paths refer to many `bios_*` symbols.
Because `.include` is textual, these are all one assembly namespace today; an
independent BIOS assembly fails on these kernel-owned references.

The BIOS state is also placed by flat address in the shared image:

- BIOS cells (`bios_tile_row`, `bios_tile_col`, `bios_out_col`,
  `bios_out_esc`, `bios_csi_*`, PS/2 state, etc.) live at fixed flat offsets
  (around `0x5790`/`0x57DF` in the nano build), not in a chapter-relative data
  layout owned by BIOS.
- The D16SEG BIOS entry switches shadow `DS`/`SS` to the Forth kernel's
  `0x1000`/`0x2000` and stack `0x2F00`; those are Forth-map assumptions, not
  ood16's final map.
- The PS/2 layout tables are overlaid into the BIOS tail by
  `make_ps2map.mjs`/`make_image.mjs`, and tests copy the BIOS ranges explicitly.

Those cells/interfaces must be moved with BIOS (or explicitly owned by a BIOS
data layout) before ood16 can run it in its own image without the Forth kernel.

### 2.3 SWI entry and vector installation still live in the kernel

The SWI vector still points at `swi_to_bios` in `asm/forth_nano.asm` (line
653), which switches `CS` to the BIOS segment and jumps to its entry. BIOS
assumes this bridge already entered it with the shadow bank prepared; there is
no standalone vector stub in `asm/bios.asm` yet. The ILL vector likewise still
routes through the kernel's `0x4D24` trampoline and the flat-offset
`asm/ill_block.asm` described above.

For the standalone ood16 image the boot stub must install the vectors directly
(ILL to `0x3000:0x0600`; SWI to a defined BIOS entry/bridge) without the Forth
kernel's `swi_to_bios` or trampoline.

### 2.4 Image builders, scatters and tests still copy `0x4A00..`

Several layers still know the flat BIOS base:

- `scripts/make_image.mjs`: `chapterTable()` entry `id: 2` is
  `{ seg: 0x3000, base: 0, src: 0x4A00, count: img.words.length - 0x4A00 }`;
  `systemSoftfloat` shifts the FloatLib by `-0x4A00`.
- `js/deep16_d16d_image.js`: `SYS_STAGE_BASE = 0x4A00`, checks
  `biosEntry === 0x4A00`, scatters flat words `0x4A00..last` into
  `0x30000 + (offset - 0x4A00)`, and its chapter table repeats `src: 0x4A00`.
- `tests/segmented.test.js` (`BIOS_LO = 0x4a00`), `tests/ui-d16d.test.js`
  (checks `memory[0x4A00] === image.words[0x4A00]` and the chapter copy),
  `tests/helpers.js`'s `sysBlockImage`/`systemSoftfloat`, and other tests
  explicitly model/copy this flat range.
- `ood16/run-asm.mjs` currently copies flat `0x4a00..0x6fff` into `CS=0x3000`
  and takes `swi_to_bios` from the kernel symbol table. This works for the
  app-slice harness but is not the independent chapter layout ood16 needs.

Note that the non-UART/D16MINI profile still uses a different flat BIOS base
(`0x5600`/`0xF8000`); the split must either keep that compatibility wrapper or
migrate that profile deliberately rather than silently breaking it.

### 2.5 Data/tables and non-code dependencies

A complete BIOS chapter is more than the code range copied to `CS=0x3000`:

- The BIOS owns the console/PS/2/tile state cells, CSI parser cells, UART-ready
  bits, glyph helper and PS/2 layout-data expectations.
- `make_ps2map.mjs` computes layout words that are written into the image's
  BIOS/DS tail; the browser and tests expect those cells at their existing
  locations until the layout is rebuilt around the chapter.
- `scripts/make_flash_assets.mjs`, `scripts/make_dicts.mjs`, `scripts/make_slices.mjs`
  and `scripts/render_tile.mjs` still assume the flat Forth image ranges when
  staging the boot image, dictionary captures, demos and showcase data.

These are data-ownership questions, not just a linker-origin change; they should
be settled together with the `utx_lr`/`gs_active`/`text_attr` move.

## 3. Suggested order to close the gaps

1. **Own the kernel-coupled cells in BIOS.** Move `utx_lr`, `gs_active` and
   `text_attr` into BIOS-owned data (or define explicit symbols/ABI), and
   decide which PS/2/console cells and layout tables belong to the BIOS chapter.
2. **Make `asm/bios.asm` segment-relative.** Assemble it with entry at offset 0
   for `CS=0x3000` (plain offsets instead of `.org 0x4A00`/`BIOS_BASE` deltas),
   keeping a flat compatibility wrapper/transform for the existing Forth image
   while tests migrate.
3. **Decouple the system chapter.** Replace `asm/ill_block.asm`'s hardcoded
   `0x4A00`/`0x57DF`/BIOS-entry constants and `systemSoftfloat`'s `-0x4A00`
   rewrite with BIOS-chapter symbols/offsets.
4. **Update image/scatter/tests.** Change `make_image.mjs`,
   `deep16_d16d_image.js`, `helpers.js`, `segmented`/`ui-d16d` tests and
   `ood16/run-asm.mjs` to place/validate a real `CS=0x3000` BIOS chapter rather
   than copying `0x4A00..`; add a boot test that writes through the BIOS
   console and verifies vector 0/2 reach the chapter.
5. **Standalone ood16 wiring.** Only then point ood16's own boot stub at the
   independent BIOS/ILL chapters and remove the Forth-kernel-dependent
   `swi_to_bios`/flat-copy app-slice scaffolding (or keep app-slice as a
   development-only harness).
