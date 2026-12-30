# OOD16 M4 self-host plan

Status: Stages 0–2 (scanner, parser/symbols, AST and first emitter) plus the
working-set/high-data scaling landed and simulator-verified (2026-12-30);
expanded emitter coverage and linker next.  M3 IDE polish and hardware/Ted
validation are deferred; the native compiler is the active track.

## Bring-up layout

The shipping board image is still the Forth/D16D image, where the resident
shell owns `CS=0x9000` and Ted owns `0x7000`/`0x8000`.  To run a compiler and
a user program on the same device before the standalone ood16 image exists,
the M4 compiler is built as an **active-slot** `.EXE`:

| Use | Segment | Notes |
|---|---|---|
| Compiler code | `CS=0x5000` | active slot, loaded by the resident shell |
| Compiler data/workspace | `DS=SS=0x6000` | data base `0x8000`; stack top `0x1800`; heap after statics |
| User target code | `0xC000` | as in OOD16MEM |
| User target data | `0xD000` | as in OOD16MEM |

`ood16/link-asm.mjs --data <hex>` and `ood16/make-exe.mjs` `codeSeg`/`dataSeg`/
`dataStart` options implement this layout; the default `0xC000/0xD000` layout
of shipped M2 fixtures is unchanged (covered by `tests/ood16-exe.test.js`).
When the standalone ood16 image lands, the compiler moves to the planned
`0x9000`/`0xA000`/`0xB000` map in `OOD16MEM.md`.

## Stages 0–2 — scanner, parser, symbols, AST and emitter (landed 2026-12-30)

Source lives under `ood16/compiler/` in Oberon-2, compiled by the hosted `voc`
bootstrap compiler with `node ood16/build-compiler.mjs` (output defaults to
the ignored `ood16/build/OOD16C.EXE`).

| File | Role |
|---|---|
| `Tokens.Mod` | token categories, numeric keyword/operator ids and `Token` record (kind, id, start, len, line, col) |
| `Source.Mod` | load an `IF:` `.Mod` file through BDOS FAT12 into a 24 KiB one-cell-per-char buffer; `Length`/`CharAt` accessors |
| `Symbols.Mod` | scoped symbol table (module, import, type, var, proc, param, const) with names as source offsets and global data offsets; 256-entry bring-up capacity |
| `Ast.Mod` | AST/IR node store (`kind`, `a..e`) for expressions, statements, sequences and argument lists; 512-node bring-up capacity |
| `Scanner.Mod` | Oberon-2 lexer: identifiers, keywords, decimal/hex numbers, `0X`/`NNNX` char literals, strings, nested `(* *)` comments, operators, line/column tracking |
| `Parser.Mod` | recursive-descent parser for module/import/const/type/var/procedure declarations and the fixture statement/expression surface; builds module-body AST and records the first diagnostic position |
| `Emitter.Mod` | emits standalone Deep16 assembly for global-integer expressions/assignments, comparisons, `IF`, `WHILE` and `REPEAT`; explicit delay slots, R0 result convention, `LDI`/`MOV` constant materialisation |
| `Ood16Comp.Mod` | entry module: loads `IF:HELLO.MOD`, parses it and prints `parse: ok <n>` plus `sym ...` entries (or `parse: error <code> <line>:<col>`); when the module body is in the emitter subset it appends `; ood16 asm begin` .. `; ood16 asm end` |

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
self-parses of `Parser.Mod` (168 symbols) and `Scanner.Mod`.  All 50 fixture
`.Mod` files parse without diagnostics.  It also emits `Tiny.Mod` and
`Control.Mod`, assembles the emitted listings with the JS assembler and runs
them in the simulator: `Tiny` ends `x=3, y=11`; `Control` ends `i=1, s=10`.
Hardware execution of the M4 compiler is not attempted yet; the simulator is
the oracle.  The compiler test is dominated by loading and stepping
`OOD16C.EXE` in the simulator (~18s on the Mac host, ~2 minutes on the Linux
dev box).

Current compiler build: 123,230 bytes, code `0x7995` words at `CS=0x5000`,
data `0x770d` words at `DS=0x6000:0x8000` (ending `0xf70d`).  `Source.Mod`
now buffers 24 KiB (symbols 256, AST nodes 512).  `ood16/link-asm.mjs` expands
`LWI <Module>_D+off` above `0x7FFF` into the two-instruction `LDI`/`MOV`
recipe, so compiler statics can use the full 64 K-word data segment while
low-address fixtures remain byte-identical.

Constraints discovered in the scanner/parser/emitter stages:
- OPV16 does not support boolean `AND`/`OR`; use nested `IF`s or a `Both`
  helper.
- OPV16 does not relocate imported variables (all imported var references
  resolve to module base + 0); cross-module data is passed through procedure
  arguments/records or accessors, not exported globals.
- OPV16 limits each module to 64 string literals; parser keywords/operators
  use numeric ids from `Tokens`, and repeated emitter mnemonics use helper
  procedures.
- OPV16 does not support `MOD 2` (the frontend rewrites it to an unsupported
  bit operation); use `v - (v DIV 2) * 2` when a parity test is needed.
- `LWI`/`LDI` only reach `0x0000-0x7FFF`; linker-side expansion covers data
  addresses above `0x8000`.  Compiler code offsets stay below the data base
  (`0x8000`), and calls use `LDI` targets below `0x8000`.

## Next stages

1. **Expand emitter coverage** (`Emitter.Mod`): procedures/frames/calls,
   arrays/records/pointers, `FOR`/`LOOP`/`EXIT`/`RETURN`, DIV/MOD and runtime
   traps, then match hosted output and grow the AST/working set beyond the
   512-node/64 K-word data-segment bring-up limits (spare `0x7000`/`0x8000`
   segment or standalone ood16 image).  Add the command/file selection path
   for source names and keep the hosted `voc` build as the oracle until the
   on-device bootstrap check.
2. **Linker** (`Linker.Mod`): module data bases, initialisation order and the
   target image/`.EXE` writer, replacing `ood16/link-asm.mjs` on device.
3. **Bootstrap check**: compile the compiler's own modules on device with the
   previous on-device compiler and compare output byte-for-byte with the
   hosted build across the fixture suite.

Deferred intentionally: M3 hosted compile/diagnostic bridge, Ted line/column
navigation, Ted serial mirror/hardware validation, and the remaining IDE
details.  Keep simulator/hosted-oracle checks for compiler output; hardware
smoke is deferred.
