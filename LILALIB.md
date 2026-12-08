# LILALIB — the library of the native LILA profile

Status: **the base library, the heap prelude, float conversions, the heap
source/bytecode buffers, protected calls, dot syntax and the string/random
helpers are implemented; the editor is on demand** (2026-12-05). This note is the plan of record for the library,
separate from `LILADEVFULL.md`, which is the plan for the language and the
session.

The profile is a core language first. This note records what the library has,
what it still misses, and the order in which the gaps are filled. The rule of
`LILADEVFULL.md` applies here too: one batch per commit, the suite green, the
budgets re-measured, and the docs refreshed.

## What exists today

| call | kind |
|---|---|
| `print` | statement |
| `#` and `length(x)` | operator / special call |
| `select` | special call |
| `pcall(f, ...)` | special call |
| `a.b`, `a.b = v` | dot syntax for an index |
| `next`, `pairs`, `ipairs`, `nexti` | table natives |
| `log`, `substr`, `_byte`, `_char` | the string and numeric natives |
| `type`, `tostring`, `tonumber`, `error`, `assert`, `floor`, `_isfloat` | base natives |
| `far`, `peek`, `poke`, `ptr`, `forth`, `flasterr` | device access, not Lua |
| `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`, `pi` | LILA prelude, after `!lib` |
| `insert`, `remove`, `concat` | LILA prelude, after `!lib` |
| `tostring(float)`, `tonumber("1.5")` | LILA prelude, after `!lib` |
| `math`, `string`, `table` | LILA prelude namespace tables, after `!lib` |
| `string.upper`, `lower`, `rep`, `reverse`, `byte`, `char`, `math.random` | LILA prelude, after `!lib` |

The namespace tables are ordinary tables, and this batch gives the language
the Lua dot form for an index: `math.abs` is `math["abs"]`, `t.a.b` is
`t["a"]["b"]`, and `t.f(2)` calls a function held in a field. The bracket form
still works everywhere.

## What this batch added

### 1. Protected calls

- **`pcall(f, ...)`** calls `f` with the arguments and returns `true` plus its
  results. When the call throws, it returns `false` and the numeric error
  code. It is a special form compiled to `OP-PCALL`, not a first-class
  function value, so `f = pcall` is not supported.
- The `error` and `assert` natives print nothing while a protected call is
  active; the message is printed only when the error reaches the top level.
  `print(pcall(function() error("x") end))` therefore prints `false -61`, not
  `x`.
- The protected frames nest up to eight deep (`l-pmax`). A failure drops the
  protected frame, restores the caller's code block, frame, heap flag and
  continuation, and resumes the caller with `false` and the code. A runtime
  error such as `1/0` is caught the same way.

### 2. Dot syntax

`a.b` compiles to the index `a["b"]`, and it composes with everything the
bracket form does: `t.a.b` reads a nested table, `t.a.b = v` writes it (the
inner table has to exist), and `t.f(2)` calls a function held in a field. A
field name must be a bare name, so `t.1` and a trailing `t.` are rejected with
`-20`; the dot has its own token kind and does not disturb the numeric
literal scanner.

### 3. String helpers

- The natives **`_byte(s [, i])`** and **`_char(n, ...)`** do the byte work.
  `_byte` is 1-based, a negative index counts from the end, the default index
  is 1, and an index outside the string is nil. `_char` takes integers
  `0..255` and returns their bytes; `_char()` is `""`.
- The optional prelude adds **`string.upper`**, **`string.lower`**,
  **`string.rep(s, n [, sep])`** and **`string.reverse`**, all byte-wise and
  ASCII-only. **`string.byte`** and **`string.char`** alias the two natives.

### 4. `math.random`

`math.random()` returns a float in `[0, 1)`, `math.random(m)` an integer in
`1..m`, and `math.random(m, n)` an integer in `m..n`; `n < m` returns `m`.
The prelude uses a 15-bit LCG seeded with 12345, not a hardware source, so the
sequence is deterministic.

## The base library batch

### 1. The base library (natives)

- **`type(x)`** returns `"nil"`, `"number"` (for both the integer and the
  float tag), `"boolean"`, `"string"`, `"table"` or `"function"`.
