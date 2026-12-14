# LOOPPLAN — compile-only DO/LOOP at the prompt

Status: plan, 2026-12-13
Decision: **Option A — reject interpretation-state DO/LOOP with `-14`. Do not
add interpretation semantics for DO/LOOP to the core.**

Canonical kernel: `asm/forth_nano.asm` (`asm/forth.asm` is a symlink to it).
Legacy kernel: `archive/forth.asm` (the retired D16MINI kernel, still covered by
`tests/forth.test.js` and `tests/image.test.js`).

---

## 1. Summary

The prompt is the Forth text interpreter in interpretation state (`STATE = 0`).
`do`, `?do`, `loop`, `+loop` and `leave` are immediate **compile-time** words:
they write cells into the dictionary and keep a patch address on the return
stack. They do not have interpretation semantics and are documented as "inside
a definition only" (`FORTH.md:723`).

Because they are not guarded, typing them at the prompt does not fail. It
silently emits a partial, unreachable definition, executes the body once in
interpretation state, and leaves the bounds on the data stack. That is the
defect this plan fixes.

The decision is deliberately **not** to make interpreted DO/LOOP run. That
would be a nonstandard extension requiring interpreter-level loop state; it is
a convenience, not a missing capability. The existing
`:noname ... ; execute` idiom already covers interactive use.

---

## 2. Observed behaviour

On `archive/forth.asm` (the same behaviour was reproduced on
`asm/forth_nano.asm`):

```text
> here .              24576  ok
> 10 0 do i . loop    -1  ok
> here .              24580  ok
> depth .             2  ok
```

What happened:

| Input at the prompt | Result |
|---|---|
| `10 0 do i . loop` | prints `-1` once; the two bounds stay on the data stack; `HERE` advances by 4 cells |
| `0 0 ?do 1 . loop` | prints `1`; the equal-bounds skip never runs because `(?do)` is never executed |
| `10 0 do i . 2 +loop` | prints `-1` once; `(+loop)` is compiled and never executed |
| `10 0 do leave loop` | `do` compiles, `leave` compiles a jump, nothing jumps |
| `1 if 7 . then` | prints `7` once and advances `HERE` by 2 cells — the same class of defect |

The body is not compiled as a unit. At `STATE = 0` the interpreter executes
every word, immediate words included, so immediate control words compile while
ordinary body words (`i`, `.`, arithmetic) execute once.

`loop` alone is guarded by `loop_depth` and does nothing today. `do` with no
`loop` leaves `loop_depth` set and a placeholder on the return stack; the
uncaught-throw path resets the return stack but not `loop_depth`, so a later
`loop` can pair with a stale placeholder.

---

## 3. Root cause

The loop block is `asm/forth_nano.asm:12940-13260`.

- `word_do` (`:12972`) writes `LIT <placeholder>`, `(do)` at `DP`, pushes the
  placeholder on the return stack, and increments `loop_depth`. It never tests
  `STATE` and never consumes `limit` / `start`.
- `word_qdo` (`:13010`) is the same with `(?do)`.
- `word_loop` (`:13042`) checks `loop_depth`, pops the placeholder, writes
  `(loop)`, and patches the placeholder with the address just past it. Nothing
  ever jumps there.
- `word_plusloop` (`:14739`) closes the pair with `(+loop)` the same way.
- `word_leave` (`:13075`) compiles `(leave)` unconditionally, with no
  `loop_depth` check.
- The runtime halves `word_do_rt` (`:13088`), `word_qdo_rt` (`:13128`) and
  `word_loop_rt` (`:13180`) are only reached through `next` from a threaded
  definition. No thread exists at the prompt, so they never run.
- The text interpreter (`find_match_cached`, `:1185-1205`) executes words when
  `STATE = 0`; while compiling, it compiles non-immediate words and executes
  immediate ones.

The kernel already has the correct failure model for a compile-only word:
`word_cquote` (`:9753`) tests `STATE`, and when interpreting it throws `-14`
("interpreting a compile-only word"). `tests/forth.test.js:4127` pins that
behaviour for `c"`.

The standard leaves the interpretation semantics of these words undefined, so
throwing is allowed and conventional. Gforth 0.7.3, for example, rejects
`10 0 do i . loop` with "Interpreting a compile-only word."

---

## 4. Decision

**Implement Option A.**

