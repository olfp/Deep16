# FORTHASM — a Forth assembler for DeepForth

Status: **implemented as the loadable `asm` slice.** The source is
`screens/flash/asm.fth`; it is packed as the `asm` object by
`scripts/make_slices.mjs`. Load it at the prompt with:

```text
s" asm" need
```

The rest of this document is the design record. Where the shipped slice differs
from the original plan, the shipped implementation is called out below.

The plan is grounded in the current tree: `asm/forth_nano.asm` is the canonical
kernel (`asm/forth.asm` is a symlink to it), `FORTH.md` is the user manual,
`openwiki/software/forth-kernel.md` describes the kernel layout, and
`openwiki/architecture/isa-and-cpu-state.md` / `openwiki/architecture/memory-map-and-memory-model.md`
describe the ISA and memory model. `js/deep16_assembler.js` is the host
assembler whose encoding rules the Forth assembler must match.

---

## 1. Why

DeepForth currently defines words in three ways:

- `: name ... ;` — colon definitions. The code field points at `docol`; the
  body is a threaded list of execution tokens.
- `variable`, `constant`, `value`, `create ... does>` — defining words whose
  runtimes are `dovar`, `doconst`, `dodoes`, or `dovoc`.
- Kernel primitives — hand-written Deep16 assembly in `asm/forth_nano.asm`.
  Their code fields point at machine-code labels, and `see` prints them as
  `code name`.

There is no way to define a new primitive from Forth itself. Adding one today
means editing the kernel assembly, rebuilding the image, and consuming kernel
space. A Forth assembler closes that gap: it lets Forth source assemble Deep16
instructions into the dictionary and expose them as ordinary dictionary words.

Typical uses:

- Small performance-critical words (bit twiddles, MMIO helpers, tight loops).
- Experimenting with CPU/ISA behavior without rebuilding the kernel.
- Hardware-facing words on the board (I/O windows, special registers) that are
  not worth baking into every kernel build.
- A foundation for later meta-tools (`;CODE`, a native-code compiler, or
  disassembly support).

Non-goals for the first version:

- A full optimizing native compiler.
- Replacing colon definitions or the threaded interpreter.
- A full symbolic assembler with file includes/macros on par with
  `js/deep16_assembler.js`.
- Relocatable code objects or flash-stored native modules (that is a
  COMPFORTH-style problem and needs relocation metadata).

---

## 2. Current execution model (facts the plan depends on)

### 2.1 Threading

DeepForth is indirect-threaded (ITC). From `asm/forth_nano.asm`:

- `next` loads `IP` from `ip_ptr`, fetches the xt from `[IP]`, increments `IP`,
  loads the code field `[W]`, and jumps to it with a delay slot.
- `docol` pushes the caller `IP` on the return stack and sets `IP = W + 1`.
- `exit` pops `IP` from the return stack.
- `lit` reads an inline cell from `[IP]` and pushes it.

Relevant code:

```asm
next:
    LDI ip_ptr
    MOV R2, R0
    LD R3, R2, 0          ; R3 = IP
    LD R10, R3, 0         ; W = [IP] = xt
    ADD R3, 1
    ST R3, R2, 0          ; IP++
    LD R4, R10, 0         ; code field = [W]
    MOV PC, R4
    NOP
```

`W` is `R10` by convention. `next` reloads it every dispatch, so primitives may
clobber `R10`. `IP` and `RP` live in memory (`ip_ptr`, `rp_ptr`) because the
shadow-bank BIOS clobbers R9-R12.

### 2.2 Header and code-field layout

A dictionary header is:

```
link | flags+len | name chars... | NUL | code field | body...
```

- `link` points at the previous header in the same wordlist.
- `flags+len` has IMMEDIATE in bit 15 and the name length in the low byte.
- `name` is followed by a NUL cell (FIND compares lengths first).
- The **xt** is the address of the code-field cell: `header + 3 + name_length`.
- The code-field cell holds the address of the routine that executes the word.

Execution by kind:

