# LILA native compiler and VM

`lila-native.fth` is a small on-device LILA compiler for DeepForth. It is a
session: it reads one line of Lua-subset source at a time, tokenizes and
parses it with recursive descent, emits bytecode into a dictionary buffer, and
runs that bytecode on a small VM. Every line is a program of its own, and the
state — the globals and the symbol table — carries from one line to the next.
No part of the user program is compiled by the host.

`LILATUTORIAL.md` at the root is the tutorial for the language; this file is
the reference for the profile.

Load the file into a booted DeepForth and type `lila`. The word prints
`Lila ready.` once and then reads source lines without a prompt; it echoes a
CR for the Return the user pressed — the BIOS stops at the Return without
echoing the newline, so the compiler does it itself:

```text
lila
Lila ready.
x = 3
print(x)
3
```

An empty line is not a quit: `!quit` ends the session, and `lila` starts a new
one without loading the compiler again. A line that ends in the middle of a
statement is not an error: the session asks for another line and tries the
whole pending source again, so a block can be spread over several lines:

```text
lila
Lila ready.
if x > 2 then
print("big")
end
big
```

The regression test does exactly that in the JS simulator and needs no host
Lua:

```sh
node --test tests/native-lila.test.js
```

It boots the segmented D16D image with the soft-float library, types the
compiler in, runs the fixture program, compares the output with what
`lua5.4` 5.4.8 prints, and asserts that the run leaves the data stack at
depth 0. The compiler takes about 31.4k dictionary cells after the kernel
boots, leaving about 5,794 free. The 128 global names live in a 1,924-cell raw
heap block, the global values in a 384-cell `HT-ENV` block, and the source and
bytecode in `HT-RAW` blocks; the collector marks them all. The editor slice is
loaded on demand with `s" edit" need`, not at boot.

## The session

The session prints `Lila ready.` once and then reads without a prompt.  A line
is dispatched by its first character:

- `!` starts a command;
- a digit starts a program line;
- anything else is LILA and runs at once.

The sigil is free because a LILA statement always starts with a name.

| command | what it does |
|---|---|
| `!run` | run the program buffer |
| `!run name` | load the text slice `name` and run it |
| `!list` | list the buffer with its line numbers |
| `!list name` | load the slice into the buffer and list it |
| `!load name` | read the slice into the buffer |
| `!save` | write the buffer back to the slice it came from |
| `!save name` | write the buffer into the slice `name` |
| `!rename from to` | rename a slice (at most 12 characters) |
| `!edit name` | the text editor (a placeholder until it is reworked) |
| `!renumber` | step the lines by 10 again |
| `!dir` | list the slices |
| `!new` | empty the program buffer |
| `!lib` | compile the always-`lila-lib` math/table prelude from the flash (no argument) |
| `!cancel` | drop the statement that is waiting for more lines |
| `!quit` | end the session |
| `!help` | the two lines of the table |

A numbered line goes into the program buffer instead of running: `10 x = 1`
inserts or replaces line 10, a line of just `10` deletes it, and the numbers
step by 10 so `15` fits between `10` and `20`.  `!run` feeds the buffer through
the same compiler as the prompt, so a program behaves like the same lines
typed at the console; an error names its line (`20 : LERR -9`).  A text slice holds
2,040 characters in LF-separated lines and may be a chain of slices; its lines
are numbered 10, 20, 30 in the listing and in the errors.

`!save` writes a TEXT slice through `slice-create`, `slice-name!`,
`slice-flush` and `dir-add`; `!rename` rewrites the name in the slice's header
and in its directory entry.  The token arrays live in the kernel's `slice-buf`
(2,048 cells, used only while a slice is read), which keeps their 1,344 cells
out of the dictionary.

## On the device

The sliced source is 115,921 characters, so it needs fifty-eight source
slices. It is registered in the config-flash catalog as the TEXT object
`lila`:

```sh
npm run flash:slices       # writes artifacts/image/slices.bin at 0x200000
```

After a power cycle, at the DeepForth prompt:

```text
s" lila" need
Loading lila

 ok
```

`need` finds the object in the master directory and calls `screen`, which
reads the slice chain one slice at a time into `slice-buf` and interprets it
line by line. The chain is forty-four slices long, but the loader has no
length cap and keeps no copy of the source in the dictionary, so the
compiler's text costs no dictionary cells. A board with an older boot loader
needs `npm run flash:tile` for the new loader.

