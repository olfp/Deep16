# LILATUTORIAL — LILA on Deep16

LILA is a small language of its own: tagged values, dynamic typing, tables,
and the control flow you expect. A handful of details work differently from
what you may be used to, and §12 lists them.

LILA runs **on the board**: the compiler and the bytecode VM are one Forth
file, `lila/native/lila-native.fth`, and the program is typed at the DeepForth
prompt. There is no host in the loop.

This tutorial assumes you already program in something. It does not explain
loops. It explains LILA.

Companions: `lila/native/README.md` (the reference for the profile),
`lila/LILANATIVE.md` (how the compiler and the VM work), `LUAPARITY.md` (the
remaining differences from the reference language, and the plan), `TYPEPLAN.md`
(the value ABI), `LUAHEAP.md` (the heap)
and `LILASTATUS` (where the work stands).

## 1. Getting started

The compiler is a TEXT object in the config-flash image. Load it and start a
session:

```text
> s" lila" need
Loading lila

 ok
> lila
Lila ready.
print("hello, lila")
hello, lila
```

The session reads **one line at a time**. Everything on a line is compiled and
run before the next line is read, and the globals carry from one line to the
next:

```text
x = 3
print(x)
3
```

The session prints `Lila ready.` once and then reads lines without a prompt.
An empty line is not a quit: `!quit` ends the session, and `lila` starts a new
one without loading the compiler again. A line that stops in the middle of a
statement is not an error: the session asks for the rest of it, so a block can
be spread over several lines.

```text
if x > 2 then
print("big")
end
big
```

A new `lila` call starts a new session: the heap is emptied and the globals
are nil again.

**The session has a few commands and a program buffer.** A line that starts
with `!` is a command, and a line that starts with a digit is a program line;
every other line is LILA, as above:

```text
10 x = 1
20 x = x + 2
!list
   10  x = 1
   20  x = x + 2
!run
print(x)
3
```

The numbered lines go into the program buffer instead of running. A number
replaces the line with that number, a line of just the number deletes it, and
the numbers step by 10 so `15 x = 0` fits between two of them. The commands
are:

| command | what it does |
|---|---|
| `!run` | run the program buffer |
| `!run name` | load the text slice `name` and run it |
| `!list` | list the buffer with the line numbers |
| `!list name` | load the slice into the buffer and list it |
| `!load [BF:|SD:]name` | read a BF slice chain or a FAT text file into the buffer |
| `!save` | write the buffer back to its current file |
| `!save [BF:|SD:]name` | write the buffer to that slice or FAT file |
| `!copy [BF:|SD:]src [BF:|SD:]dst` | copy between BF chains and FAT files |
| `!delete [BF:|SD:]name` | remove a BF chain or a FAT file |
| `!rename [BF:|SD:]from [BF:|SD:]to` | rename a BF slice or an SD file |
| `!edit [BF:|SD:]name` | open the file in ted, then load it back |
| `!renumber` | step the lines by 10 again |
| `!dir` | list the slices |
| `!new` | empty the buffer |
| `!cancel` | drop the statement that is waiting for more lines |
| `!quit` | end the session |
| `!help` | a short reminder |

A slice is one 4 KB config-flash sector (2,040 characters) and may be a chain
of them; its lines are numbered 10, 20, 30 in the listing and in an error,
which names the line: `20 : LERR -9`.

`!save name` writes the buffer to a TEXT slice, `!load name` reads one back,
`!rename from to` renames one, and `!renumber` numbers the buffer 10, 20, 30
again. After a load or a save the session remembers the name, so `!save` alone
writes back to it. A bare name is a BF slice; `BF:name` makes that explicit.
`!load SD:name`, `!save SD:name` and `!edit SD:name` use a FAT text file after
`s" lilasd" need`; `!edit name` opens the file in ted and reloads it when the
editor returns. `!copy`, `!delete` and the BF-chain/SD `!rename` live in
`s" lilasd" need`; they take `BF:`/`SD:` names, copy follows BF chains, and
delete frees the chain or the FAT file.

## 2. Values and types