| Kind | Code field | Body / data |
|---|---:|---|
| Primitive / code word | address of machine code | machine code there |
| Colon word | `docol` | xts, ending at `xt_exit` |
| `variable` | `dovar` | one cell at CFA+1 |
| `constant` | `doconst` | one cell at CFA+1 |
| `2constant` | `doconst2` | two cells at CFA+1/+2 |
| `create` / `does>` | `dodoes` | DOES> pointer at CFA+1, data at CFA+2 |
| `vocabulary` | `dovoc` | wordlist head at CFA+1 |

`>body` returns `xt + 2`, which is correct for `create`d words because they
reserve a DOES> pointer at `xt + 1`. It is **not** the right notion for a code
word; a code word has no DOES> cell.

### 2.3 `see` behavior

`see` dispatches on the code field: `docol` prints a colon listing, `dovar` /
`doconst` / `doconst2` / `dodoes` / `dovoc` print their defining forms, and any
other code field prints:

```
code name
```

This means a user-defined code word will already decompile as a code word, which
is the right first behavior. Disassembly is a later enhancement.

### 2.4 Dictionary and memory constraints

- `dp_var` holds `here`; `dict_limit_var` holds the ceiling. `,` and `allot`
  grow the dictionary upward.
- Dictionary base is `dict_base_var` (`0x3FC3` in current D16SEG measurements).
- PSRAM boards raise the dictionary ceiling to `0xFFF0` when the probe succeeds.
- A `variable` owns exactly one cell; storing beyond it corrupts the next header.

### 2.5 Build/layout constraint: D16SEG only

The flat screen/IDE and D16MINI builds are archived; D16SEG is the only target.

| Build | CS / DS / SS | Dictionary lives in | Machine code in dictionary executable by `MOV PC, ...`? |
|---|---|---|:---:|
| D16nano `D16SEG` | `CS=0x0000`, `DS=0x1000`, `SS=0x2000` | DS segment, offset `0x5800+` | **No** |

In D16SEG, the CPU fetches instructions from `CS:PC`. The dictionary is in DS.
`next` jumps with `MOV PC, R4` inside the current CS, so a code field that
points to dictionary data would jump to the wrong physical location. The shipped
design therefore puts code bodies in CS, exactly like kernel primitives.

The far-call convention (`word_callfar`/`callfar_back`, R10:R11 + `JML`) was
considered as an alternative and rejected: it adds a far return ABI to every
code word. It is still the right tool for loading whole programs (games) into
another segment.

---

## 3. Design goals

1. **Native Deep16 words from Forth.** `CODE ... END-CODE` defines a dictionary
   word whose runtime is machine code.
2. **Correct by construction.** The assembler emits the same instruction words as
   `js/deep16_assembler.js` for the supported forms, or it refuses with a clear
   error.
3. **Honest about D16SEG.** D16SEG is the only target. User-defined code words must execute like kernel primitives (CFA points to CS code), not by placing executable code in the DS dictionary.
4. **Small first surface.** Cover the instructions needed for real code words
   before adding every assembler convenience.
5. **Composable with normal Forth.** Code words are ordinary xts: `' name
   execute`, `postpone`, `see`, `forget`/markers, and the dictionary search
   order should work normally.
6. **No silent corruption.** Bad operands, missing `END-CODE`, unfinished
   control flow, or dictionary overflow must fail loudly.

---

## 4. Proposed user-facing semantics

### 4.1 Core words

| Word | Stack effect | Meaning |
|---|---|---|
| `CODE` | `( "<spaces>name" -- )` | Parse `name`, create a code-word header, enter assembler mode |
| `END-CODE` | `( -- )` | End the code word, verify the assembler state, leave assembler mode |
| `NEXT,` | `( -- )` | Assemble the code-word return to the Forth inner interpreter |

Example (conceptual, operand syntax TBD):

```forth
CODE 2+!  ( n addr -- )
    \ R0 is scratch after LDI; R13 is SP; follow kernel primitive conventions.
    LDI sp0_base,        \ pseudo-example: actual operand words defined below
    ...
    NEXT,
END-CODE
```

The exact operand syntax is defined in §6; the important semantic contract is
that `CODE` creates a normal dictionary word whose xt can be executed like any
primitive.

### 4.2 `;CODE`

Not required for the first milestone, but the design should leave room for it.

