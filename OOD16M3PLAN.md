# OOD16 M3 on-device UI plan

Status: research/planning note, 2026-12-19.

## Decision: reuse `TED.EXE`

Use the existing `asm/ted.asm` editor as the M3 editor instead of writing a
new gap-buffer/editor. Key-binding changes and TP3 visual polish are deferred.
The remaining M3 work is a thin TP3-style menu/launcher around Ted, plus the
compile/run/diagnostic bridge.

Evidence gathered from the current tree:

| Area | What already exists in `asm/ted.asm` / `TED.EXE` |
|---|---|
| Shipped build | Built by `buildTed()` in `scripts/make_showcase.mjs`, packaged as `IF:TED.EXE` (attribute `0xE0`: archive/special/resident). |
| Launch | Native shell `ted [name]` (`sh_cmd_ted` in `asm/shell.asm`) writes the startup block at `DS:0x2F00` (`magic 0x2ED7`, device, flags, length, 8.3 name), loads `TED.EXE` into the special app slot, and returns via saved `R10:R11`. |
| Memory | Special slot `CS=0x7000`, private `DS=SS=0x8000`; 32 KB gap buffer at `DS:0x4000–0xBFFF`, stack top `0xD000`, code/data at `0x0000–0x0EE4`. That slot fits ood16's `0x9000` code / `0xA000` workspace / `0xB000` spare / `0xC000` target / `0xD000` data map without overlap. |
| Storage | Loads/saves BF TEXT chains (BDOS 8/11), SD FAT32 files, and IF FAT12 files. `ted IF:NAME.TXT` and `ted SD:NAME.TXT` create on first save; `.MOD` is just another 8.3 name (the shell passes the exact name to the startup block). |
| Screen | 80 × 23 text area plus row 23 status (`ted <name> [*] Lnnnn:nnnn <message>`), reverse-video cursor, horizontal/vertical scrolling, dirty-row redraw, pair-7 status colours, full video-state reset on entry/exit (`SWI 25`). |
| Keys (already Emacs-like) | `C-f/b/p/n/a/e` left/right/up/down/home/end, `C-d` delete, Backspace/DEL, Enter, printable insert, `C-o` open/name prompt, `C-s` save, `C-q` quit (with dirty warning). PS/2 arrows/Home/End already deliver those same control codes through the BIOS layout decoder. |
| Tests | `tests/ted.test.js` covers drawing, status/cursor, PS/2 decoding, editing/saving, scrolling and return; `tests/fat-forth.test.js` covers `ted IF:` load and `ted SD:` load/save plus shell special-slot launch. Current run: 12/12 `tests/ted.test.js` pass. |

## What still needs to be built/checked

1. **TP3-style menu wrapper.** Ted is a full-screen editor app, not the TP3
   menu/IDE. Add a thin menu (probably as a native shell mode/command or a
   small special/active-slot app) that shows the TP3 single-letter command
   screen (`E/C/R/S/D/Q/O/W/M/L`), holds work/main names and volume, and
   launches `TED.EXE` with the existing startup block for `E`. Ted already
   returns to its caller through `R10:R11`, so the menu regains control; the
   menu must live outside Ted's `0x7000`/`0x8000` special slot.
2. **Compile/run bridge.** `C`/`R` need to hand the `.Mod` source to the hosted
   compiler path (or transfer/compile step) and show its result. Ted itself
   has no compiler interaction. Existing `ood16/build-exe.mjs` and
   `ood16/xmodem.mjs` remain the host side.
3. **Error navigation into Ted.** Ted has internal line/seek routines
   (`td_seek_line_fn`, `td_goto`) but no external entry/startup field for
   “position cursor at line/column.” To satisfy the M3 failed-compile flow,
   extend the startup block (e.g. appended line/column cells, keeping the
   existing magic/version) or add a small Ted command to jump to a location.
4. **Buffer limit UX.** Ted's 32 KB char buffer is enough for the current
   fixtures, but `td_insert` silently stops at full and an oversized FAT load
   reports the generic `not a text slice`. Add clear `buffer full` / `source
   too large` status messages. Also add an explicit `ted IF:` save test (load
   is tested; SD save is tested; IF writes use the same BDOS path but should
   be pinned directly).
5. **Filename behavior.** The shell/menu should pass `.MOD` explicitly
   (`ted IF:HELLO.MOD`); Ted's FAT lookup uses the literal 8.3 name and does
   not append an extension.
6. **Hardware serial visibility.** Ted draws cells directly into the
   0xF1000 tile map for speed, bypassing BIOS console writes. Its screen is
   visible on the DVI/tile display but will not appear in `hw-smoke.mjs`'s
   UART transcript. For automated hardware validation either add an optional
   mirror path to Ted's cell writer (or BIOS-console draw path), or validate
   Ted through the tile-map simulator test and inspect the board display.
7. **Deferred Emacs additions/polish.** Ted's base keys are already close to
   Emacs, but it has no Meta/ESC prefix, word movement, mark/region,
   kill/yank ring, undo, incremental search, or `C-x` prefix. Defer those
   until the M3 menu/editor loop is useful. Likewise keep Ted's existing
   status-line format unless strict TP3 editor chrome is required.

## Suggested implementation order

1. **Fast validation path:** use existing shell `ted IF:HELLO.MOD` to edit a
   `.Mod` fixture on the board/simulator, save, return, transfer/build host
   `.EXE`, and run via the shell. This needs no editor code changes.
2. **Menu shell:** add a minimal TP3 menu launcher that invokes `TED.EXE` for
   `E`, handles `W/M/L/D/Q`, and restores the menu on Ted's return.
3. **Compile/diagnostic loop:** connect `C/R` to the hosted build/transfer
   path, pass diagnostic line/column to Ted, and return to the editor there.
4. **Ted hardening:** buffer-limit messages, explicit IF save test, optional
   serial mirror for hardware smoke tests.
5. **Later UI/keymap work:** Emacs extras and any TP3 status-line cosmetic
   adjustments.

## Explicit non-goal for this slice

Do not rewrite the gap buffer, file I/O, video control, or cursor/viewport
logic that Ted already implements. Do not block M3 on Emacs keymap completeness
or exact TP3 pixel/status appearance.
