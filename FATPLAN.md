# FATPLAN — a FAT32 filesystem for the SD card, in the BDOS

Status: **implemented 2026-12-06** in `asm/bdos_block.asm` (BDOS 30..39),
`screens/flash/sd.fth` (Forth surface), and `tests/fat.test.js`. The sections
below are the design record; the code and `FORTH.md` are authoritative.
Companion documents: `HARDWARE.md` (§SD/SPI, reserved DS window),
`MEMLAYOUT.md` (segments, BDOS chapter), `FORTH.md` (BDOS function list and
slice filesystem), `MEMFIXPLAN.md` (why BDOS lives at `CS=0x4000`).

## 0. Goal, scope, non-goals

**Goal:** read, create, overwrite, delete and list files on the 16 GB SDHC
card of the Tang Nano 9K (`D16MINI 1.1` / D16nano) from Forth, with the
filesystem implemented in the BDOS rather than in Forth.

**Decisions already taken:**

| Question | Decision |
|---|---|
| Card layout | **Full 16 GB FAT32**, no repartitioning |
| Directories | **Root directory only** — no paths, no `mkdir` |
| Filenames | **8.3 short names only** — LFN entries are skipped on read and removed with the file |
| Write scope | **Create / overwrite / delete** (full file lifecycle) |
| Formatting | **Not in v1** — cards are formatted on a PC |
| Where the code lives | **BDOS chapter** (`asm/bdos_block.asm`, `CS=0x4000`) |
| Config-flash slice FS | **Unchanged** and separate (`dir`, `lookup`, `load`, `fwrite`, `fcreate`, `fdelete`, `fsize`) |

**Non-goals for v1:**

* exFAT, NTFS, FAT12/FAT16 mount paths.
* Subdirectories, path parsing, directory creation/removal.
* Long filename creation.
* Journaling or power-fail atomicity beyond a conservative write order.
* Replacing the config-flash slice filesystem. The two coexist; the SD words
  get distinct names (`sd-init`, `sd-dir`, …) so `dir` keeps meaning
  "config-flash slices".

## 1. Why FAT32 is the smallest correct choice

A 16 GB SDHC card cannot be a single FAT16 volume: FAT16 tops out at 2 GB
with 32K clusters. FAT12 tops out far below that. Both "simpler" options
would either waste most of the card or need a partition scheme the user does
not want.

FAT32 is also not the larger implementation here. Every FAT variant on a
16 GB card needs 32-bit sector numbers and 32-bit file sizes. Once those
exist, FAT32's cluster arithmetic is *more* shift-friendly than FAT16's
fixed 64 KB cluster limit, and it is the format the card already has.

FAT12 would only be easier on a small partition, which is not the target.

## 2. Where the code lives

Three layers, all inside the BDOS chapter:

| Layer | Responsibility |
|---|---|
| **Block layer** | SD initialisation and single-sector transfer, ported from `screens/flash/sd.fth`: CMD0, CMD8, CMD55/ACMD41, CMD58, CMD16, CMD17 and CMD24, with token and busy polling. The protocol is proven on hardware; port it rather than redesign it. Fix the sector-number width to 32 bits. |
| **FAT32 core** | MBR-or-superfloppy mount, BPB parse, `log2(SecPerClus)`, FAT reads/writes, cluster-chain walk/allocate/free, root-directory 8.3 scan/create/delete, FSInfo update. |
| **BDOS function API** | New function codes appended to the chapter's jump table, called through the normal `R0/R1/R4 → R0/R1` far-call ABI. |

A separate `screens/flash/sd.fth` remains, but only as thin Forth wrappers
over the new BDOS calls. Nothing in Forth touches `0xF0080` directly any
more.

The current driver's protocol words (`sd-cmd`, `sd-arg`, `sd-bytes`,
`sd-poll`, `sd-init`, `sd-read`, `sd-write` at `screens/flash/sd.fth:25-89`)
move into assembler. The Forth-facing words `block`, `save-block` and
`include` (`screens/flash/sd.fth:91-114`) keep their names and semantics.

## 3. Prerequisite: the BDOS chapter must grow past one slice

This is the load-bearing structural change and must land first.

Current state:

