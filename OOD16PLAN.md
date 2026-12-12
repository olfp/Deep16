# OOD16PLAN — Oberon-2 on Deep16, ordered by risk

Status: plan of record, 2026-12-12. Supersedes the schedule in §§6–8 of the
shared planning transcript ("Deep16 & ood16 Architecture and Planning"); keeps
its goal and its research. Companions: `MEMFIXPLAN.md` (chapters, thin linker),
`MEMLAYOUT.md` (audit), `LUAHEAP.md` (the shipped heap), `LILADEVFULL.md` (the
on-device compiler that exists today), `doc/Deep16-Arch.md` (ISA).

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
  answer for a 16-bit word-addressed machine.
* **Chapters, not a flat image.** `MEMFIXPLAN.md` already establishes that a
  monolithic binary is what produced COL-01…COL-08; a code generator must
  emit chapters from day one, not be retrofitted.
* **Shadow registers instead of stack saves** for interrupt entry, and `ILL`
  at vector 0 as the soft-FPU door. Both already implemented; the runtime can
  rely on them.

## 2. Corrections the tree forces

The transcript's §§6–8 were written without checking the current tree. Each
row below is a hard conflict, not a preference.

| Transcript | The tree |
|---|---|
| Target is **D16MINI 1.1** (1 M-word PSRAM) | `MEMLAYOUT.md` and `MEMFIXPLAN.md` list D16MINI as **archived and ignored**; the live board is **D16nano** (§3) |
| IDE code at `CS=0x9000` | `MEMFIXPLAN.md:94` already earmarks `CS=0x9000` as the future home of the **ILL handler** |
| User target at `CS=0xB000` | LILA's heap owns **all of segment `0xB000`**, physical `0xB0000`–`0xBFFFF` (`LUAHEAP.md:377`) |
| `Emit.LoadImmediate(reg, val)` | `LDI` **always writes `R0`** (`doc/Deep16-Arch.md:57`); every constant load into another register is `LDI` + `MOV` |
| "Adapt ETH OP2 modules (OPB, OPM, OPS)" | OP2 targets the NS32032: 32-bit, byte-addressed, flat, no delay slots, flags set by every load. Only the frontend transfers (§2.5) |
| Seven subsystems, no library column | Oberon-2 without `Out`/`Files`/`Strings` is not a language; the target library over BDOS is a subsystem and is missing (§2.7) |
| IDE shell is subsystem 2 of 7 | The editor is the one thing the device already has twice (`lila/native`, `screens/`) and teaches nothing about codegen (§4) |

### 2.1 `CS` and `DS` are the same address space

Both are 16-bit values fed to the same `(segment << 4) + offset`. `CS=0xB000`
and `DS=0xB000` name the **same 64 K-word window**. A segment map that assigns
`0xB000` to a compiler target while the collector owns `0xB000` is not a
mapping bug that shows up at link time — it silently corrupts the heap.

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

## 3. Blocking decision: which board

Nothing below is worth starting until this is settled, because M1–M2's
feasibility is a memory question.

* **D16nano** — live, flashed, and where LILA's heap already owns segment
  `0xB000` (`LUAHEAP.md`). Segment `0xB000` is consequently unavailable to the
  compiler, and several other segments are already claimed: Frogger `0x0600`,
  Flappy `0x5000`, Pole `0x7000`, BDOS directory buffer `0x8000`, sound
  `0xE000`, plus `CS=0x0000`, `DS=0x1000`, `CS=0x3000`, `CS=0x4000` from
  `MEMFIXPLAN.md` §4.
* **D16MINI 1.1** — the board the transcript budgeted for, with 1 M words of
  PSRAM, but marked archived in two planning documents and not built by any
  current script.

**Required before M1:** a free-segment audit on the chosen board that names
four non-overlapping windows — compiler code, compiler workspace, user target
code, user heap — and proves each is unclaimed by the kernel, BDOS, BIOS,
FloatLib, LILA and the game slices. `0x9000` and `0xA000` are candidates;
`0x9000` is spoken for if ILL moves there. This audit is a document, not a
guess in a plan.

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

