# OOD16 M4 self-host plan

Status: Stage 0 scanner landed and simulator-verified (2026-12-30); parser and
symbol tables next. M3 IDE polish and hardware/Ted validation are deferred;
the native compiler is the active track.

## Bring-up layout

The shipping board image is still the Forth/D16D image, where the resident
shell owns `CS=0x9000` and Ted owns `0x7000`/`0x8000`.  To run a compiler and
a user program on the same device before the standalone ood16 image exists,
the M4 compiler is built as an **active-slot** `.EXE`:

| Use | Segment | Notes |
|---|---|---|
| Compiler code | `CS=0x5000` | active slot, loaded by the resident shell |
| Compiler data/workspace | `DS=SS=0x6000` | data base `0x3000`; stack top `0x1800`; heap after statics |
| User target code | `0xC000` | as in OOD16MEM |
| User target data | `0xD000` | as in OOD16MEM |

`ood16/link-asm.mjs --data <hex>` and `ood16/make-exe.mjs` `codeSeg`/`dataSeg`/
`dataStart` options implement this layout; the default `0xC000/0xD000` layout
of shipped M2 fixtures is unchanged (covered by `tests/ood16-exe.test.js`).
When the standalone ood16 image lands, the compiler moves to the planned
`0x9000`/`0xA000`/`0xB000` map in `OOD16MEM.md`.

## Stage 0 — scanner (landed 2026-12-30)

Source lives under `ood16/compiler/` in Oberon-2, compiled by the hosted `voc`
bootstrap compiler with `node ood16/build-compiler.mjs` (output defaults to
the ignored `ood16/build/OOD16C.EXE`).

| File | Role |
|---|---|
| `Tokens.Mod` | token category constants and `Token` record (kind, start, len, line, col) |
| `Source.Mod` | load an `IF:` `.Mod` file through BDOS FAT12 into an 8 KiB one-cell-per-char buffer; `Length`/`CharAt` accessors |
| `Scanner.Mod` | Oberon-2 lexer: identifiers, keywords, decimal/hex numbers, `0X`/`NNNX` char literals, strings, nested `(* *)` comments, operators, line/column tracking |
| `Ood16Comp.Mod` | entry module: loads `IF:HELLO.MOD` and prints `kind line:col lexeme` per token, then EOF |

`tests/ood16-compiler.test.js` builds `OOD16C.EXE` with hosted `voc`, boots
the shell in the JS simulator with a FAT12 IF volume containing `HELLO.MOD`,
runs the compiler and checks the exact token stream plus the missing-file
error path.  The test skips when no host `voc` is available.

Build and validation:

```sh
node ood16/build-compiler.mjs [--voc PATH] [--out FILE]
```

The default output is the ignored `ood16/build/OOD16C.EXE`; without `--voc`,
the builder resolves `VOC`, `voc` on `PATH`, then the `check-voc.mjs`
locations.  The current build is 35,932 bytes: code `0x2327` words at
`CS=0x5000`, data `0x22fa` words at `DS=0x6000:0x3000`.  The scanner test
builds through hosted `voc`, runs `OOD16C.EXE` from the resident shell, and
checks both the exact `IF:HELLO.MOD` token stream and the
`scan: load failed -2` missing-file path.  `tests/ood16-compiler.test.js` plus
`tests/ood16-exe.test.js` pass 6/6 locally.  Hardware execution of the M4
compiler is not attempted yet; the simulator is the oracle.

Constraints discovered in the scanner stage:
- OPV16 does not support boolean `AND`/`OR`; use nested `IF`s.
- OPV16 does not relocate imported variables (all imported var references
  resolve to module base + 0); cross-module data is passed through procedure
  arguments/records or accessors, not exported globals.
- `LWI`/`LDI` only reach `0x0000-0x7FFF`, so compiler code/statics offsets must
  stay below `0x8000`; the current code uses `0x2327` words and statics start
  at `0x3000`, currently occupying `0x22fa` words and ending before `0x6000`.

## Next stages

1. **Parser and symbol tables** (`Parser.Mod`, `Symbols.Mod`): consume
   `Tokens.Token` records, parse module headers/imports/declarations/
   statements and build a symbol table; report line/column diagnostics.  Add
   new compiler modules to `COMPILER_MODULES` in `build-compiler.mjs` and keep
   the hosted `voc` build as the oracle until the on-device bootstrap check.
2. **Emitter** (`Emitter.Mod`): emit Deep16 instructions/assembly or a direct
   image; keep the `js/ood16_emitter.js` contracts (R0-only `LDI`, explicit
   delay slots, `JML` pairs).
3. **Linker** (`Linker.Mod`): module data bases, initialisation order and the
   target image/`.EXE` writer, replacing `ood16/link-asm.mjs` on device.
4. **Bootstrap check**: compile the compiler's own modules on device with the
   previous on-device compiler and compare output byte-for-byte with the
   hosted build across the fixture suite.

Deferred intentionally: M3 hosted compile/diagnostic bridge, Ted line/column
navigation, Ted serial mirror/hardware validation, and the remaining IDE
details.  Keep simulator/hosted-oracle checks for compiler output; hardware
smoke is deferred.
