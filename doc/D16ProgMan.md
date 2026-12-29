# D16PRGMAN — Deep16 Programmer's Manual: BIOS and BDOS

Status: **draft 2**, 2026-12-17. This manual documents the three system-call
layers of the current DeepForth image:

- the **BIOS** chapter at `CS=0x3000`, entry offset `0` (`asm/bios.asm`,
  dense segment-relative chapter), reached with `SWI`;
- the **system chapter** at `CS=0x3000:SYS_BASE` (`0x1000`): ILL helper stubs
  and handler at `0x1060`, followed by the soft-float library;
- the **BDOS** chapter at `CS=0x4000`, reached with a far jump.

The source of truth is `asm/bios.asm` / `asm/bios_abi.inc` (BIOS and shared ABI
pins), `asm/ill_block.asm` + `asm/softfloat.asm` (system chapter) and
`asm/bdos_block.asm` (BDOS). Register and instruction details are in
`doc/Deep16-Prog-Man.md`; the memory map is in `doc/Memory-Map.md` and
`doc/Memory-Layout.md`. Boot and shell behaviour is in
[`Bootshell.md`](Bootshell.md). This note is the call-level reference: function
numbers, registers, results and errors.

> **Scope.** The tables below are the D16D board build
> (`D16NANO=1 D16D=1 D16SEG=1`). Other builds fill unavailable entries with
> the unknown-function stub; the differences are listed in §5. The simulator /
> IDE `CONSOLE_MIRROR` build uses the same numbers but leaves the PS/2 setup
> idle, because it has no keyboard model.

---

## 1. Calling conventions

### 1.1 BIOS calls (`SWI`)

A BIOS call is a software interrupt. The function number travels in the
**caller's `R0`**, parameters in `R1`–`R3`, and the result comes back in the
**handler's `R0`** (and sometimes `R1`).

```text
caller bank                    shadow (handler) bank
R0 = function code   --SWI-->  R0..R3 are the handler's own registers
R1..R3 = parameters            the handler reads them with SMV R1, AR1 etc.
                               answer in the handler's R0/R1
                               RETI copies nothing back by itself
R0/R1 = SMV Rx, ARx <--RETI--- the caller reads the handler's answer
```

Rules:

- `R0`–`R3` and `R13`/`R14` are **banked** and survive the call. The caller
  still has its own `R0`, which held the function number, after `RETI`.
- `R4`, `R7` and `R9`–`R12` are the handler's scratch registers. Do not keep a
  value there across a BIOS call.
- `R5` (`>IN`) and `R6` (`TIB`) belong to the Forth interpreter. A BIOS handler
  either leaves them alone or saves them; the PS/2 sender saves them in BIOS
  cells.
- `R8` (`SCR`) is the shared console cursor and is expected to change.
- A BIOS call runs with `S=1` and `I=0` (interrupts off). A handler therefore
  must not wait for a second. Non-blocking calls return `0`, `-1` or `0xFFFF`
  to mean "nothing yet" and let the caller poll with `I=1`.

The simple call shape is:

```text
        LDI  'A'            ; parameter first: LDI writes R0
        MOV  R1, R0         ; R1 = character
        LDI  2              ; function 2 = putch
        SWI
```

To read the answer:

```text
        LDI  4              ; function 4 = getch
        SWI
        SMV  R1, AR0        ; R1 = the handler's R0
```

`LDI` always writes `R0`, so load all parameters before the function number.

The Forth side wraps these calls in ordinary words: `emit`/`print_text` use
`putch`/`putstr`, `key`/`key?` use `getch`/`constat`, `accept` uses `getstr`,
`wrap_if` uses `col-get`, `ps2` uses `ps2-init`, and `gfx@`/`gfx!`/sound
helpers use the matching BDOS calls. A program that only needs those services
should use the words; the function numbers below are for assembly callers,
drivers and the kernel itself.

### 1.2 BDOS calls (far call)

BDOS is **not** an `SWI`. It is a long-jump target so the Forth kernel, the
BIOS segment and user programs can reach it without sharing a register bank.

```text
R0      function code (0..41 on D16D; 0..26 on the non-nano build)
R1      first argument, or request pointer in the caller's DS
R4      second argument, or request pointer where a function has one
R10:R11 return CS:PC pair, set by the caller
```

The caller jumps to `CS=0x4000, PC=0x0000`. The handler returns with
`JML R10`, which restores the caller's segment. BDOS preserves `DS`, `SS` and
`ES`; it may clobber `R2`–`R9`. Keep anything else in memory, not in those
registers.

> **ER=8 contexts.** Some BDOS helpers use `R8` as a return pointer. The
> Forth kernel therefore clears `ER` (`SPSW`) before the BDOS slice calls and
> restores it afterwards. A hand-written caller inside the Forth interpreter
> must do the same; a standalone program running with `ER=0` needs no extra
> step.

On return:

```text
R0      result, or 0xFFFF on error
R1      secondary result, or the error code
```

A complete version call:

```text
        MVS  R10, CS        ; return CS = this segment
        LDI  ret
        MOV  R11, R0        ; return PC
        LDI  0x4000
        MOV  R2, R0         ; target CS
        LSI  R3, 0          ; target PC = 0
        LSI  R0, 0          ; function 0 = version
        JML  R2
        NOP
ret:
        ; R0 = 1, R1 = 0x4244 ('BD')
```

If the return label is above `0x7FFF`, `LDI label` cannot reach it directly;
the kernel uses `LDI label / 2` then `SL R0, 1` to build the even address.

> **Delay slots.** Every jump and branch has a delay slot. The instruction
> after `JML R2`, `JMP` or a taken branch executes before the transfer. Keep
> the `NOP` shown above (or a useful instruction) in place.

---

## 2. BIOS calls

### 2.1 BIOS function table

