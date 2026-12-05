# LILANATIVE — the on-device LILA compiler

`lila/native/lila-native.fth` is a self-contained LILA compiler and bytecode
VM that runs on Deep16 itself. It reads a Lua subset from the console, tokenizes
and parses it, emits bytecode into a dictionary buffer, and executes that
bytecode on a small VM. No host process participates in compiling or running
the program.

This note explains the language the profile accepts and how the implementation
works. `lila/native/README.md` is the short reference; `LILATUTORIAL.md` at
the root is the tutorial; `TYPEPLAN.md` is the
normative description of the three-cell value ABI; `tests/native-lila.test.js`
is the executable specification.

## Where it fits

The profile is the reference implementation of LILA. The gforth host
prototype — the whole language, with functions, closures, `local`, metatables
and a library — is archived in `archive/lila-host/`; it is not built and not
tested any more, and it is the design reference for the parts the device does
not have yet.

| | host prototype (archived) | native profile |
|---|---|---|
| entry point | `archive/lila-host/lila.fs`, `lila-load`, `lila-eval` | `lila/native/lila-native.fth`, the `lila` word |
| runs on | gforth on the host | DeepForth on Deep16 |
| input | source files or `s" ..."` | console lines |
| output | Forth, executed by gforth | bytecode, executed by the native VM |
| language | large Lua subset: tables, closures, libraries | small conformance subset |
| tests | none any more (`gforth archive/lila-host/test.fs` used to) | `node --test tests/native-lila.test.js` |

The native profile exists to prove that the target can compile and run LILA
without a host, and to pin the value ABI on 16-bit cells. It is not a port of
the whole language. Unsupported syntax is rejected with a negative code rather
than being given a different meaning.

## Running it

Load the compiler into a booted DeepForth and call `lila`. The word is a
session: it reads one line at a time, compiles that line and runs it, so every
line is a program of its own and the state carries from one line to the next:

```text
lila
Lila ready.
x = 3
y = x + 4 * 2
print(y)
11
print("a" .. "b" .. "c")
abc
print(z)
nil
```

`lila` prints `Lila ready.` once and then reads lines without a prompt; it
echoes a CR for the Return the user pressed, because the BIOS stops at the
Return without echoing the newline. An empty line is not a quit: `!quit` ends
the session. A line of spaces is whitespace, not a terminator.

A line that ends in the middle of a statement is not an error. The session
asks for another line and tries the whole pending source again, so a block can
be spread over as many lines as it takes; `!cancel` drops it:

```text
lila
Lila ready.
if x > 2 then
print("big")
end
big
```

The state that carries from line to line is the symbol table and the globals:
`x = 3` on one line and `print(x)` on the next work on the same `x`. The
strings live in the heap of segment `0xB000`, and the heap is emptied at the
start of a session, so a string assigned on one line is still there on the
next.

The collector that reclaims the room of the objects nothing points at is on
by default. It can be turned off at the DeepForth prompt, before a session:

```text
> lila-gc off
> lila
```

`lila-gc on` turns it on again, and `lila-gc true` and `lila-gc false` work
as well.

The regression test does the same thing in the JS simulator and needs no host
Lua:

```sh
node --test tests/native-lila.test.js
```

It boots the segmented D16D image, types the compiler in one line at a time,
runs a fixture whose expected output was captured from `lua5.4` 5.4.8, and
asserts that the run leaves the data stack at depth 0.

### Getting the compiler onto the board

The sliced source is 115,889 characters, so it does not fit in one source
slice (2,040 characters). There are two ways to get it onto the device.

**The config-flash catalog.** `scripts/make_slices.mjs` registers the
compiler as the TEXT object `lila`, and the optional prelude as `lila-lib`
after it, so every other object keeps its slice number. `npm run flash:slices`
writes the image to `0x200000` in the upper half of the on-board SPI flash and
leaves the bitstream and the boot image alone. After a power cycle:

```text
s" lila" need
Loading lila

 ok
```

`need` finds the object in the master directory and calls `screen`, which
reads the whole slice chain into `slice-buf` one slice at a time and
interprets it line by line. The chain is forty-six slices long, but the loader
has no length cap: it follows the links until the chain ends, and the source
text never sits in the dictionary. A board that already carries an older boot
loader needs `npm run flash:tile` for the new loader.

That cost lands on the data stack. In the D16SEG map the dictionary grows up
from `0x3FBA` and the data stack grows down from `0xEF80` in the same
region, so the dictionary and the stack share their cells. The old loader
reserved a 22,528-cell `text-buf` for the source text and took that room out
of the stack; the new loader keeps only the 2,048-cell `slice-buf` - and the
packed loader's own buffer is taken from the dictionary only when a packed
slice is actually loaded - so the gap between the two is 44,998 cells, where
the old loader left 12,257 of them free and the new one leaves 37,180. (The
old figure was measured before the kernel grew by 926 cells; the difference
between the two loaders, 22,515 cells, is unaffected by that.)

After the load the compiler has taken about 31.4k cells, leaving about 5,794
free in a D16D dictionary.

**XMODEM over the serial line.** `xmodem` lives in the `edit` slice, which is
loaded on demand with `s" edit" need` (the boot no longer brings it up). It
receives a file and runs it with
`included`, so sending `lila/native/lila-native.fth` as XMODEM-CRC leaves
the compiler in the dictionary without reflashing anything. This path also
keeps the received text in the dictionary, at one cell per character, so it
wants about 193k cells: the 162,060 characters plus the 31,387 of the
compiler. The D16D gap between the dictionary base and the stack top is
44,998 cells, so the compiler no longer fits through this path on a D16D
board; the flash catalog is the way in.

### Packed slices are future work

A source slice stores one character per cell, so the forty-six slices of
the compiler hold 93,840 characters. The slice type table already has
`PACKED` (type 8) and `p-screen` unpacks two characters per cell, which
would halve the compiler to twenty-one slices. It does not work yet:

- `p-screen` loads one slice at a time. `included` cannot span a definition
  across two calls, so a packed chain would have to be split on definition
  boundaries - and any later edit to the file would break that split.
- Nothing in the repository builds a PACKED object; `buildSlices` registers
  TEXT, BINARY and ULAW objects only.
- `screen`, the TEXT loader, interprets each line as it arrives, so chain
  boundaries do not matter there - only the 128-character limit of
  `evaluate` does.

The text path is used today. A packed loader that collects a whole chain
before including it is the obvious next step.

## The language

### Lexical structure

A program is a sequence of tokens. Whitespace (space, tab, CR, LF) separates
tokens. `--` starts a comment that runs to the next newline. There are five
token kinds:

| kind | token | examples |
|---:|---|---|
| 1 | decimal integer | `0`, `42`, `2147483647` |
| 2 | name | `x`, `total_2`, `print`, `while`, `_tmp` |
| 3 | string | `"abc"`, `""` |
| 4 | operator or punctuation | `+`, `==`, `..`, `(`, `,`, `=`, `[`, `{`, `#` |
| 5 | float | `1.5`, `0.25`, `1.5e3`, `1e3` |

Names start with an ASCII letter or `_` and continue with letters, digits or
`_`. They are case-sensitive. Numbers are unsigned decimal digit strings; a
leading `-` is the unary operator, not part of the literal. A float is one or
more integer digits, a point and at least one fraction digit, or an exponent,
or both; `12.5`, `1000.0` and `12.5e2` are literals, while `1.`, `.5` and
`1.5e` are rejected. The tokenizer scans all the integer digits before it
looks for the point. Strings are
double-quoted byte strings and carry the escape sequences listed under
[String escapes](#string-escapes). A newline inside a string is an error, and
so is an unterminated string.

The recognized operators and punctuation are:

```text
+  -  *  /  //  %  ^  ==  ~=  <  >  <=  >=  ..  (  )  ,  =
[  ]  {  }  #  ;  &  |  ~  <<  >>
```

`=` is assignment. It is not an equality operator; `==` is equality. There is
no `!=`. The brackets and braces belong to the table
syntax, `#` is the length or border operator, and `;` separates the statements
of a line. The bitwise operators are `&` (and), `|` (or), `~` (xor, and the
unary complement) and the shifts `<<` and `>>`.

Two names are literals rather than names: `true` and `false`. The parser
recognizes them where a value is expected and emits a boolean; a literal
cannot be the target of an assignment, so `true = 1` is `-21`.

Seven names are reserved words: `and`, `or`, `not`, `repeat`, `until`, `break`
and `for`. A name that is one of them is `-54`.

### Values

Every value is three cells, `( value1 value2 tag )`, matching `archive/lila-host/value.fs`:

| tag | kind | `value1` | `value2` |
|---:|---|---|---|
| 0 | nil | 0 | 0 |
| 1 | number | low 16 bits | high 16 bits |
| 2 | boolean | `0xFFFF` (true) or 0 (false) | 0 |
| 3 | string | address of the bytes | length |
| 4 | table | address of the table's slot block | 0 |
| 5 | float | low 16 bits | high 16 bits |
| 6 | function | address of the code block | 0 |

The values live in the profile's own stack, `l-vstk` (384 cells, `l-vsp` is
the top), not on the Forth data stack. The tag is the last cell of the three,
so a value is pushed as `(value1 value2 tag)` and read back the same way. The
stack is empty at every statement boundary, which is where the collector runs
— apart from the frames of the calls, which live on it as well.

A number is a signed 32-bit two's-complement value split into low and high
halves, with the high half on top — the same order as a DeepForth double. The
representable range is `-2147483648` through `2147483647`. Runtime arithmetic
wraps modulo 2^32; a *literal* outside `0 .. 2147483647` is rejected with code
`-22`, because the parser cannot store it without silently changing the
program.

A float is an IEEE 754 single-precision value, split into low and high halves
with the low half first and the high half on top — the order the kernel float
words use, so the pair can be handed to `f+`, `f-`, `f*`, `f/`, `f<`, `f=`,
`flog`, `fexp`, `s>f` and `f>s` unchanged. The kernel has to be an FPU image:
the compiler only loads on a board that carries the soft-float library.

One consequence: `-2147483648` cannot be written directly, because the parser
sees the positive literal `2147483648` before applying unary minus. Write
`-2147483647 - 1` instead; the runtime result is the minimum value.

A variable is a three-cell slot. Slots are zero-filled at the start of every
run, so an unassigned global reads as nil. A name that is not declared `local`
is a global; a local lives in the frame of the call that declares it.

A function is a block of the heap whose payload is
`[locals][parameters][cells][code...]`, and the value carries the address of
the payload. Two functions are equal when their blocks are the same, so a
function compared with itself is true and two functions of the same source are
not. A function prints as `<function>`.

A table is a block of slots, and the value carries the block's address. A
slot is seven cells:

```text
[ key value1 ][ key value2 ][ key tag ][ value value1 ][ value value2 ][ value tag ][ occupied ]
```

The key is a whole tagged value, so a number, a string, a boolean, a table or
a float can be a key. Two keys match when their tags are the same and their
payloads are equal: a number by its 32-bit value, a string by its bytes, a
boolean by its flag, and a table or a float by its payload. The last case
gives tables identity semantics, as in Lua. A nil key is rejected.

Truthiness follows Lua: only nil and boolean false are false. Every number,
including zero, is true, and every string, including the empty string, is true.

`print` writes each argument and separates arguments with a tab, then writes a
newline. Numbers print as signed 32-bit decimals, booleans as `true`/`false`,
nil as `nil`, and strings as their bytes. The output for those tags matches
Lua's `print`. Floats print with the kernel's `f.`, which writes the sign, the
integer part, exactly four decimals and a trailing space — `1.5000 `, not Lua's
`1.5`. A table prints as `<table>`, where Lua prints its address.

### Expressions

An expression is a primary, optionally negated with unary `-`, complemented
with unary `~` or measured with `#`, combined with binary operators:

```text
primary   := number | float | string | boolean | name | table | "(" expression ")"
            | primary "[" expression "]"
table     := "{" "}"
boolean   := "true" | "false"
length    := "length" "(" expression ")"
function  := "function" "(" params ")" block "end"
            | "function" name "(" params ")" block "end"
params    := name ( "," name )* | (empty)
unary     := "-" unary | "~" unary | "#" unary | "not" unary | primary
binary    := unary ( binop unary )*
```

`length(x)` is the same as `#x`: the length of a string and the border of a
table. The name is only a call when a `(` follows it, so a global named
`length` is still a global. It is compiled as the `LEN` opcode, so it costs
no bytecode of its own.

Precedence, from tightest to loosest:

| level | operators | associativity | emitted opcode |
|---:|---|---|---|
| 12 | `^` | right | `POW` |
| unary | `-` `~` `#` `not` | right | `NEG` `BNOT` `LEN` `NOT` |
| 10 | `*` `/` `//` `%` | left | `MUL` `DIV` `IDIV` `MOD` |
| 9 | `+` `-` | left | `ADD` `SUB` |
| 8 | `..` | right | `CONCAT` |
| 7 | `<<` `>>` | left | `SHL` `SHR` |
| 6 | `&` | left | `BAND` |
| 5 | `~` | left | `BXOR` |
| 4 | `\|` | left | `BOR` |
| 3 | `<` `>` `<=` `>=` `==` `~=` | left | `LT` `GT` `LE` `GE` `EQ` `NE` |
| 2 | `and` | left | `JFALSY` `POP1` |
| 1 | `or` | left | `JTRUTHY` `POP1` |

This ordering is Lua's: `..` sits below `+`/`-` and above the comparisons, `..`
is right-associative, so `"a" .. "b" .. "c"` groups as `"a" .. ("b" .. "c")`,
and `^` is tighter than the unary minus, so `-2 ^ 2` is `-(2 ^ 2)` and
answers `-4.0000`. The unary operators sit between the power and the
products, so `not 1 == 2` is `(not 1) == 2`, as in Lua.

