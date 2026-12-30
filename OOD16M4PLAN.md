# OOD16 M4 self-host plan

Status: Stages 0–1 plus the working-set/high-data scale increment landed and
simulator-verified (2026-12-30); AST/IR and emitter next.  M3 IDE polish and
hardware/Ted validation are deferred; the native compiler is the active
track.

## Bring-up layout

The shipping board image is still the Forth/D16D image, where the resident
shell owns `CS=0x9000` and Ted owns `0x7000`/`0x8000`.  To run a compiler and
a user program on the same device before the standalone ood16 image exists,
the M4 compiler is built as an **active-slot** `.EXE`:

| Use | Segment | Notes |
|---|---|---|
| Compiler code | `CS=0x5000` | active slot, loaded by the resident shell |
| Compiler data/workspace | `DS=SS=0x6000` | data base `0x6000`; stack top `0x1800`; heap after statics |
| User target code | `0xC000` | as in OOD16MEM |
| User target data | `0xD000` | as in OOD16MEM |

`ood16/link-asm.mjs --data <hex>` and `ood16/make-exe.mjs` `codeSeg`/`dataSeg`/
`dataStart` options implement this layout; the default `0xC000/0xD000` layout
of shipped M2 fixtures is unchanged (covered by `tests/ood16-exe.test.js`).
When the standalone ood16 image lands, the compiler moves to the planned
`0x9000`/`0xA000`/`0xB000` map in `OOD16MEM.md`.

## Stages 0–1 — scanner, parser and symbol tables (landed 2026-12-30)

Source lives under `ood16/compiler/` in Oberon-2, compiled by the hosted `voc`
bootstrap compiler with `node ood16/build-compiler.mjs` (output defaults to
the ignored `ood16/build/OOD16C.EXE`).

| File | Role |
|---|---|
| `Tokens.Mod` | token categories, numeric keyword/operator ids and `Token` record (kind, id, start, len, line, col) |
| `Source.Mod` | load an `IF:` `.Mod` file through BDOS FAT12 into a 20 KiB one-cell-per-char buffer; `Length`/`CharAt` accessors |
| `Symbols.Mod` | scoped symbol table (module, import, type, var, proc, param, const) with names as source offsets |
| `Scanner.Mod` | Oberon-2 lexer: identifiers, keywords, decimal/hex numbers, `0X`/`NNNX` char literals, strings, nested `(* *)` comments, operators, line/column tracking |
| `Parser.Mod` | recursive-descent parser for module/import/const/type/var/procedure declarations and the fixture statement/expression surface; records the first diagnostic position |
| `Ood16Comp.Mod` | entry module: loads `IF:HELLO.MOD`, parses it and prints `parse: ok <n>` plus `sym <kind> <scope> <line>:<col> <name>` entries (or `parse: error <code> <line>:<col>`) |

Build and validation:

```sh
node ood16/build-compiler.mjs [--voc PATH] [--out FILE]
```

The default output is the ignored `ood16/build/OOD16C.EXE`; without `--voc`,
the builder resolves `VOC`, `voc` on `PATH`, then the `check-voc.mjs`
locations.  `tests/ood16-compiler.test.js` builds through hosted `voc`, runs
`OOD16C.EXE` from the resident shell, and checks the exact symbol report for a
rich fixture, `IfRoundTrip.Mod` (49 symbols), three diagnostics (wrong module
name, missing `THEN`, empty module body), the missing-file path, and on-device
self-parses of `Parser.Mod` (116 symbols) and `Scanner.Mod`.  All 50 fixture
`.Mod` files parse without diagnostics, as do all six compiler `.Mod` files
(including `Parser.Mod`, 16,445 bytes, 116 symbols, and `Scanner.Mod`).
Hardware execution of the M4 compiler is not attempted yet; the simulator is
the oracle.

Current compiler build: 86,572 bytes, code `0x49e2` words at `CS=0x5000`,
data `0x5f27` words at `DS=0x6000:0x6000` (ending `0xbf27`).  `Source.Mod`
now buffers 20 KiB.  `ood16/link-asm.mjs` expands `LWI <Module>_D+off` above
`0x7FFF` into the two-instruction `LDI`/`MOV` recipe, so compiler statics can
use the full 64 K-word data segment while low-address fixtures remain
byte-identical.  All six compiler `.Mod` files, including `Parser.Mod`
(16,445 bytes, 116 symbols) and `Scanner.Mod`, now parse on device.

Constraints discovered in the scanner/parser stages:
- OPV16 does not support boolean `AND`/`OR`; use nested `IF`s.
- OPV16 does not relocate imported variables (all imported var references
  resolve to module base + 0); cross-module data is passed through procedure
  arguments/records or accessors, not exported globals.
- OPV16 limits each module to 64 string literals; parser keywords/operators
  use numeric ids from `Tokens` instead of literals.
- `LWI`/`LDI` only reach `0x0000-0x7FFF`; linker-side expansion covers data
  addresses above `0x8000`.  Compiler code offsets still stay below the data
  base (`0x6000`), and calls use `LDI` targets below `0x8000`.

## Next stages

1. **AST/IR and lowering.** Add an AST/IR that fits the compiler working set
   (20 KiB source buffer, statics up to `0xFFFF` via linker expansion, spare
   `0x7000`/`0x8000` segment if needed) and the command/file selection path
   for source names.  Add new compiler modules to `COMPILER_MODULES` in
   `build-compiler.mjs` and keep the hosted `voc` build as the oracle until
   the on-device bootstrap check.
2. **Emitter** (`Emitter.Mod`): lower the AST/IR and emit Deep16
   instructions/assembly or a direct image; keep the `js/ood16_emitter.js`
   contracts (R0-only `LDI`, explicit delay slots, `JML` pairs).
3. **Linker** (`Linker.Mod`): module data bases, initialisation order and the
   target image/`.EXE` writer, replacing `ood16/link-asm.mjs` on device.
4. **Bootstrap check**: compile the compiler's own modules on device with the
   previous on-device compiler and compare output byte-for-byte with the
   hosted build across the fixture suite.

Deferred intentionally: M3 hosted compile/diagnostic bridge, Ted line/column
navigation, Ted serial mirror/hardware validation, and the remaining IDE
details.  Keep simulator/hosted-oracle checks for compiler output; hardware
smoke is deferred.