| # | Name | Inputs | Result | Availability |
|---:|---|---|---|---|
| 0 | `bver` | — | `R0 = 0x0100` | all |
| 1 | `binit` | — | — | all |
| 2 | `putch` | `R1` = byte | — | all |
| 3 | `putstr` | `R1` = NUL-terminated string | — | all |
| 4 | `getch` | — | `R0` = byte or `0xFFFF` | all |
| 5 | `getstr` | `R1` = buffer | `R0 = 1` line ready, `0` not | all |
| 6 | `gfx` | — | — | D16D |
| 7 | `ps2-send` | `R1` = command byte | `R0 = 1` clocked, `0` absent | D16D |
| 8 | `ps2-init` | — | `R0 = 0` | D16D |
| 9 | `sfx` | `R1` = effect 1..8, `R2` = frames | — | D16D |
| 10 | `sfx-tick` | — | — | D16D |
| 11 | `sfx-pump` | — | — | D16D |
| 12 | `kbd-read` | — | `R0` = decoded key or `0` | D16D |
| 13 | `uart-ready` | — | `R0 = 1` ready, `0` busy | UART |
| 14 | `i2s` | `R1` = op, `R2` = value | `R0`/`R1` per op | D16D |
| 15 | `sic` | `R1` = op, `R2` = value | `R0` per op | D16D |
| 16 | `constat` | — | `R0 = -1` ready, `0` empty | UART |
| 17 | `col-get` | — | `R0` = output column | UART |
| 18 | `tile-home` | — | `R0 = 0` | UART |
| 19 | `getstr-reset` | — | `R0 = 0` | UART |
| 20 | `spi-ctrl` | `R1` = control, `R2` = divider | `R0 = 0` | UART |
| 21 | `spi-start` | `R1` = byte | `R0 = 0` | UART |
| 22 | `spi-poll` | — | `R0 = 1` done, `R1` = byte; `R0 = 0` busy | UART |
| 23 | `sic-write` (deprecated) | `R1` = value, `R2` = offset | `R0 = 0` | UART |
| 24 | `ps2-step` | — | `R0` = setup state (`0` idle) | D16D |
| 25 | `reset-gfx` | — | — | D16D |
| 26 | `reset-audio` | — | — | D16D |
| 27 | `cls` | — | — | D16D |

`BIOS_FN_COUNT` is 28 for the D16D build (entries 0..27). Functions 14 and 15
carry the I2S and SIC operations; entry 25 is `reset-gfx`, entry 26 is
`reset-audio` and entry 27 is `cls`; the screen build has only entries 0–5.
See §5 and the chapter contract in §5.1.

### 2.1.1 BIOS chapter contract (D16D)

Entry 25 (`reset-gfx`) restores the D16D graphics state without clearing the
screen: it disarms the raster IRQ source and clears its SIC pending bit, hides
all 64 OAM descriptors, restores every palette set to its default seed,
resets controls 2..7 and the per-row fine-scroll/row-31 window, restores
control 0/1 from the BIOS console cells and selects bank 0. It returns no value
and restores `ES` to `0xF000`, preserving both 82 × 26 tilemap banks and the
console/CSI cells so output printed before the call stays visible. Entry 27
(`cls`) is the explicit clear: it empties both tilemap banks, homes the
console cursor and resets the console cells. The Forth words `reset-gfx` and
`cls` wrap these calls (no-ops on non-D16D).

Entry 26 (`reset-audio`) stops and silences every audio source: it clears
SIC audio enable/pending, disables and resets the I2S FIFO, clears the
sample-player header in the `0xE000` sound window and clears the BIOS
`sfx_frames..sfx_phase` cells. Games call it alongside `reset-gfx` on exit;
the Forth word `reset-audio` is the matching wrapper (no-op on non-D16D).

`asm/bios.asm` is a standalone dense chapter assembled at origin `0` and
copied to `CS=0x3000`; it owns its dispatch table, function bodies, PS/2
decoder, palette seed, PS/2 layout tables and state cells. All internal
references are chapter offsets and all BIOS data is reached through `CS`.
The jump table is in-segment: `BIOS_JTABLE` holds the 28 offsets below.

| Chapter offset | Name | Meaning |
|---:|---|---|
| `0x0000` | `bios_entry` | SWI entry / dispatch (offset 0) |
| `0x0030` | `bios_text_attr` | console text attribute cell (`BIOS_TEXT_ATTR`), `0x8000 | pair<<12 | style<<9` |
| `0x0031`–`0x003f` | `bios_out_*`, `bios_csi_*`, `bios_gs_*`, `bios_utx_lr` | console/CSI/getstr/uart state |
| `0x0040`–`0x004b` | `ps2_*` state | PS/2 sender/decoder cells, layout-old cell |
| `0x004c` | `ill_pc_save_bios` | interrupted PC cell shared with the system chapter |
| `0x004d`–`0x0083` | `sfx_*` | sound state, step table and default palette seed start (`bios_pal_set` at `0x0084`) |
| `0x0084` | `bios_pal_set` | default palette seed |
| `0x00c4` | `bios_ps2_layout` | embedded 2 × 256-word DE/US layout table |
| `0x02c4`–`0x0d4e` | function code | 28 routines and helpers; dense span 2,699 words (reset-audio at `0x0cef`, `cls` at `0x0d1e`) |

Function dispatch offsets pinned by `tests/bios-contract.test.js`:

| # | Symbol | Offset | # | Symbol | Offset |
|---:|---|---:|---:|---|---:|
| 0 | `bios_f0` | `0x02C4` | 13 | `bios_uart_ready` | `0x0508` |
| 1 | `bios_f1` | `0x04B1` | 14 | `bios_f14` | `0x06C8` |
| 2 | `bios_f2` | `0x0520` | 15 | `bios_f15` | `0x0706` |
| 3 | `bios_f3` | `0x052B` | 16 | `bios_f16` | `0x06B3` |
| 4 | `bios_f4` | `0x0547` | 17 | `bios_f17` | `0x0676` |
| 5 | `bios_f5` | `0x05D4` | 18 | `bios_f18` | `0x067B` |
| 6 | `bios_f6` | `0x0567` | 19 | `bios_f19` | `0x0681` |
| 7 | `bios_f7` | `0x0744` | 20 | `bios_f20` | `0x0687` |
| 8 | `bios_f8` | `0x074F` | 21 | `bios_f21` | `0x0695` |
| 9 | `bios_sfx` | `0x08AB` | 22 | `bios_f22` | `0x069F` |
| 10 | `bios_sfx_tick` | `0x098B` | 23 | `bios_f23` | `0x072C` |
| 11 | `bios_sfx_pump` | `0x099E` | 24 | `bios_f24` | `0x0B3D` |
| 12 | `bios_kbd_read` | `0x09F3` | 25 | `bios_f25` | `0x0B61` |
| | | | 26 | `bios_f26` | `0x0CEF` |
| | | | 27 | `bios_f27` (`cls`) | `0x0D1E` |

Shared ABI pins live in `asm/bios_abi.inc`:

| Pin | Value | Owner / consumer |
|---|---:|---|
| `BIOS_SEG` / `BIOS_ENTRY` | `0x3000` / `0x0000` | `swi_to_bios`, vector contracts |
| `BIOS_FN_COUNT` / `BIOS_UART_READY` | `28` / `13` | BIOS dispatch and kernel SWI callers |
| `BIOS_TEXT_ATTR` | `0x0030` | BIOS-owned cell; Forth `text-attr@`/`text-attr!` and `reset-gfx` reach it through the `ES=0x3000` window |
| `SYS_BASE` / `SYS_ILL_HANDLER` | `0x1000` / `0x1060` | dense system chapter at `CS=0x3000`; flat ILL trampoline at `0x4D24` far-jumps here |
| `BIOS_PS2_LAYOUT_CELL` | `0xFFC1` | system-DS (`DS=0x1000`) layout selector written by Forth `layout!` through `sys!`, read by BIOS |
| `BIOS_SHOWCASE_SEG` / `_ENTRY` / `_HEADER` | `0x04A0` / `0x0334` / `0x03E4` | flat-staged menu block; BIOS f6 far-jumps to it and the menu returns to `CS=0x3000:R12` |

