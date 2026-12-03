# TYPEPLAN — three-cell tagged values for LILA

Status: **implemented, 4 Nov 2026; the device profile is the reference since
30 Nov 2026.** This records the three-cell tagged-value ABI that LILA uses.
`TYPEPLAN.md` is kept as the design and migration record; the source and the
tests are authoritative.

The on-device profile, `lila/native/lila-native.fth`, implements the ABI for
tags 0–6 (nil, number, boolean, string, table, float, function) in a small
Lua subset.
It is verified by `node --test tests/native-lila.test.js`, which boots the
segmented image with the soft-float library, runs a compiled program against
a `lua5.4` fixture, and checks that the data stack returns to depth 0. On the
device it is a config-flash object: `s" lila" need` loads it from the slice
image, which `tests/native-lila-slice.test.js` reproduces in the simulator.

The gforth host prototype, which carried the whole language — functions,
closures, `local`, metatables, the library, iteration — is archived in
`archive/lila-host/`. It is the design reference for the parts the device does
not have yet, and it is where the ABI was first proved; it is not shipped and
not maintained. Its `value.fs` holds the normative tag constants and the
three-cell helpers, and its `test.fs` holds the at/! checks, the boolean
results, nil for missing keys, Lua truthiness, `nil` deleting a table key,
mixed-tag tables, dynamically retyped variables, arbitrary non-nil keys,
sequences and `#`, `next`/`pairs`/`ipairs`, generic `for ... in`,
`repeat ... until`, standalone `do ... end`, mixed table/index multiple
assignment, final-list multi-value expansion, the full `select`, the table
library, and tables with 100 keys.

Companions: `LILATUTORIAL.md` (the tutorial for the language),
`lila/native/README.md` (the reference for the profile),
`lila/LILANATIVE.md` (how the device compiler works), the archived host's
`value.fs` (the tag constants and the three-cell helpers), `compiler.fs`
(type stack and code generation), `hash.fs` (table layout),
`tablelib.fs` (iteration and table library), `meta.fs`
(metatables and metamethods), `gc.fs` (roots and scanning),
`FORTH.md` (Deep16 double-cell words), `FLOATIMPL.md`
(the float pair layout) and `D16MINI.md` (stack and memory budget).

## 1. Decision

Every LILA value is **three cells**: one tag cell and two payload cells.

```text
stack, top on the right:   value1  value2  tag
memory, value first:       [value1] [value2] [tag]
```

The tag is part of the value everywhere: on the expression stack, in a
variable, in a parameter slot, in a return slot and in a table slot. There is no
place where a LILA value is only two cells.

In the native profile the expression stack is the profile's own stack,
`l-vstk` (1,024 cells, `l-vsp` is the top), and not the Forth data stack: the
collector has to see the values that are alive, and the kernel has no word that
reads the depth of the Forth stack. The Forth data stack keeps the compiler's
own temporaries; the collector does not run while a line is compiled, so
nothing there has to be marked. The helpers are `v-push`, `v-pop`, `v-peek`
and `v-drop`, and the tag is the last cell of the three, so a value is pushed
as `(value1 value2 tag)` and read back the same way.

The consequences that matter:

* A tag is a whole cell. Nothing is bit-shifted, packed or stolen from the
  payload. Table pointers keep 16 bits, string lengths keep 16 bits and numbers
  keep 32 bits.
* Numbers are double-cell signed integers: `value1` is the low half and
  `value2` the high half, so the high half is on top of the pair, matching the
  Deep16 double-cell convention.
* Strings are the existing `c-addr u` descriptor: `value1` is the address and
  `value2` the length.
* Tables are a single pointer in `value1`; `value2` is always zero.
* Tags are runtime and per-value. This is what allows a table to hold a number
  in one slot and a string in the next, and a variable to change from a number
  to a string to a table.
* Static type information is still useful, but only as an optimization and
  checking layer. It never changes the value ABI: every value, whether its tag
  is known at compile time or not, is still three cells.

Three cells is the smallest uniform representation that can carry a tagged
32-bit number, a tagged string descriptor, a tagged pointer, and a tag that is
available on the stack without side storage. Two cells cannot hold a tagged
32-bit number or a tagged string. Four cells would work but waste a cell for
every value.

## 2. Tag ABI

Reserve small tag numbers. They are ordinary cells, not bit fields, so there is
room to grow without changing the layout.

