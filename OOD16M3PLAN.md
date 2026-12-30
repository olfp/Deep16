# OOD16 M3 on-device UI plan

Status: menu shell implemented; hardware validation and the hosted
compile/diagnostic bridge are in progress (2026-12-30).

## Decision: reuse `TED.EXE`

Use the existing `asm/ted.asm` editor as the M3 editor instead of writing a
new gap-buffer/editor. Key-binding changes and TP3 visual polish are deferred.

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

## Implemented TP3-style menu shell

The menu is a resident shell command, `menu` (handler id 13 in
`asm/shell.asm`), rather than a separate app. It therefore stays outside Ted's
`0x7000`/`0x8000` special slot and can launch Ted with the existing startup
block and regain control on Ted's return.

It draws the single-letter menu `E/C/R/S/D/Q/O/W/M/L` and keeps menu state for
the Work file, Main file, and Volume. Work and Main default to
`IF:HELLO.MOD`; Volume defaults to `IF` and toggles between `IF` and `SD`.
Bare filenames are normalized by prefixing the selected volume and appending
`.MOD`.

| Command | Current action |
|---|---|
| `E` | Launch `TED.EXE` through the existing `ted` shell dispatch/startup block. |
| `C` | Print the hosted compile handoff `host: node ood16/board-build.mjs --source <main> --run` and return to the shell prompt. |
| `R` | Run the derived `NNNNNNN2.EXE` for the current Main file. |
| `S` | Print the menu options. |
| `D` | List the selected volume. |
| `Q` | Exit the menu. |
| `O` | Toggle the volume between `IF` and `SD`. |
| `W` | Set the Work filename. |
| `M` | Set the Main filename. |
| `L` | List the Main file. |

Tests: `tests/shell-menu.test.js` passes with `tests/shell-boot.test.js` and
`tests/forth-dict.test.js`. The slice artifacts were rebuilt with the menu
build (`shbin` 9482 words, 5 slices, 52 slices total). Hardware UART/tile
validation is still to be recorded.

## What still needs to be built/checked

1. **Hosted compile/run bridge.** `C` currently prints the host handoff command
   rather than performing an in-band compile, and `R` runs a previously
   derived `.EXE`. Wire the handoff to the hosted `voc` path (see
   `ood16/build-exe.mjs`, `ood16/board-build.mjs`, and `ood16/xmodem.mjs`) so
   the menu can request a compile, receive diagnostics, and run the result.
2. **Error navigation into Ted.** Ted has internal line/seek routines
   (`td_seek_line_fn`, `td_goto`) but no external entry/startup field for
   “position cursor at line/column.” To satisfy the M3 failed-compile flow,
   extend the startup block (e.g. appended line/column cells, keeping the
   existing magic/version) or add a small Ted command to jump to a location.
3. **Buffer limit UX.** Ted's 32 KB char buffer is enough for the current
   fixtures, but `td_insert` silently stops at full and an oversized FAT load
   reports the generic `not a text slice`. Add clear `buffer full` / `source
   too large` status messages. Also add an explicit `ted IF:` save test (load
   is tested; SD save is tested; IF writes use the same BDOS path but should
   be pinned directly).
4. **Hardware serial visibility.** Ted draws cells directly into the
   0xF1000 tile map for speed, bypassing BIOS console writes. Its screen is
   visible on the DVI/tile display but will not appear in `hw-smoke.mjs`'s
   UART transcript. For automated hardware validation either add an optional
   mirror path to Ted's cell writer (or BIOS-console draw path), or validate
   Ted through the tile-map simulator test and inspect the board display.
5. **Menu hardware validation.** Record the board run of `menu` over UART and
   tile display: launch/return through Ted, option display, volume toggle,
   `L`/`D`, and the `R` derived-executable path.
6. **Deferred Emacs additions/polish.** Ted's base keys are already close to
   Emacs, but it has no Meta/ESC prefix, word movement, mark/region,
   kill/yank ring, undo, incremental search, or `C-x` prefix. Defer those
   until the M3 menu/editor loop is useful. Likewise keep Ted's existing
   status-line format unless strict TP3 editor chrome is required.

## Suggested implementation order

1. **Done — fast validation path:** shell `ted IF:HELLO.MOD` edits a `.Mod`
   fixture on the board/simulator, saves, returns, and the host builds/runs
   the result.
2. **Done — menu shell:** `menu` launches `TED.EXE` for `E`, manages
   Work/Main/Volume state, lists/dirs, prints the host compile handoff for
   `C`, and runs the derived `.EXE` for `R`.
3. **In progress — compile/diagnostic loop:** connect the `C`/`R` handoff to
   the hosted build/transfer path, pass diagnostic line/column to Ted, and
   return to the editor there.
4. **Ted hardening:** buffer-limit messages, explicit IF save test, optional
   serial mirror for hardware smoke tests.
5. **Later UI/keymap work:** Emacs extras and any TP3 status-line cosmetic
   adjustments.

## Explicit non-goal for this slice

Do not rewrite the gap buffer, file I/O, video control, or cursor/viewport
logic that Ted already implements. Do not block M3 on Emacs keymap completeness
or exact TP3 pixel/status appearance.
