# TODO

Working document. Completed items stay here for history; new items are at the
bottom.

## Done

- [x] **BDOS core plus loadable full chapter** — this change.
  The boot image stages only entry/dispatch, `bdos_read_slice`, `slice_read`,
  SPI and abort helpers (four windows, 13 header entries instead of 18).
  `bd` in essentials reads the SYSTEM `bdos` slice at 2 after the editor
  source is consumed and copies the full chapter over `0x4000`. BDOS growth
  no longer consumes flash-header entries.
- [x] **Games load their own tile art** — `4653bb6`, follow-up.
  The removed boot menu used to copy the slice's pack at 0x1000 into the tile
  bank. Pac-Man, Flappy and Frogger now copy their own pack at entry; `run`
  stays a plain slice runner. `call-far` passes R9=0 so Flappy starts in
  play mode.
- [x] **`free` prints instead of pushing a double** — `5228e5a`.
  `free` now prints `unused` and leaves the stack alone; `unused` remains the
  value-returning word.
- [x] **Remove the start menu and boot to Forth** — `5228e5a`.
  The kernel no longer enters the showcase menu at reset; `gfx` was removed.
  Games are started with `run <name>`.
- [x] **`dir` shows slice types as text** — `5228e5a`.
  `TEXT`, `BINARY`, `ULAW`, `SCREEN`, etc.
- [x] **`run <name>` for binary/game slices** — `5228e5a`.
  `run flappy`, `run pacman`, `run editor`; `nedit` remains.
- [x] **`load <name>` for Forth source slices** — `5228e5a`.
  `load editor`, `load essentials`, `load hello`.
- [x] **Drop the obsolete PSRAM boot-script test** — `5228e5a`.
  The archived flat/PSRAM path is no longer the working build.
- [x] **Where is `echo_flag`, and do we need it?** — investigated.
  It is `ES:0x0064`, used by `echo`/`echo?`, keyboard input echo, and the UART
  mirror bit 7. Keep it; see the new bit-7 item below.
- [x] **Image gaps** — investigated.
  The remaining gaps are between fixed `.org` BIOS/BDOS/FPU blocks and are
  flat `CS=0` code, not dictionary space; reclaiming them is not worth the
  relocation risk. Details are in `TODOPLAN.md`.

## Open

- [x] **Slice loading/compiling is noticeably slower.**
  `screen` now hands a whole slice to the kernel's `evaluate-slice`, one
  native call per slice instead of one `evaluate` copy per line. With LILA's
  whole-line comments dropped from the device slice (70-slice image), the
  same measurements are: boot 10.9 M -> 7.2 M steps, essentials 3.3 M ->
  1.5 M, edit 4.7 M -> 3.1 M, LILA 13.6 M -> 8.7 M. The remaining cost is
  the interpreter/compiler itself; a precompiled dictionary is the next
  order of magnitude.
- [x] **Save/load precompiled dictionaries/wordlists.**
  Phases 1–3 are in `COMPFORTH.md` §12: a host-generated `boot-dict` DICT
  chain ships in the slice image and boots in ~4.1 M steps against ~10.1 M
  from source. `dict-copy` streams slices straight into the dictionary with
  `cf-burst`, and `s" name" save-dict` captures the running dictionary as a
  new profile chain. Module deltas (`gfx-dict`, `sd-dict`, `lila-dict`) and
  snapshot GC remain. The `dict` loader object and `boot-loaded` guard stay
  in the boot path; a missing or stale snapshot is silent and falls back to
  source.
- [ ] **Slice-DOS commands.**
  Add user-facing new/delete/copy/rename/size commands over the existing
  `dir-add`/`dir-remove`/`slice-create`/`slice-flush` machinery.
- [ ] **Archive format 1.**
  Format 2 is now required for chapter/header staging; keep format 1 only as
  the legacy flat/BIOS path until no release needs it, then archive it.

## New entries found during the quick-win pass

- [ ] **`echo` must preserve the serial-mirror bit.**
  `word_echo` stores the whole `ES:0x0064` cell, so calling `echo` while the
  UART mirror is on clears bit 7. Either preserve bit 7 in `echo` or split the
  keyboard-echo and serial-mirror flags into documented bits.
- [ ] **Remove the dead showcase BIOS entry/showcase block.**
  The boot menu and `gfx` Command are gone. The BIOS `gfx` function and the
  baked showcase menu block are now unreachable; remove them or explicitly
  document them as a future standalone renderer.
- [ ] **`games.fth` is now a no-op slice.**
  Decide whether to keep it as a compatibility stub for older boot scripts,
  remove it from the directory, or make it the place for game-specific helpers.
- [x] **Assembler `include` directive** (`NEXT.md`).
  Preprocess another source file at the current point so `forth.asm` no longer
  has to cut its own source. Implemented with recursive `.include`, resolver
  plumbing and include-path tests; the BIOS source split uses it.
- [x] **Factor the BIOS out of `forth_nano.asm`** (`NEXT.md`).
  Move `bios_entry` and the BIOS dispatch into `asm/bios.asm` and pull it in
  with the assembler include. The assembled kernel/BIOS image is unchanged.
- [ ] **Keep the catalog `text-attr` literal in sync.**
  `screens/flash/essentials.fth` now uses `0x3C18`; the test pins it to the
  kernel symbol. Consider generating the constant from the linker output
  rather than maintaining a literal.
- [ ] **Docs still describe the boot menu and the `gfx` command.**
  `README.md`, `TILESIM.md` (type `gfx`), `FORTH.md`, `USERFLASH.md`,
  `EDITPLAN.md`, `POLEPLAN.md`, `TILE256B.md`, `MEMMAP.md`, `MEMLAYOUT.md`,
  `PS2LAYOUT.md`, `PS2PLAN.md` and `MEMFIXPLAN.md` still point at the removed
  menu or at `s" games" need` / `game-run`. Update the hand-written docs;
  `openwiki/` regenerates on its own.

## New entries by the user
- [x] **A Forth word to hide all sprites, run on reset** — `2ffca2b`.
  `sprites-off` clears all 64 OAM descriptors (128 words); the boot path runs
  the same clear, so a reset no longer leaves the Frogger sprite visible.
- [x] **`dir` reports a stack underflow after a game** — `2ffca2b`.
  The games use R13/SP as scratch. `call-far` now parks and restores SP with
  `>IN`, `TIB` and the PSW.
- [ ] **Games need to clean up after themselves: sprites-off, clear screen, ???**