### `FORTH.EXE` active-slot ABI (`asm/forth_abi.inc`)

| Pin | Value | Meaning |
|---|---:|---|
| `FORTH_CS_SEG` / `FORTH_ENTRY_OFF` | `0x5000` / `0x0100` | active code segment and entry used by the shell EXE loader |
| `FORTH_DS_SEG` | `0x6000` | private data, return stack (`0x2000`–`0x2FFF`) and dictionary (`dict_free` `0x3FA5`, ceiling `0xFB60`, headers `0xFB70`–`0xFFB3`) |
| `FORTH_STACK_SEG` | `0x2000` | Forth data stack segment, top `0xF000` |
| `FORTH_SYS_DS_SEG` | `0x1000` | resident system segment: shared shell bridge `0xFA00`/`0xFA12`, keyboard ring `0xF000`, `spi_caps` `0xFFC0`, `ps2_layout` `0xFFC1` |
| `FORTH_SPI_CAPS_CELL` / `FORTH_PS2_LAYOUT_CELL` | `0xFFC0` / `0xFFC1` | system-DS cells accessed by Forth `sys@`/`sys!`, never its private DS |

The shell starts `FORTH.EXE` through the ordinary active-slot path and keeps
the native shell suspended at `0x9000`; `bye` resets gfx/audio and returns to
the shell. `FORTH.EXE` is not a special app: only TED uses `0x7000`/`0x8000`.

The `ill_pc_save_bios`, `bios_div16_call` (`0x0896`) and `bios_sdiv32`
(`0x0828`) offsets are imports into the system chapter; the Forth scanner's
direct float calls import `i2f`/`u2f`/`f2i` and the system return cells from
`asm/ill_block.asm` + `asm/softfloat.asm`. `CONSOLE_MIRROR=1` only swaps the
BIOS mirror path; it does not move dictionary addresses.

### 2.2 Console calls

#### 0 `bver` — BIOS version

Returns `0x0100` (major 1, minor 0) in the handler's `R0`. No input.

#### 1 `binit` — initialise the console

Clears the console and homes the cursor. On the D16D/UART builds it emits
`ESC[H`, `ESC[2J`, `ESC[3J` (home, erase display, erase scrollback). On the
bitmap-screen build it clears the 80 × 25 cell buffer directly. On D16D it
also arms the PS/2 setup state machine; it does **not** wait for it.

#### 2 `putch` — write one character

`R1` = character. The byte is written through the console transport
(`uart_tx` on D16D/D16MINI, the tile/screen path on the screen build). CR, LF
and control bytes are passed through; the terminal or tile console decides
what they do. No result.

#### 3 `putstr` — write a NUL-terminated string

`R1` = address of a word-aligned NUL-terminated string in the kernel data
segment (`DS=0x1000` on D16D). The BIOS walks it and writes each byte through
the same console path as `putch`. No result.

#### 4 `getch` — non-blocking read of one console byte

No input. Returns the next byte in the handler's `R0`, or `0xFFFF` when none
is waiting. The call never blocks; the caller polls with `I=1`.

On D16D the hardware FIFO carries PS/2 make events, so the BIOS runs the
`ps2_decode` table and returns the mapped ASCII/control byte. An event with no
character (for example a modifier) is consumed and the next one is tried.

#### 5 `getstr` — non-blocking line reader

`R1` = destination buffer in the kernel data segment (`DS=0x1000` on D16D).
One call drains the bytes the console has **right now** and returns the
caller's `R0`:

- `1` — CR or LF completed the line; the buffer is NUL-terminated;
- `0` — the input ran dry; the line state is kept for the next call.

The line state lives in the BIOS cells `bios_gs_active`/`bios_gs_ptr` on the
UART build, so a caller may poll without losing a partial line. The limit is
`TIB_LIMIT` (128 characters). Backspace (`BS` or `DEL`) removes the previous
character; CR and LF end the line; other C0 controls are dropped. On D16D the
PS/2 state machine is pumped at entry.

The BIOS echoes stored characters when `ECHO_FLAG` (`0xF0064`) is non-zero.
On the board that cell is outside the backed memory window, so echo is always
on there; the simulator can turn it off.

#### 13 `uart-ready` — may I send a mirrored byte?

Returns `1` when the serial mirror can accept a byte and `0` when its TX FIFO
is full. On D16D the ordinary tile console is always ready; the check only
matters while the serial-mirror bit is enabled. The caller polls this with
`I=1` before calling `putch` for a mirrored byte.

#### 16 `constat` — is a console byte waiting?

Returns `-1` when a byte is ready and `0` when not. It is the non-blocking
"key?" primitive. On D16D it pumps the PS/2 state machine at entry.

#### 17 `col-get` — current output column

Returns the console's current output column (0..79) in the handler's `R0`.
This is the counter the terminal/tile console uses for hard wrapping and that
the Forth `wrap_if` helper uses to break long names at a space.

#### 18 `tile-home` — clear the tile scroll offset

Clears the D16D tile console's vertical offset so the next `binit`/`ESC[H`
publishes row 0 in the right window. No input; returns `0`.

#### 19 `getstr-reset` — abandon a partial line

Clears the `bios_gs_active` line-in-progress flag used by `getstr`. Call it
before starting a fresh line if a previous line may have been abandoned. No
input; returns `0`.

### 2.3 Graphics, keyboard and PS/2

#### 6 `gfx` — run the showcase menu

Runs the BIOS-resident D16D showcase menu. It expects the showcase block at
offset `0x334` (its header is at `0x3E4`) with the header magic `0x0D16`;
when the block is absent it leaves the screen alone. When the menu returns
(Q), it restores the tile console: clears the 82 × 26 tilemap, homes the
scroll/cursor, disables all 64 sprites, resets the kernel's cursor cells and
restores `DS` and the Forth's `R5`/`R6`. No defined result. D16D only.

#### 7 `ps2-send` — send one byte to the keyboard

`R1` = command byte. Sends start + 8 data bits (LSB first) + odd parity + stop,
clocked by the keyboard. Returns `R0 = 1` when the keyboard clocked the frame
and `0` when the start bit never produced a clock (no keyboard). The send is
bounded by the keyboard clock; use function 8 for the full setup. D16D only.