| type | literal | notes |
|---|---|---|
| nil | `nil` | the absence of a value; an unset global reads as nil |
| boolean | `true`, `false` | literals; a comparison gives one too |
| number | `42`, `-7` | signed 32-bit, wraps around |
| float | `2.5` | single precision; prints with four decimals |
| string | `"text"` | immutable bytes |
| table | `{}` | the array-and-dictionary in one |
| function | `function(x) ... end` | a value; it can be stored, passed and returned |

Every value carries its own tag, so variables are dynamically typed and may
change type between assignments:

```lisp
v = 1
print(v)              -- 1
v = "now a string"
print(v)              -- now a string
v = nil
print(v)              -- nil
```

**Only `nil` and `false` are falsey.** Zero is true, the empty string is
true, an empty table is true.

```lisp
if 0 then print("zero is true") end    -- zero is true
```

**`true` and `false` are literals, not names.** `x = true` assigns the boolean
true, and `print(false)` prints `false`:

```lisp
x = true
print(x)              -- true
print(false)          -- false
```

Two booleans compare with `==` and `~=`; the ordering comparisons are not
defined for them: `true < false` is an error.

Numbers are 32-bit signed and wrap:

```lisp
print(2147483647 + 1)    -- -2147483648
```

## 3. Variables

A name is a global. There are sixteen of them per session, and reading a name
that was never assigned gives nil:

```lisp
print(zz)            -- nil
```

Reading an unknown name takes a slot of the sixteen, like assigning it does,
so a program that reads many names runs out of globals.

**`=` is assignment.** It does not compare:

```lisp
x = 1
print(x)             -- 1
```

The equality test is `==`, and `~=` is "not equal". A comparison in a
condition is written with `==`; `if x = 1 then` is a parse error.

A literal is not a name, so it cannot be the target of an assignment:
`true = 1` is rejected with `-21`.

**`local` declares a name inside a function.** A local dies with the block it
was declared in, and it shadows a global of the same name:

```lisp
x = 5
function f()
  local x = 10
  print(x)            -- 10
end
f()
print(x)              -- 5
```

The value of the expression is computed before the name becomes visible, so
`local x = x + 1` reads the *outer* `x`:

```lisp
x = 5
function f()
  local x = x + 1    -- the outer x, so 6
  print(x)            -- 6
end
```

`local x` without a value declares nil. A `local` outside a function is an
error (`-44`).

## 4. Operators

From the tightest to the loosest binding:

| Operators | Meaning |
|---|---|
| `^` | power (right-associative) |
| unary `-`, `~`, `#`, `not` | negation, complement, length or border, negation of the truth |
| `*` `/` `%` `//` | multiply, divide, modulo, floor division |
| `+` `-` | add, subtract |
| `..` | concatenate (right-associative) |
| `<<` `>>` | shift left, shift right |
| `&` | bitwise and |
| `~` | bitwise xor |
| `\|` | bitwise or |
| `==` `~=` `<` `>` `<=` `>=` | equality and order |
| `and` | logical and (short-circuit) |
| `or` | logical or (short-circuit) |

Notes that matter:

- `+` needs two numbers and `..` needs two strings. Nothing is coerced:
  `"a" + "b"` and `1 .. "a"` are errors, not conversions.
- `%` and `//` floor: the quotient goes toward negative infinity and the
  remainder takes the sign of the divisor. `-7 // 2` is `-4`, `-7 % 2` is `1`.
- `/` always gives a float, so `10 / 4` is `2.5000`, and `^` always gives a
  float too.
- `^` is the float power and is right-associative: `2 ^ 3 ^ 2` is
  `512.0000`, and `-2 ^ 2` is `-4.0000` because `^` binds tighter than the
  unary minus.
- **Integers and floats are distinct types.** `+`, `-` and `*` keep the type
  of their operands, `/` and `^` always give a float, `//` and `%` keep the
  type, and an integer compares with a float by value (`2 == 2.0` is true).
- **Two strings compare by their bytes**: the order is the order of the
  bytes, and a prefix is the smaller string.

  ```lisp
  print("a" < "b")       -- true
  print("abc" < "abd")   -- true
  print("ab" < "abc")    -- true
  ```