* `bd` (`screens/flash/essentials.fth:126-140`) reads only the **first**
  `bdos` slice and copies at most **2040 words**
  (`dup 3 cells + @ 2040 min`, line 137). It never follows the link chain.
* `scripts/make_slices.mjs` already emits continuation slices with a link
  chain: `binarySlices` at `scripts/make_slices.mjs:149`, payload per slice
  `SLICE_PAYLOAD = 2040` at line 32. The producer is ready; the consumer is
  not.
* `js/deep16_d16d_image.js:25` has a hard staging guard
  `BDOS_IMAGE_WORDS = 0x71D` (1821 words), and four boot-staged windows at
  `js/deep16_d16d_image.js:30`.

**Work:**

1. Extend `bd` to walk the `bdos` slice link chain. Copy each slice's payload
   from `slice-buf + 8` into `CS:0x4000` at the running destination offset.
   The first slice's binary header (magic `0xD16B`, version, entry, word
   count, load segment) stays header-only; continuation slices are raw
   payload. Preserve the existing `bd-sec` save/re-read of the interpreter's
   source slice across the whole chain, exactly as `bd-keep` does today.
2. Raise `BDOS_IMAGE_WORDS` to the new chapter bound, or replace the constant
   with a computed check.
3. Keep the four boot-staged windows pinned. The staged core is built by
   masking every jump-table entry except version (0) and read-slice (11) to
   `bdos_unknown` (`js/deep16_d16d_image.js`, `bdosCore`). New FAT function
   codes are therefore automatically "unknown" until `bd` runs — which is
   correct.
4. Add a regression test with a deliberately large BDOS chapter, and update
   `tests/slices-binary.test.js` / `tests/d16d-image.test.js` size and
   window expectations.

Jump-table growth is safe if the new `.word` entries are appended before the
first pinned `.org` (`asm/bdos_block.asm:611`, `.org 0x01ED`), which has
ample room. FAT handlers go in a fresh `.org` block above the current top, so
the pinned handler offsets (`0x01E0`, `0x0588`, `0x06D2`) do not move. If a
future change does move them, `BDOS_STAGE_WINDOWS` must be updated with it.

## 4. On-disk scope and mount rules

* **Partitioned card:** read LBA 0; if the `0xAA55` signature is present and
  partition 0 is type `0x0B` or `0x0C`, use its 32-bit start LBA.
* **Superfloppy:** otherwise treat LBA 0 as the FAT boot sector.
* **Validation:** `BytsPerSec == 512`, `SecPerClus` a power of two in
  `1..128`, `ReservedSecCnt >= 1`, `NumFATs >= 1`, `FATSz32 != 0`,
  `RootClus >= 2`, `TotSec32` consistent with the volume size.
* Compute and cache at mount: `FatStart`, `FirstDataSector`,
  `DataSectors`, `CountOfClusters`, `log2(SecPerClus)`, `RootClus`, the FAT
  copy count and the FSInfo sector (BPB offset `0x30`, usually 1).
* **Cluster limit:** `CountOfClusters` must be below `0x0FFFFFF5`; otherwise
  refuse the mount rather than corrupt the volume.
* Mount failure is a clean BDOS error, never a partial mount.

## 5. Arithmetic and 32-bit helpers

The nano core has no iterative divider; `DIV`/`DIV32` trap to the ILL
handler and are slow. The FAT path must not use them.

FAT32 is shift-friendly:

| Operation | Implementation |
|---|---|
| byte offset → sector | `>> 9` |
| sector → byte offset | `<< 9` |
| FAT entry index → sector | `clust >> 7` (128 entries per 512-byte sector) |
| FAT entry offset in sector | `(clust & 127) << 2` |
| cluster byte size | `SecPerClus << 9` |
| byte offset → cluster index | `>> (9 + log2(SecPerClus))` |
| offset inside cluster | `& (clusterBytes - 1)` |
| cluster → first sector | `FirstDataSector + (clust - 2) << log2(SecPerClus)` |

Needed helpers, written once and unit-tested through the BDOS:

* 32-bit add/subtract (register pairs or two cells),
* 32-bit shift left by one,
* 32-bit compare,
* 32-bit add of a 16-bit value,
* 32-bit multiply by 4 (two shifts) and by 512 (shift by 9),
* 32-bit divide by a power of two (shift),
* 32-bit add with carry for cluster-chain arithmetic.

