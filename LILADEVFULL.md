# LILADEVFULL — the plan for the full LILA language on the device

Status: plan of record, 30 Nov 2026; refreshed at the buffer/editor batch,
5 Dec 2026. The on-device profile
(`lila/native/lila-native.fth`) is the reference implementation of LILA; the
gforth host prototype in `archive/lila-host/` is the design reference for the
parts the device does not have yet, not a second implementation to maintain.

This note plans the work that closes the remaining language gaps of the
profile: the functions, the locals, the loops, the logical and bitwise
operators, the varargs, the multiple values, the iteration over a table, the
table constructors with contents and the nested assignment. It fixes the
design decisions the batches share, the order the batches run in, what each
batch costs and what proves it done.

Companions: `LUAPARITY.md` (the gap audit against Lua 5.4 — its §8 lists the
same work in a coarser order), `lila/native/README.md` (the short reference
for the profile), `lila/LILANATIVE.md` (how the compiler and the VM work),
`LUAHEAP.md` (the heap and the collector), `TYPEPLAN.md` (the value ABI),
`LILASTATUS` (the measurements and the batch history) and
`archive/lila-host/README.md` (the semantics of the parts the device lacks).

## 1. The request

The request lists fifteen entries. Three were already on the device (the
language batch of 30 Nov 2026, `1d31a87`); B1–B7 closed the rest, and B8–B13
then closed the library, the session and the heap work around them.

| # | entry | state | the batch that closed it |
|---|-------|-------|---------------------------|
| 1 | functions | **done** | B3 |
| 2 | `local` | **done** | B3 |
| 3 | `elseif` | **done** (`1d31a87`) | — |
| 4 | `for` | **done** | B4 |
| 5 | `repeat` | **done** | B2 |
| 6 | `break` | **done** | B2 |
| 7 | `and` / `or` / `not` | **done** | B2 |
| 8 | the bitwise operators | **done** | B2 |
| 9 | varargs | **done** | B5 |
| 10 | multiple values | **done** | B5 |
| 11 | iteration over a table | **done** | B6 |
| 12 | string comparison | **done** (`1d31a87`) | — |
| 13 | `length()` | **done** (`1d31a87`) | — |
| 14 | table constructors with contents | **done** | B7 |
| 15 | nested assignment | **done** | B5c |

Three things come with the entries and are named here so that they are not
lost in the batches: `return` (a function without it), the native functions
`next`, `pairs`, `ipairs` and `select`, and the generic `for ... in` loop
that the iteration runs on.

## 2. Where the profile stands

### 2.1 The facts the plan rests on

Measured at the library batch (the figures move with the kernel; each batch
refreshes them):

- the compiler is `lila/native/lila-native.fth`: 4,875 lines, 162,060
  characters, 58 source slices (52–109), 31,387 dictionary cells;
- 60 opcodes (0–59), 3-cell values `(value1 value2 tag)`, the tags nil 0,
  number 1, boolean 2, string 3, table 4, float 5, function 6;
- the bytecode of one line is 1,024 cells in `l-code`; the session has 128
  global names and 128 three-cell global slots (the slots live in an `HT-ENV`
  heap block now);
- the heap is 65,536 cells in the PSRAM segment `0xB000`; the collector is
  precise and runs at a statement boundary;
- **the VM's value stack is the profile's own stack** — `l-vstk` holds 1,024
  cells, `l-vsp` is the top, and a value sits there in
  `(value1 value2 tag)` order;
- the error codes run from -1 to -61, and the one of the library batch is
  -61 (`error` and `assert`);
- 5,794 dictionary cells are free after `s" lila" need`; the image is 113
  slices of the 512 the config flash holds (115 with the DICT snapshot); the
  four LILA suites are green.

### 2.2 What is missing, and why the order is not free

When this plan was written the profile had no iterator; the calls, the locals
and the `return` arrived with B3 and the numeric `for` with B4. Three
things stood in the way of the naive order:

1. **The collector's premise dies with the first call.** The collector is
   precise because it runs at a statement boundary, where the data stack is
   empty — so the roots are the globals, the string literals of the line and
   nothing else. A call breaks that: in `print(f(1), g(2))` the pending
   arguments of `print` sit on the data stack while `f` runs, and the kernel
   has no `sp@` (`lila/VIOLATIONS.md`), so the collector cannot see them and
   would reclaim a string that is still live. The profile therefore needs its
   own value stack before it needs its first function.
2. **The value stack is a rewrite of every handler.** The arithmetic, the
   comparison, the tables and the strings all take their operands off the
   data stack today. Doing that rewrite once, before the new features land,
   is cheaper than doing it twice — once for the old handlers and once for the
   new ones.
3. **The numeric `for` needs `local`.** The control variable of a `for` is a
   local of the loop body, so the numeric `for` cannot land before the
   locals do.

The order that follows is B1 (the value stack), B2 (the operators, `break`,
`repeat`), B3 (the functions, `local`, `return`), B4 (the numeric `for`),
B5 (the multiple values and the varargs), B6 (the iteration over a table),
B7 (the table constructors and the nested assignment), B8 (the local list and the closures)
as the optional extra that the request does not ask for.

## 3. The decisions every batch rests on

### D1 — The value stack leaves the Forth data stack

The profile gets its own value stack in the dictionary:

```
create l-vstk 1024 allot     \ 1,024 cells: 341 values
variable l-vsp drop          \ the index of the top of the stack
variable l-fp drop           \ the base of the current frame, 0 at the top level
```

Every value lives in three cells, so a value stack of 1,024 cells holds 341
values and a frame. The stack grows up, like the dictionary. The VM's
handlers stop using the data stack for values; the compiler keeps using it
for its own temporaries, which is safe because the collector never runs
while a line is being compiled.

Why this is the foundation and not a nicety:

- the collector can mark the value stack exactly, so the pending operands of
  a caller stay alive across a call;
- the call depth and the stack use become bounded and known, which the
  kernel's stack cannot give (there is no `sp@`);
- the frames have a home that the collector can walk.

The cost is 1,024 dictionary cells plus the churn in every handler, and the
loss of the Forth stack's free space. The size is a choice: 1,024 cells
allows about 60 nested calls with four locals each, and 2,048 would allow
twice that at the price of another 1,024 of the 18,702 free cells. The plan
takes 1,024 and keeps the limit visible as the error -46.

### D2 — The code of a function body lives in the heap

A function body has to outlive the line that defines it, and the line buffer
(`l-code`, 1,024 cells) is reused by the next line. The body therefore goes
into the heap as a code block, a new block type:

```
4 constant HT-CODE
```

The payload of a code block is `[cells][opcode and operand cells...]`, and
the function value carries its address.

The emitter is not retargeted at the heap. The body is compiled into the
tail of the line buffer, exactly as the top-level code is compiled into its
head, and is copied into the heap block when the body ends; the write pointer
goes back to where the body started. Two consequences:

- the jump targets inside a body are indices into `l-code`, so the copy
  rebases them: the pass that copies the body walks it with `l-opsz` and
  subtracts the body's start from the operand of every `JMP` and `JZ`;
- the line buffer holds the bodies of the functions that are being compiled,
  so a body is capped at about 1,000 cells (-37) while the nesting chain
  that is being compiled has to fit in the buffer as well. A later batch may
  retarget the emitter at the heap to lift the cap; the plan does not
  promise it.

The VM executes a body out of the heap, so the fetch has two cases: the code
of the top level is in the dictionary and is read with `@`, the code of a body
is in the heap and is read with `hget` (which points ES at the segment and
puts it back). The VM keeps the base of the current code in `l-cb` and a flag
in `l-chheap?` that says which of the two it is:

```
: c-fetch ( off -- x )
  l-chheap? @ if l-cb @ swap + hget else l-cb @ + @ then ;
```

The ES juggling is the riskiest part of the plan (§6). The heap words always
put ES back at the I/O window before they return, because the console and
the FPU far-return stubs break when ES points at the heap.

### D3 — The frame

A frame is a region of the value stack. Its header is six cells:

| cell | holds |
|------|-------|
| 0 | the return pc: the offset in the caller's code |
| 1 | the base of the code that is running: the payload of the code block, or the line buffer |
| 2 | the flag of the frame: bit 0 says that the code is in the heap, bits 1–2 are the keep mode of the call (0 drop, 1 keep the first value, 2 keep all), bit 3 says that the frame is the top level |
| 3 | the base of the caller's frame, -1 at the top level |
| 4 | the number of the locals of this frame |
| 5 | the number of the varargs of this frame (B5) |

The locals follow the header, three cells each, then the vararg values, three
cells each. The operands of the current expression are pushed above them. The
operand base of a frame is its base plus 6 plus 3 times the number of its
locals, plus the vararg area.

The top level has a frame as well since B4: the control variable of a
numeric `for` is a local of the loop body, and a local lives in the frame
of the function that holds it, so the console needs a frame of its own. Its
flag says that the frame is the top level, so the collector does not walk
its code as a code block — it walks the code of the line with `gc-mark-code`
instead, which is where the string literals and the functions of the line
are marked.

The call protocol:

```
OP-CALL n keep
```

The stack holds the callee and then the `n` arguments. A negative `n` means
that the last argument is a group of values: the number of the fixed
arguments is `-n-1`, and the count of the group is in `l-nres` (B5). The
handler takes the callee off the stack and checks that it is a function
(-41); it takes the arguments off; it copies the arguments beyond the
declared parameters into the vararg area; it builds the frame at the current
top of the value stack (the header, the arguments as the first locals, the
other locals zeroed, the varargs, the count); it sets `l-cb` to the code
block, `l-pc` to 0 and `l-fp` to the new frame. When the frame does not fit
in the value stack the call is -46.

