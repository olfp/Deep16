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

Flat fixtures run with `DS = 0` and `SP = 0x1800`; `--slice` fixtures run at
`CS = 0x0800`, `DS = SS = 0x9000`, `SP = 0x1800`. Variables are assigned cells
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
| `DescMap.Mod` | descriptor of `RECORD next: Node; tag: INTEGER` | `[size:2 base:0 map:1]` |
| `SysMod.Mod` | `ADR`, `GET`, `PUT`, `LSH`, `Rt.SP` | `a:0x2002` `sp:0x1800` `v:100` `w:50` |
| `StackProbe.Mod` | frame read through `Rt.StackGet` | `a:0x17FD` `sp:0x1800` `v:1234` |
| `GcTest2.Mod` | a **global** pointer is a root | `m:1` `r:9` |
| `GcStress.Mod` | 28700 allocated cells over 7 explicit collections; accounting balanced | `markedSum:21` `liveAtEnd:123` `freeAtEnd:4100` `reused:TRUE` `balanced:TRUE` `ok:1` |
| `GcAuto.Mod` | 352 allocations with no explicit collect; automatic collections trigger | `Collections() = 3`, `marked:3`, `live:603`, `keptOk:TRUE`, `balanced:TRUE`, `ok:1` |
| `GcSweep.Mod` | a dropped block is freed and reused | `m:1`, second allocation at the dropped address |
| `GcSweep2.Mod` | a pointer that only passed through a temporary | `m:1`, `reused:TRUE` (heap top unchanged) |
| `GcStale.Mod` | an unassigned local in a reused frame | `nilAtEntry:1`, `m:0` |
| `GcCoalesce.Mod` | two adjacent frees merge into one block | `merged:TRUE` |
| `GcSplit.Mod` | one 6-cell hole serves two 2-cell requests | `split:TRUE` |
| `TrapNil.Mod` | NIL dereference through the ILL vector | `uart = NIL!\x0a`, halted |
| `TrapBounds.Mod` | fixed-array bounds failure | `uart = BOUND!\x0a`, halted |
| `TrapAssert.Mod` | failed `ASSERT` | `uart = ASSERT!\x0a`, halted |
| `TrapGuard.Mod` | failed pointer downcast | `uart = GUARD!\x0a`, halted |
| `GuardOk.Mod` | `IS` base/extension tests and successful downcast | `isExt:1 isBase:1 r:7` |
| `BdosTest.Mod` | far call to BDOS fn 0, `R0` and `R1` back | `version:1`, `id:0x4244` |
| `StringsTest.Mod` | `Length`, `Copy`, `Compare` on NUL-terminated strings | `la:2 same:0 diff:8` |
| `StringsOps.Mod` | `Pos`, `Extract`, `Append`, `Insert`, `Delete`, `Cap` | `uart = strings len=5 pos=3 extract=3 append=5 insert=7 delete=5 miss=-1 cap=1 ok=1\x0a` |
| `FilesTest.Mod` | `R4` through `Call4` via gfx-write/read | `r:0x1234` |
| `Big2.Mod` | `l := 100000`, 32-bit literal | `l:(34464, 1)` `r:1` |
| `Hello.Mod` | string literal + `Out.String`/`Out.Ln` over BIOS SWI | `uart = hello from ood16\x0a` |
| `OutTest.Mod` | char array + literal, `Out.Int` width/sign/min | `uart = hi 0    42   -7  -32768\x0aliteral` |
| `ImportOut.Mod` | `Out.Char`/`Out.Ln` through the real `Out` module | `uart = Hi\x0a` |
| `FilesRoundTrip.Mod` | app slice (`--slice`): Create/Size/ReadSlice/Delete | `created:223` `size:2040` `read:0` `deleted:0` `again:0xFFFF` `e2:8` |
| `M2Test.Mod` | shipped as `M2TEST.EXE`: `Out` + `Strings` + BF `Files` smoke test | `uart = M2TEST str=1 files=1 size=5 gone=-1 ok=1\x0a` |
| `TrapNil.Mod` | shipped as `TRAPNIL.EXE`: NIL dereference in a shell `.EXE` | `NIL!`, returns to `shell> ` |
| `TrapBounds.Mod` | shipped as `TRAPBND.EXE`: fixed-array bounds trap in a shell `.EXE` | `BOUND!`, returns to `shell> ` |
| `TrapGuard.Mod` | shipped as `TRAPGRD.EXE`: failed pointer downcast in a shell `.EXE` | `GUARD!`, returns to `shell> ` |
| `TrapAssert.Mod` | shipped as `TRAPAST.EXE`: failed assertion in a shell `.EXE` | `ASSERT!`, returns to `shell> ` |
| `SdCopy.Mod` | shipped as `SDCOPY.EXE`: `Sd.Copy` 5-byte + 1500-byte files, missing source | `sdcopy mount=0 hello=5 ... big=1500 ... miss=-1 missErr=5 ...` |
| `FilesErrors.Mod` | shipped as `FILERR.EXE`: missing delete/find, bad size/write count | `filerr del=-1 delErr=8 size=-1 sizeErr=6 find=-1 findErr=2 write=-1 writeErr=6 ok=1` |
| `FilesWrite.Mod` | app slice (`--slice`): Find + WriteSlice + ReadSlice + Size | `uart = files create=223 wrote=2048 size=5 bad=0 found=1 deleted=0 gone=-1 goneErr=2 ok=1\x0a` |
| `SdWorkflow.Mod` | SD FAT32 (`--sd`): create/write/rename/reject exists/read/delete | `uart = m2 init=0 mount=0 wrote=700 close=0 rename=0 old=-1 oldErr=5 new=0 newSize=700 exists=-1 existsErr=10 read=700 bad=0 deleted=0 gone=-1 goneErr=5 ok=1\x0a` |
| `SdRoundTrip.Mod` | SD FAT32 (`--sd`): mount, find/next, read, create/write/read-back, delete | see `OOD16VOC.md` §38 |
| `IfRoundTrip.Mod` | internal flash FAT12 (`--if`): mount, find/next, read, create/write/remount/read-back, delete | see `OOD16VOC.md` §39 |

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