File sizes and cluster numbers are stored as 32-bit pairs. Directory entry
cluster fields are the FAT32 split 16-bit hi/lo pair (`+20` and `+26`) and
must be recombined and re-split on write.

## 6. Buffers, segments and state

* BDOS switches `DS` to `0x1000` and uses the reserved
  **`0x0000..0x1FFF`** window (`HARDWARE.md:296`) for FAT sector buffers and
  scratch. This window is already declared "SD block/sector buffers, still
  unused".
* The caller's buffer is addressed through `ES`, which BDOS saves and
  restores like the slice code does.
* The current sector, FAT sector, directory sector and their dirty flags are
  BDOS CS cells.
* The open-file state (start cluster, current cluster, byte offset, size,
  directory entry sector/offset, mode) lives in a small CS table laid out so
  a multi-handle table can replace a single handle later without changing
  the ABI.
* Forth's `sd-buf` (`screens/flash/sd.fth:4`) stays in the dictionary for
  `block` and `include`. It does not collide with the BDOS window: it sits at
  a dictionary offset, not at `0x0000..0x1FFF`. A later cleanup may shrink it
  or move it into the reserved window, but that is not required for v1.

## 7. BDOS API

New codes are appended after 29 and `BDOS_FN_COUNT`
(`asm/bdos_block.asm:27`) is raised accordingly. The existing ABI is kept:
`R0 = function`, `R1 = argument`, `R4 = second argument`,
`R10:R11 = return CS:PC`, result in `R0`/`R1`; DS/SS/ES preserved.

Arguments that do not fit in two 16-bit registers (32-bit LBAs, or
`addr + len + handle`) use a small request block in the caller's DS, pointed
to by `R1` — the same style as the existing `bdos-slice` wrapper.

```text
30  sd-init        ( -- status )                         card init, SDHC/SDSC
31  sd-sec-read    R1 = req{lo, hi, dst}   ( -- status ) 32-bit LBA, 512 B -> ES:dst
32  sd-sec-write   R1 = req{lo, hi, src}   ( -- status ) 512 B from ES:src
33  fat-mount      ( -- status )
34  fat-open       R1 = nameZ, R4 = mode   ( -- handle | err )
35  fat-read       R1 = req{handle, dst, len}   ( -- n | err )
36  fat-write      R1 = req{handle, src, len}   ( -- n | err )
37  fat-close      R1 = handle             ( -- status )
38  fat-delete     R1 = nameZ              ( -- status )
39  fat-find       R1 = req{nameZ|0, state} ( -- status )  fill one dir entry
```

`fat-find` covers "list the root" (name pointer 0 means next entry) and
"look up a name" in one primitive; the Forth surface can expose `sd-dir` and
a lookup word on top of it. The directory iterator state is a BDOS CS block
(cluster, sector, index), so a listing survives between calls.

**v1 has one open file at a time.** The state is a single handle; the layout
leaves room for a table later. This keeps the code small and is enough for
save/load/list/delete.

**Error codes** (`R0 = 0xFFFF`, `R1 = code`) are added for: no card,
init/timeout, not mounted, unsupported layout/BPB, invalid name, not found,
exists / directory full, disk full, bad cluster chain, read-only. They are
documented in `FORTH.md` next to the existing BDOS errors.

## 8. Forth surface

Names avoid colliding with the config-flash `dir`:

```forth
sd-init   ( -- n )                 \ 0 ready, else the stage that failed
fat-mount ( -- n )                 \ mount the full-card FAT32 root
sd-dir    ( -- )                   \ list root 8.3 names and sizes
sfind     ( addr len out -- r0 )   \ 0 found, 1 missing, -1 error
snext     ( out -- r0 )            \ next root entry (sd-dir's iterator)
sopen     ( addr len mode -- h )   \ mode 0 read, 1 overwrite/create
sread     ( h dst len -- n )       \ bytes read or -1
swrite    ( h src len -- n )       \ bytes written or -1
sclose    ( h -- n )
sdel      ( addr len -- n )
```

Compatibility is kept exactly:

* `block ( n -- a )` returns the sector buffer as today.
* `save-block ( -- n )` writes it back.
* `include ( first count -- )` still reads `count` raw 512-byte sectors and
  interprets them as one source file.

