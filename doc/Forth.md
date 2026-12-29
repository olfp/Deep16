# DeepForth — mini manual

DeepForth is the Forth in `asm/forth_nano.asm`, the canonical kernel used by
the IDE and the device build. `asm/forth.asm` is a compatibility symlink to
that same file. On the D16D board it is no longer linked into the boot image:
the minimal boot kernel (`asm/boot.asm`) starts the native shell, and typing
`forth` loads `IF:FORTH.EXE` through the normal EXE loader into the active
application slots `CS=0x5000`, `DS=0x6000` (`SS=0x2000`, `ES=0xF000`). `bye`
and `shell` return to the suspended shell; Forth-side app/game launching
(`run`, `call-far` special calls) is disabled because Forth occupies the
active slot. The resident system segment stays at `DS=0x1000` for shared
keyboard/BIOS/shell cells; Forth reaches those through `sys@` and `sys!`.
The boot process, loading variants and shell commands are documented in
[`Bootshell.md`](Bootshell.md). It boots to a `>` prompt: type a line, press
enter, and each word on it runs. `: name ... ;` starts and ends a compiled
definition; inside one, words are compiled instead of run. A mistake prints
`undefined word: X` or
`stack underflow` and the prompt comes back.

```text
: square dup * ;      \ compile a word
5 square .            \ 25  ok
-7 2/ .               \ -4  ok   (the sign is part of the literal)
```

## Conventions

- Stack effects are written `( before -- after )`, top of stack on the right.
- `n` / `u` — a 16-bit cell, signed / unsigned; `flag` — `-1` (true) or `0`
  (false); `addr` — a cell address; `c` — a character; `--` means nothing.
- **One cell is one address unit** (a 16-bit word): `cells` is the identity and
  `cell+` adds 1. Memory is word-addressed, not byte-addressed.
- Numbers are read in `base` — decimal until `hex` says otherwise. `0x10` and
  `$10` are hex whatever `base` is. A leading `-` makes the literal negative
  (`-7`), but only where a digit follows it: `-rot` is still the word `-rot`,
  and `-$10` and `-0x10` are words too, because the sign is not allowed to
  combine with a hex prefix. Above base ten a letter digit counts as well, so
  `hex -FF` is -255.
- Words marked **imm** run while compiling (`if`, `do`, `;`, …).
- `/`, `mod` and `/mod` are signed and truncate toward zero; the remainder
  takes the sign of the dividend. `2/` is an arithmetic shift and floors.
  Dividing by zero yields `0xFFFF`, and `mod` by zero yields the dividend.

## Numbers and the base

Both the scanner and the printer read `base`, which is a variable.

| word | stack effect | meaning |
|------|--------------|---------|
| `base` | `( -- addr )` | the cell holding the current base: 10 at boot |
| `hex` | `( -- )` | read and print in base 16 (`16 base !`) |
| `decimal` | `( -- )` | read and print in base 10 (`10 base !`) |
| `>number` | `( ud1 c-addr1 u1 -- ud2 c-addr2 u2 )` | convert the leading digits into `ud1`, in the current base |

In base sixteen `ff`, `FF` and `Ff` are all 255, and `0x10` and `$10` stay hex
in every base. A token is a number only if every character is a digit of the
current base; anything else is looked up as a word, so `hex dup` is still `dup`
(and reports the empty stack) while `hex zz` is `undefined word: zz`. A `-`
before the digits makes it negative: `-7` is a literal, while `-`, `-rot` and
`-$10` are words, because the sign has to be followed by a digit of the current
base (`hex -FF` is a number, `decimal -FF` is not). The one token that cannot
have both readings is a name that is all digits in the current base: `hex : beef
7 ; beef` reads 0xBEEF, so define names like that in decimal, where they keep
their meaning.

Printing follows the base as well: `hex 0 1 - u.` prints `FFFF`, `hex 0x8000 .`
prints `-8000`, and `65535 2 base ! u. decimal` prints sixteen ones. Printing
works in any base from two upwards; a digit above fifteen comes out as `G`
onwards, but the scanner stops at `F`, so such a digit cannot be typed back in.
A base below two is undefined — the standard allows two to thirty-six — and is
only a cell here, so it can be stored; the printer then stops after sixteen
digits instead of dividing by zero or by one for ever.

`>number` is the scanner's own step, exposed: it folds the leading digits of a
string into the double it is given (multiply by the base, add the digit) and
answers the rest of the string, so it stops at the first character that is not a
digit of the current base. `0 0 s" 123" >number` leaves `123`, and
`hex 0 0 s" ff" >number` leaves `255`. It takes the same digit vocabulary the
scanner does — `0`-`9` and `A`-`F`/`a`-`f` — so a base above sixteen cannot be
typed in even though the printer can write it.

## Pictured numbers

`<# #s #> type` is the other way to write a number: instead of printing it,
these words build it in a hold area of their own.

| word | stack effect | meaning |
|------|--------------|---------|
| `<#` | `( -- )` | begin a pictured number |
| `#` | `( ud1 -- ud2 )` | divide the double by the base and hold one digit |
| `#s` | `( ud1 -- ud0 )` | hold every digit, at least one |
| `#>` | `( ud -- c-addr u )` | end the picture: the string, ready for `type` |
| `hold` | `( c -- )` | put one character into the picture |
| `sign` | `( n -- )` | hold a minus when `n` is negative |

The number is a **double**: two cells, the high half on top. A positive number
leaves a zero in that high cell and a negative one a minus there, which is what
the standard's own idiom relies on. `#` divides the double by the base that is
in force, so the same words print in whatever base is set:

```text
: .n  dup abs 0 <# #s rot sign #> type ;  \ -5  ok
5 negate .n
hex 255 .n                                \ FF  ok
```

`hold` prepends, so `0 0 <# 66 hold 65 hold #> type` writes `AB`. The hold area
is a fixed buffer whose cursor walks down from its end, so nothing has to be
reversed; more than forty characters in one picture are dropped rather than
written past the buffer. `#` divides with the kernel's **exact unsigned** 32÷16
(`udiv`), so the whole unsigned 32-bit range converts, in any base:
`0xFFFF 0xFFFF <# #s #> type` is `4294967295`, and the quotient it keeps is a
full double, not one cell.

## Double-cell numbers

A double is two cells with the **high half on top** — the order `#`/`#>` build
and consume, the order `s>d` produces, and for a negative number the sign lives
in that high cell.

| word | stack effect | meaning |
|------|--------------|---------|
| `s>d` | `( n -- d )` | widen a single to a double |
| `d>s` | `( d -- n )` | drop the high cell, keeping the low one |
| `d+` | `( d1 d2 -- d3 )` | double add |
| `d-` | `( d1 d2 -- d3 )` | double subtract |
| `dnegate` | `( d -- -d )` | double negate |
| `dabs` | `( d -- ud )` | absolute value |
| `m+` | `( d1 n -- d2 )` | add a single to a double |
| `d=` | `( d1 d2 -- flag )` | equal |
| `d0=` | `( d -- flag )` | zero |
| `d<` | `( d1 d2 -- flag )` | signed less than |
| `dmax` | `( d1 d2 -- d )` | the larger of two |
| `dmin` | `( d1 d2 -- d )` | the smaller of two |
| `um*` | `( u1 u2 -- ud )` | the unsigned 32-bit product |
| `m*` | `( n1 n2 -- d )` | the signed 32-bit product |
| `um/mod` | `( ud u1 -- u2 u3 )` | unsigned division: `u2` remainder, `u3` quotient |
| `sm/rem` | `( d1 n1 -- n2 n3 )` | symmetric division: `n2` remainder, `n3` quotient |
| `fm/mod` | `( d1 n1 -- n2 n3 )` | floored division, the same two cells |
| `d.` | `( d -- )` | print a signed double, then a space |
| `d.r` | `( d n -- )` | print it right-aligned in a field `n` wide |

The divisions answer the **quotient on top** and the remainder below it, which is
what the standard's `u3` and `n3` are. `sm/rem` truncates the quotient toward
zero and gives the remainder the dividend's sign, so `-7 2 sm/rem` is the
quotient `-3` and the remainder `-1`; `fm/mod` floors, so the remainder takes the
divisor's sign and the same pair is `-4` and `1`. Both are exact.

One limit comes from the divider the machine has, which is the **signed** 32÷16
one:

- `m*` is not `um*`: the high half of a product does depend on the signs
  (`3 × -4` is `-12` while `3 × 0xFFFC` is `0x0002FFF4`), so `m*` corrects the
  unsigned result of `MUL32`.

`um/mod` does **not** share that limit. The kernel's `udiv` divides unsigned
32÷16 exactly: for a divisor below `0x8000` it is two signed `DIV32` steps (a
zero high half keeps the first dividend positive, and its remainder stays below
the divisor, so the second dividend is positive too), and for a divisor of
`0x8000` or more, which the signed divider would read as negative, it divides a
bit at a time. So `0 0x0001 0x8000 um/mod` is `2 0` where it used to be `-2 0`,
and any divisor up to `0xFFFF` is exact. The quotient is still one cell, as the
standard's `u3` is; a quotient that needs more is undefined.

`d>s`, `dabs`, `dmax` and `dmin` are the short ones, and all four are decided by
the high cell, which is where a double's sign lives. `dmax` and `dmin` share the
comparison `d<` uses, so they take the overflow flag into account and answer
correctly across the sign boundary (`0 0x8000` is the most negative double, and
`dmax` against `1 0` picks the `1`).

`d.` and `d.r` print through the **same hold area** as `<#`/`#`/`#>` and the same
digit step, so a double prints in the current base and follows the hold rules. The
minus is held **last**, because the buffer fills backwards — exactly why `sign` is
called after `#s`; without that a negative double would print as `5-`. `d.r` is
right-aligned in a field of `n`: it pads with spaces when the digits are narrower
and prints everything when they are not, so `123 s>d 8 d.r` is `     123` and
`1234 s>d 2 d.r` is `1234`.

