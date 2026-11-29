# LILATUTORIAL — LILA for programmers who know another language

LILA is a small Lua-like language: tagged values, dynamic typing, tables, and
the control flow you expect. It is not Lua — a handful of differences will
bite you if you do not know them, and §13 lists them.

This tutorial assumes you already program in something. It does not explain
loops. It explains LILA.

Companions: `lila/README.md` (the full host semantics), `lila/native/README.md`
(the on-device profile), `lila/LILANATIVE.md` (how the device compiler works),
`LUAPARITY.md` (the gaps against Lua 5.4), `TYPEPLAN.md` (the value ABI) and
`LUAHEAP.md` (the device heap).

## 1. Two profiles, one language

| | host prototype | on-device profile |
|---|---|---|
| lives in | `lila/*.fs`, runs on gforth | `lila/native/lila-native.fth`, runs on Deep16 |
| start it | `lila-load` | the `lila` word at the DeepForth prompt |
| language | the whole LILA | a subset (§12) |
| numbers | 32-bit integers | 32-bit integers and single-precision floats |

The tutorial follows the host, which is the whole language. Every place where
the device differs is marked **[device]**.

## 2. Hello, world

On the host, a file of LILA is loaded with `lila-load`:

```sh
gforth -e 'include lila/lila.fs s" hello.lila" lila-load bye'
```

```lisp
print("hello, lila")
```

On the device, the compiler is a flash object and the program is typed at the
DeepForth prompt:

```text
> s" lila" need
> lila
L> print("hello, lila")
hello, lila
L>
```

The device session reads one line at a time. The globals carry from one line to
the next, an empty line ends the session, and a line that stops in the middle
of a statement waits for the rest of it.

## 3. Values and types

| type | literal | notes |
|---|---|---|
| nil | `nil` | the absence of a value; reading an unset global gives nil |
| boolean | `true`, `false` | a value, but **[device]** has no literals for it (§12) |
| number | `42`, `-7` | signed 32-bit, wraps around |
| float | `2.5` | **[device]** only — the host has no float type at all |
| string | `"text"` | immutable bytes |
| table | `{}` | the array-and-dictionary in one |
| function | `function f() end` | **[host]** only |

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

**Truthiness is Lua's: only `nil` and `false` are falsey.** Zero is true, the
empty string is true, an empty table is true.

```lisp
if 0 then print("zero is true") end    -- zero is true
```

Numbers are 32-bit signed and wrap:

```lisp
print(2147483647 + 1)    -- -2147483648
```

## 4. Variables

A name is a global. **[host]** `local` makes it block-scoped: it lives to the
end of the enclosing block and shadows an outer name. The right-hand side is
evaluated before the name becomes visible, so `local x = x + 1` reads the
outer `x`. A function's parameters are locals of the call.

**[host]** Several names can be assigned at once, and the targets are
evaluated before any store:

```lisp
a, b = 1, 2
a, b = b, a            -- a swap
```

**`=` is assignment *and* equality.** In a condition it compares:

```lisp
if x = 1 then print("one") end
```

`==` and `~=` work as well (`~=` is "not equal"). **[device]** Here `=` is
assignment only: a comparison must be written `==`, and `x = 1` in a
condition is a parse error.

## 5. Operators

From the tightest to the loosest binding:

| Operators | Meaning |
|---|---|
| `^` | power (right-associative) |
| `not`, unary `-`, `#` | negation, length or border |
| `*` `/` `%` `//` | multiply, divide, modulo, floor division |
| `+` `-` | add, subtract |
| `..` | concatenate (right-associative) |
| `<` `>` `<=` `>=` | order |
| `=` `==` `~=` | equality |
| `and` `or` | **[host]** short-circuit logic |

Notes that matter:

- `+` needs two numbers and `..` needs two strings. Nothing is coerced:
  `"a" + "b"` and `1 .. "a"` are errors, not conversions.
- `%` and `//` floor: the quotient goes toward negative infinity and the
  remainder takes the sign of the divisor. `-7 // 2` is `-4`, `-7 % 2` is `1`.
- **[host]** `/` is integer division that floors as well, so `10 / 4` is `2`.
  **[device]** `/` always gives a float, so `10 / 4` is `2.5000`, and `^`
  always gives a float too.
- **[host]** `^` is an integer power and wants a non-negative integer
  exponent. **[device]** `^` is the float power of Lua and is right
  associative: `2 ^ 3 ^ 2` is `512.0`, and `-2 ^ 2` is `-4.0` because `^`
  binds tighter than the unary minus.
- **[host]** `and` and `or` short-circuit and return one of their operands,
  the way Lua's do. `not` always gives a boolean.
- **[device]** Comparison is numeric only: `"a" < "b"` is an error there.

