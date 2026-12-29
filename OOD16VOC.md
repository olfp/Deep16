# OOD16VOC — where a Deep16 backend lives inside voc

Status: spike note, 2026-12-13. Answers the fork in `OOD16PLAN.md` §4 (M0).
Scope: read voc's compiler, build it, name the seam, and land the first
Deep16-specific code — the `OPM` cell model (§11). No traversal written yet.

Upstream: `vishaps/voc`, cloned at `src/compiler/`. Line counts below are from
that tree.

## 0. The answer

**The backend is a new traverser inside voc, alongside the C one — not a new
`OPC`, and not a frontend we own.**

voc's frontend is target-neutral and reusable: scanner, parser, symbol table and
the "portable build" tree (`OPS`, `OPP`, `OPT`, `OPB`). Its backend is a **C
source printer**: `OPV` walks the tree and emits C text through `OPM.Write`,
with `OPC` providing C-dialect helpers. Replacing `OPC` alone changes nothing,
because the target decisions live in the traversal, not in a separate emitter
module.

The shape of the port is therefore: **add a second traversal (`OPV16`) plus its
helpers, selected by an option — leave `OPV`/`OPC` in place so voc still builds
itself with gcc.** voc remains a cross-compiler: it compiles on the host and
emits Deep16. Self-hosting on the device is ood16's own M4, not voc's.

Upstream's own porting guide confirms there is no CPU-backend seam to reuse:
`doc/Porting.md` defines "porting to a new platform" entirely as the *host*
(`configure.c`, `Platform.Mod`). voc has one target, so it never needed a
target abstraction.

## 1. The modules, and what survives

| Module | Lines | Role | Verdict |
|---|---|---|---|
| `OPS` | 399 | scanner | **keep** |
| `OPP` | 1,522 | parser | **keep** |
| `OPT` | 1,717 | symbol table, types, constants | **keep** |
| `OPB` | 1,512 | portable build tree (target-neutral) | **keep** |
| `OPM` | 1,026 | target constants, options, output plumbing | **adjust** |
| `OPV` | 1,691 | tree traversal that prints C | **sibling**, not replacement |
| `OPC` | 1,581 | C-dialect helpers used by `OPV` | **sibling** |
| `Compiler` | 246 | driver, option parsing | **rewire** |

Roughly 5,150 lines of frontend survive untouched. The ~3,300 lines of `OPV` +
`OPC` are the model for the new traversal, not code that transfers.

## 2. Why `OPC` alone is not the seam

`OPV` calls the output layer **373 times** and the text is C: casts
(`(ADDRESS)`, `(int)`), macro invocations (`__NEW(`, `__GUARDP(`), and C
control syntax. A Deep16 traverser has to make different decisions at each of
those sites — a register instead of an expression, a trap instead of a macro —
so the work sits in the traversal.

## 3. The real backend surface: 79 runtime macros

`OPV`/`OPC` emit 79 distinct `__NAME` forms. They are the specification of what
the Deep16 backend must implement, and they map onto the plan's milestones
rather than onto "expression codegen":

| Macros | What they demand | Milestone |
|---|---|---|
| `__NEW`, `__NEWARR`, `__SYSNEW`, `__NIL`, `__NIL_AT` | allocation, GC, NIL checks | M1 |
| `__GUARD*`, `__IS`, `__ISP`, `__WITHCHK` | type tests, type guards, WITH | M1 |
| `__ASSERT`, `__HALT`, `__CASECHK` | trap reporting through the ILL vector | M1 |
| `__SETRNG`, `__SETOF`, `__IN`, `__MASK`, `__BIT` | 32-bit sets | M1 |
| `__DIV`, `__MOD`, `__DIVF`, `__MODF`, `__ASH*`, `__LSH*`, `__ROT*` | 32-bit and variable-count shifts; `DIV` is an ILL trap on core3 | M1/M2 |
| `__STRCMP`, `__COPY`, `__MOVE`, `__DUP`, `__DUPARR` | string and array runtime | M2 |
| `__ENTIER`, `__CHR`, `__ABS*`, `__ODD`, `__SHORT`, `__VAL`, `__TYPEOF` | conversions and type inquiry | M1/M2 |
| `__DEFMOD`, `__INIT`, `__FINI`, `__REGMOD`, `__MODULE_IMPORT` | module init/fini order | M2 |

That table, not the emitter, is the honest size of "the backend".

## 4. Register allocation is new work, not a port

`OPM` states it outright: `MaxRegNr = -1`, `MaxCC = -1`, commented "not
implementable in C backend". The C backend has no register model — gcc
allocates. Deep16 has sixteen registers and an `LDI` that always writes `R0`
(`doc/Deep16-Arch.md:57`), so the allocator is both new and ISA-constrained:
`R0` must be reserved across every constant materialisation.

This is the single largest piece of the port that has no precedent in voc.

## 5. The widths match; the size unit has to change

`OPM`'s models size everything in **bytes**. Deep16 is **word-addressed**, so
no existing voc model is usable as-is — even though model `"2"` has the right
*widths*: `SHORTINT` 8, `INTEGER` 16, `LONGINT` 32, `SET` 32
(`src/compiler/OPM.Mod:470-475`).

**Decided 2026-12-13: `ADDRESS` is a 16-bit word offset, and every size is a
cell count.**

| Type | voc model `"2"` (bytes) | Deep16 (cells) |
|---|---|---|
| `SHORTINT` | 1 | 1 |
| `INTEGER` | 2 | 1 |
| `LONGINT` | 4 | 2 |
| `SET` | 4 | 2 |
| `ADDRESS` | host pointer (8 here) | 1 |
| alignment | host | 1 |

The **unit** has to change with the address, not only the pointer width.
`OPV` computes every element address as `base + index*size`; bytes in and words
out would break every array whose element is larger than one cell, and it would
break silently. This corrects §5 as first written: "model 2 already matches"
holds for widths only.

What the decision settles, and what it forbids:

* A pointer is one cell, so the **single-segment data model is now the only
  representable one** (`OOD16PLAN.md` §1). A `segment:offset` far pointer does
  not fit in a pointer, so modules needing more than 64 K cells of data are out
  of scope rather than deferred.
* User data is segment `0xD000`, one 64 K-cell window, holding globals, heap and
  stack (`OOD16MEM.md` §0). The stack/heap guard is therefore load-bearing from
  M1, not a hardening pass.
* `LONGINT` and `SET` are two cells, so both become register-pair values and
  every `__DIV`/`__MOD`/`__ASH*`/`__SETRNG` macro in §3 is a pair sequence.
* Code offsets are also 16 bits, so each code chapter is capped at 64 K cells —
  ample at `0xC000`, but a linker rule to state rather than discover.
* `OPM.AddressSize` must be **1**, not 2: with cell sizes, the address unit and
  the size unit agree. Setting it to 2 while sizes are in cells would
  reintroduce the same mismatch in the other direction.
* **`MaxIndex` must not be derived from `AddressSize`.** `OPM.Mod:470` does
  `MaxIndex := SignedMaximum(AddressSize)`, which turns a *byte count* into the
  addressable range. With `AddressSize = 1` that yields **127**, and array
  lengths or constants above 127 would be rejected with err 63
  (`OPP.Mod:164`, `OPB.Mod:1189`). Deep16's range is 32767 from a 16-bit cell,
  so the model sets `MaxIndex := SignedMaximum(2)` explicitly. The size unit and
  the width of an address are no longer the same number, and this is the first
  place that shows.

## 6. Where the JS emitter now stands

`js/ood16_emitter.js` is the **spec and the oracle**, not the seed of the
shipped compiler. The real backend re-implements its contracts in Oberon.

That is still the right order. Writing it first found two things before any
Oberon existed: the branch/delay-slot obligation, and that an ALU write to
`R15` looks like a jump in the JS core and does nothing in hardware
(`OOD16PLAN.md` §2.8). Both would otherwise have been discovered inside a
voc traversal, where they are much harder to see.

## 7. Cost shape (deliberately not hours)

* New traversal + helpers: on the order of `OPV`+`OPC`, ~1,500–2,000 lines of
  Oberon, because the tree walk transfers and the emission does not.
* Runtime for §3: the M1/M2 milestones, not a separate project.
* Frontend: zero.

One side benefit worth naming: the traverser is written in Oberon-2, so it is
itself a large, real Oberon-2 program — the best possible input for ood16's
own M4 self-hosting tests.

## 8. What the spike did not establish

* Whether `OPV16` can be selected without a fork of `Compiler.Mod`'s option
  parsing — expected to be a small change, not verified.
* Any emitted Deep16 code from a real `.Mod`. The M0 emitter is still driven by
  TAC. The toolchain itself is confirmed working (§10).

The address model is no longer open: §5 decides a 16-bit word offset and cell
sizes.

## 9. Recommendation

Adopt "inside voc, as a sibling traversal" and record it as the M0 decision.
The next concrete step is the smallest end-to-end slice through that seam:
`OPV16` emitting only integer expressions and `Out.Int`-free modules, driven by
`voc -16 Hello.Mod`, with the output assembled by `js/deep16_assembler.js`.
That proves the seam before the 79 macros are filled in.

The first thing `OPV16` needs is not code but an **`OPM` model**: the cell-sized
table in §5 has no existing letter. Whichever shape it takes (a new model
character, or a compile-time branch selected by the `-16` option), every
subsequent size in the traversal reads from it, so it goes in first and is
verified by the symbol-file sizes of a two-field record.

The alternative — owning a frontend — is now clearly the more expensive one:
it costs the 5,150 frontend lines to save 1,500–2,000 lines of traversal, and
it gives up Oberon-2 compliance that already exists.

## 10. Spike log

Measured on 2026-12-13, out of tree in `/tmp/opencode/voc`:

* `git clone --depth 1 https://github.com/vishaps/voc.git`, then `make`:
  **succeeds**, exit 0, `install/` populated with `voc`, `install/lib/libvoc-O2.{a,so}`.
* `install/bin/voc -m Hello.Mod` where
  `Hello.Mod = MODULE Hello; IMPORT Out; BEGIN Out.String("hello from voc"); Out.Ln END Hello.`
  → `Compiling Hello. Main program. 409 chars.` and a runnable `Hello`.
* `Hello` prints `hello from voc` (needs `LD_LIBRARY_PATH=install/lib`).
* The emitted `Hello.c` opens with
  `/* voc 5.4.3 [2026/12/13] for gcc LP64 on ubuntu xntspa */` and
  `#define INTEGER INT16`, `#define SET UINT32`, `__DEFMOD`,
  `__MODULE_IMPORT(Out)` — §3's macro surface and §5's type model, visible in
  the first twenty lines.

Two practical notes for the next session:

* Use `install/bin/voc`, not the `./voc` at the repository root: the root binary
  has no symbol-file path and fails every `IMPORT` with err 152.
* `-version` is not a voc option; the transcript's `voc -version` check prints
  warnings and exits 0, which reads like success. The build's own output is the
  real check.

## 11. The fork and the cell model

**Location:** `~/voc-ood16`, branch `deep16`, pinned to upstream
`61d12d7` — "choosing include flags for the selected C compiler",
2026-12-05. `origin` is `https://github.com/vishaps/voc.git` so the branch can
be pushed and offered upstream.

### 11.1 voc already had the hooks

The first read of `OPM` missed two options that exist for exactly this:

* `-O<ch>` selects the size model (`OPM.Mod:302-307`);
* `-A<as><al>` sets `AddressSize` and `Alignment` from two digits
  (`OPM.Mod:311-315`).

So the cell model is a new model character plus the `MaxIndex` correction from
§5 — not new plumbing.

### 11.2 Model `D`

`OPM.Mod:471-491`, selected with `-OD`:

| Constant | Value | Why |
|---|---|---|
| `ShortintSize` | 1 | a cell holds 8, 16 or 32 bits equally well |
| `IntegerSize` | 1 | one cell |
| `LongintSize` | 2 | two cells |
| `SetSize` | 2 | 32-bit set, no byte |
| `AddressSize` | 1 | one cell, 16-bit word offset |
| `Alignment` | 1 | every cell is aligned |
| `MaxIndex` | `SignedMaximum(2)` | 32767, **not** derived from `AddressSize` (§5) |

The accepted model letters were widened at `OPM.Mod:305`.

### 11.3 `-OD` is for the Deep16 traversal only

Model `D` changes the sizes that `OPV` and `OPC` use to compute record offsets
and array strides, while the C they print still declares host types (`INTEGER`
= `INT16`, and the host lays a `LONGINT` at its own alignment). Compiling with
`-OD` through the **C backend** therefore produces offsets the C compiler does
not reproduce — silently. Until `OPV16` exists, `-OD` has no valid use; after
it exists, the C backend should refuse it rather than emit wrong code.

### 11.4 Verified

`make` in `~/voc-ood16` succeeds and the model behaves:

| Compile | `-OD -S` | default `-S` |
|---|---|---|
| `ARRAY 300 OF INTEGER` | compiles | compiles |
| `ARRAY 40000 OF INTEGER` | **err 63** | compiles |

The right-hand column is the point: the rejection is model D's `MaxIndex`
(32767), not the host's limit. Reproduce with

```
~/voc-ood16/install/bin/voc -OD -S Big.Mod      # 300: accepted
~/voc-ood16/install/bin/voc -OD -S TooBig.Mod   # 40000: err 63
```

`Hello.Mod` still compiles and runs under the default model, so the C path is
untouched.

Two notes:

* `-S` suppresses the C compiler. Without it, `-OD` reaches gcc, which looks for
  `install/D/include` — a model-D library tree that does not exist and should
  not, since the C backend is not the Deep16 target.