The return protocol:

```
OP-RET n
```

The `n` values are on the top of the stack. A negative `n` means that the
last value is a group: the fixed count is `-n-1`, and `l-nres` holds the
group's count (B5). The handler reads the header, moves the values down over
the frame, restores `l-cb`, `l-pc` and `l-fp` from the header and pops the
frame. The frame's keep mode decides how many of the results the caller
keeps: none, the first, or all. A function that falls off its end returns no
values, which is nil in a single-value context and an empty group in a
multi-value context.

### D4 — The new tag: 6 is a function

```
| 6 | function | the address of the code block | the native id, 0 for a LILA function |
```

The function value is `(code-block, native-id, 6)`. A native function has the
code block 0 and a native id instead, so the two kinds share one tag and one
call opcode.

The collector marks a function value by marking its code block, and a code
block by walking its cells with `l-opsz` and marking the string literals
that the `PUSHS` operands point at — the same walk the line's bytecode gets
today (`gc-mark-code`).

Two functions are the same function when they have the same code block. Two
functions compiled from the same source are two different functions, as in
Lua, where the identity is the closure.

A function prints as `<function>`, the way a table prints as `<table>`.

There is **no multi-value tag**. A group of values is a run of cells on the
value stack with a count, not an object (§D9).

### D5 — The native functions

A native function is a function value with the code block 0 and a native id.
The ids:

| id | name | arguments | results |
|----|------|-----------|---------|
| 1 | `next` | `t, k` | the next key and value of `t` after `k` |
| 2 | `pairs` | `t` | `next`, `t`, nil |
| 3 | `ipairs` | `t` | `nexti`, `t`, 0 |
| 4 | `nexti` | `t, i` | the value at the key `i+1` and `i+1` |
| 5 | `select` | `n, ...` | the varargs from the n-th on, or their number for `"#"` |

The natives are resolved by name at the name-resolution step: a local of that
name wins, then a global of that name wins, and only then is the native
used. So a program can shadow `pairs` with a global of its own, and the
natives cost none of the 16 global slots.

`next` walks the slots of the table in the order of the slot array, not the
order of the insertion. Lua does not define the order of `pairs` either, but
the device should say which one it uses.

### D6 — The precedence order

Lua 5.4's order, from the loosest to the tightest:

| precedence | operators | notes |
|-----------|-----------|-------|
| 1 | `or` | short-circuit, right-associative in Lua but the result is the same |
| 2 | `and` | short-circuit |
| 3 | `==` `~=` `<` `>` `<=` `>=` | |
| 4 | `\|` | bitwise or |
| 5 | `~` | bitwise xor |
| 6 | `&` | bitwise and |
| 7 | `<<` `>>` | shift, the count modulo 32 |
| 8 | `..` | right-associative |
| 9 | `+` `-` | |
| 10 | `*` `/` `//` `%` | |
| 11 | the unary operators: `not` `#` `-` | |
| 12 | `^` | right-associative, binds tighter than the unary minus |

The profile's precedence numbers (1 to 7 today) are renumbered to this
table. The renumbering touches `l-binop` and `l-operand` only; the numbers
are internal.

Two consequences the tests must pin down: `not a == b` is `(not a) == b`,
and `-2^2` is `-(2^2)`, as it is today.

### D7 — The reserved words and the call syntax

`function`, `local`, `return`, `for`, `in`, `repeat`, `until`, `break`,
`and`, `or`, `not` and `...` become reserved words: a name that is one of
them is -54. The device has no namespaces, so a reserved word cannot be a
global.

`length` stays a name that is only a call when a `(` follows it: a global
named `length` is still a global, and `length` on its own is that global.
The natives of D5 are different: they are values, so `next` on its own is
the native iterator and `pairs` can be passed around — but a local or a
global of that name shadows the native.

A call is a name and a `(` directly after it, with no space: `f(1)`, not
`f (1)`. This is the rule of the archived host prototype and it keeps the
tokenizer's job small.

The argument list is `( expr, expr, ... )`; a trailing comma is not allowed.
`f()` is a call with no arguments.

### D8 — The new error codes

The codes -1 to -37 keep their meaning. The new ones:

| code | meaning | the batch |
|------|---------|-----------|
| -38 | expected `(` after a function name | B3 |
| -39 | expected `,` or `)` in an argument list | B3 |
| -40 | expected `end` after a function body | B3 |
| -41 | the value is not a function | B3 |
| -42 | `return` outside a function | B3 |
| -43 | `break` outside a loop | B2 |
| -44 | `local` outside a function | B3 |
| -45 | too many locals | B3 |
| -46 | the value stack is full | B1 |
| -47 | `...` outside a vararg function | B5 |
| -48 | `select`: the index is zero, or counts past the end | B5 |
| -49 | `next`: the value is not a table | B6 |
| -50 | `next`: the key is not in the table | B6 |
| -51 | `for`: the bounds are not numbers | B4 |
| -52 | `for`: the step is zero | B4 |
| -53 | expected `=` or `,` in a table constructor | B7 |
| -54 | a reserved word cannot be a name | B2 |
| -55 | expected `until` after a `repeat` body | B2 |
| -56 | expected `in` after the names of a generic `for` | B6 |
| -57 | the program buffer is full | B9 |

A batch may renumber a code that has not landed yet; the table above is the
plan of record for the codes that are assigned.

### D9 — The groups of values, and the collector's roots

A call that produces several values, and the varargs, are a *group*: a run
of cells on the value stack with a count. The count lives in `l-nres`, which
the call handler (`op-ret` with the keep-all mode), the `VARARGS` handler and
the `SELECT` handler set.

- a call in a single-value context is adjusted to its first value: the
  compiler emits the call with the "keep one" flag;
- a call in a multi-value context keeps all of its results;
- the last expression of a value list keeps all of its results, the earlier
  ones are adjusted to one, as in Lua;
- `...` in a single-value context is the first vararg, in a multi-value
  context it is the whole group.

There is no multi-value object and no new tag: a group never leaves the
value stack, so the collector never has to mark one.

The roots of the collector become:

1. the 16 global slots of the session;
2. the value stack: the frame chain (the code block of each frame, then its
   locals and its varargs as values) and the operands between the frames;
3. the bytecode of the line that is running (`l-code`, 0 to `l-cp`), for the
   string literals;
4. the code blocks that the function values point at.

The "the data stack is empty" premise of today becomes "the value stack holds
nothing but the frames and their pending operands", and the profile can see
all of it.

## 4. The batches

Every batch ends the same way: the suite is green, the figures are measured
again, the six documents are refreshed, the batch is committed and pushed on
its own. The user's own work in the tree is never part of a commit.

### B1 — The value stack

**What it adds.** Nothing a program can see. The VM's values move from the
Forth data stack to `l-vstk`.

**The implementation.**

- `l-vstk` (1,024 cells), `l-vsp` (the top), `l-fp` (the frame base, -1 at
  the top level);
- the helpers `v-push` (three cells), `v-pop` (three cells), `v-peek` (the
  top three cells, without taking them) and `v-drop` (one value);
- every handler that pushes or pops a value is rewritten; the arithmetic
  helpers (`v-take`, `v-fa`, `v-fb`, `v-i2f`) read the operands in place
  instead of taking them off the data stack;
- the compiler's own temporaries stay on the data stack — the collector does
  not run while a line is compiled;
- the collector's root list is not touched yet: at a statement boundary the
  value stack is empty, so the collector still sees the same roots as today.
  The change is that the stack it walks is now the profile's own.

**The cost.** About 1,024 cells for the stack and about 600 for the churn;
about 3 source slices; no new opcode.

**The tests.** The whole existing suite stays green — that is the test. On
top of it: the depth-0 assertion still holds; a program that pushes a lot
of values (a long concatenation, a deep expression) still works; a line
that overflows the value stack is -46 rather than a crash.

**Done when.** The suite is green, the compiler costs no more than the
estimate, and the value stack is the only place a VM value lives.

(The suite has two failures that are not the profile's: the archived front
end's two tests import a `helpers.js` that was never committed, and they fail
the same way at `02548e3`. `npm test` does not reach them. Every other test
passes, and the LILA group is 79 tests.)

**What it turned out to be.** The batch landed on 2026-12-01. The stack is
`l-vstk` (1,024 cells, `l-vsp` is the top) and the helpers are `v-push`,
`v-pop`, `v-peek` and `v-drop`; every handler that pushed or popped a value
was rewritten, and the arithmetic helpers read the operands in place. The
error code -46 came with it, a little earlier than the table above said: it
is the value stack that is full, and the guard belongs to the stack, not to
the frames of B3. The compiler is 13,609 cells (1,319 more than before, 1,024
of them the stack itself) and 20,237 are free; the source is 50,075
characters in 25 slices, so the batch cost no slice at all.

One thing the plan did not foresee: a program cannot fill the value stack
today. The input line is 120 characters and the bytecode of a line is 1,024
cells, and the expression that keeps the most values alive is a right-nested
one, so the deepest a line can be is about twenty-five levels. The -46 guard
is a safety net for B3 and the batches after it.

### B2 — The operators, `break` and `repeat`

**What it adds.** `and`, `or`, `not`, the bitwise operators `&`, `|`, `~`,
`<<`, `>>`, `break`, and `repeat ... until cond`.

**The semantics.** Lua 5.4's:

- `a and b` is `a` when `a` is falsy and `b` otherwise; `a or b` is `a` when
  `a` is truthy and `b` otherwise; the unused operand is not evaluated, so
  `false and 1/0` is `false`. `not` is a boolean.
- the bitwise operators work on integers only; a float operand is -26. The
  shift count is taken modulo 32, as in Lua 5.4. The result wraps around
  the 32 bits.
- `break` leaves the innermost loop of the same function. A `break` in a
  function that was called from a loop does not leave that loop: it is -43.
- `repeat ... until cond` runs the body at least once and repeats while the
  condition is falsy. The condition sees the locals of the body.

**The implementation.**

- the tokenizer: `~` alone is the xor operator and `~=` stays the
  inequality; `&` (38) and `|` (124) are new single-character operators;
  `<<` and `>>` are two-character operators, which the tokenizer's pair
  handling already knows;
- `and`, `or` and `not` are words, so they are reserved (D7);
- the precedence numbers are renumbered (D6);
- the new opcodes:

| op | word | operands | what it does |
|----|------|----------|--------------|
| 32 | `JFALSY` | the target | jumps when the top value is falsy, keeping it |
| 33 | `JTRUTHY` | the target | jumps when the top value is truthy, keeping it |
| 34 | `POP1` | — | drops the top value |
| 35 | `NOT` | — | pushes the boolean that is the negation of the top value |
| 36 | `BAND` | — | the bitwise and of two integers |
| 37 | `BOR` | — | the bitwise or |
| 38 | `BXOR` | — | the bitwise xor |
| 39 | `BNOT` | — | the bitwise complement of one integer |
| 40 | `SHL` | — | the left shift |
| 41 | `SHR` | — | the right shift |

- `and` compiles to `<a>; JFALSY L; POP1; <b>; L:` and `or` to
  `<a>; JTRUTHY L; POP1; <b>; L:`. The value stack makes the peek easy: the
  handler looks at the top three cells without taking them.
- the bitwise handlers work on the 32-bit pair: the kernel's `and`, `or` and
  `xor` are cell words, so the low and the high half are combined apart.
  The complement is `-x-1` (`dnegate` and `d+`), the shift is the low and
  the high half moved apart with the carry between them, and the count is
  masked with 31.
- `break` needs no opcode: the compiler keeps a stack of the jump slots of
  the loops it is inside and emits a `JMP` that it patches when the loop
  ends. The stack is per function, so a function body resets it and a
  `break` outside a loop is -43.
- `repeat` compiles to the body, then the condition, then a `JZ` back to the
  top of the body. The condition is parsed with the body's scope still
  open, so it sees the body's locals.

**The cost.** About 700 cells, about 2 source slices, 10 new opcodes.

**The tests.** The truthiness rules (0 is true, nil and false are false);
the short-circuit (a division by zero in the unused operand is not
evaluated); `not` on every tag; the bitwise operators on the 32-bit
boundary (0x7FFFFFFF + 1 wraps, a shift by 33 is a shift by 1, a shift by
-1 is a shift by 31); a float operand is -26; `break` in a `while`, in a
`for` and in a `repeat`; `break` in a nested `if`; `break` outside a loop is
-43; `repeat` runs its body once; `repeat` with a condition that sees a
local of the body.

**Done when.** `lua5.4` and the device agree on every one of those lines,
and the whole suite is green.

**What it turned out to be.** The batch landed on 2026-12-01. The cost was
1,535 cells, not the 700 the plan estimated: the tokenizer's pair handling,
the reserved-word test and the parser's own state cost more than the ten
handlers. The compiler is 15,144 cells and 18,702 are free; the source is
57,876 characters in twenty-nine slices, so the batch cost four slices.

Three of the plan's test cases could not be done in this batch: `break` in a
`for` waits for B4, and a `repeat` whose condition sees a local of the body
waited for B3, because there were no locals yet. B3 has it now: the condition
of a `repeat` is parsed with the body's scope still open, so it sees the
locals of the body.

Two differences from Lua 5.4 came out of the implementation and are now part
of the profile:

- the count of a shift is taken modulo 32, so a shift by 32 is a shift by 0
  bits and `1 << 32` is `1`; Lua clamps the count instead;
- the power is a float, so `2 ^ 3 & 1` is -26 here, because the power is not
  an integer; Lua's power of two integers is an integer.

The batch also found the one real bug of the short circuit: the jump slot is
one global, and a nested short circuit overwrote it. The slot is now saved
and restored around the recursion, like the other parser state.

### B3 — The functions, `local` and `return`

**What it adds.** `function name(...) ... end`, `local function name(...)
... end`, the anonymous function `function(...) ... end` as a value,
`local x = expr`, `local x`, and `return`.

**The semantics.** The host prototype's, which is Lua's:

- a function is a first-class value: it can be stored, passed, returned and
  compared with `==` (the identity is the code block);
- the parameters are the first locals of the call; assigning to a parameter
  changes this call's copy;
- a name that is not declared `local` is a global, as in Lua;
- `local x = expr` evaluates the expression before `x` becomes visible, so
  `local x = x + 1` reads the outer `x`;
- a block (`if`, `while`, `for`, `do`, `repeat`, the body of a function)
  opens a scope, and the locals of a block die with it;
- `return` may appear anywhere in a function, including inside a block; a
  function without a `return` gives nil;
- a call with fewer arguments than the parameters fills the missing ones
  with nil; a call with more arguments drops the extra ones (B5 keeps them
  as the varargs);
- the parenthesis follows the name directly (D7).

**The implementation.**

- the name table of the locals: `l-lsym` (32 names of 16 bytes), the
  lengths, and the slot of each name in the frame;
- the scope stack: 16 entries of (the name base, the slot base, the loop
  depth);
- the name resolution: the locals of the innermost scope first, then the
  outer scopes, then the globals, then the natives of D5;
- the compiler keeps a context per function: the frame's slot count, the
  scope stack, the loop stack and the code base. A nested function's
  context is saved and restored around its body;
- the new opcodes:

| op | word | operands | what it does |
|----|------|----------|--------------|
| 42 | `CALL` | the argument count, the keep flag | calls a function value |
| 43 | `RET` | the number of the values | returns from a function |
| 44 | `LGET` | the slot | pushes a local of the frame |
| 45 | `LSET` | the slot | stores into a local of the frame |
| 46 | `FUNC` | the code block, the native id | pushes a function value |

- `FUNC` carries the address of the code block, which the compiler knows
  when it has copied the body into the heap;
- the body of a function is compiled into the tail of the line buffer and
  copied into a code block when the body ends (D2); the copy rebases the
  jump targets;
- the collector gains the roots of D9: the value stack, the frame chain and
  the code blocks.

**The cost.** About 2,600 cells (the value stack is in B1), about 6 source
slices, 5 new opcodes.

**What it turned out to be.** The batch landed on 2026-12-01. The cost was
4,747 cells, not the 2,600 the plan estimated, and nine slices instead of
six: the frames, the pool of the names, the parse of the function statement
and the collector's new roots cost more than the plan allowed for. The
compiler is 19,891 cells and 13,094 are free; the source is 82,770
characters in twenty-nine slices.

Three things of the plan came out differently:

- **the scope stack and the name pool are one pool.** The names of the
  locals live in a pool of 32 entries of 16 bytes, and a nested function
  takes the names above the ones of the function that holds it and gives
  them back when its body ends. The scopes are a stack of the name base, so
  a block that ends gives its names back. The frame keeps the slots of the
  locals, three cells each, and the name pool keeps the names.
- **the closures copy their environment.** B8 brought the upvalues in: a
  nested function sees the locals of the function that holds it, by copying
  them into an `HT-ENV` block when the closure is made. The copy is per
  closure, so two closures made by the same call do not share a write. Only
  the immediate parent is searched and at most four names are captured
  (-45). The name of a `local function` is still not visible in its own body,
  so a recursive function has to be the global form.
- **the frame is on the value stack, and it is five cells plus the locals.**
  The header holds the place to come back to, the base of the code, the
  flag of the code and of the call, the base of the frame of the caller and
  the number of the locals. The collector walks the chain of the frames, so
  a function value that is only in a local survives a collection.

The `-37` path is a safety net: the cap of 256 tokens means that a body
cannot overflow the 1,024-cell line buffer in practice. The room of the
buffer is a variable (`l-cblimit`) that a test can lower, so the path is
tested. Two more knobs came with the batch for the same reason:
`l-gcthresh` and `l-gcgrow`, the two numbers of the collector, so that a
collection can be made to happen in the middle of a function.

**The tests.** A function that returns a value; a function that returns
nothing; recursion (the factorial); a function value in a table; a function
as an argument; two calls of the same function are the same value; a local
that shadows a global; a local in a block that dies with the block; a local
that shadows an outer local; `local x = x + 1` reads the outer `x`; a
parameter that is assigned; a call with too few and too many arguments; a
call of a value that is not a function is -41; `return` outside a function
is -42; a function body that does not fit in the line buffer is -37; the
collector keeps a function value that is only in a local and reclaims one
that is dropped; the data stack is at depth 0 after a run.

**Done when.** the factorial, the shadowing rules and the collector's
behaviour are right, and the suite is green.

### B4 — The numeric `for`

**What it adds.** `for i = a, b do ... end` and `for i = a, b, s do ... end`.

**The semantics.** Lua's:

- the bounds and the step are evaluated once;
- the loop is inclusive: it runs for `a`, `a+s`, ... while the control
  variable is `<= b` when the step is positive and `>= b` when it is
  negative;
- a step of 0 is an error (-52);
- the bounds and the step have to be integers: a float bound is -51. This is
  a deviation from Lua, where a float bound makes the control variable a
  float; the device's loop variable is an integer;