| Tag | Name | `value1` | `value2` | Notes |
|---:|---|---|---|---|
| 0 | nil | 0 | 0 | missing field, no value |
| 1 | number | low half | high half | signed 32-bit, two's complement |
| 2 | boolean | 0 or `0xFFFF` | 0 | false / true |
| 3 | string | `c-addr` | `u` | immutable bytes, GC-managed; the native profile keeps the bytes in the heap of segment `0xB000`, collected by its own mark and sweep |
| 4 | table | header pointer | 0 | GC-managed; the native profile uses the payload address of a heap block instead |
| 5 | float | low word | high word | IEEE 754 single; high word on top, as `FLOATIMPL.md`; used by the native profile |
| 6 | function | code block pointer | native id or environment | the native profile: the first cell is the payload address of the code block, the second is 0 for a native function or the payload address of an `HT-ENV` block for a LILA closure |
| 7 | multi | payload pointer | 0 | GC object `[count][v1][v2][v3]...`, count in values |
| 8… | — | — | — | reserved |

Invariants:

* The tag is the last cell pushed on the stack and the last cell stored in
  memory. A variable's address points at `value1`; the tag is at `addr+2 cells`.
* An unused payload cell is zero. A table is `( ptr 0 table )`, nil is
  `( 0 0 nil )`, and a boolean is `( flag 0 boolean )`. This makes a zero-filled
  three-cell block read as nil.
* A tag cell never stores a payload value and a payload cell never stores a
  tag. Code that wants the payload must use the tag to decide what it means.
* No runtime value is ever "untagged". The compiler may know the tag statically
  and skip a check, but the tag is still emitted and stored.

Stack examples:

```text
42          ->  42 0 1
-1          ->  65535 65535 1
"abc"       ->  c-addr 3 3
t           ->  ptr 0 4
nil         ->  0 0 0
true        ->  65535 0 2
```

### Memory helpers

All storage uses one pair of helpers rather than raw `@`, `!`, `2@` or `2!`.
The names below are the intended ABI; they belong in the LILA runtime, not in
each compiler emitter.

```forth
\ addr points at [value1][value2][tag]
: lila-value@ ( addr -- value1 value2 tag )
  dup 2 cells + @ >r
  dup @ swap cell+ @ r> ;

: lila-value! ( value1 value2 tag addr -- )
  dup >r 2 cells + ! r@ cell+ ! r> ! ;

: lila-value-drop ( value1 value2 tag -- )
  drop drop drop ;

: lila-value-check ( value1 value2 tag want -- value1 value2 tag )
  over <> if s" lila: value tag mismatch" lila-raise-msg then drop ;
```

Tag test and dispatch words are ordinary comparisons or `case` statements. No
masking is needed.

## 3. Numeric payload

`value1` is the low 16 bits and `value2` the high 16 bits of a signed 32-bit
two's-complement integer. Putting the high half in `value2` means the pair is
`( low high )`, which is the order Deep16 doubles already use: `d+`, `d-`,
`d<`, `m*`, `sm/rem` and `d.` all take or produce the high half on top.

Literal emission must not use `s>d`. On Deep16 `s>d` sign-extends a single
16-bit cell, which is wrong for every value outside `-32768…32767`. The
compiler already ran on the host, so it could split a literal into two raw
cells
and emit them directly:

```text
 100000  ->  34464 1 1
-100000  ->  31072 65534 1
```

Each half is emitted as an unsigned decimal in `0…65535`, which the Deep16
scanner accepts. The high half is not written as a negative number; it is a raw
cell and the 32-bit interpretation supplies the sign.

Deep16 provides `d+`, `d-`, `dnegate`, `d=`, `d0=`, `d<`, `dmax`, `dmin`,
`m*`, `um*`, `sm/rem`, `fm/mod`, `d.` and `d.r`, but not `d*`, `d/`, `d<=`,
`d>=` or `d>`. LILA needs runtime helpers for the missing operations:

* addition/subtraction/negation: `d+`, `d-`, `dnegate`;
* equality/ordering: `d=`, `d<`, with `<=`, `>=` and `>` derived;
* multiplication: `m*`/`um*` only multiply two single cells, so a 32-bit
  multiply is a partial-product routine. The low 32 bits of the product are
  `lo1*lo2 + ((lo1*hi2 + hi1*lo2) << 16)` modulo 2^32; the low half is the
  same for signed and unsigned two's-complement operands;
* division: `sm/rem`, `fm/mod` and `um/mod` divide a 32-bit double by a
  **single-cell** divisor. A 32-bit divisor needs a shift/subtract routine (or
  another software divide); there is no `d/` in the Deep16 word set;
* printing: `d.` for numbers.

The host prototype had 64-bit gforth cells, while the target has 16-bit cells.
The normative value layer must therefore reconstruct a 32-bit value from the
two halves and mask/sign-extend after arithmetic instead of relying on the
host's own `d+` signedness. Otherwise host-only tests pass values that the
target cannot represent. The interim host layer may use one host cell for a
32-bit intermediate, but the stored ABI remains two 16-bit halves.