`create ... ;code ... END-CODE` is the classic way to give a `CREATE`d word a
custom machine-code runtime. In DeepForth, `create` currently leaves a `dodoes`
word with a DOES> pointer. `;CODE` would:

- patch the created word's code field to a code-word runtime;
- compile/assemble the machine code body;
- make the data-field address available in the established register convention.

This is a phase 2 feature because it interacts with `dodoes`, `>body`, and the
code/data split.

### 4.3 Assembler state

Assembler mode is a small compile state, distinct from normal Forth `state=1`
colon compilation. While in assembler mode:

- normal Forth interpretation is not active;
- assembler words emit instruction cells into `here`;
- dictionary `here` is the code-generation pointer;
- `END-CODE` is the only normal way out.

The implementation should keep an explicit assembler-state cell, not overload
`state` in an ambiguous way. A stray `[` or `]` inside a code definition should
be an error, not a silent mode switch.

---

## 5. Code-word layout

### 5.1 Bodies in CS, headers in DS (primary model)

DeepForth’s normal dispatch is a near jump in the current CS: `next` loads `W`, reads `[W]` (CFA) from DS, then does `MOV PC, R4` (`asm/forth_nano.asm:12603-12605`). Kernel primitives already use this model: headers in DS, CFA pointing to a CS machine-code address.

**User-defined code words should use the same structure:**

```
DS dictionary:  header ... | CFA |          (normal dictionary entry)
                              |
                              +-----------> CS code dictionary: machine code ... | NEXT,
```

- **Header in DS** (link, flags+len, name, NUL, CFA) — managed by the normal DS dictionary (`dp_var`).
- **Machine code body in CS** — allocated in a dedicated **CS code dictionary** with its own allocation pointer (e.g. `code_dp` / `code-here`).
- **CFA contains the CS address** of the first machine-code cell. Dispatch is identical to kernel primitives: no far jumps, no segment switch.

#### CS code dictionary

The shipped slice uses **`0x8000..0xFF00`** as the CS code window. The flat image
ends below `0x7000`, and the boot ROM is at `0xFFFF0`, so the range is free on
the D16SEG board. `code-here` is the allocator; `code-base`/`code-limit` are its
bounds. `code,` writes one cell through `seg-base!`/`es!` and restores `ES` to
`0xF000` after every cell, so a later error cannot leave the console pointing at
segment 0.

`END-CODE` emits `NEXT,` (`LDI next; MOV PC, R0; NOP`) automatically unless the
body already emitted it. `next` is fixed at `0x2000` in the kernel image; this
is a constant (`next-addr`) in the slice and is pinned by
`tests/forth-asm.test.js`.

Because the write goes through `ES=0`, do not assemble while raster/timer IRQs
are enabled: an IRQ between setting `ES` and the store can leave `ES=0xF000`.
The board boots with interrupts off, so assembling before enabling graphics is
the normal case.

#### `here`, markers, and reclaim

- Ordinary Forth `here/allot/,` continue to operate on the **DS** dictionary
  (`dp_var`). Assembler mode emits into the **CS** code window.
- The shipped slice does **not** hook `marker`/`forget`; they rewind the DS
  dictionary only. `code-unused` reports the remaining CS cells and
  `code-reset` frees the whole window (invalidating every code word defined
  before it). This is a deliberate first-version limitation, documented in the
  slice header.
- `unused` remains DS dictionary free space; use `code-unused` for code space.

#### Tradeoffs

Pros:
- Same dispatch and structure as kernel primitives; no far jumps.
- No `R10:R11` far-return ABI restriction; normal `NEXT,`.
- `see` already prints `code name` for such CFAs.

Costs:
- Two allocators (DS headers + CS code bodies) and coordinated reclaim.
- CS region placement/layout must be reserved in the image/segment scatter.
- `marker`/`forget` and space reporting become slightly more complex.

### 5.2 Return sequence

Code-word bodies execute in CS (same as kernel primitives), so the return sequence is the normal next:

| Word | Sequence | Notes |
|---|---|---|
| `NEXT,` | `LDI next; MOV PC, R0; NOP` | Standard ITC primitive epilogue in CS |

`END-CODE` should emit `NEXT,` automatically (recommended). `NEXT,` is also exposed as an explicit assembler word for low-level control.

---