The keyboard is already live at this point. The PS/2 reset/BAT/enable sequence
is a BIOS state machine started by `binit` and advanced by the console poll
points, so the session does not depend on `essentials`, `edit` or the BDOS
chapter having loaded; the `ps2` word just calls BIOS function 8 directly.

The dictionary and the data stack share one region in the D16SEG map. The old
loader reserved a 22,528-cell `text-buf` for the source text and took that
room out of the stack; the new loader keeps only the 2,048-cell `slice-buf` -
and the packed loader's own buffer is taken from the dictionary only when a
packed slice is actually loaded - so the gap between the dictionary and the
stack is 44,998 cells, where the old loader left 12,257 of them free and the
new one leaves 32,985. (The old figure was measured before the kernel grew
by 926 cells.) The old loader cannot load the compiler at all now:
its `text-buf` holds 22,528 characters and the source is 155,711. The stack
still holds thousands of cells - far more than the LILA VM needs - and the
cost is no longer paid by boards that never load the compiler.

`tests/native-lila-slice.test.js` runs that path in the simulator.

The alternative is `xmodem` over the serial console (load it first with
`s" edit" need`): send
`lila/native/lila-native.fth` as XMODEM-CRC and it is interpreted as it
arrives, which needs no reflashing but also keeps the received text in the
dictionary.

Packed slices (type 8) would halve the slice count, but the packed loader
`p-screen` loads one slice at a time and `included` cannot span a definition
across two calls. Packed sources are future work; see `lila/LILANATIVE.md`.

## Values

Values use the three-cell ABI from `archive/lila-host/value.fs`, `( value1 value2 tag )`:

| tag | kind | `value1` | `value2` |
|-----|------|----------|----------|
| 0 | nil | 0 | 0 |
| 1 | number | low 16 bits | high 16 bits |
| 2 | boolean | `0xFFFF` (true) or 0 (false) | 0 |
| 3 | string | address of the bytes | length |
| 4 | table | address of the table's slot block | 0 |
| 5 | float | low 16 bits | high 16 bits |
| 6 | function | address of the code block | 0 |

The values live in the profile's own stack, not on the Forth data stack. The
stack is `l-vstk`, 384 cells, and `l-vsp` is the index of its top. A value
is three cells with the tag on top, and the four helpers are:

| word | stack effect | what it does |
|------|--------------|--------------|
| `v-push` | `( v1 v2 tag -- )` | puts a value on the stack |
| `v-pop` | `( -- v1 v2 tag )` | takes the top value off |
| `v-peek` | `( -- v1 v2 tag )` | reads the top value without taking it |
| `v-drop` | `( -- )` | drops the top value |

The stack is empty at every statement boundary, which is where the collector
runs, but a call has a frame on it: the frame holds the locals and the
operands of the function that runs, and the frame chain is a root of the
collector as well. The Forth data stack keeps the compiler's own temporaries;
the collector does not run while a line is compiled, so nothing there has to
be marked. A stack that is full is `-46`:
the guard is in `v-push`, and the helpers refuse to take a value that is not
there.

Numbers are signed 32-bit two's-complement pairs with the high half on top, so
they are ordinary DeepForth doubles. Arithmetic uses `d+`, `d-`, `dnegate`,
`d=` and `d<`; multiplication multiplies the low halves with `um*` and folds
the cross products into the high half. A global is a three-cell slot that is
zero-filled at the start of a run, so an unassigned global reads as nil rather
than 0. Literals outside `0 .. 2147483647` are rejected with code `-22`, and
unary minus produces the signed negative.

Floats are IEEE 754 singles, split into low and high halves with the high half
on top — the order the kernel float words read, so the pair goes straight into
`f+`, `f-`, `f*`, `f/`, `f=`, `f<`, `flog`, `fexp` and `s>f`. The kernel has to
be an FPU image: the compiler only loads on a board that carries the soft-float
library.

Booleans print `true`/`false`, nil prints `nil`, strings print their bytes,
numbers print with `0 d.r` and floats print with `f.`, so the output of the
first four matches Lua's `print`. A float prints as `1.5000 `, with four
decimals and a trailing space, not Lua's `1.5`. A table prints as `<table>`,
where Lua prints its address. Conditions use Lua truthiness: only nil and
false are falsy, so `if 0 then` runs. Arithmetic and comparison reject a
non-numeric operand with code `-26`.

