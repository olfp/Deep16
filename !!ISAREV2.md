# ISAREV2 — ISA revision 2

Status: **plan, nothing implemented.** Three changes, reviewed together because
they all touch the three cores and the same FPGA budget, but they are landed
and verified **separately**, in the order below.

| # | change | kind | breaking | area | order |
|---|---|---|---|---|---|
| **A** | R15 as an operand and as a write target (D16nano) | ISA conformance: the JS and five-stage cores are already right, core3 is not | no — it fixes a wrong implementation | measured **area-negative** | 1 |
| **B** | `LDI` zero-extends its 15-bit field | semantic change to the ISA | **yes** — 202 source sites change meaning silently | none | 3 |
| **C** | auto-increment / pre-decrement `LD`/`ST` in two offset codes | additive ISA feature | no (two unused offsets consumed) | ~1 adder + 2 muxes; **gated on P&R** | 2 |

Two rules for the whole revision:

1. **One source line is one word.** No change here may make the assembler emit
   two words for one line. A two-word line inside a delay slot would place its
   second word at the branch target, and the transfer would skip it.
2. **No silent semantic change.** Where a change alters what an existing
   encoding or mnemonic means (only B does), the migration must fail loudly or
   be audited with a checker; "the tests still pass" is not evidence.

---

# Change A — R15 as an operand and as a write target

This is an ISA revision as much as a core fix: the specification has to say
what R15 does, and the board's core has to implement it.

## A.1 The contract (already implemented by the JS core and `deep16_core.sv`)

```
MOV PC, Rx / JMP Rx     delayed, absolute target Rx
LD R15, Rb, off         non-delayed, target from memory
ALU / SOP / LSI -> R15  non-delayed, target is the result
                        ADD R15, Rs  =>  PC <- PC + 1 + Rs
read of R15             PC + 1 in normal context
                        the normal-bank PC in handler context (PSW.S = 1)
```

`ADD R15, Rs` is the ISA's only non-delayed register-relative jump. It sets
NZVC like any `ADD`.

Measured on the JS core (this plan's own probe, `cs=0`, instruction at 0x0101,
`R4=6`): PC `0x0101 -> 0x0108`; `ADD R3, R15` at 0x0100 stores `0x0101`;
`LSI R15, 5` at 0x0100 jumps to 5.

## A.2 What is wrong today

`rtl/deep16_core3.sv` (D16nano — the core on the board) reads R15 as **0**:
the operand read takes the raw register-file output and index 15 is unused.
So `ADD R15, Rs` jumps to `Rs` (not `PC+1+Rs`) and `ADD Rd, R15` stores 0.

`rtl/deep16_core.sv` is correct: `fwd_ex()` maps a read of index 15 to
`pc_reg_val`, and both write ports patch the PC.

## A.3 The fix

Already specified line by line in **`!!ADDFIXRTL.md` §3**, including why it is
area-negative on the D16nano (one 16:1 read-mux input replaces the unused
`regs[15]` flop; measured 6,870 -> 6,352 cells, DFFR 341 -> 325, isolated
core3, Yosys). Do not re-derive it; execute it.

Checklist (from that document):

1. Three RTL edits: `deep16_regfile.sv` (`pc_val` input), `deep16_core3.sv`
   (`r15_val = psw.S ? ctx.pc : pc_own1`), `deep16_core.sv` (`pc_val = 0`,
   keep `fwd_ex`).
2. `npm run lint:mini` / `lint:board`, new `core3_r15_tb`, `sim:ill:core3`,
   `sim:irq`, tile/core3 tests.
3. `npm run synth:tile`; expect **no growth** (measured negative). Record CLS,
   logic, registers, timing in `FLASHSTATUS.md`.
4. Flash and verify an `ADD R15, Rs` loop on hardware.

## A.4 Specification and documentation corrections

- `doc/Deep16-Prog-Man.md:94` says "R15 — Program Counter (PC) — read-only".
  That is false. Replace it with the three write paths above and the read rule.
- `doc/Deep16-RTL.md` (register-file note, R15/redirect section) must mention
  `pc_val` and the C > A > B write priority it already documents at line 115.
