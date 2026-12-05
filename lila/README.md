# LILA

LILA is a small Lua-like language. Its implementation is the **on-device
profile** in `lila/native/lila-native.fth`: a compiler and a bytecode VM that
run on Deep16 itself, with no host in the loop.

Start here:

| document | what it is |
|---|---|
| [`LILATUTORIAL.md`](../LILATUTORIAL.md) | the tutorial: LILA for programmers who already know another language |
| [`lila/native/README.md`](native/README.md) | the reference for the profile: the subset, the values, the opcodes, the limits, the error codes |
| [`lila/LILANATIVE.md`](LILANATIVE.md) | how the compiler and the VM work |
| [`LUAPARITY.md`](../LUAPARITY.md) | what the profile still lacks against Lua 5.4, and the plan |
| [`TYPEPLAN.md`](../TYPEPLAN.md) | the three-cell tagged-value ABI |
| [`LUAHEAP.md`](../LUAHEAP.md) | the heap of the profile: the allocator, the collector, the measurements |
| [`LILASTATUS`](../LILASTATUS) | where the work stands and what was measured |

Run it on the board:

```text
> s" lila" need
> lila
Lila ready.
print("hello, lila")
hello, lila
```

The session reads one line at a time. The globals carry from one line to the
next, an empty line is not a quit (`!quit` ends it), and a line that stops in
the middle of a statement waits for the rest of it (`!cancel` drops it).

A line that starts with `!` is a command (`!run`, `!list`, `!load`, `!save`,
`!rename`, `!edit`, `!renumber`, `!dir`, `!new`, `!cancel`, `!quit`, `!help`)
and a line that
starts with a digit is a program line: `10 x = 1` fills the program buffer,
`!list` shows it with its numbers, `!save name` writes it to a text slice, and
`!run` runs the buffer or a slice by name. See
[`native/README.md`](native/README.md).

The profile has the globals, the operators, the tables, the strings, the
functions, the locals and the local list, the closures, the `return`, the
numeric `for`, the multiple values, the varargs, the `select`, the nested
assignment, the generic `for`, the iteration over a table, the table
constructors with contents, the base library (`type`, `tostring`, `tonumber`,
`error`, `assert`, `floor`, `log`, `substr`, `_byte` and `_char`), `pcall`,
dot syntax (`t.a.b`, `t.f(2)`), the `!lib` prelude with the `math`/`string`/
`table` helpers, the string calls (`upper`, `lower`, `rep`, `reverse`, `byte`,
`char`), `math.random`, and float-aware `tostring`/`tonumber`, and the device
access (`peek`/`poke` on far addresses and `forth("name", ...)`, which calls
any Forth word and returns its stack effect). The source and bytecode buffers
live in the heap, and the Forth editor is loaded on demand rather than at
boot. What it still lacks is in [`LUAPARITY.md`](../LUAPARITY.md): the rest of
the string library and its patterns, `table.sort`, the metatables, and a
closure environment that sibling closures share.

`lila/VIOLATIONS.md` lists the things the DeepForth kernel cannot do, and why
the compiler works around them. It is kept as it was written.

## The retired host prototype

The gforth prototype — the whole language, with functions, closures, `local`,
metatables and a library — is archived in [`archive/lila-host/`](../archive/lila-host/).
It is not built and not tested any more. It is the design reference for the
parts the device does not have yet, and it is where the five gaps that the
device closed last were found.