- the control variable is a local of the loop body; assigning to it inside
  the body changes the next iteration, and the name is not visible after the
  loop;
- `break` leaves the loop.

**The implementation.** The loop keeps three locals: the control variable
(the visible one) and the limit and the step (hidden, right after it). The
compiler emits the initialisation, then:

```
L_top:
  FORCHK <the target> <the slot of the control variable>
  <the body>
  <the control variable> = <the control variable> + <the step>
  JMP L_top
L_end:
```

`FORCHK` (47) reads the three locals, refuses a step of 0 (-52) and jumps
when the loop is over. The bounds that are not numbers are -51.

**The cost.** About 350 cells, about 1 source slice, 1 new opcode.

**What it turned out to be.** The batch landed on 2026-12-02. The cost was
701 cells, not the 350 the plan estimated, and one source slice, as
estimated: the check of the loop, the parse of the statement and the
hidden locals of the frame cost twice what the plan allowed for. The
compiler is 20,592 cells and 12,393 are free; the source is 88,725
characters in thirty slices.

Two things of the plan came out differently:

- **the top level needs a frame.** The control variable is a local of the
  loop body, and a local lives in the frame of the function that holds it,
  so the console needs a frame of its own. It is built when the line runs:
  the header is five cells, the same as the header of a call, and the flag
  of the frame says that the code is in the line buffer and not in the
  heap, so the collector does not walk it as a code block. The top-level
  frame has no locals of its own: the only locals of the top level are
  the control variables of the loops.
- **the frame's flag has three bits.** The first says that the code is in
  the heap (the body of a function), the second says that the results of
  the call are kept and the third says that the frame is the top level.

The batch also closed a bug of B2 that the plan did not know about: the
top of a `repeat` loop was kept in a variable, so a `repeat` inside a
`repeat` overwrote it and the outer loop jumped to the wrong place. The
top of the loop now goes on the compiler's own stack, as the `while` loop
does, and the nested loops work.

**The tests.** Four more in `tests/native-lila.test.js`: the table of the
forms (twenty-one programs), the data stack at depth 0 after each of
them, the body that changes the control variable and the loop of a
thousand turns. The errors -51, -52, -21, -39, -16 and -54 joined the
table of the errors, and an unfinished `for` joined the table of the
sources that ask for another line. 53 tests in
`tests/native-lila.test.js`, 91 in the four files of the profile.

**Done when.** `lua5.4` and the device agree on the output of every form —
except the one case the plan itself asks for: the control variable is the
counter of the loop on the device, so a body that changes it moves the
loop, while Lua keeps a counter of its own and only copies the value into
the variable. The archived host prototype behaves like the device, and the
device follows the host. Every other form agrees with `lua5.4` exactly.

### B5 — The multiple values and the varargs

**What it adds.** `return a, b`, the multiple assignment `a, b = ...`, the
varargs `...` and the native `select`.

**The semantics.** The host prototype's, which is Lua's:

- a function can return several values; a call in a single-value context is
  adjusted to its first value, a call in a multi-value context keeps them
  all;
- the last expression of a value list keeps all of its values, the earlier
  ones are adjusted to one, so `a, b, c = pair(), pair()` gives 1, 1, 2;
- the targets of a multiple assignment may mix names, locals and indexed
  places; every target's table and key expressions are evaluated before any
  store, so `i, t[i] = 2, 3` uses the old `i`;
- a target that gets no value is nil; the values that no target takes are
  dropped;
- `...` is the list of the arguments beyond the declared parameters; it is
  the first vararg in a single-value context and the whole list in a
  multi-value context; it may be returned (`return ...`) or passed on as
  the whole argument list (`f(...)`);
- `select("#", ...)` is the number of the varargs, `select(n, ...)` is the
  varargs from the n-th on; a negative index counts from the end; an index
  of 0 is -48.

**The implementation.** A group of values is a run of cells on the value
stack with a count in `l-nres` (D9). The new opcodes:

| op | word | operands | what it does |
|----|------|----------|--------------|
| 48 | `ONE` | — | adjusts the last group to its first value (nil when the group is empty) |
| 49 | `PRINTA` | the number of the values already printed | prints the whole last group, with a tab between the values |
| 50 | `ASSIGN` | the number of the targets, the size of the descriptor region, the number of the fixed values, the count of the last group | the multiple assignment |
| 51 | `VARARGS` | — | pushes the varargs as a group |
| 52 | `VARARG1` | — | pushes the first vararg, or nil |
| 53 | `SELECT` | the form: 0 the index, 1 the count | `select(n, ...)` or `select("#", ...)` |

`CALL`'s keep flag says what the caller keeps of the results: 0 none, 1 the
first only, 2 all of them; the count of the results is left in `l-nres`.
`RET`'s operand is negative when the last value is a group (`return ...`):
the number of the fixed values is the negation less one.

The multiple assignment compiles to the descriptors of the targets (the kind
and the slot of a global or a local, or the table and the key of an indexed
place), then the values, then `ASSIGN`. `ASSIGN` takes the values from the
top of the stack, one per target, fills the missing ones with nil, drops the
extra ones and pops the descriptors.

The varargs live in the frame: the call handler copies the arguments beyond
the declared parameters into the frame's vararg area, which follows the
locals, and the header's sixth cell holds the count. A function that is not
a vararg function has no vararg area, and `...` in it is -47.

**The deviations from Lua that the batch keeps.**

- `local a, b = ...` declares the names in order and pads with nil, as Lua
  does. The gap that B5 recorded here was closed in B8.
- `select(n, ...)` past the last vararg gives the empty group rather than
  -48; `0`, and a negative index whose magnitude is past the count, are -48.
  Lua 5.4 agrees on the empty group and on `0`.
- a function that ends without `return` gives zero values, so `print(f())`
  prints an empty line and `a = f()` is nil. This supersedes the B3 claim
  that such a function yields nil.

**The cost.** B5 cost 2,758 cells and seven source slices, against an
estimate of about 900 cells and three slices. The six-cell header, the
descriptor of every target, the second print opcode and the vararg area cost
more than the plan allowed; the free cells after the load are 9,635, below
the 12,000 rule of §5. The remedy is deferred until B6 or B7 needs it: shrink
`l-vstk` from 1,024 to 512 cells, or move a part of the profile to the heap.

**The tests.** A function that returns two values; `a, b = pair()`; `c =
pair()`; the swap `a, b = b, a`; `a, b = pair(), pair()`; a mixed target
list `t["a"], b = pair()`; `i, t[i] = 2, 3` and the order of the
evaluation; a target that gets nil; `return f()` forwards the values;
`print(f())` prints them all; a vararg function and `...`; `select("#", ...)`;
`select(2, ...)`; a negative index; an index of 0 is -48; an index past the
end is the empty group; `f(...)` passes the whole list; `...` outside a
vararg function is -47; a function without `return` in `print` and in an
assignment; `print()` is an empty line; a local target list is -13.

**Done when.** `lua5.4` and the device agree on every line, including the
order of the evaluation of the targets, except the three deviations above.

### B5a — The globals of a session

**Why it is here.** The sixteen-name limit of the first profile is too small:
a program with a handful of helpers reaches it and is told `-6`. The user
asked for it to be raised significantly. It is a size change, not a language
feature, so it sits between B5 and B6.

**What it does.** The limit is one constant, `l-gmax`, and it is 128 now. The
name table takes `128 × 16` cells, the length table 128 cells and the value
slots `128 × 3` cells — 2,240 cells more than the sixteen of the first
profile. A name that would be the 129th is still `-6`. Nothing a program sees
changes apart from the limit: a slot is still three zero-filled cells that
read as nil, and the collector still marks every slot.

**The cost.** 2,254 cells and no source slice. The free cells after the load
are 7,381; the globals took the room that the rest of the plan was counting
on, which is why the next batch moves the source text to the heap.

**The tests.** Sixty-four globals assigned and read back; the 129th name is
`-6`.

### B5c — The nested assignment

**Why it is here.** `t[x][y] = z` was rejected with `-21`: the target grammar
took one index. The user asked what it would take. The answer turned out to
be a chain of indices: the compiler walks `t[x][y][z]`, reads every step but
the last, and stores into the last table with the last key.

**What it does.** The target of an assignment parses `[key]` and, while
another `[` follows, emits `TGET` to read the place it has, so the next key
indexes into it. The last table and key are left on the stack for `TSET`, or
for a call of the element. A multiple-assignment target works the same way:
its descriptor is followed by the table value of the last step and the last
key, which is exactly the nine-cell shape that `ASSIGN` already read.

**The cost.** 409 characters and 7 cells: the whole batch is one word
(`l-index`) that the single and the multiple target share. The free cells are
7,374.

**The tests.** Two and three levels; string keys; the key that is the value
before the store; a mixed target list; two nested targets; a group as the
value; a missing intermediate table is `-29`; nil deletes the key; a call of
the element.

### B5b — The source text of a statement

**Why it is here.** The pending source of a statement was a fixed 768-cell
buffer with a 700-character cap, and the token array held 256 tokens. The
user asked why, and whether the heap can lift it. The token cap was the real
limit: a function body of sixty statements is 699 characters but 300 tokens,
so it hit `-2` before it hit `-1`.

**What it does.** The source buffer is 1,536 cells with a cap of 1,300
characters, and the token arrays hold 512 tokens. (It started at 2,048 cells
and 1,800 characters and was trimmed when the environment needed the room.) The cap leaves room for
the longest line (120 characters) and the newline, so a line can no longer
write past the buffer. A pending statement of 1,800 characters and 512 tokens
compiles now; the old limits were 700 and 256.