#### 8 `ps2-init` — start or restart the PS/2 setup

No input. Arms the BIOS-owned fast-path enable/fallback-reset state machine
and returns `0` immediately. BIOS function 24 advances it; the kernel polls
that function after `binit`, before the banner and the boot script, so the
keyboard is ready when Forth starts. The console poll points (functions 4, 5,
12 and 16) remain as the fallback for a late keyboard. The sequence is:

1. wait 1200 ms for the keyboard's power-on self test, then empty the receiver
   (a warm keyboard may still hold CLK);
2. send `0xF4` (enable) and wait up to 250 ms for its ACK, seen as a change
   of the frame-toggle bit in `0xF0066`; on the ACK, drain and finish;
3. retry the enable up to eight times, about 250 ms apart;
4. if no enable answers, send `0xFF` (reset), wait 1200 ms for the BAT, then
   send `0xF4` up to eight times, about 250 ms apart;
5. drain the receiver FIFO and go idle.

An erased status word (`0xFFFF`, the JS core has no PS/2 model) leaves the
sequence idle. The Forth word `ps2` calls this function. D16D only.

#### 24 `ps2-step` — advance the PS/2 setup

No input. Runs one bounded state-machine step (a timer check, one host frame,
an ACK check or a FIFO drain) and returns `R0` = the state: `0` idle/ready,
`1` settle, `2` BAT wait, `4` enable wait, `5` flush. The kernel polls it in a
loop after `binit`; each call returns immediately. D16D only.

#### 12 `kbd-read` — drain the IRQ keyboard ring

Returns the next decoded character from the 32-entry ring filled by
`irq_keyboard`, or `0` when the ring is empty. Raw 16-bit events are decoded
through the selected PS/2 layout; an event with no character is dropped and
the next ring cell is tried. D16D only.

### 2.4 Sound effects

The games run in their own segments and cannot see the Forth dictionary, so
the sound generator lives in the BIOS.

#### 9 `sfx` — start or stop an effect

`R1` = effect id (1..8), `R2` = duration in frames (0 means the default 8).
Effect `0` or an id above 8 stops the current sound. The effect table is:

| Id | Name | Sound |
|---:|---|---|
| 1 | flap | noise puff with an envelope |
| 2 | score | two-tone 880 → 1320 |
| 3 | death | 880 → 220 sweep |
| 4 | waka | 220 / 330 alternating |
| 5 | eat | 660 |
| 6 | hop | 412 |
| 7 | splash | 824 |
| 8 | rise | 440 → 1100 sweep |

Each effect is a 128-sample loop at 21.09375 kHz. All shared registers are
saved and restored, so a game only has to treat `R0`–`R2` as scratch. D16D
only.

#### 10 `sfx-tick` — one frame of the sound timer

Call once per game frame. Decrements the remaining frame count and disables
the FIFO when it reaches zero. It touches only the shadow `R0`–`R3` and `ES`,
so it is transparent to the caller. D16D only.

#### 11 `sfx-pump` — stream one noise sample

Call from the frame-wait loop while effect 3 (the streaming noise effect) is
active. It pushes one generated sample when the FIFO has room, keeping the
66 ms envelope continuous. D16D only.

### 2.5 I2S and SIC

#### 14 `i2s` — I2S register access

`R1` = operation, `R2` = value. All operations are single MMIO accesses with
`I=0`, so they are atomic and never wait:

| `R1` | Operation | Input | Result |
|---:|---|---|---|
| 0 | write sample | `R2` = sample | — |
| 1 | write control | `R2` = control | — |
| 2 | read status | — | `R0` = `0xF00A4` |
| 3 | read level | — | `R0` = `0xF00A0` |
| 4 | read status + level | — | `R0` = status, `R1` = level |

Operation 4 matches the old BDOS 17 return pair. Out-of-range operations
return `R0 = 0`, `R1 = 0`. D16D only.

#### 15 `sic` — SIC register access

`R1` = operation, `R2` = value:

| `R1` | Operation | Input | Result |
|---:|---|---|---|
| 0 | write pending, W1C | `R2` = mask | — |
| 1 | write enable | `R2` = mask | — |
| 2 | read enable | — | `R0` = mask |

The pending register is write-one-to-clear; running the write as an `SWI`
with `I=0` prevents a pending source from firing halfway through the call.
Out-of-range operations return `R0 = 0`, `R1 = 0`. D16D only.

#### 23 `sic-write` — deprecated compatibility alias

`R1` = value, `R2` = register offset (`0xB0` pending or `0xB2` enable). This
is the old write-only SIC ABI. It forwards to function 15 and ignores an
unknown offset. New code should use function 15 directly.

### 2.6 SPI

#### 20 `spi-ctrl` — set SPI control and clock divider

`R1` = control word (bit 1 selects CS1), `R2` = divider. Writes the control
register at `ES:0x0080` and the divider at `ES:0x0086`, then returns `0`.
The BIOS sets `ES=0xF000`. D16D only.

#### 21 `spi-start` — start one SPI byte

`R1` = byte. Writes it to `ES:0x0084` and returns `0`. Use `spi-poll` to wait
for completion and collect the received byte. D16D only.

#### 22 `spi-poll` — poll one SPI transfer

Returns `R0 = 1` and `R1` = received byte when the transfer finished, or
`R0 = 0` and `R1 = 0` while it is busy. The status bit is bit 0 of
`ES:0x0082`; the data is read from `ES:0x0084`. D16D only.

---

## 3. BDOS calls

### 3.1 BDOS function table

