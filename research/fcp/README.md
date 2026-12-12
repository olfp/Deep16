# FCP on DeepForth

Can Ian Osgood's FCP chess program run on DeepForth? **Not unmodified.** After
a preprocessing pass it does compile and play, but three of chess's rules stop
working and the search fails at depth 2, both because FCP stores its moves in
a 32-bit word and DeepForth's cells are 16 bits.

Everything below comes from running the code in the D16nano/PSRAM simulator
(`tests/dict-harness.js`), not from reading it.

## What was tested

| Item | Value |
|---|---|
| Source | `FCP.F` from <http://www.quirkster.com/iano/forth/FCP.html> |
| Size | 62,730 bytes, 2,026 lines |
| SHA-256 | `83c4ba18cab66f9c224dd8d695bb1e0c4e7be9519871c78c0649b6d33c296a29` |
| Version | header says "version 1.3"; the file prints `FCP 1.4 loaded.` |
| Openings book | `FCP-BOOK.F` downloaded but not loaded (see [Loose ends](#loose-ends)) |
| Host reference | gforth 0.7.3: compiles cleanly, 148,128 bytes used |

Reproduce with:

```bash
curl -O http://www.quirkster.com/iano/forth/FCP.F
python3 research/fcp/prep_fcp.py FCP.F fcp-deep.fth
node research/fcp/unmodified.mjs FCP.F          # attempts 1 and 2
node research/fcp/probe.mjs fcp-deep.fth        # the runtime evidence
```

`evidence-unmodified.txt` and `evidence.txt` are the recorded output of those
two runs.

## Attempt 1: the file as shipped

```
FCP.F: first failure at line 15 of 2026
source: "UNUSED"
output: "UNUSED  Err" / "undefined word: UNUSED"
```

DeepForth's dictionary lookup is case-sensitive, so FCP stops at its second
line of code. This is the least interesting incompatibility, but it is a real
one: the source is written for a case-insensitive Forth.

## Attempt 2: lower-cased, nothing else

Lower-casing the whole file gets past the dictionary and dies in FCP's own
portability layer:

```
first failure: line 97 of 2026
source: "pad find nip 0= [if]"
output: "pad find nip 0= [if]  Err" / "stack underflow"
```

That line is FCP building a `[UNDEFINED]` for Forths that lack it. It needs
`[IF]`, which DeepForth also lacks, and in this build the `FIND` it calls did
not leave the ANS result on the stack either. Both are fixed by resolving the
conditionals before loading, which is what attempt 3 does.

## Attempt 3: resolved offline

`prep_fcp.py` turns FCP into a file DeepForth can load. It is a source
rewrite, not a port, and it does four things:

1. **Resolves all 28 `[IF]/[ELSE]/[THEN]` blocks** against the words DeepForth
   actually has. Four of them cannot be decided from a word list (the
   `PAD FIND` bootstrap and three feature flags), so those line numbers are
   pinned and checked.
2. **Lower-cases words** for the case-sensitive dictionary, except after
   `CHAR`/`[CHAR]`, where case is data: `CHAR P` must stay an upper-case pawn.
3. **Drops `include fcp-book.f` and the trailing `newgame`.**
4. **Adds two shims**: `: ms@ 0 ;` (DeepForth has no timer word) and a
   `forEachPiece` that uses a variable instead of `[IS]`, because FCP's
   non-`DEFER` fallback uses `[IS]` even when `DEFER` is missing.

Result: 59,657 bytes, 2,019 lines, and it loads with no errors.

```
unused .            -> 28589     (before)
here . unused .     -> -12625 8401   (after; here is 52911 as unsigned)
```

That is 20,188 cells (40 KB) of the 28,589 free at boot, leaving 8,401 cells
(16 KB). **Space is not the problem.** For comparison, gforth spends
148,128 bytes on the same source.

## What works

With the board, move generator, evaluation and search all running:

```
newgame          -> the correct initial position
inmv e2e4 makemove drop
inmv g1f3 makemove drop      (and bishop, knight, pawn moves generally)
eval             -> 0 for the symmetric start position
gen, prepsearch  -> run without error
newgame 1 sd go  -> ply 1 nodes 23 score 326 pv e1-c1, move made
```

`newgame 1 sd go` takes 3,682,206 simulator steps and terminates normally.
The printed time is `0.000` and the nps line says `at least 23nps` because
`ms@` is stubbed to 0; the search's time-based abort is therefore inert.

## What breaks

### Castling, en passant, promotion

FCP packs a move into one cell (`FCP.F` §"Move Type"):

```
[xxxxxPPP xxBBBBBB xTTTTTTT xFFFFFFF]
    promote  ep/pawn/2sq/castle  to     from
```

The flags live in bits 16-21. On a 16-bit stack they are gone:

| Constant | Value | On DeepForth |
|---|---|---|
| `captureBit` | `$10000` | 0 |
| `castleBit` | `$20000` | 0 |
| `pawnBit` | `$40000` | 0 |
| `2sqBit` | `$80000` | 0 |
| `epBit` | `$100000` | 0 |
| `promoteBit` | `$200000` | 0 |

The from/to squares survive (8 bits each). The consequences, all observed:

**Castling.** After 1.e4 e5 2.Nf3 Nc6 3.Bc4 Nf6, `inmv e1g1` produces the
move word 30324 (`$7674` = from `$74`, to `$76`) and `makemove` moves the king
to g1 and leaves the rook on h1:

```
r . b q k b . r
p p p p . p p p
. . n . . n . .
. . . . p . . .
. . B . P . . .
. . . . . N . .
P P P P . P P P
R N B Q . . K R        <- rook never moved
```

Because the flag is 0, `makeMove` takes the "ordinary king move" path; the
castle legality checks never run. At depth 1 the search then picks
**`e1-c1`** as its best move — a "queenside castle" with no rook move at all —
so the engine plays an illegal move on its own:

```
ply     nodes     time score  pv
  1        23    0.000   326  e1-c1
move found: e1-c1
```

**En passant.** After 1.e4 a6 2.e5 d5, `ep` is 0 (the `2sqBit` test always
fails, so the ep square is never set). The generator only emits an en passant
capture from `ep`, so none is offered, and `inmv e5d6` is rejected with
`illegal move.`

**Promotion.** From the EPD position `7k/P7/8/8/8/8/8/4K3 w`, `inmv a7a8q`
gives the move word 16 (`$0010`: from a7, to a8) — no promote flag, no
promotion piece. `makemove` leaves a pawn on a8:

```
P . . . . . . k
. . . . . . . .
...
. . . . K . . .
```

`makeMove` never enters its promotion branch, so the piece is never replaced
and the material counters are never adjusted.

### Depth 2

`newgame 2 sd go` prints its first depth-1 line and then halts the machine
after 6,693,836 steps (`running=false`, PC `0x3531`). Calling `_search`
directly at depth 2 instead floods the console:

```
illegal piece on square c8
```

`evalSq` prints that when a board square holds something that is not a piece
byte; it then uses the value to index `evalVector`, so a value outside the
table takes the machine somewhere unintended. That is consistent with the halt
being a wild jump rather than a loop, but the path from the truncated move
words to the bad square was not traced.

What is certain is that the same truncation reaches the history stack:
`histPush` packs move, captured piece, castle rights, ep square and fifty-move
count into 32 bits (`FCP.F` §"History (for improved move ordering)"), and only
the low 16 survive. `histPop` therefore returns a move word with no flags,
`ep` = 0 and `fifty` = 0 for every move it takes back. Depth 1 still returns a
correct board after making and taking back all 23 moves, so the damage needs a
deeper tree: a 2-ply search walks the board into an invalid state.

## Compatibility matrix

FCP's own list of what it needs (`FCP.F` lines 4-12), checked against
`FORTH.md`:

| Requirement | DeepForth | Effect |
|---|---|---|
| `[IF] [ELSE] [THEN]` (Tools) | absent | **blocker**: cannot load, and FCP's portability layer is built on it |
| 32-bit cells | 16-bit cells | **blocker**: move flags, history, promotion |
| `DEFER` / `IS` / `[IS]` | present (added later, `forth/start.fth`) | absent when this run was made; the iterator body was replaced instead. A re-run can take FCP's DEFER path. |
| `[DEFINED]` / `[UNDEFINED]` | absent | FCP builds them from `FIND`, but only inside `[IF]` blocks that cannot run here |
| `CELL` / `CELL-` | absent | FCP defines them itself, inside `[IF]` blocks |
| `ms@` | absent | stubbed to 0; search has no time limit |
| `TOLOWER` | absent | listed in the header but never used |
| `/STRING` | present | fine (move parser) |
| `.(` `.R` `U.R` `<>` `U>` `?DO` `ERASE` `FALSE` `NIP` `TO` `TRUE` `TUCK` `VALUE` `WITHIN` | present | fine |
| `CATCH` `THROW` `ABORT"` | present | fine |
| `$FF` hex literals | present | fine, but `$3F0000` truncates silently |

## What a port would take

The word/move layer is threaded through the whole program: `fromTo>mv`,
`mvFrom`, `mvTo`, `mvPromote`, `genStack` (sorts and stores moves),
`historyTable` and killers (indexed by move), `histPush`/`histPop`, the PV,
and `takeBack`. Two honest options:

1. **Double-cell moves.** Store each move as two cells and change every
   `@`/`!` on a move to `2@`/`2!`, plus the generator, sorter, history stack
   and PV. Mechanical but wide; days, not hours, and every changed site is a
   chance to introduce a silent chess bug.
2. **A 32-bit-cell DeepForth.** A different machine: `cells`, `cell+`, `2@`,
   division, the compiler and most of `FORTH.md` assume 16-bit word-addressed
   cells.

Neither is "make FCP run"; both are "rewrite the move representation and
re-validate the engine". For a 16-bit target, a chess program written for
16-bit cells is a better starting point than FCP.

## Loose ends

- **`FIND`.** On this build `bl word dup find` ended in `stack underflow`,
  while `' dup` worked; `FIND` never returned the ANS triple here. It only
  matters to FCP's bootstrap, which `prep_fcp.py` resolves offline, so it was
  not pursued. It looks like a separate kernel issue worth its own report.
- **Opening book.** `FCP-BOOK.F` was left out: it is `include`d and adds
  dictionary pressure. It is plain text (`line: e2e4 e7e5 ...`), parsed by
  `str>mv` exactly like `inmv`, so its moves would hit the same truncation —
  its castling lines would become plain king moves, and its `?` bad-move flag
  (`$400000`) would vanish.
- **Speed.** No timing is reported. `ms@` is 0 and the simulator is not a
  cycle model, so the step counts say "it terminates", not "it is fast".