## Floating point

FPU images (`D16D`, or a `D16SEG` build with `FPU=1`) append
`asm/forth_float.asm`. A float is IEEE-754 single precision in **two cells,
high half on top**, the same order as a double. Float literals use the usual
`[-]digits[.digits][e[+/-]digits]` form:

```text
1.5 2.25 f+ f.             \ 3.7500
1e3 f.                     \ 1000.0000
1.5e-2 f.                  \ 0.0149 (four fixed fractional digits)
3 s>f f>s .                \ 3
: half 0.5 ; half f.       \ 0.5000
1.0 fexp f.                \ 2.7182
2.0 flog f.                \ 0.6931
```

| word | stack effect | meaning |
|------|--------------|---------|
| `f+` | `( f1 f2 -- f3 )` | add |
| `f-` | `( f1 f2 -- f3 )` | subtract (flips the second sign and adds) |
| `f*` | `( f1 f2 -- f3 )` | multiply |
| `f/` | `( f1 f2 -- f3 )` | divide |
| `fsqrt` | `( f -- f' )` | square root |
| `fexp` | `( f -- f' )` | e raised to f |
| `flog` | `( f -- f' )` | natural logarithm |
| `fnegate` | `( f -- -f )` | flip the sign bit |
| `fabs` | `( f -- \|f\| )` | clear the sign bit |
| `f<` | `( f1 f2 -- flag )` | signed less-than; false if unordered |
| `f=` | `( f1 f2 -- flag )` | equal; false if unordered |
| `f0<` | `( f -- flag )` | less than +0.0 |
| `s>f` | `( n -- f )` | signed integer to float |
| `f>s` | `( f -- n )` | truncate toward zero |
| `f@` | `( addr -- f )` | read two cells |
| `f!` | `( f addr -- )` | write two cells |
| `fdup` | `( f -- f f )` | duplicate a float |
| `fdrop` | `( f -- )` | discard a float |
| `fswap` | `( f1 f2 -- f2 f1 )` | exchange two floats |
| `fover` | `( f1 f2 -- f1 f2 f1 )` | copy the second float |
| `f.` | `( f -- )` | print a fixed-point decimal |

The surface covers every public soft-float routine: the arithmetic and
comparison traps, conversions, memory access, the four shufflers, literals
and `f.`. `u2f` is the one library routine without a word of its own; the
literal builder calls it internally and the public conversion is signed
`s>f`. Comparisons are deliberately the reduced set `f<`, `f=`, `f0<`;
`f>`, `f<=`, `f>=` and `f<>` compose from them. `f-` flips the second sign
and uses `FADD`, because there is no FSUB trap. Only
`fdup`/`fdrop`/`fswap`/`fover` are provided as shufflers.

The arithmetic words go through the ILL trap, so they work the same way in
the flat kernel and in D16D's BIOS segment. They round to nearest, ties to
even, matching IEEE-754 and JS `Math.fround`. `s>f`/`f>s` call the conversion
routines directly because the ISA has no conversion trap word. The float
words assume their operands are present; unlike the integer primitives they
do not print a stack-underflow error.

`f.` prints a sign, the integer part and exactly four fractional digits
(`1.5000`), rounding the fourth digit half up. A carry from the fraction
increments the integer part, and in scientific notation it bumps the exponent
(`9.99996e4` prints `1.0000e5`). Values whose integer part fits a signed
16-bit cell use fixed point. Larger finite values and nonzero values below
`1e-4` use scientific notation with one integer digit, four fractional digits
and a decimal exponent (`3.2768e4`, `1.6516e38`, `9.0000e-5`). NaN prints
`nan` and infinities print `inf`.

A float literal is recognized by the number scanner. The integer part may be
up to nine digits (up to 999,999,999); a tenth digit is rejected and falls back
to the word scanner. The fraction is also up to nine digits; extra digits are
validated but ignored. Interpreted, the literal pushes its two cells (high
half on top); compiled, it emits `LIT low LIT high`. Anything that does not
match the grammar (`1.`, `1e`, `1..5`) falls back to the ordinary word scan
and is reported as an undefined word.

`fexp` and `flog` use the FPU trap and stay within one ulp (`fexp`) or two
ulps (`flog`) for normal results. The `flog` bound is the single-precision
limit: rare values very close to 1 can reach 3 ulp. They follow the same
special-value policy: `exp(+inf)` is
`+inf`, `exp(-inf)` is `+0`, `log(0)` is `-inf`, `log(x<0)` and `log(NaN)` are
the canonical NaN, and denormals flush to zero.

## Stack

| word | stack effect | meaning |
|------|--------------|---------|
| `drop` | `( x -- )` | discard the top cell |
| `dup` | `( x -- x x )` | duplicate the top cell |
| `swap` | `( a b -- b a )` | exchange the top two |
| `over` | `( a b -- a b a )` | copy the second cell to the top |
| `rot` | `( a b c -- b c a )` | bring the third cell to the top |
| `nip` | `( a b -- b )` | drop the second cell |
| `2drop` | `( a b -- )` | discard the top two |
| `2dup` | `( a b -- a b a b )` | duplicate the top pair |
| `?dup` | `( x -- x \| x x )` | duplicate the top cell, but only if it is nonzero |
| `tuck` | `( a b -- b a b )` | copy the top cell under the second |
| `-rot` | `( a b c -- c a b )` | rotate the other way: the third cell to the top |
| `2over` | `( a b c d -- a b c d a b )` | copy the second pair to the top |
| `2swap` | `( a b c d -- c d a b )` | exchange the two top pairs |
| `depth` | `( -- n )` | number of cells on the data stack |
| `pick` | `( xu … x0 u -- xu … x0 xu )` | copy the u-th cell, counting the top as 0 |
| `roll` | `( xu … x0 u -- xu-1 … x0 xu )` | move the u-th cell to the top |

`0 pick` is `dup` and `0 roll` does nothing.

## Return stack

`>r`, `r>` and `r@` move a cell between the data stack and the return stack.
Keeping the two in balance is the program's job: the machine also keeps call
frames and loop parameters on the return stack, so an `r>` with nothing pushed
reads a return address, and a `>r` left open when a loop word runs moves the
pointer out from under the loop's own frame.

| word | stack effect | meaning |
|------|--------------|---------|
| `>r` | `( x -- )` | move `x` from the data stack to the return stack |
| `r>` | `( -- x )` | move the top of the return stack to the data stack |
| `r@` | `( -- x )` | copy the top of the return stack to the data stack |
| `2>r` | `( x1 x2 -- )` | move two cells, the way `>r >r` would |
| `2r>` | `( -- x1 x2 )` | move them back, in order |
| `2r@` | `( -- x1 x2 )` | copy both, leaving the pair in place |

`>r` needs a cell on the data stack; `r>` and `r@` need one on the return
stack, and at the prompt the return stack is empty, so both report
`stack underflow` rather than reading past its base. The three pair words
(`2>r`, `2r>`, `2r@`) work the same way two cells at a time and check for two,
and they leave the pair in the order it was given — `5 6 2>r 2r>` is `5 6`.

## Arithmetic

| word | stack effect | meaning |
|------|--------------|---------|
| `+` | `( a b -- a+b )` | add |
| `-` | `( a b -- a-b )` | subtract |
| `*` | `( a b -- a*b )` | multiply, keeping the low 16 bits |
| `/` | `( n1 n2 -- quot )` | signed quotient, truncated toward zero (`n2=0` gives `0xFFFF`) |
| `mod` | `( n1 n2 -- rem )` | signed remainder, sign of `n1` (`n2=0` gives `n1`) |
| `/mod` | `( n1 n2 -- rem quot )` | both at once |
| `negate` | `( n -- -n )` | two's complement negate |
| `abs` | `( n -- \|n\| )` | magnitude (`-32768` stays itself) |
| `min` | `( a b -- min )` | signed minimum |
| `max` | `( a b -- max )` | signed maximum |
| `1+` | `( n -- n+1 )` | increment |
| `1-` | `( n -- n-1 )` | decrement |
| `2*` | `( n -- n*2 )` | shift left one bit |
| `2/` | `( n -- n/2 )` | arithmetic shift right (floors) |
| `*/` | `( n1 n2 n3 -- quot )` | `n1*n2/n3`, the product formed as a double |
| `*/MOD` | `( n1 n2 n3 -- rem quot )` | both at once, same double product |

## Bit and logic

| word | stack effect | meaning |
|------|--------------|---------|
| `and` | `( a b -- a&b )` | bitwise AND |
| `or` | `( a b -- a\|b )` | bitwise OR |
| `xor` | `( a b -- a^b )` | bitwise XOR |
| `invert` | `( a -- ~a )` | bitwise NOT |
| `lshift` | `( x u -- x<<u )` | logical left shift by `u` bits |
| `rshift` | `( x u -- x>>u )` | logical right shift (fills with 0) |

## Comparison

All push `-1` for true and `0` for false.

| word | stack effect | meaning |
|------|--------------|---------|
| `=` | `( a b -- flag )` | equal |
| `<>` | `( a b -- flag )` | not equal |
| `<` | `( a b -- flag )` | signed less than |
| `>` | `( a b -- flag )` | signed greater than |
| `0=` | `( n -- flag )` | zero |
| `0<>` | `( n -- flag )` | nonzero |
| `0<` | `( n -- flag )` | negative |
| `0>` | `( n -- flag )` | positive |
| `u<` | `( u1 u2 -- flag )` | unsigned less than |
| `u>` | `( u1 u2 -- flag )` | unsigned greater than |
| `within` | `( n lo hi -- flag )` | `lo <= n < hi`, read unsigned |
| `true` | `( -- -1 )` | the true flag itself |
| `false` | `( -- 0 )` | the false flag itself |