**The short circuit.** `and` and `or` are the only operators that do not
always evaluate their right operand. `a and b` is `a` when `a` is falsy and
`b` otherwise; `a or b` is `a` when `a` is truthy and `b` otherwise. The
compiler emits the left operand, a jump and the right operand:

```text
and:  <a>; JFALSY L; POP1; <b>; L:
or:   <a>; JTRUTHY L; POP1; <b>; L:
```

The jump keeps the value, so it is the result of the expression when it
decides, and `POP1` drops the left value when the right one is the result.
Because the jump looks at the top of the value stack without taking it, the
handler is `v-peek` and a test.

**The bitwise operators.** `&`, `|`, `~` (the binary xor) and the unary `~`
(the complement) work on the 32-bit integers only, and a float or a string
operand is `-26`. The halves are combined apart, because the kernel's bit
words work on a single cell: `d+` and `d-` for the complement, which is
`-x-1`, and `lshift` and `rshift` for the shifts.

The count of a shift is the low half of the right operand masked with 31, so
the shift is modulo 32 as in Lua 5.4: a shift by 33 is a shift by 1 and a
shift by -1 is a shift by 31. The result wraps around the 32 bits. This is
the device's integer model, and it differs from a 64-bit Lua in the two
cases where the count is outside `0 .. 31`.

The table index binds tighter than every binary operator: `t[a + 1]` parses
the key as a whole expression, and `t[a][b]` chains. The key is parsed with
the parser's own state saved and put back, because a key that changed the
precedence would change how the *outer* expression is parsed.

`#` is a unary operator with the same precedence as the unary minus, so it
takes an operand at precedence 12. On a string it is the length in bytes; on a
table it is the *border* — the largest `n` for which the keys `1..n` are all
present — which is what the archived host prototype answered, not the count of
the entries. On anything else it is `-33`.

**The numeric tower.** Integers and floats are distinct types, as in Lua 5.4:

- `+`, `-` and `*` keep the type of their operands. A float operand makes the
  result a float; two integers give an integer.
- `/` always gives a float, even for two integers: `3 / 2` is `1.5000`.
- `^` always gives a float: `2 ^ 10` is `1024.0000`.
- `//` and `%` keep the type of their operands: `7 // 2` is the integer `3`,
  `7.5 // 2` is the float `3.0000`, `7 % 3` is the integer `1` and
  `7.5 % 2` is the float `1.5000`.
- A comparison between an integer and a float compares their numeric values:
  `2 == 2.0` is `true`.

Arithmetic and comparison reject a non-numeric operand with `-26`, so
`"a" + 1` is an error instead of a number built from the payload cells. `..`
needs two strings and rejects anything else with `-36`, as the archived host
prototype did.

`//` and `%` are computed in floating point and then rounded, because the
kernel has no 32-bit division: the quotient has to fit in a signed cell (`-25`
otherwise), and both operands have to be exactly representable as
single-precision floats. `7 % 3` is exact, but a quotient that needs more than
16 bits of integer precision is not.

Comparisons operate on the two payload cells as a signed 32-bit double when
both operands are integers, and on the float pair when either is a float.
Two strings compare by their bytes: the order is the order of the bytes, and a
prefix is the smaller string, as in Lua. Two booleans compare with `==` and
`~=`, as in Lua, but the ordering comparisons are not defined for them. Nil
and a mixture of types are not comparable and are rejected with `-26`.

### Statements

The statement forms are:

```text
assignment := name "=" expression
            | name "[" expression "]" "=" expression
print      := "print" "(" expression ( "," expression )* ")"
if         := "if" expression "then" block
              ( "elseif" expression "then" block )*
              ( "else" block )?
              "end"
while      := "while" expression "do" block "end"
repeat     := "repeat" block "until" expression
for        := "for" name "=" expression "," expression ( "," expression )? "do" block "end"
break      := "break"
do         := "do" block "end"
function   := "function" name "(" params ")" block "end"
locfunc    := "local" "function" name "(" params ")" block "end"
local      := "local" name ( "=" expression )?
return     := "return" expression?
```

`block` is a sequence of statements and stops at `end`, `else`, `elseif` or
`until`. A
program is a sequence of statements; the statements may be separated by `;`,
which is optional and may also be empty (`;;`). `print` needs at least one
argument; `print()` is an error. Assignment creates the global on first use.

An `if` chain is compiled by recursion: `l-if-part` compiles one arm — the
test, the `then`, the block — and then either the next arm or the `else`
block. The false jump of an arm goes to the next test, and the jump over the
arm goes to the end of the chain. The first arm whose test is true runs, and
the others do not.

An assignment to `t[key]` writes the table's entry instead of a global.
Assigning nil deletes the key, as in Lua. The target may not be chained:
`t[a][b] = v` is rejected with `-21`, because the parser has no way to name
the inner table as an assignment target. Reading a chained index is fine:
`t[a][b]` is a read of the table that `t[a]` names.

A table is built with a constructor. `{}` is the empty table, `{1, 2, 3}`
fills the array part at 1, 2 and 3, and `{name = "x"}` sets the string key
`"name"`. The two forms may be mixed, a trailing comma is allowed, and the
last field may give several values: they fill the array part from the current
index on, so `{1, f()}` appends all of `f()`'s results. A bracketed key,
`{[expr] = v}`, is not supported (`-9`).

**`repeat ... until`.** The body runs at least once, and the loop ends when
the condition is true. The compiler emits the body, the condition and a `JZ`
back to the top of the body:

```text
<top>:  <body>
        <condition>
        JZ <top>
```

The condition is parsed with the body's scope still open, so it sees the
locals of the body. A `repeat` without an `until` is
`-55`.

**`for`.** The numeric form, in the two shapes:

```text
for i = a, b do ... end
for i = a, b, s do ... end
```

The bounds and the step are evaluated once, before the loop. The loop is
inclusive: it runs for `a`, `a+s`, ... while the control variable is `<= b`
when the step is positive and `>= b` when it is negative. A step of zero is
`-52`, and the bounds and the step have to be integers: a float bound is
`-51`. Lua makes the control variable a float when a bound is a float; the
device's loop variable is an integer.

The control variable is a local of the loop body, so a global of the same name
is untouched and the name is not visible after the loop. The loop keeps three
locals of the frame: the control variable that the program sees, and the limit
and the step, which are hidden right after it.

The control variable is the counter of the loop: a body that changes it moves
the loop, and the next iteration counts from the new value. Lua keeps a
counter of its own and only copies the value into the variable, so a change of
the variable does not move the loop there. The archived host prototype behaves
like the device, and the device follows the host.

The compiler emits the initialisation and then the loop:

```text
<top>:  FORCHK <end> <the slot of the control variable>
        <body>
        <the control variable> = <the control variable> + <the step>
        JMP <top>
```

`FORCHK` reads the three locals, refuses a step of zero and jumps to the end
of the loop when the control variable has passed the limit.

**`for ... in`.** The generic form iterates with an iterator function:

```text
for k, v in pairs(t) do ... end
for i, v in ipairs(t) do ... end
```

The expression list is evaluated once and gives three values: the iterator,
the state and the first control. They live in three hidden locals of the
loop. Each turn calls the iterator with the state and the control, and
`FORSTEP` puts the first result into the control local and the results into
the loop variables; the loop ends when the first result is nil. The loop
variables are locals of the body and are gone after the loop.

The iterator and the state are what make `pairs` and `ipairs` need no
closure: `pairs(t)` gives `next, t, nil`, and `ipairs(t)` gives `nexti, t, 0`.
`next(t, k)` walks the slots of the table after the key `k`; `nexti(t, i)`
answers `i+1` and the value at it, or nil at the first hole. `next` on a
value that is not a table is `-49`, and a key that is not in the table is
`-50`. A generic `for` without `in` is `-56`.

The natives are globals of the session: they are function values with the
code block 0 and a native id, so a program can pass `pairs` around, and an
assignment to the name shadows it. A call of a native does not build a frame:
the call handler dispatches on the id and trims the results with the keep
flag, like a `RET`. The table natives are `next`, `pairs`, `ipairs` and
`nexti`; `log`, `substr`, `type`, `tostring`, `tonumber`, `error`, `assert`,
`floor` and `_isfloat` are the library natives; `far`, `peek`, `poke`, `ptr`,
`forth` and `flasterr` are the device natives. `_isfloat` is the small
predicate the prelude uses to pick the float formatter. `log` converts an
integer with `v-i2f` and
calls the kernel's `FLOG`; `substr` computes the clamped range, allocates a
block with `h-str` and copies the bytes with `hmove`. `type` maps the tag
through `l-typec` to one of the ten type-name strings in the heap; `tostring`
shares those strings and formats an integer with the kernel's pictured-number
words; `tonumber` parses the leading decimal digits after an optional sign and
returns nil when anything else is left; `error` and `assert` print their
message and throw `-61`; `floor` uses `v-ffloor`. The optional prelude
(`!lib`) adds LILA functions in the heap on top of these; they are not
natives. The prelude's `tostring` and `tonumber` shadow the native names with
float-aware LILA functions.

**`break`.** It needs no opcode: the compiler keeps a stack of the jump slots
of the loops it is inside and emits a `JMP` that it patches when the loop
ends. A loop remembers where the list of its breaks starts, so the breaks of
the inner loop are patched first and the outer ones when the outer loop ends.
A `break` outside a loop is `-43`.

**`function`.** Three forms:

```text
function name(a, b) ... end          a global, as in Lua
local function name(a, b) ... end     a local
f = function(a, b) ... end            an anonymous function, a value
```

A call is a name and a `(` directly after it, with no space: `f(1)`, not
`f (1)`. This is the rule of the archived host prototype, and it keeps the
tokenizer's job small.

The parameters are the first locals of the call. A call with fewer arguments
fills the missing ones with nil, and a call with more drops the extra ones.
The body is compiled into the tail of the line buffer and copied into a block
of the heap when it ends, so the code of a function costs the line no room of
its own. The body is compiled *before* the function is stored, so the body may
assign to the name of the function that is being defined.

**`local`.** `local x = expr` evaluates the expression before the name
becomes visible, so `local x = x + 1` reads the outer `x`. `local x` without
a value declares nil. A block — `if`, `while`, `do`, `repeat`, the body of a
function — opens a scope, and the locals of a block die with it.

A list declares several names at once: `local a, b = f()` takes the values
in order, a missing value is nil, and a group at the end expands. The
expressions are parsed before the names are declared, so the outer binding is
what they read.

**The closures.** A nested function reads the locals of the function that
holds it. The values are copied into an environment block when the closure
is made, so the host function may return and the closure keeps them. The
environment is per closure: two closures made by the same call do not share
a cell, so a write through one is not seen through the other. Only the
immediate parent is searched, a function captures at most four names (-45),
and the name of a `local function` is still not visible in its own body.

**`return`.** It may appear anywhere in a function, including inside a block;
Lua rejects a `return` that is not the last statement of a block, and the
profile takes it anywhere. A function without a `return` gives no values, so
it is nil in a single-value context and an empty group in a multi-value
context. A `return` outside a function is `-42`, and a `local` outside a
function is `-44`.

**Multiple values.** `return a, b` gives two values, and a call may be the
last expression of a list: `f(g(), h())` keeps all of `h()`'s values and the
first of `g()`'s. A call in a single-value context keeps its first value. The
targets of a multiple assignment are names, locals and indexed places:

```text
a, b = 1, 2
t[1], x = 10, 20
i, t[i] = 2, 3      -- the key is the old i
```

Every target's table and key are evaluated before any store. An indexed
place may be nested: `t[a][b] = v` reads `t[a]` first, and a chain of any
depth works, in the single assignment and in the target list alike. A target
that gets no value is nil, and the extra values are dropped. The target list
may start with `local`: `local a, b = ...` declares both names.

**The varargs.** A function declared `function f(a, ...)` receives the
arguments beyond `a` as a group. `...` is the first vararg in a single-value
context and the whole group in a multi-value context; `return ...` returns
them, and `f(...)` passes them on as the whole argument list. `select("#",
...)` is their number, `select(n, ...)` is the group from the n-th on, and a
negative `n` counts from the end. An index of `0`, or a negative index past
the start, is `-48`; an index past the end is the empty group. `...` in a
function that is not a vararg function is `-47`.

There is no method call and no `goto`. The chained assignment `a = b = 1` is
rejected, but a list of targets and a generic `for ... in` work.

`if` requires `then`; `else` is optional; `end` is required. `while` requires
`do` and re-evaluates its condition before each iteration. `repeat` requires
`until` and a condition. `for` requires the `=`, the two bounds, the `do` and
the `end`; the step is optional. `do ... end` groups
statements and opens a scope, like every other block. Because braces and
indentation are not
part of the grammar, a one-line program is as valid as a multi-line one:

```text
i = 1 total = 0 while i <= 5 do total = total + i i = i + 1 end print(total)
```

prints `15`.

### Standard library

The profile has a small base library and an optional LILA prelude. The base
calls are natives, so they are always available:

| call | result |
|---|---|
| `log(x)` | the natural logarithm of an integer or a float, as a float |
| `substr(s, i [, j])` | the bytes of `s` from `i` through `j`, 1-based |
| `type(x)` | `"nil"`, `"number"`, `"boolean"`, `"string"`, `"table"` or `"function"` |
| `tostring(x)` | a string; an integer in decimal; `"nil"`, `"true"`, `"false"`, `"<table>"` or `"<function>"`; the prelude adds floats |
| `tonumber(s)` | a decimal integer parsed from `s`, or nil; the prelude adds decimal fractions and exponents |
| `error(x)` | print `x` and throw `-61` |
| `assert(v [, msg])` | when `v` is false or nil, print `msg` (or `assertion failed`) and throw `-61` |
| `floor(x)` | the floor of a float, or an integer unchanged |
| `pcall(f, ...)` | `true` and the results, or `false` and the numeric error code |
| `_byte(s [, i])` | the byte at `i` (1-based, negative from the end), or nil |
| `_char(n, ...)` | a string of the bytes `0..255` |