1. Add a shared compile-state guard that throws `-14`.
2. Apply it to the loop family: `do`, `?do`, `loop`, `+loop`, `leave`.
3. Audit the rest of the immediate compile-only control words and apply the
   same guard where it is correct (see §5.3).
4. Make the common abort paths clear the compile-time control-flow counters so
   a half-open loop cannot poison a later definition.
5. Test and document the new failure.

Option B (interpretation semantics) is rejected for the core:

- It is nonstandard; programs relying on it would not be portable.
- The auto-compile design would change body semantics and allocate a
  throwaway definition per loop.
- The `>IN`-rewind design needs a source scanner for `?do` / `leave`, cannot
  span input lines safely, and touches the tight `0x0100` interpreter block.
- The workaround is already available and is standard Forth:
  `:noname 10 0 do i . loop ; execute` (verified to print `0 … 9`).

The accepted trade-off is that misuse still prints the generic
`uncaught exception` text, exactly as `c"` does today. The catchable code is
`-14`; a dedicated message is optional polish, not part of this plan.

---

## 5. Implementation

### 5.1 Shared guard

Add a small helper in the roomy `0x2000` code block, near the DO/LOOP block.
It must be called before the word touches `DP` or the control-flow stack.

```asm
; require_compiling — throw -14 unless STATE <> 0.
; Call before loading DP or pushing a control-flow placeholder.
; Clobbers R0/R1/R2; returns through LR.
require_compiling:
    LDI state_var
    MOV R2, R0
    LD R1, R2, 0
    LDI 0
    CMP R1, R0
    JNZ req_compile_ok
    NOP
    LDI -14
    MOV R1, R0
    LDI throw_code
    MOV PC, R0
    NOP
req_compile_ok:
    JMP LR
    NOP
```