The native profile does the literal split on the device. `l-num` accumulates
digits into an unsigned two-cell pair with `um*` and `d+`, never calls `s>d`,
and rejects a literal that would leave `0 .. 2147483647` with code `-22`. Its
runtime multiply is the partial-product rule above, and runtime arithmetic
wraps to 32 bits.

The bitwise operators work on that 32-bit pair: `&`, `|` and `~` combine the
two halves apart, because the kernel's bit words work on a single cell, and
the shifts move the halves apart with the carry between them. The count of a
shift is masked with 31, so it is taken modulo 32, and the result wraps to 32
bits. A float or a string operand is `-26`, as it is in Lua.

Overflow policy is not settled yet. The recommendation is fixed-width
two's-complement wrap, matching the hardware, with division by zero raising a
LILA error rather than returning a sentinel.

## 4. Storage and call ABI

Every LILA variable becomes a three-cell buffer, declared and initialised to
nil. The old split between `variable` (numeric) and `2variable`
(`lila-str-<name>`, string) disappears, and so do the `lila-str-*` buffers and
the `str-vars` registry.

```text
lila-var-x       [value1][value2][tag]
lila-fn-f-p      [value1][value2][tag]
lila-fn-f-val    [value1][value2][tag]   plus a separate one-cell -ret flag
```

Function calls keep the direct Forth call, but the ABI is uniform:

* the caller pushes each argument as three cells, left to right;
* the function wrapper stores each argument into its three-cell parameter slot
  with `lila-value!`;
* an expression call pushes the three-cell return value with `lila-value@`;
* a call used as a statement discards three cells;
* the `-ret` flag stays a single cell; it is control state, not a LILA value.

The lexical-scope and closure pass replaced the direct call with a generic
indirect call. A function value is tag 6 pointing at a closure object, and a
call compiles as `args... closure-value argc lila-call`. Named functions,
`local function`, and anonymous function literals all produce closures, so the
call path is the same in every case. See §13 for the frame and closure layout.

The native profile has the same shape without the closure: a function value is
tag 6 pointing at the payload address of a code block in the heap, and the
frame of a call lives on the value stack. The frame's header is six cells —
the place to come back to, the base of the code, the flag of the code and of
the call, the base of the frame of the caller, the number of the locals and
the number of the varargs — and the locals and the varargs follow it, three
cells each. The parameters are the first locals of the frame, so a call with
fewer arguments fills the missing ones with nil and a call with more drops
the extra ones. A nested function sees the locals of the function that
holds it: `CLOSURE` copies up to four of them into an `HT-ENV` block when the
function value is made, and the frame keeps a hidden local for that block.
`LGETU` and `LSETU` read and write the block. The copy is per closure; only
the immediate parent is searched.

The native profile has no multi-value tag: a group of values is a run of
cells on the value stack with a count in `l-nres`, not an object. The frame's
sixth cell holds the number of the varargs, and the call's keep mode says
what the caller keeps of the results: none, the first one, or all of them. A
negative argument count in a call, and a negative result count in a `return`,
say that the last value is a group. The multiple assignment takes the
descriptors of the targets and the values off the stack and fills the
targets.

Multiple returns and varargs (implemented) extend this ABI: a function wrapper
receives `(args... env argc)` on the stack, pops `argc`, builds a frame, packs
extra arguments beyond declared parameters into the frame's varargs multi value,
stores declared parameters into slots, and returns the frame's result value.
`return` stores a value or a multi value (tag 7) in the frame; callers adjust
multi results to the first value in single-value contexts or consume them in
multi-assignment/return-forwarding contexts.

The uniform ABI removes the reason for the current "a string-returning function
must be defined before its call" rule. Arity still has to be known when the call
is compiled (or checked when a forward-declared function is later defined), but
the return tag no longer has to be known to emit the call. This also means a
function can return a table, nil or a boolean without a new calling convention.

Internal compiler state is not a LILA value and does not become three cells:

* `loop-break-vars` stay one-cell flags;
* table `occupied` flags stay one cell;
* `for` bounds and steps are stored as ordinary three-cell tagged numbers in
  the compiler's `for-end-vars` / `for-step-vars` arrays;
* the `for` loop variable itself is an ordinary three-cell LILA variable.

The main cost is stack pressure. Every intermediate on the data stack is now
three cells, and every local or parameter is three words. `D16MINI.md` puts the
stack window at `0x5800–0x5FFF` with the data stack growing down from `0x5FF0`;
deep expressions and multi-argument calls need measuring after the change.