Internally `block`/`save-block` call BDOS 31/32. The 16-bit sector convention
of `block` stays for compatibility (sectors `0..65535`); the FAT layer uses
32-bit sector numbers directly.

Whole-file convenience words (e.g. read a file into a buffer, save a buffer
as a named file) are easy once the handle API exists, but they pick buffer
conventions. They are a **separate open decision** (see §12).

## 9. FAT32 behaviour

### 9.1 Root directory

* Root is a cluster chain starting at `RootClus`; never assume a fixed root
  region.
* An entry is 32 bytes: name[11], attr@11, cluster-hi@20, cluster-lo@26,
  size@28.
* Skip `0x00` (end of directory), `0xE5` (deleted), attr `0x0F` (LFN) and
  attr `0x08` (volume label) when listing.
* Listing formats the 11-byte name by trimming trailing spaces and inserting
  `.` between the 8-byte base and 3-byte extension.

### 9.2 Create / overwrite

* Find an existing 8.3 entry; if present and the mode truncates, free its
  chain and reuse the entry.
* If absent, find a free slot: the first `0xE5`, or the first `0x00` (which
  ends the scan). If the root chain has no free slot, allocate a new root
  cluster and link it.
* Write the entry with the first cluster allocated (or 0 and allocate on the
  first write), size 0.
* Extend the chain cluster by cluster as data is appended; update the entry's
  32-bit size.
* Write order: data sectors, FAT copy 1, FAT copy 2, directory entry, FSInfo.
  This is a conservative order, not journaling.

### 9.3 Delete

* Find the entry; mark it `0xE5`.
* Mark any immediately preceding `0x0F` LFN slots `0xE5` as well.
* Walk the chain and zero the entry in **both** FAT copies.
* Update FSInfo.

### 9.4 FSInfo

* Use the sector named by BPB offset `0x30` if the signatures are valid:
  lead `0x41615252`, struct `0x61417272`, trail `0xAA55`.
* `0x1E8` = free cluster count, `0x1EC` = next free cluster.
* Invalid FSInfo must not block mount; fall back to scanning the FAT for a
  free entry.

### 9.5 8.3 names

Normalise to uppercase, space-pad to 11 bytes, reject empty names and
characters FAT forbids. No alias generation, no LFN writes.

## 10. Testing

This is where a FAT driver lives or dies, so the image is not hand-rolled in
the test file.

1. **Fixture.** Commit a small FAT32 image, e.g. `tests/fixtures/fat32.img`:
   64 MB, 512-byte sectors, 1 sector/cluster (well above FAT32's 65,525
   cluster minimum). Build it once with
   `mkfs.fat -F 32 -s 1 -S 512`, add a few 8.3 files (loop mount or
   `mtools`), then commit it. `mkfs.fat` and `fsck.fat` are available in the
   development environment.
2. **Simulator.** Extend `SdCard` (`js/deep16_simulator.js:9`) with
   `loadImage(bytes | ArrayBuffer)` and `snapshot()` so tests can drop the
   fixture in and read the mutated image back out sector by sector. Keep the
   existing sparse `Map` for the current raw-sector tests, or back it with a
   `Uint8Array` when an image is loaded.
3. **BDOS tests** in `tests/bdos.test.js`: mount with no card and with a bad
   BPB (clean errors), mount the fixture, list root, look up a name, read a
   whole file, read in chunks across a cluster boundary, create, overwrite,
   append across a cluster boundary, delete, FSInfo sanity.
4. **fsck validation.** After the mutating tests, `snapshot()` the card and
   run `fsck.fat -n` on the result in a dev-only check (e.g.
   `npm run check:fat`). This catches FAT-copy and FSInfo mistakes the
   driver's own assertions cannot.
5. **Existing regression.** The SD cases in `tests/segmented.test.js`
   (`sd-init`, sector write/read, `block`, `save-block`, the seven-sector
   `include` test at lines ~806–860) must pass through the new wrappers.
6. **Forth smoke.** In the segmented harness: `sd-init fat-mount sd-dir`,
   then create / write / read / delete through the Forth words.
7. **Hardware.** On the Tang Nano 9K: mount a PC-formatted 16 GB card, list
   and read a known file, save a new file, delete it, and verify both on the
   PC.