**Why not the heap.** Moving the source to the heap is possible, but the
tokenizer, `compare`, `cmove`, the kernel's `evaluate` for a number and the
escape decoder all take a dictionary address. A heap source therefore needs
a heap-aware copy of each of them, which is a rewrite of the tokenizer's
address model, not a size change. The dictionary buffers cost 2,089 cells and
deliver the same practical result for the programs the device can hold.

**The cost.** 2,089 cells — the extra source and the extra tokens — and one
source slice. The free cells are 3,430, the smallest margin of the whole
plan; the compiler is feature-complete apart from the optional B8, so the
margin is not spent again.

**The tests.** A function body of sixty statements (699 characters, 300
tokens) compiles and runs; the same function leaves the data stack at depth
0.

### B6 — The iteration over a table

**What it adds.** The natives `next`, `pairs`, `ipairs` and the generic
`for k, v in ... do ... end`.

**The semantics.** Lua's generic `for`:

- the expression list after `in` is evaluated once and gives four values:
  the iterator function, the state, the initial control and a closing value.
  The device uses the first three; the closing value is not needed and is
  dropped;
- each iteration calls the iterator with the state and the control; the
  first result replaces the control and the results are the values of the
  loop variables; the loop stops when the first result is nil;
- the loop variables are locals of the loop.

`pairs(t)` gives `next, t, nil` and `ipairs(t)` gives `nexti, t, 0`, so the
device needs no closure: the state is the table itself and the control is
the key (or the index).

**The implementation.** The new opcode:

| op | word | operands | what it does |
|----|------|----------|--------------|
| 54 | `FORSTEP` | the target, the first slot, the number of the loop variables, the slot of the control | the step of a generic `for` |

(`SELECT` took 53 in B5.) The compiler emits:

```
L_top:
  <the iterator> <the state> <the control>
  CALL 2 keep-all
  FORSTEP <the target> <the first slot> <the number of the loop variables> <the control slot>
  <the body>
  JMP L_top
L_end:
```

`FORSTEP` looks at the first result: nil means the loop is over and it
jumps; otherwise it stores the first result into the control local and the
results into the loop variables, and continues. The loop keeps three hidden
locals (the iterator, the state and the control) and then the loop variables;
the hidden ones are declared first, so the expression list after `in` is
evaluated in the enclosing scope, as in Lua.

The natives are globals of the session: `next`, `pairs`, `ipairs` and
`nexti` hold function values with a native id and a code block of 0, so they
can be passed around, and an assignment to one of the names shadows it. The
call handler dispatches a native by its id instead of building a frame.
`next` walks the slots after the key it was given, `pairs` gives `next, t,
nil`, `ipairs` gives `nexti, t, 0`, and `nexti(t, i)` gives `i+1` and the
value at it, or nil at the first hole.

**The cost.** 1,391 cells and two source slices, against an estimate of 800
cells and two slices. The free cells are 5,983.

**The tests.** `for k, v in pairs(t)` over a table with three entries;
`for i, v in ipairs(t)` over an array part; a table with a hole; a table that
is empty; the loop variables are locals and are gone after the loop; `break`
inside the loop; a nested loop over two tables; `pairs` and `next` used as
values; `next` on a value that is not a table is -49; `next` with a key that
is not in the table is -50; a generic for without `in` is -56; the order of
the iteration is the order of the slots.

**Done when.** The iteration visits every entry exactly once and the results
match `lua5.4` for the same program (the order of `pairs` may differ, and the
test pins the slot order instead).

### B7 — The table constructors

**What it adds.** `{1, 2}` and `{name = "x"}`. The nested assignment was
closed early, in B5c.

**The semantics.**

- the array form `{1, 2, 3}` builds a table with the keys 1, 2 and 3 and the
  same values, as in Lua;
- the record form `{name = "x"}` builds a table with the key `"name"` and
  the value `"x"`; a name is a string key;
- the constructors may be mixed: `{1, name = "x", 2}` puts the array values
  at 1 and 2 and the record under `"name"`;
- the last field may give several values: its results fill the array part
  from the current index on, so `{1, f()}` appends all of `f()`'s results;
- a trailing comma is allowed.

**The implementation.** The constructor keeps its table in a hidden local of
the frame, because every field is a `TSET` on the same table and there is no
opcode that duplicates a value. `TNEW` builds the table and `LSET` puts it
in the local; then every field is `LGET` of the local, the key, the value,
`TSET`. The record key is a string literal, which the compiler materialises
in the heap the way it materialises any string literal.

A last field that gives a group needs a loop at run time, so the batch adds
one opcode, `TPACK` (55): the stack holds the table, the first key and the
group, and every value of the group goes into the array part at the key and
the ones after it. A constructor is a primary, so it nests and it can be
indexed: `{{1}, {2}}[1][1]`.

The bracketed key form `{[expr] = value}` is not in this batch; it is a
later extra (see §7).

**The cost.** 464 cells and one source slice, against an estimate of 600 and
two. The free cells are 5,519.

**The tests.** `{1, 2, 3}` and its border; `{x = 1, y = 2}` and the read
back; a mixed constructor; a trailing comma; a nested constructor; string
values; a call as the last value and as the only value; a call with no
values at the end; a constructor in a function; a field without a comma is
`-27`; a bracketed key is `-9` (still out of scope).

**Done when.** The constructors work for the array part, the record part and
the mixed form, and the suite is green.

### B8 — The local list and the closures

**Done (2026-12-03).** The batch was asked for after B9 and came with two
parts.

**The local list.** `local a, b = f()` declares both names and takes the
values in order; a missing value is nil and a group expands into the list.
The names are declared after the values are parsed, so `local x = x + 1`
still reads the outer `x`. The descriptors of the targets are emitted before
the values, the slots are patched once the names have them, and the ASSIGN
opcode of B5c does the rest. The cost is 184 cells.

**The closures.** A nested function reads the locals of the function that
holds it. The value of a function is still `(code, id, 6)`: a plain function
has id 0, and a closure puts the payload of a heap block of type `HT-ENV`
there. `CLOSURE` (58) copies the captured values into that block when the
function value is made; `LGETU` (56) and `LSETU` (57) read and write it. The
frame keeps a hidden local after the visible ones for the block, so the
varargs and the operands move up three cells. An upvalue is the enclosing
slot; the same slot is captured once, so a read and a write of the name share
the cell. The collector scans an `HT-ENV` block and marks the values in it.

The limits are deliberate: the environment is copied at creation, so two
closures made by the same call do not share a cell; only the immediate parent
is searched; a function captures at most four names (-45); and the name of a
`local function` is still not visible in its own body.

The compiler is 30,926 cells and 1,113 are free. The name pool and the
context stack moved into the kernel's `slice-buf`, which is free while a line
is compiled, and that gave 689 cells back; the closure code itself cost 1,013
cells net. The artifact is rebuilt at `0xEB27`.

### B9 — The session environment

**Why it is here.** The user wants to run a LILA program from a text slice, and
to list, load, save and edit programs from the REPL. That is an environment on
top of the language, not a language feature, so it comes after the batches.

**The syntax.** A line that starts with `!` is a command; a line that starts
with a digit is a program line; every other line is LILA, exactly as before.
LILA statements always start with a name, so neither `!` nor a digit can begin
one: no reserved word and no lookahead is needed, and a global named `run` is
still a global.

**The commands.**

| command | what it does |
|---|---|
| `!run [name]` | run the buffer, or the slice `name` (loaded first) |
| `!list [name]` | list the buffer, or the slice (loaded first), with numbers |
| `!load [BF:|SD:]name` | read a BF slice chain or a FAT text file into the buffer |
| `!save [BF:|SD:][name]` | write the buffer to that file, or back to its own |
| `!copy [BF:|SD:]src [BF:|SD:]dst` | copy between BF chains and FAT files |
| `!delete [BF:|SD:]name` | remove a BF chain or a FAT file |
| `!rename [BF:|SD:]from [BF:|SD:]to` | rename a BF slice or an SD file |
| `!edit [BF:|SD:]name` | open the file in ted and load it back afterwards |
| `!renumber` | step the buffer's numbers by 10 again |
| `!dir` | the slice catalog |
| `!new` | empty the buffer |
| `!help` | the two lines of the table |

**The program buffer.** A heap block of records `[number][length][characters]`,
kept in the order of the numbers, 128 lines and 2,296 cells at most — one text
slice. A typed line `10 x = 1` inserts or replaces line 10, and a line of just
`10` deletes it. The numbers step by 10 by convention (and by construction when
a slice is loaded or `!renumber` runs), so a line can be inserted between two
others: `15` goes between `10` and `20`.

**Saving.** `!save name` writes the buffer as a TEXT slice: `slice-create`,
`slice-name!`, the lines with an LF after each, `slice-flush`, and `dir-add` for
a new name. The name of the program is remembered, so `!save` with no argument
writes back to the file it was loaded from or saved to. `!rename` rewrites the
name in the slice's header and removes and re-adds its directory entry.
`!edit` writes the same startup block ted reads and runs the `ted` app, then
loads the edited file back. A bare name is a BF slice; `BF:name` is explicit.
After `s" lilasd" need`, `SD:name` routes `!load`, `!save`, `!copy`, `!delete`,
`!rename` and `!edit` through the FAT layer instead. `!copy`, `!delete` and the
BF-chain/SD `!rename` are defined in that module: copy follows BF continuation
chains, delete frees a BF chain (including its slices) or removes a FAT file,
and rename handles both BF slices and FAT names.