`<`, `>`, `min` and `max` are signed and are right at the sign boundary, where
the subtraction they compare overflows: `0x8000` counts as negative there, and
so `0x8000 1 <` is true while `0x8000 1 max` is `1`. `u<` and `u>` read the
borrow instead, which is why the same pair of cells can come out opposite ways:
`0 1 - 1 <` is true while `0 1 - 1 u<` is false, and `1 0 1 - u<` is true
although signed `<` would deny it. `within` is the unsigned form too, so a
value below `lo` wraps to a large number and stays outside rather than being
mistaken for a value above `lo`.

## Memory

| word | stack effect | meaning |
|------|--------------|---------|
| `@` | `( addr -- x )` | fetch the cell at `addr` |
| `!` | `( x addr -- )` | store `x` in the cell at `addr` |
| `c@` | `( addr -- c )` | fetch the low 8 bits of the cell |
| `c!` | `( c addr -- )` | store the low 8 bits of `c` in the cell |
| `es@` | `( off -- x )` | fetch the cell at ES offset `off` |
| `es!` | `( x off -- )` | store `x` at ES offset `off` |
| `seg-base!` | `( seg -- )` | point ES at another segment |
| `+!` | `( n addr -- )` | add `n` to the cell at `addr` |
| `2@` | `( addr -- x1 x2 )` | fetch the pair: `x1` at `addr+1`, `x2` at `addr` |
| `2!` | `( x1 x2 addr -- )` | store the pair, `x2` low and `x1` high |
| `move` | `( src dst u -- )` | copy `u` cells from `src` to `dst`, low address first |
| `fill` | `( addr u c -- )` | store `c` in `u` cells from `addr` |
| `erase` | `( addr u -- )` | store `0` in `u` cells from `addr` |
| `here` | `( -- addr )` | next free dictionary cell |
| `allot` | `( n -- )` | reserve `n` cells at `here` |
| `,` | `( x -- )` | compile `x` at `here` and advance |
| `c,` | `( c -- )` | same as `,`: one cell carries one character |
| `cells` | `( n -- n )` | cells to address units (the identity) |
| `cell+` | `( addr -- addr+1 )` | address of the next cell |
| `align` | `( -- )` | nothing: every address is cell-aligned here |
| `aligned` | `( addr -- a-addr )` | the identity, for the same reason |
| `pad` | `( -- addr )` | a transient scratch region (128 cells) |

`move`, `fill` and `erase` move upwards and expect `u >= 0`. Two things to
watch: a `variable` owns exactly **one** cell, and the next definition's header
begins right behind it, so a `2!` or a `fill` at a `variable` writes over the
next name's link and the dictionary search never comes back — reserve the room
first.

```text
variable x 2 allot  7 9 x 2!  x 2@ . .    \ 9 7  ok
```

`es@` and `es!` are the same two operations through **ES**, which the kernel
keeps at `0xF000` — the MMIO segment. `@`/`!` cannot reach a peripheral, because
DS points at the kernel's own data (segment 0 in the flat builds, `0x1000` on
the board); `0x80 es@` reads the SPI control register, for example.
`seg-base!` points ES at another segment and does not put it back, so a word
that uses it has to save ES itself — the REPL puts ES back at the start of
every line anyway. The LILA profile's heap uses the pair: `seg-base!` points
ES at the PSRAM of segment `0xB000`, `es@`/`es!` read and write there, and ES
goes back to the I/O window (`LUAHEAP.md`). The loaded modules do not use them
for SPI: `spi-ctrl!` and `spi-xfer` go through BDOS functions 12/13, so
`essentials` and `sd` contain no register addresses.
`graphics` and `audio` use `pal-bank!` (BDOS 14), `sfx!`/`sfx-ctl!`/
`sfx-level`/`sfx-status` (BIOS f14), `sic-enable!`/`sic-enable@`/
`sic-pending!` (BIOS f15), and `snd!`/`snd@`/`snd-cpy` (BDOS 21–23).
`graphics` reaches the rest of its registers through `gfx@`, `gfx!` and
`gfx-cp` (BDOS 24–26: read, write and a cell copy into the `0xF000` window).
The SIC and I2S accesses are single MMIO reads/writes in the BIOS, so they run
with `I=0` and cannot be preempted; f23 remains as a deprecated write-only
alias for the old `R1`/`R2` ABI. The only direct MMIO left in `graphics` is
the `irq-on`/`irq-off`/`irq-clear` and `raster-on`/`raster-off` pair: the
raster test pins their cycle behaviour, so those four words keep `es!` on the
`0xB0`/`0xB2` SIC registers.

Saving goes the other way through BDOS function 7 (`fwrite`).
`slice-write ( src slice u -- r )` erases the slice's 4 KiB config-flash sector
and page-programs `u` cells from `src`, an address in the caller's DS. It
returns the cell count, or `-1` when the source header carries bit 15 (the
write-protect bit). `slice-flush` in `essentials` is now the write-protect
check, `slice-buf slice-sec @ 2048 slice-write`, and the status line; the old
`cf-page`/`cf-erase` SPI loop is gone. The directory editor clears the bit in
the in-memory header with `slice-force` before it rewrites slice 0.

The rest of the BF file API is BDOS 27–29 (plus 8 for continuation chains), for
native programs rather than Forth: `fcreate` takes a NUL-terminated name in DS
and a type, scans the 64-slot BF pool down from slice 63 for a free slice,
writes its header and appends a directory entry, and returns the slice;
`fdelete` clears an entry by name and releases its non-write-protected slice
chain; `fsize` returns the text length with trailing LF padding trimmed, the
word count of a binary header, or 2040; `falloc`/`ffree` (function 8) append
and free continuation slices; BDOS 9 renames a short 8.3 FAT entry. Save-as is
therefore `fcreate` then `fwrite`; opening an existing file is `read-slice`
(function 11) into the caller's buffer. The Forth editor keeps its own
`slice-create`/`dir-add` words, which use `slice-flush`.

System helpers exposed by the kernel include `image-id ( -- lo hi )` (the
16-bit pair of the image build id), `dict-publish ( head-cell xt -- )`
(publish a new wordlist head and flush the header cache), `ps2 ( -- )` (re-run
PS/2 setup through BIOS f8), `call-far ( seg -- )` (far-call a block with the
far-return pair; reads the shell metadata at `DS:0xFA00` for entry offset and
special-slot flag), `reset-gfx ( -- )` and `reset-audio ( -- )` (BIOS f25/f26;
no-ops on non-D16D builds), and `tile-row ( -- )` (a no-op compatibility word
on the tile build). `shell-cmd ( id -- )` runs a native shell command body on
the rest of the Forth input line; the shell wrappers above use ids 1..12.

## Characters and strings

| word | stack effect | meaning |
|------|--------------|---------|
| `bl` | `( -- 32 )` | the space character |
| `space` | `( -- )` | write one blank |
| `spaces` | `( n -- )` | write `n` blanks |
| `count` | `( c-addr -- c-addr+1 u )` | the characters and length of the counted string at `c-addr` |
| `char+` | `( c-addr -- c-addr+1 )` | the next character (one cell), so `1+` |
| `chars` | `( n -- n )` | characters to address units (the identity) |
| `type` | `( c-addr u -- )` | write `u` characters from `c-addr` |
| `s"` | `( "ccc" -- c-addr u )` | the text between the quotes, as a string |
| `c"` **imm** | `( "ccc" -- )` | compile an inline counted string; at run time it pushes its address |
| `/string` | `( c-addr1 u1 n -- c-addr2 u2 )` | the string from character `n` on |
| `blank` | `( c-addr u -- )` | fill `u` characters with blanks |
| `-trailing` | `( c-addr u1 -- c-addr u2 )` | drop the blanks at the end |
| `compare` | `( c-addr1 u1 c-addr2 u2 -- n )` | `-1`, `0` or `1`, compared unsigned |
| `search` | `( c-addr1 u1 c-addr2 u2 -- c-addr3 u3 flag )` | find a substring |
| `cmove` | `( c-addr1 c-addr2 u -- )` | copy `u` characters, low address first |
| `cmove>` | `( c-addr1 c-addr2 u -- )` | copy them high address first |

Two shapes of string live here, because one cell is one address unit. The
ordinary one is what `type`, `compare`, `search` and `s"` use: a slice of
one-character cells, given as an address and a length. The **counted** one is
what `word`, `find` and `c"` use, as ANS CORE asks: the length in the first cell
and the characters behind it, so a zero character is allowed inside it:

```text
here 2 c, 72 c, 73 c,  count type    \ HI  ok
```

`count` turns the first into the second: it reads the length from the first cell
and answers `c-addr+1` with it, which is exactly what `type` wants. `type` masks
each cell to its low 8 bits, so a NUL character writes nothing rather than
stopping.

`bl word` parses the next token into a counted buffer and answers its address, so
`bl word count type` echoes what was typed; `find` reads the length from that
first cell, and `c"` compiles one inline. The buffer `word` fills is also
NUL-terminated, so the cell after the characters is a zero either way.

A character is one cell, so `cmove` is `move` and `blank` is `fill` with a space —
the two only differ where a cell holds two characters. `cmove>` is the one that
really moves the other way, and it is what to reach for when the destination sits
above the source, the case `move` documents as the caller's problem. `compare`
and `search` read the cells and compare them **unsigned**, so a byte above `0x7F`
is greater than one below it; the high byte of a character travels through a copy
and is ignored by a comparison, exactly as `type` and `c@` ignore it. `search`
answers the **rest of the string from the match**, so `search type` prints what is
left after it:

