# Hardware smoke test — Tang Nano 9K / D16D (2026-12-29)

## Result

| Check | Result | Log |
|---|---|---|
| Host unit tests (`npm test`) | **1334 pass, 1 skipped, 0 fail** | — |
| Core `.EXE` smoke (`ood16/hw-smoke.mjs`) | **12/12 PASS** | `hw-smoke.log` |
| `SDWORK` | **PASS** | `hw-smoke-sd.log` |
| `SDCOPY` | **PASS** | `hw-smoke-sd.log` |

Core PASS list: `HELLO`, `CONTROL`, `OUTTEST`, `IMPOUT`, `STRINGS`,
`FILESWRT` (`create=63`), `FILERR`, `M2TEST`, `TRAPNIL`, `TRAPBND`,
`TRAPGRD`, `TRAPAST`.

The SD card held a 365-byte `HELLO.TXT` (a copy of `hello.fth`), not the
5-byte `SDCOPY` fixture. `HELLO.TXT` was renamed to `HELLO.FTH` and a 5-byte
`HELLO.TXT` was created on the card; `BIG.BIN` (1500 bytes, `A`..`Z`
repeating) was also generated directly on the card through the Forth serial
bridge, without re-flashing. `SDWORK` and `SDCOPY` then both passed.

The board was driven over `/dev/cu.usbserial-101` at 115200 baud with
`node ood16/hw-smoke.mjs`; `/dev/cu.usbserial-100` is the JTAG/local-echo
channel and is not the UART.

## Issues found on the board and their fixes

### 1. macOS FTDI serial speed reset

Closing the last descriptor on the AppleUSBFTDI driver resets the port to
9600 baud. Running `stty 115200` before `open()` left every test at 9600,
which produced the `5dadff` / `0x77 0x7f` garbage pattern.

Fix: open the serial fd first, then run `stty` while the fd is held open.
Applied to `ood16/hw-smoke.mjs` (`openSerial`) and `ood16/xmodem.mjs`
(`createSerialIO`); covered by `tests/ood16-hw-smoke.test.js`.

### 2. Trap messages truncated to two characters (`NI`, `BO`, `GU`, `AS`)

The tile board build (`fpga/gowin/d16tile_flash.sv`) defines `D16_PERIPH`,
so `rtl/deep16_top.sv` sets `UART_TX_DEPTH = 1`. `ood16/stubs/TrapStub.asm`
and the `Rt_Fail` path in `ood16/stubs/RtStub.asm` wrote every character
directly to `ES:0x0042` without waiting for UART TX readiness, so the
one-byte TX FIFO dropped all bytes after the first.

Fix: `TrapStub.asm` and `RtStub.asm` now poll status `ES:0x0040` bit 1
(`LDI 2; AND`) before each write to `ES:0x0042`, matching the BIOS
`uart_mirror` path. The helpers preserve the registers the generated code
needs and use R10 as the internal call return link.

The shipped `ood16/exe/*.EXE` files were updated with the new TrapStub.
`voc` was not installed in this environment, so the embedded TrapStub in the
existing EXE code chunks was replaced in place (the stub is the last code
module, so growing it does not shift other code). With `voc` available,
rebuild the fixtures with `node ood16/build-exe.mjs <Fixture.Mod>` to also
pick up the updated `RtStub.asm` and regenerate `if.bin` with
`node scripts/make_dicts.mjs`.

### 3. BF allocator writing into the IF FAT12 volume

Final flash layout:

- BF slices: `0x0A0000`–`0x0DFFFF`, slices **0..63**
- IF FAT12: `0x0E0000`–`0x3FFFFF`; physical `0x0E0000` is BF address
  `0x0A0000 + 64*0x1000`, i.e. slice **64**

The old BDOS allocator constants (`224` / `223`) still treated the BF pool
as 224 slices. `Files.Create` allocated slice 223 (`0x17F000`), which lies
inside the IF volume; writing `WRT1.TXT` corrupted `M2TEST.EXE` and
`HELLO.EXE` and produced `M2TEST.EXE: bad executable` and varying
`FILESWRT` `create=223/222/221` results.

Fix in `asm/bdos_block.asm`:

- `fcreate` scans the 64-slot BF pool (slices 1..63) downward for a free
  (erased, word 0 `0xFFFF`) slice via `bdos_find_free`; full pool returns
  `0xFFFF`/7.
- `falloc` scans from slice 63 and clamps its high-water mark to 64.
- `ffree` rejects slices >= 64 (and slice 0).
- `fdelete` now releases the matching file's non-write-protected slice
  chain via `bdos_free_chain`, so create/delete can reuse slots.
- The new helpers live at `.org 0x07B5` in the BDOS chapter (unused gap
  before `0x0A00`).
- `fwrite`/`fsize` remain raw flash slice primitives over 0..223 for the
  legacy slice editor/tests; allocators never leave 0..63.

### 4. Free BF slots and the BF `lila-heap` fallback

