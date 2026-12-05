# LUAPARITY — the on-device LILA profile against Lua 5.4

Status: current audit, 4 Dec 2026. Checked against the working tree,
`lila/native/lila-native.fth` and the tests in `tests/native-lila.test.js`.

The on-device profile is the reference implementation of LILA. The gforth host
prototype is archived (`archive/lila-host/`): it proved that the language could
be built, and it found the five gaps the device closed last, but it is not
shipped and not maintained. This note records what the profile still lacks
against Lua 5.4, and ends with an ordered next-step plan.

The profile has three-cell tagged values, mixed-tag tables, dynamically
retyped globals, growable tables and the Lua 5.4 numeric tower. Relative to
Lua it is still a small core language: the base library (`type`, `tostring`,
`tonumber`, `error`, `assert`, `floor`, `log`, `substr`) and an optional
prelude with the math, string, table and float-conversion helpers are there,
and `pcall`, dot syntax and the easy string calls are in, but the Lua pattern
engine, the full string library, `table.sort` and the metatables are not, and
the closures copy their environment instead of sharing it.

Companions: `LILATUTORIAL.md` (a tutorial for programmers who know another
language), `lila/native/README.md` (the reference for the profile),
`lila/LILANATIVE.md` (how the compiler and the VM work), `TYPEPLAN.md` (the
tagged value ABI), `LUAHEAP.md` (the heap) and `FORTH.md` (the target string
primitives).

## 1. Core language semantics

The profile has globals and assignment, dynamic typing, Lua truthiness, the
`if`/`then`/`elseif`/`else`/`end` chain, `while`/`do`/`end`,
`repeat`/`until`, the numeric `for`, `break`, `do`/`end`, a
semicolon between the statements, the boolean literals `true` and `false`, the
logical operators `and`, `or` and `not`, the bitwise operators `&`, `|`, `~`,
`<<` and `>>`, the
numeric tower of Lua 5.4, strings with Lua's escape set, tables, `#` and
`length()`, `print`, the functions, the locals, the `return`, the multiple
values, the varargs and the `select`. The remaining core-language gaps are:

- **No method call.** The generic `for` is there, with `next`, `pairs`, `ipairs`
  and `nexti`; `t:m()` is not.
- **`local a, b = 1, 2` works.** The values are taken in order, a missing
  one is nil, and a group at the end expands.
- **`=` is assignment only.** Lua uses `=` for assignment and `==` for
  equality; the profile needs `==`, and `if x = 1 then` is a parse error
  (`-14`). The archived host accepted both.
- **No `goto` or labels.**
- **No long strings** (`[[...]]`) or long comments.
- **A literal is not a name.** `true = 1` is rejected with `-21`, because
  `true` is a literal and not a global.
- **A reserved word is not a name either.** `and`, `or`, `not`, `repeat`,
  `until`, `break`, `local`, `return`, `function` and `for` are `-54`. Lua has
  the same rule.
- **The closures copy.** A nested function sees the locals of the function
  that holds it, but the values are copied into an environment when the
  closure is made. Two closures made by the same call do not share a cell, so
  a write through one is not seen through the other. Only the immediate
  parent is searched, a closure captures at most four names (`-45`), and the
  name of a `local function` is still not visible in its own body.
- **`return` may appear anywhere in a function.** Lua requires it to be the
  last statement of a block.
- **A call has no space before its parenthesis.** `f(1)` is a call and `f (1)`
  is not: the parenthesis has to follow the name directly. This is the rule of
  the archived host prototype, and it keeps the tokenizer's job small.

## 2. Tables

- **Arbitrary non-nil keys.** Strings, numbers, booleans, tables and floats
  are accepted as keys and compared by value or identity as appropriate.
  Storing a `nil` key is rejected (`-30`), and assigning `nil` to an existing
  key deletes it, matching Lua.
- **Sequences are ordinary tables.** `t[1]` and the unary `#` border operator
  work. There is no separate array part, and `#` stops at the first hole
  rather than providing Lua's arbitrary-hole result.
- **Table constructors with contents work.** `{1, 2, 3}` fills the array
  part, `{name = "x"}` sets a string key, and the two may be mixed. A
  bracketed key (`{[k] = v}`) is not supported (`-9`).
- **Iteration is there.** `next`, `pairs`, `ipairs` and `nexti` are natives of
  the session, and `for k, v in pairs(t)` works. There is still no `table`
  library, and the order of `pairs` is the order of the slots (Lua does not
  define an order either).