```text
: a s" hello world" ;   : b s" wor" ;
a b search . type       \ -1 world  ok
a b search nip .        \ 5  ok
```

`."` and `s"` are written into the tokenizer and not into the dictionary — the
text between the quotes is not a token, so it could never be looked up. Both
drop the single blank that delimits the text, so `s" xy"` is the two-character
string `xy` and `." xy"` prints `xy`: what is written between the quotes is what
the value is and what the printout shows, and a blank that belongs to the text
needs a second blank in the source. Interpreted, `s"` answers a copy in a buffer
of its own — a second `s"` overwrites it, which is what the standard means by a
transient buffer — and compiled it copies the text into the definition, so the
answer is the same on every call. `\"` is unescaped while the text is stored, in
both halves of both words. A quote with no blank behind it is not a string at
all: `s"x"` reports itself as an undefined word.

## Names and execution

| word | stack effect | meaning |
|------|--------------|---------|
| `'` | `( "<spaces>name" -- xt )` | execution token of the next word |
| `char` | `( "<spaces>name" -- c )` | first character of the next token |
| `execute` | `( xt -- )` | run the word `xt` names |
| `[']` **imm** | `( "<spaces>name" -- )` | compile the xt of the next word |
| `[char]` **imm** | `( "<spaces>name" -- )` | compile the first character of the next token |
| `literal` **imm** | `( x -- )` | compile the value on the stack |
| `2literal` **imm** | `( x1 x2 -- )` | compile two values, the second ending on top |
| `evaluate` | `( i*x c-addr u -- j*x )` | interpret the string as a line of input |
| `included` | `( i*x c-addr u -- j*x )` | interpret the buffer as source, one line at a time |

An *execution token* is the address of a word's code field, which is the cell
the interpreter jumps through when it runs the word. `'` finds the next word and
leaves its xt; `execute` takes one and runs it, so a word can be chosen while
the program runs:

```text
: square dup * ;   5 ' square execute .    \ 25  ok
```

`evaluate` puts a string through the same tokenizer and the same words the
keyboard goes through, in the state that is current, so a string can define words
or compute. It copies the text into a buffer of its own — one per nesting level,
so a nested evaluation cannot overwrite the text its caller is still reading —
and terminates it, which is what the interpreter's end of line looks for. Two
levels nest; the standard asks for two. A string longer than a line, or a third
level, throws `-22`.

An unknown name inside an evaluation reaches a `catch` as `-13` — the only way to
get at that code, since the interpreter is what finds the name. A throw out of an
evaluation also puts the **input source** back, so the line that was being read
when it happened carries on instead of re-reading text that was abandoned.

With no `catch` in reach the error is reported and the line ends, and every
evaluation that was running ends with it: the text that failed is abandoned,
and its thread is not picked up again when the next line ends. An error in a
loaded source therefore stops the load there.

```text
s" 1 2 + ." evaluate                  \ 3  ok
: c s" nosuch" evaluate ;
' c catch .                           \ -13  ok
```

`included` loads a buffer of **source text** rather than one line: it walks the
buffer, evaluates each line through the same machinery `evaluate` uses (a copy of
its own, so a line may itself `evaluate` without losing the text), and continues
at the next line when one ends, so a whole file produces a single ` ok` and a
single prompt. Newlines separate the lines; blank lines and comments are just
short harmless lines. It is the load path for a file that has been read into
memory, and it is what the browser uses to run a source file in one go. A loaded
line may call `refill` to take the load's next line by hand — the same step the
loader takes when a line ends.

It drives the input buffer itself, so it must run at the top level: called from
inside an `evaluate`, or while another `included` is running, it throws `-22`, as
it does for a line longer than 128 characters. An error in a loaded line (`-13`
included) ends the load and hands the keyboard back:

```text
1024 40 included        \ the 40 characters at 1024 as source, line by line
```

`'` and `char` are **not** immediate, so inside a definition they are compiled
like any other word and parse when the definition runs — a definition that says
`'` reads whatever follows its call at the prompt. `[']` and `[char]` are the
compile-time forms and are what a definition usually wants. `literal` takes a
value from the stack at compile time, which is how a computed number becomes a
compiled one:

```text
: width [ 6 7 * ] literal ;   width .      \ 42  ok
```

`2literal` is the pair: it takes two cells from the compile-time stack and
compiles both, so at run time they are pushed in the same order. It reads the
compile-time stack the same way, so the values come from between `[` and `]`:

```text
: pair [ 3 4 ] 2literal ;   pair . .        \ 4 3  ok
```

`char` reads the parse area and not the dictionary, so a token that names
nothing still names its own first character: `char abc` is `97`. A name that is
missing, for `'` or `[']`, is reported as `undefined word:` just as an unknown
word is.

## Defining words

| word | stack effect | meaning |
|------|--------------|---------|
| `:` | `( -- )` | `: name` begin a definition |
| `;` **imm** | `( -- )` | end the definition and stop compiling |
| `variable` | `( -- )` | `variable name`; `name` pushes its cell address |
| `2variable` | `( -- )` | like `variable`, but two cells: `2@` and `2!` have their pair |
| `constant` | `( x -- )` | `constant name`; `name` pushes `x` |
| `2constant` | `( x1 x2 -- )` | `2constant name`; `name` pushes both cells, in order |
| `value` | `( x -- )` | like `constant`, but changeable with `to` |
| `to` **imm** | `( x -- )` | `to name` stores `x` in a `value`'s cell |
| `defer` | `( -- )` | `defer name`; `name` runs the xt in its body |
| `is` **imm** | `( xt -- )` | `is name` points a `defer` at `xt` |
| `[is]` **imm** | `( xt -- )` | the compile-only spelling of `is` |
| `create` | `( -- )` | `create name`; `name`'s body starts at `here` |
| `>body` | `( xt -- addr )` | the data field of a `create`d word (its CFA + 2) |
| `does>` | `( -- )` | attach the following code as a created word's action |
| `immediate` | `( -- )` | mark the most recent definition immediate |
| `state` | `( -- addr )` | address of STATE: `0` while interpreting, `1` while compiling |
| `[` **imm** | `( -- )` | switch to interpret state |
| `]` | `( -- )` | switch to compile state |
| `recurse` **imm** | `( -- )` | compile a call to the definition being built |
| `:noname` | `( -- xt )` | start a definition with no name; leaves its xt |
| `compile,` | `( xt -- )` | append a call to `xt` to the definition being built |
| `[compile]` **imm** | `( "name" -- )` | append a call to `name` whatever its immediacy |
| `postpone` **imm** | `( "name" -- )` | compile the compilation semantics of `name` |
| `marker` | `( "name" -- )` | `marker name`; running `name` rewinds the dictionary |
| `exit` | `( -- )` | return from the current definition |

```text
: const create , does> @ ;    \ a defining word
42 const answer answer .       \ 42  ok
```

`2constant` and `2variable` are the two-cell versions. A `2constant` has a
runtime of its own: it pushes both cells, in the order they were given, so the
second ends on top. A `2variable` owns **two** cells and leaves the address of
the first, which is what `2@` and `2!` expect. `see` names both — a `2constant`
prints as `2constant name x1 x2`, and it is still a variable that `see` reports
like any other.

`state` is a real variable. Its cell sits behind its code field the way `base`'s
does, so `state @` is `0` while the interpreter is reading a line and `1` while a
definition is being translated. An immediate word is the way to look at the `1`:

```text
: peek state @ . ; immediate   : t peek ;    \ t prints 1 while it is compiled
```

`compile,`, `[compile]` and `postpone` are how a program builds compiling
words. `compile,` appends the call to an xt it is handed — the one step the
compiler itself takes — so it needs the xt at compile time, the idiom being
`[ ' dup ] compile,` or, inside an immediate word, `['] dup compile,`.
`[compile]` parses a name and appends a call to it even when it is immediate.
`postpone` is the careful version: an immediate word is compiled as a call (so it
runs while the definition is being built), and a word that is not immediate is
compiled as `LIT <xt> COMPILE,` (so the definition compiles it when it runs).
That is what makes `: my-if postpone if ; immediate` an alias for `if`.

`:noname` starts a definition with **no header at all** — one cell holding
`docol` — and leaves its xt, so it can be stored and run but never found by
name. `recurse` inside it still calls it. `marker name` records where the
dictionary and the wordlist head stand; running `name` puts both back, so the
marker and everything defined after it are gone.

`defer name` makes a word whose action is an execution token held in its body:

```text
defer action   ' 1+ is action    5 action .   \ 6  ok
: double 2 * ;
: use-double ['] double is action ;   use-double   5 action .   \ 10  ok
```

A defer's body is laid out like a `value`'s — one cell behind the code field,
filled by `create` and `,` — so `>body` addresses it and `is` is `to`'s store
under the name ANS programs expect. `is` is immediate, like `to`, so
`['] x is name` inside a definition emits the store and runs it later;
`[is]` is the same store, spelled the way FCP and other programs look for it.
An xt that only exists at run time is stored through the body instead:

```text
: set-action ( xt -- ) ['] action >body ! ;
```

A defer that was never set holds `abort`, so calling it reports the mistake
instead of jumping through a zero cell.

## Code words (asm slice)

The `asm` slice adds a small Deep16 assembler. Load it with `s" asm" need`;
then `CODE name ... END-CODE` defines a word whose body is machine code. The
header stays in the dictionary, so `see`, `'` and `forget` work normally. The
body is emitted into the CS window `0x8000..0xFF00` and returns through the
ordinary `next` path.