- `tests/forth.test.js:2029` ("MOV PC, Rx is the jump form, and ADD PC, Rx is
  not one") pins the wrong claim. The ALU write **does** move the PC; the
  difference is `PC+1+Rs` versus `Rs`, and `ADD` takes no delay slot. Rewrite
  it to pin the real contract and run it on the RTL core too.
- `!!ADDFIXRTL.md` cites `js/ood16_emitter.js:69`, `tests/ood16-emit.test.js:139`
  and `OOD16PLAN.md` §2.8. **Those three files are not in this tree** (checked):
  either they were removed, or the citations are stale. Drop or re-point them
  when the fix is applied.

## A.5 New tests

- `rtl/sim/core3_r15_tb.sv` + `.cpp`, `scripts/build_core3_r15_sim.sh`,
  `npm run sim:r15:core3`, three cases: destination jump, source read (`pc+1`),
  handler-mode source read (normal-bank PC).
- A JS↔WASM↔RTL parity case in `tests/rtl.test.js` for the same three
  behaviours (WASM already agrees; this pins it).

**A is first** because it is a wrong-code bug on the board and because its
area saving is what pays for C.

---

# Change B — `LDI` zero-extension

## B.1 The rule

```
now:   LDI x   ->  R0 <- sign_extend(imm15)     one instruction: 0x0000-0x3FFF, 0xC000-0xFFFF
new:   LDI x   ->  R0 <- imm15                  one instruction: 0x0000-0x7FFF
```

The 15-bit field, the `0` prefix, `R0`-only destination and the flag behaviour
stay exactly as they are. Only the extension changes.

Reachability does **not** change: `LDI x ; MOV R0, R0, 1` (even) or
`; MOV R0, R0, 1+1` (odd) reaches every 16-bit value under either rule —
already proven for all 65,536 values in `tests/mov-imm2.test.js`. So nothing
becomes unreachable and nothing costs more than two instructions; the change
only decides **which half of the space is one instruction**.

Under zero-extension the two-instruction case becomes uniform and total:
`x = V >> 1` is always a legal field, so there is no "middle third" and no
`V>>1 ^ 0x8000` choice; `b15()` collapses to `V & 0x7FFF`.

## B.2 Why zero-extension wins here

**The kernel has outgrown the 0x0000-0x3FFF window.** In the tile build the
image below 0x4000 is full to **0x3FE7** — 24 cells of headroom — with
`dict_free` at 0x3FC9, and the kernel already works around the sign bit at 40
sites:

| workaround | sites | example |
|---|---:|---|
| `LDI label - 0x4000` + `OR R0, 14` | 26 | `LDI fd_pg_part2 - 0x4000 ; OR R0, 14` (BIOS jump targets) |
| `LDI x` + `SL R0, 1` (7 of the 13 are a `/2`-halved label) | 13 | `LDI sread_ret / 2 ; SL R0, 1`, `LDI PSRAM_PROBE_HI ; SL R0, 1` |
| `LDI 1` + `SL R0, 14` | 1 | the bit-14 mask 0x4000 |

The `/2` sites are the worst: a halved address hides the label from the
assembler and silently lands one word off the moment the label becomes odd.
Zero-extension makes all 40 one plain `LDI`.

Supporting facts:

- `rp0_base` carries a comment that it "has to stay below 0x4000" because
  `r > / r@ / 2>r / 2r> / 2r@ / catch / throw` reach it with `LDI`; the data
  stack top had to be moved into a cell and loaded with `LD` for the same
  reason. Both constraints disappear.
- The machine already keeps its payload above 0x4000: the BIOS copy at 0x4A00,
  the dictionary at 0x5800 or in PSRAM from 0x6000 (depending on the map), and
  the data stack top workaround at 0x5FF0. That is exactly the half
  sign-extension cannot name.
- The instruction-count effect is a wash: **40 saved, 21 lost, net +19** in a
  ~15,000-word kernel (~0.1%). The 29 high-half `LDI`s split into 8 that `LSI
  R0, n` already covers in one word (`-1` x7, `-14`) and 21 real `+1`s
  (`0xFFFF` masks x10, `-22` x4, `0xC000` x2, `0xC010`, `0xFB00`,
  `0xF100/0xF200/0xF600`). Do not sell this change as a speedup.

The cost is the migration risk in B.5.

## B.3 Cores (four one-line edits + rebuilds)

| file | change |
|---|---|
| `js/deep16_simulator.js:795-804` | delete the `immediate \|= 0x8000` branch |
| `wasm/deep16-wasm/src/lib.rs:401-405` | `let imm = instr & 0x7FFF;` |
| `rtl/deep16_core.sv:850` | `imm_val = {1'b0, id_ex.instr[14:0]};` |
| `rtl/deep16_core3.sv:513` | `imm_val = {1'b0, ex.instr[14:0]};` |

Then `npm run build:wasm` (rustup + wasm-pack) and `npm run build:rtl:wasm`
(verilator + emscripten). The compiled cores are committed, so both rebuilds
are part of the change.

Note: `LDI` currently **sets** N/Z and clears V/C (`tests/flags.test.js:31`),
although `doc/Deep16-Arch.md` §2 lists it among the loads that leave the flags
alone. That document sentence is wrong; fix it in the same pass, because the
`LDI x ; MOV` pair leaves the flags of the *intermediate* value, and the two
extension rules give different intermediates.

## B.4 Assembler, disassembler, optimizer, runtime assembler

- `js/deep16_assembler.js`
  - `encodeLDI` (1403-1430) and `encodeLDIFromLine` (1501-1523): accept raw
    0..0x7FFF only. **Reject the `-16384..-1` spelling** so `LDI -1` fails
    loudly instead of silently meaning 0x7FFF. Optional ergonomics: map an
    operand in `-16..-1` to `LSI R0, n` (one word, same N/Z result) — decide in
    B.7.
  - `LWI` / `b15` / `recipeForLWIPattern` (1432-1497): single-range rule.
    `LWI X` for `0 <= X <= 0x7FFF` emits `X`; anything else is refused with the
    `LDI V>>1 ; MOV R0, R0, 1` / `1+1` recipe. The `OR R0, 14` / `CLRB R0, 14`
    text disappears.
- Disassembler: no mechanical change — it prints the 15-bit field, which still
  round-trips. Update its comments (`tests/disassembler.test.js:52`).
- `js/deep16_optimizer.js:829-837` `ldiLoaded()`: drop the sign extension; B1-B5
  read it. `tests/optimizer.test.js:73,259` (B4 and the "0x4000 loads 0xC000"
  comment) change with it.
- `screens/flash/asm.fth:88-101`: `check-ldi` becomes `dup 0x8000 u<`. This
  *widens* what `CODE ... LDI,` can load from {0-0x3FFF, 0xC000-0xFFFF} to
  0-0x7FFF. The CS window (0x8000-0xFF00) stays out of reach under both rules.

## B.5 Source migration

Repo-wide census (assemblable `.asm`; a floor, six files need a linker):

| file | LDIs | field >= 0x4000 | shift-neutral | meaning changes |
|---|---:|---:|---:|---:|
| `asm/forth_nano.asm` | 2,983 | 29 | 3 | **26** |
| `asm/ted.asm` | 874 | 49 | 0 | 49 |
| `asm/editor.asm` | 452 | 26 | 0 | 26 |
| `asm/bdos_block.asm` | 2,113 | 29 | 26 | 3 |
| `asm/softfloat.asm` | 61 | 25 | 0 | 25 |
| `asm/showcase/frogger_demo.asm` | 490 | 26 | 2 | 24 |
| `archive/forth.asm` | 2,004 | 11 | 1 | 10 |
| other assemblable `.asm` | 405 | 40 | 1 | 39 |
| **total** | **9,382** | **235** | **33** | **202** |

"Shift-neutral" = `LDI 0x4000/0x7980 ; SL R0, 1`, where the sign bit shifts out
and the result is identical either way.

**Migration procedure:**

1. Write the checker (used for the table above): assemble every `.asm` twice,
   once with each extension rule, and list every `LDI` whose loaded value
   changes. Keep it as `scripts/ldi-audit.mjs`; it is the acceptance tool.
2. Flip the cores and assembler.
3. Fix, per file: the 26 kernel sites (the raw `0x4010`/`0x7B00`/`0x7FFF`/
   `0x4000` patterns and the negatives `-1` x7, `-22` x4, `-14`, plus
   `-0x0F00`/`-0x0E00`/`-0x0A00`), then the apps (ted, editor, softfloat,
   frogger, bdos).
4. Remove the 40 workarounds — plain `LDI label` now, no `/2`, no `- 0x4000`.
5. Re-run the checker until it reports nothing.

**Layout phase (optional, after the migration):** the point of the change is
the headroom, so spend it — let kernel data/code cross 0x4000 up to the BIOS at
0x4A00, delete the `rp0_base` "stay below 0x4000" comment and the `sp_top`
workaround, and reconsider `DICT_LIMIT` for the builds without PSRAM.
`LDI` still cannot name 0x8000+, so keep code and data below there.

## B.6 Tests and docs

- `tests/assembler.test.js`: LWI/`b15` cases, the "both spellings" test (295-355),
  the range checks.
- `tests/mov-imm2.test.js` (`encodeConstant` simplifies to `V >> 1`),
  `tests/flags.test.js` (`LDI -1`), `tests/cores.test.js:125`,
  `tests/optimizer.test.js`.
- The 65,536-word decode sweep and `fuzz.test.js` are automatic.
- Docs: `doc/Deep16-Arch.md` §3.4 + Table 2 + the LWI section,
  `doc/Deep16-Prog-Man.md`, `doc/D16nano-system.md:300`, `book/kap02.md:63`,
  `book/kap03.md:337`, `book/kap06.md:278`, `book/anhang.md:23`,
  `STYLE.md:194`, `ISAEVAL.md:13`, `FORTHASM.md:343,447,582,713`,
  `LUAHEAP.md:401`, `archive/ILLTRAP.md:128`, and the kernel's German
  `Nicht LDI 0x7000` comments.

## B.7 Open decisions

- `LDI -1` (and `-16..-1` generally): reject, or translate to `LSI R0, n`?
  Recommendation: translate (same length, same flags), and reject the rest with
  a recipe.
- Do not add automatic two-word expansion. It breaks the delay-slot rule in
  §0 and the "one line = one word" contract (`FPUEMUPLAN.md:230`).

---

# Change C — auto-increment / pre-decrement addressing

Independent of B (B is the `0` prefix, C is the `10` prefix) and **additive**:
no existing source changes meaning, because C consumes two displacement values
no source uses.

## C.1 Encoding

`LD/ST` is `[10][d1][Rd4][Rb4][off5]`. Two displacement codes become modes:

| off5 | `d=0` (LD) | `d=1` (ST) |
|---|---|---|
| `10000` (-16) | `LD Rd, Rb+` | `ST Rs, Rb+` |
| `10001` (-15) | `LD Rd, -Rb` | `ST Rs, -Rb` |

Census of the displacement values in use (all `.asm`, without the
`asm/forth.asm` symlink duplicate): 0 x2,112, +1 x82, +2 x30, +3 x15, +4 x1,
+5 x2, +6 x1, -1 x6, -2 x4 (2,253 sites). **-16 and -15 are unused**, and so are
-14..-3 and +7..+15 (23 free codes per direction).

**Why two escape codes and not a 2-bit mode field:** a 2-bit mode would shrink
the displacement to -4..+3 and break the four live `+4/+5/+6` sites, and it buys
two modes this codebase does not need. The escape codes cost exactly two
displacement values, both unused, and no range.

## C.2 Semantics

| syntax | effect |
|---|---|
| `LD Rd, Rb+` | `Rd <- Mem[seg:Rb]`; `Rb <- Rb + 1` |
| `ST Rs, Rb+` | `Mem[seg:Rb] <- Rs`; `Rb <- Rb + 1` |
| `LD Rd, -Rb` | `Rb <- Rb - 1`; `Rd <- Mem[seg:Rb]` |
| `ST Rs, -Rb` | `Rb <- Rb - 1`; `Mem[seg:Rb] <- Rs` |

Rules:

- **Flags untouched.** These are loads/stores; they must not write NZVC.
- **`Rb = 15`:** the mode does not apply; `off5` is the literal -16/-15. A load
  must never turn into a jump through the PC, and the assembler then cannot
  spell `LD Rd, R15+`. (With change A, a *base* read of R15 is `PC+1`, so
  `LD Rd, R15, 0` is a PC-relative load — that stays available.)
- **`Rd = 15`:** allowed, as today: a load into the PC is a non-delayed jump,
  and the base is still bumped.
- **`Rd = Rb`:** the hardware is defined as **port A wins** (the loaded value;
  the regfile writes B then A). The assembler refuses it. The decode sweep
  executes it anyway, so JS, WASM and both RTL cores must implement "A wins".
- **Banks:** the second write goes to the instruction's bank, like port A and
  like the SMV write form (`reg_bank_b = reg_bank`).
- **Segment:** unchanged. The SS/ES selection is still the PSW window on `Rb`;
  the bump does not move the segment.

## C.3 Hardware

The plumbing already exists: `deep16_regfile.sv` has two write ports (the
second is used by `MUL32`/`DIV32` and the `SMV` write form), `ex_mem`/`mem_wb`
carry `reg_we_b / reg_wb / reg_db`, and `fwd_hit()` forwards both ports. A load
writing `Rb+1` therefore needs **no new pipeline flops** and no new stall: the
increment is an EX result, forwarded like an ALU result, and the load-use
interlock still keys on `Rd` (the MEM result) only.

Implementation sketch (five-stage `deep16_core.sv` `3'd3`, same shape in
`deep16_core3.sv`):

1. Decode `mode = post | pre | none` from `instr[4:0]` when `Rb != 15`.
2. Reuse the existing `base_val + off_s_f` adder instead of adding a second:
   - `none`: adder = base + off as today; EA = adder; no writeback.
   - `post`: adder = base + 1; **EA = base**; writeback = adder.
   - `pre`: adder = base - 1; EA = adder; writeback = adder.
   That is one 16-bit incrementer input mux and one 16-bit EA select mux.
3. `reg_we_b = (mode != none)`, `reg_wb = Rb`, `reg_db = adder`,
   `reg_bank_b = reg_bank`.
4. `rec_*` (the recent-access debug record) keeps the *accessed* address, which
   `pa_m` already holds.
5. A write to R15 through port B still patches the PC (both cores do this
   already), which is why rule `Rb = 15` above keeps the modes away from it.

Area: the board has **30 CLS and 127 logic cells free** in the last measured fit
(4,290/4,320 CLS, 8,513/8,640 logic, BSRAM 26/26, 6.75 MHz — `FLASHSTATUS.md`,
2026-12-02). One adder plus two muxes is plausibly 20-35 CLS: **this change must
be gated on `npm run synth:tile`**, after change A has bought its area back. If
it does not fit, ship only `pre` (free — it reuses the adder with no writeback
mux) or only `post` (one incrementer), or park C.

## C.4 Software

- `js/deep16_simulator.js` `executeMemoryOp` (806-...): compute EA and the new
  base from `mode`, do the access, then write `Rb` after the access (skip when
  `Rb = 15`; when `Rd = Rb`, the read-back value wins).
- `wasm/deep16-wasm/src/lib.rs`: same.
- Assembler (`js/deep16_assembler.js` `encodeMemory`, 1325-1400): parse
  `LD Rd, Rb+`, `ST Rs, Rb+`, `LD Rd, -Rb`, `ST Rs, -Rb`; also accept the
  bracket spelling if it is cheap. **Reject** `LD Rd, Rb, -16` and `-15` with a
  message pointing at the new forms.
- Disassembler: print the four forms; extend the round-trip test.
- Optimizer (`js/deep16_optimizer.js`), four fusions, each requiring that the
  `ADD`/`SUB` NZVC are dead (block-level liveness already exists):
  - `LD Rd,Rb,0 ; ADD Rb,1` -> `LD Rd,Rb+`
  - `ST Rs,Rb,0 ; ADD Rb,1` -> `ST Rs,Rb+`
  - `SUB Rb,1 ; LD Rd,Rb,0` -> `LD Rd,-Rb`
  - `SUB Rb,1 ; ST Rs,Rb,0` -> `ST Rs,-Rb`
  Never fuse across a delay slot; never when `Rb = 15`; never for the post-inc
  load when `Rd = Rb`.
- Runtime assembler (`screens/flash/asm.fth` ~148): add `LD+,` `LD-,` `ST+,`
  `ST-,` (naming is a taste decision), and make `LD,`/`ST,` reject -16/-15.

## C.5 What it buys (static opportunities in `asm/forth_nano.asm`)

| pair | sites | note |
|---|---:|---|
| `LD Rd,Rb,0 ; ADD Rb,1` | 51 | `@+`; includes `next`, `lit`, `exit` |
| `ST Rs,Rb,0 ; ADD Rb,1` | 200 | `!+`; mostly dictionary building (`dup`, `,`, header copies) |
| `LD Rd,SP,0 ; ADD SP,1` | 180 | pop; in every primitive |
| `SUB SP,1 ; ST Rs,SP,0` | 103 | push; in every primitive |

`next` is 9 instructions and one of them is the `ADD R3, 1` after
`LD R10, R3, 0`: it becomes 8. The stack pairs are the hot ones — a `+`
primitive is 21 instructions and loses 3 of them (~11%), and the pairs stop
touching the flags. Expect low single-digit percent on the interpreter
(measure with `npm run bench` / `trace:rtl`, do not guess).

Forth-level words (`@+`, `!+`) are **optional and separate**: the kernel can use
the instructions directly, and `CODE` users can spell them with the new forms.
Adding `@+`/`!+` primitives would mainly serve hand-written Forth loops
(`screens/flash/essentials.fth`'s slice walk); Lila's hot paths do not use
that shape (its cursors are offsets in variables and its heap is ES-relative).

## C.6 Tests

- Assembler/disassembler: the four forms, the two rejections, round trip.
- JS↔WASM parity: each mode; `Rd = Rb` ("A wins"); `Rb = 15` (literal offset);
  `Rd = 15` (jump plus bump); a push/pop soak on the Forth stacks.
- `rtl.test.js`: three-way parity; the 65,536-word decode sweep executes the
  four mode words with every Rd/Rb, so it pins the edge cases for free.
- `fuzz.test.js`: extend the instruction generator so the modes appear in
  random programs (the sweep covers a single word, not a sequence).
- End to end: `node --test tests/native-lila.test.js` and `tests/forth.test.js`
  after the kernel rewrite.

## C.7 Docs

`doc/Deep16-Arch.md` §3.10 Table 9 + Table 1 (unchanged) + a new paragraph on
the modes, `doc/Deep16-Prog-Man.md` §3.2, `FORTHASM.md`, `ISAEVAL.md`, the
book's memory chapter, and the kernel's own comments after the rewrite.

---

# Order, gates, verification

```
A  R15 conformance        lint + core3 bench + npm test + synth:tile (expect no growth) + flash
      |
C  auto-inc modes         lint + cores + sweep + fuzz + synth:tile (CLS <= 4,320) + flash
      |
B  LDI zero-extension     cores + assembler + audit to zero + tests + docs + full npm test
```

- **A before C** for area: C needs the room A gives back.
- **C before B** to de-risk: C is additive and its only hard gate is P&R; if it
  does not fit, nothing else is blocked. B is the long migration and goes last,
  with the layout phase as its payoff.
- If the 202-site audit is the schedule's long pole, B may go first; the only
  ordering constraint is that A precedes C's synthesis run.

Verification matrix (each row must be green before the next change starts):

| change | unit | cross-core | hardware |
|---|---|---|---|
| A | `sim:r15:core3` | `rtl.test.js` R15 parity | `ADD R15,Rs` loop |
| C | assembler/disassembler, optimizer | 3-way parity + sweep + fuzz | push/pop soak, `bench` |
| B | `ldi-audit.mjs` = 0, assembler tests | sweep + fuzz | boot + Lila session |

---

# Open decisions (for the owner)

1. **C: which two offsets.** -16/-15 (recommended, unused, far from the live
   range) or +15/+14. The runtime assembler must reject the chosen two.
2. **C: `Rb = 15`.** Literal offset (recommended) or a jump. If it is a literal
   offset, the assembler cannot express the mode with PC as base — acceptable,
   and it keeps a load from ever jumping.
3. **C: expose `@+`/`!+` as kernel primitives**, or leave the instructions to
   hand-written code.
4. **B: `LDI -N`.** Translate `-16..-1` to `LSI R0, n` (recommended) or reject
   outright.
5. **B: layout phase.** Move kernel data across 0x4000 in this revision, or keep
   it as the follow-up that finally spends the headroom.
6. **B: the German book.** Rewrite chapters 2/3/6 and the appendix in the same
   revision, or land the ISA change with a note and fix the book next.

# Out of scope

- LD/ST displacement sign-extension (unchanged; the 5-bit offset stays -16..+15
  minus the two mode codes).
- The reserved `NIO` slot and the FPU trap encodings.
- The branch delay slot, and any `MOVI`/`LDI Rd, imm` form: the prefix tree is
  full, so a wider immediate needs a different opcode budget.
- `LSI` (stays a 5-bit signed immediate; it is what makes small negatives cheap
  under B).

---

## Appendix A — LDI census, the 40 kernel workarounds

The 40 sites that collapse to one `LDI` under zero-extension, by shape:
26 `LDI x ; OR R0, 14`, 13 `LDI x ; SL R0, 1` (7 of them a `/2`-halved
address), 1 `LDI 1 ; SL R0, 14`.

Representative values built: `0x49D9` (`fw_err5`), `0x464E` (`fw_restore`),
`0x48xx` (`fd_pg_*`), `0x440C` (`sread_ret`), `0x4614` (`bslice_ret`),
`0x469E` (`brs_back`), `0x4712` (`spi_ctrl_ret`), `0x4750` (`spi_xfer_ret`),
`0x526C` (`irq_audio_fill`), `0x6001` (OAM), `0x7800`, `0x7837`, `0x783C`,
`0x7FE0`, `0x77C0`, `0xEF80` (the dictionary limit: three instructions today,
two under zero-extension), `0x5800` (PSRAM probe).

High-half sites in the kernel today (29): `0xFFFF` x17 (7 are `LDI -1`, 10 are
the BIOS `LDI 0x7FFF` masks), `-22` x4, `0xC000` x2, `-14`, `0xFB00`, `0xF600`,
`0xF200`, `0xF100`, `0xC010`. Of these, 8 are `LSI`-able as they stand
(`-1` x7, `-14`), so the migration costs 21 extra words and saves 40.

## Appendix B — audit script sketch

```js
// scripts/ldi-audit.mjs
//   assemble each .asm under both rules; report every LDI whose loaded value
//   changes.  rule(today):  v = f & 0x4000 ? f | 0x8000 : f
//   rule(new):             v = f
//   A site is "shift-neutral" when the next instruction is SL R0,1 / MOV R0,R0<<1
//   (the bit-15 difference shifts out); those are safe.
```

The 9,382 / 235 / 33 / 202 figures in B.5 were produced with this, over every
`.asm` that assembles standalone.

## Appendix C — current P&R budget

`FLASHSTATUS.md` (2026-12-02): CLS 4,290/4,320 (30 free), logic 8,513/8,640,
BSRAM 26/26, registers 2,888/6,771, DSP 0.5/10, rPLL 2/2, CPU 6.75 MHz.
The R15 fix measured area-negative on the isolated core3 (6,870 -> 6,352 cells;
DFFR 341 -> 325) but the board's Gowin P&R is the authority: run `synth:tile`
after A and record the result before starting C.