- **The logical operators short-circuit.** `and` gives
  its left value when it is falsey and its right value otherwise; `or` gives
  its left value when it is truthy. The right operand is only evaluated when
  it is needed, so `false and 1 / 0` is `false` and `true or 1 / 0` is `true`.
  `not` gives a boolean, so `not 0` is `false` and `not nil` is `true`.

  ```lisp
  print(true and 1)      -- 1
  print(false or 7)      -- 7
  print(not nil)         -- true
  ```
- **The bitwise operators work on the 32-bit integers only.** A float or a
  string operand is an error, and the result wraps around the 32 bits. The
  count of a shift is taken modulo 32, so a shift by 33 is a shift by 1 and a
  shift by -1 is a shift by 31.

  ```lisp
  print(5 & 3)           -- 1
  print(5 | 3)           -- 7
  print(5 ~ 3)           -- 6
  print(~0)              -- -1
  print(1 << 4)          -- 16
  print(256 >> 4)        -- 16
  ```

## 5. Tables

A table is the one container. It is both the array and the dictionary of other
languages, and it is created empty:

```lisp
scores = {}
scores["alice"] = 10
scores["bob"] = 7
print(scores["alice"] + scores["bob"])   -- 17
print(scores["missing"])                 -- nil
```

- A key is any value except nil: a number, a string, a boolean, a table, a
  float. Two keys match when their tags and payloads are equal, so a table
  used as a key has identity semantics.
- A missing key reads as nil, and **assigning nil deletes the key**.
- **A constructor may have contents.** `{1, 2, 3}` fills the array part,
  `{x = 1, y = 2}` sets named keys, and the two forms may be mixed. A
  trailing comma is allowed, and a call as the last field appends all of its
  values: `{1, f()}`.
- Nested reads (`t["a"]["b"]`) and nested assignment (`t["a"]["b"] = 1`) both
  work, at any depth. The inner tables have to exist already.

```lisp
m = {}
m["a"] = {}
m["a"]["b"] = 3
print(m["a"]["b"])    -- 3
```
- `#t` is the **border**, not the count: the largest `n` for which the keys
  `1 .. n` are all present. A table of string keys has border 0.

```lisp
t = {}
t[1] = "x"
t[2] = "y"
print(#t)             -- 2
t[2] = nil
print(#t)             -- 1
```

A table prints as `<table>`.

## 6. Strings

Strings are immutable byte strings. The escape set is:

| Escape | Result |
|---|---|
| `\a \b \f \n \r \t \v` | bell, backspace, form feed, newline, return, tab, vertical tab |
| `\\ \" \'` | backslash, double quote, single quote |
| `\ddd` | one to three decimal digits, at most 255 |
| `\xXX` | exactly two hexadecimal digits |
| `\z` | skip the following whitespace |
| `\u{...}` | UTF-8 of a code point, at most `0xFFFF` |

```lisp
print("hello, " .. "lila")   -- hello, lila
print(#"hello")              -- 5
print(length("hello"))       -- 5
```

**`length(x)` is the same as `#x`**: the length of a string and the border of a
table. The name is only a call when a `(` follows it, so a global named
`length` is still a global.

A string compares with `<`, `>`, `<=`, `>=`, `==` and `~=`, by its bytes.

**The base library.** The calls that inspect or convert a value are natives,
so they are always there:

```lisp
print(type(1), type("s"), type(nil))   -- number, string, nil
print(tostring(42))                   -- 42
print(tonumber("123"), tonumber("x")) -- 123, nil
print(floor(1.8), floor(-1.2))        -- 1, -2
```

`type` returns `"nil"`, `"number"`, `"boolean"`, `"string"`, `"table"` or
`"function"`. `tostring` turns an integer, a boolean, nil, a table or a
function into a string. `tonumber` parses a decimal integer with an optional
sign and returns nil for anything else, including `"1.5"` and a value outside
the 32-bit range. The optional prelude adds float formatting and float
parsing. `assert(v, msg)` and `error(x)` throw `-61` with the message;
`assert(false)` prints `assertion failed`.

**Strings and logarithms.** `substr(s, i [, j])` takes a piece of a string,
with Lua's indices: 1 is the first byte, a negative index counts from the end,
and a missing `j` is the end. The range is clamped, and `substr(s, 4, 2)` is
the empty string:

```lisp
print(substr("abcdef", 2, 4))   -- bcd
print(substr("abcdef", -3))     -- def
print(substr("abcdef", 2))      -- bcdef
```

`log(x)` is the natural logarithm. An integer is converted to a float, and
the result is a float:

```lisp
print(log(1))       -- 0.0000
print(log(2.0))     -- 0.6931
```

**The optional prelude.** The rest of the library is LILA code in the flash.
Type `!lib` once in a session to compile it into the heap. It takes no
argument and always loads the `lila-lib` slice; it prints `Loading lila-lib`
before the compile and `library loaded` afterwards (the compile takes a
while):

```lisp
!lib
print(math["abs"](-3), math["pi"])        -- 3, 3.1416
print(table["concat"]({1, 2, 3}, ","))    -- 1,2,3
print(string["sub"]("abcdef", 2, 4))      -- bcd
print(sqrt(4), min(3, 1, 2), max(3, 1, 2)) -- 2.0000, 1, 3
print(tostring(1.5), tonumber("1.5"))     -- 1.5000, 1.5000
print(tostring(1e6), tonumber("1e3"))     -- 1.0000e6, 1000.0000
```

The prelude adds the globals `abs`, `min`, `max`, `sqrt`, `exp`, `ceil`,
`pi`, `insert`, `remove` and `concat`, the tables `math`, `string` and
`table`, and float-aware `tostring`/`tonumber`. A table member can be written
with a dot: `math.abs`, `string.sub`, `t.a.b`. The dot is exactly the index of
the brackets, so `t.f(2)` calls a field and `t.a.b = v` writes a nested field
(the inner table has to exist). The names are ordinary globals, so a program
may shadow them. A float prints with four decimals and a trailing space, as
`print` already showed.

The string helpers work on bytes:

```lisp
print(string.upper("aBc"), string.lower("aBc"))          -- ABC, abc
print(string.rep("ab", 3, "-"), string.reverse("abc"))   -- ab-ab-ab, cba
print(string.byte("ABC", 2), string.char(65, 66))        -- 66, AB
```

`string.upper`, `lower`, `rep(s, n [, sep])` and `reverse` are ASCII-only;
`string.byte` and `string.char` are the `_byte` and `_char` natives.

`math.random()` gives a float in `[0, 1)`, `math.random(m)` an integer in
`1..m` and `math.random(m, n)` one in `m..n`. The sequence is a deterministic
15-bit LCG seeded with 12345, not a hardware source.

```lisp
print(math.random(1, 10))  -- an integer from 1 to 10
print(math.random())       -- a float from 0 up to 1
```

## 7. Control flow

The `if` chain runs the first arm whose test is true, and the others do not:

```lisp
x = 0
if x < 0 then
  print("negative")
elseif x == 0 then
  print("zero")
else
  print("positive")
end
```

The loops are `while ... do ... end`:

```lisp
i = 0
while i < 3 do
  print(i)
  i = i + 1
end
```

and `repeat ... until cond` runs the body at least once and ends when the
condition is true:

```lisp
i = 0
repeat
  i = i + 1
until i >= 3
print(i)                -- 3
```

**`for i = a, b do ... end` counts.** The bounds are evaluated once, and the
loop is inclusive: it runs for `a`, `a+1`, ... up to `b`:

```lisp
for i = 1, 3 do
  print(i)
end
```

The step is optional, and it may be negative:

```lisp
for i = 1, 5, 2 do
  print(i)              -- 1, 3, 5
end

for i = 3, 1, -1 do
  print(i)              -- 3, 2, 1
end
```

The control variable is a **local of the loop body**. A global of the same name
is not touched, and the name is not visible after the loop:

```lisp
i = 99
for i = 1, 3 do print(i) end   -- 1, 2, 3
print(i)                       -- 99
```

The bounds and the step have to be whole numbers: a float bound is an error
(`-51`), and so is a step of zero (`-52`).

The control variable is the counter of the loop, so a body that changes it
moves the loop. (An implementation that keeps a counter of its own and copies
it into the variable for each turn would not: that is not how LILA works.)