Call pattern (the kernel's normal helper convention):

```asm
    LDI require_compiling
    MOV R2, R0
    LINK
    JMP R2
    NOP
```

Notes:

- `throw_code` already handles both cases: with a handler it unwinds to the
  `catch` frame with `-14` on the stack; with no handler it clears the stacks,
  leaves compile state, and abandons the line.
- The helper clobbers `R0`, `R1` and `R2`. Every guarded word loads its working
  registers after the call.
- The helper lives below `0x4000`, so `LDI` reaches it. Calls are long jumps,
  so the exact placement inside the block is free.
- Do not refactor `word_cquote` in the same change unless it is free: it
  already behaves correctly, and moving it risks the tight `0x0500` block.

### 5.2 Phase 1 — the loop family

Add the call at the very top of:

| Word | Code | Notes |
|---|---|---|
| `do` | `asm/forth_nano.asm:12972` | before `LDI dp_var` |
| `?do` | `asm/forth_nano.asm:13010` | before `LDI dp_var` |
| `loop` | `asm/forth_nano.asm:13042` | before `LDI loop_depth` |
| `+loop` | `asm/forth_nano.asm:14739` | before `LDI loop_depth` |
| `leave` | `asm/forth_nano.asm:13075` | before `LDI dp_var` |

`unloop` (`:14725`) is a runtime word, not a compile-time word. It is not part
of this guard. Its use outside a loop frame is undefined today and is a
separate hardening item.

The guard must come before the existing `loop_depth` check in `loop` and
`+loop`. A `loop` at the prompt should report `-14`, not pop a stale
placeholder.

Expected result:

```text
> 10 0 do i . loop    Err
uncaught exception
> here .              24576  ok
```

`HERE` and the dictionary head are unchanged because `do` throws before writing
anything.

### 5.3 Phase 2 — the rest of the compile-only family

The same silent half-compile exists for the other immediate control words.
Apply the guard to the ones whose only job is to compile:

- `if` (`:12729`), `else` (`:12768`), `then` (`:12751`)
- `begin` (`:12798`), `until` (`:12812`), `again` (`:12835`),
  `while` (`:12858`), `repeat` (`:12880`)
- `case` (`:15847`), `of` (`:15864`), `endof` (`:15902`),
  `endcase` (`:15910`)
- `recurse` (`:12910`)
- `literal` (`:14568`), `[']` (`:14590`), `[char]` (`:14613`)
- `[compile]` (`:9861`), `postpone` (`:9884`)
- `[is]` in `forth/start.fth:23` if a Forth-level guard is desired
  (`state @ 0= if -14 throw then postpone to`)

Do **not** guard these:

| Word | Why |
|---|---|
| `abort"` (`:16565`) | dual-mode: interpreting acts on the flag and prints the text |
| `s"`, `."` | dual-mode: interpreting produces a string / prints it |
| `to`, `is` | dual-mode: interpreting stores, compiling postpones |
| `does>` (`:13362`) | runtime action inside a defining word, not a compile-time word |
| `unloop` | runtime frame operation, not a compiler word |
| `:`, `:noname`, `variable`, `constant`, `create`, `value`, `defer`, `marker`, `vocabulary` | defining words meant to run in interpretation state |

Phase 2 can be a separate commit. It is not required to fix the reported
DO/LOOP defect, but leaving `if` and friends unguarded leaves the same silent
failure mode in the language.

### 5.4 Control-flow counter cleanup

The guard prevents the prompt case from opening a loop. The abort paths should
also stop a partially compiled definition from leaving counters set:

- `tc_no_handler` (`asm/forth_nano.asm:16447-16480`) already resets the data
  stack, the return stack, `STATE` and `eval_depth`. Add `loop_depth = 0` and
  `case_depth = 0`.
- `word_quit` (`asm/forth_nano.asm:10179`) already empties the return stack and
  sets `STATE = 0`. Add the same two stores.

The unknown-word abort path (`skip_unknown`, `:1221`) is in the tight `0x0100`
block and does not currently restore the return stack, because it can also run
at runtime inside a colon word. Do not blindly reset the return stack there.
If the project wants a complete definition-abort cleanup, do it separately:

- save the return-stack pointer at `:` (`word_colon`, `:12567`) in a new cell;
- on an abort while `STATE = 1`, restore that pointer and clear
  `loop_depth` / `case_depth` through a helper in the `0x2000` block.

This is hardening, not a prerequisite for the guard.

### 5.5 The archived kernel

`archive/forth.asm` has the same loop code and the same defect. It is the
retired D16MINI kernel, but it is still assembled by `tests/image.test.js` and
booted by `tests/forth.test.js`.

Recommended: mirror the Phase 1 guard and the counter cleanup there, so both
kernels behave the same and the legacy REPL contract can pin the error. The
change is small and the archived kernel is not being developed further.

If the archive is intentionally frozen, skip it and put the new behavioural
test on the canonical kernel only; note the divergence in this plan or in
`FORTH.md`.

---

## 6. Tests

### 6.1 Canonical kernel

Add `tests/forth-compile-only.test.js`, booting the source image:

```js
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, source, symbols } from './dict-harness.js';

const h = bootConsole(source.bytes);
const type = (line) => h.type(line);
const here = () => h.ds(symbols.dp_var);
```

Cases:

1. **`do` at the prompt**
   - `before = here()`.
   - `type('10 0 do i . loop')` contains `Err` and `uncaught exception`.
   - `here() === before` (no dictionary cells written).
   - `type('1 2 + .')` still prints `3` and returns to the prompt.
2. **The rest of the loop family**
   - `?do`, `+loop`, `leave` and a lone `loop` each report the error and leave
     `HERE` unchanged.
   - `10 0 do` alone fails at `do`; it must not leave an open compile state or
     a return-stack placeholder.
3. **Catchable code**
   - `type("' do catch .")` prints `-14`.
4. **Compiled use is unchanged**
   - `: t 3 0 do i . loop ; t` prints `0 1 2`.
   - Add one `?do`, one `leave`, one `+loop` and one nested `i`/`j` case, or
     rely on the existing compiled-loop tests and add only one smoke case here.
5. **Phase 2 only, after the audit**
   - `1 if 7 . then` reports the error and leaves `HERE` unchanged.

Use `source.bytes` so the test exercises the kernel currently in the tree. If
the test instead uses `shipped`, rebuild `artifacts/image/slices.bin` first
(§7).

### 6.2 Archived kernel (if mirrored)

Add a test near the existing DO/LOOP tests in `tests/forth.test.js`:

```js
test('do/loop is compile-only at the prompt', () => {
  const { rows, running } = repl('here .\n10 0 do i . loop\nhere .\n');
  const screen = rows.join('\n');
  // The error is reported, the line is abandoned, HERE is unchanged.
  assert.match(screen, /Err/);
  assert.match(screen, /uncaught exception/);
  const hereRows = rows.filter((r) => r.startsWith('> here .'));
  assert.equal(hereRows.length, 2);
  const hereValue = (row) => row.match(/here \. (-?\d+)/)[1];
  assert.equal(hereValue(hereRows[0]), hereValue(hereRows[1]));
  assert.ok(running);
});
```

The exact row indices depend on how the error output wraps; assert on the
content rather than a fixed row number. The existing `tests/forth.test.js:679`
compiled-loop tests must stay green.

### 6.3 Full suite

Run `npm test` after the kernel change. The tests that matter most:

- `tests/forth.test.js` — compiled loops, `?do`, `leave`, `+loop`, `i`/`j`,
  `see`, `c"`.
- `tests/rtl.test.js` — the three cores run a compiled do/loop.
- `tests/forth-dict.test.js`, `tests/forth-dict-guards.test.js` — dictionary
  snapshots and HERE.
- `tests/image.test.js` — the legacy image, if `archive/forth.asm` changes.
- `tests/forth-defer.test.js` — prompt error handling and recovery.

---

## 7. Build and artifacts

A kernel change shifts dictionary addresses. The board image carries a
precompiled dictionary snapshot tied to the kernel build id, so the shipping
artifacts must be rebuilt:

```sh
npm run build:slices      # scripts/make_dicts.mjs: rebuilds artifacts/image/slices.bin + manifest
npm test
```

`npm run build:slices` boots the real image, recaptures the `boot-dict` and
module deltas, and verifies the snapshot. `npm run build:slices:source` (the
source-only `scripts/make_slices.mjs`) is useful for a quick image check but
does not produce the final DICT chains.

If `archive/forth.asm` is patched:

```sh
npm run image             # legacy D16MINI image, no D16NANO
```

The generated `artifacts/image/image.*` files are git-ignored; the tracked
artifacts are `artifacts/image/slices.bin` and
`artifacts/image/slices.manifest.json`.

Do not forget the `.org` overlap test: the kernel's hard section boundaries are
in `tests/forth.test.js` / `tests/assembler.test.js`. Adding ~35 words to the
`0x2000` block is well inside its slack, but the range check must stay green.

---

## 8. Documentation

- `FORTH.md:723`: change "Inside a definition only" to say explicitly that
  using these words at the prompt throws `-14`.
- The error section around `FORTH.md:787-797` lists `-4`, `-13`, `-22`. Add
  `-14` ("interpreting a compile-only word") and note that `c"` and the loop
  family use it.
- Add the interactive workaround in the control-flow section:
  `:noname 10 0 do i . loop ; execute`.
- If the archive is not patched, state the behavioural difference there so the
  documentation is not describing two kernels as identical.
- No changelog file is maintained for Forth kernel changes; the plan and the
  git history are the record.

---

## 9. Risks and non-goals

- **Generic error text.** An uncaught `-14` prints `uncaught exception`, not a
  loop-specific message. This matches `c"`; a dedicated message would be a
  separate change and would alter the `c"` test.
- **Register clobbering.** The helper must be called before a word loads its
  live registers. The Phase 1 words satisfy this; the Phase 2 audit must check
  each one.
- **Dictionary shift.** Any kernel edit changes addresses. Rebuild the DICT
  snapshot and run the dictionary tests.
- **Archive drift.** If only the canonical kernel is fixed, the legacy kernel
  keeps the old silent behaviour. Decide deliberately (§5.5).
- **Non-goals:** interpretation semantics for DO/LOOP; a `>IN`-rewind
  interpreter loop; a `:noname`-style hidden-definition execution path; a
  dedicated `-14` message; validating `unloop` against a real loop frame.

---

## 10. Acceptance criteria

- At the prompt, `10 0 do i . loop`, `0 0 ?do 1 . loop`, `10 0 do i . 2 +loop`,
  `10 0 do leave loop`, a lone `loop`, and `10 0 do` all report an error and
  leave `HERE` unchanged.
- `' do catch .` returns `-14`.
- Every compiled-loop test still passes, including `?do`, `leave`, `+loop`,
  `i`/`j`, nesting and `see`.
- The full `npm test` suite is green.
- `artifacts/image/slices.bin` and `slices.manifest.json` are rebuilt and
  committed if the canonical kernel changed.
- `FORTH.md` states the compile-only rule and the `-14` behaviour.
- No interpreted DO/LOOP feature is added.
