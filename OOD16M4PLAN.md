# OOD16 M4 self-host plan

Status: Stages 0–5 (scanner, parser/symbols, AST/emitter, procedures,
records/arrays/loops, pointers/runtime traps) plus the working-set/high-data
scaling landed and simulator-verified (2026-12-30); Linker.Mod is next.  M3
IDE polish and hardware/Ted validation are deferred; the native compiler is
the active track.

## Bring-up layout

The shipping board image is still the Forth/D16D image, where the resident
shell owns `CS=0x9000` and Ted owns `0x7000`/`0x8000`.  To run a compiler and
a user program on the same device before the standalone ood16 image exists,
the M4 compiler is built as an **active-slot** `.EXE`:

| Use | Segment | Notes |
|---|---|---|
| Compiler code | `CS=0x5000` | active slot, loaded by the resident shell; own 64 K-word address space |
| Compiler data/workspace | `DS=SS=0x6000` | data base `0x2000`; stack top `0x1800`; shell pair `0x1FE0`; heap after statics |
| User target code | `0xC000` | as in OOD16MEM |
| User target data | `0xD000` | as in OOD16MEM |

`ood16/link-asm.mjs --data <hex> --data-org <hex>` gives the compiler's data
an assembler namespace (`0x100000`) while `.equ <Module>_D` stays a runtime
DS offset; `ood16/make-exe.mjs` `dataNamespace`/`dataStart` split the packaged
chunks back out.  Code and DS are separate segments, so code may grow across
the old shared-64K data boundary and all compiler data lies in low DS offsets
again.  Default `0xC000/0xD000` layout of shipped M2 fixtures is unchanged
(covered by `tests/ood16-exe.test.js`).

## Stages 0–5 — scanner, parser/symbols, AST/emitter, procedures, records/arrays, pointers/traps (landed 2026-12-30)

Source lives under `ood16/compiler/` in Oberon-2, compiled by the hosted `voc`
bootstrap compiler with `node ood16/build-compiler.mjs` (output defaults to
the ignored `ood16/build/OOD16C.EXE`).

| File | Role |
|---|---|
| `Tokens.Mod` | token categories, numeric keyword/operator ids and `Token` record (kind, id, start, len, line, col) |
| `Source.Mod` | load an `IF:` `.Mod` file through BDOS FAT12 into a packed two-characters-per-cell buffer (30 KiB logical, 15 KiB words plus a 512-cell read buffer); `Length`/`CharAt` accessors |
| `Symbols.Mod` | scoped symbol table (module, import, type, var, proc, param, const) with names as source offsets, owner/scope lookup, global data offsets, procedure parameter/local metadata, FP offsets and type/field metadata (scalar, record, array, pointer; sizes and field offsets) |
| `Ast.Mod` | AST/IR node store (`kind`, `a..e`) for expressions, statements, sequences and argument lists; 256-node bring-up capacity |
| `Scanner.Mod` | Oberon-2 lexer: identifiers, keywords, decimal/hex numbers, `0X`/`NNNX` char literals, strings, nested `(* *)` comments, operators, line/column tracking |
| `Parser.Mod` | recursive-descent parser for module/import/const/type/var/procedure declarations and the fixture statement/expression surface; builds module-body and procedure-body AST, records type descriptors, record fields/offsets, array bounds and sizes, procedure roots/parameter metadata and the first diagnostic position |
| `Emitter.Mod` | emits standalone Deep16 assembly for scalar INTEGER/BOOLEAN modules and procedures: globals/locals/parameters, value and `VAR` parameters, calls/recursion/`RETURN`, records and fields, pointer field auto-deref and `^`, fixed arrays/indexing with bounds checks, `NEW`, `DIV`/`MOD`, `FOR`/`WHILE`/`REPEAT`/`LOOP`/`EXIT`, `ASSERT`, `INC`/`DEC`, NIL/bounds/assert traps (inline halt handler), comparisons and `IF`; explicit delay slots, R0 result convention, OPV16-compatible frames |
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
self-parses of `Parser.Mod` (212 symbols, 27,519 bytes) and `Scanner.Mod`.
It emits and simulates:
- `Tiny`: `x=3, y=11`
- `Control`: `i=1, s=10`
- `Calls`: `r=6`
- `Locals`: `r=10`
- `Rec`: `r=120` (recursive `Fact(5)`)
- `VarPar`: `v=42` (`VAR` parameter write-through)
- `Loops`: `i=6, s=3` (`REPEAT`, `LOOP`, `EXIT`)
- `DivMod`: `17, 5, -3, -2, 3, 2`
- `Records`: `p.x=3, p.y=4, r=7`
- `Arrays`: `a[0..4]=0,1,4,9,16`; bounds check traps on bad index
- `Sign`: `-5`, `3`, comparisons and `NOT`/BOOLEAN
- custom `ForTest`: ascending and negative-`BY` `FOR` loops, sum `30`
- `Pointers`: two `NEW` objects, field access, `NIL`, `r=110`
- custom `PTest`: `p^` deref, zeroed `NEW`, `INC`/`DEC`, `r=9`
- `TrapBounds`, `TrapNil`, `TrapAssert`: runtime trap halts before the
  offending write/statement