`substr` follows Lua's `string.sub`: a negative index counts from the end,
the range is clamped to the string, an empty range gives `""`, and a missing
`j` is the end of the string. `log(0)` is `-inf` and `log(-1)` is `nan`, as
the FPU gives them. The base `tostring` has no float formatter, so a float is
`-26`; the base `tonumber` parses integers only, so `"1.5"` is nil. The
prelude replaces both with float-aware versions. A value that does not fit
the 32-bit integer range is nil.

The calls are ordinary globals, so a program may shadow them, except `pcall`,
which is a special form rather than a value. The namespace tables are ordinary
tables, and the dot form is available: `math.abs` is `math["abs"]`, `t.a.b` is
`t["a"]["b"]`, and `t.f(2)` calls a function held in a field. A field name must
be a bare name; `t.1` and a trailing `t.` are `-20`.

`pcall` returns `true` plus the results of a normal call, or `false` plus the
numeric error code of a throw. `error` and `assert` print nothing while a
protected call is active, so the message reaches the console only when the
error escapes to the top level. The protected frames nest up to eight deep;
a failure restores the caller's code block, frame and heap flag and resumes
with `false` and the code.

`_byte` is 1-based, counts a negative index from the end, defaults to 1 and
gives nil outside the string. `_char` takes integers in `0..255` and returns
their bytes; `_char()` is `""`. The prelude's `string.upper`, `lower`,
`rep(s, n [, sep])` and `reverse` are byte-wise and ASCII-only, and
`string.byte`/`string.char` alias the natives.

#### The optional prelude (`!lib`)

The rest of the library is `lila/native/lila-lib.lila`, a TEXT object in the
config flash. The session compiles it only when the user types `!lib`; the
three-slice prelude takes about two minutes on the JS simulator, and a session
that does not use it does not pay that. The functions, tables and strings live
in the heap, so the prelude costs the dictionary nothing.

| global | result |
|---|---|
| `abs(x)`, `min(a, ...)`, `max(a, ...)` | the obvious numeric helpers |
| `sqrt(x)`, `exp(x)` | floats, over the `^` operator |
| `ceil(x)` | the ceiling of a float, or an integer unchanged |
| `pi` | `3.14159` |
| `insert(t, v)`, `insert(t, i, v)`, `remove(t, i)`, `concat(t, sep, i, j)` | list helpers |
| `math["abs"]`, `"min"`, `"max"`, `"log"`, `"sqrt"`, `"exp"`, `"floor"`, `"ceil"`, `"pi"`, `"random"` | the `math` table |
| `string["sub"]`, `"upper"`, `"lower"`, `"rep"`, `"reverse"`, `"byte"`, `"char"` | the `string` table |
| `table["insert"]`, `"remove"`, `"concat"` | the `table` table |
| `tostring(float)`, `tonumber("1.5")` | four-decimal fixed point, scientific notation outside the range, and decimal/exponent parsing |

`min`/`max`/`concat`/`insert`/`remove` accept the optional arguments of the
Lua calls they mirror where the language can express them. `!lib` is
idempotent: a second `!lib` reports that the library is already loaded.

The float formatter follows `print`: `1.5000`, `-2.2500`, `2.0000`; values
outside the fixed-point range use scientific notation (`1.0000e6`,
`5.0000e-5`), and `nan`/`inf`/`-inf` are named. `tonumber` accepts decimal
fractions and exponents (`"1.5"`, `"-2.25"`, `"1e3"`, `"0.0015"`). The
prelude splits the parser into small functions because one function body must
fit the 1,200-character pending-source buffer. A float literal whose integer
part exceeds 32767 is still wrong in the kernel builder; use exponent notation
(`3.2768e4`) for those values.

### Far memory and Forth calls

The profile can reach the machine, not just the language. These are device
extensions; Lua has no equivalent.

| call | meaning |
|---|---|
| `far(seg, off)` | pack a segment and an offset into a 32-bit address; each `0..65535`, else `-58` |
| `peek(a)` | the 16-bit cell at a far address |
| `poke(a, v)` | write the low 16 bits of `v` at a far address |
| `ptr(x)` | the far address of a string's bytes, a table's payload or a function's code block, in segment `0xB000` |
| `forth("name", args...)` | call a Forth word and return its stack effect as a group |
| `flasterr()` | the code of the last Forth throw, 0 after a success |

The address is `segment:offset`, physical `seg*16 + off`. Memory is
word-addressed: there is no far byte, and a 32-bit value is two `peek`s or
`poke`s. Every access restores ES to the console segment. A write to segment
`0x1000` (the dictionary), `0x2000` (the stack) or `0x3000` (the BIOS) can
crash the board; the calls are deliberately unsandboxed.