```text
s" asm" need
CODE SEVEN 7 LDI, SP 1 SUBI, R0 SP 0 ST, END-CODE
SEVEN .                         \ 7  ok
CODE TWICE R0 SP 0 LD, R1 R0 MOV, R1 R0 ADD, R1 SP 0 ST, END-CODE
5 TWICE .                       \ 10  ok
```

Operands come from the stack, destination first:

| form | instruction |
|---|---|
| `R1 R0 MOV,` | `MOV R1, R0` |
| `R1 5 LSI,` | `LSI R1, 5` |
| `R1 R2 ADD,` | `ADD R1, R2` |
| `R1 5 ADDI,` | `ADD R1, 5` |
| `R1 R2 -3 LD,` | `LD R1, [R2-3]` |
| `R1 R2 4 ST,` | `ST R1, [R2+4]` |
| `0x10 JZ,` | `JZ +0x10` |
| `R1 JMP,` | `JMP R1` |
| `NOP,` | no-op |

`END-CODE` appends `NEXT,` (`LDI next; MOV PC, R0; NOP`) unless the body already
emitted one. Branches take a raw relative offset from the instruction after the
branch; the delay slot is the caller's job, so put a `NOP,` after a taken jump.
Code space is reported by `code-unused`; `code-reset` frees the whole window but
invalidates every code word defined before it. `forget` does not reclaim CS
code. Assemble before enabling raster/timer interrupts: the CS write goes
through `ES=0`, and an IRQ in the middle of it can change `ES`. See
`FORTHASM.md` for the full design.

## Control flow

Inside a definition only; all are **imm** except `i`, `j` and `unloop`.

| word | stack effect | meaning |
|------|--------------|---------|
| `if` | `( flag -- )` | begin a conditional (`then`/`else` close it) |
| `else` | `( -- )` | the alternative branch |
| `then` | `( -- )` | close `if` / `else` |
| `begin` | `( -- )` | start a loop |
| `until` | `( flag -- )` | loop back while `flag` is false |
| `again` | `( -- )` | loop back forever |
| `while` | `( flag -- )` | leave the loop when `flag` is false |
| `repeat` | `( -- )` | close `begin` … `while` |
| `do` | `( limit start -- )` | counted loop: `limit start do … loop` |
| `?do` | `( limit start -- )` | `do`, but skip the body if `limit = start` |
| `loop` | `( -- )` | end `do`; increment the index and repeat |
| `+loop` | `( n -- )` | end `do`; add `n` to the index and repeat while it is short of the limit |
| `leave` | `( -- )` | leave the innermost loop |
| `unloop` | `( -- )` | drop the loop frame, so a following `exit` leaves the loop |
| `i` | `( -- index )` | current loop index |
| `j` | `( -- index )` | the index of the loop one level out |
| `case` | `( -- )` | begin a case: pick a clause by comparing a selector |
| `of` | `( -- )` | a clause whose test value the selector is compared with |
| `endof` | `( -- )` | end a clause |
| `endcase` | `( -- )` | end the case, dropping a selector that matched nothing |

`do` counts after the increment, so `10 0 do … loop` runs ten times while
`0 0 do … loop` runs 65536 times — use `?do` to skip when the bounds are equal.
`+loop` carries its own step and ends the loop at the first index that reaches
the limit, so a step that does not divide the range still terminates:
`10 0 do i . 3 +loop` prints `0 3 6 9`, and a negative step counts down to the
limit from above. `unloop` must be followed by `exit` (or the end of the
definition) for the loop to be left early.

`case` compares the selector with each clause's test value and runs the first
clause that matches; the selector is then dropped — by the clause that matched,
or by `endcase` when none did. A case that answers a value therefore has to put
the selector back where `endcase` can drop it, or keep it with `dup` in the
default clause:

```text
: .digit  ( n -- ) case 0 of ." zero" endof 1 of ." one" endof ." many" endcase ;
: pick2   ( n -- x ) case 1 of 100 endof 2 of 200 endof 0 swap endcase ;
```

`of` and `endof` compile nothing new: `of` is `over = if drop` and `endof` is
`else`, so `see` prints a case as the branches it really is.

## Exceptions

| word | stack effect | meaning |
|------|--------------|---------|
| `catch` | `( i*x xt -- j*x 0 \| i*x n )` | run `xt`: `0` if it returns, `n` if it throws |
| `throw` | `( k*x n -- k*x \| i*x n )` | `0` does nothing, anything else unwinds to the innermost `catch` |
| `abort` | `( i*x -- )` | the standard's `-1 throw` |
| `abort"` | `( flag "ccc" -- )` (imm) | print `ccc` and `-2 throw` when `flag` is non-zero |

`catch` runs an xt with a frame on the return stack that records where execution
should carry on, how deep the data stack was, and the frame of the catch outside
it. `throw` finds that frame, cuts the data stack back to the recorded depth,
unwinds the return stack to it, and resumes there with the code on top. A throw
from the bottom of a chain of calls therefore arrives as if the calls had
returned: everything the xt pushed is gone, and everything below the catch is
untouched.

The kernel's own errors are exceptions too while a handler is in reach: a stack
underflow throws `-4`, and an unknown name throws `-13` — that one becomes
reachable once a string can be interpreted, which needs `evaluate`. With no
handler in reach both behave exactly as they did before, a message and a fresh
prompt — and so does a throw that nothing is watching.

```text
: t 8 1 throw 9 ;        5 ' t catch . .     \ 1  5  ok
: inner 42 7 throw ;
: outer inner 99 ;       ' outer catch .     \ 7  ok
1 throw                                       \ uncaught exception
```

`abort"` is an ordinary immediate word and not a tokenizer case, so `' abort"`
finds it and `see` prints a compiled one back. One blank delimits its message,
as it does for `s"`; `catch` then receives `-2` with the message already on the
screen.

## Input, output and screen

| word | stack effect | meaning |
|------|--------------|---------|
| `emit` | `( c -- )` | write character `c` |
| `.` | `( n -- )` | print `n` signed, then a space |
| `u.` | `( u -- )` | print `u` unsigned, then a space |
| `cr` | `( -- )` | carriage return + line feed |
| `key` | `( -- c )` | wait for a key and push its low byte |
| `accept` | `( c-addr +n1 -- +n2 )` | read a line from the keyboard, at most `+n1` characters, into `c-addr` |
| `cls` | `( -- )` | clear the screen and home the cursor |
| `scr@` | `( off -- x )` | read screen cell at ES offset `off` |
| `scr!` | `( x off -- )` | write screen cell at ES offset `off` |
| `echo` | `( flag -- )` | turn keyboard echo on (`-1`) or off (`0`) |
| `echo?` | `( -- flag )` | keyboard echo state |
| `form` | `( -- rows cols )` | the screen's shape: `24` rows, `80` columns |
| `.r` | `( n width -- )` | print `n` right-aligned in `width` columns |
| `u.r` | `( u width -- )` | the same, unsigned |
| `.(` **imm** | `( "ccc)" -- )` | write the text up to the next `)` |
| `source-id` | `( -- -1 )` | the input source: `-1`, the keyboard |
| `word` | `( char -- c-addr )` | parse the next token, delimited by `char`, into a counted buffer |
| `parse` | `( char -- c-addr u )` | the input up to the next `char`, as a slice of the line |
| `>in` | `( -- addr )` | the parse offset, as a writable cell (see below) |
| `source` | `( -- c-addr u )` | the input line and its length |
| `refill` | `( -- flag )` | make the next line of the input source current |
| `save-input` | `( -- >in tib 2 )` | the input-source state, for `restore-input` |
| `restore-input` | `( >in tib 2 -- flag )` | put it back; `0` when it worked |
| `quit` | `( -- )` | empty the return stack, end the line, await the next |
| `environment?` | `( c-addr u -- false \| i*x true )` | answer an environment query |

`accept` is the standard reader: `( c-addr +n1 -- +n2 )` reads a line from the
keyboard into the caller's buffer — at most `+n1` characters, since the BIOS
reads the whole line into a buffer of its own first — and answers how much it
put there. The line is echoed as it is typed unless the echo is off, and a line
longer than `+n1` is simply cut. The routine behind the prompt is a different
one: it fills the input buffer, resets `>in`, and starts the interpreter.

`>in` is where the standard's model does not fit cleanly: the pointer into the
input buffer is the **register** `R5`, not a cell, so there is nothing whose
address it could answer. `>in` returns the address of `in_var`, a cell the
tokenizer writes whenever it moves the pointer, so `>in @` reads the live offset
(just past the word that ran it). A **store** into that cell is honoured: the
interpreter remembers the offset it last wrote there, so it can tell a hand store
from its own pointer moves and reads on from wherever the cell was put —
`80 >in !` ends the line, and a word may skip over the rest of it. `source`
measures the line the BIOS read up to its NUL. `refill` makes the next line of
whatever is being read current and answers true: at the keyboard it reads
another line, and inside a load (`included`) it hands over the next line of the
buffer, answering false once the buffer is spent. A string source (`evaluate`)
has no next line, so there `refill` is `0`. The line that called `refill` is
replaced by the new one, so the rest of it does not run — that is what makes the
answer the next line's to consume.
`save-input`/`restore-input` save and put back `(>in, tib)` — the count is `2`,
and any other count is refused with `-1`. `quit` empties the return stack,
returns to interpretation and ends the line, which is the outer interpreter
waiting for the next one. `environment?` answers `CORE`, `CORE-EXT`, `MAX-N`,
`MAX-U`, `ADDRESS-UNIT-BITS` and `/COUNTED-STRING` (case-insensitively) and is
false for anything else.

`form` is an extension, not standard Forth, and it answers the **visible**
screen: 24 rows, not the 25 the BIOS clears, because row 24 is the off-screen
row the scroll uses. Cols are on top, so `form swap drop` is the width. It lets a
program wrap its own output, and the two listings here already use it: `words`
and `see` never split a name or a number at the right edge. When the next token
plus its separator space would cross column 80, they print CR+LF first and start
the token on the next line whole — the break lands on the last space, not through
the middle of a word.

