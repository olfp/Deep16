# OOD16 M4 self-host plan

Status: Stages 0–3 (scanner, parser/symbols, AST/emitter, procedures/frames/
calls) plus the working-set/high-data scaling landed and simulator-verified
(2026-12-30); expanded emitter coverage and linker next.  M3 IDE polish and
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
| Compiler data/workspace | `DS=SS=0x6000` | data base `0xA800`; stack top `0x1800`; heap after statics |
| User target code | `0xC000` | as in OOD16MEM |
| User target data | `0xD000` | as in OOD16MEM |

`ood16/link-asm.mjs --data <hex>` and `ood16/make-exe.mjs` `codeSeg`/`dataSeg`/
`dataStart` options implement this layout; the default `0xC000/0xD000` layout
of shipped M2 fixtures is unchanged (covered by `tests/ood16-exe.test.js`).
When the standalone ood16 image lands, the compiler moves to the planned
`0x9000`/`0xA000`/`0xB000` map in `OOD16MEM.md`.

## Stages 0–3 — scanner, parser/symbols, AST/emitter and procedures (landed 2026-12-30)

Source lives under `ood16/compiler/` in Oberon-2, compiled by the hosted `voc`
bootstrap compiler with `node ood16/build-compiler.mjs` (output defaults to
the ignored `ood16/build/OOD16C.EXE`).

| File | Role |
|---|---|
| `Tokens.Mod` | token categories, numeric keyword/operator ids and `Token` record (kind, id, start, len, line, col) |
| `Source.Mod` | load an `IF:` `.Mod` file through BDOS FAT12 into a packed two-characters-per-cell buffer (28 KiB logical, 14 KiB words plus a 512-cell read buffer); `Length`/`CharAt` accessors |
| `Symbols.Mod` | scoped symbol table (module, import, type, var, proc, param, const) with names as source offsets, owner/scope lookup, global data offsets, procedure parameter/local metadata and FP offsets; 256-entry bring-up capacity |
| `Ast.Mod` | AST/IR node store (`kind`, `a..e`) for expressions, statements, sequences and argument lists; 256-node bring-up capacity |
| `Scanner.Mod` | Oberon-2 lexer: identifiers, keywords, decimal/hex numbers, `0X`/`NNNX` char literals, strings, nested `(* *)` comments, operators, line/column tracking |
| `Parser.Mod` | recursive-descent parser for module/import/const/type/var/procedure declarations and the fixture statement/expression surface; builds module-body and procedure-body AST, records procedure roots/parameter metadata and the first diagnostic position |
| `Emitter.Mod` | emits standalone Deep16 assembly for scalar integer/BOOLEAN module bodies and procedures: globals/locals/parameters, value and `VAR` parameters, procedure/function calls, recursion, `RETURN`, expressions/assignments, comparisons, `IF`, `WHILE` and `REPEAT`; explicit delay slots, R0 result convention, OPV16-compatible frames, `LDI`/`MOV` constant materialisation |
| `Ood16Comp.Mod` | entry module: loads `IF:HELLO.MOD`, parses it and prints `parse: ok <n>` plus `sym ...` entries (or `parse: error <code> <line>:<col>`); when the module body and defined procedures are in the emitter subset it appends `; ood16 asm begin` .. `; ood16 asm end` |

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
self-parses of `Parser.Mod` (180 symbols, 23,750 bytes) and `Scanner.Mod`.
The test emits `Tiny.Mod`, `Control.Mod`, `Calls.Mod`, `Locals.Mod`, `Rec.Mod`
and `VarPar.Mod`, assembles the listings with the JS assembler and runs them
in the simulator:
- `Tiny`: `x=3, y=11`
- `Control`: `i=1, s=10`
- `Calls`: `r=6`
- `Locals`: `r=10`
- `Rec`: `r=120` (recursive `Fact(5)`)
- `VarPar`: `v=42` (`VAR` parameter write-through)

Targeted ood16 tests pass: 38 pass, 0 fail (~22s on the Mac host; longer on
the Linux dev box).  Hardware execution of the M4 compiler is not attempted
yet; the simulator is the oracle.

Current compiler build: 118,080 bytes, code `0x966d` words at `CS=0x5000`,
data `0x5026` words at `DS=0x6000:0xa800` (ending `0xf826`).  `Source.Mod`
buffers 28 KiB logical in packed words (symbols 256, AST nodes 256).
`ood16/link-asm.mjs` expands `LWI <Module>_D+off` above `0x7FFF` into the
two-instruction `LDI`/`MOV` recipe, and expands symbolic `LDI Proc` targets
above `0x7FFF` the same way; `--halt-stub <words>` makes the code-address pass
account for the `make-exe` return-stub replacement of the entry `HLT`.  Low
address fixtures remain byte-identical.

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
- OPV16 forward declarations require the full procedure signature; a bare
  `PROCEDURE^ Name;` is only valid for no-parameter procedures.
- The assembler's `JMP` takes a register; unconditional label jumps use the
  `CMP R0, R0; JZ label; NOP` pattern.
- `LWI`/`LDI` only reach `0x0000-0x7FFF`; linker-side expansion covers data
  and code addresses above `0x8000`.  Compiler code grows up to the `0xA800`
  data base, and `--halt-stub` must match the `make-exe` return-stub word
  count so code-label expansion stays correct after EXE packaging.

## Next stages

1. **Expand emitter coverage** (`Emitter.Mod`): arrays, records, fields,
   indexing, pointers/`NEW`, `FOR`/`LOOP`/`EXIT`, `DIV`/`MOD` and runtime
   traps, then match hosted output and grow the working set beyond the
   bring-up limits (standalone ood16 image or overlay).  Add the command/file
   selection path for source names and keep the hosted `voc` build as the
   oracle until the on-device bootstrap check.
2. **Linker** (`Linker.Mod`): module data bases, initialisation order and the
   target image/`.EXE` writer, replacing `ood16/link-asm.mjs` on device.
3. **Bootstrap check**: compile the compiler's own modules on device with the
   previous on-device compiler and compare output byte-for-byte with the
   hosted build across the fixture suite.

Deferred intentionally: M3 hosted compile/diagnostic bridge, Ted line/column
navigation, Ted serial mirror/hardware validation, and the remaining IDE
details.  Keep simulator/hosted-oracle checks for compiler output; hardware
smoke is deferred.