```lisp
for i = 1, 10 do
  if i == 3 then i = 8 end
  print(i)              -- 1, 2, 8, 9, 10
end
```

**`break` leaves the innermost loop.** It works in a `while`, in a
`repeat` and in a `for`, and it may sit inside an `if`:

```lisp
i = 0
while true do
  i = i + 1
  if i == 3 then break end
end
print(i)                -- 3
```

A `break` outside a loop is an error (`-43`).

**`for k, v in pairs(t) do ... end` iterates a table.** `pairs` visits every
entry, and `ipairs` visits the array part from `1` up to the first hole:

```lisp
t = {}
t["a"] = 1
t["b"] = 2
for k, v in pairs(t) do
  print(k, v)           -- a   1, then b   2
end

u = {}
u[1] = "x"
u[2] = "y"
for i, v in ipairs(u) do
  print(i, v)           -- 1   x, then 2   y
end
```

The loop variables are locals of the body, and they are gone after the loop.
`pairs` walks the slots of the table in their own order, so the order of the
keys is the order the table keeps, not the order they were written in.
`ipairs` stops at the first missing index.

The iterators are ordinary values: `pairs` and `ipairs` can be stored and
passed, and `next(t, k)` gives the key after `k` and its value. `next` on a
value that is not a table is an error (`-49`), and a key that is not in the
table is `-50`. A generic `for` without `in` is `-56`.

`do ... end` is a block that groups statements. It opens a scope, like every
other block: a `local` declared inside it dies with it.

```lisp
do
  print("in a block")
end
```

**A semicolon separates the statements of a line.** It is optional — the
statements of a line may follow each other without one — and an empty
statement (`;;`) is not an error:

```lisp
x = 3; y = 4; print(x + y);    -- 7
```

A comment starts with `--` and runs to the end of the line.

## 8. Functions

**`function name(a, b) ... end` defines a function.** The name is a global:

```lisp
function add(a, b)
  return a + b
end
print(add(2, 3))     -- 5
```

**The parameters are the first locals of the call.** A call with fewer
arguments fills the missing ones with nil, and a call with more drops the
extra ones:

```lisp
function first(a, b)
  return a
end
print(first(1))      -- 1
print(first(1, 2, 3))  -- 1
```

**`return` gives the value back.** It may sit anywhere in the function,
including inside an `if`:

```lisp
function sign(n)
  if n < 0 then return "negative" end
  return "not negative"
end
```

A function without a `return` gives no values: it is nil where one value is
wanted, and nothing where a list is wanted. A `return` outside a function is
an error (`-42`).

**A function is a value.** It can be stored, passed, returned and compared:

```lisp
function greet(name)
  print("hi " .. name)
end
f = greet
f("you")             -- hi you
```

Two functions are equal when they are the same function: `g == g` is true and
`g == h` is false, even when the two have the same source.

**The anonymous function `function(...) ... end` is a value too:**

```lisp
double = function(x) return x * 2 end
print(double(21))    -- 42
```

**`local function name(...) ... end` declares a local function.** The name is
not visible in the body of the function itself, so a recursive function has to
be the global form:

```lisp
function fact(n)
  if n <= 1 then return 1 end
  return n * fact(n - 1)
end
print(fact(5))       -- 120
```

**A nested function sees the locals of the function that holds it.** The
values are copied when the closure is made, so the host may return first:

```lisp
function outer()
  local v = 5
  function inner() return v end
  return inner()
end
print(outer())       -- 5

function make()
  local n = 0
  return function() n = n + 1 return n end
end
c = make()
print(c(), c(), c()) -- 1   2   3
```

Two closures made by the same call have a copy each, so a write through one
is not seen through the other. Only the immediate parent is searched, and a
closure captures at most four names.

**Calling a value that is not a function is an error** (`-41`).

**A call has no space before its parenthesis.** `f(1)` is a call; `f (1)` is
not — the parenthesis has to follow the name directly.

## 9. Several values

**A function can return several values.** `return a, b` gives two of them:

```lisp
function pair()
  return 1, 2
end
```

**A call that wants one value keeps the first one.** A call that wants a list
keeps them all:

```lisp
function pair()
  return 1, 2
end
x = pair()        -- x is 1
print(pair())     -- 1   2
```