`Heap`, `HeapCore` and `Gc`: compile `Rt.Mod` with `-S` once for its symbol
file, then `HeapCore.Mod`, `Gc.Mod` and `Heap.Mod`; link `Gc.asm`,
`Heap.asm`, `HeapCore.asm` and `RtStub.asm` (`RtStub.asm` also carries
`Rt_TypeGuard`):

```sh
~/voc-ood16/install/bin/voc -OD -S ood16/stubs/Rt.Mod
~/voc-ood16/install/bin/voc -OD ood16/rt/HeapCore.Mod
~/voc-ood16/install/bin/voc -OD ood16/rt/Gc.Mod
~/voc-ood16/install/bin/voc -OD ood16/rt/Heap.Mod
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/GcTest.Mod
node ood16/link-asm.mjs linked.asm GcTest.asm Gc.asm Heap.asm HeapCore.asm \
     ood16/stubs/RtStub.asm
node ood16/run-asm.mjs linked.asm     # r = 7, Gc.Marked() = 1
```

Run `GcStress.Mod` or `GcAuto.Mod` the same way in place of `GcTest.Mod` to
check explicit and automatic collection accounting; run `HeapOom.Mod` for the
`HEAP!` failure path. `Heap` now imports `Gc`, so any program using `NEW`
(including `Pointers`, `HeapProbe`, `HeapRun`, `DescMap`, `TrapGuard` and
`GuardOk`) links `Gc.asm`, `Heap.asm`, `HeapCore.asm` and `RtStub.asm`.
Run `TrapNil`, `TrapBounds` or `TrapAssert` without heap modules; `link-asm.mjs`
appends `TrapStub.asm` (`Ood16_Trap`) to every image automatically, so traps
print `NIL!`/`BOUND!`/`GUARD!`/`ASSERT!` and halt in the flat harness or return
to the shell in an `.EXE`. `link-asm.mjs` starts code at `0x10` so the segment-0
vector page is never overlapped.
| `HeapRun.Mod` | 400 allocations of 200 cells; automatic collection reclaims overwritten objects | halted, no `HEAP!` |
| `HeapOom.Mod` | request larger than the heap after collection retry | `uart = HEAP!`, halted |