**A slice as a program.** A text slice is read with `slice`, followed with
`slice-link`, and loaded into the buffer by `l-load`, which trims the LF padding
with `l-text-len` and numbers the lines 10, 20, 30. `!run name` and `!list name`
load first, so all the commands work on the same object. The runner feeds each
line to the compiler through the same `l-feed` and `l-pending` path as the
prompt, so a program behaves exactly like the same lines typed at the
console. An error stops the run and names its line: `20 : LERR -9`.

**The implementation.** `l-line` split into `l-read` (the line in `l-lbuf`) and
`l-feed` (append a line to the pending source); `l-dispatch` chooses a command,
a numbered line or LILA. `pg-put` inserts, replaces or deletes a record, with a
backwards heap copy for a move that goes up; `l-buffer` is one walker for
listing and for running.

**The cost.** V1 cost 1,043 cells and three source slices against the rough
estimate of 300–400, so the value stack went from 1,024 to 512 cells, the
pending source from 2,048 to 1,472 (1,300 characters) and the token arrays from
512 to 448. V2 added the saving and renaming commands; to pay for them the
token arrays moved into the kernel's `slice-buf`, which holds 2,048 cells and is
only used while a slice is read — never while a line is compiled, and the
tokens are recomputed from the source on every compile. That gave 1,344 cells
back, so the compiler ends at 30,220 cells with 1,819 free, smaller than after
V1.

**The tests.** `!help` and `!dir`; a numbered line that does not run; the buffer
listed in number order; insert, replace and delete; `!run`; `!new`; the line
number of a `-23` and of a `-9`; a missing slice; an unknown command; a slice
listed and run; `!save` and the read back; `!load` and `!run`; `!save` with no
name; `!rename` and the old name gone; `!renumber`; `!copy`, `!delete` and the
SD variants; `!edit` opening ted and returning to a reloaded program; plain
LILA still immediate; the data stack at depth 0.

**Done when.** A program can be typed with numbers, listed, saved, loaded,
renamed, renumbered and run from the REPL, and a text slice can be listed, run
and saved by name.

**Next.** The editor now opens as ted and reloads its file. The next growth is
in ted itself: search, a line-number command, and the same BF/SD choice in
Lila's `!rename`/`!copy` helpers. `!delete` for a slice is the other small
follow-up.

### B10 — The minimal library: `log` and `substr`

**Done (2026-12-03).** Two natives and no opcode.

`log(x)` is the natural logarithm: an integer is converted to a float, a float
is used as it is, and the result is a float. The kernel's `FLOG` gives `-inf`
for 0 and `nan` for a negative argument. `substr(s, i [, j])` is Lua's
`string.sub`: the indices are 1-based, a negative index counts from the end,
the range is clamped, an empty range gives `""`, and a missing `j` is the end
of the string. It allocates a new heap block, so the result survives the
source string. Both are ordinary globals and reject an argument of the wrong
type with `-26`.

**The cost.** 406 cells: the compiler is 31,373 and 666 are free. That is
below the old 1,000-cell test floor, so the floor is 600 with the reason in
the test. The next growth has the known recoveries: the compile scratch still
in the dictionary (121 cells), the token limit 448 → 400 (144), the value
stack 512 → 448 (64) and the source buffer 1,472 → 1,421 (51).

**The tests.** `log(1)`, `log(2.0)` and `log(1.0)`; the `substr` range, the
missing `j`, the negative index, the clamp on both sides, the empty range and
the empty string; `log("a")` and `substr(1, 1)` are `-26`; the globals limit
moves from 124 user names to 122.

### B11 — Far memory and the Forth FFI

**Done (2026-12-03).**

**Why.** A device program sometimes has to read
a memory-mapped register, look at a string or a table in place, or use a kernel
word that the profile does not wrap. These are device-level facilities, not
Lua features, and they are deliberately unsafe.

**Far memory.** A far address is `segment:offset`, packed in a 32-bit LILA
integer as `(seg << 16) | off`; physical = `seg*16 + off`. Memory is
word-addressed, so the unit is a 16-bit cell:

| call | meaning |
|---|---|
| `far(seg, off)` | pack a segment and an offset; each is `0..65535`, else `-58` |
| `peek(a)` | the cell at `a`, as `0..65535` |
| `poke(a, v)` | write the low 16 bits of the integer `v`; a non-integer is `-26` |
| `ptr(x)` | the address of a string's bytes, a table's payload or a function's code block, in segment `0xB000`; `-26` for a scalar |

There is no far byte: a byte is a cell holding `0..255`, which is how the
heap stores a string. A 32-bit value is two cells; the two calls are the
caller's job. Every access validates first, then sets ES, reads or writes, and
always restores `IO-SEG`; a write to segment `0x1000`, `0x2000` or `0x3000`
can crash the board.

**The FFI.** One native, not four:

```text
forth("name", args...)  ->  the stack effect as a group
```