**`true` and `false` are literals**: they are the booleans, not names, so
`x = true` assigns the boolean true and `print(false)` prints `false`. A
literal is not a name, so `true = 1` is rejected with `-21`. Two booleans
compare with `==` and `~=`, as in Lua; the ordering comparisons are not
defined for them and are rejected with `-26`.

A string is a block in the heap whose payload is `[length][bytes...]`, so the
value carries the address of the bytes and their length. The kernel's `type`
reads the dictionary and cannot print a string in another segment, so the
profile prints the bytes itself, one at a time. The concatenation `..` needs
two strings, as the archived host prototype did: anything else is `-36`.

A table is two heap blocks: a payload of `[capacity][slots][count][flags]`
and an array of slots, and the value carries the address of the payload. A
slot is seven cells: the key's three cells, the value's three cells, and an
occupied flag. The key is a whole tagged value — a number, a string, a
boolean, a table or a float — and two keys match when their tags and their
payloads are equal. A table or a float therefore matches by its payload,
which gives tables identity semantics, as in Lua. A nil key is rejected with
`-30`.

A function is a block in the heap whose payload is
`[locals][parameters][cells][code...]`, and the value carries the address of
the payload. Two functions are equal when their blocks are the same, so a
function compared with itself is true and two functions of the same source
are not. A function prints as `<function>`. The body of a function is
compiled into the tail of the line buffer and copied into the block when the
body ends, so the code of a function costs the line no room of its own.

## Supported subset

Supported today:

- global variables and assignment
- decimal integer and float literals, unary minus
- the boolean literals `true` and `false`
- string literals with the escape set of the archived host prototype: `\a \b \f \n \r
  \t \v \\ \" \' \ddd \xXX \z \u{...}`. A `\u` code point is at most
  `0xFFFF`; an escape that is not in the set is `-4`
- `+`, `-`, `*`, `/`, `//`, `%`, `^`, `==`, `~=`, `<`, `>`, `<=`, `>=`, `..`.
  `=` is the assignment sign here, not a comparison: the archived host
  prototype accepted `=` for both, this profile needs `==`, and
  `if x = 1 then` is a parse error (`-14`)
- `and`, `or` and `not`, with Lua's truthiness and the short circuit: the
  right operand of `and` is only evaluated when the left one is true, and the
  right operand of `or` only when the left one is false. `a and b` is `a` when
  `a` is falsy and `b` otherwise; `a or b` is `a` when `a` is truthy. `not`
  gives a boolean
- the bitwise operators `&`, `|`, `~`, `<<` and `>>`, on the 32-bit integers
  only: a float or a string operand is `-26`. The shift count is taken modulo
  32, so a shift by 33 is a shift by 1 and a shift by -1 is a shift by 31, and
  the result wraps around the 32 bits
- parentheses; `..` is right-associative, `^` is right-associative and binds
  tighter than the unary minus
- the Lua 5.4 numeric tower: `+`, `-` and `*` keep the operand type, `/` and
  `^` always give a float, `//` and `%` keep the operand type, and an integer
  and a float compare by value
- two strings compare by their bytes, as in Lua: the order is the order of
  the bytes, and a prefix is the smaller string
- two booleans compare with `==` and `~=`; the ordering comparisons are not
  defined for them
- `print(...)` with comma-separated expressions (tab separated, one line)
- the base library: `type(x)`, `tostring(x)`, `tonumber(s)`, `error(x)`,
  `assert(v [, msg])`, `floor(x)`, the internal `_isfloat(x)`, `_byte(s [, i])`
  and `_char(n, ...)`, plus `log(x)` (natural logarithm, float) and
  `substr(s, i [, j])` (the Lua `string.sub` range), as ordinary globals;
  `error` and `assert` throw `-61`
- `pcall(f, ...)` as a special form: it returns `true` plus the results, or
  `false` plus the numeric error code; `error` and `assert` print nothing
  while a protected call is active, and the frames nest eight deep. `pcall`
  is not a function value, so `f = pcall` is not supported
- the optional prelude, loaded with `!lib`: `abs`, `min`, `max`, `sqrt`,
  `exp`, `ceil`, `pi`, `insert`, `remove`, `concat`, and the tables `math`
  (with `abs`, `min`, `max`, `log`, `sqrt`, `exp`, `floor`, `ceil`, `pi`,
  `random`), `string` (with `sub`, `upper`, `lower`, `rep`, `reverse`, `byte`
  and `char`) and `table` (with `insert`, `remove`, `concat`), plus
  float-aware `tostring` and `tonumber` (`1.5000`, `1.0000e6`,
  `tonumber("1.5")`). `math.random()` gives a float in `[0, 1)`,
  `math.random(m)` an integer in `1..m` and `math.random(m, n)` one in
  `m..n`. The sequence is a deterministic 15-bit LCG seeded with 12345.
  `!lib` takes no argument and always loads `lila-lib`. A fresh session uses
  the precompiled `lila-heap` snapshot; later sessions compile the three
  source slices and print a dot per line.