The old shipping BF image was exactly 64/64 slices. Since `fdelete` needs
free slots and user BF files need room, the shipping image now omits the
BF `lila-heap` fallback; `IF:LILA.HEP` is the primary heap snapshot and the
content-build still carries `lila-heap` only to build `if.bin`.

Shipping layout now:

| Slices | Object |
|---:|---|
| 0 | directory |
| 1–3 | `start` |
| 4–11 | `bdos` |
| 12–15 | `boot-dict` |
| 16–23 | `base` |
| 24–28 | `util-dict` |
| 29 | `asm-dict` |
| 30–46 | `lila-dict` |
| 47–51 | `shbin` |
| 52–63 | free (erased) |

`buildSlices({ content: false, padSlices: true })` pads `slices.bin` to the
full 64-slot window (262,144 bytes) with erased tail slots; the manifest
records 52 used slices. `FILESWRT` therefore allocates slice 63.

Related bounds updated for the 64-slot pool:

- `forth/boot.fth`: `screen` chain limit 63; regenerated
  `asm/forth_nano.asm` with `node scripts/embed_forth.mjs`.
- `screens/flash/essentials.fth`: `slice-alloc` scans 1..63.
- `screens/flash/dict.fth`: continuation slice bound 63.
- `lila/native/lila-native.fth`: heap chain bound 63.

### 5. Flashing IF over BSCAN is slow

`openFPGALoader --external-flash` writes at roughly 500 B/s on this setup.
Writing the full 3.1 MiB IF volume from `IF_FULL=1` takes ~1.8 hours; the
first attempt erased the whole IF volume before being interrupted. The
filesystem only uses the prefix up to the last non-zero byte
(`0xBF8EA`, rounded to `0xC0000` = 786,432 bytes), so restoring that prefix
is sufficient — the erased/zero tail is unused cluster space.

`scripts/flash_slices.sh` now writes only the used prefix for a full
rewrite as well (`IF_FULL=1`), and keeps incremental writes for normal
rebuilds. Run `openFPGALoader --detect -r` (or power-cycle) after flashing
to reload the FPGA from config flash.

Do **not** run two `hw-smoke` invocations concurrently on the same serial
port: their commands interleave on the one UART and corrupt both
transcripts.

### 6. Forth serial bridge and SD fixture files without re-flashing

The shell's UART reader is active only in the native shell. `FORTH.EXE`
reads the PS/2 keyboard; its `serial` word is the bridge that reads UART
bytes, evaluates each line with `catch`, and prints `ok` / `serial: error`
followed by `ser> `. The board was put at the Forth prompt with `forth` over
the shell UART, then `serial` was typed once on the PS/2 keyboard. From
there everything was driven over UART.

**Pacing is required:** writing a whole line in one host write overran the
board's small UART RX FIFO and dropped bytes (partial lines then produced
`serial: error -13`). Sending one byte at a time with ~3 ms spacing worked
reliably.

`SD:BIG.BIN` was generated with base `sd-base` words only:

```forth
use-sd
create bigbuf 1500 allot
: mkbig 1500 0 do 65 i 26 mod + bigbuf i + c! loop ;
mkbig
s" BIG.BIN" 1 sopen dup >r bigbuf 1500 swrite . r> sclose . cr
bye
```

`swrite` takes one byte per cell (the Forth char-buffer convention). The
output was `1500 0 ok` (1500 bytes written, close status 0). The `bye` line
sent through `serial` returned directly to the resident shell.

A 5-byte `SD:HELLO.TXT` (`hello`) was created the same way after renaming the
original card file to `HELLO.FTH`:

```forth
use-sd
create hbuf 5 allot
: mkhello 104 hbuf c! 101 hbuf 1 + c! 108 hbuf 2 + c! 108 hbuf 3 + c! 111 hbuf 4 + c! ;
mkhello
s" HELLO.TXT" 1 sopen dup >r hbuf 5 swrite . r> sclose . cr
bye
```

Result: `SDWORK` and `SDCOPY` both pass with the full expected markers.

## Reproduction

```sh
# tests and artifacts
npm test
node scripts/make_dicts.mjs

# flash (board booted via `openFPGALoader --detect -r` afterward)
npm run flash:image        # or npm run flash:slices for slices/IF only

# hardware smoke, sequentially
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-101 --keep-going --log hw-smoke.log
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-101 --only SDWORK --keep-going --log hw-smoke-sd.log
```

## Remaining / next steps

1. **Rebuild EXEs with `voc` when available** so every shipped EXE embeds the
   updated `RtStub.asm` as well as `TrapStub.asm`, then run `make_dicts` and
   re-flash IF.
2. **Consider tightening raw `fwrite`/`fsize` bounds** to 0..63 after the
   legacy 224-slice Forth slice tests are migrated to IF content; currently
   explicit raw slice writes to `>= 64` can still reach IF.
3. **Optional:** if the board needs the literal zero-filled tail of the IF
   image for bit-exact verification, rewrite the full 3.1 MiB over BSCAN
   (or note that unused FAT clusters read as `0xFF` after an erase).
4. **Next milestone work:** start M3 with the `ted` validation path and the
   TP3 menu/compile bridge described in `OOD16M3PLAN.md`.