- **No metatables or metamethods.** There is no `setmetatable`,
  `getmetatable`, `rawget`, `rawset` or `rawequal`.
- **Nested assignment works.** `t["a"]["b"] = 1` reads `t["a"]` first and
  stores into it, at any depth; a missing intermediate table is `-29`. The
  intermediate places are read before the value, as in Lua.
- **The dot form works.** `t.a` is `t["a"]`, `t.a.b = 1` writes a nested
  field, and `t.f(2)` calls a field. A field name must be a bare name;
  `t.1` and a trailing `t.` are `-20`.
- **The tables live in the heap and grow.** A table doubles its slots when
  three quarters of them are taken, so it holds as many entries as the memory
  allows; the tables live in a heap in the PSRAM of segment `0xB000`
  (`LUAHEAP.md`). A session that exhausts the heap gets `-34`. A table prints
  as `<table>`, where Lua prints its address. A collector gives the room of a
  dropped table back; it is on by default and is turned off with
  `lila-gc off` before a session.

## 3. Strings

- **The escape set of Lua is implemented.** String literals support `\a`,
  `\b`, `\f`, `\n`, `\r`, `\t`, `\v`, `\\`, `\"`, `\'`, one to three decimal
  digits (`\ddd`), exactly two hexadecimal digits (`\xXX`), whitespace
  skipping (`\z`), and UTF-8 codepoints (`\u{...}`). Unknown or malformed
  escapes are rejected with `-4`. One limit: a `\u{...}` codepoint may be at
  most `0xFFFF`, because the profile has no surrogate pairs. The source is
  line-based, so `\z` cannot skip a line feed.
- **The strings live in the heap.** They used to live in two fixed arenas — 500
  bytes for the literals of a session and 200 for the concatenations — and a
  session that filled one was told `-7` or `-11`. Both arenas are gone: the
  strings live in the same heap as the tables, in the PSRAM of segment
  `0xB000` (`LUAHEAP.md`), so the only limit is the memory itself and a
  session that exhausts it gets `-34`. A collector reclaims the room of the
  strings and the tables that nothing points at; the heap is emptied at the
  start of the next session.
- **Two strings compare by their bytes.** The order is the order of the bytes,
  and a prefix is the smaller string, as in Lua.
- **Concatenation is stricter than Lua.** `..` accepts two strings only: it
  does not coerce numbers and there is no `__concat` metamethod. Conversely,
  `+` is numeric addition only. An operand that is not a string is refused
  with `-36`.
- **No number/string coercion** in arithmetic or concatenation: `"n=" .. 1` is
  `-36`, and `"n=" + 1` is `-26`.
- **Part of the string library.** `substr(s, i [, j])` is there, and after
  `!lib` so are `string.sub`, `string.upper`, `string.lower`,
  `string.rep(s, n [, sep])`, `string.reverse`, `string.byte` and
  `string.char`; the helpers are byte-wise and ASCII-only. There is no
  `string.len`, `string.find`, `string.format`, `string.match`,
  `string.gmatch` or `string.gsub`, and there are no Lua patterns.
  `length(s)` and `#s` give the length.
- **`print` is not Lua-like.** It writes each argument and separates the
  arguments with a tab, then writes a newline. A float prints with four
  decimals and a trailing space (`1.5000 `), where Lua prints `1.5`.
- **The strings are byte strings.** `\u{...}` emits UTF-8 bytes, but there is
  no UTF-8-aware string API and the `utf8` library is absent.

## 4. Numbers

- **32-bit signed integers only.** The range is `-2147483648` through
  `2147483647`; there are no 64-bit integers.
- **Out-of-range literals are rejected.** The profile accepts literals only in
  `0 .. 2147483647` and reports code `-22` for a larger one instead of
  wrapping it at parse time. Runtime arithmetic still wraps to 32 bits, so
  `-2147483648` has to be written as `-2147483647 - 1`.
- **Floats are single-precision.** Lua's floats are doubles, so a literal
  beyond the single-precision range or with more than seven significant digits
  is rounded here, and `0.1 + 0.2` is not exactly `0.3`. A float is an IEEE
  754 single in the three-cell ABI under tag 5, and the kernel has to be an
  FPU image.
- **The numeric tower of Lua 5.4 is implemented.** Integers and floats are
  distinct types, a mixed operation promotes to float, `/` and `^` always give
  a float, `//` and `%` keep the operand type, and an integer compares with a
  float by value.