- dot syntax: `a.b` is `a["b"]`, `t.a.b = v` writes a nested field and
  `t.f(2)` calls a field; a field name must be a bare name, so `t.1` and a
  trailing `t.` are `-20`. The prelude tables are reached as `math.abs` and
  `string.sub`, and the bracket form still works
- far memory and the Forth FFI: `far(seg, off)`, `peek(a)`, `poke(a, v)`,
  `ptr(x)`, `forth("name", args...)` and `flasterr()`. Memory is
  word-addressed and every access restores ES; the calls are unsandboxed.
  `forth` returns the word's whole stack effect as a group and turns a
  Forth throw into `-60`
- `function name(...) ... end`, `local function name(...) ... end` and the
  anonymous function `function(...) ... end` as a value. A function is a
  first-class value: it can be stored, passed, returned and compared with
  `==`, and the identity is its code block and its environment. The name of a
  function statement is a global, as in Lua. The parenthesis has to follow
  the name directly: `f(1)`, not `f (1)`
- `local x = expr`, `local x`, and the list `local a, b = ...`. The values
  are evaluated before the names become visible, so `local x = x + 1` reads
  the outer `x`; a missing value is nil and a group at the end expands. A
  block opens a scope, and the locals of a block die with it
- closures: a nested function reads the locals of the function that holds it.
  `CLOSURE` copies the captured values into an `HT-ENV` heap block when the
  function value is made, and `LGETU` / `LSETU` read and write it. The copy
  is per closure, the search covers the immediate parent, and at most four
  names are captured (`-45`)
- `return expr, expr`, anywhere in a function, including inside a block. A
  function without a `return` gives no values, so it is nil in a single-value
  context and an empty group in a multi-value context. A `return` outside a
  function is `-42`
- the multiple values: `return a, b` gives two values, a call in a
  single-value context keeps its first value, and the last expression of a
  value list keeps all of its values
- the multiple assignment: `a, b = 1, 2`, `t[1], x = 10, 20`. The targets may
  mix names, locals and indexed places, every target's table and key are
  evaluated before any store, a target that gets no value is nil and the
  extra values are dropped. An indexed place may be nested, at any depth:
  `t[a][b] = v` reads `t[a]` first. A target list that starts with `local`
  is `-13`
- the varargs: `function f(a, ...)` takes the arguments beyond `a` as a
  group. `...` is the first vararg in a single-value context and the whole
  group in a multi-value context; `return ...` returns them and `f(...)`
  passes them on. `select("#", ...)` is their number and `select(n, ...)` is
  the group from the n-th on, with a negative `n` counting from the end. An
  index of `0` is `-48`, and `...` outside a vararg function is `-47`
- `if ... then ... elseif ... then ... else ... end`: the first arm whose
  test is true runs, and the others do not
- `while ... do ... end`
- `repeat ... until cond`: the body runs at least once, and the loop ends when
  the condition is true
- `for i = a, b do ... end` and `for i = a, b, s do ... end`: the bounds and the
  step are evaluated once, the loop is inclusive, and the control variable is
  a local of the loop body. A float bound is `-51` and a step of zero is `-52`
- `break` leaves the innermost loop. A `break` outside a loop is `-43`
- the generic `for`: `for k, v in pairs(t) do ... end` and
  `for i, v in ipairs(t) do ... end`. The expression list gives the
  iterator, the state and the first control; the loop calls the iterator and
  ends when its first result is nil. The loop variables are locals of the
  body and are gone after the loop. A generic `for` without `in` is `-56`
- the natives `next`, `pairs`, `ipairs` and `nexti`: they are function
  values, so they can be passed around, and a global or a local of the name
  shadows one. `next` on a value that is not a table is `-49`, and a key
  that is not in the table is `-50`
- `do ... end`
- a semicolon separates the statements of a line. It is optional: the
  statements of a line may follow each other without one, and an empty
  statement (`;;`) is not an error
