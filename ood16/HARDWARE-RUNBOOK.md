# ood16 hardware smoke runbook — Tang Nano 9K / D16D

This is the host-side checklist for validating the M2 ood16 `.EXE` set on the
board. The board's tile screen remains the primary console; the UART is also
accepted as a second input stream by the resident shell, and the first UART
byte enables BIOS serial mirror bit 6 so the host gets the shell and `.EXE`
transcript.

## 1. What you need

- Tang Nano 9K board connected over USB serial/JTAG and powered.
- macOS: `openFPGALoader` installed, Node.js, and the board serial port
  (typically `/dev/cu.usbserial-*` or `/dev/cu.usbmodem*`; list with
  `ls /dev/cu.*`).
- Linux equivalent: `/dev/ttyUSB0` or `/dev/ttyACM0` (the scripts detect
  `stty -F` vs `-f` for you).
- Repo checkout on branch `ood16-investigation`, synced with `origin`.
- Host `voc` compiler (see section 2) to build `.Mod` files into shell `.EXE`s.
- Optional SD card in the board's slot, formatted FAT32 at the root, for the
  `--sd` tests. `SDWORK.EXE` creates/deletes its own file. `SDCOPY.EXE` expects
  two source files in the root:
  - `HELLO.TXT` — 5 bytes (`hello
`, matching the simulator fixture)
  - `BIG.BIN` — 1500 bytes with bytes `A`..`Z` repeating
    (`for i in range(1500): bytes([0x41 + i % 26])`)

## 2. Host compiler on the MacBook (`voc`)

`ood16/build-exe.mjs` compiles `.Mod` sources on the host; the board does not
run the compiler. On macOS, build the `deep16` fork of `voc` natively rather
than copying the Linux ELF binary. The compiler is a cross-compiler: a native
arm64 `voc` emits the same Deep16 `.asm`/`.EXE` bytes as the Linux build.

One-time setup (requires Xcode Command Line Tools, `make`, and `git`):

```sh
xcode-select --install

git clone -b deep16 https://github.com/olfp/compiler.git ~/voc-ood16
cd ~/voc-ood16
make
```

The `deep16` branch is pinned at commit `01e6ef3c`. `make` builds the compiler
and the local installation image at `~/voc-ood16/install/bin/voc`, which is the
default path used by `ood16/build-exe.mjs`. Full `make` may fail late in
unrelated bootstrap confidence tests (`sourcechanges`/`extTools.c`) on macOS;
the compiler and install image are already built at that point. For a
compiler-only build, run `make compiler` (it writes `~/voc-ood16/voc`); then
either copy or symlink that binary to `~/voc-ood16/install/bin/voc`, or pass
`--voc ~/voc-ood16/voc` / set `VOC=~/voc-ood16/voc`.

Verify the toolchain before trusting new builds:

```sh
node ood16/check-voc.mjs
```

It resolves the compiler from `--voc`, `VOC`,
`~/voc-ood16/install/bin/voc`, then `~/voc-ood16/voc`; rebuilds
`ood16/fixtures/M2Test.Mod`; and compares the result byte-for-byte with the
committed `ood16/exe/M2TEST.EXE`. A good toolchain prints `PASS`; a mismatch
reports sizes and the first differing byte. Use `--out FILE` to keep the
rebuilt `.EXE` for inspection, `--voc PATH` to select a compiler, or
`--fixture FILE --exe FILE` to check another fixture/artifact pair. If the
check fails, fix the compiler/fork rather than updating the committed `.EXE`
blindly.

Build a program and deploy it to the board from the MacBook:

```sh
node ood16/build-exe.mjs path/to/MyProgram.Mod
# writes ood16/exe/<NAME>.EXE according to build-exe.mjs naming
npm run flash:slices
```

`flash:slices` rebuilds the slice/IF images (including every
`ood16/exe/*.EXE`) and writes only the changed IF prefix at `0x0E0000`.

## 3. Build and flash

From the repo on the MacBook:

```sh
git fetch origin
git checkout ood16-investigation
git pull --ff-only
npm run flash:image
```

