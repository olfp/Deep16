# OOD16 M3 on-device UI plan

Status: planning note, 2026-12-19.

This is the UI/editor plan for M3 — the on-device workflow while the ood16
compiler remains hosted. It keeps the **Turbo Pascal 3.0** screen model and
menu feel as the visual/interaction baseline, but replaces TP3's WordStar
editor binding set with **Emacs-style bindings**. Nothing else about the TP3
model changes.

Reference points:

- TP3 main-menu layout and single-letter commands as reproduced by
  Lawrence Kesteloot's Turbo Pascal demo (`IDE.js`, `printMenu` /
  `_interpretCommand`), and the TP3 Reference Manual chapters on the menu and
  editor.
- Emacs control/meta model (`C-` = control code, `M-` = ESC prefix when a
  dedicated Meta key is unavailable). The D16D PS/2 decoder already maps the
  arrow/Home/End keys to the same control codes Emacs uses (`C-B`, `C-F`,
  `C-P`, `C-N`, `C-A`, `C-E`), so those keys work as natural aliases.
- Existing ood16 M3 host tooling: `ood16/xmodem.mjs`, `ood16/build-exe.mjs`,
  `ood16/hw-smoke.mjs`, and BDOS FAT/slice services.

## 1. Non-negotiable TP3 look and feel

These stay with the original TP3 model:

- **Full-screen text UI on the 80 × 24 tile console.** No windows, popups,
  drop-downs, icons, mouse dependency, function-key strip, or syntax colours.
- **TP3 main menu.** One screen, plain tile text, highlighted single-letter
  command keys, and a `>` command prompt at the bottom. No menus within menus.
- **Single work file + optional main file.** The menu displays drive,
  directory, work file and main file; selecting a file uses a one-line prompt.
- **Single-letter commands**: `E`dit, `C`ompile, `R`un, `S`ave, `D`ir,
  `W` work file, `M` main file, `L` logged drive/volume, `Q`uit, `O`ptions.
  Commands are immediate after one letter; unknown letters prompt/redraw as in
  TP3. No `F1 Help`/`F2 Save` bar.
- **TP3 editor shape.** Full-screen text area, the original-style one-line
  status line, a single-line prompt/message area, cursor as the visible text
  cursor, and the same modest feedback style. The editor owns the whole screen
  while active and returns to the TP3 menu on exit.
- **TP3 compile/run workflow.** `C` compiles the main file (or work file when
  no main file is set). On a failed compile the diagnostic is shown in the
  familiar short TP3 style, and a key returns to the editor with the cursor on
  the reported line/column. `R` runs after compile (or compiles then runs as
  configured by `O`). `S` saves the work file.
- **Single-letter prompts.** Save/work/main/options prompts are one-line
  prompts, not dialog boxes. `Esc` cancels a prompt and returns to the menu.

## 2. Main menu target screen

```text
Logged drive: IF
Active directory: \

Work file: HELLO.MOD
Main file:

Edit     Compile  Run   Save
Dir      Quit compiler Options

Text: 0 bytes
Free: 12288 bytes

>
```

Rules:

- Highlight the command letters (`L A W M E C R S D Q O`) with the console
  attribute used for TP3 emphasis; do not add colour themes.
- `Logged drive` / `Active directory` map onto the board's available volumes
  (`IF:`, `SD:`, `BF:`), displaying the same field order and wording as TP3.
- `Text:` / `Free:` report the current source buffer size and free workspace.
- Invalid input redraws the menu or prints a one-line TP3-style message and
  re-prompts at `>`.
- The menu is rebuilt from state after returning from `E`, `C`, `D`, or an
  aborted prompt.

## 3. Editor screen

- One shared full-screen editor for the work file; no multiple buffers, split
  windows, or tabs.
- The TP3 status line stays at its original position with its original fields
  (at minimum line, column, insert/overwrite state, auto-indent, and the
  active file/message). It is updated after editing commands, not on a timer.
- Text occupies the rest of the 80 × 24 tile screen. The last line is reserved
  for prompts, search/error messages and minibuffer-style input; writing never
  wraps into the status/prompt line.
- The cursor is visible at the editing point. Redraw only what changed (dirty
  rows/cells) for typing and single-step movement; full redraw on `C-l` and
  editor entry.
- TP3 options that remain in `O`: insert/overwrite default, auto-indent,
  tab width/display, compiler mode/options. `Esc` or `Q` cancels the options
  prompt.
- Leaving the editor uses `C-x C-c` (Emacs exit prefix); if the buffer is
  modified, the original TP3-style save/discard prompt is shown before
  returning to the menu.

## 4. Emacs-style key bindings

Only the editor binding set changes from TP3's WordStar commands. TP3 menu
commands and visual behaviour stay as above.

### Input model

- `C-` keys are the ASCII control codes the PS/2 decoder already delivers
  (`C-a` = 0x01 … `C-z` = 0x1A).
- `M-` (Meta) is `Esc` followed by the key, so every Emacs binding works from
  the BIOS/PS/2 and serial input paths without requiring a separate Meta key.
  `Esc` alone cancels a prompt/prefix and is not inserted as text.
- The PS/2 arrow/Home/End decoding already equals `C-B/F/P/N/A/E`; keep those
  as aliases. Page movement is available as `C-v` / `M-v` (and Page Up/Down if
  the keyboard/front-end provides them).
- Prefix keys (`C-x`, `C-u`, search mode) show their pending state on the
  prompt line and can always be cancelled with `C-g`.

### Core map (M3 required subset)