- tables: `{}` builds an empty table, `t[key]` reads it (nil when the key is
  missing), `t[key] = value` writes it, and assigning nil deletes the key.
  The key is a whole expression, and the index may be chained: `t[a][b]`
- table constructors with contents: `{1, 2, 3}` fills the array part,
  `{name = "x"}` sets a string key, the two may be mixed, a trailing comma
  is allowed, and the last field may give several values (`{1, f()}` appends
  them). A bracketed key, `{[k] = v}`, is not supported
- `#` on a string gives its length, and `#` on a table gives its *border* —
  the largest `n` for which the keys `1..n` are all present, as the archived
  host prototype answered. It is not the count of the entries.
- `length(x)` is the same as `#x`: the length of a string and the border of a
  table. The name is only a call when a `(` follows it, so a global named
  `length` is still a global
- `--` comments to the end of the line

Everything else is rejected with a negative code rather than given a new
meaning. In particular this profile has no libraries. A bracketed key in a
constructor (`{[k] = v}`) is rejected with `-9`. Arithmetic
rejects a non-numeric operand with `-26`, and a comparison rejects an operand
that is neither a number nor a string with `-26`; only `..` concatenates, and
it needs two strings — anything else is `-36`, as the archived host prototype
did.

The words `and`, `or`, `not`, `repeat`, `until`, `break` and `for` are
reserved: a name that is one of them is `-54`, and so is an assignment to one.
`function`, `local` and `return` are keywords now: they are not names, and a
name that is one of them is `-54` as well.

The control variable of a numeric `for` is the counter of the loop: a body
that changes it moves the loop, and the next iteration counts from the new
value. Lua keeps a counter of its own and only copies the value into the
variable, so a change of the variable does not move the loop there. The
archived host prototype behaves like the device, and the device follows the
host.

## Bytecode

Operands follow the opcode inline. `PUSH` and `PUSHF` store the low cell then
the high cell; `LOAD`, `STORE` and `PUSHS` store one cell; `PUSHB` stores one
cell, the flag of the boolean; `JMP`, `JZ`, `JFALSY` and `JTRUTHY` store an
absolute target; `CALL` stores the number of the arguments and then the keep
flag; `RET` stores the number of the results; `LGET` and `LSET` store the
slot of the local; `FUNC` stores the address of the code block and the native
id; `FORCHK` stores the target of the end of the loop and the slot of the
control variable; `FORSTEP` stores the target, the first slot, the count of
the loop variables and the slot of the control; `PRINTA` stores the number of
the values already printed;
`ASSIGN` stores the number of the targets, the size of the descriptor region,
the number of the fixed values and the count of the last group; `SELECT`
stores the form; `CLOSURE` stores the code block, the count of the captured
names and four slots; `PCALL` stores the argument count and the keep flag.
Every other opcode has no operand.

| op | word | op | word |
|----|------|----|------|
| 0 | `PUSH` | 13 | `JMP` |
| 1 | `LOAD` | 14 | `JZ` |
| 2 | `STORE` | 15 | `PRINT` |
| 3 | `ADD` | 16 | `TAB` |
| 4 | `SUB` | 17 | `EOL` |
| 5 | `MUL` | 18 | `PUSHS` |
| 6 | `DIV` | 19 | `CONCAT` |
| 7 | `NE` | 20 | `HALT` |
| 8 | `EQ` | 21 | `NEG` |
| 9 | `GE` | 22 | `PUSHF` |
| 10 | `LT` | 23 | `POW` |
| 11 | `LE` | 24 | `IDIV` |
| 12 | `GT` | 25 | `MOD` |
| 26 | `TNEW` | 27 | `TGET` |
| 28 | `TSET` | 29 | `LEN` |
| 30 | `COLLECT` | 31 | `PUSHB` |
| 32 | `JFALSY` | 33 | `JTRUTHY` |
| 34 | `POP1` | 35 | `NOT` |
| 36 | `BAND` | 37 | `BOR` |
| 38 | `BXOR` | 39 | `BNOT` |
| 40 | `SHL` | 41 | `SHR` |
| 42 | `CALL` | 43 | `RET` |
| 44 | `LGET` | 45 | `LSET` |
| 46 | `FUNC` | 47 | `FORCHK` |
| 48 | `ONE` | 49 | `PRINTA` |
| 50 | `ASSIGN` | 51 | `VARARGS` |
| 52 | `VARARG1` | 53 | `SELECT` |
| 54 | `FORSTEP` | 55 | `TPACK` |
| 56 | `LGETU` | 57 | `LSETU` |
| 58 | `CLOSURE` | 59 | `PCALL` |