| # | Name | Inputs | Result | Notes |
|---:|---|---|---|---|
| 0 | `version` | — | `R0 = 1`, `R1 = 0x4244` | `'BD'` |
| 1 | `directory` | — | `R0 = 0`, `R1 = 0x8000` | reads slice 0 |
| 2 | `lookup` | `R1` = name pointer | `R0` = first slice, or `0xFFFF`/2 | |
| 3 | `load` | `R1` = first slice | `R0` = segment, `R1` = entry, or `0xFFFF`/3 | type-4 binary |
| 4 | `lookup` | `R1` = name pointer | same as 2 | alias |
| 5 | `fclose` | — | `R0 = 0`, `R1 = 0` | compatibility stub |
| 6 | `load` | `R1` = first slice | same as 3 | alias |
| 7 | `fwrite` | `R1` = slice, `R4` = source offset, `bd_count` = cells | `R0` = cells, or `0xFFFF`/4, 5 or 6 | flash write |
| 8 | `falloc` / `ffree` | `R1` = request `{op, nameZ, prev, buf}` | `R0` = new slice (alloc) or 0 (free); `0xFFFF`/9, 10 or 11 | BF continuation chain: op 0 alloc after `prev`, op 1 free continuation, op 2 free any slice |
| 9 | `rename` | `R1` = request `{oldZ, newZ}` | `R0 = 0` ok, else FAT error code | short 8.3 rename in place on one FAT volume (`10` = destination exists) |
| 10 | `serial-read` | `R1` = destination, `R4` = pairs | `R0` = complete pairs stored | UART pairs |
| 11 | `read-slice` | `R1` = slice, `R4` = destination offset | `R0 = 0`, `R1 = 0` | 4 KiB copy |
| 12 | `spi-ctrl` | `R1` = control, `R4` = divider | `R0 = 0`, `R1 = 0` | BIOS f20 |
| 13 | `spi-xfer` | `R1` = byte | `R0` = received byte, or `0xFFFF`/4 | BIOS f21/f22 |
| 14 | `palette` | `R1` = bank × 8 + pair, `R4` = background \| ink << 8 | `R0 = 0`, `R1 = 0` | palette MMIO |
| 15 | `i2s-write` | `R1` = sample | `R0 = 0`, `R1 = 0` | BIOS f14 op 0 |
| 16 | `i2s-ctrl` | `R1` = control | `R0 = 0`, `R1 = 0` | BIOS f14 op 1 |
| 17 | `i2s-read` | — | `R0` = status, `R1` = level | BIOS f14 op 4 |
| 18 | `sic-enable-write` | `R1` = mask | `R0 = 0`, `R1 = 0` | BIOS f15 op 1 |
| 19 | `sic-enable-read` | — | `R0` = mask | BIOS f15 op 2 |
| 20 | `sic-pending` | `R1` = mask | `R0 = 0`, `R1 = 0` | BIOS f15 op 0, W1C |
| 21 | `sample-write` | `R1` = offset, `R4` = value | `R0 = 0`, `R1 = 0` | `0xE0000 + offset` |
| 22 | `sample-read` | `R1` = offset | `R0` = value | `0xE0000 + offset` |
| 23 | `sample-copy` | `R1` = source, `R4` = destination offset, `bd_count` = cells | `R0 = 0`, `R1 = 0` | `0xE0000 + offset` |
| 24 | `gfx-read` | `R1` = offset | `R0` = value | `0xF0000 + offset` |
| 25 | `gfx-write` | `R1` = offset, `R4` = value | `R0 = 0`, `R1 = 0` | `0xF0000 + offset` |
| 26 | `gfx-copy` | `R1` = source, `R4` = offset, `bd_count` = cells | `R0 = 0`, `R1 = 0` | `0xF0000 + offset` |
| 27 | `fcreate` | `R1` = name, `R4` = type | `R0` = new slice, or `0xFFFF`/7 | |
| 28 | `fdelete` | `R1` = name | `R0 = 0`, `R1 = 0`, or `0xFFFF`/8 | |
| 29 | `fsize` | `R1` = slice | `R0` = length/count/2040, or `0xFFFF`/6 | |
| 30 | `sd-init` | `R1` = 0 | `R0 = 0` ready, else failing stage | reset/identify the SD card |
| 31 | `sd-read` | `R1` = request `{lba_lo, lba_hi, dst}` | `R0 = 0` ok, `1` error | 512-byte raw sector read into caller `DS:dst` |
| 32 | `sd-write` | `R1` = request `{lba_lo, lba_hi, src}` | `R0 = 0` ok, `1` error | 512-byte raw sector write from caller `DS:src` |
| 33 | `fat-mount` | `R1` = 0 SD, 1 IF, `0xFFFF` keep current | `R0 = 0`, `R1 = 0`; error `0xFFFF`/FAT code | mount FAT12 (IF) or FAT32 (SD) |
| 34 | `fat-open` | `R1` = NUL-terminated name, `R4` = mode \| attr << 8 | `R0` = handle 0/1; error `0xFFFF`/FAT code | mode low byte 0 read, 1 create/truncate; optional attribute high byte |
| 35 | `fat-read` | `R1` = request `{handle, dst, len}` | `R0` = bytes read (0 EOF), or `0xFFFF`/FAT code | |
| 36 | `fat-write` | `R1` = request `{handle, src, len}` | `R0` = bytes written, or `0xFFFF`/FAT code | |
| 37 | `fat-close` | `R1` = handle | `R0 = 0`, `R1 = 0`; error `0xFFFF`/FAT code | flush directory entry / IF write-back cache |
| 38 | `fat-delete` | `R1` = NUL-terminated name | `R0 = 0`, `R1 = 0`; error `0xFFFF`/FAT code | delete file, cluster chain and LFN entries |
| 39 | `fat-find` | `R1` = request `{nameZ or 0, out}` | `R0 = 0` entry, `1` end, `0xFFFF`/FAT code | fill the 16-cell record at `out`; `nameZ = 0` = next entry |
| 40 | `media-check` | `R1` = 0 (SD) | `R0 = 0` same, `1` changed, `2` absent/invalid | 1 s quiet period, then volume-serial compare |
| 41 | `fat-dev` | `R1` = 0 SD, 1 IF, `0xFFFF` query | `R0` = 0/current device, `R1 = 0` | selecting clears mount state and drops open handles |

`BDOS_FN_COUNT` is 42 on the D16D board (`D16NANO=1`, entries 0..41). The
non-nano build has 27 entries (0..26); 27–41 are absent (`0xFFFF`/1).

`bd_count` is the shared cell at `DS:0x2FB8`. Functions 7, 23 and 26 read the
cell count from it; a zero `bd_count` in `fwrite` means 2,048 cells.

### 3.2 Slices and the directory

The config flash is divided into 4 KiB **slices**; each slice is 2,048 cells.

A slice header occupies cells 0–7:

| Cell | Meaning |
|---:|---|
| 0 | bit 15 write-protect, bits 14:12 magic `5`, bits 11:8 flags, bits 7:0 type |
| 1 | link to the next slice (`0xFFFF` = end) |
| 2–7 | name: 12 characters, two per cell, low byte first |
| 8.. | payload, 2,040 cells |

Slice types: `0x00` empty, `0x01` test, `0x02` sprite, `0x03` text, `0x04`
binary, `0x05` PCM, `0x06` font, `0x07` directory, `0x08` packed, `0x09` RLL,
`0x0A` μ-law, `0x0B` chunk, `0x0C` screen, `0x0D` system, `0x0E` dictionary,
`0x0F` heap. Flag bits in header/directory word 0: bit 0 is the application
flag and bit 1 is the game flag (`0x0200`); ULAW rate codes use the low flag
bits. The shipping 64-slot BF pool is described in
[`Bootshell.md`](Bootshell.md).