| Keys | Emacs meaning |
|---|---|
| `C-f` / `C-b` | forward / backward character |
| `C-p` / `C-n` | previous / next line |
| `C-a` / `C-e` | beginning / end of line |
| `M-f` / `M-b` | forward / backward word |
| `M-<` / `M->` | beginning / end of buffer |
| `C-v` / `M-v` | page down / page up |
| `C-l` | recenter / redraw the screen |
| `C-d` | delete character under cursor |
| `Backspace` / `C-h` | delete character before cursor |
| `C-k` | kill to end of line (repeated `C-k` joins/kills newline) |
| `C-y` | yank last kill into the buffer |
| `M-d` / `M-Backspace` | kill next / previous word |
| `C-o` | open a new line without moving the cursor |
| `C-t` | transpose characters |
| `C-SPC` | set mark (start region) |
| `C-w` / `M-w` | kill / copy region |
| `C-x C-x` | exchange point and mark |
| `C-g` | cancel current prefix/prompt/search and return to the text point |
| `C-_` or `C-x u` | undo last edit |
| `C-s` / `C-r` | incremental search forward / backward |
| `C-x C-s` | save work file (same action as menu `S`) |
| `C-x C-w` | write work-file under a prompted name |
| `C-x C-c` | leave editor for the TP3 menu |

Notes:

- A small kill ring (last few kills) is enough; `M-y` can be deferred to M4
  or added once the basic yank path is stable.
- `C-s` search is incremental within the gap buffer, with `C-g` restoring the
  starting point and `RET` accepting; no regex or replacement dialog in the
  first slice.
- Tab is insertion/indent, not a command; `C-i` reaches the same path.
- No Emacs `M-x` command-by-name prompt, multiple frames, explicit window
  splits, or Lisp customisation: the editor remains the one-buffer TP3 screen.

## 5. Editing and diagnostic flow

1. Boot/return to the TP3 main menu; `W` prompts for a work file if none.
2. `E` enters the editor at the work file.
3. Edit using the Emacs map. Movement, insert, delete, kill/yank, region,
   undo and search all operate on one gap buffer and the single undo stack.
4. `C-x C-c` returns to the menu; the status line/menu shows bytes and free
   workspace.
5. `C` compiles the main file (or work file). The host-side compiler path is
   the M3 bridge already prepared by `build-exe.mjs` / serial transfer; the
   device UI only displays the diagnostic and requests the next action.
6. On failure, show the diagnostic line and mark the editor location; the next
   key returns to the editor at that line/column. Fixing the fault and `C`/`R`
   repeats without leaving the device except for the transfer step.
7. `R` compiles if needed and runs the resulting `.EXE`; return to the TP3
   menu when the program exits.

## 6. Memory and rendering constraints

- Editor state lives in the M3 workspace segment and uses the existing
  compiler-shaped gap buffer model (`OOD16MEM.md`: `0xA000` workspace,
  `0xB000` spare). Keep text, line index, undo entries and kill ring bounded
  and report `Free:` from the same accounting that limits insertion.
- Do not allocate a second full 80 × 24 shadow screen if it can be avoided:
  the tile map is already readable, or keep a compact dirty-row/owned-cell
  model. The editor redraws the status line and changed rows only.
- Every screen write goes through the BIOS console calls so the same UI works
  on the tile screen and the serial mirror; every key comes through the BIOS
  getch path so hardware and simulator share the map.
- Keep the interactive redraw budget small enough for typematic-key use at
  13.5 MHz; no full-screen scroll for normal typing.

## 7. Simulator and hardware validation plan

Add simulator fixtures before board-only debugging:

- Boot to the main menu and assert exact TP3 field labels/order, `>` prompt,
  single-letter command dispatch and invalid-key recovery.
- Open `E`, run through each required Emacs binding, including `Esc`-prefix
  `M-f`/`M-b`/`M-d`/`M-<`/`M->`, `C-SPC`/`C-w`/`C-y`, `C-_` undo, `C-g`
  cancellation, and `C-x C-s` / `C-x C-c` save/exit paths.
- Verify arrow/Home/End PS/2 aliases produce the expected movement; verify no
  dependence on F-keys.
- Drive a deliberate syntax error through `C`/compile and assert the
  diagnostic is visible and the editor returns to the right line/column.
- Fill the buffer to its bound and assert `Free:` accounting, no overflow into
  status/prompt rows, and bounded redraw.
- Serial-transfer path (`.Mod` source / emitted `.asm`) and the existing
  `ood16/hw-smoke.mjs` remain the host-side M3 acceptance harness; add an
  on-device screen transcript check to the hardware runbook once the UI
  exists.

## 8. Implementation order

1. **UI shell**: TP3 menu layout, commands `L A W M E C R S D Q O`, one-line
   prompts, screen helpers on BIOS f2/f4.
2. **Editor core**: gap buffer, line/column cursor, status line, typing,
   insert/overwrite, basic movement (`C-f/b/p/n/a/e` + arrows), delete,
   newline/auto-indent.
3. **Emacs layer**: `Esc` Meta prefix, word movement/kills, kill/yank,
   open-line, transpose, region/mark, undo, `C-g`.
4. **TP3 workflow**: file open/save (`W`/`S`/`C-x C-s`/`C-x C-w`), directory
   (`D`), compile diagnostics + return-to-error (`C`), run (`R`), options `O`,
   quit `Q`.
5. **Search and polish**: incremental `C-s`/`C-r`, snapshot/redraw budget,
   hardware transcript/runbook update.

Explicitly out of the first M3 slice: TP3 WordStar key aliases, syntax
highlighting, multiple windows/buffers, mouse support, colour themes, and an
`M-x` command language.