`flash:image` rebuilds `artifacts/image/image.flash.bin` with the D16D board
defines, writes it at config-flash `0x080000`, then runs `scripts/flash_slices.sh`
to write the slice pool at `0x0A0000` and the generated IF volume at `0x0E0000`.
Power-cycle the board after it finishes. If the FPGA bitstream itself changed,
use `npm run synth:tile && npm run flash:tile` instead (it does a full image +
slices + bitstream write).

The IF volume is built by `scripts/make_dicts.mjs` and includes every
`ood16/exe/*.EXE`; verify locally if needed:

```sh
node scripts/make_dicts.mjs
ls -lh artifacts/image/if.bin
```

## 4. Run the host smoke runner

At the tile screen the board should be at the resident `shell> ` prompt. Then:

```sh
# Core set: diagnostic output, BF files, Strings, M2TEST and the four traps.
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-XXXX --log hw-smoke.log

# Also run the SD tests (requires the FAT32 card and fixture files above).
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-XXXX --sd --log hw-smoke-sd.log
```

Useful options:

| Option | Meaning |
|---|---|
| `--port <device>` | Serial port device (required) |
| `--baud 115200` | Baud rate (default `115200`) |
| `--sync-timeout 20` | Seconds to keep sending CR until `shell> ` appears |
| `--timeout 20` | Per-command timeout in seconds |
| `--sd` / `--all` | Include `SDWORK` and `SDCOPY` |
| `--only HELLO,TRAPNIL` | Run just the named tests |
| `--keep-going` | Continue after a failure instead of stopping |
| `--log <file>` | Write the raw serial transcript |
| `--list` | Print all tests and expected markers without opening a port |

The runner sends blank CRs until the shell prompt is mirrored, then sends each
command one at a time and waits for both its expected marker and the next
`shell> `. A pass prints `PASS <NAME>` on stderr; a failure prints `FAIL
<NAME>` with the last part of that command's output and exits non-zero. The
raw board output is echoed to stdout and saved with `--log`.

## 5. Expected markers

| Test | Expected marker |
|---|---|
| `HELLO` | `hello from ood16` |
| `CONTROL` | `CONTROL` followed directly by the `shell> ` prompt |
| `OUTTEST` | `hi 0    42   -7  -32768` |
| `IMPOUT` | `Hi` |
| `STRINGS` | `strings len=5 pos=3 extract=3 append=5 insert=7 delete=5 miss=-1 cap=1 ok=1` |
| `FILESWRT` | `files create=63 wrote=2048 size=5 bad=0 found=1 deleted=0 gone=-1 goneErr=2 ok=1` |
| `FILERR` | `filerr del=-1 delErr=8 size=-1 sizeErr=6 find=-1 findErr=2 write=-1 writeErr=6 ok=1` |
| `M2TEST` | `M2TEST str=1 files=1 size=5 gone=-1 ok=1` |
| `TRAPNIL` | `NIL!`, then `shell> ` |
| `TRAPBND` | `BOUND!`, then `shell> ` |
| `TRAPGRD` | `GUARD!`, then `shell> ` |
| `TRAPAST` | `ASSERT!`, then `shell> ` |
| `SDWORK` | `m2 init=0 mount=0 wrote=700 close=0 rename=0 old=-1 oldErr=5 new=0 newSize=700 exists=-1 existsErr=10 read=700 bad=0 deleted=0 gone=-1 goneErr=5 ok=1` |
| `SDCOPY` | `sdcopy mount=0 hello=5 helloSize=5 helloRead=5 big=1500 bigSize=1500 bigRead=1500 bad=0 miss=-1 missErr=5 deleted=0 gone=-1 goneErr=5` |

## 6. Manual fallback (PS/2 keyboard)

If the serial runner cannot be used, use the PS/2 keyboard at the tile screen
and type the test names one at a time at `shell> `:

```text
HELLO
CONTROL
OUTTEST
IMPOUT
STRINGS
FILESWRT
FILERR
M2TEST
TRAPNIL
TRAPBND
TRAPGRD
TRAPAST
SDWORK
SDCOPY
```