- **`//` and `%` go through the float path.** The quotient has to fit in a
  signed cell (`-25` otherwise), and both operands have to be exactly
  representable as single-precision floats. `7 % 3` is exact, but a quotient
  that needs more than 16 bits of integer precision is not.
- **The bitwise operators work on the 32-bit integers only.** `&`, `|`, `~`,
  `<<` and `>>` are parsed, and a float or a string operand is `-26`, as in
  Lua. The results differ above 32 bits, because Lua's integers are 64-bit.
- **The count of a shift is taken modulo 32.** A shift by 33 is a shift by 1
  and a shift by -1 is a shift by 31. Lua clamps the count instead, so a shift
  by 32 is 0 and a shift by -1 is 0.
- **The power is a float, so it cannot be a bitwise operand.** `2 ^ 3 & 1` is
  `-26` here, because `^` gives a float; Lua's `2 ^ 3` is the integer 8.
- **A small `math` library.** The `!lib` prelude adds `abs`, `min`, `max`,
  `sqrt`, `exp`, `ceil` and `pi`, and a `math` table with `abs`, `min`,
  `max`, `log`, `sqrt`, `exp`, `floor`, `ceil`, `pi` and `random`; `floor` and
  `log` are natives. `math.random()` gives a float in `[0, 1)`,
  `math.random(m)` an integer in `1..m` and `math.random(m, n)` one in
  `m..n`. It is a deterministic 15-bit LCG, not a hardware source. There is
  no `math.type`, trigonometry, `math.tointeger` or seeding API.
- **Float conversions are in the prelude.** After `!lib`, `tostring(1.5)` is
  `1.5000`, values outside the fixed-point range use scientific notation
  (`1.0000e6`), and `tonumber("1.5")` is `1.5`. The base natives are
  integer-only. A float literal whose integer part exceeds 32767 is still
  wrong in the kernel builder; use exponent notation (`3.2768e4`).
- **Equality with nil is Lua-like.** `nil == 1` and `1 == nil` are false,
  and `nil ~= 1` is true; the ordering comparisons with nil are `-26`.
- **No `NaN` and no infinities.**

## 5. Errors and runtime facilities

- **A failure is a code, not a value.** `lila` prints `LERR <code>` and goes
  on with the next line; the codes are in `lila/native/README.md`. `error(x)`
  prints `x` and throws `-61`, and `assert(v [, msg])` does the same when `v`
  is false or nil. `pcall(f, ...)` catches the throw and returns `true` plus
  the results, or `false` plus the code; it is a special form, not a function
  value. While a protected call is active, `error`/`assert` print nothing, and
  the frames nest eight deep.
- **`-23` is not a failure.** It means the line ended in the middle of a
  statement, and the session waits for the next line, so a block can be
  spread over several lines.
- **No stack traces or traceback API.**
- **No `collectgarbage`.** The collector has no public control or statistics
  API; it is a flag, `lila-gc off` and `lila-gc on`, set before a session.
- **No coroutines:** no `coroutine.create`, `resume`, `yield`, `wrap` or
  `status`.
- **No modules or packages:** no `require`, `package`, `_ENV` or environments.
- **No `io`, `os`, `debug`, `utf8` or `coroutine` libraries.**

## 6. Implementation-level differences

- The profile compiles to its own bytecode, not to Lua bytecode and not to
  Forth.
- **The value ABI is three cells.** `(value1 value2 tag)`, with the tags nil
  0, number 1, boolean 2, string 3, table 4, float 5 and function 6
  (`TYPEPLAN.md`).
- **The values live in the profile's own stack**, `l-vstk` (384 cells),
  not on the Forth data stack: the collector has to see the values that are
  alive, and the kernel has no word that reads the depth of the Forth stack.
  A value is three cells with the tag on top, and the stack is empty at every
  statement boundary apart from the frames of the calls.
- **The collector is precise, not conservative.** It runs at a statement
  boundary, where the value stack is empty apart from the frames, and its
  roots are the globals of the session, the string literals of the line that
  is running and the chain of the frames of the calls.
- **The target has 16-bit cells**, so 64-bit integers need two cells per
  value and doubles need two as well.
- **A session is bounded.** 128 global names, 1,200 characters of source and
  448 tokens per pending statement, and 1,024 cells of bytecode per line;
  the strings, the tables
  and the code blocks are bounded by the heap. A function may hold 32 live
  local names, open 32 scopes at once and nest eight deep.