Allocation now writes a header cell in front of each object, holding the
address of its record type's descriptor; the descriptor cell lives in the
module data and carries the object's size in cells (`OOD16VOC.md` §21).

`Pointers.Mod` needs the heap module, because `NEW` calls `Heap_Alloc`:

```sh
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/Pointers.Mod
node ood16/link-asm.mjs linked.asm Pointers.asm ood16/rt/Heap.asm \\
     ood16/rt/Gc.asm ood16/rt/HeapCore.asm ood16/stubs/RtStub.asm
node ood16/run-asm.mjs linked.asm
```

`Out` is a real library module over BIOS (`ood16/rt/Out.Mod`), whose console
primitive is the SWI bridge in `ood16/stubs/BiosStub.asm`. Build the declaration
module for its symbol file, compile `Out` as a library, and compile the entry
module with `-m`:

```sh
~/voc-ood16/install/bin/voc -OD -S ood16/rt/Bios.Mod
~/voc-ood16/install/bin/voc -OD    ood16/rt/Out.Mod
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/Hello.Mod
node ood16/link-asm.mjs hello.asm Hello.asm Out.asm ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --slice hello.asm     # uart = hello from ood16\x0a
```

Use the same link line with `OutTest.asm` or `ImportOut.asm` in place of
`Hello.asm`. `--slice` builds the kernel/BIOS with `CONSOLE_MIRROR`, so BIOS
output reaches both the tile screen and the simulator's UART queue.
`Out.String` accepts string literals and NUL-terminated CHAR arrays;
`Out.Int(x, n)` right-justifies in width `n`.

The linker assigns each module a data base and addresses its statics as
`<Module>_D+offset`; `Out` and `Hello` can therefore both have module data in
one image.

`SdRoundTrip.Mod` tests the SD-card FAT32 path through `ood16/rt/Sd.Mod` and
BDOS functions 30..40. `--sd` implies `--slice` and installs the sparse FAT32
volume from `tests/fat-fixture.js` in `sim.sdCard.sectors`:

```sh
~/voc-ood16/install/bin/voc -OD    ood16/rt/Sd.Mod
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/SdRoundTrip.Mod
node ood16/link-asm.mjs sdrt.asm SdRoundTrip.asm Sd.asm Out.asm \
     ood16/stubs/BdosStub.asm ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --sd sdrt.asm
```

Expected summary: `init=0 mount=0 root=2 next=1 hello=1 size=1 open=0 read=5
close=0 create=0 wrote=700 writeClose=0 reopened=0 readBack=700 readClose=0
bad=0 newFound=0 newSize=1 deleted=0 gone=-1 goneErr=5 removed=-1
removedErr=5 media=0`.

`IfRoundTrip.Mod` tests the internal config-flash FAT12 volume (`if:`) at
`0x0E0000`, using BDOS 41 device selection and `Sd.MountDev(DeviceIf, ...)`.
`--if` implies `--slice`, keeps the BF image below the IF base, and installs an
IF fixture volume containing `HELLO.TXT`:

```sh
~/voc-ood16/install/bin/voc -OD    ood16/rt/Sd.Mod
~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/IfRoundTrip.Mod
node ood16/link-asm.mjs ifrt.asm IfRoundTrip.asm Sd.asm Out.asm \
     ood16/stubs/BdosStub.asm ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --if ifrt.asm
```

Expected summary: `if mount=0 dev=1 root=1 next=1 hello=1 size=1 open=0 read=9
close=0 create=0 wrote=1500 writeClose=0 remount=0 reopened=0 readBack=1500
readClose=0 bad=0 newFound=0 newSize=1 deleted=0 gone=-1 goneErr=5
removed=-1 removedErr=5`.

Cells follow **name** order (`AdrAndSize` walks the scope tree in order), not
declaration order: in `Arrays.Mod` the record `big` sits between `a` and `i`.

`Sign` is the one to keep: it compares across the sign boundary in both
directions, which is where the `Less` sequence in `OOD16VOC.md` §12.3 would
break first.

Fixtures are kept here rather than in the voc fork because they are ood16's
test inputs; the fork carries only the compiler.


M2 library checks:

```sh
~/voc-ood16/install/bin/voc -OD -S ood16/rt/Bios.Mod
~/voc-ood16/install/bin/voc -OD -S ood16/rt/Bdos.Mod
~/voc-ood16/install/bin/voc -OD    ood16/rt/Out.Mod
~/voc-ood16/install/bin/voc -OD    ood16/rt/Files.Mod
~/voc-ood16/install/bin/voc -OD    ood16/rt/Sd.Mod
~/voc-ood16/install/bin/voc -OD    ood16/rt/Strings.Mod

~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/StringsOps.Mod
node ood16/link-asm.mjs strings.asm StringsOps.asm Strings.asm Out.asm \
     ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --slice strings.asm

~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/FilesWrite.Mod
node ood16/link-asm.mjs files.asm FilesWrite.asm Files.asm Out.asm \
     ood16/stubs/BdosStub.asm ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --slice files.asm

~/voc-ood16/install/bin/voc -OD -m ood16/fixtures/SdWorkflow.Mod
node ood16/link-asm.mjs sd.asm SdWorkflow.asm Sd.asm Out.asm \
     ood16/stubs/BdosStub.asm ood16/stubs/BiosStub.asm
node ood16/run-asm.mjs --sd sd.asm
```

`Files.WriteSlice` uses BDOS's shared `DS:0x2FB8` cell for the cell count and
restores its previous value; the fixture keeps its 2,048-cell buffer below
that address. `Sd.Rename` wraps BDOS 9's direct `FAT_E*` result into the usual
0/`-1` plus `err` convention.


Shipping an ood16 program as a resident-shell `.EXE` (the M2 hardware path)
is now one command; it resolves imports, compiles with voc, links, and packages
the result:

```sh
node ood16/build-exe.mjs ood16/fixtures/M2Test.Mod
# -> ood16/exe/M2TEST.EXE
```

The shipped set in `ood16/exe/` is `HELLO.EXE`, `CONTROL.EXE`, `OUTTEST.EXE`,
`IMPOUT.EXE`, `STRINGS.EXE`, `FILESWRT.EXE`, `FILERR.EXE`, `M2TEST.EXE`,
`SDWORK.EXE`, `SDCOPY.EXE`, and the trap diagnostics `TRAPNIL.EXE`,
`TRAPBND.EXE`, `TRAPGRD.EXE`, `TRAPAST.EXE`. `scripts/make_if_content.mjs` copies every
`ood16/exe/*.EXE` into the IF volume built by `scripts/make_dicts.mjs` /
`scripts/flash_slices.sh`. On the board's `shell> ` prompt:

```
M2TEST
M2TEST str=1 files=1 size=5 gone=-1 ok=1
```

`make-exe.mjs` targets the shell's active slot (`CS=0xC000`, `DS=SS=0xD000`),
saves the shell return pair in `DS:0x1FE0/0x1FE1`, and replaces the entry's
`HLT` with `JML R10`. On return the shell calls BIOS `reset-gfx` (function 25),
which restores graphics state without clearing the tilemap, so the program's
console output stays visible. Clear-screen is now the separate BIOS `cls`
(function 27); traps call the linked `Ood16_Trap` helper: it reports
`NIL!`/`BOUND!`/`GUARD!`/`ASSERT!` and returns to `shell> ` in an `.EXE` (or
halts under the flat harness). `.Mod`/`.asm` upload can use the host XMODEM
sender:

```sh
node ood16/xmodem.mjs --port /dev/ttyUSB0 ood16/fixtures/M2Test.Mod
```

See `OOD16VOC.md` §§44–45.

### Hardware smoke runner

On a D16D board with a freshly flashed `npm run flash:image` image, run the
resident-shell `.EXE` smoke set from the host over USB serial:

```sh
ls /dev/cu.*                 # macOS: board serial device
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-XXXX --log hw-smoke.log
node ood16/hw-smoke.mjs --port /dev/cu.usbserial-XXXX --sd --keep-going
```

The shell accepts UART input as a second console stream; the first UART byte
enables BIOS serial mirror bit 6 so shell and `.EXE` output is captured. See
`ood16/HARDWARE-RUNBOOK.md` for flashing, expected markers, SD setup and
troubleshooting.