## Dictionary and the search order

| word | stack effect | meaning |
|------|--------------|---------|
| `words` | `( -- )` | list the first wordlist's names, newest first |
| `see` | `( -- )` | `see name` print how `name` is built instead of running it |
| `forget` | `( -- )` | `forget name` drops `name` and everything after it |
| `vocabulary` | `( -- )` | `vocabulary name` makes a new wordlist |
| `definitions` | `( -- )` | new definitions go into the first searched wordlist |
| `also` | `( -- )` | duplicate the first search-order entry |
| `previous` | `( -- )` | drop the first search-order entry |
| `only` | `( -- )` | search order is FORTH alone |
| `forth` | `( -- )` | make the FORTH wordlist the first searched |
| `find` | `( c-addr -- c-addr 0 \| xt 1 \| xt -1 )` | look a name up in the search order |
| `unused` | `( -- u )` | dictionary cells left before `0x4000` |

```text
vocabulary foo  also foo  definitions  \ define into foo
: bar 42 ;
only forth definitions                  \ back to FORTH
```

`see` prints a definition the way it was written: a colon word as `: name … ;`
(with each compiled word named, and a compiled string back as `." … "`), and
anything else as the word that made it — `variable name`, `constant name value`,
`2constant name x1 x2`, `create name does> …`, `vocabulary name`, or `code name`
for a primitive. It
walks the thread until the `;` the compiler put there, so an `exit` in the
middle of a body still shows the rest. Two things are not reconstructed:
`if`/`then`/`begin`/`until` appear as `(branch)`/`(0branch)` with the stored
offset, and a word the current search order cannot reach prints as `?<xt>` —
which is also where the listing stops if the thread runs past its own end (a
definition whose `;` never ran).

The built-in dictionary lives in `asm/forth_nano.asm` (plus the float words in
`asm/forth_float.asm`); `words` prints the current first wordlist. New words
are added at the head of the current wordlist and found newest-first; `forget`
rewinds to a name. The interpreter probes a small header cache before it walks
the chain, so defining the same name twice does not change what a call
resolves to until the cache is cleared; `dict-publish` does that, and the
on-demand modules flush it at the end by publishing the current head to a
scratch cell.

## SD card, IF files and FAT

The card driver and the FAT filesystem live in the BDOS chapter at
`CS=0x4000` (functions 30..41; BDOS 9 is the short-name rename call and BDOS 8
is the BF continuation allocator/free). The file core is
`screens/flash/sd-base.fth`, part of `base` and the `boot-dict` snapshot. It
uses the kernel word `bdos ( arg1 arg4 fn -- r0 )` and touches no SPI register
itself. `screens/flash/sd-expansion.fth` adds the sector buffer, the block
cache, the console directory listing and the `IF:`/`SD:`/`BF:` tool hooks; it
is loaded with `util-dict` in the normal start modes (`s" dev" need` and
`s" sd-expansion" need` are the source fallbacks).

One FAT core handles FAT12 on the internal config-flash volume `IF:`
(`0x0E0000`–`0x3FFFFF`, 1 KiB clusters, fixed root, 8.3 names) and FAT32 on the
external SD card (`SD:`, first MBR partition). BDOS function 41 selects the
active FAT device (`0` = SD, `1` = IF, reset by default to IF for shell tools);
changing it invalidates open handles. BDOS function 40 is the media check: it
rereads the volume serial at BPB byte 67 after a one-second quiet period and
compares it with the serial recorded at mount. `sd-base` calls it before a file
operation; a changed or absent card drops the cached mount and re-runs the
normal mount, so Forth and Lila share the same swap behaviour. A successful
open is retried once after a failed one.

| word | stack effect | meaning |
|---|---|---|
| `sd ( -- )` | run `sd-init` and report the card |
| `sd-init ( -- n )` | reset/identify the card; `0` ready, else the failing stage |
| `fat-mount ( -- n )` | read the BPB and mount the active volume; `0` ok, `-1` error |
| `use-if` / `use-sd` | select the IF or SD FAT device (`BDOS 41`) and clear the cached mount |
| `fat-dev@ ( -- dev )` | current FAT device (`0` SD, `1` IF; `BDOS 41` query) |
| `sd-dir ( -- )` | blank line, then the root directory in three columns: 8.3 name and size (expansion) |
| `sfind ( addr len out -- r0 )` | look a name up; `0` found, `1` missing, `-1` error |
| `snext ( out -- r0 )` | advance the directory walk; `0` entry, `1` end, `-1` error |
| `sopen ( addr len mode -- h )` | open; mode `0` read, `1` overwrite/create; handle `0`/`1`, or `-1` |
| `sread ( h dst len -- n )` | read up to `len` bytes from the active FAT volume; bytes read, `0` EOF, or `-1` |
| `swrite ( h src len -- n )` | write `len` bytes; bytes written or `-1` |
| `sclose ( h -- n )` | flush the directory entry/cache; `0` or `-1` |
| `sdel ( addr len -- n )` | delete a file and its LFN entries; `0` or `-1` |
| `sd-buf ( -- a )` | the 512-cell sector buffer (expansion) |
| `blk ( -- a )` | the sector cached by `block`; `-1` before the first `block` |
| `block ( n -- a )` | sector `n`, read on a miss, then `sd-buf` (expansion) |
| `save-block ( -- n )` | write `blk`'s buffer back to the card |
| `include ( first count -- )` | on-demand `sd-inc`: read `count` sectors and interpret them |
| `sd-on ( -- )` | mount the card once and report a failure (expansion) |
| `dir [pattern]` | list the selected volume: `IF:` by default; explicit `BF:`, `SD:` or `IF:` selects another. FAT rows are `NAME SIZE`; BF rows are `NAME/TYP START`. `*` lists all, trailing `*` is a prefix, `*.EXT`/`*/TYP`/`*-TYP` match an extension/type, a bare name matches exactly; bad wildcard prints `dir: bad wildcard`. |
| `list <name>` | print a text file from `IF:` (default), `SD:` or a `BF:` slice; FAT names get `.FTH` appended when no dot is present |
| `run <name>` | run an `.EXE` from `IF:` (default; bare name gets `.EXE`) or a `BF:` binary; the Forth wrapper also runs legacy FAT app files (`0xD16B`) through `sd-run-word`, and `obj-load` loads typed `0xD16F` objects |
| `load <name>` | load and evaluate Forth source: `IF:` default, explicit `BF:`/`IF:`/`SD:`; FAT tries the exact name then `.FTH`, then BF fallback |
| `ted [name]` | launch `TED.EXE`: no name opens an unnamed buffer; `ted BF:name` edits a BF TEXT chain; `ted IF:NAME.TXT` / `ted SD:NAME.TXT` edits a FAT text file |
| `save ( addr len "name" -- )` | write the buffer as a BF TEXT chain (`BF:`) or a FAT file (`IF:` default, `SD:`/`IF:` explicit) |
| `delete ( "name" -- )` | remove a FAT file on `IF:`/`SD:` or clear a BF slice directory entry (`BDOS 28`) |
| `rename ( "old new" -- )` | rename a short 8.3 entry in place (`BDOS 9`) on one FAT volume, `SD:` or `IF:`; BF is refused |
| `copy ( "src dst" -- )` | copy within one FAT volume (`SD:` or `IF:`, two handles), preserving the FAT attribute; BF and cross-volume copies are refused |
| `help`, `cls`, `forth`, `shell` | native shell commands (also available as Forth wrappers through `shell-cmd`) |

`rename` takes `SD:old SD:new` (or both `IF:`) and rewrites the 8.3 directory
entry in place, so the data never moves. `copy` uses both handles within one
FAT volume; BF targets (`copy: BF to BF is not supported`) and copies across
`SD:`/`IF:` (`copy: source and destination are on different FAT volumes`) are
refused because changing the FAT device drops the open handles.

`ted` without a name starts an unnamed buffer. A named FAT edit (`ted
SD:NAME.TXT` or `ted IF:NAME.TXT`) creates the file on the first save when
missing; `ted BF:name` edits a BF text chain. The launcher writes a small
startup block at the app's `DS:0x2F00` (magic `0x2ED7`, device, flags, length,
name).

Names are passed as `( addr len )` and copied into a NUL-terminated buffer; the
FAT layer normalises them to 8.3 (uppercase, space padded). The record filled
by `sfind` (and printed by `sd-dir`) is 16 cells: an 11-byte name, the
attribute, cluster low/high and size low/high. The FAT layer has two handles
(`0` and `1`); the active handle lives in the BDOS `f_h_*` block and the other
is saved in a 20-cell block, switched on demand. The filesystem is root-only
and short-name; writes create, overwrite/truncate, extend and delete, but never
format. The internal `IF:` volume is FAT12; the SD card is FAT32.

The card and volume come up on first use: `sd-dir`, `sfind`, `sopen` and the
other FAT words call `sd-ensure`, which runs the BDOS media check, `sd-init`
and `fat-mount` when their flags are clear. The raw sector words (`sd-read`,
`sd-write`, `block`, `include`) only need `sd-init`. A failed init, mount or
open clears or forces the flags so the next access re-initializes.
`sd-init`/`fat-mount` remain available to force a retry.