**Device extensions.** The profile also has `far`, `peek`, `poke`, `ptr`,
`forth` and `flasterr`, which reach the machine and the Forth word set. They
are not Lua: a far address is a packed `segment:offset` integer, memory is
word-addressed, `poke` writes 16 bits, and `forth` returns a Forth word's whole
stack effect as a group (a throw is `-60`). The calls are deliberately
unsandboxed.

## 7. Change history

Completed work, newest first:

- **The session environment:** the REPL gained `!run`, `!list`, `!load`,
  `!save`, `!rename`, `!edit` (a placeholder), `!renumber`, `!dir`, `!new` and
  `!help`, and a program buffer of numbered lines that `!run` compiles through
  the same path as the prompt. A text slice can be listed, run, saved and
  renamed by name. The batch cost 1,043 dictionary cells and three source
  slices at V1; V2 moved the token arrays into the kernel's `slice-buf` and the
  compiler ends at 30,220 cells.

- **The source buffers:** the pending source is 2,048 cells (1,800
  characters) and the token arrays hold 512 tokens, against 768 cells and
  256 tokens. The token cap was the real limit — a function body of sixty
  statements is 699 characters but 300 tokens. The batch cost 2,089
  dictionary cells and one source slice.

- **The table constructors:** `{1, 2, 3}`, `{name = "x"}`, the mixed form,
  the trailing comma and the last-field expansion (`{1, f()}`), plus one
  opcode, `TPACK` (55). A constructor keeps its table in a hidden local of
  the frame and every field is a `TSET`. The batch cost 464 dictionary cells
  and one source slice.

- **The iteration over a table:** the natives `next`, `pairs`, `ipairs` and
  `nexti`, and the generic `for k, v in ... do ... end`. The expression list
  gives the iterator, the state and the first control; the loop ends when the
  first result is nil. The natives are globals of the session, so they can be
  passed around and a program can shadow them. One new opcode, `FORSTEP`
  (54), and the call path learned to run a native without a frame. The batch
  cost 1,391 dictionary cells and two source slices.

- **The nested assignment:** `t[x][y] = z` now works at any depth, in the
  single assignment and in the target list. The compiler reads each
  intermediate place before the store, so `t[i][j] = v` uses the keys of the
  moment. The batch cost 7 dictionary cells and no source slice.

- **The 128 globals:** the name table of a session grew from sixteen names to
  128 (`l-gmax`), so a program with more than a handful of helpers no longer
  runs out of names and gets `-6`. A slot is still three zero-filled cells
  that read as nil, and the collector still marks every one. The batch cost
  2,254 dictionary cells and no source slice.

- **The multiple values and the varargs:** `return a, b`, the multiple
  assignment `a, b = ...` (with names, locals and indexed places as the
  targets), the varargs `...` and the native `select`. A call in a
  single-value context keeps its first value, a call in a multi-value context
  keeps them all, and the last expression of a value list keeps all of its
  values. Every target's table and key are evaluated before any store, so
  `i, t[i] = 2, 3` uses the old `i`; a target that gets no value is nil and
  the extra values are dropped. `...` is the first vararg in a single-value
  context and the whole group in a multi-value one; it may be returned
  (`return ...`) or passed on (`f(...)`). `select("#", ...)` is the count and
  `select(n, ...)` is the group from the n-th on, with a negative index
  counting from the end; an index of `0` is `-48`, and an index past the end
  is the empty group, as in Lua. Six new opcodes: `ONE` (48), `PRINTA` (49),
  `ASSIGN` (50), `VARARGS` (51), `VARARG1` (52) and `SELECT` (53). The frame
  grew a sixth cell, the count of the varargs, and the call's keep mode grew
  a third mode: keep all of the results.
  A function without a `return` gives no values, so `print(f())` prints an
  empty line and `a = f()` is nil — this supersedes the earlier claim that
  such a function gives nil.

- **The numeric `for`:** `for i = a, b do ... end` and
  `for i = a, b, s do ... end`. The bounds and the step are evaluated once, the
  loop is inclusive, and the control variable is a local of the loop body: a
  global of the same name is untouched and the name is not visible after the
  loop. A float bound is `-51` and a step of zero is `-52` — Lua makes the
  control variable a float when a bound is a float, and the device's loop
  variable is an integer. One new opcode: `FORCHK` (47). The top level grew a
  frame of its own, because the control variable is a local and a local lives
  in the frame of the function that holds it.
  **The control variable is the counter of the loop**, so a body that changes
  it moves the loop and the next iteration counts from the new value. Lua
  keeps a counter of its own and only copies the value into the variable, so a
  change of the variable does not move the loop there. The archived host
  prototype behaves like the device, and the device follows the host.