**A list of targets takes the values apart.** A target that gets no value is
nil, and the values that no target takes are dropped:

```lisp
function pair()
  return 1, 2
end
a, b = pair()      -- a is 1, b is 2
x, y, z = pair()   -- z is nil
```

**The targets may mix names, locals and indexed places.** Every table and
every key is read before anything is written, so the key of an indexed
target is the old value:

```lisp
t = {}
i = 1
i, t[i] = 2, 3     -- i is 2, t[1] is 3
```

**`local a, b = ...` declares several names.** The values are taken in
order, a missing one is nil, and a group at the end expands:

```lisp
function pair() return 4, 5 end
function f()
  local a, b = pair()
  local c, d = 1
  print(a, b, c, d)  -- 4   5   1   nil
end
f()
```

**The varargs.** A function may take a variable number of arguments with
`...`:

```lisp
function show(...)
  print(...)
end
show(1, 2, 3)     -- 1   2   3
```

`...` is the first vararg where one value is wanted, and the whole list where
a list is wanted. `return ...` returns them, and `f(...)` passes them on:

```lisp
function show(...)
  return ...
end
print(show(4, 5))  -- 4   5
```

**`select` picks from the varargs.** `select("#", ...)` is their number, and
`select(n, ...)` is the list from the n-th on. A negative `n` counts from
the end:

```lisp
function show(...)
  print(select("#", ...))   -- 3
  print(select(2, ...))     -- 2   3
  print(select(-1, ...))    -- 3
end
show(1, 2, 3)
```

An index of `0` is an error (`-48`), and an index past the end selects
nothing. `...` in a function that does not declare it is an error (`-47`).

## 10. Errors

A failure prints `LERR <code>` and the session carries on with the next line.
The codes are listed in `lila/native/README.md`; the ones you meet first are:

| code | meaning |
|---|---|
| -4 | an invalid escape in a string |
| -13 | a statement must start with a name |
| -14 | expected `then` in `if` |
| -21 | an expected `=` is missing |
| -23 | the line ended in the middle of a statement — not an error |
| -24 | division by zero |
| -26 | an operand that is not a number (and not a string, in a comparison) |
| -27 | a field of a constructor is not followed by `,` or `}` |
| -34 | the heap is full |
| -36 | `..` needs two strings |
| -37 | the bytecode of the line does not fit in the buffer |
| -41 | the value that is called is not a function |
| -42 | `return` outside a function |
| -43 | `break` outside a loop |
| -44 | `local` outside a function |
| -47 | `...` outside a vararg function |
| -48 | `select`: the index is zero, or counts past the end |
| -49 | `next` needs a table |
| -50 | `next`: the key is not in the table |
| -51 | `for`: the bounds or the step are not numbers |
| -52 | `for`: the step is zero |
| -54 | a reserved word (`and`, `or`, `not`, `repeat`, `until`, `break`, `local`, `return`, `function`, `for`) cannot be a name |
| -55 | expected `until` after a `repeat` body |
| -56 | expected `in` after the names of a generic `for` |
| -57 | the program buffer is full |

`-23` is not a failure: the session waits for the next line, so the block may
be finished there.

`pcall(f, ...)` calls `f` and catches a throw: it returns `true` and the
results, or `false` and the numeric code. The message of `error` or `assert`
is printed only when the error escapes to the top level:

```lisp
print(pcall(function() return 1, 2 end)) -- true, 1, 2
print(pcall(function() error("x") end))  -- false, -61
```

`pcall` is a special form, not a value: `f = pcall` does not work.

A name that is not followed by `=` is parsed as an assignment, so `print` at
the end of a line gives -23 (the line looks unfinished) and `print 1` gives
-21.

## 11. The limits

| area | limit |
|---|---|
| source | 1,800 characters per pending statement, 120 per line |
| tokens | 448 per pending statement |
| global names | 128 |
| local names | 32 alive at once |
| nested functions | 8 deep |
| bytecode | 1024 cells per line |
| values on the stack | 170 |
| program lines | 128 lines, 2,296 cells |
| strings, tables and function bodies | the heap of segment `0xB000` (64 K cells) |