`dir` prints three 26-character columns. BF cells are `NAME/TYP START`
(`TYP` is the three-letter slice type, `START` the object's first slice); FAT
cells are `NAME SIZE` with the size right-aligned in eight characters. The
default for the shell and the Forth wrappers is `IF:`; use `BF:` or `SD:` to
list another volume. Matching is case-insensitive; a name without `*` matches
exactly. If the default `IF:` mount fails, `dir`, `list` and `run` fall back
to BF slices; explicit prefixes do not.

`sd-dir` starts with a blank line. It hides hidden/system entries and the 8.3
alias macOS creates for its AppleDouble metadata (`._NAME` appears as
`_NAME~N.EXT`); real long names still show their 8.3 alias.

```text
sd                           \ SD card ready
sd-dir                       \ (blank line) HELLO.TXT        5 ...
s" HELLO.TXT" 0 sopen . cr    \ 0 (the first handle)
s" HELLO.TXT" 1 sopen . cr    \ 1 (truncate/create; close both)
```

`sd-init` returns `0` when ready, otherwise the stage that failed: `1` CMD0,
`2` the CMD8 echo, `3` the init poll. The driver tries ACMD41 with HCS=1,
ACMD41 with HCS=0 and CMD1, 1,024 tries each; CMD8 is optional, and CMD58's
CCS bit decides block or byte addressing. A missing or dead card reports in
about a second instead of hanging.

The SD card is on SPI CS0 (`0xF0080`); CS1 is the on-board 4 MB P25Q32U config
flash, shared through the same master (`ADVARCH.md`). Sector numbers are 16
bits, which is 32 MB of the card — a block system's own limit. The BDOS
call-level contract for functions 30..41 is in
[`D16ProgMan.md`](D16ProgMan.md).

## Boot slices, IF files and dictionary snapshots

The on-die flash CPU read port and its old `flash@` words were removed. The
on-board 4 MB P25Q32U config flash (SPI CS1) now holds **BF slices** at
`0x0A0000` (64 slots of 4 KB) and the **IF FAT12 volume** at
`0x0E0000`–`0x3FFFFF`. Slice 0 is the master directory;
`scripts/make_slices.mjs` packs the boot-layer slices into
`artifacts/image/slices.bin` and `npm run flash:slices` writes them at
`0x0A0000`. The shipping BF image uses 52 of the 64 slots (directory, `start`,
`bdos`, `boot-dict`, `base`, `util-dict`, `asm-dict`, `lila-dict`, `shbin`);
slots 52–63 are erased and available to BF `fcreate`/`falloc`. Every source,
app, sample, asset and `LILA.HEP` file lives on IF as a FAT12 file. See
[`Bootshell.md`](Bootshell.md) for the full slot table.

The boot loader reads BF slices through BDOS function 11 (`bdos-slice`) and
writes one back through function 7 (`slice-write`/`slice-flush`); `cf-burst`
remains the raw streaming primitive for the slice editor and tests. `screen
( n -- )` reads the first slice into `slice-buf`, validates the header and
follows the link chain, handing each 2,040-cell payload to the kernel
primitive `evaluate-slice ( c-addr u -- )`. `evaluate-slice` interprets the
whole slice in place in one call (LF is whitespace, so definitions may span
lines or slices) without keeping a continuous copy in the dictionary; a word
that is not defined stops the load with the normal error report. BF source
slices are LF-padded and cut on line boundaries.

```text
s" graphics" need     \ SIC/raster, scene, palettes, I2S, sprites
s" audio" need        \ sample player and audio helpers
s" games" need        \ slice-run and game loaders
s" utilities" need    \ type-slice and list
s" dev" need          \ BF:/SD:/IF: tool dispatchers and hook cells
s" sd-expansion" need \ sd, block, raw sectors, dir listing, hooks
s" sd-inc" need       \ raw-sector include
s" lilasd" need       \ Lila SD integration
load hello            \ load and evaluate HELLO.FTH from IF
hello                 \ hello from the user flash
```

| word | effect |
|---|---|
| `slice ( n -- a )` | read BF slice `n` into `slice-buf` |
| `slice-valid? ( a -- f )` | magic `5` and a live header |
| `slice-type ( a -- t )` / `slice-link ( a -- n )` | header fields |
| `slice-find ( a u -- n )` | first slice of a named BF entry, `0xFFFF` if absent |
| `screen ( n -- )` | follow a BF slice chain and interpret each slice with `evaluate-slice` |
| `evaluate-slice ( c-addr u -- )` | interpret a whole 2,040-cell slice in place |
| `slice-create ( n t -- )` | blank header + payload in `slice-buf` |
| `slice-name! ( addr len -- )` | write the name into `slice-buf` |
| `slice-flush` | erase + program the current slice (refuses WP) |
| `slice-force` | clear the WP bit in the in-memory header |
| `dir-add ( n -- )` / `dir-remove ( n -- )` | edit the master directory |
| `p-screen ( n which -- )` | run one 1020-cell half of a type-8 packed source |
| `sprite-slice ( n -- )` | copy a type-2 sprite slice to the sprite bank |

### Boot path and module loads

There is no boot menu. The first line of `forth/start.fth` selects the
`start-mode` (shipping default is `1`):

| `start-mode` | effect |
|---:|---|
| 0 | base only (`boot-dict`/`base`); used by `make_dicts` and tests |
| 1 | native `shbin` shell first; `forth` runs `util-load` then enters Forth |
| 2 | `util-load`, then `asm-load` (`util-dict` + `asm-dict`), then Forth |
| 3 | restore `lila-dict` (or `s" lila" need`) and start the Lila session |

`start-path` (in `forth/start-tail.fth`) restores `boot-dict` when the snapshot
is valid; otherwise it falls back to `s" base" need` and runs `snapshot-init`.
It clears `boot-loaded`, then applies the selected `start-mode`. `util-load`
(defined in `screens/flash/bx.fth`, merged into `start`) restores `util-dict`
or falls back to `utilities`/`dev`/`sd-expansion`/`shell` source, then runs
`shell-init`; `asm-load` restores `asm-dict` or falls back to `s" asm" need`.
After a shell `load`, the queued line at DS `0xFA20` is evaluated once Forth
has started. The native shell (`shbin`, segment `0x9000`) is loaded by the
kernel before Forth; `forth` returns to the kernel continuation and `shell`
at the Forth prompt call-fars back into it without reloading source. The
Forth shell word wrappers are loaded with `util-dict` and route through the
kernel `shell-cmd` bridge; `load` stays Forth-side because it evaluates source.

Sources are loaded on demand from IF when a BF slice is absent: `need` tries a
BF slice first and falls back to `need-if` (the IF text reader installed by
`sd-base`), while `load` tries the selected FAT file first (default `IF:`,
optional `BF:`/`IF:`/`SD:` prefix, `.FTH` appended when no dot is present) and
then BF. A nested `need`/`load` is re-entrant and handles definitions spanning
chunks, with a two-level nesting limit (`chain: too deep`). Missing files
report `Loading <name>` on success or `load: not found: <NAME>.FTH` on a miss.
`save` writes a buffer to a BF text chain or FAT file (default `IF:`);
`s" name" save-dict` captures a dictionary snapshot.

### Precompiled dictionary snapshots

A DICT slice (type `14`) carries a fixed-address copy of the dictionary above
`snapshot-base`, captured by `scripts/make_dicts.mjs` for the exact image or by
`save-dict` on the board. The loader checks the magic, version, dictionary
base/limit, `here`, wordlist head, image build id and two wrapping sums; any
mismatch is silent and the source path runs.

| word | effect |
|---|---|
| `load-dict ( addr len -- f )` | load a named DICT chain; `f` is true when it took |
| `boot-dict` | `s" boot-dict" load-dict`, setting `boot-loaded` on success |
| `save-dict ( addr len -- )` | capture `[snapshot-base @, here)` as a new profile chain |
| `dict-copy ( sector dest -- )` | stream one slice via `cf-burst`, skipping its header |
| `dict-sum ( addr u -- s1 s2 )` | the two 16-bit wrapping sums the guards use |
| `dict-err` | `0` after a restore, else the failing guard number |
| `snapshot-base`, `snapshot-init` | baseline address and optional init xt (restored with a profile) |

```text
s" boot-dict" save-dict   \ save the running dictionary as boot-dict
dir BF:                   \ the DICT entry appears in the BF listing
```

`save-dict` writes the chain first and the directory entry last, so a power
loss leaves the old snapshot bootable; an entry of the same name is removed
after the new one is in place. A profile is append-only: it can only be loaded
when `here` equals its recorded start, so a board that has already defined
words must reboot before loading it.

`make_dicts.mjs` writes the `boot-dict` baseline and three module deltas:
`util-dict` (5 BF slices: utilities, `dev`, `sd-expansion`, `shell` wrappers),
`asm-dict` (1 slice) and `lila-dict` (17 slices), plus the 12-slice
`LILA.HEP` heap snapshot written to IF (not stored as a BF slice in the
shipping image). `util-dict` starts at the end of the
`base` dictionary, `asm-dict` starts at the util end and is a delta on top of
util; `lila-dict` starts at the base `here` and is captured from a fresh boot.
`load-dict` stages the first slice in `slice-buf` and moves its 2,022 payload
words to `start_here`; continuations keep the `dict-copy` path. That lets a
delta load at the current `here`, not only at `snapshot-base`. `lila-dict`
carries `init_xt = h-init` (flags bit 0) so the heap restarts after the
restore. If another module has already moved `here`, the delta guard falls
back to the source file. A fresh Lila session restores the prepared heap from
`IF:LILA.HEP`; after the session has run a line, the source `lila-lib` path
compiles the library instead.

The SD card's `include ( first count -- )` remains the other source path: it
reads 512-byte sectors (not slices) from the card and interprets them.

### Serial console and XMODEM

The D16D console is the PS/2 keyboard, and `0xF0040`/`0xF0042` is a separate
UART stream. `serial` and `xmodem` live in the base dictionary (essentials),
so both are available at boot without loading an extension slice. `serial`
interprets a UART stream until Ctrl-D; `xmodem` receives one CRC file and runs
it. The receive message says `Press key to abort`; any PS/2 key aborts the
transfer, sends `CAN` twice to cancel the sender, and returns to the prompt.

```text
xmodem                  \ start; the message names the abort key
\ ... pick Xmodem-CRC send in tio and select a file ...
```

`xmodem` reads a whole 132-byte packet body (block, complement, 128 data
bytes, CRC) with the `serial-read ( addr pairs -- n )` primitive (0x4400).
The primitive drains the UART RX FIFO at machine speed, packing two bytes
into one cell (low byte first) so each PSRAM store covers a pair, and it
returns a short pair count if a key arrives. The board's FIFO is only 16
bytes deep, so the frame read starts immediately after the SOH: a Forth
round trip through the main loop before `serial-read` cost more than the
FIFO's 139 us and dropped a byte at 115200.

### Simulator tile-and-sprite demo

The built-in `fitdemo` word is retired. Its kernel block, test and the IF asset
`FITDEMO.BIN` are kept in `archive/fitdemo/`. The simulator still loads the
flash font, sprite and palette blob before the prompt; the active tile engine
and console use that shared graphics pack.

### Tile console colours

The console writes text cells as `0x8000 | (pair << 12) | glyph`. The text
palette bank holds eight paper/ink pairs; `attr` chooses the pair for every
character that follows, and the three `*pal!` words write the banks at
`0xF6080`/`0xF6090`/`0xF60A0` (set 0). Eight palette sets and 64 OAM
descriptors are selected by one control-5 word (`scene!`), so a raster
handler can swap the whole scene at one scan line. `split!` does exactly that:
the kernel's raster IRQ writes the scene value at line `a` and rewrites the
compare to line `b`, where it restores scene 0, so the band is stable instead
of alternating every frame. **On the board it does not yet behave as a band:**
the compare chains (~two IRQs per frame) and the RTL simulation draws the band
two lines late, but the hardware applies one palette set per frame. The word is
kept for the experiment and marked experimental; use a frame-boundary palette
swap for now. Palette writes are not frame-latched, so change
them during vblank or at a screen transition.

| word | effect |
|---|---|
| `pal! ( bg ink pair -- )` | write text-bank pair `p`: paper `2p`, ink `2p+1` |
| `art-pal! ( bg ink pair -- )` | write the art-bank pair used by mode-0 tiles |
| `sprite-pal! ( bg ink pair -- )` | write the shared sprite-bank pair |
| `scene! ( oam pal -- )` | one control-5 store: OAM base descriptor + palette set |
| `oam-base! ( n -- )` | set the first visible descriptor (0–63) |
| `pal-set! ( n -- )` | set the palette set (0–7) |
| `split! ( scene a b -- )` | **experimental**: band from scan line `a` to `b` uses control-5 `scene`, outside it uses 0 |
| `split-off ( -- )` | disarm the raster band and restore the base scene |
| `attr ( pair -- )` | select the console pair (`0..7`), keep the style |
| `style ( flags -- )` | set style bits, keep the pair: `1` italic page, `2` bold, `4` underline, `7` all |
| `attr! ( pair flags -- )` | set pair and style together |
| `attr@ ( -- pair )` | read the current console pair |
| `style@ ( -- flags )` | read the current style bits |
| `reset-gfx ( -- )` | restore the whole D16D FiT scene (BIOS f25) and reset the console attribute cell; no-op on non-D16D |

```text
0x1C 0xFC 3 pal!        \ text pair 3: green paper, yellow ink
3 attr                  \ the rest of the console uses pair 3
4 style                 \ underline everything printed next
attr@ .  style@ .       \ 3 4  ok
7 style                 \ italic page + bold + underline
0 style                 \ plain text again
```

Bold is a real one-pixel smear in the tile engine (`2 style`). Italic selects
the second 1-bit font page (`1 style`); a designed italic font replaces the
generated page without touching the RTL. A cheaper bold is to reserve a
bright-ink pair and select it with `attr`; the palette has eight pairs, so pair
7 can be the bold one.

The style applies to characters written **after** the command; the command
line itself is echoed with the old attribute, so the effect starts with the
prompt and the next line. The underline is drawn in the pair's ink, so use a
contrasting paper/ink pair to see it (black paper and yellow or white ink
works well; green paper with yellow ink blends).

## Sound: I2S on J5 5/6/7

The D16nano drives a MAX98357A from `0xF00A0` (BCLK/LRCLK/DIN on FPGA 25/26/27,
J5 pins 5/6/7). The rate is fixed at 21.09375 kHz (6.75 MHz / 10 / 32) and the
128-sample FIFO runs in hardware; the CPU only pushes samples.

| word | effect |
|---|---|
| `sfx! ( s -- )` | push one signed 16-bit sample |
| `sfx-level ( -- n )` | samples queued (0..128) |
| `sfx-status ( -- n )` | b0 empty, b1 full, b2 low, b3 underrun, b4 running, b5 irq |
| `sfx-ctl! ( c -- )` | b0 enable, b1 reset, b2 loop, b3 irq enable |
| `sfx-on` / `sfx-off` | enable / stop |
| `sfx-reset` | clear pointers, level and flags |
| `sfx-loop` | enable + loop: repeat the 128-sample buffer |
| `beep` | fill 128 samples with a 164.8 Hz square and loop it |
| `sound` | print the level and status |
| `reset-audio ( -- )` | stop SIC audio, disable/reset I2S, clear the sample-player header and BIOS effect cells (BIOS f26); no-op on non-D16D |

```text
beep        \ a low square tone until sfx-off
sound       \ I2S level 128  status 0
sfx-off
```

The FIFO is one BSRAM slice; the low-water mark is 31 and the FIFO-low IRQ is
SIC source bit 2. The background μ-law player loads the type-`0x0A` slice (or the whole linked
chain, for a long sample) into the sound window `0xE0000` and its ISR streams
from there; `sfx!` remains the foreground push used by `beep` and the game
effects.

| word | effect |
|---|---|
| `sample-start ( n -- )` | load BF slice `n` (type `0x0A`), enable the I2S and the FIFO-low IRQ, return at once |
| `sample-file ( a u -- )` | stream a raw ULAW file from the active FAT volume (`IF:` default) into the sound window and start background playback |
| `sample-stop` | stop the player, clear the FIFO and the SIC audio bit |
| `sample-play ( n -- )` / `sample` | blocking demo: start, wait for the ISR, stop |
| `sample-value ( i -- n )` | decode sample `i` from the current `slice-buf` |

```text
s" audio" need
s" swoosh" find sample-start  \ 2-second BF slice background demo; console stays live
sample-stop
s" swoosh" find sample        \ blocking slice demo
s" ping" find sample          \ the short one-slice demo
s" PING.ULW" sample-file      \ play the IF FAT file; console stays live
sample-stop
```

The sound window (segment `0xE000`) is: cells `0x00` run, `0x01` loop,
`0x02` pos, `0x03` end, `0x04` burst count, `0x08..0x87` the 128-cell μ-law
magnitude table, and `0x100..` the packed μ-law bytes (all linked slices). The ISR uses
`DS=0xE000`, `ES=0xF000`, fills 32 source samples (64 FIFO words) per IRQ and
W1Cs only after the level has fallen. Samples are stored at 11.10 kHz; each
source sample is pushed twice into the 21.09 kHz FIFO.

## Interrupts: the SIC and the 15 kHz timer

The SIC at `0xF00B0` has one IRQ vector (`0x0001`), a 4-bit sticky pending
register and an enable mask. The kernel's handler at `0x51A0` runs in the
shadow bank with interrupts disabled; it services raster, audio, timer and
keyboard in that order, clears the serviced bit and returns with `RETI`, so
the interrupted instruction re-runs. All four sources are wired: the I2S
FIFO-low level is audio, the keyboard FIFO-ready level is keyboard.

| word | effect |
|---|---|
| `irq-on` | enable the 15 kHz timer source |
| `raster-line! ( n -- )` | control 7: scan line 0..359 |
| `raster-on` / `raster-off` | enable / disable raster source bit 3 |
| `irq-off` | disable every source |
| `irq-clear ( mask -- )` | write-1-to-clear pending bits |
| `ticks ( -- n )` | timer interrupts the handler has serviced |
| `raster-ticks ( -- n )` | raster interrupts the handler has serviced |
| `irq? ( -- f )` | true while an enabled source is pending |

Bits: **3 raster, 2 audio, 1 timer, 0 keyboard**. Priority is high to low in
that order; one handler reads `PENDING` and dispatches. `ticks` is the SIC
SCRATCH counter (`0xF00B6`), so it needs no kernel variable.

```text
irq-on
1 2 + . cr          \ the console keeps working with the timer running
ticks . cr          \ serviced IRQs so far
irq-off

200 raster-line!    \ fire once per frame at source line 200
raster-on
raster-ticks . cr   \ climbs once per frame during normal-mode code
raster-off
```

`ticks` is the number of IRQs the handler has serviced, not a free-running
timer. The console spends most of its time inside the BIOS keyboard SWI with
`PSW.I=0`, and the IRQ entry only runs in the normal bank, so a pending tick
coalesces into one while you type. A busy loop shows the real rate:

```text
: spin 20000 0 do loop ;
: now ( -- n ) 0x22 es@ ;
: rate ( -- )
  ticks >r  now >r  spin  now r> -  ticks r> -
  swap . ." ms, " . ." ticks" cr ;
irq-on rate irq-off
```

The **delta** should be about 15 times the millisecond figure. Reading
`ticks` without subtracting its starting value includes the console time
before the loop, which looks like a few percent extra. Flappy is
unaffected: it runs inside the BIOS gfx call with `I=0`, so the timer IRQ is off
for the whole game.