## 6. Assembler surface

The shipped slice defines the assembler words directly in the FORTH wordlist,
with uppercase mnemonics (`LDI,`, `MOV,`, ...) so they read like the host
assembler. `CODE` sets an explicit `asm-state` cell; `END-CODE` clears it. A
separate `ASSEMBLER` vocabulary remains an option if the word set grows enough
to crowd the FORTH list.

### 6.1 Register operands

Provide register constants/words that push operand encodings or are recognized
by instruction words:

```
R0 R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 R12 R13 R14 R15
FP  (alias R12)
SP  (alias R13)
LR  (alias R14)
PC  (alias R15)
```

Implementation detail: operand words can push a register number (0..15), or the
assembler can use a small operand parser. Pushing numbers is easy to compose in
Forth; a dedicated operand type avoids confusing register numbers with ordinary
literals.

### 6.2 Instruction forms

First milestone should cover the instructions needed by real primitives and by
the kernel conventions:

**Implemented in the shipped slice:**

| Group | Forms | Notes |
|---|---|---|
| Immediate/load | `LDI,` `LSI,` | `LDI` accepts only the 15-bit sign-extendable patterns; `LSI` is `-16..15` |
| Move | `MOV,` | `MOV PC,Rx` is a jump with a delay slot |
| ALU reg | `ADD, SUB, CMP, AND, OR, XOR,` | register forms |
| ALU imm | `ADDI, SUBI, CMPI, ORI, XORI, CLRB, TBC, TBS,` | 4-bit immediate / bit index; no `ANDI` |
| Load/store | `LD,` `ST,` | signed 5-bit offset |
| Branch | `JZ, JNZ, JC, JNC, JN, JNN, JO, JNO,` | raw relative offset; delay slot |
| Jump / no-op | `JMP,` `NOP,` | `JMP` is `MOV PC,Rx` |
| Return | `NEXT,` | emitted by `END-CODE` when absent |

**Planned but not in the first slice:** `LWI,`, `LNK,`, `MUL/MUL32/DIV/DIV32,`,
shifts/rotates, `LDS/STS`, `JML,`, structured assembler control flow, and local
labels. Add them incrementally with host-assembler differential tests.
| Stack/PSW/seg | `PUSH, POP, SPSW, LPSW, MVS, SMV,` as supported | include only forms with clear semantics |
| System | `SWI, RETI, HLT, NOP,` | `HLT`/`NOP` useful; `RETI` rare in user code |

The instruction set should be implemented incrementally. Every emitted word must
be checked by tests against `js/deep16_assembler.js` or against golden opcode
values.

### 6.3 Operand syntax

Two plausible syntaxes:

#### Syntax S1 — postfix operand words (traditional Forth assembler style)

```forth
CODE DUP,
    SP R1 MOV,        \ or dedicated forms; exact style TBD
    ...
    NEXT,
END-CODE
```

Traditional Forth assemblers vary widely here. Deep16's 4-field instructions can
be made postfix, but readability can suffer.

#### Syntax S2 — instruction words consume stack operands in fixed order

Example convention:

```forth
R1 R0 MOV,        \ MOV Rd, Rs
5  R1 LSI,        \ LSI Rd, imm5
R2 R1 0 LD,       \ LD Rd, Rb, off  (order must be documented)
label JZ,         \ branch to resolved label
```

This is easier to implement as ordinary Forth words: they take operands from the
data stack and `,` the encoded cell. It is also easy to test.

#### Syntax S3 — line parser / mini assembler inside `CODE`

`CODE` reads tokens until `END-CODE` and parses a small assembly syntax. This
is close to host assembler syntax, but it duplicates parsing work and is less
"Forthy".

**Recommendation:** start with Syntax S2 (stack operands + assembling words).
It is simple, testable, composable, and fits DeepForth's existing model. A thin
S1-style sugar layer can be added later if desired.

The plan must freeze operand order before implementation. Suggested order:
destination-like operands in the same left-to-right order users read in
`js/deep16_assembler.js` docs, except adapted consistently to postfix. For each
instruction, document one canonical form and test it.

### 6.4 Delay slots

Deep16 has a one-instruction delay slot on every taken conditional jump, `JMP`
(`MOV PC, Rx`), and `JML`. The assembler must not hide this. The plan should:

- document delay slots prominently in `FORTHASM.md` and in the eventual manual;
- provide `NOP,` conveniently;
- optionally provide structured helpers like `IF, ... THEN,` in the assembler
  vocabulary that emit the correct delay-slot NOP/slot policy, but the raw
  instructions must remain available.

First milestone: raw instructions + explicit `NOP,`. Structured assembler
control flow is phase 2 because getting branch fixups and delay slots right is a
common source of bugs.

### 6.5 Labels and forward references

Code words need local control flow. Options:

1. **No labels in v1.** Use raw relative branch offsets. Simple but unfriendly.
2. **Structured control flow only.** `AHEAD, IF, THEN, BEGIN, AGAIN, UNTIL,`
   in the assembler vocabulary. No arbitrary labels; fixups are resolved by
   stack addresses.
3. **Local labels.** `L: name` / `name` resolution, with forward-reference fixup
   list. More general, more code.

**Recommendation:** phase 1 provides structured assembler flow control (`BEGIN,`
`AGAIN,` `UNTIL,` `AHEAD,` `IF,` `THEN,`). Phase 2 may add named local labels.
Raw branch words should still accept an offset/cell for expert use.

All control-flow words must account for Deep16's `PC+1`-relative branch
encoding and delay-slot behavior.

### 6.6 Errors

The assembler should report clear errors for:

- unknown instruction/operand form;
- register out of range;
- immediate out of range (especially `LDI`/`LWI` sign-extension rule, `LSI`,
  `LD`/`ST` offset, ALU 4-bit imm/bit index);
- odd register for `MUL32`/`DIV32`/`JML`;
- `END-CODE` while unresolved forward refs remain;
- `END-CODE` outside `CODE`;
- `CODE` while already defining/assembling;
- dictionary overflow;
- delay-slot misuse warnings where detectable (optional).

Errors inside a definition should abort the definition cleanly (same discipline
as colon-definition errors: no half-visible broken word).

---

## 7. Register and ABI conventions

A code word runs as a normal primitive: `next` has loaded W in R10 and jumped
through the code field. The code word must return by the selected NEXT
epilogue.

### 7.1 Registers visible to user code

The kernel uses conventions, but they are not all hardware-enforced except the
Deep16 ISA rules. Document the safe contract:

| Register | Kernel meaning | Rule for code words |
|---|---|---|
| R0 | scratch / `LDI` destination | free to clobber |
| R1-R4 | scratch | free to clobber |
| R5 | `>IN` in tokenizer conventions | preserve unless intentionally changing input state |
| R6 | `TIB` | preserve unless intentionally changing input source |
| R7-R9 | scratch / kernel temporaries; R8 often SCR cursor in BIOS/output paths | free as temporaries, but be careful calling BIOS/output helpers |
| R10 | W (xt) on entry; reloaded by NEXT | free to clobber; NEXT reloads it |
| R11 | scratch | free |
| R12 | FP by convention | preserve unless you own the convention |
| R13 | SP / data stack pointer | preserve except deliberate stack effects |
| R14 | LR | free as scratch; do not assume return address unless set by LINK |
| R15 | PC | control flow only |

The data stack is the normal DeepForth data stack in `SP` (R13). The return
stack is at `rp_ptr`. Code words that call BIOS `SWI` must follow BIOS calling
rules and the shadow-bank behavior.

### 7.2 Stack discipline

Code words must check for underflow when consuming stack operands, like kernel
primitives do, unless intentionally written as unsafe fast words. The assembler
should make the common pattern easy to emit (or provide a helper macro).

### 7.3 Segment discipline

- `ES` is normally `0xF000` (MMIO) in Forth/BIOS context.
- In D16SEG, `DS=0x1000` and `SS=0x2000` are kernel segments; code words must preserve the segment/register conventions they rely on unless deliberately changing them.
- Code words execute in CS like kernel primitives, so no far return/segment-restore epilogue is required; `END-CODE` emits normal `NEXT,`.

---

## 8. Implementation strategy

### Phase 0 — design freeze

Deliverables:

