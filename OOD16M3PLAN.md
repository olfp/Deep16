# OOD16 M3 on-device UI plan

Status: menu shell implemented and hardware-validated over UART; Ted buffer
limits implemented and simulator-verified (board re-flash pending); hosted
compile/diagnostic bridge still in progress (2026-12-30).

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
| Tests | `tests/ted.test.js` covers drawing, status/cursor, PS/2 decoding, editing/saving, scrolling, return and buffer-limit messages; `tests/fat-forth.test.js` covers `ted IF:` load/save, `ted SD:` load/save and shell special-slot launch. |

## Implemented TP3-style menu shell

The menu is a resident shell command, `menu` (handler id 13 in
`asm/shell.asm`), rather than a separate app. It therefore stays outside Ted's
`0x7000`/`0x8000` special slot and can launch Ted with the existing startup
block and regain control on Ted's return. It returns to the workbench after
Ted or a shell command finishes (except `C`, which exits to `shell> ` for the
host handoff).

It draws the single-letter menu `E/C/R/S/D/Q/O/W/M/L` and keeps menu state for
the Work file, Main file, and Volume. Work and Main default to
`IF:HELLO.MOD`; Volume defaults to `IF` and toggles between `IF` and `SD`.
Bare filenames are normalized by prefixing the selected volume and appending
`.MOD`. The derived executable for Main takes the base name (up to 7 chars)
plus `2`, with the shell supplying `.EXE` when run (for example
`IF:HELLO.MOD` → `IF:HELLO2.EXE`).

| Command | Current action |
|---|---|
| `E` | Launch `TED.EXE` for the Work file through the existing `ted` shell dispatch/startup block; redraw menu on return. |
| `C` | Print `compile: <Main>` and `host: node ood16/board-build.mjs --source <Main> --run`, then exit the menu to the `shell> ` prompt. |
| `R` | Run the derived executable for the current Main file (e.g. `HELLO2.EXE`). |
| `S` | Print the current options/volume state (e.g. `options: volume SD`). |
| `D` | List the selected volume. |
| `Q` | Exit the menu and return to the shell prompt. |
| `O` | Toggle the volume between `IF` and `SD`. |
| `W` | Prompt for and set the Work filename. |
| `M` | Prompt for and set the Main filename, then derive its executable name. |
| `L` | List the Main file. |

The on-screen legend currently prints `E edit  C compile  R run  S save  O
options` / `W work  M main  D dir  L list  Q quit`; in this build the actual
handlers are `O` for volume toggle and `S` for printing options/status.

Tests: `tests/shell-menu.test.js` passes with `tests/shell-boot.test.js` and
`tests/forth-dict.test.js`; the full suite passes (`1345` pass, `1` skip,
`0` fail on the Mac). The slice artifacts were rebuilt with the menu build
(`shbin` 9482 words, 5 slices, 52 slices total).

### Hardware validation (2026-12-30)

`menu` validation passed over UART on `/dev/cu.usbserial-101` at `115200`
after flashing slices:

- `SYNC OK`
- `MENU SCREEN OK`
- `DIR IF OK`
- `MAIN NAME OK`
- `VOLUME TOGGLE OK`
- `OPTIONS OK`
- `COMPILE HANDOFF OK`: `C` printed `compile: SD:HELLO.TXT` and
  `host: node ood16/board-build.mjs --source SD:HELLO.TXT --run`, then
  returned to `shell> `.

The flashed menu shell code matches the current tree. The board's IF volume
still carries the pre-Ted-hardening `TED.EXE` because the flash happened
before those Ted edits; the buffer-limit messages are simulator-verified
until the next slice/IF flash.

## Ted buffer-limit hardening

`asm/ted.asm` now reports `buffer full` in the status line when an insertion
would overflow the 32 KB gap buffer, and reports `source too large` instead
of the generic `not a text slice` when a BF or FAT load exceeds the buffer.
`tests/ted.test.js` covers both paths; `tests/fat-forth.test.js` now has an
explicit `ted IF:` load-and-save round trip. Both are simulator-verified;
hardware validation of these messages awaits the next IF flash.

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
3. **Hardware serial visibility.** Ted draws cells directly into the
   0xF1000 tile map for speed, bypassing BIOS console writes. Its screen is
   visible on the DVI/tile display but will not appear in `hw-smoke.mjs`'s
   UART transcript. For automated hardware validation either add an optional
   mirror path to Ted's cell writer (or BIOS-console draw path), or validate
   Ted through the tile-map simulator test and inspect the board display.
4. **Re-flash and hardware-check Ted hardening.** Load the updated
   `TED.EXE` (built after `d334144`) onto the board and verify `buffer full`
   and `source too large` messages on hardware; confirm the menu legend
   matches the intended `S`/`O` actions.
5. **Deferred Emacs additions/polish.** Ted's base keys are already close to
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
   `C`, and runs the derived `.EXE` for `R`; hardware UART validation passed.
3. **Done — Ted hardening (simulator):** buffer-full/source-too-large
   messages and explicit IF save test pass; board re-flash still to be
   recorded.
4. **In progress — compile/diagnostic loop:** connect the `C`/`R` handoff to
   the hosted build/transfer path, pass diagnostic line/column to Ted, and
   return to the editor there.
5. **Later UI/keymap work:** optional serial mirror for Ted hardware smoke
   tests, Emacs extras, and any TP3 status-line cosmetic adjustments.

## Explicit non-goal for this slice

Do not rewrite the gap buffer, file I/O, video control, or cursor/viewport
logic that Ted already implements. Do not block M3 on Emacs keymap completeness
or exact TP3 pixel/status appearance.
