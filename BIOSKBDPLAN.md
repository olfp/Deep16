# BIOSKBDPLAN — PS/2 setup in the BIOS

Status: **implemented**, 2026-12-05. This note covers one requirement: the
keyboard must work even when a config-flash slice fails to load. It does not
move the BDOS; the BDOS can stay in `essentials`.

The final shape is a non-blocking BIOS state machine: BIOS function 8 arms the
fast-path enable/fallback-reset sequence, `binit` starts it, and BIOS function
24 performs one bounded step and returns the state. The kernel polls function
24 after `binit`, before the banner and the boot script, so the keyboard is
ready when Forth starts. The console poll points (functions 4, 5, 12 and 16)
remain as the fallback for a late keyboard. `ps2` calls BIOS function 8
directly and `boot-finish` no longer touches the keyboard. The BDOS function 9
entry is retired, and the old flat/BDOS copies are gone.

**Update 2026-12-07.** The first version started the machine but left it to the
console polls, so the reset ran at the prompt while the user typed and a
corrupted host frame left the keyboard waiting for a resend. The boot menu was
not the right place to finish it: Forth had already started. The setup now
finishes before the banner via a kernel loop over BIOS function 24, using a
1200 ms settle, an `0xF4` enable with frame-toggle ACK detection and up to
eight retries, and only then an `0xFF`/1200 ms BAT/eight-enable fallback. The
settle drains the receiver first (a warm keyboard can still hold the host off),
and the sender waits for idle CLK/DATA before starting a frame.

## The problem

The current keyboard path is:

```text
boot script
  -> s" essentials" need
  -> boot-once
  -> boot-finish
  -> bd
  -> the BDOS binary slice
  -> ps2
  -> BDOS function 9
```

The kernel's `ps2` word is a thin wrapper over BDOS function 9. Function 9
does the long PS/2 reset, waits out the keyboard's power-on self-test, sends
`0xFF` and `0xF4`, and flushes the receiver. The boot image stages only the
read-slice BDOS core, so that routine is not available until `bd` has loaded
the full BDOS chapter from its slice.

That makes the keyboard depend on `essentials` and on the `bdos` slice. If
`essentials` fails to compile, or the `bdos` slice is missing/corrupt, the
boot can reach the prompt without a working keyboard.

The low-level PS/2 host helpers already live in the system layer
(`bps2_send`, `bps2_wait_ticks`, `bps2_wait_frame`), and BIOS `binit` already
performs basic console/keyboard setup. What is still slice-dependent is the
long reset/enable sequence.

## The decision

**Move the full PS/2 setup routine into the BIOS and make `ps2` call the BIOS
directly.**

The BIOS is the hardware layer: it is always resident in the boot image, it
runs before any slice, and `binit` is already the place where the keyboard is
brought up. Keeping the long reset there means no slice, no BDOS chapter and
no `essentials` load is needed for the keyboard to work.

The BDOS remains in `essentials` for the file and console services it already
provides. Only keyboard initialization moves.

## Design

1. **Consolidate the PS/2 routine in the BIOS block.**
   - Keep the existing host helpers (`bps2_send`, `bps2_wait_ticks`,
     `bps2_wait_frame`) in the BIOS.
   - Move the reset/BAT/enable/flush sequence now in `bdos_ps2_init` into the
     BIOS as the single implementation.
   - Do not keep a second copy in the BDOS chapter; either remove it or make
     BDOS function 9 delegate to the BIOS routine.

2. **Expose it as a BIOS function.**
   - The BIOS already has a PS/2 "send one byte" function and an "re-run the
     init without clearing" function (function 8 in the current comments).
     Use function 8 for the full setup if it is present; otherwise add one
     explicit BIOS function number and document it.
   - `binit` calls the same routine, so a normal boot brings the keyboard up
     before the menu or the prompt.

3. **Make the kernel `ps2` word call the BIOS.**
   - `word_ps2_init` should call the BIOS function directly instead of BDOS
     function 9.
   - The existing post-binit cleanup (SCR home, OAM clear, ES/SCR restore)
     stays in the kernel wrapper.

4. **Leave the BDOS path harmless.**
   - If BDOS function 9 remains for compatibility, make it call the same BIOS
     routine, or retire it once no caller needs it.
   - The boot script no longer needs `boot-finish` for keyboard setup.
     `boot-once` can stay for the banner/BDOS top-level effects, or be
     simplified once the keyboard is independent.

5. **Boot order.**
   - The keyboard is ready from `binit`/BIOS, before `1 screen`.
   - `s" essentials" need`, `boot-dict` and `boot-once` continue to handle the
     rest of the system.
   - A missing or failed `essentials`/`edit`/`bdos` slice no longer leaves the
     keyboard dead.

## Costs and risks

- **BIOS space.** The BIOS block is already large. The reset/enable wrapper is
  small compared with the existing host helpers, but the image layout checks
  in `scripts/make_image.mjs` must still pass, and the build-id/CRC pins in
  `tests/linker.test.js` will move.
- **Boot latency.** The routine deliberately waits for the keyboard's
  power-on self-test and retries the enable several times; that can take a
  second or two. Doing it in `binit` makes every boot pay it. The existing
  code already skips when no keyboard is present, and the wait is required for
  keyboards that miss their own BAT. If the latency is unacceptable, keep the
  fast host setup in `binit` and make the long retry a best-effort BIOS call
  that can run after the console is usable.
- **One implementation.** The kernel and BDOS currently carry copies of the
  PS/2 code. The move must leave one implementation; otherwise the copies will
  drift.
- **Build variants.** `CONSOLE_UART` builds keep the no-op path. The D16D
  board and the simulator keyboard model need the new BIOS entry.
- **Tests.** The keyboard/boot tests and the segmented/nano boot tests must
  still pass, and the BIOS size/CRC checks must be updated deliberately.

## Acceptance criteria

- A board with `essentials`, `edit` or the BDOS slice missing/failing still
  reaches the prompt with a working PS/2 keyboard.
- The kernel `ps2` word works without loading the BDOS chapter.
- A normal boot still reaches the menu/prompt and the existing keyboard tests
  pass.
- The image fits the BIOS/stack limits and the full suite is green.
- `LILANATIVE.md`, `lila/native/README.md`, `COMPFORTH.md`, `LILASTATUS` and
  `LILADEVFULL.md` describe the new keyboard path.

## Not in scope

- Moving the BDOS out of `essentials`.
- Changing the file/console BDOS services.
- The native editor and the `edit` slice.
