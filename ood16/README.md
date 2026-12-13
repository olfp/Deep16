# ood16 fixtures

Inputs for the Deep16 backend. The backend lives in the voc fork
(`~/voc-ood16`, branch `deep16`) as `src/compiler/OPV16.Mod`, selected with
`-OD`; see `OOD16VOC.md` for why it is there and what it covers.

Compile and run one fixture:

```sh
~/voc-ood16/install/bin/voc -OD ood16/fixtures/Tiny.Mod
node /tmp/opencode/voc16/run-asm.mjs Tiny.asm
```

`run-asm.mjs` assembles the emitted `.asm` with this repo's assembler and runs
it in the JS core (`tests/helpers.js`), so a fixture is checked against the
hardware semantics, not against a reading of the listing.

What the current slice produces for `Tiny.Mod`, with `DS = 0`:

| Cell | Value | Source |
|---|---|---|
| `0` | `3` | `x := 3` |
| `1` | `11` | `y := x + 4 * 2`, folded to `x + 8` |

Fixtures are kept here rather than in the voc fork because they are ood16's
test inputs; the fork carries only the compiler.