The name is resolved with the kernel's `'`, fed through `evaluate` as
`"' name"`: the kernel's `find` in this build leaves one cell instead of the
xt and the flag, so it cannot be used. The arguments are pushed as 16-bit
cells, the word runs under `catch`, and every cell it left comes back as a
LILA group. The call is balanced: on a throw the Forth data stack is cut back
and the session gets `-60`; on success the results are copied out and the
stack is cut to them. `flasterr()` gives the throw code, sign-extended.
Arguments and results are 16-bit cells; a non-integer argument is `-26`. A
word that re-enters the session (`lila`, `quit`, `load`, `include`) or leaves
the return stack unbalanced is unsupported.

**The cost and the wall.** The batch cost 567 cells. The recovery before it
moved `l-brk`, `l-lbase`, `l-fv`, `l-fnames` and `l-fpos` (121 cells) into
`slice-buf`, trimmed the token limit 448 → 400 (144), the value stack 512 →
384 (128), the source buffer 1,472 → 1,421 (51) and the local name pool to
15-byte entries (32). The compiler is 31,940 cells and **99 are free**; the
test floor is 50. The profile now sits against the dictionary wall. The next
batch must recover from the **global name pool** (`l-sym`, 1,920 cells) or
drop the globals from 128 to 112, or shrink `l-code`; the library cannot grow
without one of those. The source is 145,988 characters in 51 slices.

### B12 — The global names in the heap

**Done (2026-12-03).** The 128 global names (1,920 cells) moved from the
dictionary to a raw heap block of type `HT-RAW`; the name lengths (`l-sym-n`)
and the values (`l-vars`) stayed in DS at that batch. B13 later moved the
values to an `HT-ENV` block. `l-sym-addr` adds the block base, a
mixed `h-name=` compares a DS name with the heap name, and `h-copy-in` copies
a new name in. The block is allocated after `h-init`, before the native names,
and is a collector root; a raw block is marked but not scanned. The hot path
— loading and storing a global by slot — is unchanged.

**The result.** The compiler is 30,167 cells and **1,872 are free**, so the
move recovered 1,773 cells after its own code. The heap uses 1,924 cells for
the block (1,920 plus the header) out of 65,536. B13 later applied Phase 2
(the values in the heap, 384 cells, at the price of a segment switch per
global access); Phase 3 (library functions as LILA code in heap blocks) is
the policy for the library.

**The tests.** Names survive a collection at a low threshold; a new session
re-allocates the block and re-adds the native names; the global limit; a name
lookup that misses and still restores ES.

### B13 — The base library and the heap prelude

**Done (2026-12-04).** The plan of record is `LILALIB.md`. The profile got the
base library it was missing: `type`, `tostring`, `tonumber`, `error`,
`assert` and `floor`, all natives. The type-name strings and the
`<table>`/`<function>` words live in a small heap block that the collector
roots. `tostring` formats integers; a float is `-26` until a float formatter
lands. `tonumber` parses a decimal integer with an optional sign and returns
nil for the rest. `assert` and `error` throw the new code `-61`.

Phase 2 of the space plan was applied in the same batch: the 128 global values
(384 cells) moved from the dictionary to an `HT-ENV` heap block
(`l-varsblk`), and `v-load`/`v-store` wrap the access in one `ES` switch.
`gc-mark-globals` marks the block, so the collector scans the values.

The pure-LILA helpers are in `lila/native/lila-lib.lila`, a new TEXT object in
the config flash. The session compiles it only when the user types `!lib`
(about 17 seconds on the JS simulator, so not at every start). The prelude
defines `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`, `pi`, `insert`, `remove`,
`concat` and the tables `math`, `string` and `table`; the functions and
tables live in the heap, so they cost the dictionary nothing. Because there is
no dot syntax, the tables are reached with brackets: `math["abs"]`,
`string["sub"]`, `table["concat"]`.

The loader needs the prelude text at a stable address while the tokenizer
works, so `l-lib` copies the slice into an `HT-RAW` block, compiles from
there, and frees the block at the end. A board with an older flash has no
`lila-lib` slice; the session still starts, and `!lib` simply reports
nothing.

**The result.** The compiler is 31,401 cells and **638 are free**, 38 above
the 600-cell executable floor. The source is 153,341 characters in 54 slices;
the image is 107 slices. The batch cost more than the 1,000-cell target
because the base natives, the type strings and the loader were larger than
the estimate, even after Phase 2 recovered the value block. New library calls
should therefore be prelude functions unless they need the kernel.

**The tests.** 103 tests in `tests/native-lila.test.js` (the base library,
nil equality and `!lib`), 29 in `tests/native-lila-heap.test.js` (the values
block and the collector roots), 2 in `tests/native-lila-noram.test.js` and 8
in `tests/native-lila-slice.test.js` (the flash path of `!lib` and the
600-cell floor).

### B14 — Float conversions and the space survey

**Done (2026-12-04).** The base library gained no dictionary: the float work
lives in the prelude. `tostring(float)` formats four fixed decimals
(`1.5000`, `-2.2500`, `2.0000`), switches to scientific notation outside the
fixed-point range (`1.0000e6`, `5.0000e-5`) and names `nan`/`inf`/`-inf`.
`tonumber` accepts decimal fractions and exponents (`"1.5"`, `"-2.25"`,
`"1e3"`, `"0.0015"`). The prelude now spans three flash slices, and `l-lib`
walks the slice chain instead of assuming one slice; the pending source
survives a slice boundary.

Two language fixes came with it: the tokenizer now accepts a point after a
multi-digit integer part (`12.5`, `1000.0`, `12.5e2`), and equality with nil
is false/true as in Lua (`nil == 1`, `1 == nil`, `nil ~= 1`) while ordering
with nil is still `-26`. The internal `_isfloat` native lets the prelude pick
the float formatter.

The dictionary was trimmed by 129 cells: the pending-source cap went from
1,300 to 1,200 characters (100 cells) and the duplicate `s-true`/`s-false`/
`s-nil`/`s-table`/`s-func` strings were replaced by the type-name strings
(29 cells). The multi-slice loader and `_isfloat` cost some of that back.

**The result.** The compiler is 31,339 cells and **700 are free**, 100 above
the 600-cell floor. The source is 153,803 characters (108,918 after comments)
in 54 slices; the prelude is 4,787 characters in 3 slices; the image is 109
source slices (114 with the DICT snapshot).

**The space survey.** At B14 the boot loaded `dict`, `essentials` and `edit`.
Recompiling each slice on the booted image measures `essentials` at 3,028 DS
cells and `edit` at 5,133; B15 then removed edit from the boot. Lila needs only a subset of `essentials` and does
not need `edit` at all. `asm/editor.asm` is a native editor (1,928-word code
block, one 4 KB slice) that boots directly in `tests/editor.test.js` but is
parked; wiring it in would free 5,133 DS cells and 7 flash slices, at the cost
of `edit`/`xmodem`/`list`/`type-slice` being on-demand. A Lila-only boot
profile that skips `edit` and a reduced `essentials` is the next big space
step; the name-length move (128 cells) and the constant-string move (~254
cells) are the next cheap ones. `LILASTATUS` has the measured table.

**The tests.** 104 tests in `tests/native-lila.test.js` (the float
conversions, nil equality and the multi-digit literal), 29 in the heap file,
2 in the no-RAM file and 8 in the slice file.

### B15 — Heap source and bytecode, and the editor on demand

**Done (2026-12-05).** The pending-source buffer (`l-src`, 1,321 cells) and
the bytecode buffer (`l-code`, 1,024 cells) moved out of the dictionary into
`HT-RAW` heap blocks. `l-src@` reads the heap, `l-feed` copies a line into
it, and `l-tstart` copies the current token into `l-lbuf` only when the
parser, `compare`, `evaluate` or the string decoder needs a dictionary
address. The per-depth name buffers keep a function, assignment target or
`for` name stable while a nested body is compiled. The `l-code` block is
marked by the collector as a root, and `gc-mark-code` walks it for string and
function operands.

The Forth editor is no longer loaded at boot. The boot script now brings up
`start`, `dict`, `essentials` and calls `boot-once`; `boot-once` runs
`boot-finish` (the banner and BDOS setup) only when no dictionary
snapshot was adopted. The PS/2 reset/enable sequence is part of the BIOS now:
`binit` starts a non-blocking state machine that the console poll points
advance, so `boot-finish` no longer carries the keyboard setup. The `edit`
slice stays on flash and loads with `s" edit" need`, which is what the
segmented editor tests do. `cf-read-burst` moved to `essentials`, and the boot
block stays inside its fixed room.

Three related fixes came with the move: the top-level frame's flag now keeps
its heap bit when a call returns, `l-call-stmt` copies its name into a stable
buffer, and the tokenizer reads the source from the heap. `l-src`/`l-code`
are collector roots; nothing is left in the dictionary that the runtime
could free.

**The result.** The compiler is 29,799 cells and **7,381 are free**, 1,381
above the new 6,000-cell floor. The source is 155,711 characters (110,241
after comments) in 55 slices; the image is 110 source slices (112 with the
DICT snapshot). The dictionary after boot is at 0x5e44 and after the compiler
load at 0xd2ab. The boot no longer pays the editor's 5,133 DS cells.

**The tests.** The four LILA suites stay green (104 + 29 + 2 + 8 tests); the
segmented suite loads `edit` on demand and stays green, and the dictionary
snapshot tests are rebuilt around the smaller boot.

### B16 — Protected calls, dot syntax and the string helpers

**Done (2026-12-05).** `pcall(f, ...)` is a special form compiled to the new
`OP-PCALL` opcode. It saves the caller's continuation, frame, code block and
heap flag in one of eight records, calls `CALL`, and returns `true` plus the
results; a throw is caught in the session loop, which drops the protected
frame and resumes the caller with `false` and the numeric code. `error` and
`assert` print nothing while a protected call is active, so the message is
seen only at the top level. `assert` also takes its message in the Lua order,
`assert(v, msg)`, and prints it only when the test fails.

The dot form of an index landed at the same time: `a.b` compiles to the same
`TGET`/`TSET` as `a["b"]`, and the chain `t.a.b`, the assignment `t.a.b = v`
and the call `t.f(2)` all work. A field name must be a bare name, so `t.1` and
a trailing `t.` are `-20`.

The string helpers are split between the natives and the prelude. `_byte(s
[, i])` and `_char(n, ...)` are new natives (1-based bytes, a negative index
from the end, nil outside; `_char` takes `0..255`). The prelude adds
`string.upper`, `string.lower`, `string.rep(s, n [, sep])`,
`string.reverse` and `math.random`, and aliases `string.byte`/`string.char` to
the natives. `math.random` is a deterministic 15-bit LCG: no argument gives a
float in `[0, 1)`, one argument an integer in `1..m`, and two an integer in
`m..n`.

**The result.** The compiler is 31,387 cells and **5,794 are free**, 294 above
the new 5,500-cell floor. The source is 162,060 characters (115,889 after
comments) in 58 slices; the prelude is 5,769 characters in 3 slices; the image
is 113 slices (115 with the DICT snapshot). The batch cost 1,587 cells and
three source slices.

**The tests.** The four LILA suites stay green (106 + 29 + 2 + 8 tests); the
new tests cover dot reads/writes/calls, `pcall` success, failure, nesting and
native calls, and the string/random helpers in both the compiler and flash
paths.

## 5. The budgets

The figures below are the ones the plan starts from (measured at `c3a5e59`),
with the current column filled in after each batch:

| item | at `c3a5e59` | now (B16) | the rule |
|------|---------------|-----------|----------|
| free dictionary cells after `s" lila" need` | 21,556 | **4,651** | the executable floor is 4,600 after the boot menu and heap loader; new calls use the prelude or the native side |
| the compiler's own cells | 12,290 | **32,101** | the estimate of the batch |
| the source | 48,626 chars, 1,592 lines | **162,060 chars, 4,875 lines** | the longest line stays under 128 |
| the source slices | 25 (49–73) | 58 (52–109) | under 60 (the flash holds 512) |
| the image | 75 slices | 113 slices | no limit of its own |
| the tests | 1,060 | **1,148** | every batch adds tests, none are removed |

The estimate of the batches:

| batch | dictionary cells | source slices | new opcodes |
|-------|------------------|---------------|-------------|
| B1 the value stack | about 1,600 | 3 | 0 |
| B2 the operators | about 700 | 2 | 10 |
| B3 the functions | about 2,600 | 6 | 5 |
| B4 the numeric `for` | about 350 | 1 | 1 |
| B5 the multiple values | about 900 | 3 | 5 |
| B6 the iteration | about 800 | 2 | 1 |
| B7 the constructors | about 600 | 2 | 0 |
| B8 the local list and the closures | about 1,200 | 2 | 3 |
| **the total** | **about 8,800** | **about 21** | **25** |

B1 cost 1,319 cells and B2 1,535, which is about their estimate. **B3 cost
4,747 cells and nine slices, against an estimate of 2,600 and six**: the
frames, the pool of the names and the parse of the function statement cost
more than the plan allowed for. The rule says that a batch that goes over its
estimate by half stops and is measured before it goes on, and this one was
measured. **B4 cost 701 cells and one slice, against an estimate of 350 and
one**: the check of the loop and the parse of the statement cost twice what
the plan allowed for, and the frame of the top level came with it. **B5 cost
2,758 cells and seven slices, against an estimate of 900 and three**: the
six-cell header, the descriptor of every target, the second print opcode and
the vararg area cost more than the plan allowed for.

The consequence is in the table: the free cells are 3,430 after B5b, and the
rule wants at least 12,000 after every batch, so no batch from B5 on meets
it. The compiler is feature-complete, and the margin is what is left after B8. If the room ever has to grow again, the three
ways are:

- shrink `l-vstk` from 1,024 to 512 cells, which frees 512 cells and still
  allows about thirty nested calls with four locals each;
- move a part of the profile to the heap (the planned B5b moves the source
  text into the heap and gives back 768 dictionary cells; the name pool is
  the next candidate);
- let the estimate stand and lower the rule for the remaining batches with
  the measured figure recorded here.

The value stack is the cheapest; the source move is already planned, because
the user asked whether the heap can lift the 700-character limit.

The estimates are rough: the tables batch cost 1,475 cells and the collector
927, so the rule is that a batch that goes over its estimate by half stops and
is measured before it goes on.

The boot does not move: the profile is loaded from the flash, so its cells
are dictionary cells and not boot time. The heap is in the PSRAM and costs
no boot time either.

## 6. The risks and the fallbacks

| risk | what it costs | the fallback |
|------|---------------|-------------|
| the heap's ES juggling breaks the console or the FPU | the fetch of a body is the riskiest part of B3 | keep the bodies in a dictionary arena with a cap on the total code, or copy the body into the frame on entry (the value stack pays for it) |
| the value stack of 1,024 cells is too small | a deep recursion is -46 | make the stack 2,048 cells, at the price of 1,024 of the free cells |
| the function body does not fit in the line buffer | a body over about 1,000 cells is -37 | retarget the emitter at the heap, so a body is as big as the heap holds |
| the local name table of 32 names is too small | -45 | put the names in the heap instead of the dictionary |
| the collector's roots grow with the frames | a missed root is a lost value | mark the locals and the operand regions conservatively (every three-cell group as a value) instead of precisely |
| the bitwise operators on the 32-bit pair | a mistake in the shift's carry | the tests pin the 32-bit boundary cases; the kernel's `um*` and the shifts on the halves are enough |
| the estimate of a batch is too low | the dictionary runs out | the batches are committed one at a time, so a batch that does not fit is reworked on its own |
| the line buffer is the limit of a body's size | -37 for a long function | as above |

## 7. Out of scope

The plan covers the request and stops there. The following are not in it:

- the closures (B8 is optional and later);
- the metatables and the operator metamethods;
- the string, the table and the math libraries;
- the `goto`, the coroutines and the weak tables;
- the bracketed key in a table constructor (`{[k] = v}`) — a small extra that
  can follow B7;
- the tail calls (a `return f()` is a copy, not a jump);
- the integer subtype of Lua 5.4 (`math.maxinteger`, `1 // 0.0`, the
  `//` and `%` on the float boundary);