- This plan (`FORTHASM.md`).
- Decide operand syntax (S2 recommended).
- Decide v1 instruction subset.
- Define the CS code-dictionary region/bounds for D16SEG (and its init/boot behavior).

### Phase 1 — kernel support: none needed

The shipped slice needs no new kernel primitives. It uses the existing
`seg-base!`/`es!` pair to write the CS window, and the existing `create`
word for the header. `CODE` patches the header's CFA to the CS code address;
it does not use `dodoes` and reserves no DOES> cell.

### Phase 2 — Forth assembler module

The shipped module is **`screens/flash/asm.fth`**, packed as the `asm` slice
and loaded with `s" asm" need`. It defines the words directly in the FORTH
wordlist; a separate `ASSEMBLER` vocabulary is still an option if the set grows.

### Phase 3 — core instruction set: implemented

- `NOP,` `LDI,` `LSI,` `MOV,`
- `ADD,` `SUB,` `CMP,` `AND,` `OR,` `XOR,`
- `ADDI,` `SUBI,` `CMPI,` `ORI,` `XORI,` `CLRB,` `TBC,` `TBS,`
- `LD,` `ST,`
- `JZ,` `JNZ,` `JC,` `JNC,` `JN,` `JNN,` `JO,` `JNO,` `JMP,`
- `NEXT,` / `END-CODE`

This is enough to write useful code words; `SEVEN` and `TWICE` in
`tests/forth-asm.test.js` are the smoke tests.

### Phase 4 — extended instructions and control flow (not yet)

- `LWI,` `LNK,`;
- shifts/rotates;
- multiply/divide (`MUL,` `MUL32,` `DIV,` `DIV32,`);
- `LDS/STS`, `MVS/SMV`, `JML`, `SWI`;
- structured assembler control flow and local labels;
- better errors (forward-reference fixups).

### Phase 5 — tooling and ergonomics (not yet)

- `;CODE`.
- disassembler/`see` detail beyond `code name`.
- optional host-side differential test generation for every instruction form.

---

## 9. Encoding strategy

Do **not** duplicate encoding logic ad hoc in many places. Define one small
encoder layer.

### 9.1 Kernel primitive vs Forth encoder

Two implementation options:

- **Kernel encoder words**: `enc-ldi, enc-mov, ...` in assembly. Fast and
  compact in Forth source, but grows the kernel.
- **Forth encoder**: bit-twiddling with `lshift`, `or`, `and`, `,`. No kernel
  growth; slower to assemble but assembly happens rarely.

The shipped slice uses Forth-level encoders (`alu-reg,`, `alu-imm,`, `mem,`,
`code,`) with shared range checks (`check-4`, `check-5`, `check-9`,
`check-ldi`). No encoder was promoted to the kernel; assembly is rare enough
that the Forth overhead is irrelevant.

### 9.2 Must-match rules from `js/deep16_assembler.js`

The Forth assembler must enforce the same constraints:

- `LDI` accepts only 15-bit sign-extensible patterns; values `0x4000-0x7FFF`
  and the corresponding impossible patterns are errors unless encoded via the
  `LWI` recipe.
- `LWI` is a convenience, not an ISA opcode: it emits `LDI` field that
  sign-extends to the requested pattern and rejects the middle unreachable
  third.
- ALU immediate is 4 bits. `OR/XOR/TBC/TBS/CLRB` take a **bit index**, not a
  mask.
- `AND` has no immediate form; `CLRB` does.
- `MUL32`/`DIV32` require even destination registers.
- `LD`/`ST` offset is signed 5-bit `-16..15`.
- Branch offset is `target - (address + 1)`, range `-256..255`.
- `LSI` is signed 5-bit `-16..15`.
- `SET`/`CLR` are `0..15`.
- `JML` uses an even register pair.
- Every taken jump/JML has a delay slot.

### 9.3 Delay-slot policy

Raw instruction words emit exactly the instruction asked for. The assembler does
not silently insert NOPs after jumps. Structured control-flow words may insert a
NOP in the delay slot by default, but this must be documented.

Recommended default: structured words fill delay slots with `NOP,`; experts can
use a lower-level form to fill the slot deliberately.

---

## 10. Dictionary/header behavior

### 10.1 `CODE`

`CODE name` should:

