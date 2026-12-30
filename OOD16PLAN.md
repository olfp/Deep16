# OOD16PLAN — Oberon-2 on Deep16, ordered by risk

Status: plan of record, 2026-12-12; revised 2026-12-13 with the target, image
and service-base decisions; updated 2026-12-30 with M3 hardware validation and
M4 on-device linker status. Supersedes the schedule in §§6–8 of the shared
planning transcript ("Deep16 & ood16 Architecture and Planning"); keeps its
goal and its research. Companions: `OOD16MEM.md` (segment audit and map),
`OOD16VOC.md` (the voc backend decision), `OOD16M3PLAN.md` (Ted/menu M3 plan),
`OOD16M4PLAN.md` (self-host bootstrap plan), `MEMFIXPLAN.md` (chapters, thin
linker), `MEMLAYOUT.md` (audit), `LUAHEAP.md` (heap design), `LILADEVFULL.md`
(the on-device compiler that exists today), `doc/Deep16-Arch.md` (ISA).

## 0. Goal, scope, non-goals

**Goal:** a self-hosted Oberon-2 compiler and Turbo-Pascal-3-style IDE on
Deep16 — scan, parse, type-check, emit Deep16 code, and run the result, all on
the device, with no workstation in the loop once self-hosted.

**Scope of this file:** the order the work runs in, the decisions that must be
settled before each batch starts, and what proves a batch done. It is not an
implementation spec; each milestone gets its own note when it starts.

**Non-goals at this stage:**

* No ISA change. `phys = (segment << 4) + offset` stays, delay slots stay,
  `LDI`-writes-`R0` stays.
* No new editor, terminal or collector implementation. `src/rt/Ide.Mod`,
  `Heap.Mod` and `Trap.Mod` from the transcript are replaced by ports onto
  what already runs on the device (§6).
* No full Oberon-2 library. `Out`, `Files`, `Strings` are in scope; `Texts`,
  the module loader and the display system are not, until M2 proves the
  substrate.
* No promise of the transcript's LOC or hour totals. They are not measurements
  and the work mix they assume is wrong (§2.6).

## 1. What the source plan gets right

* **Bootstrap through `voc`, not from scratch.** Debugging semantics and
  instruction emission at the same time is the failure mode this avoids.
  Reusing the ETH OP2 scanner, parser, type checker and symbol tables is
  correct and is the cheapest compliance available.
* **Single-segment data model.** Heap, globals and stack in one DS; 16-bit
  word offsets for pointers; far calls (`JML`) across code chapters. Right
  answer for a 16-bit word-addressed machine — and now the only representable
  one: `ADDRESS` is one 16-bit cell, so far pointers cannot exist as a type
  (`OOD16VOC.md` §5).
* **Chapters, not a flat image.** `MEMFIXPLAN.md` already establishes that a
  monolithic binary is what produced COL-01…COL-08; a code generator must
  emit chapters from day one, not be retrofitted.
* **Shadow registers instead of stack saves** for interrupt entry, and `ILL`
  at vector 0 as the soft-FPU door. Both already implemented; the runtime can
  rely on them.

## 2. Corrections the tree forces

The transcript's §§6–8 were written without checking the current tree. Each
row below is a conflict the tree exposes, not a preference.