The **directory** is slice 0. `directory` (function 1) reads it into segment
`0x8000` and returns `R0 = 0`, `R1 = 0x8000`. Entries start at offset 8 and
are 8 cells each:

| Cell | Meaning |
|---:|---|
| 0 | type (flags in bits 11:8) |
| 1 | first slice |
| 2–7 | name, 12 characters |

An entry whose low byte is `0xFF` is the end of the directory.

### 3.3 File and flash calls

#### 2 / 4 `lookup` — find a name

`R1` = pointer to a NUL-terminated name in the caller's `DS`. Reads the
directory and returns `R0` = first slice, or `R0 = 0xFFFF` with `R1 = 2` when
the name is absent. Names compare up to 12 characters or until the shorter
NUL.

#### 8 `falloc` / `ffree` — BF continuation-slice chain

`R1` = pointer to a four-cell request in the caller's `DS`:
`{op, nameZ, prev, buf}`. It manages continuation slices for multi-slice BF
objects:

- `op = 0`: allocate a continuation after `prev`, pack `nameZ`, write the
  payload image from `buf` (or only the 8 header cells when `buf = 0`), link
  it after `prev` and return the new slice in `R0`.
- `op = 1`: free one continuation slice (`prev` field = slice); clears its
  header and returns `0`.
- `op = 2`: free any slice, including a first slice; clears its header and
  returns `0`.

Errors are `0xFFFF` with `R1 = 9` (no free slice), `10` (bad argument) or
`11` (not a continuation).

#### 3 / 6 `load` — load a type-4 binary block

`R1` = first slice. Copies the payload into the segment named in its block
header, follows the link chain, and returns `R0` = segment, `R1` = entry.
A bad header or a truncated chain returns `0xFFFF`/3.

#### 5 `fclose` — compatibility stub

Returns `R0 = 0`, `R1 = 0`. There is no open-file table; every operation is
slice-addressed.

#### 7 `fwrite` — program a slice

`R1` = slice (0..223), `R4` = source offset in the caller's `DS`, and
`bd_count` = number of cells. A zero `bd_count` means 2,048 cells. The call
erases the slice's 4 KiB sector and page-programs the cells. It returns
`R0 = cells` written.

Errors:

- `0xFFFF`/4 — the flash did not answer;
- `0xFFFF`/5 — slice outside 0..223, or the source header has the
  write-protect bit set;
- `0xFFFF`/6 — cell count above 2,048.

#### 27 `fcreate` — create a slice

`R1` = NUL-terminated name in the caller's `DS`, `R4` = type. Scans the
64-slot BF pool (slices 1–63, highest first) for an erased slice header,
writes its header and a directory entry, and returns `R0` = new slice,
`R1 = 0`. Failure returns `0xFFFF`/7 when no slice is free. Slice 64 is the
start of the IF volume and is never allocated.

#### 28 `fdelete` — clear a directory entry

`R1` = name. Clears the matching directory entry, releases the file's slice
chain (write-protected slices are left intact), and returns `0`/`0`, or
`0xFFFF`/8 when the name is absent.

#### 29 `fsize` — size of a slice

`R1` = slice. Returns:

- text (`0x03`): the length after trimming trailing LF padding;
- binary (`0x04`): the payload word count from the block header;
- other types: 2,040.

A slice outside 0..223 returns `0xFFFF`/6.

### 3.4 Serial and device calls

#### 10 `serial-read` — fast UART pair reader

`R1` = destination in the caller's `DS`, `R4` = number of 16-bit pairs.
Reads two UART bytes per cell (low byte first) and returns `R0` = complete
pairs stored. It stops early on an empty FIFO or a PS/2 key, so a short count
is the caller's abort signal. This is the XMODEM fast path.

#### 12 `spi-ctrl` — set SPI control and divider

`R1` = control, `R4` = divider. Delegates to BIOS f20 and returns `0`/`0`.

#### 13 `spi-xfer` — transfer one SPI byte

`R1` = byte. Starts the transfer with BIOS f21, polls BIOS f22 with a bounded
retry count, and returns `R0` = received byte, or `0xFFFF`/4 when the flash
does not answer.

#### 14 `palette` — write one palette pair

`R1` = `bank * 8 + pair`, `R4` = `background | ink << 8`. Writes the pair to
the palette MMIO window and returns `0`/`0`. The Forth wrapper `pal-bank!`
takes `( bg ink pair bank -- )` and packs the same values.

#### 15–17 I2S

These keep the old BDOS ABI and delegate to BIOS f14:

- 15 `i2s-write`: `R1` = sample, BIOS op 0.
- 16 `i2s-ctrl`: `R1` = control, BIOS op 1.
- 17 `i2s-read`: returns `R0` = status, `R1` = level, BIOS op 4.

The write/control calls return `0`/`0`.

#### 18–20 SIC

These delegate to BIOS f15:

- 18 `sic-enable-write`: `R1` = mask, BIOS op 1.
- 19 `sic-enable-read`: returns `R0` = mask, BIOS op 2.
- 20 `sic-pending`: `R1` = mask, BIOS op 0 (write-one-to-clear).

The writes return `0`/`0`. The hardware access lives in the BIOS; the BDOS
numbers remain for existing callers.

#### 21–23 sample window

The sample window is at `0xE0000 + offset`.

- 21 `sample-write`: `R1` = offset, `R4` = value.
- 22 `sample-read`: `R1` = offset → `R0` = value.
- 23 `sample-copy`: `R1` = source in the caller's `DS`, `R4` = destination
  offset, `bd_count` = cells.

The write/copy calls return `0`/`0`.

### 3.5 Graphics window calls

The graphics register window is at `0xF0000 + offset`.

- 24 `gfx-read`: `R1` = offset → `R0` = value.
- 25 `gfx-write`: `R1` = offset, `R4` = value.
- 26 `gfx-copy`: `R1` = source in the caller's `DS`, `R4` = offset,
  `bd_count` = cells.

The write/copy calls return `0`/`0`. These are the calls behind the Forth
words `gfx@`, `gfx!` and `gfx-cp`.

### 3.6 SD and FAT calls (30–41)

These functions are present in the D16NANO BDOS chapter
(`BDOS_FN_COUNT=42`). Request blocks and NUL-terminated names live in the
caller's `DS`. Names are normalised to uppercase FAT 8.3 form; paths and
subdirectories are not supported. The volume is selected with function 41
(`0` SD, `1` IF); selecting clears the mount flag and drops open handles. The
FAT layer has two handles (`0` and `1`), with the active handle kept in the
chapter and the other swapped in on demand.

- **30 `sd-init`** — resets and identifies the SD card. `R0 = 0` when ready,
  otherwise the failing stage (`1` CMD0, `2` CMD8 echo, `3` init poll).
