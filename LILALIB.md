# LILALIB — the library of the native LILA profile

Status: **steps 1–3 are implemented** (2026-12-04). This note is the plan of
record for the library, separate from `LILADEVFULL.md`, which is the plan for
the language and the session.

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
| `type`, `tostring`, `tonumber`, `error`, `assert`, `floor` | base natives (this batch) |
| `far`, `peek`, `poke`, `ptr`, `forth`, `flasterr` | device access, not Lua |
| `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`, `pi` | LILA prelude, after `!lib` |
| `insert`, `remove`, `concat` | LILA prelude, after `!lib` |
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
  A float is `-26`: the profile has no float formatter yet, and `print`
  already formats floats.
- **`tonumber(s)`** parses a decimal integer with an optional sign and
  returns nil when the whole string is not one or the value does not fit the
  32-bit range. A number is returned as it is (an integer or a float); a float
  string such as `"1.5"` is not parsed.
- **`error(x)`** prints the value and throws `-61`.
- **`assert(v, msg)`** is native. When `v` is false or nil it prints `msg`
  (or `assertion failed`) and throws `-61`; otherwise it returns nothing.
- **`floor(x)`** returns an integer: an integer is unchanged, a float takes
  its floor.
- The type-name strings and the `<table>`/`<function>` words live in a small
  heap block; the collector roots them. `type` and `tostring` share them.
- `pcall` is **not** in this step: it needs a protected-call opcode and a
  handler in the VM, and it is a separate runtime batch.

### 2. The LILA prelude in the heap

The pure-LILA helpers live in `lila/native/lila-lib.lila`. The file is a new
TEXT object in the config flash, next to `lila`; it costs the dictionary
nothing, and its functions, tables and strings live in the heap.

- `abs(x)`, `min(a, ...)`, `max(a, ...)`, `sqrt(x)`, `exp(x)`, `ceil(x)`,
  `pi`;
- `insert(t, v)`, `insert(t, i, v)`, `remove(t, i)`,
  `concat(t, sep, i, j)`;
- `math` with `abs`, `min`, `max`, `log`, `sqrt`, `exp`, `floor`, `ceil` and
  `pi`; `string` with `sub = substr`; `table` with `insert`, `remove` and
  `concat`.

The prelude is **loaded on demand with `!lib`**, not at every session start.
Compiling it costs about 17 seconds on the JS simulator; a session that does
not use it should not pay that. A board with an older flash has no
`lila-lib` slice, and the session still starts normally.

`sqrt` and `exp` are prelude functions over the language's power operator
(`x ^ 0.5`, `2.71828 ^ x`), so they return floats. `ceil` is
`-floor(-x)` over the native `floor`. The native/prelude split keeps the
dictionary small: only the calls that need a tag, the heap, or the kernel
stay native.

### 3. The math natives

`floor` is the only new math native. `sqrt` and `exp` came out of the prelude
instead, which also keeps `math["sqrt"]` and `math["exp"]` available while
costing no dictionary. `log` already existed as a native.

## What is still missing, in importance order

| missing | why it matters | route | cost |
|---|---|---|---|
| `pcall` | recovering from runtime and `forth` errors | protected-call opcode/handler in the VM | a runtime batch |
| `string.upper`, `lower`, `rep`, `reverse`, `byte`, `char` | text handling beyond `substr` | natives over the heap, or prelude | ~50–80 cells each, or no dictionary |
| `table.sort` | ordering | LILA prelude (insertion sort, optional comparator) | no dictionary |
| `math.random` | everyday numeric code | LILA prelude (an LCG is enough) | no dictionary |
| a float `tostring`; `tonumber` for floats | formatted output and parsing | native formatter over the FPU | ~100 cells |
| `string.find`, `match`, `gmatch`, `gsub`, `format` | real text processing and formatted output | pattern engine / formatter | large, separate project |
| `table.pack`/`unpack`/`move` | list helpers | `unpack` needs a dynamic group return, a VM question | a VM batch |
| metatables, `io`, `os`, `coroutine`, `utf8`, `debug`, `require` | out of scope: no filesystem, OS, threads or meta-objects | — | — |

## Budget

The space-saving batch left **1,872 free dictionary cells** and a 1,924-cell
raw heap block for the global names. This batch measured:

| | value |
|---|---|
| source | 153,341 characters (108,631 after comments) in 54 source slices (52–105) |
| image | 107 slices |
| compiler cells | 31,401 |
| free cells after `s" lila" need` | **638** |
| data stack depth after the load | 0 |

Phase 2 of the space plan was applied in this batch: the 128 global values
moved from a 384-cell dictionary array to an `HT-ENV` heap block (`l-varsblk`),
with one `ES` switch per global load or store. That recovered the dictionary
room the base natives had taken.

The pre-implementation target was to stay above 1,000 free cells. The batch
landed at **638**, so the target was not met: the base natives, the type
strings and the `!lib` loader cost more than the estimate, even after Phase 2.
The executable floor in `tests/native-lila-slice.test.js` is **600 cells**, and
the tree is 38 cells above it. New library calls should therefore be written
as prelude functions in the heap unless they need the kernel; another native
batch of this size would not fit.

## Tests and docs

The four LILA suites are green on this tree:

- `tests/native-lila.test.js` — 103 tests, including `type`, `tostring`,
  `tonumber`, `assert`, `error`, `floor`, the nil comparisons and `!lib`;
- `tests/native-lila-heap.test.js` — 29 tests, including the values block and
  the collector roots;
- `tests/native-lila-noram.test.js` — 2 tests;
- `tests/native-lila-slice.test.js` — 8 tests, including `!lib` from the flash
  and the 600-cell floor.

`lila/LILANATIVE.md`, `lila/native/README.md`, `LILATUTORIAL.md`,
`LUAPARITY.md`, `LILASTATUS`, `LUAHEAP.md` and `LILADEVFULL.md` were refreshed
with the batch.