- **`tostring(x)`** returns a string unchanged, formats an integer in decimal,
  and returns `"nil"`, `"true"`, `"false"`, `"<table>"` or `"<function>"`.
  The prelude replaces it with a version that also formats floats.
- **`tonumber(s)`** parses a decimal integer with an optional sign and
  returns nil when the whole string is not one or the value does not fit the
  32-bit range. A number is returned as it is (an integer or a float); a float
  string such as `"1.5"` is nil in the base and is parsed by the prelude.
- **`error(x)`** prints the value and throws `-61`.
- **`assert(v, msg)`** is native. When `v` is false or nil it prints `msg`
  (or `assertion failed`) and throws `-61`; otherwise it returns nothing.
- **`floor(x)`** returns an integer: an integer is unchanged, a float takes
  its floor.
- **`_isfloat(x)`** is the small predicate the prelude uses to send a float
  to its formatter and every other value to the native `tostring`.
- The type-name strings and the `<table>`/`<function>` words live in a small
  heap block; the collector roots them. `type`, `tostring` and the printed
  words share them; the duplicate `s-true`/`s-false`/`s-nil`/`s-table`/`s-func`
  strings were removed.
- `pcall` was not in that batch; it arrives with the protected-call batch
  above.

### 2. The LILA prelude in the heap

The pure-LILA helpers live in `lila/native/lila-lib.lila`. The file is a TEXT
object in the config flash, next to `lila`; it costs the dictionary nothing,
and its functions, tables and strings live in the heap.

- `abs(x)`, `min(a, ...)`, `max(a, ...)`, `sqrt(x)`, `exp(x)`, `ceil(x)`,
  `pi`;
- `insert(t, v)`, `insert(t, i, v)`, `remove(t, i)`,
  `concat(t, sep, i, j)`;
- `math` with `abs`, `min`, `max`, `log`, `sqrt`, `exp`, `floor`, `ceil`,
  `pi` and `random`; `string` with `sub = substr`, `upper`, `lower`, `rep`,
  `reverse`, `byte` and `char`; `table` with `insert`, `remove` and `concat`;
- a float `tostring` and a float-aware `tonumber` (below).

The prelude is **loaded on demand with `!lib`**, not at every session start.
It takes no argument and always loads the `lila-lib` source object when the
fast path is not available. A fresh session loads the precompiled `lila-heap`
snapshot instead: the whole heap is restored in one bulk copy, about twelve
4 KB slices, and the source is compiled only when the snapshot is missing,
stale, or the session has already run a line. The source path costs about two
minutes on the JS simulator for the three-slice prelude; a session that does
not use the prelude should not pay that. The loader prints `Loading lila-lib`
and a dot per compiled source line on the slow path, then `library loaded`.
A board with an older flash has no `lila-lib` slice, and the session still
starts normally.

The prelude is **three source slices**. `l-lib` follows the slice chain,
compiles each slice in turn, and keeps the pending source across a boundary,
so a function may span slices. It frees the temporary `HT-RAW` copy of each
slice before it moves to the next one. The precompiled heap is a
fixed-address copy of the whole fresh-session heap after `!lib`; it is only
used before any user line, because restoring it overwrites the session prefix
and all globals.

`sqrt` and `exp` are prelude functions over the language's power operator
(`x ^ 0.5`, `2.71828 ^ x`), so they return floats. `ceil` is
`-floor(-x)` over the native `floor`. The native/prelude split keeps the
dictionary small: only the calls that need a tag, the heap, or the kernel
stay native.

### 3. The math natives

`floor` is the only new math native. `sqrt` and `exp` came out of the prelude
instead, which also keeps `math["sqrt"]` and `math["exp"]` available while
costing no dictionary. `log` already existed as a native.

### 4. Float conversions (prelude)

- **`tostring(float)`** follows `print`'s four-decimal form: `1.5000`,
  `-2.2500`, `2.0000`. Values outside the fixed-point range use scientific
  notation with four decimals and an exponent: `1.0000e6`, `5.0000e-5`.
  `nan`, `inf` and `-inf` are named. The formatter is `ftostr`/`sci` in the
  prelude; the base native still has no float formatter.