- the packing of the arguments of a call into a table;
- the `__tostring` of the tables.

## 8. The order of the work

1. **B1** — the value stack. The suite green, the figures measured, the
   documents refreshed, the commit pushed. **Done** (2026-12-01, `6fe704a`):
   the compiler is 13,609 cells, 20,237 are free, the source is 50,075
   characters in 25 slices, and the batch cost 1,319 cells.
2. **B2** — the operators, `break` and `repeat`. **Done** (2026-12-01): the
   compiler is 15,144 cells, 18,702 are free, the source is 57,876 characters
   in 29 slices, and the batch cost 1,535 cells and ten opcodes.
3. **B3** — the functions, `local` and `return`. The biggest batch; it may
   be split into two commits (the frames and the call first, the locals and
   the scope second), but it lands as one batch. **Done** (2026-12-01): the
   compiler is 19,891 cells, 13,094 are free, the source is 82,770 characters
   in 29 slices, and the batch cost 4,747 cells and five opcodes — against
   an estimate of 2,600 and six slices.
4. **B4** — the numeric `for`. **Done** (2026-12-02): the compiler is 20,592
   cells, 12,393 are free, the source is 88,725 characters in 30 slices, and
   the batch cost 701 cells and one opcode — against an estimate of 350 cells
   and one slice. The top level grew a frame, and the `repeat` inside a
   `repeat` bug of B2 is closed.
5. **B5** — the multiple values and the varargs. **Done** (2026-12-02): the
   compiler is 23,350 cells, 9,635 are free, the source is 108,390
   characters in 37 slices, and the batch cost 2,758 cells and seven opcodes
   — against an estimate of 900 cells and three slices. The frame grew its
   sixth cell and `SELECT` took opcode 53.
5a. **B5a** — the globals of a session. **Done** (2026-12-02): the limit is
   128 names, the compiler is 25,604 cells and 7,381 are free, and the batch
   cost 2,254 cells and no source slice.
5c. **B5c** — the nested assignment. **Done** (2026-12-02): `l-index` reads
   the intermediate places of `t[x][y] = z`; the compiler is 25,611 cells and
   7,374 are free, and the batch cost 7 cells and no source slice.
5b. **B5b** — the source text of a statement. **Done** (2026-12-02): the
   buffer is 1,536 cells (1,300 characters) and the token arrays hold 512;
   the compiler is 29,555 cells and 3,430 are free at the batch, the source
   is 119,754 characters in 41 slices, and the batch cost 2,089 cells and one
   slice. The environment of B9 later took 512 cells of the buffer back and
   trimmed the tokens to 448.
6. **B6** — the iteration over a table. **Done** (2026-12-02): `next`,
   `pairs`, `ipairs`, `nexti` and the generic `for ... in`; `FORSTEP` is
   opcode 54. The compiler is 27,002 cells and 5,983 are free, the source is
   116,583 characters in 39 slices, and the batch cost 1,391 cells and two
   slices — against an estimate of 800 and two.
7. **B7** — the table constructors. **Done** (2026-12-02): `{1, 2}`,
   `{x = 1}`, the mixed form and the last-field expansion; `TPACK` is opcode
   55. The compiler is 27,466 cells and 5,519 are free, the source is
   119,239 characters in 40 slices, and the batch cost 464 cells and one
   slice — against an estimate of 600 and two.
8. **B8** — the local list and the closures. **Done** (2026-12-03): the
   local list takes the values in order and pads with nil; a nested function
   copies the enclosing locals into an `HT-ENV` block and `LGETU`/`LSETU`
   read and write it; `CLOSURE` is opcode 58. The compiler is 30,926 cells
   and 1,113 are free, the source is 139,298 characters in 48 slices, and
   the batch cost 1,013 cells net and two slices; the name pool and the
   context stack moved into `slice-buf` and gave 689 cells back.
9. **B9** — the session environment. **Done** (2026-12-02): `!run`, `!list`,
   `!dir`, `!new`, `!help` and the numbered program buffer. The compiler is
   30,220 cells and 1,819 are free, the source is 133,093 characters in 46
   slices, and the batch cost 1,043 cells and three slices for V1; V2 added
   the saving commands and moved the token arrays into the kernel's slice
   buffer, which is why the compiler ends smaller than after V1. The value
   stack is 512 cells and the pending source 1,536.
9a. **The session usability follow-up.** **Done** (2026-12-03): the per-line
   prompt is gone, `Lila ready.` is printed once, an empty line is a no-op and
   `!quit`/`!cancel` are the exit; the global names are packed 15 bytes apart
   and the pending source is 1,472 cells.
10. **B10** — the minimal library. **Done** (2026-12-03): `log` and `substr`.
   The compiler is 31,373 cells and 666 are free, the source is 142,124
   characters in 49 slices, and the batch cost 406 cells and no slice. The
   free-cell test floor is 600 from here.
11. **B11** — far memory and the Forth FFI. **Done** (2026-12-03): `far`,
    `peek`, `poke`, `ptr`, `forth` and `flasterr`. The compiler is 31,940
    cells and 99 are free, the source is 145,988 characters in 51 slices, and
    the batch cost 567 cells after the recovery. The free-cell floor is 50.
12. **B12** — the global names in the heap. **Done** (2026-12-03): the
    1,920-cell name table moved to a raw heap block; the compiler is 30,167
    cells and 1,872 are free.
13. **B13** — the base library and the heap prelude. **Done** (2026-12-04):
    `type`, `tostring`, `tonumber`, `error`, `assert` and `floor`, the
    `!lib` prelude with the `math`/`string`/`table` tables, and the global
    values in an `HT-ENV` heap block. The compiler is 31,401 cells and 638
    were free; the source was 153,341 characters in 54 slices. The plan is
    `LILALIB.md`.
14. **B14** — float conversions and the space survey. **Done** (2026-12-04):
    float `tostring`/`tonumber` in the three-slice prelude, the multi-slice
    `l-lib`, `_isfloat`, Lua-like nil equality and the multi-digit float
    literal fix. The compiler is 31,339 cells and 700 were free; the source
    was 153,803 characters in 54 slices. The space survey is in `LILASTATUS`.
15. **B15** — heap source/bytecode and the editor on demand. **Done**
    (2026-12-05): `l-src` and `l-code` moved to `HT-RAW` heap blocks, the
    editor is no longer loaded at boot, `boot-once` keeps the BDOS setup (the
    keyboard setup is in the BIOS), and the padded name buffers keep nested
    definitions stable. The compiler
    is 29,799 cells and 7,381 are free, 1,381 above the 6,000-cell floor; the
    source is 155,711 characters in 55 slices and the image is 110 source
    slices.

After every batch:

- the whole suite runs (`node --test tests/native-lila.test.js` and the
  other LILA files);
- the figures are measured again and `LILASTATUS`, `LUAHEAP.md` and
  `USERFLASH.md` are refreshed;
- `LILATUTORIAL.md`, `lila/README.md`, `lila/native/README.md`,
  `lila/LILANATIVE.md`, `LUAPARITY.md` and `TYPEPLAN.md` follow the
  behaviour that landed;
- the batch is committed on its own and pushed. The user's own work in the
  tree is never part of a commit.

`LUAPARITY.md` §8 now lists the batches of this plan in the same order, with
the value stack and the operators before the functions, because the collector
needs the first and the short-circuit operators are cheapest on the second.
When the plan is done, §8 of `LUAPARITY.md` is replaced by the state of the
batches.