## 6. Tables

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
  function. Two keys match when their tags and payloads are equal, so a table
  used as a key has identity semantics.
- A missing key reads as nil, and **assigning nil deletes the key**.
- There are no constructors with contents: `{1, 2, 3}` and `{x = 1}` are
  rejected on both profiles. Fill the table instead.
- Nested **reads** work (`t["a"]["b"]`), nested **assignment** does not
  (`t["a"]["b"] = 1` is rejected): assign the inner table to a variable first.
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

**[host]** Iteration is `for k, v in pairs(t)` (every key) or
`for i, v in ipairs(t)` (the sequence part), and `next(t, key)` walks the
table by hand. **[device]** There is no iteration yet: a table is read one
key at a time.

## 7. Strings

Strings are immutable byte strings. The literal set is Lua's:

| Escape | Result |
|---|---|
| `\a \b \f \n \r \t \v` | bell, backspace, form feed, newline, return, tab, vertical tab |
| `\\ \" \'` | backslash, double quote, single quote |
| `\ddd` | one to three decimal digits, at most 255 |
| `\xXX` | exactly two hexadecimal digits |
| `\z` | skip the following whitespace |
| `\u{...}` | UTF-8 of a code point (**[device]** at most `0xFFFF`) |

```lisp
print("hello, " .. "lila")   -- hello, lila
print(#"hello")              -- 5
```

**[host]** `length(s)` and `len(s)` are the same as `#s`. **[device]** Only
`#s` exists.

A string is compared with `<`, `>` and `=`, lexicographically, **[host] only**
— the device compares numbers only.

## 8. Control flow

**[host]** The full set:

```lisp
if x < 0 then
  print("negative")
elseif x = 0 then
  print("zero")
else
  print("positive")
end

while i < 10 do
  i = i + 1
end

for i = 1, 10 do        -- inclusive, the step may be negative
  print(i)
end

for i = 1, 10, 2 do
  print(i)
end

repeat
  i = i - 1
until i = 0
```

**[host]** `break` leaves the innermost loop, `do ... end` is a block that
adds a scope, and `for k, v in pairs(t)` is the generic loop. **[device]**
The subset is `if ... then ... else ... end`, `while ... do ... end` and
`do ... end`: no `elseif`, no `for`, no `repeat`, no `break`.

A one-line body separates its statements with `;`:

```lisp
if x > 0 then y = 1 ; z = y + 1 end
```

**[device]** `;` is rejected: one line is one statement.

## 9. Functions (host)

The device has no functions yet, so everything in this section is the host
profile.

```lisp
function twice(v) return v * 2 end
print(twice(21))                  -- 42

local function fact(n)
  if n < 2 then return 1 end
  return n * fact(n - 1)
end
print(fact(5))                    -- 120
```

- A function is a value: store it, pass it, return it. Two closures are equal
  only when they are the same closure.
- Parameters are locals of the call; every other name a function assigns is a
  global unless it is declared `local`.
- A nested function captures the locals of its enclosing function, so a
  closure keeps its frame alive.
- `return` may appear anywhere in the function body and leaves it at once. A
  function without a `return` gives nil.
- A parameter whose name ends in `$` must be given a string; the call is
  checked at compile time.
- A function can return several values, and the caller can take them apart:

```lisp
function pair() return 1, 2 end
a, b = pair()          -- a = 1, b = 2
c = pair()             -- c = 1
```

- `...` is the list of the extra arguments of a vararg function.

## 10. The library (host)

**[host]** The device has no library at all.

| Function | Result |
|---|---|
| `type(v)` | `"nil"`, `"number"`, `"boolean"`, `"string"`, `"table"`, `"function"` |
| `tostring(v)`, `tonumber(s [, base])` | the usual conversions |
| `assert(v, msg)`, `error(v)`, `pcall(f, ...)` | errors, see §11 |
| `next`, `pairs`, `ipairs` | iteration |
| `setmetatable`, `getmetatable`, `rawget`, `rawset`, `rawequal` | metatables |
| `table.insert`, `table.remove`, `table.concat`, `table.sort`, `table.pack`, `table.unpack` | sequence helpers |
| `string.len`, `string.sub`, `string.upper`, `string.lower`, `string.rep`, `string.reverse`, `string.byte`, `string.char`, `string.find` | string helpers, 1-based |
| `math.abs`, `math.max`, `math.min`, `math.floor`, `math.ceil`, `math.type` | integer math |

`lila/README.md` has the exact behaviour of each of them.

## 11. Errors

**[host]** A runtime error carries a value. `error(v)` raises it,
`assert(v, msg)` raises when `v` is falsey, and `pcall` catches both:

```lisp
function bad() error("boom") end
ok, msg = pcall(bad)
print(ok, msg)        -- false boom
```

An uncaught error aborts the chunk. A compile-time error (a wrong operator, a
missing `end`) is not catchable.

**[device]** There are no functions, so there is no `pcall`. A failure prints
`LERR <code>` and the session carries on with the next line. The codes are
listed in `lila/native/README.md`; the ones you meet first are:

| code | meaning |
|---|---|
| -4 | an invalid escape in a string |
| -13 | a statement must start with a name (a `;` is not one) |
| -21 | an expected `=` is missing, or an unsupported statement such as `function`, `local` or `for` |
| -23 | the line ended in the middle of a statement — not an error |
| -24 | division by zero |
| -26 | a non-numeric operand |
| -34 | the heap is full |
| -36 | `..` needs two strings |

A name that is not followed by `=` is parsed as an assignment, so `break` at
the end of a line gives -23 (the line looks unfinished) and `break print(1)`
gives -21.

## 12. On the device

The on-device profile is a **conformance subset**: the same table semantics and
the same numeric tower as Lua 5.4, but a smaller language and its own limits.

**What it has:** globals and assignment; integer and float literals; strings
with the escapes of §7; `+ - * / // % ^`; `== ~= < > <= >=`; `..`; `print`;
`if/then/else/end`; `while/do/end`; `do/end`; tables (`{}`, `t[k]`,
`t[k] = v`, `#t`); and `--` comments to the end of the line.

**What it does not have:** functions, `local`, `elseif`, `for`, `repeat`,
`break`, `and`/`or`/`not`, bitwise operators, varargs, multiple values,
iteration over a table, string comparison, `length()`, table constructors with
contents, and nested assignment. Everything in that list is rejected with a
negative code rather than given a new meaning.

Two traps worth repeating:

- **There are no boolean literals.** `true` and `false` are ordinary names,
  so `x = true` assigns **nil**. A boolean comes from a comparison:
  `if x == 1 then`.
- **`=` does not compare.** Write `x == 1`; `if x = 1 then` is a parse error
  (`-14`).

**The limits** (`lila/native/README.md` has the full table):

| area | limit |
|---|---|
| source | 700 characters, 120 per line |
| tokens | 256 per line |
| global names | 16 |
| bytecode | 1024 cells per line |
| strings and tables | the heap of segment `0xB000` (64 K cells) |

The strings and the tables live in a heap in the PSRAM, so they grow with the
memory. A collector gives the room of the objects that nothing points at
back; it runs between the statements when the heap is three quarters full, and
it can be turned off before a session with `lila-gc off` at the DeepForth
prompt.

A float prints with four decimals and a trailing space (`2.5000 `), where Lua
prints `2.5`. A table prints as `<table>`, where Lua prints its address.
`print` separates its arguments with a tab on the device; the host prints them
back-to-back, with no separator at all.

## 13. Traps

| If you come from | You expect | LILA does |
|---|---|---|
| Python, JavaScript | `==` for equality | `=` is assignment *and* equality **[host]**; `==` and `~=` also work. **[device]** `=` is assignment only |
| Python, JavaScript | 0 is falsey | only `nil` and `false` are falsey |
| Python | `+` joins strings | `+` needs two numbers, `..` needs two strings, no coercion |
| Python | `len(x)` | `#x`; `length(s)` **[host]** |
| Python | lists and dicts | one table type for both; `{}` only, no `{1, 2}` |
| JavaScript | `===` | none; tables and functions compare by identity |
| C, Java | `%` truncates | `%` and `//` floor: `-7 % 2` is `1`, `-7 // 2` is `-4` |
| Lua | `/` gives a float | **[host]** `/` is integer division; **[device]** `/` gives a float |
| Lua | `#t` is the length | `#t` is the border; a hole ends it |
| everyone | `t.a.b = 1` | nested assignment is rejected; use a variable for the inner table |
| everyone | `;` ends a statement | no statement terminator; `;` only separates statements in a one-line body **[host]** |
| everyone | `print` separates its arguments | the host prints them back-to-back, the device with a tab |
| everyone | functions | **[device]** none yet — write straight-line code, or a loop |

## 14. Where to go next

- `lila/README.md` — the full semantics of the host: functions, closures,
  metatables, the library, the limits.
- `lila/native/README.md` — the on-device profile: the supported subset, the
  bytecode, the limits, every error code.
- `lila/LILANATIVE.md` — how the on-device compiler and VM work.
- `LUAPARITY.md` — what LILA still lacks against Lua 5.4, and the plan.
- `lila/examples/` — programs to run on the host.
- `LUAHEAP.md` — the heap of the device: the allocator, the collector, the
  measurements.