Output appears on the tile console; the `.EXE` programs return to `shell> `.
`TRAP*` programs print their trap name and return via the saved shell return
pair.

## 7. M3 shell menu (`menu`)

At `shell> `, type `menu` (resident shell handler id 13) to open the thin
TP3-style menu. It keeps Work and Main filenames (default `IF:HELLO.MOD`) and
a Volume (`IF`/`SD`), and normalizes bare names by prefixing the selected
volume and appending `.MOD`. The derived executable for Main uses up to 7 base
characters plus `2`; the shell adds `.EXE` when running it (for example
`IF:HELLO.MOD` → `IF:HELLO2.EXE`).

| Key | Action |
|---|---|
| `E` | Launch `TED.EXE` for the Work file through the normal `ted` startup block; return to the menu on exit. |
| `C` | Print `compile: <Main>` and `host: node ood16/board-build.mjs --source <Main> --run`, then exit the menu to the shell prompt. |
| `R` | Run the derived executable for the current Main file (e.g. `HELLO2.EXE`). |
| `S` | Print the current options/volume state (e.g. `options: volume SD`). |
| `D` | List the selected volume. |
| `Q` | Exit the menu to the shell prompt. |
| `O` | Toggle the volume between `IF` and `SD`. |
| `W` | Prompt for and set the Work filename. |
| `M` | Prompt for and set the Main filename, deriving its executable name. |
| `L` | List the Main file. |

The on-screen legend currently prints `E edit  C compile  R run  S save  O
options` / `W work  M main  D dir  L list  Q quit`; in this build the actual
handlers are `O` for volume toggle and `S` for printing options/status.

`C` currently reports the host compile command rather than compiling on the
board; run that command on the MacBook host, then use `R` for a derived
executable already present on the selected volume. Menu output is printed
through the shell console (mirrored over UART once serial mirroring is
enabled). Ted's own full-screen output is drawn directly to the tile map and
is not mirrored to UART; watch the DVI/tile display for edits. Ted reports
`buffer full` when an insertion overflows its 32 KB buffer and `source too
large` for oversized BF/FAT loads; these status messages are simulator-tested
and need the next IF flash (`TED.EXE` built after `d334144`) for hardware
validation. See `OOD16M3PLAN.md` for the remaining host compile/diagnostic
bridge work.

Hardware record (2026-12-30): `menu` passed UART validation on
`/dev/cu.usbserial-101` at `115200` after flashing slices: SYNC OK, MENU
SCREEN OK, DIR IF OK, MAIN NAME OK, VOLUME TOGGLE OK, OPTIONS OK, and COMPILE
HANDOFF OK (`compile: SD:HELLO.TXT` plus
`host: node ood16/board-build.mjs --source SD:HELLO.TXT --run`, returning to
`shell> `). The flashed shell code is identical to the current tree; the board
IF volume still carries the pre-Ted-hardening `TED.EXE` until re-flashed.

## 8. Troubleshooting

- **`no shell prompt on the serial port`** — confirm the board is powered and
  booted to `shell> ` on the tile screen; confirm the port is the board's UART
  (not another USB serial adapter) and no other terminal holds it; try
  `--sync-timeout 30`. On macOS, `stty` uses `-f` automatically.
- **Old firmware ignores UART input** — this runner relies on the shell's UART
  input fallback and BIOS mirror bit 6. Re-run `npm run flash:image` (or
  `npm run flash:tile` if the bitstream changed) so the boot image and slices
  are current.
- **`SD: card not ready` or `SDCOPY` bad/miss values** — check the SD card is
  FAT32 and the two fixture files are in the root; run without `--sd` first to
  verify the non-SD set, then `--only SDWORK` / `--only SDCOPY`.
- **A trap test hangs** — the `.EXE` trap helper expects the shell return pair
  saved at `DS:0x1FE0/0x1FE1`; confirm the board is running the current
  `FLASH` image and the `.EXE` came from the current IF volume.
- **Transcript needed** — rerun with `--log hw-smoke.log`; the raw serial
  bytes (including echo and prompts) are preserved for inspection.