## 5. Tables

Tables become heterogeneous. The per-table value kind disappears; the tag on
each stored value decides how that slot is read.

The earlier string-only table used four-cell slots. The implemented layout
carries a complete three-cell key as well as a complete three-cell value:

```text
header: [nbuckets][buckets*][count][metatable*]
slot:   [key1][key2][keytag][value1][value2][valuetag][occupied]
```

A slot is seven cells. Both the key and the value use the normal value layout,
so `slot-key@` and `slot-value@` can return addresses for `lila-value@`. Keys
may be strings, numbers, booleans, tables, or functions; `nil` is rejected.
Strings hash by bytes, numbers by their 32-bit payload, and the other types by
their payload cell, which gives identity semantics for tables and functions.

The low-level table operations are:

```text
table-get    ( table k1 k2 kt -- value1 value2 tag found )
table-set    ( table k1 k2 kt value1 value2 tag -- )
table-next   ( table k1 k2 kt -- nk1 nk2 nkt nv1 nv2 nvt found )
table-border ( table -- n )
```

A missing key returns `( 0 0 nil false )` at the low level. The language-level
read then yields nil; `length(nil)` is `0`. This replaces both the current
"missing key is numeric zero" rule and the `lila: table holds strings`/
`lila: table holds numbers` aborts. A wrong operation is now a tag error at the
point of use: adding a string, calling `length` on a number, and so on.

`table-border` walks indices from 1 while the corresponding value exists,
which implements the unary `#` operator and the default bounds for
`table.concat`/`table.unpack`. Assigning `nil` removes the key, and
`table-next` scans the bucket array and skips unoccupied slots.

Table aliases no longer carry a value kind, because there is no kind to carry.
`copy = names` copies one table pointer; every read through either name uses the
tag stored in the slot. The compiler's `table-reg-names`, `table-reg-types`,
`rhs-alias-type` and the static `table-type-find/set/forget` machinery can go
away once table reads are treated as dynamically tagged.

The fourth header cell holds the metatable payload pointer, or zero when the
table has no metatable. `archive/lila-host/meta.fs` stores it, and the table scanner marks
it alongside the bucket array. The low-level `table-get`/`table-set` remain the
raw primitives; `lila-table-get`/`lila-table-set` are redefined in `meta.fs` to
honour `__index` and `__newindex`.

Table storage is GC-managed exactly as now, but the scanner must mark both
payload cells of every live slot, not just one `slot-value` cell. See §7.

### The native profile's tables

`lila/native/lila-native.fth` keeps the seven-cell slot and drops the fixed
pool: the value carries the payload address of the table's own block, and the
blocks come from the heap of segment `0xB000` (`LUAHEAP.md`).

```text
block:  [next][size][mark][type][capacity][slots][count][flags]
slot:   [key1][key2][keytag][value1][value2][valuetag][occupied]
```

There is no hash and no bucket array: the slots of a table are scanned in
order, and the table doubles them when three quarters of them are taken, so
the scan stays short. The keys are the same full three-cell values as the
archived host prototype's, and the matching rule is the same — the tags have to
be equal, and the
payloads are compared by value for numbers and strings, by their flag for
booleans, and by their payload for tables and floats, which gives tables
identity semantics. A nil key is rejected.

The heap is reset when a new session starts. Inside a session the collector
reclaims the blocks that nothing points at: it runs at a statement boundary,
where the value stack is empty, when the heap is three quarters full, and it is
on by default (`lila-gc off` turns it off before a session). A table that is
dropped keeps its block until the next collection, so a session that creates
hundreds of tables may still exhaust the heap between two collections and is
told so with `-34` (`LUAHEAP.md` §4.4).

### The native profile's strings

The strings live in the same heap, in a block whose payload is the length
followed by the bytes. The value keeps the archived host prototype's shape —
the address of the
bytes and their length — and the bytecode carries the address of the payload
in one cell, so the runtime reads the length from the first cell of the block.

```text
block:  [next][size][mark][type][length][bytes...]
```

The two fixed arenas of the profile (500 bytes for the literals of a session
and 200 for the concatenations) are gone, and so are the limits `-7` and
`-11` they imposed: a string takes as much room as it needs, and a session
that exhausts the heap is told so with `-34`. A concatenation allocates a new
block and copies the two operands into it. An operand that is not a string is
refused with `-36`, where the archived host prototype raised "cannot
concatenate these values".

## 6. Compiler impact

The compiler still translates LILA to postfix Forth, and still uses a static
type stack. The stack becomes a **tag-inference stack**: each expression entry
is a known tag or "unknown". Known tags enable fast paths and early errors;
unknown tags emit the generic tag-checking helper. The runtime representation
does not change either way.

