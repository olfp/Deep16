# ood16 fixtures

Inputs for the Deep16 backend. The backend lives in the voc fork
(`~/voc-ood16`, branch `deep16`) as `src/compiler/OPV16.Mod`, selected with
`-OD`; see `OOD16VOC.md` for why it is there and what it covers.

Compile and run one fixture:

```sh
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/Tiny.Mod
node ood16/link-asm.mjs linked.asm Tiny.asm
node ood16/run-asm.mjs linked.asm
```

`-m` marks the entry module: its body ends in `HLT`, while a module compiled
without `-m` is a library whose body runs first, as its initialisation. Every
fixture needs the link step, because static data is addressed as
`<module>_D+offset` and the linker owns the bases.

`ood16/run-asm.mjs` assembles the emitted `.asm` with this repo's assembler and runs
it in the JS core (`tests/helpers.js`), so a fixture is checked against the
hardware semantics, not against a reading of the listing.

All fixtures run with `DS = 0` and `SP = 0x0400`; variables are assigned cells
in declaration order.

| Fixture | Covers | Cells after the run |
|---|---|---|
| `Tiny.Mod` | assignment, `+`, `*`, constants | `0:3` `1:11` |
| `Control.Mod` | `WHILE`, `<`, `=`, `IF`/`ELSE` | `0:1` `1:10` |
| `Loops.Mod` | `REPEAT`, `>=`, `LOOP`, `EXIT`, `>` | `0:6` `1:3` |
| `Sign.Mod` | `-5` through `<`/`>`, `NOT` | `0:65531` `1:3` `2:1` `3:2` `4:7` `5:1` |
| `Calls.Mod` | two parameters, function result, nested call | `0:6` |
| `Rec.Mod` | `Fact(5)`, recursion | `0:120` |
| `Locals.Mod` | locals and a loop inside a frame | `0:10` |
| `VarPar.Mod` | `VAR` parameter written through | `0:42` |
| `Records.Mod` | `p.x`, `p.y`, field sum | `0:3` `1:4` `2:7` |
| `Arrays.Mod` | `a[i] := i*i`, `a[2]+a[4]`, `big.n` at offset 20 | `0..4:0 1 4 9 16`, `25:9`, `26:5`, `27:29` |
| `DivMod.Mod` | `DIV`/`MOD`, truncation and remainder sign | `0:17 1:5 2:-3 3:-2 4:3 5:2` |
| `Long.Mod` | `LONGINT` add, carry into the high half | `0:8`, `1:30000 2:0`, `3:1`, `4:24464 5:1` |
| `LongNeg.Mod` | `-1` as a pair, 32-bit compare | `0:65535 1:65535`, `2:0 3:0`, `4:11` |
| `Pointers.Mod` | `NEW`, `p^`, `NIL` | `0:0x2004 1:0x2006 2:0 3:110`, records there |
| `HeapProbe.Mod` | three allocations, one cell each | `0:0x2005 1:0x2007 2:0x2009`, descriptor `0x2003:1` |
| `DescMap.Mod` | pointer map of `RECORD next: Node; tag: INTEGER` | descriptor `[2, 1]` |
| `SysMod.Mod` | `ADR`, `GET`, `PUT`, `LSH`, `Rt.SP` | `a:0x2002` `sp:0x400` `v:100` `w:50` |
| `StackProbe.Mod` | frame read through `Rt.StackGet` | `a:0x17FD` `sp:0x1800` `v:1234` |
| `GcTest2.Mod` | a **global** pointer is a root | `m:1` `r:9` |
| `GcSweep.Mod` | a dropped block is freed and reused | `m:1`, second allocation at the dropped address |
| `GcSweep2.Mod` | a pointer that only passed through a temporary | `m:1`, `reused:TRUE` (heap top unchanged) |
| `GcStale.Mod` | an unassigned local in a reused frame | `nilAtEntry:1`, `m:0` |
| `GcCoalesce.Mod` | two adjacent frees merge into one block | `merged:TRUE` |
| `GcSplit.Mod` | one 6-cell hole serves two 2-cell requests | `split:TRUE` |
| `BdosTest.Mod` | far call to BDOS fn 0, `R0` and `R1` back | `version:1`, `id:0x4244` |
| `StringsTest.Mod` | `Length`, `Copy`, `Compare` on NUL-terminated strings | `la:2 same:0 diff:8` |
| `FilesTest.Mod` | `R4` through `Call4` via gfx-write/read | `r:0x1234` |

| `Big2.Mod` | `l := 100000`, 32-bit literal | `l:(34464, 1)` `r:1` |
| `FilesRoundTrip.Mod` | app slice (`--slice`): Create/Size/ReadSlice/Delete | `created:511` `size:2040` `read:0` `deleted:0` `again:0xFFFF` `e2:8` |

`FilesRoundTrip.Mod` runs in the **app-slice layout** (`CS=0x0800`,
`DS=SS=0x9000`), beside the full kernel so BDOS can reach `swi_to_bios` at
`0x01F3` without overlapping the program. Compile the entry module with `-m`,
link the `BdosStub.asm`, and run the harness with `--slice` (which implies
`--bdos` and `--flash`):

```sh
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/FilesRoundTrip.Mod
node ood16/link-asm.mjs rt.asm FilesRoundTrip.asm Files.asm \
     ood16/stubs/BdosStub.asm
node ood16/run-asm.mjs --slice rt.asm
```

See `OOD16VOC.md` §36 for the layout and the bridge fixes it uncovered.

`GcTest.Mod` needs the collector and the two stubs:

```sh
~/voc-ood16/install/bin/voc -OD ood16/rt/Gc.Mod
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/GcTest.Mod
node ood16/link-asm.mjs linked.asm GcTest.asm Gc.asm \
     ood16/stubs/HeapStub.asm ood16/stubs/RtStub.asm
node ood16/run-asm.mjs linked.asm     # r = 7, Gc.Marked() = 1
```
| `HeapRun.Mod` | allocation past the limit | `uart = HEAP!`, halted |

Allocation now writes a header cell in front of each object, holding the
address of its record type's descriptor; the descriptor cell lives in the
module data and carries the object's size in cells (`OOD16VOC.md` §21).

`Pointers.Mod` needs the heap module, because `NEW` calls `Heap_Alloc`:

```sh
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/Pointers.Mod
node ood16/link-asm.mjs linked.asm Pointers.asm ood16/rt/Heap.asm \\
     ood16/stubs/RtStub.asm
node ood16/run-asm.mjs linked.asm
```

`ImportOut.Mod` needs `OutStub` because it imports `Out`:

```sh
~/voc-ood16/install/bin/voc -OD -S ood16/stubs/Out.Mod     # symbol file only
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/ImportOut.Mod
node ood16/link-asm.mjs linked.asm ImportOut.asm ood16/stubs/OutStub.asm
node ood16/run-asm.mjs linked.asm                          # uart = Hi\x0a
```

The linker refuses to combine two modules that both declare globals: module
data is not relocated yet, so they would share cells. One linked module may
declare them.

Cells follow **name** order (`AdrAndSize` walks the scope tree in order), not
declaration order: in `Arrays.Mod` the record `big` sits between `a` and `i`.

`Sign` is the one to keep: it compares across the sign boundary in both
directions, which is where the `Less` sequence in `OOD16VOC.md` §12.3 would
break first.

Fixtures are kept here rather than in the voc fork because they are ood16's
test inputs; the fork carries only the compiler.