1. Parse the next token as the word name.
2. Ensure not already compiling/assembling.
3. Create a header like `define_name` does: link, flags+len, name, NUL.
4. Allocate the code-word body in the CS code dictionary and write the code field: `CFA = CS address of the first machine-code cell`.
5. Record the word as the newest/current definition (so `see`/latest behave sanely; `recurse` in a code word is unusual and should be rejected clearly or defined explicitly).
6. Enter assembler mode and switch search order to include `ASSEMBLER`.

It should **not** set `dodoes` and should **not** reserve a DOES> pointer.

### 10.2 `END-CODE`

`END-CODE` should:

1. Verify assembler mode is active.
2. Verify there are no unresolved control-flow fixups.
3. Emit `NEXT,` unless already emitted by an explicit low-level end.
4. Clear assembler mode and restore the previous search order.
5. Leave the word visible as a normal dictionary entry (header already linked; follow existing dictionary conventions).

### 10.3 `see`

Phase 1: `see` already prints `code name` for non-colon/non-defining CFAs. That
is sufficient.

Phase 2: add a simple disassembler for code words. A full disassembler is non-trivial because code/data boundaries are ambiguous after the final `NEXT,`; the simplest safe rule is to disassemble until `NEXT,` or until a configured cell count is reached.

### 10.4 `>body`

No change. `>body` remains `xt+2` for `create`d words. Document that code words do not have a `create`-style body.

### 10.5 `marker` / `forget`

Code-word headers live in the DS dictionary, but their bodies live in the CS code dictionary. `marker`/`forget` must restore **both** `dp_var` and the CS `code-dp` (and related allocator state) so reclaiming a code word does not leak CS space.

---

## 11. Testing plan

### 11.1 Unit tests for encoding

Add tests that define small code words and compare their memory cells to
expected opcodes. Cross-check against `js/deep16_assembler.js` by assembling the
same instruction in JS and comparing the word value.

Coverage targets:

- every v1 instruction form;
- `LDI` sign-extension edge cases;
- `LWI` reachable/unreachable patterns;
- bit-index ALU immediates;
- `LD`/`ST` offsets `-16..15`;
- branch offsets and delay-slot placement;
- `MUL32`/`DIV32` odd-register rejection.

### 11.2 Behavioral tests

In `tests/forth.test.js` or a new `tests/forth-asm.test.js`:

- define a code word, execute it, check stack/result;
- `see` reports `code name`;
- `' name execute` works;
- `CODE ... END-CODE` in compile mode / interpret mode as specified;
- underflow/error paths;
- dictionary overflow/error recovery leaves no broken visible word.

Example candidates:

```forth
CODE TWO   2 LDI,  SP -1 LSI,  R0 SP 0 ST,  NEXT, END-CODE
TWO .   \ 2

CODE CELL+  SP 0 LD,  R1 1 ADDI,  R1 SP 0 ST,  NEXT, END-CODE
5 CELL+ .  \ 6 (if word-addressed cell size is 1)
```

(Exact operand syntax depends on the chosen syntax; tests must use the real one.)

### 11.3 D16SEG CS-code tests

- a user-defined code word executes correctly in D16SEG with normal near dispatch (`MOV PC, R4` -> CS address);
- `NEXT,` returns correctly through the normal `next` path;
- the CS code allocator reports overflow cleanly and does not corrupt kernel/DS dictionary state;
- `marker`/`forget` reclaims both DS header space and CS code space.

### 11.4 Regression tests

- existing `see` output for primitives and colon words unchanged;
- `create does>` unaffected;
- `marker/forget` still reclaims code words;
- `words` lists them.

---

## 12. Risks and mitigations