### Expression emission

`emit-operand` and related emitters change as follows:

| Source | New emission |
|---|---|
| numeric literal | `low high tag-number` |
| string literal | `c-addr u tag-string` |
| `nil` | `0 0 tag-nil` |
| `true` / `false` | `0xFFFF 0 tag-boolean` / `0 0 tag-boolean` |
| variable | `addr lila-value@` |
| parameter | `addr lila-value@` |
| string parameter/variable | same as any other variable; no `2@` |
| function call | arguments then call word, leaving three cells |
| `length(s)` | value then `lila-length`, which checks the string tag |

The existing special cases for `str-param?`, `string-var?`, `2@`, `@`,
`lila-str-<name>` and `2variable` are removed; parameters and variables use the
same three-cell path. The optional `$` suffix remains a call-site string
constraint.

### Assignment and declaration

`assign-code` becomes one path: compile the right-hand side, then store three
cells with `lila-value!`. There is no string/number split and no
"a numeric parameter cannot hold a string" check; a parameter or variable may
hold any tag.

`lila-store-lhs` declares a three-cell buffer, initialises it to nil and
registers a three-cell GC root. A previously unseen variable is still created
on first assignment, but its storage is three cells rather than one.

`compile-rhs` no longer needs `rhs-table-new` / `rhs-alias-type` bookkeeping for
table kinds. A table literal `{}` produces a table-tagged value; an alias
produces whatever tag the source variable has.

### Operators and conditions

`plus-op`, `concat-op`, `cmp-op` and `num-op` become tag-aware:

* when both static tags are known and compatible, emit the matching helper
  (`lila-add`, `lila-concat`, `lila-sub`, `lila-mul`, `lila-div`, or a
  comparison helper) and push the resulting constant tag;
* when a tag is unknown, emit the same generic helper, which checks the runtime
  tags and dispatches;
* when both tags are known and incompatible, keep the compile-time error.

`+` is numeric addition for two numbers and `..` is string concatenation for
two strings. Mixing operand kinds is an error, now optionally at runtime when
either side is dynamic. Table operands may still use the supported arithmetic
metamethods.

`lila-compile-if` and `lila-compile-while` stop requiring a numeric condition.
They compile the expression, then call `lila-truthy`, which consumes a
three-cell value and leaves one Forth flag. `lila-compile-for` still requires
numeric bounds and step, but checks the runtime tag when the static tag is
unknown. The loop body and `break` machinery keep their single-cell flags.

### Functions

`declare-param`, `emit-fn-prologue` and `emit-fn-epilogue` use three-cell
parameter and return slots. `compile-return` stores three cells and sets the
one-cell return flag. A function without a return yields nil.

`call-result-type` returns a known tag or unknown. Function signatures can keep
arity and optional tag constraints, but an unannotated parameter must accept
any tag. The `$` suffix can remain as an optional string constraint and a
compatibility spelling; it is no longer needed to make the ABI work. The
early-call machinery can become uniform: all calls now leave three cells, so the
old split between numeric and string forward calls disappears.

The native profile has the same three-cell parameters and returns. Its frame
is on the value stack, its locals and its varargs are three cells each, and
the five opcodes `CALL`, `RET`, `LGET`, `LSET` and `FUNC` are the calling
convention. The keep flag of `CALL` says what to do with the results: 0 drops
them, which is what a call in a statement wants, 1 keeps the first one, which
is what a call in an expression wants, and 2 keeps all of them, which is what
a call in a value list wants. A `RET` with no result gives no values at all:
the function without a `return` ends with an empty group, which is nil where
one value is wanted.

The multiple values and the varargs are in the profile too. A group of values
is a run of cells on the value stack with a count in `l-nres` — there is no
multi-value tag and no multi-value object. Six more opcodes carry the
semantics: `ONE` (48) cuts a group down to its first value, `PRINTA` (49)
prints a group whole, `ASSIGN` (50) performs the multiple assignment,
`VARARGS` (51) and `VARARG1` (52) push the varargs of the frame as a group
and as their first value, and `SELECT` (53) implements `select`.

A table constructor with contents is there too: the table lives in a hidden
local of the frame, every field is a `TSET`, and `TPACK` (55) appends the
group of a last field that gives several values.

The generic `for` is there as well, with the natives `next`, `pairs`,
`ipairs` and `nexti`. A native is a function value with the code block 0 and
an id instead; the call handler dispatches on the id, and the keep flag trims
the results, so a native costs no frame. `FORSTEP` (54) is the step of the
loop: it reads the results of the iterator as a group and writes the first
one into the control local and the rest into the loop variables.