- **31 `sd-read`** — `R1` = request `{ lba_lo, lba_hi, dst }`; reads 512
  bytes from the selected raw sector into caller `DS:dst`. Returns `0` on
  success, `1` on I/O error.
- **32 `sd-write`** — `R1` = request `{ lba_lo, lba_hi, src }`; writes 512
  bytes from caller `DS:src`. Returns `0` on success, `1` on I/O error.
- **33 `fat-mount`** — mounts FAT12 (`IF`, device 1) or FAT32 (`SD`, device
  0); `R1 = 0xFFFF` mounts the current device. Returns `0`/`0` or
  `0xFFFF`/FAT code.
- **34 `fat-open`** — `R1` = NUL-terminated name, `R4` = mode in the low byte
  (`0` read, `1` create/truncate) with an optional attribute byte in the high
  byte. Zero attribute keeps an existing attribute on overwrite and defaults
  new files to `0x20`. Returns handle `0` or `1`, or `0xFFFF`/FAT code.
- **35 `fat-read`** — `R1` = request `{ handle, dst, len }`; reads up to
  `len` bytes into caller `DS:dst`, returns bytes read (`0` = EOF) or
  `0xFFFF`/FAT code.
- **36 `fat-write`** — `R1` = request `{ handle, src, len }`; writes up to
  `len` bytes from caller `DS:src`, returns bytes written or `0xFFFF`/FAT
  code.
- **37 `fat-close`** — `R1` = handle; flushes the directory entry and IF
  write-back cache. Returns `0`/`0` or `0xFFFF`/FAT code.
- **38 `fat-delete`** — `R1` = NUL-terminated name; deletes the file, its
  cluster chain and its LFN entries. Returns `0`/`0` or `0xFFFF`/FAT code.
- **39 `fat-find`** — `R1` = request `{ nameZ or 0, out }`. With a name it
  finds that file; `nameZ = 0` advances to the next directory entry. Returns
  `R0 = 0` and fills the 16-cell record at `out` (`11`-byte 8.3 name, attr,
  cluster low, cluster high, size low, size high), `R0 = 1` at end of
  directory, or `0xFFFF`/FAT code on error.
- **40 `media-check`** — `R1 = 0` (SD). After a one-second quiet period it
  rereads the BPB volume serial and returns `R0 = 0` same volume, `1` changed,
  `2` absent/invalid. The Forth core (`sd-base`) owns the remount policy.
- **41 `fat-dev`** — `R1 = 0` select SD, `1` select IF, `0xFFFF` query the
  current device. Returns `R0 = 0` (or the current device on query), `R1 = 0`.

---

## 4. Error codes

BDOS signals an error with `R0 = 0xFFFF`; `R1` is the code:

| Code | Meaning |
|---:|---|
| 1 | unknown function |
| 2 | name not found |
| 3 | bad or truncated binary block |
| 4 | SPI/flash did not answer |
| 5 | `fwrite`: slice out of range or write-protected source |
| 6 | `fwrite`: cell count above 2,048; `fsize`: slice out of range |
| 7 | `fcreate`: no free slice |
| 8 | `fdelete`: name absent |
| 9 | `falloc`: no free slice |
| 10 | `falloc`: bad argument |
| 11 | `falloc`: slice is not a continuation |

`bdos_unknown` (code 8, and the retired 9 on older builds) returns
`R0 = 0xFFFF`, `R1 = 1`. The BIOS does not use a single error word:
`getch`/`constat` use `0xFFFF`/`-1` for "no data yet", and `ps2-send` uses `0`
for "no keyboard".

The SD/FAT layer (functions 30–41, plus the BDOS 9 rename call) uses FAT result
codes `1`–`10` instead of the list above. Functions 33–39 wrap a code as
`R0 = 0xFFFF`, `R1 = code`; BDOS 9 returns the FAT code directly in `R0`;
function 40 returns its status directly in `R0`.

| FAT code | Meaning |
|---:|---|
| 1 | `FAT_ENOCARD` — no card |
| 2 | `FAT_EMOUNT` — not mounted / mount failed |
| 3 | `FAT_ELAYOUT` — unsupported FAT layout |
| 4 | `FAT_ENAME` — invalid/unsupported name |
| 5 | `FAT_ENOTFOUND` — not found |
| 6 | `FAT_ESTATE` — bad handle or state (for example a directory) |
| 7 | `FAT_EFULL` — no free handle or allocation entry |
| 8 | `FAT_EIO` — I/O error |
| 9 | `FAT_ERO` — read-only |
| 10 | `FAT_EEXIST` — destination exists |

---

## 5. Build variants and addresses

### 5.1 D16D board (the table above)

| Region | Address |
|---|---|
| Kernel code | `CS=0x0000` |
| Kernel data | `DS=0x1000` |
| Data stack | `SS=0x2000` |
| BIOS chapter | `CS=0x3000`, dense offsets `0x0000`–`0x0D4E` (3,407 words, entry 0) |
| System chapter | `CS=0x3000:SYS_BASE` `0x1000`–`0x1D94` (`ill_handler` `0x1060`, `i2f` `0x1241`, `fexp32` `0x1955`) |
| ILL trampoline / SWI | flat vector 0 → `0x4D24` → `CS=0x3000:0x1060`; vector 2 → `swi_to_bios` → `CS=0x3000:0` |
| Showcase menu | flat image `0x4A00` staged, executed as `CS=0x04A0` (entered by BIOS f6) |
| BDOS | `CS=0x4000` (chapter at `0x40000`, offset 0) |
| Native shell | `CS=DS=SS=0x9000`, BF `shbin` slices 59–62 (loaded before Forth in start mode 1) |
| I/O | `ES=0xF000` |
| Directory copy | `0x8000:0x0008` |
| Sample window | `0xE0000 + offset` |
| Graphics window | `0xF0000 + offset` |

The BIOS and system chapters are staged as flat source runs and copied into
`CS=0x3000` by the format-2 chapter table; the BIOS entry is offset 0 and the
system chapter starts at `SYS_BASE=0x1000`. The boot image stages only the
read-slice BDOS core (entry, dispatch, function 11 and SPI/slice helpers); the
full 42-function BDOS chapter is copied natively from the BF `bdos` slice
chain (slices 5–12) into `CS=0x4000` by `boot_bdos_load` before the banner,
the shell or any Forth source runs. A missing or invalid `bdos` entry leaves
the staged core in place; the Forth word `bd` remains available as a manual
reload fallback. The BIOS is available before any slice. Startup order and
shell routing are described in [`Bootshell.md`](Bootshell.md).

### 5.2 Screen build