`TNEW` pushes a new table, `TGET` reads one, `TSET` writes one and `LEN`
answers the length of a string or the border of a table. `COLLECT` is the
collection point: the compiler emits one after every statement, and the
collector runs there if the flag is on. `PUSHB` pushes a boolean. None of
them has an operand, except `PUSHB`, which carries the flag.

`JFALSY` and `JTRUTHY` are the short-circuit jumps: they look at the top
value without taking it off the stack, and they keep it, so the value is the
result of the expression. `POP1` drops the top value, and it is what the
short circuit drops when the left operand decides. `NOT` pushes the boolean
that is the negation of the truth of the top value. `BAND`, `BOR` and `BXOR`
are the bitwise operators of two integers, `BNOT` the complement of one, and
`SHL` and `SHR` the shifts; the count of a shift is the low half of the right
operand masked with 31.

`CALL` runs a function: it takes the function value off the stack, builds the
frame of the call and jumps into the code block. The keep flag says what to do
with the results: 0 drops them, which is what a call in a statement wants, 1
keeps the first one, which is what a call in an expression wants, and 2 keeps
all of them, which is what a call in a value list wants. A negative argument
count says that the last argument is a group of values: the fixed count is
`-n-1` and the group's count is in `l-nres`. `RET`
comes back: it moves the results down to the base of the frame and gives the
caller its stack back; a negative operand says that the last result is a
group. `LGET` pushes a local of the frame and `LSET` stores
one; a slot of 32 or more means "store nil", which is how a `local x` without
a value is compiled. `FUNC` pushes a function value, whose payload is the
address of the code block. `CLOSURE` does the same and also copies the
captured locals into an environment block; `LGETU` and `LSETU` address that
block instead of the frame. `FORCHK` checks a numeric `for`: it reads the
control variable, the limit and the step out of the frame, refuses a bound or
a step that is not a number (`-51`) and a step of zero (`-52`), and jumps to
the end of the loop when the control variable has passed the limit. `PCALL` is
the protected call: its operands are the argument count and the keep flag, as
`CALL` has them. It saves the caller's continuation, frame, code block and
heap flag, then calls; a normal return inserts `true` before the results, and a
throw drops the protected frame and resumes the caller with `false` and the
code.

`ONE` cuts the last group of values down to its first one (nil when the group
is empty). `PRINTA` prints every value of the last group, with a tab between
them; its operand is the number of the values that came before, so the group
gets a tab of its own unless it comes first. `ASSIGN` pops the descriptors and
the values of a multiple assignment and fills the targets. `VARARGS` pushes
the whole vararg area of the frame as a group and `VARARG1` pushes its first
value. `SELECT` implements `select`: form 0 reads the index and form 1 pushes
the count.

The frame of a call lives on the value stack, so a call takes the room of its
locals, its varargs and its operands out of the same 384 cells as everything
else. The header of a frame is six cells — the place to come back to, the base
of the code, the flag of the frame, the base of the frame of the
caller, the number of the locals and the number of the varargs. The locals
follow it, three cells each, then the hidden local that holds the environment
block of a closure, then the varargs. A frame that does not fit
is `-46`. The flag has four parts: the code is in the heap, the keep mode of
the call (0, 1 or 2), and the frame is the top level.

The top level has a frame as well, because the control variable of a numeric
`for` is a local: the console builds one when a line runs, and its locals are
the control variables of the loops of the line. The collector does not walk
the code of that frame as a code block — it is in the line buffer, not in the
heap — and walks the code of the line instead.

## Limits

| area | limit |
|------|-------|
| source text | 1,200 characters per pending statement, input lines up to 120 |
| tokens | 400 |
| global names | 128 (in the heap) |
| length of a name | 15 characters |
| local names alive at once | 32 (the pool of the names is shared by the nested functions) |
| scopes open at once | 32 |
| nested functions | 8 |
| captured names of a closure | 4 |
| bytecode | 1024 cells |
| values on the stack | 128 (384 cells, three cells a value) |
| program lines | 128 lines, 2,296 cells (one text slice) |
| frames of the calls | on the same stack: a frame takes its locals and its varargs, three cells each, and its operands |
| strings | the heap of segment `0xB000` |
| tables | the heap of segment `0xB000` (about 960 tables) |
| table entries | as many as the heap holds |
| float quotient | a signed 16-bit cell |
| `\u` code point | `0xFFFF` |