- **`tonumber(s)`** accepts decimal fractions and exponents after the base
  integer parser returns nil: `"1.5"`, `"-2.25"`, `"1e3"`, `"0.0015"`.
  A trailing character, an empty exponent or an integer string that the
  native rejected still gives nil. The parser is split into `tonum_int`,
  `tonum_frac`, `tonum_exp`, `tonum_scale` and `tonum_float` so each function
  fits in the 1,200-character pending-source buffer.
- **A float literal with more than one integer digit is fixed.** The
  tokenizer used to accept a point only after the *first* digit, so `12.5`
  was read as `12` followed by `.5`. `l-scan-number` now scans all the
  integer digits before it looks for the point. `12.5`, `1000.0` and
  `12.5e2` now work.
- **Equality with nil is false, not `-26`.** `nil == 1`, `1 == nil`,
  `nil ~= 1` and `nil ~= nil` now follow Lua; the ordering comparisons with
  nil are still `-26`. The prelude uses `d == nil` and `n ~= nil` directly.

Known float-literal limits: the kernel's float literal builder still treats
an integer part above 32767 as signed, so `32768.0` is wrong; use
`3.2768e4`. Values with more than about seven significant digits lose
precision because the profile is single-precision.

## What is still missing, in importance order

| missing | why it matters | route | cost |
|---|---|---|---|
| `table.sort` | ordering | LILA prelude (insertion sort, optional comparator) | no dictionary |
| a native float formatter | float `tostring` without `!lib` | native over the FPU | a later native batch |
| `string.find`, `match`, `gmatch`, `gsub`, `format` | real text processing and formatted output | pattern engine / formatter | large, separate project |
| `table.pack`/`unpack`/`move` | list helpers | `unpack` needs a dynamic group return, a VM question | a VM batch |
| metatables, `io`, `os`, `coroutine`, `utf8`, `debug`, `require` | out of scope: no filesystem, OS, threads or meta-objects | — | — |

## Budget

This batch measured:

| | value |
|---|---|
| source | 162,060 characters (115,889 after comments) in 58 source slices (52–109) |
| prelude | 5,769 characters in 3 source slices |
| image | 113 source slices (115 with the DICT snapshot) |
| compiler cells | 31,387 |
| free cells after `s" lila" need` | **5,794** |
| data stack depth after the load | 0 |

This batch costs **1,587 dictionary cells and three source slices**: the
protected-call opcode and its frame records, the dot token and the two index
paths that accept it, and the `_byte`/`_char` natives. The prelude grew by 982
characters but stays in three slices. The previous batch (B15) had moved the
source text and the bytecode buffer from dictionary arrays to `HT-RAW` heap
blocks (`l-src` 1,321 cells, `l-code` 1,024 cells) and stopped loading the
editor at boot, which is why the margin is still usable.

The executable floor in `tests/native-lila-slice.test.js` is now **5,500
cells**, and the tree is 294 above it. The floor moved down from 6,000 with
this batch because the protected-call machinery is a runtime cost that cannot
be paid in the heap. New library calls should still go to the prelude or the
native side as the space allows.

The 128 global values live in an `HT-ENV` heap block (`l-varsblk`), the source
and bytecode in `HT-RAW` blocks, and the type-name strings and global names in
their own heap roots. The collector marks all of them; `gc-mark-code` walks
the bytecode block for the string and function operands.

## Tests and docs

The four LILA suites are green on this tree:

- `tests/native-lila.test.js` — 106 tests, including `type`, `tostring`,
  `tonumber`, `assert`, `error`, `floor`, nil equality, the multi-digit float
  literal, the prelude's float conversions, dot syntax, `pcall` and the
  string/random helpers;
- `tests/native-lila-heap.test.js` — 29 tests, including the values block and
  the collector roots;
- `tests/native-lila-noram.test.js` — 2 tests;
- `tests/native-lila-slice.test.js` — 8 tests, including `!lib` from the flash,
  the float conversions, `pcall`, the string helpers and the 5,500-cell
  floor.

`lila/LILANATIVE.md`, `lila/native/README.md`, `LILATUTORIAL.md`,
`LUAPARITY.md`, `LILASTATUS`, `LUAHEAP.md` and `LILADEVFULL.md` were refreshed
with the batch.
