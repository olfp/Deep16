# Archived plans, design notes and retired code

Plans and design documents that are **finished or superseded**, plus retired
front-end code. Nothing here is a live plan; the current inventory is the
"Pläne und Revisionsdokumente im Repo-Root" section of [`../STATUS.md`](../STATUS.md).
Files are kept for their history and measurements, not because work is still
pending.

Moved here 2026-10-30.

| file | was | why archived |
|---|---|---|
| `AUDIOPLAN.md` | on-die sigma-delta sound: register map, analogue side, FIFO vs timer pacing | superseded by `SOFTPCM.md` (I2S) and `ADVARCH.md` §4 (implemented I2S) |
| `DVI720check.md` | 720p DVI bring-up checklist | resolved 2026-10-26; the tile build runs 1280×720@60 |
| `SERPLAN.md` | serial source loader into DeepForth | abandoned and removed from the code; the keyboard button replaced it |
| `PLANPSRAM.md` | PSRAM backing store for the full 2²⁰-word space | implemented; the board boots the kernel from PSRAM |
| `FLASHPLAN.md` | Forth block store on the config flash (MSPI) | storage half superseded by `ADVARCH.md` |
| `ILLTRAP.md` | ILL trap redesign, `SMV ARy, Rx`, `NIO` | implemented in the D16nano core3 and all cores |
| `VERILOG.md` | third core: Verilog → Verilator + Emscripten | core built, selectable in the IDE, tested and in the book; `doc/Deep16-RTL.md` is the living reference |
| `deep16_project_summary.md` | early IDE status document ("PRODUCTION READY") | outdated; see the "State of the project" section of `README.md` |

To revive one, move it back to the repo root and re-add it to the STATUS
inventory; the archive is not built, linked or tested by the current tree -
except `archive/frontend-serial-text/js/deep16_terminal.js`, which the UART
kernel tests load through `tests/helpers.js`, and `archive/forth.asm`, which
the legacy image and kernel regressions load explicitly.

Moved here 2026-11-16.

| directory | was | why archived |
|---|---|---|
| `frontend-serial-text/` | the IDE's serial (UART terminal) and text-screen front end: `js/deep16_terminal.js` and the two tests that belonged to it | the front end is tiles-only now: the FiT tile graphics screen is the one supported display. The retired standalone UART kernel (`archive/forth.asm` with `CONSOLE_UART`) is still tested - `tests/helpers.js` loads the archived terminal model as the host-side decoder for those tests |

Moved here 2026-11-17.

| file | was | why archived |
|---|---|---|
| `forth.asm` | `asm/forth.asm`, the former standalone D16MINI UART kernel | superseded by the canonical `asm/forth_nano.asm`. `asm/forth.asm` is now a compatibility symlink to that kernel; the legacy image and regression tests deliberately use this archived copy |

Moved here 2026-11-30.

| directory | was | why archived |
|---|---|---|
| `lila-host/` | the gforth host prototype of LILA: the whole language — functions, closures, `local`, metatables, the library, iteration — in Forth on gforth (`lila/*.fs`, `lila/test.lila`, `lila/examples/`, `lila/README.md`) | the on-device profile in `lila/native/lila-native.fth` is the reference implementation now. The prototype is not built and not tested any more. It is the design reference for the parts the device does not have yet, and it is where the five gaps the device closed last were found: the boolean literals, the semicolon, the `elseif` chain, the string comparison and `length()`. `lila/VIOLATIONS.md` stays where it is: it records what the DeepForth kernel cannot do, not what the host did |

Moved here 2026-12-17.

| directory | was | why archived |
|---|---|---|
| `fitdemo/` | the retired built-in FiT tile-and-sprite demo: its kernel block (`h_fitdemo`/`word_fitdemo` and tables), `tests/fitdemo.test.js`, and the IF asset file `FITDEMO.BIN` | outdated demo; removed from `asm/forth_nano.asm` and the IF volume. The shared flash graphics blob driving the console and tile engine stays in `js/deep16_flash_assets.js` |

Moved here 2026-12-15.

| file | was | why archived |
|---|---|---|
| `BIOSKBDPLAN.md` | PS/2 setup in the BIOS | implemented (2026-12-05) |
| `DEVIPLAN.md` | device specifiers for the slice tools | implemented (2026-12-08) |
| `FATPLAN.md` | FAT32 filesystem in the BDOS | implemented (2026-12-06) |
| `FPUEMUPLAN.md` | FPU emulation via ILL | P0–P4 implemented, including D16D, plus the Forth surface |
| `FORTHASM.md` | Forth assembler | implemented as the loadable `asm` slice |
| `OAMPLAN.md` | 64 OAM descriptors and 8 palette sets | implemented and board-verified (2026-11-02) |
| `SERIALERR.md` | serial error investigation | fixed (2026-11-25) |
| `SYNC_NOTE.md` | BIOS/BDOS refactor sync note | refactor landed |
| `TILESIM.md` | FiT graphics in the simulation | superseded by `TILESIM-IMPL.md` |
| `TILE256.md` | BSRAM budget and 256-tile plan | route implemented; superseded by `TILE256B.md` |
| `TILE256B.md` | 256 tiles and sprite bank | implemented |
| `TYPEPLAN.md` | three-cell tagged values for LILA | implemented (4 Nov 2026) |