**Dependency:** §3 (the heap segment).

**Reuse:** the collector design and segment discipline in `LUAHEAP.md`; the
trap reporting shape in the existing ILL handler.

### M2 — Target library

**Goal:** answer "does Oberon-2 actually fit here" with running programs.

**Deliverables:** `Out` (`String`, `Int`, `Ln`, `Char`), `Files` over the
existing FAT/BDOS file calls, `Strings`, and the module-init order the compiler
emits.

**Done when:** `tests/hello.Mod`, `tests/control.Mod` and a file round-trip
fixture from the transcript's §8 tree compile and run in the simulator, and the
same three run on hardware over the serial console.

**Dependency:** §2.7's BDOS binding; a list of the exact BDOS functions used,
written down.

### M3 — On the device, compiler still hosted

**Goal:** prove the workflow before self-hosting, which is where the debugging
cost lives.

**Deliverables:** a serial transfer path for `.Mod` source and emitted `.asm`;
the TP3-style shell with its gap buffer and WordStar keys; a way to see a
failed compile (diagnostic line, symbol, or instruction address) over 115200
baud without a debugger.

**Done when:** a non-author edits a program on the device, compiles it, runs it
and fixes a deliberate error, with no workstation step beyond transfer.

**Reuse:** `screens/flash/` and the LILA editor rather than a new TUI.

### M4 — Self-host

**Goal:** remove the workstation.

**Deliverables, in this order:** the scanner, then the parser and symbol
tables, then the emitter, then the linker.

**Done when:** each stage is compiled by the previous stage on the device and
produces byte-identical output to the hosted build for the full fixture suite.
Self-hosting the frontend first is deliberate: it is the least likely part to
need redesign under §2.5.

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

## 6. What we reuse rather than rewrite

The transcript's `src/rt/{Trap,Heap,Ide}.Mod` presume an empty device. It is
not:

| Transcript module | Already on the device |
|---|---|
| `Heap.Mod` | the segment-`0xB000` heap and collector (`LUAHEAP.md`, `lila/native/`) |
| `Ide.Mod` | the LILA editor, ANSI console and line discipline (`lila/native`, `screens/flash/`) |
| `Trap.Mod` | the `ILL` handler and its save area (`asm/forth_nano.asm`, `tests/ill-trap.test.js`) |
| cross-compiler harness | the simulator, assembler, disassembler and 92 test files |

The on-device compiler that already exists is `lila/native/lila-native.fth`
(4,875 lines, 31,387 dictionary cells). It is not Oberon-2, but it is proof
that a compiler of the required shape fits and runs, and its heap, console and
error reporting are the substrate M1–M3 should stand on.

## 7. Open questions

1. **Board** (§3) — the one blocking decision.
2. **Free segments** — which four windows are provably unclaimed (§3).
3. **Where does the compiler's own working set live?** Gap buffer, AST and
   symbol tables for a 16 K-word source in a 64 K-word segment is tight; the
   answer may be a second workspace segment, which changes §3's count.
4. **Real numbers** — `LONGINT` and IEEE-754 single via `MUL32`/`DIV32` pairs
   and the soft-FPU at vector 0. Is the soft-FPU fast enough for a compiler's
   own constant folding, or does the frontend stay integer-only in M4?
5. **Source format** — does the on-device toolchain read `.Mod` text or a
   tokenised form? This decides whether `Files` in M2 needs a text stream at
   all.

## 8. Not adopted from the transcript

Recorded so the next reader does not re-litigate them:

* The `0x9000/0xA000/0xB000/0xC000` segment map (§2.1, §3).
* The seven-subsystem table and its LOC/hour split (§2.6).
* The `Scan`/`Emit` module interfaces in its §8 — `Emit.LoadImmediate(reg, …)`
  contradicts `LDI` (§2.2), and `EmitBranch` without a delay-slot obligation
  contradicts the pipeline (§2.3). Interface sketches are fine; those two are
  wrong.
* IDE-first ordering (§4).