The global names and the globals themselves live as long as the session does: a
string assigned on one line is still there on the next. The strings live in the
heap, and the heap is emptied at the start of every session. Inside a session
the collector reclaims what nothing points at: it runs at a statement
boundary, where the value stack is empty, when the heap is three quarters full.
A session that keeps concatenating therefore gets its memory back, until the
live data alone does not fit: then it exhausts the heap and gets `-34`.

The tables live in the same heap: a table starts
with eight slots and doubles them when three quarters of them are taken, so
it grows until the memory runs out. A table that is dropped keeps its block
until the next collection, so a session that creates hundreds of tables may
still exhaust the heap between two collections and get `-34`. A
board without RAM in that segment cannot have tables or strings at all: the
session reports `-35` and does not start. A new `lila` call starts a new
session with an empty heap and nil globals.

The collector is on by default and can be turned off at the DeepForth prompt,
before a session:

```text
> lila-gc off      the heap grows, nothing is reclaimed
> lila-gc on       the collector runs between the statements
```

`lila-gc true` and `lila-gc false` work as well; `on` and `off` are the
profile's own words, the kernel has only `true` and `false`.

Three more numbers of the profile are variables, so that the tests can make a
boundary happen at a chosen moment:

```text
> l-gcthresh @ .    the cells in use that make the collector run (49152)
> l-gcgrow @ .      the cells the heap must grow by since the last run (16384)
> l-cblimit @ .     the room of the line buffer (1024)
```

The first two are the two numbers of the collector, and the third is the room
that the bytecode of a line may take. The body of a function is compiled into
the tail of that room, so a body that does not fit is `-37`; the room cannot
be raised above 1024, which is the size of the buffer itself.

## Error codes

`lila` catches a failure, prints `LERR <code>`, and goes on with the next
line. `-23` is not a failure: it means the line ended in the middle of a
statement, and the session waits for the next line.

| code | meaning |
|------|---------|
| -1 | source too long |
| -2 | too many tokens |
| -3 | newline inside a string |
| -4 | invalid escape sequence |
| -5 | unterminated string |
| -6 | too many global names |
| -7 | (gone: the strings live in the heap) |
| -8 | expression expected (superseded by -23) |
| -9 | unexpected token where a value or `(` was expected |
| -10 | expected `)` after a parenthesized expression |
| -11 | (gone: the concatenations live in the heap) |
| -12 | expected a statement (superseded by -23) |
| -13 | a statement must start with a name |
| -14 | expected `then` in `if` |
| -15 | expected `end` after `if` |
| -16 | expected `do` in `while` |
| -17 | expected `end` after `while` |
| -18 | expected `end` after `do` |
| -19 | expected `(` after `print` |
| -20 | expected `)` or an operator after an expression |
| -21 | expected `=` in an assignment; a literal is not a name |
| -22 | integer literal outside the signed 32-bit range |
| -23 | the source ended in the middle of a statement |
| -24 | division by zero |
| -25 | the quotient does not fit in a signed cell |
| -26 | an operand that is not a number (and not a string, in a comparison) |
| -27 | expected `}` after `{` |
| -28 | expected `]` after the key |
| -29 | the value is not a table |
| -30 | the table index is nil |
| -31 | (gone: the tables grow) |
| -32 | (gone: the tables live in the heap) |
| -33 | `#` needs a string or a table |
| -34 | the heap is full |
| -35 | no RAM in the heap segment |
| -36 | `..` needs two strings |
| -37 | the bytecode of the line does not fit in the buffer |
| -38 | expected `(` after the name of a function or of a call |
| -39 | expected `)` after the parameters or after the arguments |
| -40 | expected `end` after the body of a function |
| -41 | the value that is called is not a function |
| -42 | `return` outside a function |
| -43 | `break` outside a loop |
| -44 | `local` outside a function |
| -45 | too many locals, too many scopes or too deep a nesting of functions |
| -46 | the value stack is full (or a handler asked for a value that is not there) |
| -47 | `...` outside a vararg function |
| -48 | `select`: the index is zero, or counts past the end |
| -49 | `next`: the value is not a table |
| -50 | `next`: the key is not in the table |
| -51 | `for`: the bounds or the step are not numbers |
| -52 | `for`: the step is zero |
| -54 | a reserved word cannot be a name |
| -55 | expected `until` after a `repeat` body |
| -56 | expected `in` after the names of a generic `for` |
| -57 | the program buffer is full |
| -58 | a far address is out of range |
| -60 | a Forth word called by `forth` threw |
| -61 | `error`, or `assert` on a false or nil value |