The numeric `for` is in the profile too. It keeps three locals of the frame:
the control variable that the program sees, and the limit and the step, which
are hidden right after it. The sixth opcode `FORCHK` reads the three of them
and jumps to the end of the loop when the control variable has passed the
limit, so the loop needs no value on the stack and no extra frame. The top
level has a frame of its own, because a local lives in the frame of the
function that holds it and the console is not a function.

### Print and table access

`compile-print-code` always emits `lila-print`, which dispatches on the tag:
`d.` for numbers, `type` for strings, `true`/`false` (or a compatible spelling)
for booleans, `nil` for nil, and a table representation for tables. It no
longer chooses between `type` and `.` at compile time.

`table-assign-code` and `close-index` always emit the generic `table-set` and
`table-get`. A table read has an unknown tag unless the compiler later adds
flow-sensitive inference, which is not part of this decision. The old split
between `lila-table-get-num`, `lila-table-get-str`, `lila-table-set-num` and
`lila-table-set-str` goes away; string extraction becomes "check the tag, then
take `value1` and `value2`".

### Example

```lisp
x = 100000
y = x * 2
print(y)
```

becomes approximately:

```forth
34464 1 1  lila-var-x lila-value!
lila-var-x lila-value@  2 0 1  lila-mul  lila-var-y lila-value!
lila-var-y lila-value@  lila-print
```

With both tags known statically, the middle line can use the 32-bit add and
multiply helpers and a constant tag instead of `lila-mul`; the stored
representation is identical.

## 7. GC and roots

`lila-gc-register-root` already accepts one to three cells, but `gc-mark-roots`
currently marks the second cell only when the root size is two. It must mark
every cell in a root, or at least both payload cells of a three-cell value.
Scanning the tag cell is harmless because a tag is a small integer and cannot
alias a heap address.

`table-gc-scan` must mark both key payload cells, the metatable pointer, and
both value payload cells. The table header itself is four cells; the bucket
array stays a separate GC object. String data and table bucket arrays are
unchanged.

The scanner dispatch now also covers the frame and closure object types added by
lexical scope. Type 3 frames conservatively mark every cell in the frame,
including the lexical parent, caller link, return slot, and all local slots;
type 4 closures mark the code segment, code offset, and captured frame.

The collector is conservative, so marking both numeric halves can retain an
object if a number happens to look like a heap address. The current collector
already accepts this for single-cell numeric roots; three cells slightly widen
the window. Exact tag-directed scanning can later skip number payloads, but it
is an optimization, not a correctness requirement.

The native profile's collector is precise rather than conservative, and its
roots grew with the functions: the globals of the session, the string literals
of the line that is running, the code blocks that the line defines and the
chain of the frames of the calls. A frame holds the code block of the function
that runs and its locals, so the walker goes from the innermost frame out and
marks the block and every local of every frame. A function value (tag 6) points
at its code block, and that block is marked too.

## 8. Migration stages

Do not land this as one change. Each stage should keep the LILA test program
runnable.

1. **Freeze the ABI.** Add the tag constants, `lila-value@`, `lila-value!`,
   `lila-value-drop`, `lila-value-check` and the 32-bit numeric helpers. Test
   them directly from Forth, including values above `32767`, negative values and
   the `0x8000` sign boundary.
2. **Variables and literals.** Convert declarations, loads, stores and
   assignment to three cells. Update the smoke tests from `lila-var-x @` to
   `lila-var-x lila-value@`.
3. **Expressions, print and conditions.** Add the tag-aware operators,
   `lila-print`, `lila-truthy` and `lila-length`, and update `if`/`while`/`for`.
4. **Functions.** Convert parameters, return slots, prologues, epilogues and
   call statements. Remove the string-only forward-call restriction.
5. **Tables.** Convert the header, slot size, get/set, rehash and GC scan.
   Remove the table value-kind field and the kind checks.
6. **Remove the old static machinery.** Delete `str-vars`, `lila-str-*`,
   `table-reg-*`, `rhs-alias-type` and the split table helpers. Keep static tag
   inference only as an optimization.
7. **Port and measure.** Implement the missing 32-bit helpers on Deep16,
   measure code size and stack use, and update `lila/README.md` and the LILA
   sections of `FORTH.md`/`D16MINI.md` as needed. An initial on-device profile
   now exists in `lila/native/`; porting the full compiler remains future work.

## 9. Tests

The archived `archive/lila-host/test.fs` reads variable and table internals
directly, so most
of it needs an ABI update rather than a semantic change. Add coverage for:

* **Value layout:** `lila-value@`/`lila-value!` round-trips for every tag;
  zero-filled storage reads as nil; `value2` is zero for tables, booleans and
  nil.
* **Numbers:** `32767`, `32768`, `-32768`, `-32769`, `0x7FFFFFFF`,
  `-0x80000000`, addition/subtraction/negation, product truncation, signed
  division, division by zero, and comparisons across the sign boundary.
  Run the boundary cases on both the archived host layer and the target.
* **Tags and errors:** string `+` number, string `..` number, `nil + 1`, table
  arithmetic, `length(number)`, a non-string table key, and wrong-tag returns.
* **Heterogeneous tables:** numbers, strings, tables, booleans and nil in one
  table; overwriting one slot with a different tag; missing keys yielding nil;
  table aliases seeing the same tags; GC preserves both payload cells.
* **Dynamic variables:** one variable assigned a number, then a string, then a
  table, then nil; reading and printing after each assignment.
* **Functions:** numeric, string, table, boolean and nil arguments and returns;
  mixed-tag calls; forward calls; call results used as statements; return from
  inside loops and nested blocks.
* **Control flow:** conditions on booleans, numbers and nil; `for` bounds and
  steps outside the 16-bit range; `break` still a one-cell flag.
* **GC:** allocate strings and tables, store them in variables, parameters and
  table slots, force a collection and verify every surviving value.
* **Print:** every tag, including nil and a table, and the chosen boolean
  spelling.

## 10. Rejected alternatives

### 2-bit tags packed into payload bits

Stealing two bits from every cell would cut the usable address space to a
quarter or require masking at every pointer access, truncate the 32-bit numeric
range, and leave no room for full 32-bit floats. It would also need side data or masking
for heterogeneous table slots. The saving is one cell per value; the cost is
that every operation, comparison and GC scan has to unpack a tag. Rejected:
the tag is a whole cell precisely so payloads stay full-width and dispatch stays
simple.

### Storage-only tags

Store the tag in variables and table slots but leave expression temporaries as
two cells. This fails as soon as a value is produced and consumed inside an
expression, passed as an argument or returned from a call: the compiler would
need a parallel tag stack or hidden temporary slots, and every branch would have
to keep that side stack in sync. A value read from a table would lose its tag
exactly where dynamic typing matters most. Rejected: tags must travel with the
value on the stack.

### Two cells: one tag plus one payload

A `(tag, payload)` pair gives only 16 payload bits. Numbers would be 16-bit
again, strings would not fit, and floats would not fit. Rejected because
double-cell numerics are a requirement, not an optional extra.

### Boxed heap values

Allocating a heap object for every number would make arithmetic and stack traffic
far too expensive on Deep16 and would turn every value operation into a GC
concern. Rejected.

### NaN boxing or pointer tagging

These depend on spare bits in a 32-bit or 64-bit cell. Deep16 has 16-bit cells
and uses most of the address space, so there is no safe spare-bit budget.
Rejected.

### Static-only types

The current model, where a table is numeric or string-valued for its whole life
and parameters are declared `$` or numeric. It cannot represent mixed tables or
dynamically retyped variables without a separate boxed representation. Rejected
as the target model; static information is kept only as an optimization layer.

### A parallel tag stack

This is the storage-only failure mode with more bookkeeping: every push, pop,
call, return, branch and GC scan must update two stacks, and a value that moves
through a table or a variable still loses its tag. Rejected.

## 11. Resolved semantics and remaining questions

The representation decisions below are implemented in the archived host
prototype.
Items marked resolved are part of the current language behaviour.

1. **Missing table fields and no-return functions.** Resolved: a missing key is
   nil, distinguishing "absent" from a stored zero, and a function with no
   `return` yields nil.
2. **Truthiness.** Resolved: nil and boolean false are false; every number,
   including zero, is true; strings and tables are true, including the empty
   string.
3. **Mixed-type operators.** Resolved: for ordinary values, `+` accepts two
   numbers only and `..` accepts two strings only; every other pairing is an
   error. Table arithmetic may still use the supported arithmetic metamethods.
   `=` returns false for different tags, while `<`/`>` reject different tags
   rather than invent an ordering.
4. **Numeric overflow and division.** Recommendation: wrap to 32 bits, and
   raise a LILA error on division by zero. Decide explicitly whether
   `INT_MIN / -1` wraps or errors. The native profile follows the wrap rule at
   runtime and rejects out-of-range literals at parse time; it does not
   implement division.
5. **Static versus dynamic signatures.** Recommendation: parameters are
   untyped by default; `$` remains an optional string constraint and a
   compatibility spelling; return tags are inferred when possible and unknown
   otherwise; arity is still checked. The uniform ABI means the old
   string-returning forward-call restriction can be removed.