- **The functions, the locals and the `return`:** `function name(...) ... end`,
  `local function name(...) ... end`, the anonymous function as a value,
  `local x = expr`, `local x` and `return expr`. A function is a first-class
  value — it can be stored, passed, returned and compared with `==`, and the
  identity is its code block and its environment. The parameters are the first locals of the
  call; a call with fewer arguments fills the missing ones with nil, and a
  call with more drops the extra ones. `local x = expr` evaluates the
  expression before the name becomes visible, so `local x = x + 1` reads the
  outer `x`. A block opens a scope and the locals of a block die with it.
  Five new opcodes: `CALL` (42), `RET` (43), `LGET` (44), `LSET` (45) and
  `FUNC` (46); the tag of a function is 6. The frame of a call lives on the
  value stack and the collector walks the chain of the frames, so a function
  value that is only in a local survives a collection.

- **The operators:** `and`, `or` and `not`, the bitwise operators `&`, `|`,
  `~`, `<<` and `>>`, `break`, and `repeat ... until cond`. The logical
  operators are Lua's, with the short circuit: the right operand of `and` is
  only evaluated when the left one is true, and the right operand of `or` only
  when the left one is false. The bitwise operators work on the 32-bit
  integers only, and the count of a shift is taken modulo 32. Ten new
  opcodes: `JFALSY` (32), `JTRUTHY` (33), `POP1` (34), `NOT` (35), `BAND`
  (36), `BOR` (37), `BXOR` (38), `BNOT` (39), `SHL` (40) and `SHR` (41).
  `break` needs no opcode: the compiler keeps the jump slots of the open
  loops and patches them when the loop ends. Six words are now reserved —
  `and`, `or`, `not`, `repeat`, `until` and `break` — and a name that is one
  of them is `-54`.

- **The local list and the closures:** `local a, b = ...` declares several
  names, takes the values in order and pads with nil. A nested function reads
  the locals of the function that holds it: `CLOSURE` (58) copies up to four
  of them into an `HT-ENV` heap block when the function value is made, and
  `LGETU` (56) and `LSETU` (57) read and write the block. The frame keeps a
  hidden local for the environment, so the varargs and the operands move up
  three cells. The collector scans the block, so a captured value survives a
  collection. The copy is per closure; the sharing of one environment by
  sibling closures is the remaining gap.
- **The value stack:** the values of the VM moved from the Forth data stack to
  the profile's own stack, `l-vstk` (384 cells, `l-vsp` is the top). The
  value is the same three cells in the same order, with the tag on top, and
  the four helpers are `v-push`, `v-pop`, `v-peek` and `v-drop`. Nothing a
  program can see changed: the collector still runs at a statement boundary,
  where the stack is empty, and a run still leaves the Forth data stack at
  depth 0. The stack that is full is `-46`; with the 120-character input
  line and the 1,024-cell bytecode buffer a program cannot fill it yet, so
  the guard is a safety net for the batches that add frames.

- **The language batch:** the boolean literals, the semicolon between the
  statements, the `elseif` chain, the comparison of two strings and the
  `length()` call. These were the five gaps the archived host found; the
  device is the reference now, so they were closed here. The new opcode is
  `PUSHB` (31), which carries the flag of the boolean in one cell.
- **A collector for the native profile:** the heap of a session gave the room
  of a dropped table or a dropped string back only when the session ended.
  The profile now has the archived host prototype's mark and sweep with one
  change: the roots
  are known exactly, because the collector runs at a statement boundary, where
  the data stack is empty. The compiler emits a collection point after every
  statement (the opcode `COLLECT`, 30); the roots are the globals of the
  session and the string literals of the line that is running. The mark is
  precise — a string at its bytes, a table at its payload — so a table that is
  dropped and a deleted key are reclaimed, and what a table holds stays. The
  sweep walks the heap by address and merges the free blocks that follow each
  other. The collector runs when the heap is three quarters full and is **on
  by default**; `lila-gc off` and `lila-gc on` at the DeepForth prompt turn it
  off and on again, before a session. A line whose bytecode does not fit in
  the buffer is refused with `-37` (`LUAHEAP.md` §4.4).