## Verified

`tests/native-lila.test.js` covers compilation, the 32-bit payload in
arithmetic, comparisons and printing, the float profile, the table profile,
the boolean literals, the semicolon, the elseif chain, the string comparison,
`length()`, nil for an unassigned global, Lua truthiness for 0, the rejection
cases above, the state carrying from one line to the next, a block spread over
several lines, a deep expression and a long concatenation (the two that keep
the most values alive at once), and the depth-0 assertion.
It also covers the operators: the short circuit of `and` and `or` (a
division by zero in the unused operand is not evaluated), `not` on every
tag, the bitwise operators and the shifts on the 32-bit boundary, `break` in
a `while`, in a `repeat` and in a nested `if`, `repeat ... until`, the
reserved words as names (`-54`), a `break` outside a loop (`-43`) and a
`repeat` without an `until` (`-55`).
It covers the functions as well: a function that returns a value and one
that returns nothing, the recursion, a function in a table and as an
argument, the identity of a function (`g == g` is true and `g == h` is
false), the anonymous function, the local function, a function that returns
a function, a global that a function sees and a function that writes one, a
local that shadows a global and a local that shadows another local, a local
that dies with its block, `local x = x + 1` reading the outer `x`, an
assigned parameter, a call with too few and with too many arguments, the
missing argument that is nil, and the errors: a `local` outside a function
(`-44`), a `return` outside a function (`-42`), a call of a value that is
not a function (`-41`) and a body that does not fit in the room of the
buffer (`-37`). It covers the collector inside a function as well: the
function value that is only in a local survives a collection, and the
condition of a `repeat` sees a local of its body.
It covers the numeric `for` as well: the two forms, the negative step, the
break, the empty body, the control variable that is a local and is gone
after the loop, the bounds and the step that are names or calls, the nested
loops, the loops inside the other loops and the loop of a thousand turns,
and the errors: a float bound (`-51`), a step of zero (`-52`), the missing
`=` (`-21`), the missing `,` (`-39`), the missing `do` (`-16`) and `for` as a
name (`-54`).
It covers the multiple values as well: the two values of a call, the swap,
the two calls, the mixed target list, the target that gets nil, the indexed
targets, the old key, the varargs, `select("#", ...)`, the negative index,
the index past the end, the varargs returned and passed on, the function
without a `return` and the empty `print`, and the errors: `...` outside a
vararg function (`-47`), `select` with an index of zero (`-48`), a negative
index past the start (`-48`) and the `local` list that is not implemented
(`-13`).
It covers the globals as well: sixty-four globals in one session, and the
limit is `-6`. It covers the nested assignment too: two and three
levels, string keys, the key that is the value before the store, a mixed
target list, a group as the value, a missing intermediate table (`-29`) and
a call of the element. It covers the generic `for`: `pairs` and `ipairs`,
 a hole, an empty table, one loop variable, `break`, nested loops, the
 natives as values, and the errors `-49`, `-50` and `-56`. It covers the
 table constructors: the array and record parts, a mixed constructor, a
 trailing comma, a nested constructor, a call as the last value (and as the
 only one), and a constructor in a function. It covers the environment: the ! commands, the numbered lines, the errors
 with their line, `!save` and `!load`, `!rename`, `!renumber` and the `!edit`
 placeholder.
`tests/native-lila-slice.test.js`
repeats the program, the float profile, the table profile and the depth check
with the compiler loaded from the config flash.
`tests/native-lila-heap.test.js` covers the heap: the growth of a table, the
alloc, free, reuse and split of a block, the float path through the heap, the
FPU with a stray ES, the depth, the console, the full heap (`-34`), the
strings of a session, the strings as table keys, the refusal of a
concatenation that is not between two strings (`-36`) and the full heap with a
string in it. It covers the collector as well: a block that nothing points at
comes back, a table that is still in use stays, what a table holds stays, a
dropped table is reclaimed, every free block stays on the free list, two free
blocks that follow each other are merged into one, the flag turns the collector
off, and the collector runs between the statements of a line — the loop that
grows a string fifty times over runs with the collector on and reports `-34`
with it off. It covers the collector and the frames as well: a function
value that is only in a local of a frame survives a collection, and a
function value that nothing points at is given back.
`tests/native-lila-noram.test.js` covers the board without RAM in the heap
segment (`-35`).
