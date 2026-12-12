# CHESS.F on DeepForth

Ultra Technology's `CHESS.F` (in <http://www.ultratechnology.com/chess.zip>) is
a different bet from FCP: an ANS Forth chess program written for **16-bit
cells**, so nothing in it assumes the 32-bit move word that broke FCP. It comes
from Lennart Benschop's F-PC program, was translated to English by Jeff Fox,
and runs on F21 with the windowing and Machine Forth removed.

**It runs.** It loads after a mechanical source rewrite, evaluates the start
position, generates the 20 legal moves, plays a computer move at level 2, and
the three rules FCP got wrong — castling, en passant and promotion — work.

## What was tested

| Item | Value |
|---|---|
| Source | `CHESS.F` from <http://www.ultratechnology.com/chess.zip> |
| Size | 24,986 bytes, 669 lines (CRLF) |
| SHA-256 | `048da228e6843674fa761ab68b39845d04677d56247794d20cf4c446a48634d4` |
| Cells | 16-bit; one board square per cell |
| Dictionary | 23,477 cells free after `need`, from 28,554 at boot (5,077 used) |
| Ships as | the `chess` slice: `s" chess" need` (13 slices, not loaded at boot) |

Reproduce with:

```bash
curl -o chess.zip https://www.ultratechnology.com/chess.zip && unzip chess.zip
python3 research/chess/prep_chess.py CHESS.F screens/flash/chess.fth   # the shipped slice
node research/chess/probe.mjs screens/flash/chess.fth
```

`evidence.txt` is the recorded output. The slice is the preprocessed file with
a three-line generated banner, so rebuilding it from the zip is byte-for-byte
reproducible; `scripts/make_slices.mjs` places it after `ted` and names the
object `chess`.

## What the preprocessing has to change

`prep_chess.py` is a source rewrite, not a port:

1. **Lower-cases words** (the dictionary is case-sensitive), leaving
   `." ... "` text and `CHAR`/`[CHAR]` operands alone.
2. **Renames `(eval)` and `(attacktest)`.** DeepForth treats any token that
   starts with `(` as a comment, so `(eval) c0 - !` was silently the words
   `c0 - !`: every search node consumed its score and then underflowed instead
   of storing it. Any search died within a few moves. This is the port's one
   real trap.
3. **Adds a prelude** for words the program uses and DeepForth lacks:
   `noop`, `on`, `off`, `at-xy`, `scroll`, `expect`. The three display words
   are stubs — the text board prints without cursor control.

`defer`, `is` and `[is]` are part of the boot environment (`forth/start.fth`),
so CHESS's own `defer tmove`, `['] deeper is tmove` and `[is]` lines run
unmodified. That is what made this port small.

## Results

Start position, evaluation and move generator:

```
evalboard      -> 0                     (symmetric)
move generator -> 20 moves              (the 20 legal opening moves)
?check         -> 0                     (no check)
```

Level 2 searches the position and plays:

| Ply | Move | Wall time (simulator) |
|---|---|---|
| 1 (White) | d2-d4 | 14.6 s, 74 M steps |
| 2 (Black) | d7-d5 | 20.7 s |
| 3 (White) | h2-h4 | 29.9 s |
| 4 (Black) | c7-c6 | 30.5 s |
| 5 (White) | g2-g3 | 30.4 s |

A weak game — the program says so itself ("does not play a strong game") — but
legal, and every move is one of its own generated moves.

The three rule tests, each from a constructed position:

**Castling.** White king e1, rook h1, e1-g1:

```
before                       after
1 .. .. .. .. Kw .. .. rw    1 .. .. .. .. .. rw Kw ..
```

The rook moved to f1 and the king to g1, which is the move FCP could not make
at all.

**En passant.** White pawn e5, black pawn d5, `ep` set to the d file, e5-d6:

```
before                       after
5 .. .. .. pb pw .. .. ..    6 .. .. .. pw .. .. .. ..
                             5 .. .. .. .. .. .. .. ..
```

The black pawn is removed, not just the destination filled.

**Promotion.** White pawn a7, a7-a8 with the queen selected:

```
8 qw .. .. .. .. .. .. Kb
```

`a8` holds a queen, not a pawn.

## Compatibility

| Requirement | DeepForth | Effect |
|---|---|---|
| 16-bit cells | 16-bit cells | **fits**: the board is one value per cell and moves live in board variables |
| `create` / `does>` / `>body` | present | the board-variable words are built on them |
| `defer` / `is` / `[is]` | `forth/start.fth` | the move-generator hooks run as written |
| `at-xy` / `scroll` / `expect` | absent | stubbed |
| `noop` / `on` / `off` | absent | shimmed |
| `(name)` words | comment | renamed in the source |
| Source case | case-sensitive | lower-cased by the preprocessor |

## Loose ends

- Only the text board is exercised; the author had already removed the F21
  windows and Machine Forth.
- `expect` exists only for human play. The probe drives the engine through its
  own move generator, the same path `person` uses after parsing.
- Level 3+ (the program allows 2–5) was not measured; each extra ply in the
  simulator costs minutes.