- **The strings of the profile live in the heap:** the two fixed arenas — 500
  bytes for the literals of a session and 200 for the concatenations — are
  gone, and so are `-7` and `-11`. A string is a heap block whose payload is
  `[length][bytes...]`, so the value keeps the `(address length)` shape and
  the bytecode carries the address of the payload in one cell. A concatenation
  allocates a new block and copies the two operands into it; an operand that
  is not a string is refused with `-36`. The heap is emptied at the start of
  the next session.
- **Tables:** `{}` builds an empty table, `t[key]` reads it, `t[key] = value`
  writes it, assigning nil deletes the key, and `#` gives the border of a
  table or the length of a string. A key is a whole tagged value — a number,
  a string, a boolean, a table or a float — and a nil key is rejected. The
  tables live in a heap in the PSRAM of segment `0xB000` and grow with their
  content, so there is no entry limit any more; a session that exhausts the
  heap is told so with `-34`.
- **A heap for the profile:** the tables of a session live in a heap in the
  PSRAM of segment `0xB000` — 65,536 cells that the rest of the system does
  not use. The allocator is a bump pointer with a first-fit free list and the
  archived host prototype's four-cell block header. The access layer is plain
  Forth:
  `seg-base!` points ES at the segment and the kernel's `es@`/`es!` do the
  work, so the heap costs no kernel code (`LUAHEAP.md`).
- **String escapes:** the profile decodes the escape set of the archived host
  prototype: `\a \b \f \n \r \t \v`, the identity escapes `\\ \" \'`, one to
  three decimal digits, two hexadecimal digits, `\z` and `\u{...}` as UTF-8.
  A `\u` codepoint may be at most `0xFFFF`; an escape that is not in the set
  is rejected with `-4`.
- **Float datatype:** the profile has Lua 5.4's numeric tower. Integers and
  floats are distinct types, a mixed operation promotes to float, `/` and `^`
  always give a float, `//` and `%` keep the operand type, and an integer
  compares with a float by value. A float is an IEEE 754 single in the
  three-cell ABI under tag 5, printed with the kernel's `f.`. The kernel has
  to be an FPU image.
- **The compiler and the VM:** `lila/native/lila-native.fth` tokenizes, parses
  and compiles a Lua subset on Deep16, then runs the bytecode on a small VM.
  Values use the three-cell ABI with signed 32-bit number pairs,
  `(0xFFFF 0 2)`/`(0 0 2)` booleans, `(address length 3)` strings and
  zero-filled globals that read as nil. Out-of-range literals are rejected
  with `-22`; the test checks the `lua5.4` output and a depth-0 data stack.
- **The archived host prototype:** the whole language — functions, closures,
  `local`, metatables, the library, iteration — in Forth on gforth. It is
  archived in `archive/lila-host/` and is the design reference for the parts
  the device does not have yet.

## 8. Remaining next steps toward Lua parity

The order below is the one of `LILADEVFULL.md`, which is the plan of record
for the batches; it is dependency-driven, not just a wish list. The archived
host prototype (`archive/lila-host/`) has a working implementation of most of
these in Forth, so each one is a port rather than a design.

1. **The shared closure environment.** The local list and the closures are
   done, but the environment is copied when the closure is made, so two
   closures from one call do not share a write. A chain of heap cells that
   outlives the frame would fix it; it is a different design from the copy.
2. **The source text in the heap.** **Done** in B15: `l-src` (1,321 cells)
   and `l-code` (1,024 cells) are `HT-RAW` heap blocks. The tokenizer reads
   the heap and copies a token into `l-lbuf` only when a dictionary consumer
   (`compare`, `evaluate`, the escape decoder, `l-num`) needs it.
3. **A string library.** **Done for the easy calls** in the protected-call
   batch: `substr`, `string.upper`, `string.lower`, `string.rep`,
   `string.reverse`, `string.byte` and `string.char` are in. `string.find`,
   the Lua pattern engine and `string.gsub` are the larger ones, and they are
   a separate project.
4. **Metatables.** A large feature, and the archived host prototype's
   implementation is the
   reference.
5. **A `math` library.** `log` and `floor` are natives, and the `!lib`
   prelude adds `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`, `pi` and
   `random`. What is left is `math.type` and the trigonometry.

## 9. Out of scope for the tagged-value pass

The three-cell tagged-value implementation is complete for the profile.
`TYPEPLAN.md` covers the three-cell values, the mixed tables, the dynamically
retyped globals, the nil semantics, the booleans and the tables beyond the old
64-key limit. Lua parity work is a separate, much larger effort.