With `CONSOLE_UART` undefined, `BIOS_FN_COUNT` is 6 and only functions 0–5
exist. The BIOS sits at `CS=0xF800` and writes cells at `0xF1000`. The BDOS
is the flat in-image entry at `0x2D4A` with 27 functions. This build has no
`ps2`, `sfx`, SPI or SIC calls.

### 5.3 Other UART / nano variants

- `D16NANO` flat compatibility (non-D16D): the legacy flat BIOS wrapper
  (`asm/bios_compat.asm`) sits at `CS=0x04A0`; the D16D chapter model uses the
  dense `CS=0x3000` BIOS and `SYS_BASE=0x1000` system chapters in every test,
  including the flat-map harness. The `bdos_block.asm` chapter keeps the
  42-function table when built with `D16NANO` and 27 functions otherwise; the
  flat in-kernel legacy BDOS entry (`asm/forth_nano.asm`, non-`D16D`) has 30
  entries with `D16NANO` (0..29).
- A `CONSOLE_UART` build without D16D keeps function 6 as `uart-ready`, leaves
  7–15 as the unknown stub, and keeps f23 as the old direct SIC write;
  `constat` stays at 16.
- D16D has 14 = `i2s`, 15 = `sic`, and 23 = the deprecated SIC write alias.
- `CONSOLE_MIRROR=1` (JS simulator / IDE): same function numbers; the PS/2
  setup and its pump calls are compiled out, so the machine stays idle.
- The D16D build loads the native shell `shbin` from BF before Forth when
  `start-mode` is 1; the build-time variants and shell commands are in
  [`Bootshell.md`](Bootshell.md).
- `D16MINI` serial: see `D16MINI.md` for its relocated BIOS layout; the
  console function numbers and the SWI convention stay the same.

### 5.4 I/O registers used by these calls

All are offsets in `ES=0xF000` unless noted.

| Offset | Register | Used by |
|---|---|---|
| `0x0022` | millisecond timer, low half | PS/2 state machine |
| `0x0040` | UART status (b0 RX, b1 TX, b2 overrun, b3 idle) | `putch`, `getch`, `uart-ready` |
| `0x0042` | UART data | `putch`, `getch` |
| `0x0044` | UART divisor | serial setup |
| `0x0046` | UART control (b0 reset RX, b1 reset TX) | serial setup |
| `0x0060` | keyboard/console status (b0 ready) | `getch`, `getstr`, `constat` |
| `0x0062` | keyboard/console data | `getch`, `getstr` |
| `0x0064` | echo flag (bit 7 also selects the serial mirror) | `getstr`, `uart-ready` |
| `0x0066` | display/PS2 status (bits 5/6 CLK/DATA, bit 7 frame toggle) | PS/2 send/start |
| `0x0080` | SPI control | `spi-ctrl` |
| `0x0082` | SPI status (b0 busy) | `spi-poll` |
| `0x0084` | SPI data | `spi-start`, `spi-poll` |
| `0x0086` | SPI divider | `spi-ctrl` |
| `0x00A0` | I2S sample/level | BIOS f14, sound engine, BDOS 15/17 |
| `0x00A2` | I2S control | BIOS f14, sound engine, BDOS 16 |
| `0x00A4` | I2S status | BIOS f14, BDOS 17 |
| `0x00B0` | SIC pending (W1C) | BIOS f15, IRQ handler, BDOS 20, f23 alias |
| `0x00B2` | SIC enable mask | BIOS f15, BDOS 18/19, f23 alias |
| `0x200C` | PS/2 control 6 (CLK/DATA out) | `ps2-send` |
| `0x6080` | palette pair window | `palette` |

The sample and graphics windows are addressed through their own segments
(`0xE000` and `0xF000`), not through `ES=0xF000` plus these offsets.

---

## 6. Worked examples

### 6.1 Print a character through the BIOS

```text
        LDI  'D'
        MOV  R1, R0          ; R1 = character
        LDI  2               ; putch
        SWI
```

### 6.2 Poll the console without blocking

```text
wait:
        LDI  4               ; getch
        SWI
        SMV  R1, AR0         ; R1 = byte or 0xFFFF
        LDI  0xFFFF
        CMP  R1, R0
        JZ   wait            ; run this loop with I=1
        ; R1 = the character
```

For a line, use function 5 instead: load the buffer in `R1`, put 5 in `R0`,
and execute `SWI`; repeat until the handler's `R0` is 1.

### 6.3 Look up a slice by name

The name must be NUL-terminated in the caller's `DS`; the call reads the
directory into segment `0x8000`.

```text
        LDI  name
        MOV  R1, R0          ; R1 = name pointer
        MVS  R10, CS         ; return CS
        LDI  ret
        MOV  R11, R0         ; return PC
        LDI  0x4000
        MOV  R2, R0          ; BDOS CS
        LSI  R3, 0
        LSI  R0, 2           ; function 2 = lookup
        JML  R2
        NOP
ret:
        ; R0 = first slice, or 0xFFFF/2
```

### 6.4 Read one slice into memory

`R1` = slice number, `R4` = destination offset in the caller's `DS`.

```text
        LDI  slice
        MOV  R1, R0
        LDI  dest
        MOV  R4, R0
        MVS  R10, CS
        LDI  ret
        MOV  R11, R0
        LDI  0x4000
        MOV  R2, R0
        LSI  R3, 0
        LSI  R0, 11          ; function 11 = read-slice
        JML  R2
        NOP
ret:
        ; 4 KiB copied to DS:dest, R0 = R1 = 0
```

### 6.5 Play a game sound effect

```text
        LSI  R1, 1           ; effect 1 = flap
        LDI  12
        MOV  R2, R0          ; 12 frames
        LDI  9               ; sfx
        SWI
```

Call function 10 once per frame, and function 11 from the frame loop while
the streaming noise effect (id 3) is active.

---

## 7. Related documents

- [`Bootshell.md`](Bootshell.md) — boot flow, loading variants and shell
  commands.
- [`Forth.md`](Forth.md) — the Forth kernel and the words that wrap these
  calls.
- [`../COMPFORTH.md`](../COMPFORTH.md) — boot flow and filesystem history.
- [`User-Flash.md`](User-Flash.md) — config-flash layout, slices, IF volume
  and flashing.
- [`../PS2LAYOUT.md`](../PS2LAYOUT.md) — scan-code tables and the PS/2 decoder.
- [`Memory-Map.md`](Memory-Map.md), [`Memory-Layout.md`](Memory-Layout.md) —
  the full memory and segment map.
- [`Hardware.md`](Hardware.md), [`../GFX.md`](../GFX.md) — the MMIO registers
  behind BDOS 14–26.
- [`Deep16-Prog-Man.md`](Deep16-Prog-Man.md) — the instruction set and
  delay-slot rules.
