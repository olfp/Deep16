# LILALIB — the library of the native LILA profile

Status: **the base library, the heap prelude, float conversions and the heap
source/bytecode buffers are implemented; the editor is on demand**
(2026-12-05). This note is the plan of record for the library,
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
| `next`, `pairs`, `ipairs`, `nexti` | table natives |
| `log`, `substr` | the first library natives |
| `type`, `tostring`, `tonumber`, `error`, `assert`, `floor`, `_isfloat` | base natives |
| `far`, `peek`, `poke`, `ptr`, `forth`, `flasterr` | device access, not Lua |
| `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`, `pi` | LILA prelude, after `!lib` |
| `insert`, `remove`, `concat` | LILA prelude, after `!lib` |
| `tostring(float)`, `tonumber("1.5")` | LILA prelude, after `!lib` |
| `math`, `string`, `table` | LILA prelude namespace tables, after `!lib` |

The namespace tables are ordinary tables, so they are reached with the
language's bracket syntax: `math["abs"]`, `string["sub"]`, `table["concat"]`.
The profile has no dot syntax.

## What this batch added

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
- `pcall` is **not** in this step: it needs a protected-call opcode and a
  handler in the VM, and it is a separate runtime batch.

### 2. The LILA prelude in the heap

The pure-LILA helpers live in `lila/native/lila-lib.lila`. The file is a TEXT
object in the config flash, next to `lila`; it costs the dictionary nothing,
and its functions, tables and strings live in the heap.

- `abs(x)`, `min(a, ...)`, `max(a, ...)`, `sqrt(x)`, `exp(x)`, `ceil(x)`,
  `pi`;
- `insert(t, v)`, `insert(t, i, v)`, `remove(t, i)`,
  `concat(t, sep, i, j)`;
- `math` with `abs`, `min`, `max`, `log`, `sqrt`, `exp`, `floor`, `ceil` and
  `pi`; `string` with `sub = substr`; `table` with `insert`, `remove` and
  `concat`;
- a float `tostring` and a float-aware `tonumber` (below).

The prelude is **loaded on demand with `!lib`**, not at every session start.
Compiling it costs about two minutes on the JS simulator for the three-slice
prelude; a session that does not use it should not pay that. A board with an
older flash has no `lila-lib` slice, and the session still starts normally.

The prelude is now **three source slices**. `l-lib` follows the slice chain,
compiles each slice in turn, and keeps the pending source across a boundary,
so a function may span slices. It frees the temporary `HT-RAW` copy of each
slice before it moves to the next one.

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
| `pcall` | recovering from runtime and `forth` errors | protected-call opcode/handler in the VM | a runtime batch |
| `string.upper`, `lower`, `rep`, `reverse`, `byte`, `char` | text handling beyond `substr` | natives over the heap, or prelude | ~50–80 cells each, or no dictionary |
| `table.sort` | ordering | LILA prelude (insertion sort, optional comparator) | no dictionary |
| `math.random` | everyday numeric code | LILA prelude (an LCG is enough) | no dictionary |
| a native float formatter | float `tostring` without `!lib` | native over the FPU | a later native batch |
| `string.find`, `match`, `gmatch`, `gsub`, `format` | real text processing and formatted output | pattern engine / formatter | large, separate project |
| `table.pack`/`unpack`/`move` | list helpers | `unpack` needs a dynamic group return, a VM question | a VM batch |
| metatables, `io`, `os`, `coroutine`, `utf8`, `debug`, `require` | out of scope: no filesystem, OS, threads or meta-objects | — | — |

## Budget

This batch measured:

| | value |
|---|---|
| source | 155,711 characters (110,241 after comments) in 55 source slices (52–106) |
| prelude | 4,787 characters in 3 source slices |
| image | 110 source slices (112 with the DICT snapshot) |
| compiler cells | 29,799 |
| free cells after `s" lila" need` | **7,381** |
| data stack depth after the load | 0 |

The source text and the bytecode buffer moved from dictionary arrays to
`HT-RAW` heap blocks: `l-src` is 1,321 cells and `l-code` is 1,024 cells, and
the tokenizer/token helpers copy a token into `l-lbuf` only when the parser
needs a dictionary address. The editor slice is no longer loaded at boot: the
boot brings up `dict` and `essentials`, then `boot-once` runs the BDOS/PS2
finish. The `edit` slice stays on flash and is loaded on demand. That saves
the editor's ~5,133 dictionary cells and 8 flash slices at boot.

Together those moves raised the compiler's free margin from 700 to **7,381
cells**. The executable floor in `tests/native-lila-slice.test.js` is now
**6,000 cells**, and the tree is 1,381 above it. The prelude multi-slice
loader, `_isfloat`, the stable per-depth name buffers and the token copies
cost part of the gross saving. New library calls can still go to the prelude
or the native side as the space allows.

The 128 global values live in an `HT-ENV` heap block (`l-varsblk`), the source
and bytecode in `HT-RAW` blocks, and the type-name strings and global names in
their own heap roots. The collector marks all of them; `gc-mark-code` walks
the bytecode block for the string and function operands.

## Tests and docs

The four LILA suites are green on this tree:

- `tests/native-lila.test.js` — 104 tests, including `type`, `tostring`,
  `tonumber`, `assert`, `error`, `floor`, nil equality, the multi-digit float
  literal and the prelude's float conversions;
- `tests/native-lila-heap.test.js` — 29 tests, including the values block and
  the collector roots;
- `tests/native-lila-noram.test.js` — 2 tests;
- `tests/native-lila-slice.test.js` — 8 tests, including `!lib` from the flash,
  the float conversions and the 600-cell floor.

`lila/LILANATIVE.md`, `lila/native/README.md`, `LILATUTORIAL.md`,
`LUAPARITY.md`, `LILASTATUS`, `LUAHEAP.md` and `LILADEVFULL.md` were refreshed
with the batch.