The strings, the tables and the code of the functions live in a heap in the
PSRAM, so they grow with the
memory. A collector gives the room of the objects that nothing points at
back; it runs between the statements when the heap is three quarters full, and
it can be turned off before a session with `lila-gc off` at the DeepForth
prompt.

A float prints with four decimals and a trailing space (`2.5000 `). A table
prints as `<table>` and a function as `<function>`, not as an address.
`print` separates its arguments with a tab.

## 12. Traps

| If you come from | You expect | LILA does |
|---|---|---|
| Python, JavaScript | `==` for equality | `=` is assignment only; `==` and `~=` compare |
| Python, JavaScript | 0 is falsey | only `nil` and `false` are falsey |
| Python | `+` joins strings | `+` needs two numbers, `..` needs two strings, no coercion |
| Python | `len(x)` | `#x`, and `length(x)` |
| Python | lists and dicts | one table type for both; `{}` only, no `{1, 2}` |
| Python, JavaScript | `print` separates its arguments with a space | with a tab |
| JavaScript | `===` | none; tables and functions compare by identity |
| C, Java | `%` truncates | `%` and `//` floor: `-7 % 2` is `1`, `-7 // 2` is `-4` |
| Most languages | a float prints as written | `2.5000 ` — four decimals and a trailing space |
| Some languages | `..` converts a number to a string | `..` needs two strings; `1 .. "a"` is `-36` |
| Dynamically typed languages | `==` across types is false | it is `-26` here |
| Most languages | integers are 64-bit | they are 32-bit here, and the bitwise operators wrap at 32 bits |
| C, Java | a shift by 32 is 0 | the count is taken modulo 32, so a shift by 32 is a shift by 0 bits and `1 << 32` is `1` |
| Python, JavaScript | `{a: 1}` uses names as keys | `{a = 1}` uses the name as a string key; `{[k] = v}` is not supported |
| JavaScript, Python | a nested function shares the enclosing cell | it copies the value when the closure is made, so two closures from one call do not share; only the immediate parent is searched |
| Most languages | `f (1)` is a call | the parenthesis has to follow the name: `f(1)` |
| Most languages | a `for` copies the control variable each turn | the control variable is the counter of the loop here, so it jumps to 8 and then to 9 and 10 |
| Most languages | `return` ends the function | it may sit anywhere in the function |
| Python, JavaScript | `a, b = 1, 2` declares two names | `local a, b = 1, 2` declares both names here too |
| everyone | `t.a.b = 1` | `t.a.b = 1` works here; it is `t["a"]["b"] = 1`, and the inner table has to exist |
| everyone | `;` ends a statement | no statement terminator; `;` only separates statements, and is optional |

## 13. Talking to the machine

The profile can read and write far memory and call Forth words:

```lisp
s = "ABC"
a = ptr(s)              -- the address of the string's bytes
print(peek(a))          -- 65, the first byte
poke(a, 66)
print(peek(a))          -- 66

print(forth("+", 2, 3)) -- 5: call the Forth word +
a, b = forth("dup", 7)  -- the word's whole stack effect
print(a, b)             -- 7   7
```

A far address is `segment:offset`, packed by `far(seg, off)`; `ptr(x)` gives
the segment-`0xB000` address of a string, a table or a function. Memory is
word-addressed, so `peek` and `poke` move one 16-bit cell; there is no far
byte. `forth` pushes 16-bit cells and returns every cell the word left as a
group; a non-integer argument is `-26`, a Forth throw is `-60`, and
`flasterr()` gives its code. These calls are not sandboxed: a write to segment
`0x1000`, `0x2000` or `0x3000` can crash the board.

## 14. Where to go next

- `lila/native/README.md` — the reference for the profile: the supported
  subset, the values, the bytecode, the limits, every error code.
- `lila/LILANATIVE.md` — how the compiler and the VM work.
- `LUAPARITY.md` — what the profile still lacks against the reference
  language, and the plan.
- `TYPEPLAN.md` — the three-cell tagged-value ABI.
- `LUAHEAP.md` — the heap of the profile: the allocator, the collector, the
  measurements.
- `LILASTATUS` — where the work stands and what was measured.