Targeted ood16 tests pass: 38 pass, 0 fail (~43s on the Mac host; longer on
the Linux dev box).  Hardware execution of the M4 compiler is not attempted
yet; the simulator is the oracle.

Current compiler build: 147,946 bytes, code `0xc885` words at `CS=0x5000`,
data `0x5863` words at `DS=0x6000:0x2000` (ending `0x7863`).  `Source.Mod`
buffers 30 KiB logical in packed words (symbols 256, AST nodes 256, types 64,
record fields 96).  `ood16/link-asm.mjs` expands high `LWI`/`LDI` targets above
`0x7FFF`, supports `--data-org` separate namespaces, and `--halt-stub <words>`
accounts for the `make-exe` return-stub replacement of the entry `HLT`.

Constraints discovered in the scanner/parser/emitter stages:
- OPV16 does not support boolean `AND`/`OR`; use nested `IF`s or a `Both`
  helper.  Forward declarations require the full procedure signature.
- OPV16 does not relocate imported variables; cross-module data is passed
  through arguments/records or accessors, not exported globals.
- OPV16 limits each module to 64 string literals; parser keywords/operators
  use numeric ids in `Tokens`, builtin type names are matched numerically, and
  repeated emitter mnemonics use helper procedures.
- OPV16 does not support `MOD 2` (the frontend rewrites it to an unsupported
  bit operation); use `v - (v DIV 2) * 2` when a parity test is needed.
- The assembler's `JMP` takes a register; unconditional label jumps use
  `CMP R0, R0; JZ label; NOP`.
- `LWI`/`LDI` only reach `0x0000-0x7FFF`; linker-side expansion covers data
  and code addresses above `0x8000`.  Active-slot code and DS now use
  independent 64 K-word namespaces, so code can grow without squeezing data.
- `FOR` currently requires a constant `BY` step (literal or unary minus).
- `NEW` uses a simple inline bump allocator starting after module statics,
  with a zeroed one-cell header and zeroed fields; it has no heap overflow or
  GC path yet.  Trap handling currently halts in an inline handler; trap
  messages/trap-code reporting move to the linker/runtime stage.

## Next stages

1. **Linker** (`Linker.Mod`): module data bases, initialisation order, the
   runtime trap reporting path and the target image/`.EXE` writer, replacing
   `ood16/link-asm.mjs` on device.
2. **Bootstrap check**: compile the compiler's own modules on device with the
   previous on-device compiler and compare output byte-for-byte with the
   hosted build across the fixture suite.
3. **Remaining emitter/runtime coverage**: GC/heap growth, descriptors/guards
   and module imports beyond the current single-module emitter subset.

Deferred intentionally: M3 hosted compile/diagnostic bridge, Ted line/column
navigation, Ted serial mirror/hardware validation, and the remaining IDE
details.  Keep simulator/hosted-oracle checks for compiler output; hardware
smoke is deferred.