`forth` pushes its arguments as 16-bit cells, runs the word under `catch`,
and returns every cell it left as a group. An argument that is not a 16-bit
integer is `-26`; a Forth throw is `-60`. A word that re-enters the session
(`lila`, `quit`, `load`, `include`) or leaves the return stack unbalanced is
unsupported. The name is resolved through the kernel's `'` and `evaluate`
(`"' name"`), because the kernel's `find` in this build returns one cell
instead of the xt and the flag; a name that is not found reports the kernel's
`-13` and prints its message.

### Examples

```lua
x = 3
y = x + 4 * 2
if y > 10 then print(y) else print(0) end
while x < 6 do x = x + 1 end
print(x)
print("a" .. "b")
print("a" .. "b" .. "c")
print(y > 10)
print(1 ~= 2, 2 <= 2)
print(-y)
print((1 + 2) * 3)
```

Output:

```text
11
6
ab
abc
true
true	true
-11
9
```

Lua truthiness and nil defaults:

```lua
if 0 then print("zero is true") else print("no") end
print(undefined_global)
```

```text
zero is true
nil
```

A 32-bit payload survives parsing, arithmetic and printing:

```lua
print(70000)
print(100000 * 3)
print(2147483647)
print(-2147483647)
print(65536 + 1)
print(-1 < 0, 100000 > 99999)
```

```text
70000
300000
2147483647
-2147483647
65537
true	true
```

Floats print with the kernel's `f.`, so they carry four decimals and a
trailing space:

```lua
print(1.5)
print(1.5e3)
print(3 / 2)
print(2 ^ 10)
print(1.5 + 2)
print(7 // 2)
print(7.5 // 2)
print(7 % 3)
print(7.5 % 2)
print(-2 ^ 2)
```

```text
1.5000 
1500.0000 
1.5000 
1024.0000 
3.5000 
3
3.0000 
1
1.5000 
-4.0000 
```

The functions, the locals and the `return`:

```lua
function fact(n)
  if n <= 1 then return 1 end
  return n * fact(n - 1)
end
print(fact(5))
function greet(name) print("hi " .. name) end
greet("you")
x = 5
function show() local x = 10 print(x) end
show()
print(x)
```

```text
120
hi you
10
5
```

### What is rejected

The profile has no fallback interpretation. These constructs are recognized
only far enough to reject them:

| construct | example | code |
|---|---|---|
| a reserved word as a name | `and = 1` | -54 |
| a `break` outside a loop | `break` | -43 |
| a `repeat` without an `until` | `repeat print(1) end` | -55 |
| a float bound of a `for` | `for i = 1, 3.5 do print(i) end` | -51 |
| a step of zero | `for i = 1, 3, 0 do print(i) end` | -52 |
| a `local` outside a function | `local x = 1` | -44 |
| a `return` outside a function | `return 1` | -42 |
| a call of a value that is not a function | `x = 5 x(1)` | -41 |
| a missing `]` | `t["x" = 1` | -28 |
| more than four captured names | five enclosing locals in one closure | -45 |
| `...` outside a vararg function | `print(...)` | -47 |
| `select` with an index of zero | `select(0, ...)` | -48 |
| `select` with a negative index past the start | `select(-4, ...)` in `v(1, 2, 3)` | -48 |
| a non-table before `[` | `t = 5` then `t["x"]` | -29 |
| a nil key | `t[nil] = 1` | -30 |
| a table that does not fit in the heap | a session that exhausts the heap | -34 |
| `#` on a number | `print(#5)` | -33 |
| a float without a leading digit | `print(.5)` | -9 |
| newline inside a string | `print("a` / `b")` | -3 |
| an unknown escape | `print("\\q")` | -4 |
| a `\x` with one digit | `print("\\x4")` | -4 |
| a decimal escape over 255 | `print("\\300")` | -4 |
| a `\u` without the brace | `print("\\u{41")` | -4 |
| a code point over `0xFFFF` | `print("\\u{10000}")` | -4 |
| literal above `2147483647` | `print(2147483648)` | -22 |
| a float with a trailing point | `print(1.)` | -20 |
| a float with a malformed exponent | `print(1.5e)` | -20 |
| division by zero | `print(1 / 0)` | -24 |
| a quotient that does not fit in a cell | `print(100000 // 1)` | -25 |
| a non-numeric operand | `print("a" + 1)` | -26 |
| a string and a number in a comparison | `print("a" == 1)` | -26 |
| two booleans in order | `print(true < false)` | -26 |
| a literal as the target of an assignment | `true = 1` | -21 |

A source that ends in the middle of a statement is not in this table: it is
`-23`, and the session asks for another line instead of rejecting the
program. `if 1 then print(1)` on its own, `while 1 do print(1)` and
`print((1 + 2)` are all such sources, as is `x =` and `print(1`.

A comment-only source and an empty source compile to a single `HALT` and print
nothing.

### Differences from Lua 5.4

The profile follows Lua for the constructs it accepts, with these deliberate
exceptions:

- **Floats are single-precision.** Lua's floats are doubles, so a literal
  beyond the single-precision range or with more than seven significant digits
  is rounded here, and `0.1 + 0.2` is not exactly `0.3`.
- **Floats print with four decimals.** The kernel's `f.` writes `1.5000 `, not
  Lua's `1.5`.
- **`//` and `%` go through the float path.** The quotient has to fit in a
  signed cell and the operands have to be exactly representable as
  single-precision floats.
- **Comparisons answer for strings and booleans.** `==` and the relationals
  compare two strings by their bytes and two booleans by their flag, as Lua
  does; the ordering comparisons are not defined for booleans and are
  rejected with `-26`. Equality and inequality with nil follow Lua:
  `nil == 1` and `1 == nil` are false, `nil ~= 1` and `1 ~= nil` are true.
  The ordering comparisons with nil are `-26`, and so is a comparison of two
  different non-nil types (Lua answers false for those).
- **Literals are range-checked.** `2147483648` is rejected with `-22` instead
  of wrapping to `-2147483648`, and `-2147483648` therefore has to be written
  as `-2147483647 - 1`. Runtime arithmetic still wraps, and it wraps at 32
  bits rather than Lua's 64.
- **Arithmetic rejects a non-numeric operand.** `1 + "a"` raises `-26`.
- **The bitwise operators work on the 32-bit integers only.** A float or a
  string operand is `-26`, as it is in Lua, but Lua's integers are 64-bit, so
  the results differ above 32 bits: `1 << 32` is `1` here and `4294967296` in
  Lua.
- **The count of a shift is taken modulo 32.** A shift by 33 is a shift by 1
  and a shift by -1 is a shift by 31. Lua clamps the count instead: a shift by
  32 is 0 and a shift by -1 is 0.
- **The power is a float, so it cannot be a bitwise operand.** `2 ^ 3 & 1` is
  `-26` here, because `^` gives a float; Lua's `2 ^ 3` is the integer 8 and
  the whole expression is 0.
- **`print()` prints an empty line.** Lua allows it and does the same.
- **A closure copies its environment.** `local a, b = 1, 2` works, and a
  nested function reads the enclosing locals; but two closures made by the
  same call have separate copies, so they do not share a write. Only the
  immediate parent is searched, the environment holds at most four names
  (-45), and `local function` is still not visible in its own body.
- **A function without `return` gives no values.** That matches Lua: it is
  nil in a single-value context and an empty group in a multi-value context.
- **Reading an unknown global creates a slot.** The value is nil, as in Lua,
  but the name is consumed from the 16-name budget.
- **A `\u` code point is at most `0xFFFF`.** Lua allows the whole range up to
  `0x7FFFFFFF`, with surrogate pairs for the astral planes; a larger code
  point is `-4` here.
- **`\z` cannot skip a line feed.** The native source is line-based, so the
  tokenizer rejects the line feed inside the string before the decoder runs.
- **A table grows, but the heap is finite.** The tables live in a heap in the
  PSRAM of segment `0xB000` (`LUAHEAP.md`): a table starts with eight slots
  and doubles them when three quarters of them are taken, so a table has as
  many entries as the memory allows. The heap holds about 960 tables, and a
  session that asks for more gets `-34`. A board without RAM in that segment
  cannot have tables at all: the session reports `-35` and does not start.
  The archived host prototype's tables grew as well, but it had a collector
  and a different memory.
- **A bracketed key in a constructor is rejected.** `{[k] = v}` is `-9`;
  `{1, 2}` and `{name = "x"}` work.
- **Nested assignment works.** `t["a"]["b"] = 1` reads `t["a"]` and then
  stores into it; every intermediate place is read before the value is, so
  the keys are the values they had before the statement.
- **A table prints as `<table>`.** Lua prints its address.
- **A function prints as `<function>`.** Lua prints its address.
- **A closure copies the enclosing locals when it is made.** The host
  function may return, and the closure keeps the values; but a second closure
  from the same call has a copy of its own, so the two do not share a cell.
  Only the immediate parent is searched, the environment holds at most four
  names (-45), and the name of a `local function` is still not visible in its
  own body.
- **A call has no space before its parenthesis.** `f(1)` is a call and `f (1)`
  is not. This is the rule of the archived host prototype.
- **`return` may appear anywhere in a function.** Lua requires it to be the
  last statement of a block.
- **The bounds of a numeric `for` have to be integers.** A float bound is
  `-51` here; Lua makes the control variable a float and counts in floats.
- **The control variable of a numeric `for` is the counter of the loop.** A
  body that changes it moves the loop, and the next iteration counts from the
  new value. Lua keeps a counter of its own and only copies the value into
  the variable, so a change of the variable does not move the loop there. The
  archived host prototype behaves like the device.
- **There is no long string, long comment, or full library.** The long forms
  are rejected with a code. The base library has `type`, `tostring`,
  `tonumber`, `error`, `assert`, `floor`, `log` and `substr`, and the optional
  `!lib` prelude adds the math, string and table helpers; `pcall` is present
  as a special form, while the Lua pattern engine, the full string library and
  the metatables are still absent. The multiple values,
  the varargs, the multiple assignment, the nested assignment, the generic
  `for`, the local list and the closures are implemented.

## How it is implemented

### Pipeline

```text
console lines
    |
    v
  l-read            read the line, echo the CR, append it to l-src
    |
    v
l-tokenize          l-src -> l-tok-a / l-tok-n / l-tok-k
    |
    v
  l-program         recursive descent, emits cells into l-code
    |
    v
   l-run            fetch, dispatch, execute
    |
    v
  console output
```

There is no AST or intermediate representation. Parsing and code generation
are one pass: each grammar production appends opcodes and operands directly to
`l-code`. The source and bytecode live in `HT-RAW` heap blocks; the rest of the
compiler state is in fixed arrays, so a run allocates only the blocks the
session starts with.

The session loop is `l-session`: read a line, compile it, run it, repeat. A
compile that ends in the middle of a statement throws `-23`; the session then
reads another line and compiles the whole pending source again. That is what
lets a block span several lines, and it is why the pending source is kept in
`l-src` until it compiles.

### Storage

`create`/`allot` count cells, so on Deep16 each entry below is a 16-bit cell.

| array | cells | use |
|---|---:|---|
| `l-src` | 1,321 in the heap | concatenated source, LF after each line, `HT-RAW` |
| `l-tok-a`, `l-tok-n`, `l-tok-k` | 448 each, in `slice-buf` | token start, length, kind |
| `l-code` | 1,024 in the heap | bytecode, `HT-RAW` |
| `l-vstk` | 384 | the value stack of the VM: 128 values |
| `l-symblk` | 1,920 in the heap | 128 name entries of 15 bytes, in a raw `HT-RAW` block |
| `l-sym-n` | 128 | name lengths |
| `l-varsblk` | 384 in the heap | 128 three-cell slots, in an `HT-ENV` block |

The protected-call records are six fixed arrays of eight cells (`l-pfb`,
`l-ppc`, `l-pfp`, `l-pcb`, `l-pheap`, `l-pkeep`) plus the count `l-pn`.

The tables and the strings are not in this table any more: they live in the
heap of segment `0xB000` (`LUAHEAP.md`).

The rest are scalar variables for parser and VM state. The arrays account for
most of the compiler's footprint. On the D16SEG image used by the test, the
booted kernel has `here = 0x5e44`: the boot loader keeps no copy of the
source text in the dictionary, and 37,180 of the 44,998 cells between the
dictionary base `0x3fba` and the ceiling `0xef80` are still free. Loading
the compiler from the flash takes 31,387 cells, leaving 5,794 free; typing
it in takes the same number of cells plus the source text in the dictionary.

### The heap

The tables and the strings of a session live in a heap in the PSRAM of segment
`0xB000`: 65,536
cells that the rest of the system does not use. A block in the heap carries
the archived host prototype's four-cell header `[next][size][mark][type]`, so a
collector can be added later without changing the representation; `mark` is
used by the collector now. The allocator is a bump pointer with a first-fit free list:
`halloc` takes a block from the free list or from the bump pointer, `hfree`
gives it back, and a block that is much bigger than needed is split. The
blocks tile the room from 0 to the bump pointer, so the collector can walk the
heap by address.

A table is two blocks: a four-cell payload `[capacity][slots][count][flags]`
and a slot array of seven cells per slot (`[k1][k2][ktag][v1][v2][vtag]
[occupied]`). A table's value is the payload address of its own block. The
capacity starts at eight and doubles when three quarters of the slots are
taken, so a table grows until the memory runs out.

A string is one block: a payload of `[length][bytes...]`. The value of a
string is the address of the bytes and their length, as in the archived host
prototype (`archive/lila-host/value.fs`), and the bytecode carries the address
of the payload, so the runtime reads the length from the first cell of the
block. The literal is
compiled in two passes: the first counts the bytes, so the block is exactly
the size of the string, and the second writes them. A concatenation allocates
a new block and copies the two operands into it. The kernel's `type` and
`compare` read the dictionary and cannot reach the heap, so the profile
prints and compares the bytes itself.

The access layer is plain Forth: `hget` and `hset` point ES at the heap
segment with `seg-base!`, use the kernel's `es@` and `es!`, and point ES back
at the I/O window. No kernel word was needed for the heap.

The heap is emptied at the start of every session. A table or a string that is
dropped keeps its block until the collector runs: the collector is the
archived host prototype's mark and sweep, and it reclaims the blocks that
nothing points at. A session
that creates hundreds of tables, or that keeps concatenating, exhausts the
heap between two collections and is told so with `-34`; a board without RAM in
the segment is told `-35` and cannot start a session at all.

### The collector

The collector is the archived host prototype's mark and sweep
(`archive/lila-host/gc.fs`) with one change:
the roots are known exactly, because it runs at a **statement boundary**,
where the value stack is empty apart from the frames of the calls.

- The compiler emits a collection point after every statement (the opcode
  `COLLECT`, 30), the same place the archived host prototype emitted
  `lila-gc-maybe` after every statement. A statement inside a loop body gets
  one for every iteration.
- The roots are the globals of the session, the string literals of the line
  that is running and the chain of the frames of the calls. The literals live
  in the bytecode as the operand of `PUSHS`, so the bytecode is walked with a
  table of the opcode sizes. The frames live on the value stack, and the
  collector walks them from the innermost out: every frame holds the code
  block of the function that runs and its locals.
- The code blocks of the functions that the line defines are roots as well:
  they live in the bytecode as the operand of `FUNC`.
- The mark is precise: a string (tag 3) points at its bytes, a table (tag 4)
  at its payload, a function (tag 6) at its code block. A table that is marked
  has its slot array marked and its
  occupied slots scanned, so a deleted key does not keep its value alive. A
  table may hold a table, so the state of the table that is marked is kept on
  the return stack while its slots are walked.
- The sweep walks the heap by address, gives the blocks that were not marked
  back to the free list and merges two free blocks that follow each other —
  without that, the strings that grow in a loop never fit again.
- It runs when the heap is three quarters full (49,152 of the 65,536 cells),
  the same threshold as the table growth. A quarter of the segment has to be
  used again before the next collection, so a heap that is full of live data
  is not swept again and again. The cells in use are counted unsigned: a heap
  of more than 32 K cells has a negative number in a signed cell. The two
  numbers are variables (`l-gcthresh` and `l-gcgrow`), so that a test can make
  a collection happen at a chosen moment.

The collector is **on by default** and can be turned off at the DeepForth
prompt, before a session:

```
lila-gc off      the heap grows, nothing is reclaimed
lila-gc on       the collector runs between the statements
```

The word takes the name of the flag and runs it, so `lila-gc true` and
`lila-gc false` work as well. `on` and `off` are the profile's own words: the
kernel has `true` and `false` but no `on` and `off`.

The collector costs 927 dictionary cells and one opcode. A collection is
~22 k steps with an empty heap, ~3.8 k steps per block in the heap and
~4.0 k steps per occupied table slot; a LILA line itself costs ~41 k steps.

### Input

`l-read` calls `120 accept` into `l-lbuf`; `l-feed` appends the line and an LF
to `l-src`, advances `l-src-n`, and returns. An empty line is not a quit: it
continues the session, and reports `-23` if a statement is still pending.
`!quit` ends the session and frees the program buffer. The 1,200-character
source limit is enforced here (`-1`): a source that grows past it is dropped
and the session carries on with the next line. The heap block is 1,321 cells,
so the longest line and its newline still fit when the cap is reached. `accept` reads at
most 120 characters and cuts a longer line at that boundary, so the rest of
the line is lost — keep source lines shorter than 120 characters.

The console echoes the characters as they are typed, but the BIOS stops at the
Return without echoing the newline: the cursor would stay on the line the user
just typed, and the next output would land on top of it. So `l-read` echoes a
CR of its own after every `accept`. The session prints `Lila ready.` once and
then reads without a prompt; `l-prompt` is empty on the device. The console
harness sets the profile's `l-prompts` variable, and `l-prompt` then prints
`L> ` so the harness can tell when a line is done.

The keyboard is already live when `lila` starts: the PS/2 reset/BAT/enable
sequence belongs to the BIOS. `binit` arms it and the console poll points
advance the bounded steps, so `120 accept` works even when `essentials`, `edit`
or the BDOS chapter failed to load. The `ps2` word calls BIOS function 8
directly; there is no separate keyboard setup in the LILA session.

The stored source is a flat byte sequence, not an array of lines. The LF is
kept so the tokenizer can end `--` comments, and every subsequent line is
separated by at least that LF. The bytes stay in `l-src` until the pending
source compiles, so a block that spans several lines is tokenized as one
source.

### The environment

`l-session` reads a line into `l-lbuf` and hands it to `l-dispatch`:

- a line that starts with `!` is a command;
- a line that starts with a digit is a program line;
- anything else is LILA: it goes through `l-feed` and `l-pending` exactly as
  before.

The sigil is free because a LILA statement always starts with a name: `!` and
a digit both give `-13` at the start of a statement, so no reserved word and
no lookahead is needed.

The commands are `!run [name]` (the program buffer, or the text slice `name`),
`!list [name]` (the buffer, or the slice, with line numbers), `!load name`,
`!save [name]`, `!rename from to`, `!edit name` (a placeholder: the text editor
itself hangs at its first clear in this build), `!renumber`, `!dir` (the slice
catalog), `!new` (empty the buffer), `!lib` (compile the optional prelude from
the flash), `!cancel` (drop the pending statement),
`!quit` (end the session) and `!help`. `l-split` splits the line into
the verb and the argument, and the verbs are compared as short strings, so a
command costs no name slot.

The program buffer is a heap block of records `[number][length][characters]`,
kept in number order, with a zero number as the end. `pg-put` inserts,
replaces or deletes a record; an insert moves the tail up with `hmove-back`,
which copies from the end so an overlapping move is safe. The block is 2,296
cells at most and 128 lines, which is one text slice, and it is a root of the
collector. A line of just a number deletes that line. The numbers step by 10
by convention, so `15` inserts between `10` and `20`.

A text slice is read with `slice`, followed with `slice-link`, and loaded into
the program buffer by `l-load`, which trims the LF padding with `l-text-len` and
numbers the lines 10, 20, 30. `!run name` and `!list name` load first, so all
the commands work on the same object. The runner uses the same
`l-feed`/`l-pending` path as the prompt, so a program behaves like the same
lines typed at the console, and an error is reported with the number of its
line.

`!save name` writes the buffer as a TEXT slice: `slice-create` builds the
header and pads the payload with LFs, `slice-name!` puts the name in it,
`l-save-text` copies the lines with an LF after each, `slice-flush` writes the
sector and `dir-add` adds the directory entry of a new name. The name of the
program is remembered, so `!save` with no argument writes back to it.
`!rename from to` rewrites the name in the header, flushes it, and removes and
re-adds the directory entry. A name is at most 12 characters, the size the
header has. `!renumber` steps the records by 10 in place.

The token arrays are constants into the kernel's `slice-buf` rather than arrays
of their own: it holds 2,049 cells, it is used only while a slice is read, and
the tokens are recomputed from the source on every compile, so the two never
need the buffer at the same time. That gave 1,344 cells back. The local name
pool (`l-lsym`), the scope stack, the context stack and the upvalue arrays
follow the tokens in the same buffer, because they are live only while a line
is compiled and a slice is read before its lines are compiled; that gave 689
more.

### Tokenizer

`l-tokenize` walks `l-ti` from 0 to `l-src-n`. `l-token` looks at the current
character and dispatches:

- whitespace (`32`, `9`, `10`, `13`) advances one character;
- `-` followed by `-` skips through the next LF;
- a digit scans a run of digits as kind 1, or as kind 5 when the number has a
  point with fraction digits or an exponent;
- a letter or `_` scans a run of name characters as kind 2;
- `"` scans to the closing quote as kind 3. A backslash skips the next
  character, so the scanner has to know where the closing quote is: a
  backslash before the line feed is `-4`, a line feed inside the string is
  `-3`, and a line feed at the end of a string that held an escape is `-5`,
  because the escape may have eaten the closing quote;
- a character that begins a two-character operator scans both characters as
  kind 4. The pairs are `..`, `==`, `~=`, `<=`, `>=`, `//`, `<<`, `>>`;
- anything else is a one-character kind 4 token.

The pair test is `l-pair?`: it looks at the character after the one that is
being read, and it knows the two that may follow `<` and `>` (`=` and the
same sign) and the two that may follow `~` (`=` and `~`). The lone `~` is the
xor operator, and `&` (38) and `|` (124) are one-character operators.

The number scanner is `l-scan-number`. It reads the digits, then looks for a
point: a point followed by a digit makes the token a float and the fraction
digits are part of it. `l-exp` then looks for `e` or `E`, an optional sign and
at least one digit; an exponent also makes the token a float. A malformed
exponent is left in the text, so it is read as a name and the line is
rejected. A point that is not followed by a digit is not a point at all, so
`1.` is the integer `1` followed by a `.` operator, and `.5` is a `.` operator
followed by the integer `5`; both are rejected by the parser.

For each token, `l-tok-add` records the start index, length and kind in the
three parallel arrays. `l-tok-a` stores an index into `l-src`; the helpers
`l-tstart` and `l-tlen` turn a token index into an address and length.
`l-cur` is the current token, and `l-cur=` compares its bytes with a static
fragment using `compare`.

`l-eof?` is true when the token stream is exhausted. `l-cur` and `l-op?` are
EOF-safe: at the end of the stream `l-cur` answers an empty string rather
than reading the uninitialized token arrays, and `l-op?` answers false.

Tokens are capped at 256 (`-2`). The tokenizer does not classify keywords:
`if`, `while`, `do`, `print`, `then`, `else` and `end` are ordinary kind 2
names. The parser compares their text when it needs to.

**The reserved words.** `and`, `or`, `not`, `repeat`, `until`, `break`,
`local`, `return`, `function` and `for` are
reserved: a name that is one of them is `-54`, and so is an assignment to
one. `l-reserved?` compares the length first and then the bytes against the
static fragments `k-and`, `k-or`, `k-not`, `k-repeat`, `k-until`, `k-break`,
`k-local`, `k-return`,
`k-function` and `k-for`. The words that are only structural (`if`, `while`, `do`, `print`)
are not in the list: they are read as the start of a statement and never as a
name.

### Symbols and variables

`l-slot` implements a global environment:

1. Reject a name longer than 15 characters (`-6`).
2. Linear-scan the entries in the heap block `l-symblk`, comparing length
   first and then bytes with `h-name=` (a DS name against a heap name).
3. If found, return its index.
4. Otherwise append the name with `h-copy-in` to the next 15-byte entry,
   store its length in `l-sym-n`, and return the new index. More than
   `l-gmax` names (128) is `-6`.

The names moved out of the dictionary in B12: 128 fixed slots of 15 bytes in
a raw heap block, allocated after `h-init` and before the native names. The
block is a collector root; a raw block is marked but not scanned. The lengths
(`l-sym-n`) are in DS; the values live in an `HT-ENV` heap block
(`l-varsblk`), allocated by `l-vars-init` after the type-name strings.

A slot index `i` maps to `l-varsblk @ + 3*i`, giving three cells for
`(value1 value2 tag)`. `v-load` switches ES to the heap segment, reads those
three cells and switches back; `v-store` writes the tag, high half and low
half the same way. `l-session` zero-fills all `3 * l-gmax` cells of the block
at the start of a session, so every slot starts as `(0 0 nil)`, and
`gc-mark-globals` marks the block so the collector scans the values.

Because both a load and a store call `l-slot`, merely reading a new name
creates a slot. That is harmless for Lua semantics — the slot reads as nil —
but it consumes one of the 128 names. The symbol table and the variables are
set up once at the start of a session and live until the session ends, so
both the names and their values survive from line to line. A new `lila` call
starts a new session with an empty table and nil globals.

**The locals of a function.** They live in the frame of the call, not in the
dictionary, so they die with the call. The names live in a pool, `l-lsym`:
32 entries of 16 bytes, with the length of each name and the slot it has in
the frame. A nested function takes the names above the ones of the function
that holds it and gives them back when its body ends, so the pool is shared
by the chain of the functions that are being compiled. The name a program
sees is the last one of the pool with that text, so the search runs from the
top of the pool down to the first name of the function.

The scopes are a stack of the name base (`l-lsc`, 32 entries): a block opens
one and gives its names back when it ends. The compiler keeps a context per
function (`l-ctx`, 9 cells each, 8 deep) with the pools, the locals, the
breaks, the loops and the name of the function that is being defined; it is
saved and restored around the body of a nested function.

`l-resolve` is the one place that decides whether a name is a local, an
upvalue of a nested function, or a global: it searches the pool of the
current function, then the pool of the immediate parent, and falls back to
the global environment. An upvalue is the slot of the parent; the compiler
keeps up to four of them in `l-ups` and emits `LGETU` / `LSETU` with the
place in the environment. The frame has a hidden local after the visible
ones for the environment block, and `CLOSURE` copies the four values into a
heap block of type `HT-ENV` when the function value is made. The collector
scans that block, so the captured values survive a collection.

### Parser and code generation

The parser is recursive descent with precedence climbing:

- `l-primary0` handles a number, a float, a string, a name, a parenthesized
  expression, the table constructor `{}`, or the anonymous function. Integers
  call `l-num` and emit
  `PUSH`; floats call `evaluate` and emit `PUSHF`; strings call `l-astr`;
  names call `l-resolve` and emit `LGET` for a local or `LOAD` for a global;
  `(` parses a full expression and
  expects `)`. `{}` emits `TNEW` and expects the closing `}`. The anonymous
  function compiles its body and emits `FUNC`.
- `l-primary` calls `l-primary0` and then loops over the table indexes: while
  the current token is `[`, it parses the key as a whole expression, expects
  `]`, and emits `TGET`. The loop is what chains the indexes, so `t[a][b]`
  emits two `TGET`s.
- `l-unary` handles a leading `-` by parsing its operand at precedence 12 and
  emitting `NEG`, a leading `~` the same way, emitting `BNOT`, a leading `#`
  the same way, emitting `LEN`, and a leading `not` the same way, emitting
  `NOT`. Otherwise it
  calls `l-primary`. Precedence 12 is the power, so the operand of a unary
  operator may be a power and nothing else: `-2 ^ 2` is `-(2 ^ 2)`.
- `l-expr ( min -- )` parses a unary, then repeatedly asks `l-binop` for the
  next operator's precedence. It consumes the operator when its precedence is
  at least `min`, recurses with `min` set to the operator's precedence (left
  associative) or to the same precedence (right associative, for `..`), and
  emits the operator opcode afterwards. The short-circuit operators are the
  exception: they emit a jump and a `POP1` before their right operand, and
  the jump's slot is patched when the right operand is parsed.
- `l-stmt` requires a kind 2 name at the start, then matches the keyword
  forms by text; anything else is an assignment.
- `l-assign` is the one statement with two forms. A plain `name = expression`
  emits `LGET`/`LSET` for a local or `LOAD`/`STORE` for the global's slot. A
  `name[key] = expression`
  emits a `LOAD` of the global, parses the key, expects `]`, expects `=`,
  parses the value, and emits `TSET`. The nested form `t[a][b] = v` has no
  place to put the inner table, so it is rejected.
- `l-func-body` compiles the body of a function: the parameters are declared
  as the first locals of the frame, the block is compiled, and a `RET` with no
  result is emitted at the end, so a function without a `return` gives nil.
  The body is compiled into the tail of the line buffer and copied into a
  block of the heap by `l-code-copy`, which rebases the jump targets.
- `l-func-stmt` is `function name(...) ... end`: the name is a global, and the
  body is compiled before the function is stored, so the body may assign to
  the name of the function that is being defined.
- `l-local-func` is `local function name(...) ... end`: the name is declared
  after the body, so it is not visible in its own body.
- `l-local-stmt` is `local x = expr`, `local x`, or the list
  `local a, b = ...`: the values are parsed before the names are declared, so
  `local x = x + 1` reads the outer `x`; the list emits its descriptors first
  and patches the slots after the names have them.
- `l-return-stmt` is `return expr`: it may appear anywhere in a function,
  including inside a block.
- `l-block` calls statements until the current token is `end`, `else`,
  `elseif` or `until`.
  Nested statements consume their own `end` before returning.
- `l-program` parses until the token stream ends and appends `HALT`.

Two helpers decide what the parser expects of the current token:

```forth
: l-want ( ca cn code -- )
  >r
  l-eof? if r> -23 throw then
  l-cur compare 0= if 1 l-pos +! r> drop exit then
  r> throw ;

: l-op! ( ca cn code -- )
  l-eof? if -23 throw then
  l-pos @ l-tok-k + @ 4 <> if throw then
  l-want ;
```

`l-want` matches a keyword and `l-op!` an operator; both consume the token
when it matches and throw the caller's code when it does not. At the end of
the token stream they throw `-23` instead: the statement is unfinished, and
the session asks for another line. Every rule that needs a token goes through
one of them, so a source that ends mid-statement is always `-23` and never a
syntax error.

The parser's state is the variables `l-min` (the minimum precedence the
current expression accepts) and `l-bop` (the operator to emit when the
expression ends). A table key and a unary operand are parsed with that state
saved and put back around the call, because a key that changed `l-min` would
change how the *outer* expression is parsed. `l-operand` is the helper that
does this for a unary operand: it parses at precedence 7 and restores the
state afterwards.

`l-expr` and `l-stmt` are reached through the execution variables
`l-expr-xt` and `l-stmt-xt`: `l-expr0` and `l-block` are defined before the
definitions they call, so they cannot call them by name. The recursive parts
use DeepForth's `recurse`, which re-enters the definition that contains it —
`l-unary` for a nested negation, `l-expr` for the right-hand side of a binary
operator.

Emission helpers are cell-oriented:

```forth
: code,  ( x -- ) l-cp @ l-code @ + hset 1 l-cp +! ;
: code2, ( x op -- ) code, code, ;
: l-jz   ( -- slot ) OP-JZ code, here-cp 1 l-cp +! ;
: l-jmp  ( -- slot ) OP-JMP code, here-cp 1 l-cp +! ;
: l-patch ( slot -- ) here-cp swap l-code @ + hset ;
```

`code2,` emits an opcode followed by one operand. `l-jz` and `l-jmp` emit the
opcode and reserve an operand cell, returning that cell's index; `l-patch`
fills it with the current code position. Jump targets are absolute cell
indices, not byte offsets.

A number literal emits three cells — opcode, low half, high half:

```text
x = 3 + 4 * 2
```

compiles to:

| pc | cell | meaning |
|---:|---|---|
| 0 | `PUSH` | |
| 1 | 3 | low half |
| 2 | 0 | high half |
| 3 | `PUSH` | |
| 4 | 4 | low half |
| 5 | 0 | high half |
| 6 | `PUSH` | |
| 7 | 2 | low half |
| 8 | 0 | high half |
| 9 | `MUL` | |
| 10 | `ADD` | |
| 11 | `STORE` | |
| 12 | 0 | slot `x` |
| 13 | `HALT` | |

An `if` statement compiles a forward `JZ` over the then-block and a forward
`JMP` over the else-block, patching both when their targets are known. With
`x` in slot 0 and `y` in slot 1, `if y > 10 then print(y) else print(0) end`
compiles to:

| pc | cell | meaning |
|---:|---|---|
| 0 | `LOAD` | |
| 1 | 1 | slot `y` |
| 2 | `PUSH` | |
| 3 | 10 | low half |
| 4 | 0 | high half |
| 5 | `GT` | |
| 6 | `JZ` | |
| 7 | 14 | target: first cell of else |
| 8 | `LOAD` | |
| 9 | 1 | slot `y` |
| 10 | `PRINT` | |
| 11 | `EOL` | |
| 12 | `JMP` | |
| 13 | 19 | target: `HALT` |
| 14 | `PUSH` | |
| 15 | 0 | low half |
| 16 | 0 | high half |
| 17 | `PRINT` | |
| 18 | `EOL` | |
| 19 | `HALT` | |

A `while` loop records the current code position before the condition, emits a
`JZ` to the end, emits the body, then emits a `JMP` back to the recorded
position and patches the `JZ` to fall just past the `JMP`.

A numeric `for` emits the three values — the first one, the limit and the step
— and stores them into the three locals of the loop: the control variable that
the program sees, and the limit and the step, which are hidden right after it.
Then it emits the `FORCHK`, whose first operand is the target of the end of
the loop and whose second is the slot of the control variable, the body, the
increment (`LGET`, `LGET`, `ADD`, `LSET`) and the `JMP` back to the `FORCHK`.
The slot of the control variable is kept on the compiler's own stack while
the body is compiled, because the body may open a loop of its own and reuse
the variable that holds the slot.

### Number parsing

`l-num` does not call `s>d`. On a 16-bit cell `s>d` sign-extends a single cell,
which is wrong for any value outside `-32768 .. 32767`. Instead it accumulates
the digits into an unsigned pair `(lo hi)`:

```forth
: l-num ( a n -- lo hi )
  ... 0 0
  <n> 0 ?do
    l-10*
    digit 0 d+
  loop
  dup 0< if -22 throw then ;
```

`l-10*` multiplies the pair by ten. `lo` goes through `um*`, yielding a low
half and a carry; ten times the old high half plus that carry becomes the new
high half. `l-10*` rejects a carry out of 32 bits, and `l-num` rejects a final
high half with the sign bit set. Both are `-22`. Adding the digit uses the
DeepForth double `d+`, so a carry from the low half is handled normally.

At the end the two cells are emitted as raw operands. A negative number is not
a negative literal: the tokenizer sees digits only, and `-` is unary `NEG`.

A float literal is not parsed here. The compiler hands the token text to the
kernel's own number scanner with `evaluate`, which reads `1.5`, `0.25`,
`1.5e3` and `1e3` exactly as the kernel reads them, and leaves the pair on the
stack as `(low high)`. The compiler emits those two cells as a `PUSHF`
operand. `evaluate` inside a colon word works, and the kernel's scanner
accepts the same forms the tokenizer recognizes, so the two agree. One kernel
limit remains: the literal builder treats an integer part above 32767 as
signed, so `32768.0` is wrong; write `3.2768e4` instead.

### Compiled strings

`l-astr` decodes a string token into a block of the heap and returns the
address of the block's payload. The payload is `[length][bytes...]`, so the
address of the length cell is also the address of the bytes one cell further
on. `PUSHS` stores that address as its operand. At runtime `vpushs` reads the
length from the block and pushes `address+1`, `length`, tag 3.

The block is the size of the string, so the decoder runs twice over the token:
the first pass counts the bytes and the second writes them. The first pass
writes nothing, so the heap is only touched once, by the allocation.

The heap of the segment is the only limit now: the old compile-time arena of
500 cells and its `-7` are gone. The blocks are reused inside a session: the
collector gives the room of the strings and the tables that nothing points at
back (see "The collector" above), and the heap is emptied at the start of the
next session.

### String escapes

A string literal carries the same escapes as the archived host prototype in
`archive/lila-host/compiler.fs`:

| escape | result |
|---|---|
| `\a` `\b` `\f` `\n` `\r` `\t` `\v` | bell, backspace, form feed, line feed, carriage return, tab, vertical tab |
| `\\` | a backslash |
| `\"` `\'` | a double quote, a single quote |
| `\ddd` | the byte of a decimal number, one to three digits, at most 255 |
| `\xXX` | the byte of two hexadecimal digits |
| `\z` | nothing: it skips the spaces and tabs after it |
| `\u{...}` | the UTF-8 encoding of a code point |

`\ddd` is decimal, as in Lua: `\101` is `e`, not `A`. `\xXX` is hexadecimal:
`\x41` is `A`. An escape that is not in the table is `-4`.

The decoder is `l-esc`, called by `l-astr-decode` for every backslash in the
token; a plain character is copied straight to the output. The decoder walks
the raw text and writes the decoded bytes into the block of the heap, so a
string literal is no longer a copy of the token but the bytes it stands for.
The length cell in front of the bytes holds the *decoded* length, which is
never longer than the text it came from: `\u{20ac}` is eight characters of
source and three bytes of output.

The seven simple escapes are a table, `l-esct`: the index is the letter minus
97, so the table covers `a` to `v`, and a zero entry means the letter is not a
simple escape. `"`, `'` and `\` are identity escapes and are handled before
the table. `\x`, `\z`, `\u` and `\ddd` have their own branches.

`\u{...}` takes at least one hexadecimal digit and a closing brace. The code
point is at most `0xFFFF`, because the profile has no surrogate pairs and no
code point above the basic multilingual plane; a larger one is `-4`. The
emitter `l-u8` writes the leading byte first and then the continuation bytes,
the same order as the archived host prototype's `utf8-emit`.

`\z` skips a space, a tab, a line feed, a vertical tab, a form feed and a
carriage return, the same set as the archived host prototype's `space-char?`.
The native source is line-based, so the line feed is rejected by the tokenizer
before the decoder ever sees it: `\z` cannot skip a line feed here.

Two limits come from the 16-bit cell. A code point above `0xFFFF` does not
fit, and the UTF-8 bytes have to be masked to eight bits on the way out.

### Bytecode

There are 60 opcodes. Column "operands" counts cells after the opcode; a cell
is 16 bits on the target.

| # | opcode | operands | action |
|---:|---|---:|---|
| 0 | `PUSH` | 2 | push `(lo hi 1)` |
| 1 | `LOAD` | 1 | push the slot's value |
| 2 | `STORE` | 1 | pop a value into the slot |
| 3 | `ADD` | 0 | pop two numbers, push the sum |
| 4 | `SUB` | 0 | pop two numbers, push `a - b` |
| 5 | `MUL` | 0 | pop two numbers, push the product |
| 6 | `DIV` | 0 | pop two numbers, push the float quotient |
| 7 | `NE` | 0 | push `a ~= b` |
| 8 | `EQ` | 0 | push `a == b` |
| 9 | `GE` | 0 | push `a >= b` |
| 10 | `LT` | 0 | push `a < b` |
| 11 | `LE` | 0 | push `a <= b` |
| 12 | `GT` | 0 | push `a > b` |
| 13 | `JMP` | 1 | set `pc` to the target cell |
| 14 | `JZ` | 1 | pop a value; jump when falsy |
| 15 | `PRINT` | 0 | pop and print a value |
| 16 | `TAB` | 0 | emit a tab |
| 17 | `EOL` | 0 | emit a newline |
| 18 | `PUSHS` | 1 | push a compiled string |
| 19 | `CONCAT` | 0 | pop two strings, push their concatenation |
| 20 | `HALT` | 0 | stop |
| 21 | `NEG` | 0 | pop a number, push its negation |
| 22 | `PUSHF` | 2 | push `(flo fhi 5)` |
| 23 | `POW` | 0 | pop two numbers, push the float power |
| 24 | `IDIV` | 0 | pop two numbers, push the quotient |
| 25 | `MOD` | 0 | pop two numbers, push the remainder |
| 26 | `TNEW` | 0 | push a new empty table |
| 27 | `TGET` | 0 | pop a key and a table, push the value |
| 28 | `TSET` | 0 | pop a value, a key and a table, write the entry |
| 29 | `LEN` | 0 | pop a string or a table, push its length or border |
| 30 | `COLLECT` | 0 | run the collector, if the flag is on |
| 31 | `PUSHB` | 1 | push `(flag 0 2)`, the boolean |
| 32 | `JFALSY` | 1 | jump when the top value is falsy, keeping it |
| 33 | `JTRUTHY` | 1 | jump when the top value is truthy, keeping it |
| 34 | `POP1` | 0 | drop the top value |
| 35 | `NOT` | 0 | push the boolean that is the negation of the top value |
| 36 | `BAND` | 0 | pop two integers, push the bitwise and |
| 37 | `BOR` | 0 | pop two integers, push the bitwise or |
| 38 | `BXOR` | 0 | pop two integers, push the bitwise xor |
| 39 | `BNOT` | 0 | pop one integer, push its complement |
| 40 | `SHL` | 0 | pop two integers, push the left shift |
| 41 | `SHR` | 0 | pop two integers, push the right shift |
| 42 | `CALL` | 2 | call a function value: the argument count (negative when the last one is a group), the keep flag |
| 43 | `RET` | 1 | return from a function: the number of the results (negative when the last one is a group) |
| 44 | `LGET` | 1 | push a local of the frame: the slot |
| 45 | `LSET` | 1 | store into a local of the frame: the slot |
| 46 | `FUNC` | 2 | push a function value: the code block, the native id |
| 47 | `FORCHK` | 2 | check a numeric `for`: the target, the slot of the control variable |
| 48 | `ONE` | 0 | adjust the last group to its first value (nil when it is empty) |
| 49 | `PRINTA` | 1 | print the last group: the number of the values already printed |
| 50 | `ASSIGN` | 4 | the multiple assignment: the targets, the descriptor size, the fixed values, the last group |
| 51 | `VARARGS` | 0 | push the varargs as a group |
| 52 | `VARARG1` | 0 | push the first vararg, or nil |
| 53 | `SELECT` | 1 | `select`: form 0 the index, form 1 the count |
| 54 | `FORSTEP` | 4 | the step of a generic `for`: the target, the first slot, the count and the control slot |
| 55 | `TPACK` | 0 | append the last group of a constructor: the table, the first key and the values |
| 56 | `LGETU` | 1 | push a local of the closure environment |
| 57 | `LSETU` | 1 | store into a local of the closure environment |
| 58 | `CLOSURE` | 6 | push a function value and copy its captured locals: the code block, the count and four slots |
| 59 | `PCALL` | 2 | protected call: the argument count, the keep flag |

`PUSH`, `PUSHF`, `CALL`, `FUNC`, `FORCHK` and `PCALL` have two operands,
`ASSIGN` and `FORSTEP` have four, `CLOSURE` has six, and every other opcode has
at most one. `PUSH` and
`PUSHF` are the ones that push a literal payload directly.
Branches are absolute,
so patching is a single cell store. The emission checks the buffer: a line
whose bytecode does not fit in the 1024 cells is refused with `-37`, because
a bytecode that runs past the buffer would write over the symbol table. The
room of the buffer is a variable (`l-cblimit`), so a test can make a body run
out of it; the room cannot be raised above 1024, which is the size of the
buffer itself.

The body of a function is compiled into the tail of the line buffer and copied
into a block of the heap when it ends, so the jump targets inside a body are
rebased on the way. The copy walks the body with the table of the opcode
sizes, so an opcode with two operands is copied as a whole.

`PCALL` is the protected call. Its operands are the argument count and the
keep flag, exactly as `CALL` has them. It saves the caller's continuation, frame,
code block and heap flag, then runs `CALL`. A normal return inserts `true`
before the results; a throw is caught in `l-pending`, which drops the protected
frame and resumes the caller with `false` and the code.

The two short-circuit jumps look at the top of the value stack without taking
it: `v-peek` and a test, and the value stays, so it is the result of the
expression when the jump decides. `POP1` drops the left value in the other
case.

The five bitwise opcodes work on the 32-bit pair. The kernel's `and`, `or`
and `xor` are cell words, so the low and the high half are combined apart.
The complement is `-x-1` (`dnegate` and `d+`). The shift moves the halves
apart and carries the bits that cross the border, and the count is the low
half of the right operand masked with 31. A float or a string operand is
`-26`.

The comparison opcodes are packed: an odd opcode negates the answer, an opcode
above 10 swaps the operands, and an opcode above 8 is a less-test rather than
an equality test. So `NE`, `GE` and `LE` negate, `LE` and `GT` swap, and
`GE`, `LT`, `LE` and `GT` use the less-test. One handler covers all six.

The handler takes the two operands off the value stack first. Two numbers are
compared with `d=` and `d<` (or their float twins). Two strings are compared
by their bytes: the order is a signed number, and zero is the other operand,
so the same test answers the question. Two booleans are compared by their
flag, and only the equality opcodes are allowed for them.

### VM

`l-run` resets `l-pc` and loops:

```forth
: l-run ( -- )
  0 l-pc !
  begin
    l-pc @ c-fetch
    dup OP-HALT = if drop exit then
    dup l-ops + @ swap drop execute
  again ;
```

`l-ops` is a table of execution tokens indexed by opcode. `HALT` is
special-cased before dispatch. Each handler is responsible for advancing
`l-pc` by its own size, so a mistake in a handler shows up immediately as an
instruction-boundary error. The VM's value stack is the profile's own stack,
`l-vstk` (384 cells, `l-vsp` is the top); a value is three cells there, in
`(value1 value2 tag)` order, with the tag on top.

The four helpers of the stack are:

```forth
: v-push ( v1 v2 tag -- ) ... ;
: v-pop ( -- v1 v2 tag ) ... ;
: v-peek ( -- v1 v2 tag ) ... ;
: v-drop ( -- ) ... ;
```

`v-push` refuses a stack that is full with `-46`, and `v-pop` and `v-peek`
refuse a stack that is empty with the same code: a handler that asks for a
value that is not there is a bug in the profile, and the code says so
instead of reading a cell of the dictionary. The Forth data stack keeps the
compiler's own temporaries; the collector does not run while a line is
compiled, so nothing on it has to be marked.

The arithmetic helpers are small:

- `vnum` appends the number tag: `(lo hi -- lo hi 1)`.
- `vbool` turns any flag into `(0xFFFF 0 2)` or `(0 0 2)`.
- `d*` multiplies two 32-bit pairs modulo 2^32 using three `um*` products:
  `lo1*lo2`, plus the low halves of `lo1*hi2` and `hi1*lo2` folded into the
  high cell.
- `v-take` takes the two operands off the value stack and checks that both
  carry a number or a float tag; anything else is `-26`.
- `NEG` is `dnegate` for an integer and `fnegate` for a float.

The binary operators share handlers. `op-arith` reads the opcode, picks the
kernel word from `l-fops` (`f+`, `f-`, `f*`) or from `l-iops` (`d+`, `d-`,
`d*`), and converts an integer operand with `v-i2f` when the other operand is
a float. A division always takes the float path. `op-cmp` works the same way
with `l-fcmp` (`f=`, `f<`) and `l-icmp` (`d=`, `d<`).

`v-i2f` converts an integer pair to a float. The high half is signed and the
low half is the plain magnitude, so the two halves are converted separately:
the low half contributes its value below 32768 plus 32768 when bit 15 is set,
and the high half contributes 65536 times its signed value. The kernel's `s>f`
sign-extends a cell, so the mask has to be tested before the conversion, not
after it.

`v-ffloor` is the floor of a float. The kernel's `f>s` truncates toward zero,
so one is taken off when the value is below the truncated one. `v-qt` is the
quotient as a whole number: it rejects a quotient outside the signed 16-bit
range with `-25`.

`v-falsy?` implements Lua truthiness: tag 0 is falsy, tag 2 is falsy when
`value1` is zero, and the other tags are always truthy. `v-print` dispatches on
the tag: tag 5 prints with `f.`, tag 1 with `0 d.r`, tag 3 with the heap's own
byte loop, tag 2
as `true`/`false`, tag 4 as `<table>`, tag 6 as `<function>`, and tag 0 as
`nil`.

The function handlers are `op-call`, `op-ret`, `op-lget`, `op-lset` and
`op-func`, the loop handler is `op-forchk`, and the multiple-value handlers
are `op-one`, `op-printa`, `op-assign`, `op-varargs`, `op-vararg1` and
`op-select`. The frame of a call lives on the value stack, so a call takes the
room of its locals, its varargs and its operands out of the same 384 cells
as everything else. The header of a frame is six cells:

```text
[ the place to come back to ][ the base of the code ][ the flag of the frame
  ][ the base of the frame of the caller ][ the number of the
  locals ][ the number of the varargs ][ the locals, three cells each
  ][ the varargs, three cells each ][ the operands ]
```

The flag has four parts: bit 0 says that the code is in the heap (the body of
a function), bits 1–2 are the keep mode of the call, and bit 3 says that the
frame is the top level.

- `op-call` takes the function value off the stack, checks that it carries the
  function tag (`-41` when it does not), moves the arguments up two cells so
  that the header has its room, fills the locals that have no argument with
  nil, copies the arguments beyond the parameters into the vararg area, writes
  the header and jumps into the code block. A negative argument count means
  that the last argument is a group: the fixed count is `-n-1`, and the
  group's count is in `l-nres`. The keep mode says what to do with the
  results: 0 drops them, which is what a call in a statement wants, 1 keeps
  the first one, which is what a call in an expression wants, and 2 keeps all
  of them. A frame that does not fit is `-46`.
- `op-ret` moves the results down to the base of the frame and gives the
  caller its stack back. A negative operand means that the last result is a
  group. A function without a `return` gives no values: the compiler emits a
  `RET` with no result at the end of every body.
- `op-lget` pushes a local of the frame and `op-lset` stores one. A slot of 32
  or more means "store nil", which is how a `local x` without a value is
  compiled.
- `op-func` pushes a function value, whose payload is the address of the code
  block.
- `op-forchk` reads the three locals of a numeric `for` — the control
  variable, the limit and the step — refuses a bound or a step that is not a
  number (`-51`) and a step of zero (`-52`), and jumps to the end of the loop
  when the control variable has passed the limit.
- `op-one` cuts the last group down to its first value, pushing nil when the
  group is empty.
- `op-printa` prints every value of the last group. Its operand is the number
  of values that came before, so the group gets a leading tab unless it is
  first, and an empty group prints nothing.
- `op-assign` pops the descriptors and the values of a multiple assignment and
  fills the targets; a missing value is nil and an extra one is dropped.
- `op-varargs` pushes the whole vararg area of the frame as a group, and
  `op-vararg1` pushes its first value (nil when it has none).
- `op-select` implements `select`: form 0 reads the index, form 1 pushes the
  count. `0` and a negative index past the start are `-48`; an index past the
  end is the empty group.

**The top level has a frame as well.** The control variable of a numeric `for`
is a local of the loop body, and a local lives in the frame of the function
that holds it, so `l-run` builds a frame for the console before it runs the
line. Its header is the six cells above, its flag says that the frame is the
top level, and its locals are the control variables of the loops of the line.
The collector does not walk the code of that frame as a code block — it is in
the line buffer, not in the heap — and walks the code of the line with
`gc-mark-code` instead, which is where the string literals and the functions
of the line are marked.

The collector walks the chain of the frames, so a function value that is only
in a local or a vararg of a frame survives a collection.

The table handlers are `op-tnew`, `op-tget`, `op-tset` and `op-len`. The
runtime helpers behind them are:

- `t-key?` answers whether a slot holds the key the caller is looking for.
  The tags have to match first; a number matches by its 32-bit value, a
  string by its bytes, a boolean by its flag, and anything else by its
  payload.
- `t-find` scans all the slots of a table and answers whether the key is
  there, leaving the slot in `l-ts`. Every slot is looked at, so a slot freed
  by a delete does not hide the keys behind it.
- `t-free` finds the first slot whose occupied flag is clear.
- `t-setk` and `t-setv` write a key and a value into a slot; `t-setk` also
  sets the occupied flag.
- `t-clear` clears the occupied flag of every slot of a fresh slot array. Only
  the flags: a slot that is not occupied is never read, and the key and the
  value of a slot are written when it is taken.
- `t-grow` doubles the capacity of a table: it takes a bigger slot array from
  the heap, copies the slots over, gives the old array back and records the
  new capacity and the new address.
- `t-border` walks the keys `1, 2, 3, ...` and stops at the first one that is
  not there. The answer is the largest `n` for which `1..n` are all present.

`op-tnew` takes a table block and a slot array of eight slots out of the heap
and pushes the payload address of the table block with the table tag.
`op-tget` answers nil for a missing key. `op-tset` writes a new entry into
the first free slot, updates an entry that is already there, or — when the
value is nil — clears the occupied flag of the entry, which deletes it. When
the table is three quarters full, `op-tset` grows it first. A nil key is `-30`
in both, and a value that is not a table is `-29`. A table that does not fit
in the heap is `-34`.

`v-concat` takes a block out of the heap, copies both inputs into it as
`[total length][bytes...]`, and pushes `(address+1 length 3)`. Both operands
have to be strings: the archived host prototype raised "cannot concatenate
these values" for anything else, and the native profile says `-36`. Nothing is
reclaimed, so a
loop that concatenates forever exhausts the heap and fails with `-34`; a fixed
number of concatenations is fine.

### Errors

The session compiles and runs each line separately, so there are two catches:

```forth
: l-pending ( -- f )
  l-nsym @ l-save-nsym !
  ['] l-compile catch ?dup if
    l-save-nsym @ l-nsym !
    dup -23 = if drop true exit then
    l-err
  else
    ['] l-run catch ?dup if l-err then
  then
  0 l-src-n !
  false ;
```

A compile error prints `LERR <code>` and drops the pending source; the
session carries on with the next line. A run error prints the same and drops
the pending source as well, but keeps the symbol table and the globals: the
program may have stored values before it stopped. A compile that ends in the
middle of a statement is not an error at all: it throws `-23`, the pending
source stays, and the session reads another line. A failed compile cannot give
the strings of the heap back right away, because the collector does not run
while a line is compiled: the blocks it made stay until the next collection,
which the next session's `h-init` makes unnecessary.

`catch` restores the data stack, so a rejected line does not leave temporary
values behind. A successful program must also be balanced by construction;
`tests/native-lila.test.js` checks that with `depth . cr`.

Both catches print the message on a line of its own. `l-line` echoes the CR
of the Return before the line is compiled, so the cursor is already at the
start of a line; a run-time error cannot be in the middle of one, because
every `print` ends with a newline.

| code | meaning |
|---:|---|
| -1 | source too long |
| -2 | too many tokens |
| -3 | newline inside a string |
| -4 | invalid escape sequence |
| -5 | unterminated string |
| -6 | too many global names (or a name over 15 characters) |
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
| -21 | expected `=` in an assignment |
| -22 | integer literal outside the signed 32-bit range |
| -23 | the source ended in the middle of a statement |
| -24 | division by zero |
| -25 | the quotient does not fit in a signed cell |
| -26 | a non-numeric operand |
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
| -51 | `for`: the bounds or the step are not numbers |
| -52 | `for`: the step is zero |
| -54 | a reserved word cannot be a name |
| -55 | expected `until` after a `repeat` body |
| -56 | expected `in` after the names of a generic `for` |
| -57 | the program buffer is full |
| -58 | a far address is out of range |
| -60 | a Forth word called by `forth` threw |
| -61 | `error`, or `assert` on a false or nil value |

Several codes name the point where parsing stopped, not the construct itself.
`print(1.)` reports `-20` because the `.` is an operator the expression
grammar does not know and the parser then expects `)`.

`-3`, `-4` and `-5` are the three string errors. `-3` is a line feed that fell
inside a string, `-4` is an escape that is not in the set, and `-5` is a string
that held an escape and was still open when the source ended. The last one
happens when an escape ate the closing quote: `print("a\")` leaves the string
open, so it is `-5` rather than `-3`.

The last three codes are run-time errors, thrown by the VM: `-24` by a
division, `-25` by a quotient that is too large, and `-26` by an operator
that gets a string, a boolean or nil where a number belongs.

The table codes split between the parser and the VM. `-27` and `-28` are
parse errors: the constructor's `}` and the index's `]` are missing. `-29`,
`-30` and `-33` are run-time errors, thrown by the table handlers: the value
is not a table, the key is nil, and `#` got something that is neither a
string nor a table. `-34` is thrown by the heap when there is no room left
for a table, for a bigger slot array or for a string, and `-35` is reported by
the session
when the segment the heap lives in has no RAM at all. `-36` is thrown by the
concatenation when an operand is not a string. `-37` is thrown by the code
emission when the bytecode of a line does not fit in the 1024-cell buffer.
`-46` is thrown by the helpers of the value stack: the stack is full, or a
handler asked for a value that is not there.

`-43` is thrown by the compiler when a `break` is not inside a loop, and
`-54` when a name is one of the reserved words. `-55` is thrown when a
`repeat` body is not closed by an `until`.

The function codes are `-38` to `-45`. `-38`, `-39` and `-40` are parse
errors: the `(` of the parameters, the `)` after them and the `end` after the
body are missing. `-41` is thrown by the VM when the value that is called does
not carry the function tag. `-42` and `-44` are thrown by the compiler when a
`return` or a `local` is not inside a function. `-45` is thrown when a
function has more than 32 live local names, when more than 32 scopes are open
at once or when the functions are nested more than eight deep.

The loop codes are `-51` and `-52`. `-51` is thrown by the VM when the bounds
or the step of a numeric `for` are not numbers, and `-52` when the step is
zero.

The iteration codes are `-49`, `-50` and `-56`. `-49` is thrown when `next`
or `nexti` is given a value that is not a table, `-50` when the key is not
in the table, and `-56` when a generic `for` has no `in` after its names.

The multiple-value codes are `-47` and `-48`. `-47` is thrown by the compiler
when `...` appears in a function that does not declare it. `-48` is thrown by
`select` when the index is zero, or when it is negative and its magnitude is
past the count. An index *past the end* is not an error: it selects the empty
group, as in Lua. A closure that needs more than four enclosing names is
`-45`.

`-23` is the one code that is not a failure. It says the line ended where a
statement was still open, so the session waits for the next line and tries
the whole pending source again. `-8` and `-12` are the two codes that used to
mean "the source ended here"; they are unreachable now, because every rule
that needs a token reports `-23` at the end of the stream instead.

An empty line ends the session. If a statement was still open, the session
reports `-23` first, so the user learns why the session ended.

## Limits

| area | limit | reason |
|---|---|---|
| source text | 1,200 characters (per pending statement) | `l-src` reserves 1,321 heap cells; the cap leaves room for the longest line and the newline |
| input line | 120 characters | the `accept` buffer size |
| tokens | 400 | three 400-cell arrays in the kernel's `slice-buf` |
| global names | 128 names, 15 characters each | `l-gmax` 15-byte entries in the heap block `l-symblk` |
| local names | 32 alive at once, 15 characters each | the pool `l-lsym` of 32 entries |
| scopes open at once | 32 | the scope stack `l-lsc` |
| nested functions | 8 | the context stack `l-ctx` |
| captured names of a closure | 4 | the upvalue table `l-ups` |
| bytecode | 1,024 cells | the heap block `l-code` |
| values on the stack | 128 | `l-vstk` holds 384 cells, three cells a value |
| program lines | 128 lines, 2,296 cells | the program buffer, one text slice |
| frames of the calls | on the same stack | a six-cell header, the locals and the varargs, three cells each, then the operands |
| strings | the heap of segment `0xB000` | 65,536 cells, one cell per byte |
| `\u` code point | `0xFFFF` | the profile has no surrogate pairs |
| float quotient | a signed 16-bit cell | the kernel has no 32-bit division |
| tables | the heap of segment `0xB000` | 65,536 cells, about 960 tables |
| table entries | as many as the heap holds | the table doubles its slots at 75 % |

The compiler is intentionally fixed-size. There is no GC and no allocation
during compilation, apart from the strings and the tables, which come from the
heap: every array is reserved when the Forth file is loaded, and
the limits that matter — source length, token count, name count and name
length — are checked before anything is written. The bytecode
buffer is the one exception; it is checked too, and a line whose bytecode does
not fit is refused with `-37`. That is what makes it possible to run the whole
pipeline in a
dictionary that already has about 10k cells free.

The escape decoder is what the profile gave up the most room for before the
tables. The compiler grew by 762 cells, from 8,519 to 9,281. The loader no
longer holds the source text in the dictionary, so the whole gap between the
dictionary base and the stack top is the compiler's to spend.

The tables are the next step up in size. The code around them grew from 9,281
cells to 10,756, and the heap took the pool away: the tables now live in the
PSRAM of segment `0xB000` instead of in 448 cells of the dictionary, so the
compiler grew by another 548 cells to 11,304 and the tables are no longer
bounded.

The strings took the same road. The two arenas — 500 cells for the literals
of a session and 200 for the concatenations — are gone, and the strings live
in the heap as well, so the compiler shrank by 530 cells to 10,774 and a
session is no longer bounded by the old fixed arenas.

The collector took 927 cells of that back: the compiler was 11,701 cells and
23,071 were still free. What the collector buys is the room of the objects
that nothing points at: a table or a string that is dropped keeps its block
until the next collection, so a session that creates hundreds of tables, or
that keeps concatenating, exhausts the heap between two collections and is
told so with `-34`.

The boolean literals, the semicolon, the elseif chain, the string comparison
and `length()` took 589 cells of that headroom: at that point the compiler was
12,290 cells and 21,556 were still free.

The value stack took 1,319 more: at that point the compiler was 13,609 cells
and 20,237 were still free. The stack itself is 1,024 of those cells; the
rest is the churn
of the handlers, which now read and write the stack instead of the Forth
data stack. Nothing a program can see changed: the values are the same three
cells in the same order, and a run still leaves the Forth data stack at depth
0.

The operators took 1,535 more: the compiler is 15,144 cells and 18,702 are
still free. The short circuit needs the two jumps and the drop, the five
bitwise opcodes need their handlers, and the loops need the stack of the
break slots; the source grew by 7,801 characters, which cost four more
source slices.

The functions took 4,747 more: the compiler is 19,891 cells and 13,094 are
still free. The frames, the pool of the names, the parse of the function
statement and the collector's new roots cost more than the estimate of 2,600;
the source grew by 24,894 characters, which cost nine more source slices.

The numeric `for` took 701 more: the compiler is 20,592 cells and 12,393 are
still free. The check of the loop, the parse of the statement and the frame
of the top level cost twice the estimate of 350; the source grew by 5,955
characters, which cost one more source slice.

The multiple values took 2,758 more: the compiler is 23,350 cells and 9,635
are still free. The sixth cell of the frame, the descriptors of the targets,
the second print opcode and the vararg area cost three times the estimate of
900; the source grew by 19,665 characters, which cost seven more source
slices. The free cells are now under the 12,000 that the plan asks for, and
the remedy (a smaller value stack, or a part of the profile in the heap) is
deferred to the next batch that needs the room.

The globals took 2,254 more: the compiler is 25,604 cells and 7,381 are still
free. The name table grew from sixteen names to 128 — the name cells, the
length cells and the three-cell slots — and the source grew by 335
characters, which the thirty-seven slices still hold.

The nested assignment took 7 more: the compiler is 25,611 cells and 7,374 are
still free. The whole batch is one word, `l-index`, which the single target
and the target list share: it parses `[key]` and reads the place while
another `[` follows. The source grew by 409 characters, which the
thirty-seven slices still hold.

The generic `for` took 1,391 more: the compiler is 27,002 cells and 5,983 are
still free. The natives, the call path for a native and the `FORSTEP` opcode
cost nearly twice the estimate of 800; the source grew by 7,449 characters,
which cost two more source slices.

The table constructors took 464 more: the compiler is 27,466 cells and 5,519
are still free. The hidden local of the constructor, the `TPACK` opcode and
the parser of the fields cost less than the estimate of 600; the source grew
by 2,656 characters, which cost one more source slice.

The source buffers took 2,089 more: the compiler is 29,555 cells and 3,430
are still free. The pending source is 1,321 cells with a cap of 1,200
characters and the token arrays hold 512 tokens, against 768 cells and 256
tokens before. The token cap was the real limit: a function body of sixty
statements is 699 characters but 300 tokens. The source grew by 515
characters, which cost one more source slice.

The environment took 1,043 cells and three source slices at V1: the program
buffer in the heap, the numbered lines, the commands and the slice loader. To
keep a margin the value stack went from 1,024 to 512 cells, the pending source
from 2,048 to 1,321 and the tokens from 512 to 448. V2 added the saving and
renaming commands and moved the token arrays into the kernel's `slice-buf`,
which gave 1,344 cells back; the compiler ends at 30,220 cells with 1,819 free.
The source grew by 13,339 characters in all, which cost five more source
slices.

The name budget and the globals are per *session*, not
per line. That is what makes the state carry from one line to the next, and
it is also what bounds a session: 128 names for the whole session, none of
the globals reclaimed.

## Testing

`tests/native-lila.test.js` is the executable specification. It:

1. assembles `asm/forth_nano.asm` with the D16SEG defines and the soft-float
   library, and scatters the flat image into the segmented map, matching
   `flash_boot.sv`;
2. loads the SPI slices, types the compiler into the console one line at a
   time, and fails if the outer interpreter reports an error;
3. types a fixture program line by line and compares the machine output with
   the `lua5.4` 5.4.8 fixture;
4. types `depth . cr` and requires `0`;
5. runs the float cases and checks the kernel's `f.` output;
6. runs the escape cases, including the UTF-8 ones as bytes, and checks the
   invalid escapes;
7. runs the table cases — the constructor, the reads and writes, the border,
   the delete, a table in a table, a table in a global, a table in a block and
   in a loop — and checks that a table grows past eight entries and that a
   session holds more than eight tables;
8. runs every rejection case and checks its negative code;
9. runs every unfinished-source case and checks that it reports `-23`;
10. checks that the state carries from one line to the next, that a block can
    be spread over several lines, and that a rejected line does not poison the
    next one;
11. checks that comment-only and empty sources compile to a halt;
12. checks a deep expression and a long concatenation - the two that keep the
    most values alive at once - and that the Forth data stack is at depth 0
    after each of them;
13. runs the operators: the short circuit of `and` and `or` (a division by
    zero in the unused operand is not evaluated), `not` on every tag, the
    bitwise operators and the shifts on the 32-bit boundary, `break` in a
    `while`, in a `repeat` and in a nested `if`, and `repeat ... until`;
14. checks the reserved words as names (`-54`), a `break` outside a loop
    (`-43`) and a `repeat` without an `until` (`-55`);
15. runs the functions: a function that returns a value and one that returns
    nothing, the recursion, a function in a table and as an argument, the
    identity of a function, the anonymous function, the local function, the
    shadowing rules, the locals that die with their block, `local x = x + 1`
    reading the outer `x`, an assigned parameter, and a call with too few and
    with too many arguments;
16. checks the errors of the functions: a `local` outside a function (`-44`),
    a `return` outside a function (`-42`), a call of a value that is not a
    function (`-41`) and a body that does not fit in the room of the buffer
    (`-37`);
17. checks that the collector runs inside a function and that the function
    value that is only in a local survives it;
18. runs the numeric `for`: the two forms, the negative step, the break, the
    empty body, the control variable that is a local and is gone after the
    loop, the bounds and the step that are names or calls, the nested loops,
    the loops inside the other loops and the loop of a thousand turns;
19. checks the errors of the loop: a float bound (`-51`), a step of zero
    (`-52`), the missing `=` (`-21`), the missing `,` (`-39`), the missing
    `do` (`-16`) and `for` as a name (`-54`);
20. runs the multiple values: the two values of a call, the swap, the two
    calls, the mixed target list, the target that gets nil, the indexed
    targets, the old key, the varargs, `select("#", ...)`, the negative
    index, the index past the end, the varargs returned and passed on, the
    function without a `return` and the empty `print`;
21. checks the errors of the groups: `...` outside a vararg function (`-47`),
    `select` with an index of zero (`-48`), a negative index past the start
    (`-48`) and the `local` list that is not implemented (`-13`);
22. runs the generic `for`: `pairs` over three entries, `ipairs` over an
    array and up to a hole, an empty table, one loop variable, `break`
    inside, nested loops, `pairs` and `next` as values, the loop variables
    as locals that are gone after the loop;
23. checks the errors of the iteration: `next` on a value that is not a
    table (`-49`), a key that is not in the table (`-50`) and a generic
    `for` without `in` (`-56`).
24. runs the table constructors: the array part, the record part, a mixed
    constructor, a trailing comma, a nested constructor, string values, a
    call as the last value and as the only one, a call with no values at the
    end, and a constructor in a function;
25. checks the errors of the constructors: a field without a comma (`-27`)
    and a bracketed key (`-9`).
26. compiles a function body of sixty statements — 699 characters and 300
    tokens — and checks its result and the depth of the data stack.
27. runs the environment: `!help` and `!dir`, a numbered line that does not
    run, the buffer in number order, insert, replace and delete, `!run`,
    `!new`, the line number of a `-23` and of a `-9`, a missing slice, an
    unknown command, a text slice listed and run, and plain LILA still
    immediate.
28. saves, loads and renames: `!save` and the read back, `!load` and `!run`,
    `!save` with no name, `!rename` and the old name gone, `!renumber`, the
    `!edit` placeholder, and the bad-name messages.

To add a language case, add its lines to `program` and its expected lines to
`expected` in the test, keeping them in `lua5.4` agreement. A float case does
not fit that fixture, because the float output is the kernel's and not Lua's:
add it to `floats` instead. A table case fits the `tables` list, with its
expected output as a string. To add a rejection, append `[name, source, code]`
to `rejected`; to add a source that may be continued, append `[name, source]`
to `unfinished` and expect `-23`. The test embeds the expected output, so it
does not need Lua installed.

The archived host prototype had its own test suite,
`archive/lila-host/test.fs`, run with `gforth`. It is not built and not run
any more: the prototype is retired, and the profile is the reference. The
suite is kept for its history and for the semantics it pins down.

`tests/native-lila-slice.test.js` is the device-faithful twin: it loads the
same compiler from the config flash with `s" lila" need` instead of typing it
in, then runs the same fixture and checks the same depth. It also checks the
float profile and the table profile on the compiler that came out of the
flash. The two tests share a boot harness in `tests/native-lila-harness.js`.

`tests/native-lila-heap.test.js` is the heap's own test: it loads the
compiler from the flash and then looks at the heap from the Forth prompt. It
checks the empty heap, the growth of a table at 75 %, the alloc/free/reuse of
a block, the split of a block that is too big, the float path through the
heap, the FPU with a stray ES, the depth of the data stack, the console, and
the two ways the heap can say no: `-34` when it is full, at the allocator and
in a session. It checks the strings as well: more literals and more
concatenations than the old arenas held, strings as table keys, the refusal of
a concatenation that is not between two strings (`-36`) and the full heap with
a string in it. And it checks the collector: a block that nothing points at
comes back, a table that is still in use stays, what a table holds stays, a
dropped table is reclaimed, every free block stays on the free list, two free
blocks that follow each other are merged into one, the flag turns the collector
off, and the collector runs between the statements of a line — the loop that
grows a string fifty times over runs with the collector on and reports `-34`
with it off. It checks the collector and the frames as well: a function value
that is only in a local of a frame survives a collection, and a function value
that nothing points at is given back. The
session that fills the heap asks for a thousand tables in a loop, so the test
takes a few seconds.

`tests/native-lila-noram.test.js` is the board without the RAM: it cuts the
simulator's memory short below the heap segment, so the session cannot probe
the segment and reports `-35`.

## Extending the profile

The implementation is arranged so each extension touches a small number of
places:

- **New binary operator:** add its static fragment near `p-plus`, give it a
  precedence and opcode in `l-binop`, add an opcode constant, add a handler
  (`v-take`, the operation, `vnum`), and append the handler to `l-ops`.
- **New unary operator:** add a fragment, match it in `l-unary`, and emit a
  new opcode that consumes one value and pushes one.
- **New statement:** add a keyword fragment, match it in `l-stmt`, and write a
  handler that emits code. Use `l-block` for a body and `l-jz`/`l-jmp` plus
  `l-patch` for branches.
- **New type:** add a tag, extend `v-falsy?`, `v-print` and `v-take`, and
  decide what arithmetic and comparison mean for it. The value size is fixed
  at three cells.
- **Locals or functions:** these need more than a parser hook. They need
  storage beyond the 16 global slots, a frame or heap layout, and a calling
  convention. The archived host prototype has designs for both; see
  `TYPEPLAN.md` and `archive/lila-host/README.md`. The functions and the
  locals are in the profile now: the frame is on the value stack, the names
  of the locals are in the pool `l-lsym`, and the call convention is the
  five `CALL`/`RET`/`LGET`/`LSET`/`FUNC` opcodes. The numeric `for` is in
  the profile too: the control variable is a local of the loop body, the
  limit and the step are two hidden locals after it, and the check of the
  loop is the `FORCHK` opcode.
- **Bigger tables:** the tables grow already, and the collector gives the room
  of a dropped table back; the base library and the optional `!lib` prelude
  now provide `type`, `tostring`, `tonumber`, `error`, `assert`, `floor`, the
  math helpers, the `table` helpers, the string helpers and `pcall`; the next
  library call is `table.sort` (see `LILALIB.md`).

Some DeepForth-specific traps are worth remembering when editing the file:

- `variable` leaves its cell address on the stack, so the declarations here
  end in `drop`.
- There is no `>=` or `<=`; use `< 0=` or the double-cell equivalents.
- `do`/`?do`/`loop` only compile inside a definition.
- `code,` stores cells, not bytes, and jump targets are cell indices.
- Every opcode handler must advance `l-pc` by the opcode's total size,
  including operand cells.
- `v-take` deliberately keeps two-cell doubles while discarding tags; the
  stack order is `(low high)` with high on top.
- The kernel's `s>f` sign-extends its cell, so a cell with bit 15 set cannot
  be converted to a float directly; mask it first.
- The float pair is `(low high)` with the high half on top, the same order the
  kernel float words read.
- The heap words own ES: `hget`, `hset`, `h-print`, `h-compare`, `hmove` and
  `l-astr` point it at the segment `0xB000` and put it back at the I/O window
  `0xF000` before they return. A word that reads the heap and then leaves
  ES alone would break the console and the FPU far-return stubs.
- A byte in the heap is a whole cell, so the bytes of a string are masked to
  0..255 by `emit` and are never a character code above that.

## File map

| path | contents |
|---|---|
| `lila/native/lila-native.fth` | compiler and VM |
| `lila/native/README.md` | short reference: ABI, subset, opcodes, limits, codes |
| `lila/LILANATIVE.md` | this guide |
| `tests/native-lila.test.js` | boot, compile, fixture, depth and rejection tests |
| `tests/native-lila-slice.test.js` | the same, loading the compiler from the flash |
| `tests/native-lila-heap.test.js` | the heap: growth, alloc/free/reuse, the split, the strings, the collector, `-34`, `-36`, `-37` |
| `tests/native-lila-noram.test.js` | the heap without RAM: `-35` |
| `tests/native-lila-harness.js` | the shared boot and console harness |
| `scripts/make_slices.mjs` | the slice catalog, including the `lila` object |
| `archive/lila-host/value.fs` | normative tag constants and three-cell helpers |
| `archive/lila-host/` | the retired gforth prototype: the design reference for what the device does not have yet |
| `TYPEPLAN.md` | value ABI, numeric payload and migration record |
| `LILATUTORIAL.md` | the tutorial for the language, on the device |
| `LUAPARITY.md` | the gaps of the profile against Lua 5.4 |