| Risk | Why it matters | Mitigation |
|---|---|---|
| D16SEG code not executable from DS | Code field near jump lands in wrong CS | Place code-word bodies in a CS code dictionary; CFA points to CS address like kernel primitives |
| CS/DS allocator mismatch | `marker`/`forget` or errors leak CS code space or corrupt DS | Track both `dp_var` and `code-dp`; roll back both on definition error; test reclaim |
| LDI/LWI sign-extension confusion | Wrong immediates silently load wrong values on raw hardware if mis-encoded | Reuse JS assembler rules; golden opcode tests |
| Delay-slot bugs | Branch/jump appears correct but executes wrong next instruction | Document prominently; structured control flow emits NOP by default; tests include taken branches |
| Register clobbering (R5/R6/R13/ip/rp) | Breaks interpreter, input, stacks | Document ABI; add tests that run code words between normal Forth words |
| Broken half-defined word on error | Dictionary corruption | Roll back `dp_var`, current wordlist head, and asm state on error |
| Assembler vocabulary leaks into normal search order | Strange name collisions | `CODE` enters ASSEMBLER; `END-CODE` restores previous order; test isolation |
| Dictionary space in D16SEG | Assembler in Forth costs dictionary cells | Shipped as a loadable slice; not in the boot path |
| `see` cannot disassemble | Less debuggable than kernel primitives | Accept `code name` in v1; plan disassembler as phase 5 |

---

## 13. Documentation

- `FORTH.md`: "Code words (asm slice)" documents the syntax, operand order,
  delay slots, and the CS window.
- `openwiki/software/forth-kernel.md`: the kernel is unchanged; this is a
  loadable slice, so no new kernel word kind or `docode` exists.
- `openwiki/ides/assembler-and-optimizer.md`: the host assembler remains the
  reference for encodings; the slice is its in-Forth subset.
- `README.md` or examples: no separate example is needed; the `FORTH.md` section
  and `tests/forth-asm.test.js` are the live examples.

---

## 14. Shipped first milestone

The v1 that shipped:

1. `CODE`, `END-CODE`, `NEXT,`.
2. DS headers + CS allocator (`code-here`, `code-base=0x8000`,
   `code-limit=0xFF00`, bounds check).
3. Register words `R0`-`R15`, `FP`, `SP`, `LR`, `PC`.
4. Instructions: `NOP,` `LDI,` `LSI,` `MOV,` `ADD,` `SUB,` `CMP,` `AND,`
   `OR,` `XOR,` `ADDI,` `SUBI,` `CMPI,` `ORI,` `XORI,` `CLRB,` `TBC,` `TBS,`
   `LD,` `ST,` `JZ,` `JNZ,` `JC,` `JNC,` `JN,` `JNN,` `JO,` `JNO,` `JMP,`.
5. Raw operands and explicit delay slots; no forward labels yet.
6. Tests: `tests/forth-asm.test.js` boots the real source image, loads the
   slice, defines `SEVEN` and `TWICE`, checks the emitted CS cells against the
   host assembler, and pins `see` and error recovery.

This is enough to define useful primitives such as `2+!`, small MMIO peeks, or
fast bit operations without changing the kernel image.

---

## 15. Open questions

1. **Operand syntax:** S2 (stack operands) is shipped. A mini text parser
   remains possible but is not planned.
2. **CS code region:** `0x8000..0xFF00` is shipped and pinned by tests. A future
   kernel layout change that crosses `0x7000` or moves `next` must update
   `code-base`/`next-addr`.
3. **Where the assembler lives:** shipped as the loadable `asm` slice. No kernel
   support was needed.
4. **Control-flow surface:** raw branch offsets are shipped; structured flow
   words and local labels are not.
5. **`END-CODE` implicit NEXT:** shipped as automatic unless the body already
   emitted `NEXT,`.
6. **Disassembly in `see`:** shipped as `code name`; a detailed disassembler is
   deferred.
7. **`;CODE`:** still phase 2.
8. **Reclaim:** shipped as `code-reset`/`code-unused`, not integrated with
   `marker`/`forget`. This is the main remaining ergonomics gap.

---

## 16. Summary

A DeepForth Forth assembler is feasible because the kernel already has the key
pieces: ITC dispatch through a code field, a dictionary with `here/allot/,`, a
visible header format, and `see` recognition of `code` words. With D16SEG as
the only target, the clean model is the same as kernel primitives: **headers in
the DS dictionary, machine-code bodies in a CS code dictionary, CFA pointing to
the CS address**.

The shipped implementation is the loadable `asm` slice
(`screens/flash/asm.fth`): no kernel change, normal `NEXT,` dispatch, a small
explicit instruction set, and a CS window pinned by tests. This gives DeepForth
native extensibility without changing the colon-definition model.