| Transcript | The tree |
|---|---|
| Target is **D16MINI 1.1** (1 M-word PSRAM) | `MEMLAYOUT.md` and `MEMFIXPLAN.md` list D16MINI as **archived and ignored**; the live board is **D16nano** (§3) |
| IDE code at `CS=0x9000` | ted owns it in the Forth image (`asm/ted.asm:10`; `MEMFIXPLAN.md:94`'s ILL earmark was already taken). Free in ood16's own image (`OOD16MEM.md` §5) |
| User target at `CS=0xB000` | LILA's heap owns the whole segment in the Forth image (`LUAHEAP.md:377`); free in ood16's. The real ceiling is `0xE000` — the sound window — not `0xBFFF` |
| `Emit.LoadImmediate(reg, val)` | `LDI` **always writes `R0`** (`doc/Deep16-Arch.md:57`); every constant load into another register is `LDI` + `MOV` |
| "Adapt ETH OP2 modules (OPB, OPM, OPS)" | OP2 targets the NS32032: 32-bit, byte-addressed, flat, no delay slots, flags set by every load. Only the frontend transfers (§2.5) |
| Seven subsystems, no library column | Oberon-2 without `Out`/`Files`/`Strings` is not a language; the target library over BDOS is a subsystem and is missing (§2.7) |
| IDE shell is subsystem 2 of 7 | It teaches nothing about code generation, and it is the largest non-compiler work item. Ordering it first puts the schedule's biggest fixed cost ahead of its biggest risk (§4) |

### 2.1 `CS` and `DS` are the same address space

Both are 16-bit values fed to the same `(segment << 4) + offset`, so
`CS=0xC000` and `DS=0xC000` name the **same 64 K-word window**, and a segment
number alone never proves a window is free. This is why `OOD16MEM.md` works in
physical ranges: the usable space ends at `0xDFFFF` because `0xE000` is the
sound window and `0xF000` is MMIO, and a map that runs past that does not fail
at link time — it silently writes into something that is not memory.

### 2.2 `LDI` is R0-only, and that shapes the register allocator

The truth table in `doc/Deep16-Arch.md` is explicit: `LDI` has no destination
field. A code generator that assumes "load immediate into any register" is
wrong on its first constant. The emitter contract must say so
(`LoadImmediate` clobbers `R0` unless the target is `R0`), and the allocator
must treat `R0` as reserved across every immediate materialisation. This is not
a detail to discover in M1.

### 2.3 Every branch has a delay slot

`EmitBranch` that only writes the branch is a broken emitter that passes
straight-line tests. The contract is: a branch is emitted with its slot
already filled, or with an explicit `NOP`. `MEMFIXPLAN`'s COL-05 backpatcher
is the precedent; reuse its rule rather than inventing a second one.

### 2.4 `JML` needs an even register pair

Far calls encode `Rx` even and read `Rx:Rx+1`. The BDOS ABI already returns
through `R10:R11` for this reason. Any second far-call convention the compiler
introduces must use an even base and must not overlap `R10:R11` while a BDOS
call is in flight.

### 2.5 "Reuse voc" means reuse the frontend, write the backend

`voc` compiles to C. Getting Deep16 instructions out of it is a new backend,
not an adaptation: word addressing, 15-bit immediates with the `0x4000–0xBFFF`
hole, delayed branches, segmented far calls, flags untouched by loads. The
transcript's split — 5,000 LOC of 22,000 for codegen — reverses the real
distribution. The frontend is the part that transfers cleanly; the backend and
the runtime library are the project.

Confirmed by reading voc (`OOD16VOC.md`): `OPS`/`OPP`/`OPT`/`OPB` are
target-neutral and transfer; `OPV`+`OPC` are a C source printer with 373
emission sites and 79 runtime macros, and the C backend has no register model
at all (`MaxRegNr = -1`), so allocation is new work rather than something
inherited.

### 2.6 The estimates are not measurements

The transcript's 700–1,000 h assumes the codegen is the cheap third. Re-based
on §2.5 and §2.7, the backend plus library is the majority. This plan therefore
does not publish hour totals; each milestone publishes a done-criterion and the
work stops when it is met.

### 2.7 The runtime library is a milestone, not a footnote

`Out.String`, `Out.Int`, `Files`, `Strings` and `NEW`/GC are the difference
between "a compiler" and "a language". On device they sit on BDOS
(`CS=0x4000`, entry by `JML R2`, `R0`=fn, `R1`=arg, return `R10:R11`) — an
interface with 30 functions and no Oberon binding today.

### 2.8 An ALU write to R15: the jump D16nano gets wrong

`ADD R15, Rs` is meant to be the ISA's **one non-delayed register-relative
jump**: `PC ← PC + 1 + Rs`, 16 bits of range. The JS core does exactly that.
The cores disagreed, and `!!ADDFIXRTL.md` (commit `70587cb`, which supersedes
`RTLERR.md`) settles which side is right:

* `rtl/deep16_core.sv` (the five-stage D16) **already honours** any ALU write to
  R15 — the EX write path patches the PC for every class of instruction, not
  only for `LD R15` and SWI.
* `rtl/deep16_core3.sv` (D16nano, the core the tile build uses) has the same
  write path, but **reads R15 as 0**: the operand read uses the raw register
  file, whose index 15 is unused. `ADD R15, Rs` therefore computes `0 + Rs` and
  jumps to `Rs`.
* The fix is specified and simulation-verified; Gowin P&R was still to run when
  this was written.

**This corrects an earlier note in this file**, which concluded that both cores
discard the write and that the simulator was the outlier. The reverse is true.

What it means here:

* `Ood16Emitter.requireGpr()` **still refuses** ALU writes to R15, because the
  board cannot run them yet. That is a compatibility decision, not a belief
  about the ISA.
* When the fix ships, `LongJump` (§33) can become **one instruction** —
  `ADD R15, R4` — instead of `LDI` + `MOV` + `JMP`, and the code-density
  pressure that shaped §31 and §33 drops with it.

## 3. Decision: D16nano, plus the simulation IDE

**Target:** the D16nano board for execution, and the 1 M-word screen simulator
(`D16SIM`) as the development and debugging surface. Committed 2026-12-13.

The two are consistent, because the simulator translates
`(segment << 4) + offset` for every access (`js/deep16_simulator.js:633`) and
allocates the full 1 M-word window (`:375`). The same segmented image runs in
both; only the console differs.

**ood16 is its own image.** When it runs, the Forth kernel, the LILA heap, ted
and the game slices are not resident (D16MINI is out of scope as archived).
That removes every runtime claim on `0x0600`–`0xD000` and makes the segment
question answerable now rather than after a redesign: **`OOD16MEM.md`** carries
the audit and the map. In short:

| Use | Segment |
|---|---|
| ood16 compiler + IDE code | `0x9000` |
| ood16 workspace (gap buffer, AST, symbols) | `0xA000` |
| spare workspace | `0xB000` |
| user target code | `0xC000` |
| user data, `DS = SS` (heap up, stack down) | `0xD000` |

`0x0000` (boot stub, entry `0x0100`, vectors), `0x3000` (BIOS/ILL/FloatLib) and
`0x4000` (BDOS) are kept; `0xE000` (sound) and `0xF000` (MMIO, boot ROM) are
hardware. `OOD16MEM.md` also records the Forth-image claims — ted on `0x9000`,
LILA on `0xB000` — so they are not reclaimed in any build where that system is
still resident.

**ood16 builds on BIOS and BDOS.** Decided 2026-12-13. The BIOS chapter
supplies console, keyboard, the ILL/soft-FP trap path and FloatLib; the BDOS
chapter supplies the file and slice services. ood16 supplies the language, the
runtime, the compiler and the IDE — it does not re-implement the operating
system. Consequence: M2 is a *binding* layer over the `JML R2` ABI, not a
driver-writing milestone, and any Oberon-2 library module that needs a service
BDOS does not expose is out of scope rather than a reason to grow a driver.

**Required before M1:** the linker must learn the segment table in
`OOD16MEM.md` §0, because `MEMFIXPLAN.md:686` claims an overlap check that
`js/deep16_linker.js` does not implement.

## 4. Milestones

Ordered by risk retired per unit of work. Each milestone is independently
useful and independently abandonable.

### M0 — Backend, hosted, in the simulator

**Goal:** prove that Deep16 machine code of acceptable quality can be produced
from Oberon-2 source before anything device-specific is built.

**Deliverables:** a `voc`-driven driver that reads a `.Mod` and emits `.asm`;
an emitter that satisfies §2.2–§2.4 by construction; coverage for integers,
`IF`/`ELSIF`/`WHILE`/`REPEAT`, `CASE`, procedure calls, and constant
materialisation across the `LDI` hole.

**Landed (2026-12-13):** `js/ood16_emitter.js` — `Ood16Emitter` and
`Ood16Codegen`, the backend half. The three contracts are enforced by the API
rather than by comment: `lwi()` is the only constant path and documents the R0
clobber, `branch()`/`jmpReg()`/`callReg()` require a delay-slot argument, and
`jmp` lowers to `CMP R0,R0; JZ` because the ISA has no unconditional relative
branch. `tests/ood16-emit.test.js` proves the contracts in the simulator:
constant synthesis on both sides of the `LDI` hole, taken and not-taken delay
slots whose slot instruction must run, `LINK` returning past the slot, a frame
that restores SP, flags surviving a load between `CMP` and the branch, and a
TAC counted loop.

**Not yet landed:** the `voc` adapter. The spike that settles its shape is
`OOD16VOC.md`: the Deep16 backend is a **sibling traversal inside voc**
(`OPV16` + helpers) beside the C one, reusing `OPS`/`OPP`/`OPT`/`OPB`
unchanged. voc's backend is a C printer — 373 emission sites and 79 `__NAME`
runtime macros — so the port is a new traversal, not a new emitter module, and
the 79 macros are the M1/M2 checklist. The JS emitter remains the spec and
oracle; the shipped backend will re-implement its contracts in Oberon.

**First task for `OPV16`:** the `OPM` cell model (`OOD16VOC.md` §5). `ADDRESS`
is a 16-bit word offset and every size is a cell count, which no existing voc
model letter expresses; the traversal reads every size from it, so it lands
first and is verified by the symbol-file sizes of a two-field record.

**Landed (2026-12-13):** `~/voc-ood16` on branch `deep16`, commit `c6b808b`,
pinned to upstream `61d12d7`. Model `D` sets the cell sizes, and `MaxIndex`
follows the 16-bit address width instead of `AddressSize` — verified by
`ARRAY 40000` being rejected with err 63 under `-OD` and accepted under the
default model (`OOD16VOC.md` §11.4).

**`OPV16` (fork `014f546`, `b4605a9`, `dfd8e58`, `0f37bb2`):** `voc -OD`
emits Deep16 assembly for a module body with INTEGER variables, assignment,
`+ - *`, signed comparisons, `NOT`, `IF`/`WHILE`/`REPEAT`/`LOOP`/`EXIT`,
procedures and functions with value and `VAR` parameters including recursion,
record field selection, static array indexing, `DIV`/`MOD`, and `LONGINT`
arithmetic and comparison. Thirteen fixtures in `ood16/fixtures/` compile and
run in the JS core, all verified with `DS = 0x1000` so data cannot overlap code
(`OOD16VOC.md` §12–§15). `DIV` is the first operator that needs the runtime on
core3, where it is an `ILL` trap — a preview of M1.

**Imports and linking (fork `387c996`):** labels are module-qualified
(`Out_Char`), `ood16/link-asm.mjs` combines separately compiled modules by
concatenation, and a fixture imports `Out`, links against a hand-written
console stub and prints `Hi` through the simulator's UART queue
(`OOD16VOC.md` §16).

**Pointers and `NEW` (fork `13c7424`):** `POINTER TO RECORD`, `p^`, field
selection through a pointer, `NIL`, and a bump allocator whose base is
`dataEnd` (`OOD16VOC.md` §17). There is no free, no collection and no overflow
check — that gap is M1, and it is now the largest thing standing between this
backend and a program that can run for more than a moment.

**Allocation seam and linker guard:** `NEW` calls `Heap_Alloc` so M1 can
replace the allocator without touching codegen. Doing so exposed that linked
modules alias their globals (each numbers them from DS offset 0) and that
non-entry module bodies never run; the linker now refuses two modules with
data instead of corrupting them silently (`OOD16VOC.md` §18). Data relocation
and module initialisation are the prerequisites for a stateful runtime.

**Both are now done** (fork `5e0c2f1`): statics are addressed as
`<module>_D+offset` and the linker assigns bases and places the data; a
library body is framed, returns through `LR` and is called by the linker before
the entry body, so its initialisation runs. `A` importing `B` now gives `49`
instead of `14` (`OOD16VOC.md` §19). A stateful runtime module is no longer
blocked.

**Heap limit (M1 groundwork):** the allocator stops at `0xF000`, prints
`HEAP!` and halts instead of walking off the segment (`OOD16VOC.md` §20). The
next M1 item is collection, which needs `SYSTEM` intrinsics (to read the stack
and registers) and type descriptors — neither exists yet.

**Done when:** the emitted assembly round-trips through
`js/deep16_assembler.js` and `js/deep16_disassembler.js` with no assembler
diagnostics, and a fixture suite under `tests/ood16-*.test.js` runs the result
in `js/deep16_simulator.js` via `tests/helpers.js` asserting on register, flag
and memory state — including at least one case whose only correct behaviour is
a filled delay slot, and one that materialises a constant in
`0x4000–0xBFFF`. Green under `npm test`.

**Not in M0:** the IDE, the device, GC, floats, records, type guards.

### M1 — Runtime

**Goal:** an object model with allocation and reclamation that the code
generator can target.

**Deliverables:** activation records on `R12`/`R13`; `NEW`; mark-and-sweep
with type descriptors; type-guard checks; NIL and bounds traps routed to the
`ILL` vector.

**Done when:** a stress fixture allocates past the heap segment, forces several
collections, and finishes with the collector's accounting matching the
allocator's — asserted in the simulator, not observed on a screen.

**Dependency:** `DS = 0xD000`, heap up from the base, stack down from `0xFFFF`
(`OOD16MEM.md` §0, §4). The collector is ood16's own: LILA's heap is not
resident when ood16 runs, so `LUAHEAP.md` is a design reference — layout,
segment discipline, access pattern — not code that can be called.

**Reuse:** the collector design and segment discipline in `LUAHEAP.md`; the
`ILL` vector is kept with the BIOS chapter, so NIL and bounds traps report
through the handler that already exists.

### M2 — Target library

**Goal:** answer "does Oberon-2 actually fit here" with running programs.

**Deliverables:** `Out` (`String`, `Int`, `Ln`, `Char`), `Files` over the
existing FAT/BDOS file calls, `Strings`, and the module-init order the compiler
emits.

**Done when:** `tests/hello.Mod`, `tests/control.Mod` and a file round-trip
fixture from the transcript's §8 tree compile and run in the simulator, and the
same three run on hardware over the serial console.

**Dependency:** the BDOS base decided in §3; the exact BDOS functions used are
written down in the milestone note. `Files` binds to BDOS, not to FAT — if a
call is missing from the chapter, the module drops the feature rather than
adding a driver.

### M3 — On the device, compiler still hosted

**Goal:** prove the workflow before self-hosting, which is where the debugging
cost lives.

**Deliverables:** a serial transfer path for `.Mod` source and emitted `.asm`;
a TP3-style menu/shell wrapping the existing `TED.EXE` editor (key-binding
changes and strict TP3 status-line polish deferred — see `OOD16M3PLAN.md`); a
way to see a failed compile (diagnostic line, symbol, or instruction address)
over 115200 baud without a debugger.

**Done when:** a non-author edits a program on the device, compiles it, runs it
and fixes a deliberate error, with no workstation step beyond transfer.

**Design reference:** reuse `asm/ted.asm` / `IF:TED.EXE` (gap buffer, file
I/O, tile-map drawing and status line already implemented), `lila/native/`
(compiler-shaped working sets), and `OOD16M3PLAN.md` (Ted reuse and the thin
TP3-style menu wrapper). LILA's resident modules are not available when ood16
runs; the console and keyboard come from the BIOS chapter.

### M4 — Self-host

**Goal:** remove the workstation.

**Deliverables, in this order:** the scanner, then the parser and symbol
tables, then the emitter, then the linker.

**Done when:** each stage is compiled by the previous stage on the device and
produces byte-identical output to the hosted build for the full fixture suite.
Self-hosting the frontend first is deliberate: it is the least likely part to
need redesign under §2.5.

**Status (2026-12-30):** in progress; Stages 0–6 (scanner, parser/symbols,
AST/emitter, procedures/frames/calls, records/arrays/loops/DIV-MOD,
pointers/runtime traps, and on-device `Linker.Mod` + target `.EXE` writer)
plus the working-set/high-data scaling landed; bootstrap check and/or
multi-module/runtime trap reporting next. `OOD16M4PLAN.md` holds the bring-up
details:
- `ood16/compiler/{Tokens,Source,Ast,Symbols,Scanner,Parser,Linker,Emitter,Ood16Comp}.Mod`
  build through hosted `voc` with `node ood16/build-compiler.mjs` into an
  active-slot `OOD16C.EXE` (`CS=0x5000`, `DS=SS=0x6000`, data base `0x2000`);
  target layout remains `0xC000`/`0xD000` (target statics at DS `0x2000`).
- Active-slot code and DS use independent 64 K-word namespaces:
  `link-asm --data-org 0x100000` gives compiler data an assembler namespace
  while `.equ <Module>_D` stays a runtime DS offset, and `make-exe`
  `dataNamespace: 0x100000` / `dataStart: 0x2000` splits the packaged chunks
  back out. Code can grow across the old shared-64K boundary while all
  compiler statics return to low DS offsets (`0x2000` upward).
- `link-asm` also expands high `LWI <Module>_D+off` loads and high symbolic
  `LDI` code labels above `0x7FFF` into the two-instruction `LDI`/`MOV`
  recipe; `--data`, `--data-org`, `--halt-stub` and `make-exe`
  `codeSeg`/`dataSeg`/`dataStart`/`dataNamespace` all agree on the layout.
  Default `0xC000`/`0xD000` M2 fixture output is unchanged (covered by
  `tests/ood16-exe.test.js`), and low-address fixtures stay byte-identical.
- `Source.Mod` buffers 30 KiB logical source packed two characters per cell
  (15 KiB words plus a 512-cell read buffer). `Symbols` tracks scope/owner,
  procedure parameter/local metadata, FP offsets, global data offsets and
  type/field metadata (scalar/record/array/pointer sizes and field offsets);
  bring-up limits are 256 symbols, 64 types and 96 fields. `Ast` stores 256
  bring-up nodes.
- `Parser` builds module-body and procedure-body AST with procedure roots and
  type/field descriptors; `Emitter` emits a single-module Deep16 assembly
  listing through the Linker sink for scalar INTEGER/BOOLEAN modules and
  procedures: globals/locals/parameters, value and `VAR` params,
  calls/recursion/`RETURN`, record fields, pointer field auto-deref and `^`,
  fixed-array indexing with bounds checks, `NEW` bump allocation (zeroed
  header/fields), `INC`/`DEC`, `ASSERT`, `DIV`/`MOD`,
  `FOR`/`WHILE`/`REPEAT`/`LOOP`/`EXIT`, comparisons and `IF` (explicit delay
  slots, R0 result convention, OPV16-compatible frames, `LDI`/`MOV`
  materialisation). Pointer fields auto-deref; NIL/bounds/ASSERT traps use an
  inline halt handler that fires before the offending write/statement.
- `Linker.Mod` captures the emitted listing while echoing it, runs a two-pass
  target assembler/linker for the emitted instruction subset (target code
  base `0x10`/CS, data base `0x2000`/DS) and writes a shell-loadable
  `IF:HELLO.EXE`: `.EXE` header/checksum, entry shim, return stub replacing
  the first `HLT`, code chunk at `0xC000` and data chunk at `0xD000:0x2000`.
  `Ood16Comp` runs `Linker.WriteExe` and prints `link: exe ok` or
  `link: exe error <code>`.
- `tests/ood16-compiler.test.js` builds with hosted `voc`, runs `OOD16C.EXE`
  from the resident shell in the simulator, and checks a rich fixture's symbol
  report, `IfRoundTrip.Mod` (49 symbols), three diagnostics, the missing-file
  error, and on-device self-parses of `Parser.Mod` (212 symbols, 27,519 bytes)
  and `Scanner.Mod`. It emits and runs `Tiny` (`x=3, y=11`), `Control`
  (`i=1, s=10`), `Calls` (`r=6`), `Locals` (`r=10`), `Rec` (`r=120`),
  `VarPar` (`v=42`), `Loops` (`i=6, s=3`), `DivMod` (`17, 5, -3, -2, 3, 2`),
  `Records` (`p.x=3, p.y=4, r=7`), `Arrays` (`0..16`, `i=5`, `s=29`,
  `big.n=9`, bounds trap), `Sign` (signed comparisons/BOOLEANs), custom
  `ForTest` (ascending/negative-`BY` loops summing to `30`), `Pointers`
  (distinct zeroed `NEW` objects, field auto-deref, `NIL`, `r=110`), custom
  `PTest` (`p^` deref, `INC`/`DEC`, `r=9`), and `TrapBounds`/`TrapNil`/
  `TrapAssert` halting before the offending write/statement. Non-trap fixtures
  also run through the generated target `IF:HELLO.EXE` via the shell, checking
  the same cells in the target `DS=0xD000` segment; trap fixtures check
  `link: exe ok` (running a trap `.EXE` currently halts in the inline handler
  rather than returning to the shell). The compiler test raises its simulator
  cap to 400M steps; targeted ood16 tests pass: 38 pass, 0 fail (~66s on the
  Mac host, compiler test ~69s; longer on the Linux dev box). Hardware
  execution of the M4 compiler is not attempted yet; the simulator is the
  oracle.
- Current build: 229,234 bytes, code `0xfe80` words at `CS=0x5000`, data
  `0xc12c` words at `DS=0x6000:0x2000` (ending `0xe12c`); code headroom is
  only ~384 words (`0x10000 - 0xfe80`).
- OPV16 constraints found during bring-up: no boolean `AND`/`OR` (nested
  `IF`s or a `Both` helper), no imported-variable relocation (use
  accessors/records or arguments), 64 string literals per module (numeric
  keyword/operator ids in `Tokens`, numeric builtin type names, helper
  procedures for repeated emitter mnemonics), no supported `MOD 2` (use
  `v - (v DIV 2) * 2`), and forward declarations require the full procedure
  signature. The assembler's `JMP` takes a register, so unconditional label
  jumps use `CMP R0, R0; JZ label; NOP`. `FOR` currently requires a constant
  `BY` step (literal or unary minus). `NEW` uses a simple inline bump
  allocator starting after module statics with no heap-overflow/GC path yet;
  traps halt in an inline handler, and trap messages/reporting remain a
  follow-up. The on-device Linker currently handles only the Emitter's
  single-module listing (multi-module/import relocation, initialisation order
  and shared `Ood16_Trap` reporting are follow-up) with bring-up limits of
  16 KiB emitted text, 4096 code words and 4096 data words, and fixed output
  name `IF:HELLO.EXE`. `LWI`/`LDI` only reach `0x7FFF`; linker expansion
  covers data and code addresses above `0x8000`, and `--halt-stub` must match
  the packaged return stub.

**Note:** `js/deep16_linker.js` is a Node build-time tool. Self-hosting needs
its relocation and constant-pool logic running on device, in PSRAM, with its
own allocator. That work belongs to M4 and is larger than the transcript's
"runtime backpatcher" line suggests.

## 5. Tooling: sim-first, and say so

The device is 13.5 MHz behind a 115200 baud UART; a codegen bug there presents
as a blank console. Every milestone above is defined by a simulator assertion
for this reason.

* Regression: `npm test` (`node --test tests/*.test.js`, 92 files today).
* Emission round-trip: `js/deep16_assembler.js` in, `js/deep16_disassembler.js`
  out, compared textually.
* Cycle-level checks where timing matters: `npm run trace:rtl`,
  `npm run sweep:rtl`.
* A bad instruction stream must be bisectable from the `.asm` alone. If a
  fixture cannot be reduced to an assembly listing that reproduces it, the
  fixture is not finished.

## 6. Substrate versus reference

The transcript's `src/rt/{Trap,Heap,Ide}.Mod` presume an empty device. It is
empty of the *Forth system*, but not of the *operating system* — and that
distinction decides what can be called and what must be written:

**Substrate — resident, callable:**

| Use | Provided by |
|---|---|
| console, keyboard, PS/2 | BIOS chapter, `CS=0x3000` |
| ILL trap, soft-FP divide, FloatLib | BIOS chapter, vector 0 |
| file, slice, FAT, flash services | BDOS chapter, `CS=0x4000`, `JML R2` |
| simulator, assembler, disassembler, 92 tests | `js/`, `tests/` (host tools) |

**Reference — not resident, design only:**

| Transcript module | Reference |
|---|---|
| `Heap.Mod` | `LUAHEAP.md` §5.4: whole-segment heap, up-growing, down-growing stack, access layer |
| `Ide.Mod` | `asm/ted.asm`: 32 K-word gap buffer, tile-map drawing, status line; and `lila/native/` for compiler-shaped working sets |
| `Trap.Mod` | the `ILL` handler's save and decode pattern in `asm/forth_nano.asm` — the handler is kept, the reporting layer is ood16's |

The on-device compiler that already exists is `lila/native/lila-native.fth`
(4,875 lines, 31,387 dictionary cells). It is not Oberon-2 and it will not be
resident, so it is evidence that a compiler of the required shape fits and
runs, not a component to link against.

## 7. Open questions

1. **Where does the compiler's own working set land?** `0xA000` is the chosen
   workspace and `0xB000` the spare (`OOD16MEM.md` §0). Whether a 16 K-word
   source, its AST and its symbol tables fit one 64 K-word segment is a
   measurement M3 owes; if they do not, the spare becomes the fallback rather
   than a redesign.
2. **Real numbers** — `LONGINT` and IEEE-754 single via `MUL32`/`DIV32` pairs
   and the soft-FPU at vector 0. Is the soft-FPU fast enough for a compiler's
   own constant folding, or does the frontend stay integer-only in M4?
3. **Source format** — does the on-device toolchain read `.Mod` text or a
   tokenised form? This decides whether `Files` in M2 needs a text stream at
   all.
4. **What ood16's stub must install** — vectors 0–2 point at the dropped
   kernel today. `OOD16MEM.md` §2.1 fixes vector 0 at `0x3000:0x0600`; the IRQ
   and SWI routes are still to be written down.

## 8. Not adopted from the transcript

Recorded so the next reader does not re-litigate them:

* The specific segment slots of the `0x9000/0xA000/0xB000/0xC000` map — the
  shape survives (`OOD16MEM.md` §1), but the user program moves up to
  `0xC000`/`0xD000` and `0xE000` is hardware, not free.
* The seven-subsystem table and its LOC/hour split (§2.6).
* The `Scan`/`Emit` module interfaces in its §8 — `Emit.LoadImmediate(reg, …)`
  contradicts `LDI` (§2.2), and `EmitBranch` without a delay-slot obligation
  contradicts the pipeline (§2.3). Interface sketches are fine; those two are
  wrong.
* IDE-first ordering (§4).