6. **Boolean behaviour.** Resolved: comparisons produce boolean-tagged values,
   booleans print as `true`/`false`, and arithmetic on booleans is a tag error.
7. **Equality and identity.** Recommendation: strings compare by content,
   numbers and booleans by value, tables by pointer identity, nil only equal to
   nil. Decide whether cross-tag `=` is false or an error.
8. **Table keys.** Keep string keys for now. Numeric keys, nil keys and table
   keys are a later extension; they do not need a new tag layout.
9. **Records and structs.** Defer a separate record tag. Tables already provide
   named fields, and `t["field"]` can later gain `t.field` sugar without changing
   the three-cell ABI. If records need fixed layout, a distinct tag can be added
   in the reserved range.

## 12. Non-goals

This note does not add packed tags, a boxed object model, a full structural type
system, record syntax, numeric table keys or a new garbage collector. It also
does not change the rule that a table's bucket array is growable and never
freed. That is a separate problem. Function parameters are now re-entrant; see
§13.

The implementation and the updated host test suite live in `archive/lila-host/`;
future stages are the device port and performance measurement.

## 13. Lexical frames and closures (implemented)

Lexical scope and first-class functions extend the value ABI with two GC object
types. They do not change the three-cell value layout.

A frame is the activation record for one call. It is a GC object of type 3:

```text
[parent][caller][retflag][ret1][ret2][rettag]
[varargs1][varargs2][varargstag][slotcount][slot0] ... [slotN-1]
```

`parent` is the lexical enclosing frame captured by a closure; `caller` links to
the frame active at call time so an active outer frame stays reachable. The
frame records the extra arguments of a vararg call, the number of local slots
`N` it was allocated with, and then `N` three-cell slots. Slots start at cell
10 (`lila-frame-slot0`); `lila-frame-slot-count` reads the count at cell 9, so
the GC scanner and `lila-frame-bytes-of` walk the actual allocation rather than
a fixed maximum. `lila-frame-new ( parent slots -- frame )` sizes the object on
demand, and the compiler caps a call at 256 slots
(`lila-max-locals`). `lila-active-frame` is a registered GC root.

A closure is a GC object of type 4:

```text
[code-segment][code-offset][captured-frame]
```

A tag-6 value points at the closure. `lila-call` reads `seg`, `off` and the
captured frame from it, pushes the frame as the callee's lexical parent, and
executes the code. The generated wrapper creates the frame, stores the incoming
arguments into slots in reverse order, runs the body word, and copies the
return slot into the caller's three-cell result.

At compile time, context 0 is the top-level chunk and each nested function gets
a child context. A name resolves to a `(level, slot)` pair by walking context
parents; `level` counts `lila-frame-parent` hops. Top-level plain `function`
definitions create their closures before the main code so calls may precede the
definition. `local function`, nested functions, and anonymous literals create
their closures when execution reaches the declaration. `local x = expr`
evaluates `expr` before `x` is declared, and `local x` initialises to nil.

Anonymous `function(...) ... end` literals are accepted as the whole right-hand
side of an assignment, inline or multi-line. They are not accepted directly as
call arguments or return expressions.

**The device profile has the functions, the locals and the closures.** Its
frame is not a GC object of type 3 but a region of the value stack, and its
function value points at a code block in the heap rather than at a closure
object of type 4. A closure carries an `HT-ENV` block in the second cell of
the value instead of a captured frame, and the block holds copies of the
enclosing locals. The copy is made when the closure is made: sibling closures
do not share a cell, and the name of a `local function` is still not visible
in its own body.

## 14. Native builtins and runtime errors (implemented)

The minimal standard library is a set of native functions installed as
tag-6 closures in ordinary globals (`lila-var-string.sub`,
`lila-var-math.max`, and so on). A builtin uses the same call ABI as a
compiled function:

```text
( args... env argc -- value1 value2 tag )
```

It packs its arguments with `lila-multi-pack` and returns its result as a
three-cell value, so calls, first-class use (`f = string.sub`), and `pcall`
need no special cases. Native closures are created with an empty captured
frame:

```forth
0 xt far-xt 0 lila-closure-new
```

Runtime errors are values, not host aborts. `lila-raise` stores a three-cell
error value in the registered `lila-error-value` root and throws the private
code `lila-raise-code` (`-4096`). `pcall` catches that code, restores the data
stack to its saved depth, and returns `false` plus the error value, or `true`
plus the callee's results. An uncaught `lila-raise-code` is printed at the top
level and aborts the chunk; compile-time diagnostics still use `lila-error`,
which aborts immediately and is not catchable.