## 11. Phases

| Phase | Work | Exit criterion |
|---|---|---|
| **0** | Multi-slice `bd` loader; raise `BDOS_IMAGE_WORDS`; regression test | A >2040-word BDOS chapter loads correctly and all existing tests pass |
| **1** | SD block layer into BDOS (`sd-init`, `sd-sec-read`, `sd-sec-write`); rewrite `sd.fth` as wrappers; keep `block`/`save-block`/`include` | Existing SD and `include` tests pass against the BDOS-backed driver |
| **2** | 32-bit helpers; FAT32 mount + root listing (read-only); fixture and `SdCard.loadImage` | `fat-mount` and `sd-dir` work on the fixture |
| **3** | Open + chunked read, cluster-chain walk, directory lookup | Whole-file and cross-cluster reads match the fixture |
| **4** | Create / overwrite / extend / delete; FAT copies; FSInfo; `snapshot` + `fsck` | `fsck.fat` is clean after every mutation test |
| **5** | Forth surface, docs (`FORTH.md`, `HARDWARE.md`), optional convenience words | On-board save/load/delete round-trip |

## 12. Open decisions and risks

**Open decision — Forth surface:** the handle API above is the primitive.
Do you also want whole-file convenience words in v1 (read a named file into a
buffer, save a buffer as a named file)? They are cheap once the handle API
exists but pick buffer conventions, so they are deferred unless requested.
`block`/`include` are kept exactly as they are either way.

**Risks:**

* **Chapter growth:** touching the boot-staged core, jump table and image
  bookkeeping. Phase 0 isolates it; pinned `.org`s keep the staged windows
  valid.
* **32-bit correctness:** FAT32 cluster numbers, FAT offsets and file sizes
  are 32-bit, and the old SD driver's 16-bit LBA path is already a bug on
  large cards. The new block layer must be 32-bit end to end.
* **No hardware divider:** every FAT calculation must stay shifts and masks;
  the `DIV` trap is slow and runs in kernel context.
* **Atomicity:** no journaling. Power loss during a write can corrupt FAT;
  the write order reduces the window but does not eliminate it.
* **Card layout surprises:** exFAT, a missing MBR, or an unusual cluster size
  must produce a clean mount error, never corruption.
* **The pasted AI chat** ("smallest portable FAT implementation in Forth")
  is inspiration only. It assumes 16-bit LBAs and 16-bit file sizes and has
  argument-order/stack problems in `SD-CMD`, `HW-READ` and the SDSC
  byte-addressing path. Do not port it.

## 13. File reference map

| File | Relevance |
|---|---|
| `screens/flash/sd.fth` | Current Forth SD protocol and raw block layer; replaced by BDOS wrappers |
| `asm/bdos_block.asm` | BDOS chapter, jump table (`:21`, `:48`), `BDOS_FN_COUNT` (`:27`), SPI and slice helpers; new FAT code goes here |
| `asm/forth_nano.asm` | BDOS ABI documentation, far-call stubs, Forth wrappers, header entries |
| `screens/flash/essentials.fth` | `bd` full-BDOS loader (`:126-140`), slice words, SPI wrappers |
| `scripts/make_slices.mjs` | `SLICE_PAYLOAD` (`:32`), `binarySlices` (`:149`); already emits linked continuation slices |
| `js/deep16_d16d_image.js` | `BDOS_IMAGE_WORDS` (`:25`), boot-staged windows (`:30`), `bdosCore` |
| `scripts/make_image.mjs` | Chapter assembly and image validation |
| `js/deep16_simulator.js` | `SdCard` byte-level model (`:9`) to extend with image load/snapshot |
| `tests/bdos.test.js` | Direct BDOS harness; home of the FAT tests |
| `tests/segmented.test.js` | Booted SD driver and `include` tests (`:806+`) |
| `tests/slices-binary.test.js`, `tests/d16d-image.test.js` | BDOS slice and boot-window expectations |
| `MEMLAYOUT.md`, `HARDWARE.md` | Segments; reserved `0x0000..0x1FFF` SD buffer window (`HARDWARE.md:296`) |
| `FORTH.md` | BDOS function list and slice filesystem semantics; new error codes go here |