* Type **sizes** remain unverified by observation. Nothing in the C backend
  exposes `OPM`'s sizes, so the first real check is `OPV16`'s first record
  offset, not a symbol-file dump.

### 11.5 State

* Fork commit `c6b808b` on `deep16`: model `D` in `OPM`, `MaxIndex` corrected.
* Deep16 side: `ADDRESS` is a 16-bit word offset (`OOD16PLAN.md` §1, this §5).
* Next: `OPV16` — an integer-only traversal that emits Deep16 assembly, driven
  by the same `-O` selection, so `voc -OD` stops meaning "C with cell sizes".
  **Landed in §12.**

## 12. OPV16

Fork commits `014f546` (first slice) and `b4605a9` (control flow).
`src/compiler/OPV16.Mod` exports the three procedures the compiler calls —
`Init`, `AdrAndSize`, `Module` — and emits Deep16 assembly for exactly:

* the module body, INTEGER variables, assignment;
* `+`, `-`, `*`, unary `-`, integer and BOOLEAN constants;
* `=`, `#`, `<`, `<=`, `>`, `>=` and `NOT`;
* `IF` / `ELSIF` / `ELSE`, `WHILE`, `REPEAT`, `LOOP` / `EXIT`;
* procedures and functions, INTEGER value parameters, `VAR` parameters,
  `RETURN` with and without a value, recursion.

Everything else is refused by name (`OPV16: unsupported …`) and fails the
compile, so a construct cannot half-emit.

Code shape: an accumulator in `R0` with the evaluation stack on the hardware
stack (`R13`). Binary operators evaluate left into `R0`, push, evaluate right
into `R0`, pop left into `R1`, then use the two-operand ALU form. `SUB` needs
the extra `MOV` back because the result lands in `R1`.

### 12.1 Three things the slice had to settle

1. **Who places module-level variables.** voc's C backend leaves `obj^.adr` at
   0 for them and lets the C compiler decide (`OPP.Mod:52`). `AdrAndSize`
   walks the declaration tree in order and assigns one cell per variable from
   DS offset 0 — the C model's blind spot, and the reason `AdrAndSize` is not
   empty for this target.
2. **`OPM.currFile`.** `OPM.Write*` targets `R[currFile]`, and `OPC.Init` is
   what used to select the body file. With `OPC.Init` skipped for model D,
   every instruction went to the header stream: `.asm` stayed empty, the
   summary said `0 chars`, and nothing reported an error. `Init` now sets
   `OPM.currFile := OPM.BodyFile`. This was the only real bug in the slice,
   and it is the kind that a "did it emit anything" assertion catches and a
   careful reading does not.
3. **The bootstrap phase.** `OPV16.c` exists only after `translate`, so the
   makefile resolves `OPV16.o` at shell runtime and links it only when present
   — the same recipe builds the bootstrap compiler, which knows nothing about
   `OPV16`.

### 12.2 Verified

`ood16/fixtures/Tiny.Mod`:

```oberon
MODULE Tiny; VAR x, y: INTEGER;
BEGIN x := 3; y := x + 4 * 2 END Tiny.
```

```
~/voc-ood16/install/bin/voc -OD Tiny.Mod      ->  Tiny.asm, 25 words
node run-asm.mjs Tiny.asm
steps=25 halted=true words=25
memory[0..3] = [ 3, 11, 41376, 0 ]
sp=0x400
```

`x = 3`, `y = 11`, stack pointer back where it started. The frontend had
already folded `4 * 2` to `8`, so the slice is exercising the constant path
without having to fold anything itself.

The emitted sequence, which is short enough to check by eye:

```
LWI 3      SUB R13,1   ST R0,R13,0   LWI 0   MOV R2,R0   LD R0,R13,0
ADD R13,1  ST R0,R2,0                  ; x := 3
LWI 0      MOV R2,R0   LD R0,R2,0      ; load x
SUB R13,1  ST R0,R13,0   LWI 8         ; push x, load 8
LD R1,R13,0  ADD R13,1   ADD R0,R1     ; 8 + x
LWI 1      MOV R2,R0   LD R0,R13,0   ADD R13,1   ST R0,R2,0
HLT                                   ; y := that
```

### 12.3 Control flow

Three decisions came with it:

1. **Booleans are 0/1.** `OPT.Mod:1534` says so explicitly ("0 and 1 are
   compiler internal representation only"), so comparisons materialise 0 or 1
   and `NOT` is a single instruction. It has to be `XOR R0, 0`, not `XOR R0, 1`:
   for `OR`/`XOR`/`TBC`/`TBS` the immediate is a **bit index**, while for
   `ADD`/`SUB`/`CMP` it is a value (`doc/Deep16-Arch.md` Table 6). `INV` would
   be wrong too — it maps `TRUE` to `0xFFFE`, which is still "true".
2. **Ordering comparisons cannot read `N XOR V`.** No branch tests that
   combination. When the operands share a sign the difference cannot overflow,
   so `N` is the answer directly; when they differ, the negative operand is the
   smaller one. `Less()` is that fork, and `<=`/`>=`/`>` reuse it with an
   argument swap or an inversion.
3. **Every branch pays its slot.** `Branch()` always writes the following
   `NOP`; `Jump()` is `CMP R0,R0` + `JZ`, because all eight `type3` codes are
   conditional. If the pending `ADD R15` RTL fix lands (`OOD16PLAN.md` §2.8.1),
   an unconditional jump could become one non-delayed instruction with a 16-bit
   range, and the ±255 ceiling would then apply only to conditional branches.

Verified in the JS core, `DS = 0`:

| Fixture | Leaves | Words | Steps |
|---|---|---|---|
| `Control.Mod` — `WHILE`, `IF`/`ELSE` | `i=1`, `s=10` | 121 | 348 |
| `Loops.Mod` — `REPEAT`, `LOOP`/`EXIT` | `i=6`, `s=3` | 133 | 305 |
| `Sign.Mod` — `a := -5`, three comparisons, `NOT` | `r1=1`, `r2=2`, `r3=7`, `t=1` | 178 | 127 |

`Sign` is the one that matters: it crosses the sign boundary in both
directions, so a wrong `Less` cannot pass it by accident.

### 12.4 What it does not cover

Pointers and `NEW`, imports, sets, strings, records copied as values, open
arrays, and procedures nested inside procedures. Each is a named refusal, not
a wrong answer.

Procedures and frames are in §13, records and arrays in §14, `DIV`/`MOD` and
`LONGINT` in §15.

## 13. Procedures and frames

Fork `dfd8e58`. Covered: module-level procedures and functions, INTEGER value
parameters, `VAR` parameters by reference, calls, `RETURN` with and without a
value, and recursion.

### 13.1 The convention

```
FP + 2 + (n-k)   parameter k of n     caller pushes the actuals left to right
FP + 1           saved LR
FP               saved FP
FP - 1 .. -m     locals
SP ->            next free cell
```

Call sequence: evaluate each actual and push it (a `VAR` actual pushes its
address), load the target, `LINK`, `JMP R4`, slot. `LINK` before the delayed
`JMP` yields the return address past the slot.

**The callee drops its parameters.** The caller pushes them; the epilogue
restores `SP` to `FP`, unwinds the saved `FP` and `LR`, then adds `n` to skip
the arguments. Having both sides pop leaked a cell per argument — the first
version did exactly that, and the fixtures caught it as a wrong value rather
than a crash.

**`LR` is saved in every frame**, not just in leaf procedures. Without it,
the first nested call overwrites the return address and the procedure returns
into its own body; with it, `Fact(5)` recurses five deep and unwinds correctly.

**Parameters are a `.link` chain in declaration order** (`OPV.ActualPar` walks
actuals and formals in parallel). That is what makes positional passing
possible: the scope tree is ordered by name, so offsets taken from it would
not match the caller's push order.

### 13.2 Three tree facts, one build each

* **A call's designator is an `OPT.Nproc` node, not an `Nvar`.** Checking the
  node class to recognise a direct call rejected every call; the check is on
  `n^.left^.obj` and its `mode`.
* **Parameters appear in the procedure's scope tree** as well as in
  `proc^.link`, so a naive "walk the scope, assign locals" pass re-assigned
  every parameter and each procedure read them from `FP-1` onwards. The guard
  is the `FP+` marker `AssignFrame` sets: `WalkLocals` skips objects that
  already have it.
* **`OPT.Nvarpar` is a distinct node class from `OPT.Nvar`.** A `VAR`
  parameter is not an `Nvar`, so both `Expr` and `Addr` have to accept it.
  The dereference itself is driven by `obj^.mode`, not by the node class,
  which is what makes forwarding one `VAR` parameter into another work.

### 13.3 Limits, all refusals

* 14 parameters and 15 locals: parameter `k` sits at `FP + 2 + (n-k)` and the
  frame adjusts with `imm4`, so 15 parameters would emit `ADD FP, 16`.
* Module code must stay below `0x4000`: a procedure's address is emitted as
  `LDI <name>` and the assembler refuses a symbol it cannot encode.
* No procedures nested inside procedures, and no imported modules.

A procedure whose body ends in `RETURN` gets a second, unreachable epilogue.
It costs eight words per procedure and is harmless; removing it needs a
"all paths return" analysis that is not worth writing yet.

### 13.4 Verified

| Fixture | Covers | Cells after the run |
|---|---|---|
| `Calls.Mod` | two parameters, function result, nested call | `0:6` |
| `Rec.Mod` | `Fact(5)` — recursion, frame per call | `0:120` |
| `Locals.Mod` | locals, `WHILE` inside a frame | `0:10` |
| `VarPar.Mod` | `VAR` parameter, write through it | `0:42` |

All eight fixtures still pass with `SP` back at `0x0400`, so the frame
accounting is symmetric on every path these programs take.


## 14. Records and arrays

Fork `0f37bb2`. Covered: field selection, static array indexing at any
dimension, and field offsets that do not fit an immediate.

### 14.1 `Addr` is now a designator walk

* `Nvar` / `Nvarpar` — the base case: DS-absolute, `FP+`, `FP-`, plus one
  indirection when the object is a `VAR` parameter.
* `Nfield` — base, then add `obj^.adr`. Field offsets are **cell counts** from
  `OPT.TypSize` and can exceed `imm4`, so they go through `R3` rather than an
  immediate `ADD`.
* `Nindex` — evaluate the index **first**, push it, compute the base, pop the
  index, scale it by the element size in cells (`MUL` only when that is not 1),
  then add. The index has to be evaluated first because `Addr(base)` clobbers
  `R0`.

### 14.2 An aggregate is not a value

`IsScalar` gates both expression loads and assignment targets. A record or
array cannot live in `R0`, and loading its first cell would produce a number
that looks plausible forever. `r1 := r2` for records is refused for the same
reason — it needs a copy loop, not a `ST`.

### 14.3 Two things the fixtures taught

**Variable addresses follow name order, not declaration order.** The scope is
a binary tree and `AdrAndSize` walks it in order, so in `Arrays.Mod` the cells
are `a` (0–4), `big` (5–25), `i` (26), `s` (27) — declaration order was
`a, i, s, big`. Anything that correlates a variable with a cell has to know
this; nothing in the emitted code depends on it, because every reference is
resolved by name.

**The harness had `DS = 0`.** Data then overlapped the program text (the
simulator has no MMU), so a program with a handful of cells passed for the
wrong reason and a program with an array silently corrupted its own code.
`ood16/run-asm.mjs` now runs with `DS = 0x1000`, `SS = 0x2000`, which also
makes DS-relative addressing a real test rather than a coincidence.

### 14.4 Verified

| Fixture | Covers | Data cells |
|---|---|---|
| `Records.Mod` | `p.x`, `p.y`, sum | `3 4 7` |
| `Arrays.Mod` | `a[i] := i*i`, `a[2]+a[4]`, `big.n` at offset 20 | `0 1 4 9 16 … 9 5 29` |

All ten fixtures pass with `SP = 0x0400` afterwards.

## 15. DIV, MOD and LONGINT

Fork `4177b3e`.

### 15.1 `DIV` and `MOD`

`DIV` is one instruction. `MOD` has none, so it is `a - (a DIV b) * b`. That
cannot overflow: Oberon truncates toward zero, so the remainder carries the
dividend's sign and `q*b = a - r` stays closer to zero than `a`.

**`DIV` is an `ILL` trap on core3 / D16nano.** The fixtures run the full core
(`d16nano` off) where the divider exists; on the board the BIOS handler
supplies it. This is the first operator that depends on the runtime rather
than only on the ISA, and it is a preview of what M1 is for.

### 15.2 `LONGINT`

A pair convention runs through the whole expression model:

| role | registers |
|---|---|
| value / result | `R0` low, `R1` high |
| left operand after the pop | `R2` low, `R3` high |
| scratch | `R4`, `R5` (moved off `R3`, which now holds a high half) |

* **No `ADC`.** 32-bit add and subtract carry through the high half with a
  branch on `C`: `ADD R0,R2; JC carry; …; ADD R1,R3`, with `+1` inserted when
  the carry is set. Subtraction uses the borrow in `C` the same way, in the
  other direction.
* **Constants use floor division, not truncation.** `-1` has to become
  `0xFFFF:0xFFFF`; truncating the high half would give `0x0000:0xFFFF`, a
  perfectly valid `+65535`.
* **Comparison only looks at the lows when the highs are equal.** Differing
  highs decide on their own, and the signed 16-bit compare cannot overflow
  when the signs differ. Equal highs fall through to an unsigned `CMP` of the
  low halves, where `C` is the borrow.
* **The frontend does not widen.** voc leaves implicit conversions to the C
  compiler, so `l := 1` for a `LONGINT l` arrives as a one-cell value.
  `ExprWide` applies `MOV R1,R0; SRA R1,15` wherever a one-cell value meets a
  two-cell one — at an assignment, and at each operand of a binary operator
  at the operation's width.

**Correction.** This section first claimed voc rejects 32-bit literals, because
`l := 100000` was err 113. That was our model, not voc: `IntType` chose the
literal's type by comparing bytes-needed against each type's *cell* size, so
anything above 127 became a `LONGINT`. After the fix in §24, `l := 100000`
compiles and the carry test below is a choice rather than a necessity.

### 15.3 Refused

`LONGINT` multiply (32×32 with a 32-bit result needs `MUL32` pairs), `LONGINT`
`DIV`/`MOD` (the ISA divides 32/16 only), and `LONGINT` value parameters (the
frame gives each parameter one cell). A `LONGINT` function result works — the
value already sits in `R0:R1` — but `RETURN` does not widen it.

### 15.4 Verified

| Fixture | Covers | Data cells |
|---|---|---|
| `DivMod.Mod` | `17 DIV 5`, `17 MOD 5`, `-17 DIV 5`, `-17 MOD 5` | `17 5 65533 65534 3 2` |
| `Long.Mod` | `30000+30000+30000`, carry into the high half, `x > l` | `8 30000 0 1 24464 1` |
| `LongNeg.Mod` | `-1` as a pair, `a < b`, `-1 + 1 = 0` | `65535 65535 0 0 11` |

Thirteen fixtures pass.

## 16. Imports and linking

Fork `387c996`. A program can now `IMPORT` a module and call its procedures,
and the result prints to the console.

### 16.1 Module-qualified names

voc already had the naming rule, in `OPC.Ident`: `‹module›_‹name›`, where the
module is `OPT.GlbMod[-mnolev]` for an imported object and the module being
compiled otherwise. `OPV16` matches it — procedure labels for definition and
for call, and every local label as `‹module›L‹n›`, because two modules are
linked by concatenation and an unqualified `L3` would collide.

A call to an imported procedure needed nothing else: `Call` already accepted
mode `XProc`; only the target name was wrong.

### 16.2 The linker

`ood16/link-asm.mjs` concatenates compiled modules into one image, dropping
their `.org` lines and keeping the first module at 0 as the entry point.
Because names are qualified, nothing has to be relocated — this is the
smallest thing that makes imports real, and it is the shape the M4 linker will
grow from, not a throwaway.

### 16.3 The console stub

There is no model-D symbol file for the standard library, and the real `Out`
body uses strings and arrays this traversal does not compile. So:

* `ood16/stubs/Out.Mod` declares `Char*` and `Ln*` with empty bodies and is
  compiled with `-OD -S`: it exists **only** to produce `Out.sym` with
  model-D sizes, and its generated `.asm` is never linked.
* `ood16/stubs/OutStub.asm` is the hand-written body. It follows the same
  frame ABI `OPV16` emits — the parameter is at `FP+2` — and writes to the
  UART transmit data register.

Both hand-written stubs were replaced by the real `Out` library and a BIOS
SWI bridge in §37.

### 16.4 Two mistakes worth keeping

* **`LDI`'s operand is the 15-bit field, not the value.** `LDI 0xF000` is
  rejected ("out of range 0..0x7FFF"); the pattern has to go through
  `LWI 0xF000`. `LoadConst` already respects this; the hand-written stub did
  not.
* **The UART data register is `0xF0042`.** `0xF0040` is the status cell. A
  store to `0xF0040` is silently accepted by the simulator as ordinary memory,
  which is exactly how a console that prints nothing looks.

### 16.5 Verified

```oberon
MODULE ImportOut; IMPORT Out;
BEGIN Out.Char("H"); Out.Char("i"); Out.Ln END ImportOut.
```

```
voc -OD -S Out.Mod            -> Out.sym   (symbols only)
voc -OD ImportOut.Mod         -> ImportOut.asm, calls LDI Out_Char / Out_Ln
node ood16/link-asm.mjs linked.asm ImportOut.asm OutStub.asm
node ood16/run-asm.mjs linked.asm
  uart = Hi\x0a
```

The bytes are read back the way the host reads them, from the simulator's own
transmit queue, so this is the console and not a memory buffer that stands in
for one.

## 17. Pointers and NEW

Fork `13c7424`. A program can declare `POINTER TO RECORD`, allocate with `NEW`,
dereference with `^`, select fields through the pointer, assign `NIL` and
compare against it.

### 17.1 The allocation is a bump

`R11` holds the first free cell in `DS`. It starts at `dataEnd` — the number of
cells `AdrAndSize` gave the statics — so the heap begins exactly where the
statics stop, and each `NEW` adds the record's size in cells.

That is the whole allocator. **There is no free, no collection and no overflow
check**, which is the honest statement of where this sits: M1 exists to replace
it, and until then a long-running program walks the heap into the top of the
data segment and then off it.

### 17.2 `p^` is the designator whose address is its value

Every other designator computes an address from a base plus an offset. A
dereference does not: the *value* of the pointer is the address, so
`Addr(Nderef)` evaluates the pointer expression. Field selection through a
pointer (`p^.x`) then falls out of the existing `Nfield` walk, because
`Nfield` was already "base address plus offset" and the base is the dereference.

### 17.3 Points that reuse existing paths

Pointers and `NIL` are scalar values, so pointer assignment, `NIL` assignment
and `p = NIL` reuse the integer comparison and assignment machinery rather than
growing their own. A dereference of `NIL` is not checked — that needs the trap
path, i.e. the `ILL` runtime M1 brings.

`NEW` for a dynamic array is refused; open arrays are still outside the slice.

### 17.4 Verified

`ood16/fixtures/Pointers.Mod`:

```oberon
TYPE Node = POINTER TO RECORD x, y: INTEGER END;
VAR a, b, d: Node; r: INTEGER;
NEW(a); NEW(b); a.x := 3; b.x := 7; r := a.x + b.x;
d := NIL; IF d = NIL THEN r := r + 100 END
```

```
data = 4 6 0 110 3 · 7
       | | |  |  |   └ b.x, at the second allocation
       | | |  |  └ a.x, at the first
       | | |  └ r = 3 + 7 + 100
       | | └ d, NIL
       | └ b = 6, two cells after a
       └ a = 4, the first cell after the three statics
```

The two allocations differ by exactly the record size, which is what shows that
`NEW` advances by cells and not by bytes.

## 18. The allocation seam, and a linker guard

### 18.1 `NEW` is a runtime call

`NEW` no longer inlines the bump. It evaluates the size, calls
`Heap_Alloc(size)`, and stores the returned cell into the pointer. The stub
(`ood16/stubs/HeapStub.asm`) keeps the bump pointer in `R11`, which is shared
across modules, and the main module starts it at its `dataEnd`.

The point is the seam, not the indirection: M1 replaces this one file with a
real heap and the code generator does not change.

### 18.2 What the seam immediately exposed

Two modules compiled separately both number their globals from DS offset 0.
Linking them by concatenation therefore **aliases their data**:

```oberon
MODULE B; VAR b: INTEGER;
  PROCEDURE Get*(): INTEGER; BEGIN RETURN b END Get;
BEGIN b := 42 END B.
MODULE A; IMPORT B; VAR a: INTEGER;
BEGIN a := 7; a := a + B.Get() END A.
```

`a` came out as **14** — `A.a` and `B.b` were the same cell, so `B.Get()`
returned 7. A second, quieter problem sits next to it: a non-entry module's
body never runs, because nothing emits the module-initialisation call the C
backend has (`__DEFMOD`/`__INIT`).

Both are silent corruption, so the linker now refuses them. Each module emits
`; ood16 datacells N`; `ood16/link-asm.mjs` reads those and will not link two
modules that both declare globals:

```
module data is not relocated yet: A.asm (1), B.asm (1) all declare globals,
and each numbers them from DS offset 0, so they would share cells.
Only one linked module may declare globals.
```

### 18.3 Not fixed, and why it matters

* **Data relocation.** Module bases have to be assigned at link time and the
  code's data references adjusted. The `LDI` hole makes this awkward: a base
  between `0x4000` and `0xBFFF` cannot be loaded with one instruction, so the
  natural fix is a per-module data base register loaded at entry, not a
  patched immediate.
* **Module initialisation.** A library module's body has to run before the main
  body uses it.

Until both exist, a runtime module must hold **no globals** — which is exactly
why `HeapStub` keeps its state in `R11` and why a real heap with a free list
waits for the relocation work.

### 18.4 Verified

* `Pointers.Mod` linked with `HeapStub.asm` still gives `4 6 0 110 3 · 7`.
* `A` + `B` are refused with the message above.
* The thirteen single-module fixtures and `ImportOut` are unchanged.

## 19. Relocatable module data and module initialisation

Fork `5e0c2f1`. This closes both holes §18 found: linked modules no longer
alias their globals, and a library module's body runs.

### 19.1 How data is addressed now

* The compiler emits `<module>_D+‹offset›` for every static reference.
* The linker assigns each module a base, emits `.equ ‹module›_D, ‹base›`, and
  places each module's `.word` block at that base.
* The heap starts **after every module's statics**, not after the entry
  module's, so allocations cannot land on a library's data.

Bases begin at `0x2000` and stay below `0x4000` **on purpose**: that range is
encodable by one `LDI` under both the current sign-extending encoding and the
zero-extending one planned for 2026-12-14 (`OOD16PLAN.md` §2.8.2). The
relocation needs no change when that lands.

### 19.2 Module bodies

A module compiles to a labelled body, `<module>_body`:

* with `-m` it is the **entry**: the body runs and ends in `HLT`;
* without `-m` it is a **library**: the body gets a frame and returns through
  `LR`, and the linker calls it before the entry body.

So the compile line now carries meaning: `-OD -m` for the program, `-OD` for
each library.

### 19.3 The mistake in the init sequence

The linker's first init call was wrong in a way that produced an infinite loop
rather than an error: it emitted `LINK` *before* the address load.

```
LINK          ; LR = own+3 = the JMP itself
LDI B_body
MOV R4, R0
JMP R4
NOP
```

`LINK` is `MOV LR,PC,2` and yields `own+3`, which is only the instruction after
the delay slot when nothing sits between it and the delayed jump. The sequence
has to be `LDI …; MOV R4,R0; LINK; JMP R4; NOP` — the same shape `Call` emits.
The symptom was B's body returning to the `JMP` and re-entering itself forever.

### 19.4 Verified

| Case | Result |
|---|---|
| `A` importing `B`, `a := 7; a := a + B.Get()` | `a = 49`, `b = 42` (was `14` before the fix) |
| Thirteen single-module fixtures | unchanged through `-m` + link |
| `Pointers` + `HeapStub` | heap at `0x2004`, allocations `0x2004` and `0x2006` |
| `ImportOut` + `OutStub` | `uart = Hi\x0a` |

## 20. A heap that refuses to walk off the segment

The bump allocator now has a limit: `0xF000`, with the heap still starting after
every module's statics. An allocation whose end would cross the limit prints
`HEAP!` on the console and halts. That is the first runtime failure in this
project that is loud rather than silent.

### 20.1 Two bugs, both this project's favourite class

**`LWI` writes `R0`.** The obvious order

```
MOV R0, R11     ; the cell being returned
ADD R11, R2
LWI 0xF000      ; ... and R0 is the limit now
```

hands every caller `0xF000`. The limit has to be loaded *before* the result is
moved into `R0`.

**The branch's delay slot.** With the order fixed, `JC heap_ok` still returned
the limit, because the instruction after `JC` is the fail path's `LWI 0xF000`
and it executes before the transfer. `OPV16` always writes a slot for this
reason; hand-written assembly has to do the same, and the symptom here was a
correct-looking allocator returning a constant.

### 20.2 Verified

| Fixture | Result |
|---|---|
| `HeapProbe.Mod` — three `NEW`s of a one-cell record | `0x2003`, `0x2004`, `0x2005` |
| `Pointers.Mod` | allocations at `0x2004` and `0x2006`, fields `3` and `7` |
| `HeapRun.Mod` — twenty `NEW`s of a 4000-cell record | `uart = HEAP!`, halted |

### 20.3 Still missing

There is no free and no collection. A collector is not a small addition: it has
to find the roots, which means reading the stack and the registers, and that
needs `SYSTEM` intrinsics the compiler does not have yet, plus type descriptors
the allocator would have to write. `Heap_Alloc` stays the seam for it.

## 21. Type descriptors and object headers

Fork `ce566b4`. `NEW` now allocates one extra cell in front of the object and
writes the address of the record type's descriptor into it. The pointer refers
to the object, so field offsets, array indexing and everything above are
unchanged — the header is invisible to the language.

```
        header cell   descriptor address
p ->    object cell 0 fields ...
        object cell n
```

Each distinct allocated record type gets one descriptor cell in the module's
data, holding the object's size in cells. That is deliberately small: it is the
hook a collector needs, and the place a pointer bitmap will go.

**The registry is filled during `AdrAndSize`, not during codegen.** The data
layout has to be fixed before any code is emitted, but a type may only be
discovered when `NEW` is reached. `ScanTypes` therefore walks module variables
*and* procedure scopes up front, registering `POINTER TO RECORD` base types.
Sixteen distinct types is the limit, refused beyond that.

### 21.1 What the descriptor exposed in the harness

The descriptor is the first data cell whose **initial value is not zero**, and
that turned a latent harness bug into a visible one: the assembler places the
data image at physical `0x2000`, while the harness ran with `DS = 0x1000`, so
the program read `0x12000`. Every earlier read of that area happened to work
because the program wrote the cell before reading it, and the fill value
(`0xFFFF`) never reached a comparison.

The fix is the honest model: the linked image *is* the address space, code
below `0x2000`, module data from `0x2000` up, so `ood16/run-asm.mjs` runs with
`DS = 0`. A side effect worth having: globals are now zero-initialised by the
data block instead of inheriting the simulator's `0xFFFF` fill.

### 21.2 Verified

| Fixture | Layout |
|---|---|
| `HeapProbe.Mod` — one-cell record, three `NEW`s | objects `0x2005`, `0x2007`, `0x2009`; descriptor at `0x2003` = `1`; each header = `0x2003` |
| `Pointers.Mod` — two-cell record | objects `0x2006`, `0x2009`; descriptor = `2`; header `0x2004` |

### 21.3 Still missing before a collector

* The descriptor carries the size but **not the pointer layout**, so a tracer
  cannot tell an integer field from a pointer field yet.
* The roots are unknown: reading the stack and registers needs `SYSTEM`
  intrinsics this compiler does not have.
* Nothing ever frees, so marking has nothing to sweep yet.

## 22. Pointer maps in the descriptor

Fork `41bfabc`. The descriptor is no longer just a size:

| word | contents |
|---|---|
| 0 | object size in cells |
| 1 … n | bitmap, one bit per cell: bit `i` of word `k` describes cell `k*16 + i` |

So a collector can ask of any cell "may this hold a pointer?" without knowing
the type's name or layout.

`MarkType` walks the record recursively: pointer fields, nested records,
arrays of pointers (every element marked), and arrays of records (each element
recursed into at its own offset). Offsets come from the same `OPT.TypSize` the
address arithmetic already uses, so the map cannot disagree with the code.

Two limits, both refusals: **16 distinct record types** and **16 bitmap words
(256 cells)** per type. A larger object is rejected rather than given a map
that stops halfway and says nothing about the rest.

### 22.1 Details worth keeping

* **`OR` is Boolean in Oberon.** The bitmap bit is *added*, which is
  equivalent because a layout never marks the same cell twice — but the
  compiler said "operand of OR is not of type BOOLEAN" first, which is a
  better error than a wrong map.
* **The map is cleared per type when it is registered.** Compiling two modules
  in one `voc` invocation would otherwise OR the second type's bits onto the
  first type's, and the first module would describe pointers that are not
  there.

### 22.2 Verified

| Fixture | Descriptor |
|---|---|
| `DescMap.Mod` — `RECORD next: Node; tag: INTEGER` | `[2, 1]` — size 2, cell 0 is a pointer, cell 1 is not |
| `Pointers.Mod` — `RECORD x, y: INTEGER` | `[2, 0]` — two cells, no pointers |
| `HeapRun.Mod` — `ARRAY 200 OF INTEGER` | `[200, 0 × 13]` — the whole span is integers |

Object layout follows: in `Pointers` the allocations are three cells apart
(one header plus two cells), at `0x2007` and `0x200A`, with the header at
`0x2006` pointing at the descriptor at `0x2004`.

### 22.3 The last missing piece

A tracer can now walk an object, but it cannot find the **roots**: the stack
frames and registers that hold the live pointers. That needs `SYSTEM`
intrinsics — reading `SP`, and reading memory at an address the type system
does not know — which the compiler does not have yet. Until then, marking has
a map and nothing to start from.

## 23. SYSTEM: addressing, memory and the stack pointer

Fork `ed6ddb2`. Four intrinsics, which is what a collector needs to reach
anything the type system does not name:

| Intrinsic | Emission |
|---|---|
| `SYSTEM.ADR(x)` | the designator walk's address, into `R0` — reuses `Addr`, so it costs nothing extra |
| `SYSTEM.GET(adr, v)` | `v := Mem[DS:adr]` |
| `SYSTEM.PUT(adr, x)` | `Mem[DS:adr] := x` |
| `SYSTEM.LSH(x, n)` | `SL R0, n`, with `n` a constant |

Two facts the tree had to supply:

* **`LSH` is a two-operand node**, not a unary one, even though it reads like a
  function call — it appears as `Ndop` with the count on the right. The count is
  never evaluated as an expression: `SL` takes a 4-bit immediate, so a variable
  count is refused rather than mis-lowered.
* **`ADDRESS` is `SYSTEM.ADDRESS`.** A bare `ADDRESS` is not a type name, and
  the error it produces ("err 0") says nothing useful.

The stack pointer comes from `ood16/stubs/RtStub.asm` rather than from an
intrinsic, because the language has no name for `R13`. `Rt.Mod` supplies the
symbol file, the stub is frameless and returns `R13` — the same
declarations-plus-stub pattern as `Out`, and the first place a runtime value is
exposed to Oberon code.

### 23.1 Verified

`ood16/fixtures/SysMod.Mod`:

```
a := SYSTEM.ADR(v);      a = 0x2002, which is where v lives
SYSTEM.GET(a, w);        w = 42
SYSTEM.PUT(a, 100);      v = 100
w := w + SYSTEM.LSH(1, 3)  w = 50
sp := Rt.SP()            sp = 0x0400
```

### 23.2 Reading frames

This section first said frames live in **SS** and that a `GET` (DS-relative)
therefore could not reach them. That was wrong, and the error was worth the
correction: generated code reaches locals and parameters with `LD`/`ST`
**through DS**, and only *counts* frames down with `SP`. That is deliberate —
it is what lets a pointer to a local be a plain 16-bit DS offset, so a `VAR`
parameter needs no `segment:offset` pair. SS carries nothing of ours.

So the frame area is in DS below the statics: SP starts high, module data
begins at `0x2000`. `Rt.StackGet` therefore reads DS (`OOD16VOC.md` §24.3), and
a collector scanning from `SP` upward walks exactly the frames.

## 24. The cell model's reach: three byte assumptions, and where frames live

Two bugs from one root, plus a correction to a premise in §23.

### 24.1 Literals

`OPT.IntType` picks a literal's type by comparing the **bytes it needs**
against each type's size:

```
IF size <= int8typ.size  THEN int8typ
IF size <= int16typ.size THEN int16typ
```

In the cell model `ShortintSize`, `IntegerSize` and `AddressSize` are all `1`,
so `1234` needed 2 "bytes", no type claimed it until `int32typ` (size 2), and
it became a `LONGINT`. Assigning a `LONGINT` to an `INTEGER` is then err 113 —
with the caret on the literal, which reads as "this number is wrong".

Under model D `IntType` compares against the **widths** 8/16/32 instead, since
those are what the types mean regardless of how many cells they occupy.

### 24.2 Type selection and struct sizes

`Compiler.PropagateElementaryTypeSizes` had the same shape of mistake:

```
OPT.inttyp := OPT.IntType(OPM.IntegerSize)   (* IntType(1) -> the 8-bit type *)
```

so `INTEGER` *was* `INT8` — 127 worked and 128 did not. Model D now selects by
name. And because `INT8/16/32/64` are created in `OPT` with byte sizes
(`EnterTyp("INT16", Int, 2, int16typ)`), their sizes are set from the model:
`INTEGER` 1 cell, `LONGINT` 2, and a `SET` of 2 cells is `SET32`.

The two fixes have to land together. Either alone gives a compiler that
compiles and produces wrong layouts: the first alone made `INTEGER` two cells,
the second alone left it 8-bit.

### 24.3 Where frames actually live

§23 assumed frames were in SS because `SP` counts them. They are not:
generated code reaches locals and parameters with `LD`/`ST` through **DS**, and
`SP` is only an offset that walks down. Keeping frames in DS is what makes a
pointer to a local a plain 16-bit DS offset — a `VAR` parameter would otherwise
need a `segment:offset` pair, which the single-segment model does not have.

`Rt.StackGet` therefore reads DS, not SS. The first version read SS and
returned 0 for a local that had just been written to `DS:0x3FD` — a good
demonstration of why the segment in a stack accessor is a decision, not a
detail.

### 24.4 Verified

| Fixture | Result |
|---|---|
| `B127` / `B128` / `B1234` | all compile; `INTEGER` holds 1234 |
| `Big2.Mod` — `l := 100000` | `l = (34464, 1)`, `r = 1` |
| `SysMod.Mod` | `a = 0x2002`, `sp = 0x400`, `v = 100`, `w = 50` |
| `StackProbe.Mod` — `Rt.StackGet(ADR(local))` | `1234`, read from `DS:FP-1` |

Every earlier fixture is unchanged: `INTEGER` is one cell again, as it was
before §24.2 accidentally made it two.

## 25. A mark phase

`ood16/rt/Gc.Mod` walks live objects. It is written in Oberon, compiled by
`OPV16`, and linked like any library — no compiler change was needed for it,
which is the point.

### 25.1 How it marks

* **Roots** — `Rt.SP()` upward to `0x0400`, reading each frame cell with
  `Rt.StackGet` (§24.3: frames are in DS).
* **Candidate check** — a cell is treated as a pointer only if it lands in
  `[heapLo, heapHi)`; `heapLo` comes from `Heap.Alloc(0)` at module init,
  which hands back the base without advancing, and `heapHi` from
  `Rt.HeapTop()`, which is `R11`.
* **Object check** — `Mem[p-1]` must hold a descriptor address, i.e. a value in
  `[0x2000, heapLo)`. That is what stops an integer that merely looks like a
  heap address from being followed into an object's middle.
* **Mark bit** — the header's low bit. Descriptor addresses are word-aligned,
  so the bit is free, and the collector sets it by storing `h + 1`.
* **Children** — the descriptor's bitmap, word `k DIV 16`, bit `k MOD 16`.

There is **no sweep**: nothing frees yet, so marking has nothing to reclaim.
`Gc.Marked` reports how many objects the walk found.

### 25.2 Two things the walk needed from the compiler

Writing `k DIV 16` and `* 2` made the collector fail with "unsupported binary
operator", and the reason is worth knowing: the frontend **rewrites `* 2` and
`DIV 2` into `ASH`**. `ASH` was not implemented (only `LSH` was), and neither
were `INC`/`DEC`. Both are now, in the same build — modelling "the operators
the fixtures happened to use" rather than "the language" is what left the gap.

The bit test also has to avoid what the ISA lacks: no variable shifts and no
`AND`. Bit `i` of `w` is tested by doubling `w` until bit `i` reaches bit 15
and reading the sign — at most fifteen multiplications.

### 25.3 Verified

`ood16/fixtures/GcTest.Mod` allocates one node in a local pointer, calls
`Gc.Collect`, and reads the field back:

```
r = 7                        the object survived the walk
Gc.Marked = 1                exactly one object was reachable
header of the node = 0x2003  descriptor 0x2002, mark bit set
```

### 25.4 What is still missing

* **Globals are not roots.** The scan covers the stack only, so an object
  reachable only through a module variable would not be marked — and once
  sweeping exists, would be freed while live.
* **No sweep and no free list**, so nothing is reclaimed.
* A pointer into an object's middle is not recognised; the language does not
  produce one, but the conservative scan could encounter an integer that looks
  like one and is rejected by the header check rather than followed.

## 26. The stack and the code overlapped

Adding the collector pushed the linked image to 1447 words and the program
started executing *stack bytes*: the harness put `SP` at `0x0400` and the code
ran to `0x05A7`, so every frame overwrote instructions behind it. The
symptom was a PC walking `0x3F0`–`0x3F9` forever, which reads like a
collector loop and is not one.

Every earlier fixture was under 0x400 words, so the collision had been
invisible since frames moved into DS. Fixed properly enough for now:

* the frame area starts at `0x1800`, below the statics at `0x2000`
  (`ood16/run-asm.mjs`), and `Gc.StackTop` follows it;
* the real fix is for the **linker** to derive the stack top from the code
  end, which it knows and the runtime does not.

### 26.1 Globals as roots: attempted, not landed

Scanning `[0x2000, heapLo)` with the same header validation is three lines and
is in place locally, but the fixture that exercises it (`GcTest2.Mod`, a global
pointer plus two collections) would not settle: with the collector linked,
`Rt.HeapTop()` once returned `0x2008` for a heap whose register was `0x200A`,
and a second variant reported the heap end past the allocations. One real bug
was found and fixed on the way — `Clear` stored `d - parity`, which is the
*bit*, not the descriptor with the bit cleared, so a swept header became `1`.

Rather than commit a half-verified change, the collector is left as §25
describes (stack roots, no clear pass), and the global scan waits for a
session that can watch the register and the heap end together. Recorded here
so it is not rediscovered: **the scan is not the hard part; the heap end is.**

## 27. The heap as a variable, and globals as roots

### 27.1 The allocator moved into Oberon

`ood16/rt/Heap.Mod` owns the bump pointer as a module variable instead of
`R11`:

```oberon
PROCEDURE Alloc*(size: INTEGER): INTEGER;
BEGIN
  IF top = 0 THEN top := Rt.HeapBase() END;
  p := top; top := top + size;
  IF top > Limit THEN Rt.Fail END;
  RETURN p
END Alloc;
```

A register is **scratch** in this calling convention — nothing saves it across
a call — so a collector that read `R11` was relying on luck, which is exactly
what went wrong in §26. Being a variable, the pointer is also *readable* as the
heap's end, so `Gc` asks `Heap.Top()` and the heap end becomes a fact.

Two details that are not incidental:

* **`top = 0` means "not yet initialised".** The base is link-time data, so it
  is taken from `Rt.HeapBase()` (which reads the linker's `R11` once, before
  any allocation). Doing it lazily removes any dependence on module
  initialisation order.
* **The limit is `0x7F00`, not `0xF000`.** The pointer is a 16-bit signed
  `INTEGER`: past `0x7FFF` it wraps negative, and `0F000H` is a `LONGINT`
  literal, so a wrapped value still compares as "below the limit" and the check
  silently never fires. A 32-bit top would lift the ceiling; until then the
  heap ends at `0x7F00`.

`ood16/stubs/HeapStub.asm` is gone; `NEW` resolves to `Heap.Alloc` in the
module.

### 27.2 Globals are roots

`Collect` now scans two ranges with the same header check:

```
for i := SP to 0x1800        do Mark(StackGet(i))    (* frames *)
for i := 0x2000 to heapLo-1  do Mark(MemAt(i))       (* statics *)
```

### 27.3 The mark bit had to move

The first version marked with bit 0 of the header. **Descriptors are not
aligned** — `0x2003` is an ordinary descriptor address — so every object looked
pre-marked and nothing was ever marked. The mark is now **bit 14 (`0x4000`)**,
which no descriptor or header in `0x2000`–`0x3FFF` carries; `0x8000` was
tempting but is a `LONGINT` literal and cannot be added to an `INTEGER`.

`Clear` walks the contiguous heap and masks the flag back off, which is also
the skeleton a sweep will use.

### 27.4 Verified

| Fixture | Result |
|---|---|
| `GcTest.Mod` — pointer in a **local** | `r = 7`, `Gc.Marked() = 1` |
| `GcTest2.Mod` — pointer in a **global** | `r = 9`, `Gc.Marked() = 1` |
| `Pointers.Mod` | objects at `0x2008` and `0x200B`, three cells apart |
| `HeapRun.Mod` — 400 allocations of 200 cells | `uart = HEAP!`, halted |

### 27.5 Still missing

A **sweep**: nothing frees, so `Clear` only resets flags. And the 16-bit top
caps the heap at `0x7F00`, which a 32-bit pointer would fix — the same change
that would let the limit check be honest without the wrap caveat.

## 28. Sweep

The collector now reclaims, and the heap reuses.

### 28.1 Block layout

A free block is an ordinary object with a zero header:

```
header 0            free marker (a live header holds a descriptor address)
cell 0              block length, header included
cell 1              next free block, or 0
```

**The length counts the header**, because that is what `NEW` asks for: it
requests `size + 1`. The first version stored the object size instead, so no
request ever fit a block of its own size and nothing was reused — a bug that
looks like "sweep finds nothing" rather than "the arithmetic disagrees".

`Alloc` is first fit over that list and bumps only when nothing fits. No
splitting, no coalescing, and blocks of fewer than three cells cannot hold both
fields, so they are dropped.

### 28.2 The branch range, solved by splitting

§27's attempt failed because a conditional branch reaches 255 words and the
collector spanned ~300. The fix was not a compiler change: the collector is now
`Mark` + `MarkChildren` + `SweepOne` + `Sweep` + `Collect`, each small enough
that every branch fits. It assembles, which is the check.

That also means the long-branch work is still outstanding — and still worth
doing, because a *user* program of a few thousand words will hit the same wall.

### 28.3 Conservative marking keeps things alive

The scan cannot tell a live pointer from a value left above `SP` by a popped
push. The first fixture showed it plainly: with `b := Make()`, the pointer was
still in a live frame cell, so `b` stayed marked after `b := NIL`. Allocating
the same object inside a procedure that then returns (`Drop`) leaves the pointer
below `SP`, where the scan does not look — and that block is swept.

Precise collection needs stack maps: per frame, which cells are pointers. That
is a compiler feature, and the honest next step for the collector.

### 28.4 Verified

| Fixture | Result |
|---|---|
| `GcSweep.Mod` — allocate, `Drop` inside a callee, collect, allocate again | the second allocation lands on the dropped block (`0x2010`), `Marked() = 1` |
| `GcTest.Mod` / `GcTest2.Mod` | `m = 1` with `r = 7` / `r = 9` |
| `Pointers.Mod` | unchanged, three cells apart |
| `HeapRun.Mod` | `uart = HEAP!`, halted |

## 29. Clearing popped cells: the cheap half of precise roots

§28 ended with a precise collector needing per-frame stack maps. This is not
that, but it removes the case that actually bit: **dead temporaries**.

### 29.1 The problem, concretely

```oberon
b := Make();     (* the address passes through a pushed temporary *)
b := NIL;
Gc.Collect;      (* b stayed alive anyway *)
```

A conservative scan reads every cell from `SP` upward. Popping a value moves
`SP` past it but leaves the value in the cell, so the collector still finds a
"pointer" there and keeps the object. The object is then unreachable by the
program and unreclaimable by the collector.

### 29.2 The fix

`R6` is reserved as a permanent zero — set once at the start of each module
body — and `Pop` writes it into the cell it releases:

```
LD  R0, [SP]
ST  R6, [SP]     ; the released cell no longer reads as a pointer
ADD SP, 1
```

Two instructions per pop, one register spent. **This is not stack maps.** Live
temporaries, parameters and locals are still scanned conservatively, so a value
that is merely *stale in a local* still retains its object; and a pointer held
only in a register is invisible to the scan, which is safe because a live
register value always came from somewhere the program also holds.

### 29.3 Verified

| Fixture | Result |
|---|---|
| `GcSweep2.Mod` — pointer returned through a temporary, then `NIL` | `Marked() = 1`, and the next allocation **does not move the heap top**: `reused = TRUE` |
| `GcSweep.Mod` — pointer dropped inside a callee | unchanged, reuse by address |
| `GcTest` / `GcTest2` | `m = 1`, `r = 7` / `r = 9` |
| `Pointers`, `HeapProbe` | unchanged |
| `HeapRun` | `uart = HEAP!`, halted |

The measure is the heap top: if the freed block is reused, `Heap.Top()` does not
move when the next object is allocated. That is a fact about the allocator
rather than about an address the test has to guess.

## 30. Zeroed locals, and a correction about stack maps

### 30.1 Why stack maps were not the next step

§28 and §29 both ended by pointing at per-frame stack maps. Reading the problem
again, they would buy less than that suggested:

* the collector is already **safe** — a conservative scan never frees a live
  object, only fails to free a dead one;
* a map says which cells are *pointer-typed*, so a stale value in a
  pointer-typed local is scanned and retained exactly as before;
* a pointer held only in a register is invisible either way, which is safe
  because the program also holds it somewhere the scan can see.

So maps would remove false retention from *integer* cells that happen to look
like addresses — real, but not the case that bites. The case that bites is an
**unassigned local in a reused frame**.

### 30.2 The fix

The prologue now writes zero over every local slot it reserves:

```
SUB SP, locals
ST  R6, [FP-1] … ST R6, [FP-n]     ; at most fifteen, since frames are capped
```

The cost is bounded by the existing frame limit. A language-level benefit comes
with it: an unassigned local now reads `NIL` rather than whatever the previous
occupant of that cell left behind.

### 30.3 Verified

`GcStale.Mod` calls one procedure twice — the first call allocates into a local,
the second call assigns nothing in the same cell:

```
nilAtEntry = 1     the second call's local reads NIL
Marked()   = 0     the object abandoned by the first call is not retained
```

The other collector fixtures and a sample of the suite (`Tiny`, `Rec`,
`Locals`, `VarPar`, `GcTest`, `GcTest2`, `GcSweep`, `GcSweep2`) are unchanged.

### 30.4 What is actually left

* **Long branches.** Still the only thing that stops a user program of a few
  thousand words from assembling. The collector was kept under 255 words per
  branch by splitting; a user cannot be asked to do that.
* **Sweep quality**: no splitting, no coalescing, and blocks under three cells
  are dropped. Fine for a first collector, wasteful for a long-running program.
* **A 32-bit heap pointer**, to lift the `0x7F00` ceiling.

## 31. The branch limit is measurable, and it stops the sweep work here

Adding splitting and coalescing to the allocator pushed `Heap.Take` to a
**352-word** procedure, and `JZ` reaches ±255. What matters is not that one
procedure but the ratio behind it: this codegen produces roughly **15
instructions per source statement**, so a procedure of about twenty statements
is already out of range. That is ordinary code, not an outlier.

The collector has been kept assemblable by splitting it into five small
procedures. That trick is now at its limit — the sweep work needs a `Take` and a
`Sweep` that are each over the line, and further splitting shreds the code
without addressing the cause.

### 31.1 The fix, when it is taken

Not the trampoline tried in §28 (it corrupted data). The structural form makes
every *conditional* branch a short hop and routes every long transfer through
the register jump, which reaches 16 bits. For an `IF`:

```
        <condition>
        J<inverse> Lelse     ; short: hops over two instructions
        NOP
        LDI Lthen            ; long transfer, 16-bit
        MOV R4, R0
        JMP R4
        NOP
Lelse:  <else body>
        LDI Lend
        MOV R4, R0
        JMP R4
        NOP
Lthen:  <then body>
Lend:
```

and a `WHILE` in the same shape:

```
Ltop:   <condition>
        JNZ Lbody            ; short
        NOP
        LDI Lend
        MOV R4, R0
        JMP R4
        NOP
Lbody:  <body>
        LDI Ltop
        MOV R4, R0
        JMP R4
        NOP
Lend:
```

The difference from the reverted attempt is that the then/else blocks are
*reordered* rather than one being reached through a nested transfer, so no
branch ever needs to span a body. It should be proven on a program with a single
long `IF` before the collector sees it.

### 31.2 State

Reverted to the last verified collector (repo `270b84d`): `GcTest` marks its one
object (`m = 1`, `r = 7`), and no heap code is left half-changed. Splitting and
coalescing are specified above and in §28, and wait on the branch work.

## 32. Coalescing adjacent free blocks

Sweep now merges runs. Without it a long-lived program fills the heap with
single-object holes that no larger request can ever use — the failure mode that
looks like "the collector isn't collecting".

The merge bookkeeping (`runP`, `runLen`, `inList`) lives in **module variables**
and the decision is in `Extend`, because putting it inline made the sweep loop
body 272 words and its back-edge unreachable (§31). With the split the loop body
is a few instructions and every branch fits.

* A run is chained by its **first** block as soon as the accumulated length can
  hold a length and a link (three cells); its recorded length grows as the run
  does.
* Merging is what makes `GcCoalesce` pass: two 3-cell blocks freed adjacently,
  one 6-cell block afterwards, and a 5-cell request fits without moving the heap
  top.

**Splitting is not in**: serving a small request from a large block still wastes
the rest. That change lives in `Heap.Take`, which reached 352 words and cannot
land before the branch work.

### 32.1 Verified

| Fixture | Result |
|---|---|
| `GcCoalesce.Mod` | `merged = TRUE` — the heap top does not move |
| `GcSweep` / `GcSweep2` | reuse unchanged |
| `GcTest` / `GcTest2` / `GcStale` | `m = 1`, `m = 1`, `m = 0` as before |
| `Pointers`, `HeapRun` | unchanged |

## 33. Long branches

§31 measured the problem: about fifteen instructions per source statement, so a
twenty-statement procedure exceeds the 255-word conditional branch. It is fixed
now, and the fix is the structural one sketched there — no trampoline.

### 33.1 The shapes

A conditional branch only ever hops over a few instructions; every long transfer
goes through `R4`, which reaches 16 bits. `IF` puts the then-block inline and
reaches the false path with a long jump; `WHILE` and `REPEAT` do the same for
their exits and back edges.

### 33.2 The subtlety that sank the first attempt

`LDI` writes **R0**, and building a 16-bit target means `LDI`. So a long jump
*destroys whatever is in R0* — and `BoolOf`, `Less`, `AddPair`, `SubPair` and
`NegPair` all have a result sitting there when they jump. The first trampoline
corrupted data because of it.

There are now two jumps with different obligations:

| jump | cost | reaches | preserves R0 |
|---|---|---|---|
| `ShortJump` — `CMP R0,R0` + `JZ` | 2 words | 9 bits | **yes** |
| `LongJump` — `LDI` + `MOV R4,R0` + `JMP R4` | 4 words | 16 bits | no |

Expression helpers use `ShortJump`; statement transfers use `LongJump`. The
distinction is the whole fix.

### 33.3 What it unlocked

* The allocator's `Take` with splitting — 352 words — assembles and works.
* `GcSplit`: one 6-cell hole serves two 2-cell requests, heap top unmoved.
* Splitting is now in, so sweep quality is complete: free blocks merge
  (§32) and large blocks split.

### 33.4 Verified

All fourteen plain fixtures and all nine heap/collector fixtures pass, including
`GcSplit` (`split = TRUE`) and `GcCoalesce` (`merged = TRUE`).

### 33.5 A cheaper long jump is coming

`!!ADDFIXRTL.md` in the Deep16 repo specifies the fix that makes
`ADD R15, Rs` the ISA's non-delayed, 16-bit register-relative jump. When it
ships, `LongJump` becomes **one instruction** instead of `LDI` + `MOV R4,R0` +
`JMP R4`, and the pressure that produced §31 exists only for conditional
branches.

### 33.6 What is left

* **Code density**: ~15 instructions per statement is why the range was tight.
  A peephole pass (the expensive-integer path, redundant moves, direct `LDI`
  into a target) would buy more room than any further branch work.
* A **32-bit heap pointer**, to lift the `0x7F00` ceiling.
* The sweep's free list is still unsorted and uncounted; a size-class or
  best-fit variant is a later refinement.

## 34. The BDOS bridge

A BDOS call is a far call into the `CS=0x4000` chapter. The calling convention
is the one the BDOS tests document:

| register | meaning |
|---|---|
| `R0` | function |
| `R1` | argument (`R4` is a fourth argument for the file calls) |
| `R2:R3` | target `CS:PC` = `0x4000:0` |
| `R10:R11` | return `CS:PC` |
| `JML R2` | the far jump, delayed |

The chapter returns with `JML R10`. None of that is expressible in Oberon
here, so `ood16/stubs/BdosStub.asm` does it once:

```oberon
version := Bdos.Call(0, 0, id)     (* R0 -> result, R1 -> id *)
```

* `fn` and `arg` sit at `FP+4` and `FP+3` in the ood16 frame; their addresses
  are read into `R8`/`R9` first, because building the jump pairs writes `R0`.
* The target segment `0x4000` cannot come from one `LDI` (it is in the
  `0x4000`–`0xBFFF` hole): `LDI 0` then `OR R0, 14`.
* The return segment is `0` because a linked ood16 image runs in `CS 0`.
* `R1` comes back through the third, `VAR` parameter — which is what proves the
  whole register contract survives the round trip.

`run-asm.mjs --bdos` places the chapter at `0x40000`, as the loader does.

### 34.1 Verified

`BdosTest.Mod`: `Bdos.Call(0, 0, id)` — function 0 returns `R0 = 1` and
`R1 = 0x4244`:

```
version = 1        the far call happened and returned
id      = 0x4244   R1 made it back through the VAR parameter
```

### 34.2 A model-D bug this exposed

Writing the three-parameter declaration broke at compile time with err 123 on
the `VAR` argument. Reproduced with two tiny modules: **importing a procedure
with a `VAR INTEGER` parameter failed under `-OD`**, while it worked under the
default model. The symbol file encoded an `Int` type by its **cell size**, and
in the cell model `SHORTINT` and `INTEGER` both write `1` — so the formal came
back as the 8-bit type and no longer matched `INTEGER`.

Fixed in `OPT`: model D writes the **width in bytes** (`OPT.IntBytes`), which is
what distinguishes `INT8/16/32/64` regardless of the cell model.

### 34.3 Far calls, and what is still hand-written

Only the BDOS entry point is far-called, and the bridge hardcodes it. A
*general* far call in the compiler — a procedure living in another code
segment — still waits for a linker that places code in more than one segment,
which nothing needs yet. The mechanism (`JML` through an even pair, return
through `R10:R11`) is now proven on the board's real interface.

## 35. Files and Strings

### 35.1 The `R4` bridge

The file and graphics calls take a third input in `R4` (`fcreate`'s type,
`read-slice`'s destination in DS, `gfx-write`'s value). `Bdos.Call4(fn, arg,
r4, r1)` is the same far call with `R4` loaded from `R5` — `R5` because `R4` is
the register being set and `R6` is the emitter's zero register.

Verified with the one pair a simulator can answer without flash: `gfx-write`
(25) to offset `0x200` with value `0x1234`, then `gfx-read` (24) back —

```
r = 4660 = 0x1234
```

### 35.2 `Files`

`ood16/rt/Files.Mod` wraps the BDOS file services in the house style: names are
DS offsets of NUL-terminated CHAR arrays, slices are slice numbers, and the
BDOS `R1` comes back through the `VAR` parameter for its error codes.

| Procedure | BDOS | Registers |
|---|---|---|
| `Files.Size(slice, r1)` | 29 `fsize` | `R1` slice → `R0` length |
| `Files.Delete(name, r1)` | 28 `fdelete` | `R1` name → `R0` status |
| `Files.Create(name, typ, r1)` | 27 `fcreate` | `R1` name, `R4` type → `R0` slice |
| `Files.ReadSlice(slice, dest, r1)` | 11 `read-slice` | `R1` slice, `R4` destination → `R0` status |

### 35.3 `Strings`

`ood16/rt/Strings.Mod` works on NUL-terminated strings addressed by their **DS
offset** — a plain `INTEGER`, which is what `SYSTEM.ADR` of a CHAR array yields
and what BDOS expects for a file name. The compiler has no string type, so
length is found by scanning with `SYSTEM.GET`.

| Procedure | Behaviour |
|---|---|
| `Strings.Length(s)` | characters before the terminator |
| `Strings.Copy(src, dst)` | copies including the terminator; the caller sizes `dst` |
| `Strings.Compare(a, b)` | negative, zero or positive like `strcmp` |

### 35.4 Verified

`StringsTest.Mod` builds `"HI"` and `"HA"` in CHAR arrays and checks
`Length = 2`, `Compare(equal) = 0`, and `Compare` after one character changes
`= 8` (`'I' - 'A'`). `FilesTest.Mod` is the `R4` round trip above.

### 35.5 What is not testable here yet

`Files.Create`/`Delete`/`Size`/`ReadSlice` compile and link, but exercising them
needs the simulator's **flash model** populated with slices, which the fixture
runner does not do (`tests/bdos.test.js` does it for the kernel's own tests).
That is the next step for `Files`: the same harness setup, then a file
round-trip.

## 36. The flash harness, and the Files round-trip

The harness has the pieces the file calls need (`run-asm.mjs --flash`): the
slice image in the simulator's SPI flash, the BDOS chapter at `0x40000`, the
BIOS block at `CS=0x3000`, the SWI vector, and `--base 0x100` so the program
does not sit on physical `0..2`. `FilesRoundTrip.Mod` calls Create, Size,
ReadSlice, Delete, and a second Delete to see the not-found code.

A flat ood16 image at segment 0 cannot host the SWI path:

* BDOS reaches SPI through **BIOS via `SWI`**;
* the SWI vector (physical `2`) must hold `swi_to_bios`, which lives at
  **`0x01F3`** in the kernel's flat image;
* our program's own flat code occupies `0x0100`–`0x0500`, so the vector points
  *into* the program. The kernel needs `0x0000`–`0x5700` and the program needs
  the same space.

### 36.1 The app-slice layout

`run-asm.mjs --slice` now boots `ood16` the way `ted` runs: the full kernel
image, its DS mirror, PS/2 layout tables, BIOS block and SWI vector sit at low
memory; the program's code is placed at `CS=0x0800` and its data at
`DS=0x9000`, with `DS=SS=0x9000` and `SP=0x1800`. The linker's data offsets are
unchanged (`0x2000` onward), so `DS=0x9000` addresses the same labels at
`0x9000:0x20xx`.

### 36.2 Bugs the round-trip exposed and fixed

* **`BdosStub` assumed scratch registers survived BDOS.** It held the `VAR r1`
  pointer in `R7` and used `R12` as its frame pointer across the far call.
  BDOS uses `R2..R9` freely, and `read-slice` leaves `R12` changed. The return
  then stored `R1` through a bogus pointer and restored `SP`/`LR` from a bogus
  frame, jumping to `0xFFFF` before `Delete` ran. The bridge now saves `LR`,
  `FP`, `R11` (heap base), `R6` (zero register) and the `r1` pointer on the
  stack and addresses them through `R13`, which BDOS does not touch.
* **The fixture buffer was too small.** `read-slice` copies all 2048 words of a
  slice into the destination in DS; a 64-word `buf` let the erased slice tail
  overwrite every variable after it. `FilesRoundTrip.Mod` now declares
  `buf: ARRAY 2048 OF INTEGER`.
* Entry modules must be compiled with `-OD -m` so their body ends in `HLT`
  rather than returning into its own start as a library.

### 36.3 Verified

`FilesRoundTrip` in the app-slice layout (`CS=0x0800`, `DS=SS=0x9000`)
returns to `SP=0x1800`, with BDOS `DS` and `ES` restored:

| Field | Value |
|---|---|
| `created` | `63` (first free slice scanning down from slice 63 in the 64-slot BF pool; was `223` in the old 224-slot layout) |
| `size` | `2040` (`fsize` text default for an erased slice) |
| `read` | `0`; `buf[0] = 0x5003`, `buf[1] = 0xFFFF` (the new slice header) |
| `deleted` | `0`; `e1 = 0`; directory entry removed |
| second `Delete` | `again = 0xFFFF`, `e2 = 8` (not found) |

Earlier fixtures still pass: `BdosTest` (`id = 0x4244`, `version = 1`),
`FilesTest` (`r = 0x1234`), and `StringsTest` (`la = 2`, `same = 0`, `diff = 8`).

## 37. Real `Out` over BIOS, string literals and open arrays

The console stub is gone. `ood16/rt/Out.Mod` is a real Oberon library
(`Char`, `Ln`, `String`, `Int`) over `ood16/rt/Bios.Mod`; `ood16/stubs/BiosStub.asm`
implements the only primitive, `Bios.PutChar(ch)`, with `SWI` function 2.
The old `ood16/stubs/Out.Mod` declarations and `OutStub.asm` are removed.

### 37.1 The BIOS SWI bridge

`Bios_PutChar` keeps its state on the stack through `R13`, because the BIOS
clobbers the shared scratch registers (`R4`, `R7`, `R8..R12`) while `R0..R3`
and `R13/R14` are banked across `SWI`. The active `R12` is not banked, so the
stub saves/restores `R6` (the zero register), `R11` (the linker's heap base)
and `R12` (FP), loads `R1` with the character, sets `R0 = 2`, and executes
`SWI`. No direct MMIO write remains in the library.

`run-asm.mjs --slice` now assembles the kernel/BIOS with `CONSOLE_MIRROR`, so
BIOS output reaches both the tile screen and the simulator's UART queue while
still running that same BIOS path.

### 37.2 What OPV16 had to add

The standard `Out.String("...")` call passes a string literal to an open
`ARRAY OF CHAR` parameter, so two gaps in `OPV16` were filled:

* **String literals** get a static copy in the module's data segment after the
  descriptors. `CollectStrings` allocates one DS cell per character plus the
  NUL cell and stores the module-relative offset in `conval.intval`; passing
  it to an open-array formal loads `<Module>_D+offset` with `LWI`.
* **Open-array parameters** (`ARRAY OF CHAR`) travel as one DS address cell
  for now. In `Addr`, indexing an open-array formal loads the address from its
  frame cell instead of using the cell's own address; in `Call`, a literal or
  an array designator pushes that address. There is no hidden length yet, so
  the libraries treat these strings as NUL-terminated and `LEN` on them remains
  unsupported.

`Out.Int(x, n)` right-justifies in field width `n`, prints the sign before the
digits, and handles `-32768` with a static string because its magnitude does
not fit a 16-bit `INTEGER`.

### 37.3 Verified

| Fixture | Result |
|---|---|
| `Hello.Mod` | `uart = hello from ood16\x0a`, `SP = 0x1800` |
| `OutTest.Mod` | `uart = hi 0    42   -7  -32768\x0aliteral`, `SP = 0x1800` |
| `ImportOut.Mod` | `uart = Hi\x0a` through the real `Out` and `BiosStub` |

`OutTest` covers both a fixed CHAR array (`Out.String(s)`) and a string literal
(`Out.String("literal")`), plus `Out.Int` zero, padding, negative and minimum
values. The earlier `BdosTest`, `FilesTest`, `StringsTest`, `FilesRoundTrip`,
`Tiny` and `Control` fixtures still pass after the compiler and harness
changes.

## 38. SD card FAT32 binding and round-trip

`ood16/rt/Sd.Mod` binds the BDOS SD/FAT32 calls to Oberon. Names are
NUL-terminated strings, so string literals and CHAR arrays work directly; data
buffers are DS offsets of one-cell-per-byte arrays, matching the BDOS FAT
interface.

| `Sd` procedure | BDOS | Notes |
|---|---|---|
| `Init(err)` | 30 | card reset/identify; `0` ready, else stage |
| `Device(err)` | 41 | query selected device (`DeviceSd=0`, `DeviceIf=1`) |
| `SetDevice(dev, err)` | 41 | select FAT device; invalidates mount/open state |
| `MountDev(dev, err)` | 33 | mount `DeviceSd` (FAT32) or `DeviceIf` (FAT12); `0` ok |
| `Mount(err)` | 33 | mount SD/FAT32; `0` ok |
| `MediaCheck(err)` | 40 | `0` same, `1` changed, `2` absent/invalid |
| `Open(name, mode, err)` | 34 | `mode` `OpenRead=0`, `OpenWrite=1`; handle or `-1` |
| `Read(handle, dst, len, err)` | 35 | request `{handle, dst, len}`; byte count or `-1` |
| `Write(handle, src, len, err)` | 36 | request `{handle, src, len}`; byte count or `-1` |
| `Close(handle, err)` | 37 | `0` or `-1` |
| `Delete(name, err)` | 38 | `0` or `-1` |
| `Find(name, entry, err)` | 39 | `0` entry, `-1` with `err=5` missing |
| `Next(entry, err)` | 39 | `0` entry, `1` end; request name cell is 0 |

`Entry` is the 16-cell BDOS record: 11-character 8.3 name, attribute, cluster
low/high, size low/high. Errors use the BDOS FAT codes `1..10`; `ErrNotFound =
5`, `ErrIO = 8`, etc.

`run-asm.mjs --sd` implies `--slice` and installs the `tests/fat-fixture.js`
FAT32 volume on `sim.sdCard.sectors`. The same bridge hardening was needed:
`BdosStub` now saves/restores `R6` and `R11` across a BDOS call in addition to
`R12`/`LR`/the `r1` pointer.

### 38.1 Verified

`SdRoundTrip.Mod` runs in the app-slice layout (`CS=0x0800`,
`DS=SS=0x9000`, `SP` returns to `0x1800`):

```
sd init=0 mount=0 root=2 next=1 hello=1 size=1 open=0 read=5 close=0
create=0 wrote=700 writeClose=0 reopened=0 readBack=700 readClose=0 bad=0
newFound=0 newSize=1 deleted=0 gone=-1 goneErr=5 removed=-1 removedErr=5 media=0
```

It covers: mount; walking the root with `Next` (`HELLO.TXT`, `BIG.BIN`); finding
and reading `HELLO.TXT` (`HELLO`); creating/writing a 700-byte file across two
allocated clusters and reading it back byte-for-byte; checking the directory
size (`700`); deleting it; and confirming that reopen and find then return
`-1` with `err = 5` (`FAT_ENOTFOUND`). `MediaCheck` returns `0` (same volume).
The earlier BF `FilesRoundTrip`, `BdosTest`, `FilesTest`, `ImportOut` and `Out`
tests still pass.

## 39. Internal flash FAT12 (`if:`) round-trip

After merging `FLASHFAT.md` and the FAT12/IF BDOS changes, `Sd` gained the
device-selection calls (`Device`, `SetDevice`, `MountDev`) for the two FAT
volumes: `DeviceSd = 0` (external SD, FAT32) and `DeviceIf = 1` (internal
config flash, FAT12 superfloppy at `0x0E0000`). The app-slice harness now
keeps the BF image small (`buildSlices({content: false, startMode: 0})`) so it
does not cross the IF base, and `run-asm.mjs --if` installs a FAT12 volume
with `HELLO.TXT` at `sim.spiFlash.mem` offset `0x0E0000`.

`IfRoundTrip.Mod` verifies:

```
if mount=0 dev=1 root=1 next=1 hello=1 size=1 open=0 read=9 close=0
create=0 wrote=1500 writeClose=0 remount=0 reopened=0 readBack=1500
readClose=0 bad=0 newFound=0 newSize=1 deleted=0 gone=-1 goneErr=5
removed=-1 removedErr=5
```

It mounts the IF volume, confirms BDOS 41 reports device `1`, walks the root,
reads `HELLO.TXT` (9 bytes: `hello if\n`), creates/writes a 1500-byte file
across FAT12 clusters, remounts to force the flash write-back cache to flash,
reads the file back byte-for-byte, checks its directory size, deletes it, and
confirms both reopen and find report `-1` with `err = 5`. `SP` returns to
`0x1800`. The SD/FAT32 `SdRoundTrip` and BF `FilesRoundTrip` fixtures also
still pass in the merged layout; BF `fcreate` now returns slice `63` as its
first allocation in the 64-slot BF pool (slice `223` was the old 224-slot layout).

## 40. Synced main: BIOS source split and ISA revision B

`origin/main` was merged into `ood16-investigation` on 2026-12-17. The relevant
changes to the substrate are:

* **BIOS source separation.** BIOS now lives in `asm/bios.asm`; the last line
  of the BIOS section of `asm/forth_nano.asm` is
  `.include "asm/bios.asm"`. The assembler gained `.include` preprocessing
  (`js/deep16_assembler.js`), with a Node resolver in `scripts/asm_source.mjs`
  and a browser `includeFiles` map. `tests/helpers.js`'s `assemble()` installs
  the Node resolver by default, and `scripts/make_image.mjs`, `make_dicts`,
  linker tests and image tests use it. So `ood16/run-asm.mjs` now assembles the
  kernel through the same include-aware resolver.

  This is a **source** split, not yet a segment-relative standalone chapter:
  `asm/bios.asm` still has `.org 0x4A00`, `BIOS_BASE` deltas and flat
  assumptions; `make_image.mjs` still scatters flat `0x4A00..` into
  `CS=0x3000`; `asm/ill_block.asm` still carries flat BIOS offsets; and the
  ood16 harness still copies `0x4A00..0x6FFF` out of the flat image. Three BIOS
  references remain to kernel-owned labels: `utx_lr`, `gs_active`, and
  `text_attr`. Those are the remaining cleanup before ood16 can assemble BIOS
  alone as a `CS=0x3000` chapter.

* **Main's other new pieces.** Main also added native resident BDOS boot,
  the native shell (`asm/shell.asm`), LDI zero-extension (ISA revision B),
  and RTL revision-B fixes. The BIOS `run-asm` copy still works with the
  include-expanded flat image; ood16 fixtures continue to run through the
  app-slice layout.

### 40.1 ISA revision B: LDI zero-extension

The assembler and cores now zero-extend LDI's 15-bit field, so one LDI reaches
only `0x0000–0x7FFF`; `LWI` is a mnemonic that refuses patterns above `0x7FFF`
instead of silently loading a different value.

`OPV16.LoadConst` was updated accordingly:

* values `0..0x7FFF` emit `LDI x`;
* values `0x8000..0xFFFF` emit `LDI (x DIV 2)` followed by
  `MOV R0, R0 << 1` (or `<< 1 + 1` when odd), which is the assembler's
  two-word revision-B recipe.

`ood16/stubs/RtStub.asm`'s `0xF000` became `LDI 0x7800; MOV R0, R0 << 1`.
The voc fork commit was rebuilt and the ood16 fixtures were recompiled with
it: `IfRoundTrip`, `SdRoundTrip`, `FilesRoundTrip`, `Hello`, `OutTest`,
`ImportOut` and `GcTest` all pass under the merged main + app-slice harness.
`ood16/run-asm.mjs` continues to find `swi_to_bios` by symbol, so the new
kernel layout does not change the app-slice boot.

## 41. M1 runtime hardening: checks, traps, and collector accounting

This pass closes the M1 checks the backend had been deferring and adds the
stress fixture that makes the collector's accounting visible in the simulator.
The voc fork changes are in `OPV16.Mod`; the fixtures and runtime changes are
in `ood16/`.

### 41.1 Traps through the ILL vector

Runtime failures push a trap code and call `Ood16_Trap` in normal context.
`ood16/stubs/TrapStub.asm` is appended to every linked image by `link-asm.mjs`;
it prints a short name through the UART (`NIL!`, `BOUND!`, `GUARD!`,
`ASSERT!`, or `TRAP!`). In the flat/slice harness it then halts; in a resident
shell `.EXE` it detects the shell return pair saved at `DS:0x1FE0`/`0x1FE1`
(shell CS `0x9000`) and returns to `shell> ` with `JML R10`. This avoids the
previous `NIO` protocol, which the resident ILL handler treated as an unknown
word and skipped.

`link-asm.mjs` starts code at `0x10` by default (and emits `ood16_entry`),
reserving the segment-0 vector page. `run-asm.mjs` takes the entry from
`ood16_entry`, so the same linked image works flat and in the app slice at
`CS=0x0800`.

The checks emitted by `OPV16` are:

| Construct | Emission | Trap code |
|---|---|---|
| pointer dereference `p^`, `p.f`, `p^[i]` | `CMP R0, 0; JNZ ok;` trap call code 1 | 1 (`NIL`) |
| fixed-array index `a[i]` | runtime check `0 <= i < n`; trap call code 2 | 2 (`BOUND`) |
| pointer downcast `p(T)` | `Rt_TypeGuard(p, T)` descriptor-chain check, trap call code 3 | 3 (`GUARD`) |
| `p IS T` | `Rt_TypeGuard(p, T)` result normalized to 0/1; NIL answers FALSE | none |
| `WITH` fallthrough | trap call code 3 on the no-match path when there is no ELSE | 3 (`GUARD`) |
| failed `ASSERT` / `HALT` | trap call code 4; disabled assertions emit nothing | 4 (`ASSERT`) |

`NilCheck` and `BoundsCheck` respect the existing `nilchk`/`inxchk` target
options; guards respect `typchk`. Type descriptors gained a second metadata
word: `[size, base descriptor, pointer bitmap...]`. `Gc.MarkChildren` now reads
its bitmap at descriptor offset 2 (`DescBits = 2`), and the emitter records
the base record descriptor for every allocated record type and for local type
declarations so an `IS` target or guard works without a variable of that type.

`Rt_TypeGuard` is a leaf stub in `RtStub.asm`. It drops its two actuals,
returns the pointer when its header's descriptor chain reaches the target
descriptor (including the target itself), and returns 0 for NIL or a mismatch.

Traps now push the code and call `Ood16_Trap` (TrapStub.asm) in normal context
rather than executing `NIO`; this works in the flat harness and in resident-shell
`.EXE`s, where a trap reports and returns to `shell> ` (see §45).

### 41.2 Verified fixtures

| Fixture | Result |
|---|---|
| `TrapNil.Mod` | `r := p.x` on an unassigned pointer halts with `uart = NIL!\x0a` |
| `TrapBounds.Mod` | `i := 5; a[i] := 1` on `ARRAY 4` halts with `uart = BOUND!\x0a` |
| `TrapAssert.Mod` | `ASSERT(1 = 2, 20)` halts with `uart = ASSERT!\x0a`, before `x := 9` |
| `TrapGuard.Mod` | downcasting a `Base` object to `Ext` halts with `uart = GUARD!\x0a` |
| `GuardOk.Mod` | `b IS Ext` and `b IS Base` are true, `b(Ext).x + y = 7`; descriptor chain `ExtDesc -> BaseDesc` |
| `GcStress.Mod` | 7 batches of 100 41-cell objects (`totalCells = 28700` > heap capacity) with 7 collections: `collections=7`, `markedSum=21`, `liveAtEnd=123`, `freeAtEnd=4100`, `topFirst=topEnd`, `balanced=TRUE`, `ok=1` |

`GcStress` also adds accounting to the runtime: `Gc.LiveCells()` counts each
marked block's object cells plus its header, `Heap.FreeCells()` walks the free
list and sums block lengths including headers, and `Heap.Base()` exposes the
heap's first cell. The fixture asserts

```
liveAtEnd + freeAtEnd = topEnd - Heap.Base()
```

after all seven collections, and asserts that the coalesced free block serves
every batch after the first without moving the heap top. The stress fixture
still uses the existing 16-bit signed `INTEGER` heap pointers and `Limit =
7F00H`; it passes by reclaiming and reusing cells, so the 32-bit approach
pointer remains the next heap improvement rather than a prerequisite for M1.

### 41.3 What remains

* `Ood16_Trap` reports through the UART and returns to the resident shell (or
  halts in the flat harness); the shared BIOS/DIV ILL path is left untouched so
  `DIV`/`DIV32` emulation keeps working. The standalone ood16 boot image is not
  needed for M2 because tests ship as resident-shell `.EXE` files.
* `Neguard` assignment checks for record VAR parameters and `WITH` checking
  without a pointer guard are not implemented; the pointer guard and `IS`
  paths are.
* Bounds checks cover statically sized arrays. Open/dynamic arrays still carry
  only a data address, with no length cell to compare against.
* Descriptor-chain guards cover record types within one linked image. Cross-
  module imported base types would need descriptors emitted for every module's
  exported record types under one type-identity scheme.
* The heap top remains a 16-bit signed `INTEGER` capped at `0x7F00`; a 32-bit
  or unsigned address representation would lift the ceiling.


## 42. Automatic collection on allocation failure

The allocator no longer depends on a program calling `Gc.Collect` itself.
`ood16/rt/HeapCore.Mod` now owns the allocator state and one allocation
attempt (`Alloc` returns 0 when neither the free list nor the bump region can
satisfy a request). `Gc` imports `HeapCore` directly, and `Heap` is the public
wrapper that adds the retry:

```
p := HeapCore.Alloc(size)
if p = 0:
    collect once (with a nesting guard)
    p := HeapCore.Alloc(size)
    if p = 0: Rt.Fail        (* HEAP! *)
```

That breaks the former `Gc -> Heap` dependency without an import cycle. The
collector still runs between ordinary generated frames, so the caller's live
pointers remain in the conservative stack scan while temporary stack cells are
cleared by `Pop`. `Heap.Alloc(0)` (the Gc initialisation probe) stays on
`HeapCore`, and `Heap.Alloc` refuses a zero-size failure rather than looping.
`Gc.Collections()` reports how many collections ran, manual or automatic.

The module link line now needs `HeapCore.asm` alongside `Gc.asm` and
`Heap.asm`; `Heap`'s import of `Gc` means any program using `NEW` also links
`Gc.asm`. `HeapRun.Mod` (400 allocations of 200 cells while the previous object
is overwritten) now finishes under automatic collection instead of printing
`HEAP!`; `HeapOom.Mod` requests a block larger than the whole heap and still
halts with `uart = HEAP!` after the one retry.

### 42.1 Verified

| Fixture | Result |
|---|---|
| `GcAuto.Mod` | 352 single-node allocations, no explicit `Gc.Collect`: `Collections() = 3`, `marked = 3`, `live = 603`, `free + live + lastAllocation = Top - Base`, `keptOk = TRUE`, `ok = 1` |
| `GcStress.Mod` | explicit-collection accounting fixture unchanged: `markedSum:21`, `live:123`, `free:4100`, `balanced:TRUE`, `ok:1` |
| `HeapRun.Mod` | completes 400 allocations with automatic collections, no `HEAP!` |
| `HeapOom.Mod` | oversized `Heap.Alloc(30000)` collects once, retries, then `uart = HEAP!`, halted |
| `GcTest` / `GcTest2` / `GcSweep` / `GcSweep2` / `GcStale` / `GcCoalesce` / `GcSplit` | unchanged |
| `Pointers` / `HeapProbe` / `DescMap` | pass with the new `Gc.asm Heap.asm HeapCore.asm` link line |


## 43. M2 target library: slice write, rename and workflow checks

The M2 simulator side is now exercised by real programs over both file
backends. The additions span the three library modules and one bridge bug
found while wiring the slice writer.

### 43.1 BdosStub enters BDOS with ES = DS

`fwrite` (BDOS 7) reads its source cells through `ES`, taking `R4` as a
caller-DS offset. In the app-slice layout `DS=0x9000` and `ES=0`, so the raw
call would read the low kernel image instead of the fixture buffer. `BdosStub`
now saves the caller's `ES`, sets `ES = DS` before the far jump for both
`Call` and `Call4`, and restores `ES` after return. The original stack frame
offsets were shifted by the extra saved cell; existing BDOS, SD and IF
fixtures remained unchanged.

### 43.2 Library additions

| Module | Addition | BDOS / behaviour |
|---|---|---|
| `Files` | `Text* = 3`, `Binary* = 4` | type constants for `Create` |
| `Files` | `Find(name, r1)` | BDOS 2 lookup; first slice or `0xFFFF` with `r1 = 2` |
| `Files` | `WriteSlice(slice, src, cells, r1)` | BDOS 7; saves/restores the shared `DS:0x2FB8` count cell around the call, source is a raw 2,048-cell slice image |
| `Sd` | `Rename(old, new, err)` | BDOS 9; normalises its direct `FAT_E*` result to `0` or `-1` with the code in `err` |
| `Strings` | `Append`, `Extract`, `Insert`, `Delete`, `Pos`, `Cap` | address-based NUL-terminated operations matching the existing `Length`/`Copy`/`Compare` convention |

`WriteSlice` preserves the header cells (0..7) in the caller's source buffer;
`FilesWrite.Mod` reads a newly created slice first, edits cells 8.. onward,
writes the whole slice back with count 2048, and confirms `Size` sees the
trimmed text length.

### 43.3 Verified fixtures

| Fixture | Result |
|---|---|
| `StringsOps.Mod` | `strings len=5 pos=3 extract=3 append=5 insert=7 delete=5 miss=-1 cap=1 ok=1` |
| `FilesWrite.Mod` (`--slice`) | `files create=63 wrote=2048 size=5 bad=0 found=1 deleted=0 gone=-1 goneErr=2 ok=1` |
| `SdWorkflow.Mod` (`--sd`) | `m2 init=0 mount=0 wrote=700 close=0 rename=0 old=-1 oldErr=5 new=0 newSize=700 exists=-1 existsErr=10 read=700 bad=0 deleted=0 gone=-1 goneErr=5 ok=1` |

The workflow fixture creates and writes `M2WORK.TXT`, renames it to
`M2DONE.TXT`, verifies the old name is missing with `ErrNotFound`, verifies the
new name keeps 700 bytes byte-for-byte, rejects a rename onto existing
`HELLO.TXT` with `ErrExists = 10`, then deletes the file and confirms the
missing-name path. Existing `Hello`, `OutTest`, `ImportOut`, `BdosTest`,
`FilesTest`, `FilesRoundTrip`, `SdRoundTrip`, `IfRoundTrip`, `StringsTest` and
all heap/collector fixtures still pass with the updated modules and stub.

What remains for full M2 sign-off: the same three programs on hardware over
the serial console, which waits on the standalone image/vector work tracked in
`BIOSGAPS.md`. The simulator criterion is covered by `Hello`/`Control` and the
file round-trip/workflow fixtures above.


## 44. Shipping M2 as a resident-shell .EXE

The D16nano boot image already carries the resident shell and its type-4
`.EXE` loader, so ood16 M2 tests do not need their own boot image or vector
stub. They ship like `FLAPPY.EXE`: a `0xD16E` executable in the internal FAT12
`if:` volume, launched by typing its name at `shell> `.

### 44.1 The .EXE wrapper

`ood16/make-exe.mjs` turns a linked ood16 image (`link-asm.mjs` output) into
that format:

* The active slot accepts chunks at segments `0x5000..0xEFFF`, and the shell
  enters `entrySeg:entryOff` with `R10:R11` carrying the shell far-return pair.
* An entry shim at offset 0 sets `DS=SS=0xD000`, `ES=0`, parks `R10:R11` in
  `DS:0x1FE0`/`0x1FE1` (the free gap between stack top `0x1800` and statics
  `0x2000`), sets `SP=0x1800`, and jumps to `ood16_entry`.
* The linked image's main `HLT` is replaced by a far return that restores
  `R10:R11` from those saved cells and executes `JML R10`, so `M2TEST` returns
  to `shell> ` instead of halting the board.
* Code is emitted as one chunk at `CS=0xC000` offset `0x10`, static data at
  `DS=0xD000` offset `0x2000`. The shell loader checks the header magic,
  version, chunk bounds and checksum, then writes the words into those
  segments and calls the entry.

`ood16/fixtures/M2Test.Mod` is the shipped smoke test (`Out`, `Strings`,
`Files` create/write/read/size/find/delete over the BF config-flash slices).
`M2TEST.EXE` is built from it with one command:

```sh
node ood16/build-exe.mjs ood16/fixtures/M2Test.Mod
# -> ood16/exe/M2TEST.EXE
```

`build-exe.mjs` resolves imports against `ood16/rt`, runs voc in a temporary
directory, links with `link-asm.mjs` and packages with `make-exe.mjs`, capturing
compiler diagnostics on failure.

`scripts/make_if_content.mjs` adds every `ood16/exe/*.EXE` to the generated IF
volume, so `node scripts/make_dicts.mjs` / `scripts/flash_slices.sh` put them
on the board beside `FLAPPY.EXE`, `TED.EXE` and the other resident executables.
At the board shell prompt, `dir IF:*.EXE` lists it and `M2TEST` prints:

```
M2TEST str=1 files=1 size=5 gone=-1 ok=1
```

and returns to `shell> `.

### 44.2 Verified

`tests/ood16-exe.test.js` checks the committed `ood16/exe/M2TEST.EXE` header
and boots the shell in the JS core with an IF volume containing it, runs
`M2TEST`, asserts the output line and checks that the shell prompt returns.
Building the actual binary with voc and running it through the shell harness
also produced the same line and a clean return; the current file (with the
linked trap helper) is 16,444 bytes (6,010 code words at `CS=0xC000`, 2,199
data words at `DS=0xD000:0x2000`).

For hardware, rebuild the IF volume with `node scripts/make_dicts.mjs` (or
`scripts/flash_slices.sh`) and run `M2TEST` at the resident shell. The output
uses BIOS f2 through `Out`; the test writes and deletes its own BF slice
`M2TEST.TXT`.


## 45. M2 EXE set, trap-return path and M3 host tools

### 45.1 More M2 programs shipped as EXEs

`ood16/build-exe.mjs` now resolves a fixture's `IMPORT` list against the
`ood16/rt` modules and `ood16/stubs` declarations, invokes `voc` in a temporary
build directory, runs `link-asm.mjs` and packages the result with
`make-exe.mjs`. Compiler output is captured; a failed compile reports the full
diagnostic text. The shipped `.EXE` set under `ood16/exe/` is:

| File | Fixture | Checks |
|---|---|---|
| `HELLO.EXE` | `Hello.Mod` | `Out.String`/`Out.Ln` over BIOS |
| `CONTROL.EXE` | `Control.Mod` | control flow, silent return |
| `OUTTEST.EXE` | `OutTest.Mod` | `Out.Int` edge values and string literal |
| `IMPOUT.EXE` | `ImportOut.Mod` | imported `Out` module |
| `STRINGS.EXE` | `StringsOps.Mod` | `Pos`, `Extract`, `Append`, `Insert`, `Delete`, `Cap` |
| `FILESWRT.EXE` | `FilesWrite.Mod` | BF create/write/read/size/find/delete |
| `FILERR.EXE` | `FilesErrors.Mod` | BF missing delete/find, bad size, oversized write |
| `M2TEST.EXE` | `M2Test.Mod` | combined Out/Strings/Files smoke test |
| `SDWORK.EXE` | `SdWorkflow.Mod` | SD FAT32 rename/reject/read/delete |
| `SDCOPY.EXE` | `SdCopy.Mod` | `Sd.Copy` (5-byte and 1500-byte files) and error path |
| `TRAPNIL.EXE` | `TrapNil.Mod` | compiled NIL dereference in a shell `.EXE` |
| `TRAPBND.EXE` | `TrapBounds.Mod` | compiled fixed-array bounds failure in a shell `.EXE` |
| `TRAPGRD.EXE` | `TrapGuard.Mod` | compiled failed downcast in a shell `.EXE` |
| `TRAPAST.EXE` | `TrapAssert.Mod` | compiled failed assertion in a shell `.EXE` |

`Sd.Copy(srcName, dstName, err)` copies through the two BDOS open handles in
512-byte chunks, returns bytes copied, and deletes a partial destination on
failure. `build-exe.mjs` also scans the compiled fixture for implicit runtime
calls (`NEW` -> `Heap_Alloc`, downcast -> `Rt_TypeGuard`) and pulls in the Heap
and Rt packages even without an IMPORT. `tests/ood16-exe.test.js` boots the
resident shell with an IF volume carrying the M2 EXEs (and an SD fixture
volume), runs each command, and asserts its output and return to `shell> `. The
compiled `TRAPNIL`/`TRAPBND`/`TRAPGRD`/`TRAPAST` EXEs report `NIL!`/`BOUND!`/
`GUARD!`/`ASSERT!` and return to `shell> `; a handcrafted trap `.EXE` covers
the helper path directly.

### 45.2 Host-side serial transfer and diagnostics

`ood16/xmodem.mjs` is the host XMODEM-CRC sender for the board's `xmodem`
word: 128-byte packets padded with `0x1A`, CRC-16/XMODEM, NAK retry, CAN
abort, EOT. The CLI configures a tty with `stty` at 115200 raw and sends a
file; `sendXmodem()` takes injected transports so `tests/ood16-xmodem.test.js`
verifies packet framing, CRC (`123456789` -> `0x31C3`), retries, padding and
cancel handling without hardware.

Together with `build-exe.mjs`'s captured compiler diagnostics, this is the
host side of M3 ready before the board is available: `.Mod -> .asm -> .EXE`
and `.Mod`/`.asm` transfer over the serial stream.
### 45.3 Reset-gfx and .EXE output

BIOS function 25 `reset-gfx` previously cleared both tilemap banks and homed
the console cells. The shell calls it after an active-slot `.EXE` returns, so
it erased everything the program had printed. Function 25 now restores the
graphics state (raster IRQ, OAM, palettes, scroll/control registers, bank 0)
but preserves the tilemap contents and console cursor/CSI cells. A new BIOS
function 27 `cls` performs the clear-screen path (both tilemap banks plus
console cell reset); the Forth `cls` word and shell `cls` command use it, and
game/slice runners call `cls` after `reset-gfx` when returning to a prompt.
`.EXE` returns call only `reset-gfx`, so output like `HELLO`/`M2TEST` remains on
the screen.



## 46. Hardware smoke runner and serial shell bridge

`ood16/hw-smoke.mjs` drives the resident shell over USB serial so the M2
`.EXE` set can be checked from the host on board day. The shell now polls the
UART RX status/data registers (`0xF0040`/`0xF0042`) whenever the PS/2 keyboard
has no key; the first UART byte sets ECHO_FLAG bit 6, and BIOS `uart_tx_keep`
mirrors console bytes to the UART when that bit is set. Bit 7 remains the
Forth kernel `put_char` mirror, so the two paths do not duplicate bytes.

The runner syncs by sending CR until it sees `shell> `, then sends each test
name, matches its expected marker and waits for the next prompt. It captures
the raw transcript with `--log`, supports `--sd` for `SDWORK`/`SDCOPY`,
`--only`/`--keep-going`, and uses platform-correct `stty` flags (`-f` on
macOS, `-F` on Linux). `ood16/HARDWARE-RUNBOOK.md` carries the flash sequence,
SD fixture requirements, expected markers and troubleshooting. Tests cover the
planner and fake-transport timeouts/failures, a PTY-backed CLI run against a
fake shell, the BIOS bit-6 mirror path, the shell UART input path, and the
`xmodem.mjs` CLI over a PTY.

## 47. Integrating main's FORTH.EXE architecture (2026-12-18)

`origin/main` moved the Forth VM out of the minimal `asm/boot.asm` kernel into
`IF:FORTH.EXE` (active-slot `CS=0x5000`/`DS=0x6000`), added `asm/forth_abi.inc`,
the Bootshell guide and packed Chess UI assets, and carried the same
`reset-gfx`/`cls` split. Merging it into `ood16-investigation` required:

- Taking main's `slices`/`essentials` `slice-run` refusal (Forth no longer owns
  active slots; app/game launching is a shell operation) while keeping the M2
  `ood16/exe/*.EXE` set in `scripts/make_if_content.mjs` and the IF volume.
- Recomputing the BIOS chapter contract after combining main's caller-DS
  `putstr`/`getstr` changes with our ECHO_FLAG bit-6 shell mirror: the dense
  BIOS chapter now ends at `0x0D4E` (3,407 words), with updated jump-table
  offsets and `tests/bios-contract.test.js`/`tests/linker.test.js` pins.
- Keeping the shell UART input fallback and host `hw-smoke.mjs` runner intact;
  the BIOS mirror check preserves `R2` (putstr's string pointer) by using
  `R7`/`R3`, so the non-mirror tile console still prints main's Forth banner.
- Keeping the ood16 regression tests, runbook and docs while taking main's
  Bootshell/filesystem documentation and refreshed slice artifacts.

The merged suite passes the ood16 EXE/hw-smoke/xmodem/shell tests, BIOS
contract and non-mirror tile test, segmented/chess/d16d-image/ui tests,
native LILA tests, linker image pins, and generator/image tests.
