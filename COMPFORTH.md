# COMPFORTH — precompiled DeepForth dictionaries in flash

Status: **phases 1–3 implemented, plus the util, Asm and Lila module deltas.** A
host-generated `boot-dict` snapshot ships in `artifacts/image/slices.bin`; the
boot tries it and falls back to the source slices on any mismatch. The same
build writes `util-dict`, `asm-dict` and `lila-dict` as deltas above the boot
base; `dict-copy` streams a continuation slice straight into the dictionary,
and `load-dict` stages the first slice in `slice-buf` so a delta can start above
`snapshot-base`. `save-dict` captures the running dictionary as a new profile
chain. The simulator boots the shipped image in ~9.1 M steps against ~14.5 M
from source. Graphics and SD deltas remain deferred. Measurements below are
from the plan; see §12 for the implemented numbers and the corrections to this
design.

Goal: compile a body of Forth once, keep the compiled dictionary in the config
flash, and load it on later boots (or on demand) without re-running the
compiler.

Short answer: **store a fixed-address, append-only snapshot of the dictionary as
a new `DICT` slice type, load it with a small resident loader, and guard it with
the image build id, dictionary base/limit, expected `here`, expected wordlist
head and a data check (CRC-16 by default). Fall back to the source slices on
any mismatch.** Generate release snapshots at build time in the JS simulator,
and capture profiles on the board with `save-dict`. Do not start with a
relocatable object format.

---

## 1. What loading costs today

The board boots with `forth/boot.fth`: the baked script compiles the loader
words, then `1 screen` loads `forth/start.fth`, then `need` loads
`screens/flash/essentials.fth` and `screens/flash/edit.fth` from source slices.
Each `screen` reads one 4 KB slice at a time and `evaluate`s one source line at
a time; the compiler runs for every definition on every boot.

Measured with the D16SEG scatter and the current slice image:

| Point | Simulator steps | `here` | Dictionary words |
|---|---:|---:|---:|
| Kernel banner | 25,656 | `0x3FC3` | 0 |
| After `1 screen` (boot words + `start`) | 1,144,879 | `0x4E08` | 3,653 |
| After `s" essentials" need` | 4,505,880 | `0x573D` | 6,010 |
| After `s" edit" need` | 9,289,830 | `0x6B4A` | 11,143 |
| Prompt | **9,861,373** | `0x6B4A` | 11,143 |

Dictionary facts for the same build:

| Item | Value |
|---|---|
| Dictionary base (`dict_base_var` / `dict_free`) | `0x3FC3` |
| Dictionary limit (`dict_limit_var`) | `0xEF80` |
| Capacity | 44,989 words |
| Free after boot | 33,846 words |
| Built-in headers | `0xFB80..0xFFB7` |
| Flash slice area | `0x200000`, 512 × 4 KB slices |
| Current slice image | 75 slices / 307,200 bytes |

Module loads on top of that prompt:

| Module | Steps | Words added |
|---|---:|---:|
| `graphics` | 1,732,701 | 946 |
| `sd-card` | 2,308,733 | 7,129 |
| `lila` | 6,953,653 | 9,221 (indicative; the harness’s `f.` error means the float setup was incomplete) |

The raw flash read is much cheaper than the compiler:

| Operation | Steps |
|---|---:|
| `cf-burst` a 4 KB sector | 86,143 |
| `bdos-slice` a 4 KB slice | 137,306 |
| `cf-burst` + `move` 2,022 words | 120,231 |
| Forth `crc-block` over 2,022 cells | 4,737,867 |
| Forth word-wise Fletcher-style check over 7,490 words | 58,942 |

A 4-slice dictionary copy costs about 0.48 M steps, against 8.1 M steps to
compile `essentials` + `edit`. The CRC row is the warning: a pure Forth CRC
costs more than the boot it is meant to accelerate, so the data guard needs a
kernel primitive or a cheaper word checksum (see §4.2). The word-wise check is
cheap enough: 59 K steps covers the whole 7,490-word baseline.

---

## 2. Why a snapshot must stay at the same addresses

The dictionary is not a bytecode file with a relocation table. Compiled threads
contain absolute addresses:

- A colon word’s CFA calls a kernel xt; the thread holds that xt directly.
- `do` compiles `LIT <absolute exit address>`; `loop` patches that cell.
- `does>` stores an absolute thread pointer in the created word’s data field.
- `LIT` holds the absolute address of strings, variables, `allot` buffers and
  other data. The compiler cannot tell a data address from a numeric literal.
- Branches (`branch`, `zbranch`) are relative, but that is the exception.
- `MARKER` stores the dictionary pointer and the wordlist head cell address.
- Headers store the previous header link, flags/length, name bytes, NUL and CFA.

Moving a compiled dictionary therefore requires knowing which cells are
addresses and which are numbers. Blind relocation would corrupt strings,
literal numbers and data cells. That makes “relocatable object format” a
compiler project, not a loader project.

Other state that must be restored or replayed:

- `dp_var` (`here`), `dict_base_var`, `dict_limit_var`.
- The wordlist head (today `forth_wl` through `current` and `search_order`).
- The kernel header cache (`cache_clear`); the loader needs a new `cache-clear`
  word to reach it from Forth.
- `state` must be interpret (0); no definition may be open.
- Top-level effects of a source file are not dictionary bytes. In particular,
  `screens/flash/edit.fth` currently ends with `boot.msg` and `bd`; `bd` loads
  the full BDOS chapter and patches the far stubs, and `boot.msg` prints the
  memory banner. A snapshot that only restores words would skip both.
- `screens/flash/sd.fth` initialises `sd-clk` and `blk` at top level; those are
  dictionary cells, so a snapshot captures them. `essentials` runs
  `spi-install` / `row-install`, which only define fallback words on older
  kernels; those definitions are captured too.

The safest unit is therefore a **fixed-address append of raw dictionary
cells**, plus an optional init word for top-level effects.

---

## 3. Options

| Option | Load cost | Portability | Effort | Verdict |
|---|---|---|---|---|
| Keep compiling source slices | 100% (today) | Full | None | Keep as fallback and source of truth |
| Tokenize / pre-parse the source | Maybe 2–3× faster | Full | Medium | Still compiles and allocates; not enough |
| Fixed-address dictionary snapshot | ~4–15× faster | Same kernel/image only | Low–medium | **Recommended** |
| Relocatable object format | Fast, but needs fixups | Any image | High | Defer until the compiler can emit relocation metadata |
| Whole-RAM / whole-image snapshot | Fast | Same image only | Medium | Larger, more brittle, no extra benefit |
| Compressed snapshot | Fewer flash reads | Same image only | Medium | Saves space, adds decode; defer |

The fixed-address snapshot wins because it matches how the dictionary already
works. The new type makes the format explicit and leaves source slices as the
portable, debuggable path.

---

## 4. Recommended format: the `DICT` slice

### 4.1 Slice type and chain

Add `DICT = 0x0D` to `TYPES` in `scripts/make_slices.mjs` (the current table
ends at `SCREEN = 0x0C`). A snapshot is a normal linked slice chain:

- first slice: type `DICT`, name e.g. `boot-dict`, `gfx-dict`, `sd-dict`
  (12 characters maximum);
- continuation slices: type `EMPTY`, magic 5, linked, exactly like source and
  binary continuations;
- directory entry: type `DICT`, first slice index, 12-character name.

No flash-layout change is needed. Snapshots live in the existing slice area at
`0x200000`, are found by `slice-find`, and are read with the existing
`cf-burst` / `bdos-slice` machinery. The 512-slice budget is ample: a 4-slice
boot snapshot plus four module snapshots is about 20 slices.

### 4.2 First-slice metadata

The first slice has 8 header cells and 2,040 payload cells. Payload cell 0 is
metadata cell 0. A proposed version-1 layout:

| Cell | Field | Meaning |
|---:|---|---|
| 0 | magic | `0xD1C7` |
| 1 | version | `1` |
| 2 | kind | `0` append; `1` replace (reserved, needs a kernel loader) |
| 3 | flags | bit 0: `init_xt` is present; bit 1: adopt it into `snapshot-init`; other bits reserved |
| 4 | `dict_base` | expected `dict_base_var` |
| 5 | `start_here` | expected `dp_var` before the load |
| 6 | `end_here` | `dp_var` after the load |
| 7 | `word_count` | `end_here - start_here` |
| 8 | `prior_head` | wordlist head value before the snapshot |
| 9 | `head_cell` | address of the wordlist head cell (today `forth_wl`) |
| 10 | `head_value` | wordlist head value after the snapshot |
| 11 | `build_lo` | low 16 bits of the image build id |
| 12 | `build_hi` | high 16 bits |
| 13 | `dict_limit` | expected `dict_limit_var` |
| 14 | `init_xt` | 0, or an xt to run after a successful restore |
| 15 | `data_crc` | CRC-16/CCITT-FALSE over `[start_here, end_here)` |
| 16 | `meta_crc` | CRC-16/CCITT-FALSE over cells 0..15 |
| 17 | reserved | 0 |

Relative to `slice-buf`, metadata cell `i` is at `slice-buf + 8 + i`: cells 0..7
are the slice header, and the payload starts at cell 8. Data starts at metadata
cell 18 (`slice-buf + 26`). The first slice carries `min(2022, word_count)`
words; each continuation carries up to 2,040 words from `slice-buf + 8`. The
loader derives the expected slice count from `word_count` and verifies the chain
ends at `0xFFFF` exactly when the data is exhausted.

Use the existing CRC definition in `scripts/make_image.mjs`
(`crc16Bytes()` / `crc16()`: CRC-16/CCITT-FALSE, poly `0x1021`, init `0xFFFF`,
little-endian bytes). `data_crc` is the CRC of the words exactly as stored in
the dictionary; `meta_crc` protects the metadata from corruption before any
write.

Do **not** implement the data guard as a pure Forth bit loop. The existing
`crc-block` in `screens/flash/edit.fth` measures 4,737,867 steps for 2,022
cells (low bytes only), which would dominate the load. Note that it is an
XMODEM CRC (init 0, check value `0x31C3`), not the host’s CCITT-FALSE CRC; the
names and test vectors must not be mixed. Phase 1 must either add a kernel
`crc-words` primitive (table-driven, both bytes of each cell, init `0xFFFF`)
or use a word-wise Fletcher-style check computed in Forth (measured 58,942
steps for 7,490 words with 16-bit wrapping sums); the metadata is only 32
bytes, so it can use the same primitive cheaply. If the Fletcher-style check is
chosen, call the fields `data_check`/`meta_check` and bump the version; do not
label a non-CRC as CRC. Whichever wins, host and kernel must share the exact
algorithm and a `"123456789"` test vector (`0x29B1` for CCITT-FALSE).

### 4.3 Guards

Before a single destination word is trusted, `load-dict` checks:

1. slice exists, type is `DICT`, magic/version/kind are supported;
2. `meta_crc` matches (over cells 0..15);
3. `build_lo/build_hi` match `image-id` (see §5.3);
4. `dict_base == dict-base` and `dict_limit == here unused +` (these read the
   same cells as `dict_base_var`/`dict_limit_var`);
5. `head_cell == current-head`, `search-order @ == head_cell`, and
   `search-order 1 cells + @ == 0` (v1 is FORTH-only; `current-head` returns
   `current @`, the head-cell address, and `search-order` returns
   `search_order`);
6. `start_here == here` (the current `dp_var`);
7. `prior_head == [head_cell]` (the current wordlist head);
8. `word_count != 0`, `end_here == start_here + word_count` with no 16-bit
   wrap, and `end_here <= dict_limit`;
9. `head_value` is inside `[start_here, end_here)` and `init_xt` is zero or
   inside `[dict_base, end_here)`;
10. every continuation is `EMPTY`/magic 5, every link is `< 512`, and the chain
    length matches `word_count` and ends at `0xFFFF` exactly when the data is
    exhausted;
11. after the copy, `data_crc` matches. On failure, `dp_var` and the wordlist
    head are left unchanged, the kernel header cache is cleared, and the loader
    returns false.

A missing slice is silent (so a board with only source slices still boots). A
present but incompatible/corrupt slice prints one line, then falls back. A
pre-copy failure writes nothing; a post-copy data-guard failure leaves garbage
above the unchanged `here`, which the source loader overwrites as it compiles.

### 4.4 Append-only, and why

All snapshots in v1 start at or above `snapshot-base`. Define it at the end of
`forth/start.fth` so its value is the post-start `here`:

```forth
variable snapshot-init 0 ,
variable snapshot-prior-head
variable snapshot-base
here snapshot-base !
current-head @ snapshot-prior-head !
```

`snapshot-base @` is then the first free cell above every start word; the
variables themselves, the loader words, the boot words and `slice-buf` are all
below it. The copy never overwrites the code that is running or the bounce
buffer it reads through.

`snapshot-base` must be a variable, not `here constant snapshot-base`: a
constant defined at `here` stores the value *before* its own header and leaves
that header at the snapshot start, so `start_here == here` would fail on the
next boot.

The natural candidates are:

- **baseline** (`boot-dict`): `start_here = snapshot-base @`, content is the
  result of `essentials` + `edit`. Replaces about 8.1 M compile steps with a
  4-slice copy.
- **module delta** (`gfx-dict`, `sd-dict`, `lila-dict`): `start_here` is
  the post-boot `here`; content is the module’s definitions and data. The
  `start_here`/`prior_head` guards mean a delta only applies to the state it
  was captured from; otherwise the caller loads the source.

A **whole-dictionary** snapshot starting at `dict_free` would also overwrite
`slice-buf`, the boot words and the loader. That is reserved (`kind = 1`) for a
future loader that runs entirely from kernel code and uses a bounce buffer
outside the dictionary. It is not v1.

`MARKER` can rewind `dp` and the wordlist head, but it does not undo hardware
state or reloaded chapters. It can be used by a caller to return to a known
state before trying a different delta, but it is not part of the format.

### 4.5 Init hook

`init_xt` is necessary for the boot baseline because `edit.fth`’s top-level
`boot.msg` + `bd` are not dictionary bytes. Proposed arrangement:

- `forth/start.fth` defines `variable snapshot-init 0 ,` and the
  `snapshot-prior-head`/`snapshot-base` variables from §4.4 at the end of the
  file.
- `screens/flash/essentials.fth`, after `bd`, defines:
  ```forth
  : boot-finish ( -- ) boot.msg bd ;
  ' boot-finish snapshot-init !
  ```
  (`bd` is defined above it in the same file; `boot.msg` is in `start.fth`.)
- `screens/flash/edit.fth` ends with `boot-finish` instead of `boot.msg` and
  `bd`.
- The host generator reads `snapshot-init` at the capture point (after
  `essentials` + `edit`, plus any modules) and stores it as `init_xt` (flags
  bits 0 and 1 set).
- `load-dict` publishes `dp`, the head and clears the cache, then `execute`s
  `init_xt` if flags bit 0 is set. On a successful baseline restore it also
  stores `init_xt` in `snapshot-init` when flags bit 1 is set, so a later
  `save-dict` profile keeps the boot hook; module deltas leave it alone.

The init word must not define words or `allot`; otherwise `end_here` would be
stale. `boot-finish` only prints and loads the BDOS chapter, so it satisfies
that rule. Modules with top-level hardware side effects must either be captured
in dictionary cells (as `sd.fth` is) or supply their own init word; modules that
only define words use `init_xt = 0`.

### 4.6 Loader algorithm

`load-dict ( a u -- f )` is a colon word in `forth/start.fth`:

1. `slice-find` the name. Missing → return 0 quietly.
2. Read the first slice into `slice-buf` with `cf-burst` (raw sector
   `512 + n`; `cf-burst` is ~86 K steps, faster than `bdos-slice`’s ~137 K).
   `cf-burst` is the raw SPI primitive and takes a flash sector; `bdos-slice`
   takes a 0..511 slice index and is the fallback on builds without the
   hookup. Validate metadata and guards.
3. Copy the first slice’s payload from `slice-buf + 26` (8 header + 18
   metadata) to `start_here`, then follow `slice-link`; for each continuation,
   read it into `slice-buf`, validate, and `move` from `slice-buf + 8`.
4. Accumulate `data_crc` over the copied words with the kernel `crc-words`
   primitive (or the Fletcher-style loop). If it differs, clear the cache, print
   `dict: check`, and return 0 with `dp`/head untouched.
5. Publish `dp_var = end_here`, `[head_cell] = head_value`, clear the header
   cache with the new `cache-clear` word, store `init_xt` in `snapshot-init`
   when flags bit 1 is set, run `init_xt`, and return true.

The guards can be expressed with existing and new Forth words: `dict-base` is
the constant from `start.fth`, `here unused +` is the current dictionary limit,
`current-head` returns `current @`, and `search-order` returns the
`search_order` array. No separate `dict-limit` getter is needed.

`move` is the kernel’s native copy (`( src dst u -- )`). The destination is
always above `slice-buf`, so there is no overlap. `cf-burst` saves LR in its own
scratch cell, does not touch R5/R6, and its `LINK`/`JMP LR` subroutine calls
balance, so it can be called inside the slice loop without disturbing the
caller’s return stack or the interpreter state.

The implemented `dict-copy` is a Forth word in `screens/flash/dict.fth`, not a
kernel primitive: it calls the existing `cf-burst` to stream the SPI payload
straight into DS. The first slice is staged in `slice-buf`, and its 2,022 data
words are moved to `start_here` after the guards, so a module delta can start
above `snapshot-base`; a continuation bursts to `dest-8`, saving and restoring
the eight cells of the previous slice it overwrites. The data guard is still
the Forth `dict-sum` pair; folding it into the copy was not needed.

---

## 5. Build and boot integration

### 5.1 Host generator

Add `scripts/make_dicts.mjs` (or an orchestrated `build_slices.mjs`) that:

1. builds the source slices with a provisional directory (source entries only);
2. builds the exact board image with `buildImage()` and reads its `build` id;
3. scatters the image as `tests/segmented.test.js` does
   (`Deep16D16DImage.assembleNano()` + `scatterD16SEG()`), stages the BDOS core
   and system chapter, and boots until the prompt;
4. records `snapshot-base @`, `here`, the head cell and head value after
   `1 screen` (baseline start) and after the final prompt (baseline end), then
   optionally after each module load. Read `snapshot-base`/`snapshot-init`
   from the simulator’s DS, do not hard-code `0x4E08`;
5. captures the dictionary words, computes the metadata/data guards, and builds
   the `DICT` slice arrays;
6. appends them to the slice image, rebuilds the directory with their entries,
   and writes `slices.bin` plus a manifest (names, first/count, start/end,
   build id, CRC).

The source object indices do not change when dict slices are appended, so the
provisional directory can be used to run the boot; only the final directory
needs the dict entries. The generator should be deterministic: run it twice
and assert identical bytes. `make_image` and `make_slices` must use the same
defines (`D16NANO=1 D16SEG=1 D16D=1`, which also sets `D16BOARD`); that is the
set `buildSlices` already hard-codes when it assembles `bdos_block.asm`.

This is a build-time cache, not a second source of truth: the source slices
remain the canonical artifacts, and the builder regenerates snapshots whenever
the kernel, `start.fth`, `essentials.fth`, `edit.fth` or a module changes.

### 5.2 Boot script

`boot.fth` is baked by `scripts/embed_forth.mjs`; edit the source and regenerate
(`--check` is already pinned by `tests/nano-boot.test.js`). Proposed change:

```forth
1 screen
s" dict" need
boot-dict
s" essentials" need s" sd-base" need
boot-once 0 boot-loaded !
boot-menu
u
be
```

- `boot-dict` tries `s" boot-dict" load-dict`; on success it sets
  `boot-loaded` to `-1` (the init hook already printed the banner and loaded
  BDOS).
- `need` is guarded with `boot-loaded @ if 2drop exit then`, so the two source
  lines become no-ops after a successful snapshot.
- After the two lines, `0 boot-loaded !` restores normal `need` behavior.
- If the snapshot is missing or invalid, `boot-loaded` stays 0 and the original
  source path runs unchanged.
- `boot-menu` asks the question; `u` then loads the small `bx` helper for the
  Forth choices, and `be` runs at the boot-script level where the DICT loader
  is safe. `be` loads `util-dict` (or the `utilities`/`dev`/`sd-expansion`
  sources) and, for choice 1, `asm-dict` (or `s" asm" need`). `boot-modules`
  keeps the running-state bits so a saved prompt profile is not reloaded.

`boot-loaded` is a new cell in `forth/boot.fth`, defined before `need`.
`boot-dict`, `load-dict`, `snapshot-init` and the `snapshot-base` variable are
in `forth/start.fth`, below the cell that `snapshot-base @` points at.

### 5.3 Build id

The banner’s `b46fedb` is a hard-coded string, not the image hash; do not parse
it. Use the image manifest’s `build` (the 16-hex SHA-256 prefix computed in
`scripts/make_image.mjs`), taking the first 32 bits (`build.slice(0, 8)`).

Add a kernel cell `image_build_id` (two words) below `dict_free` so the header
relocation leaves it in place, and a small kernel word `image-id ( -- lo hi )`
that reads it. After `buildImage()` computes `build`, patch the two words at the
symbol before returning the image. The host
generator stores the same value in `build_lo/build_hi`; the loader compares
them. If `image-id` does not match (including an older image whose cell is
absent or zero), snapshots are rejected and the source path runs, which is the
desired slice-only-update behavior.

`scripts/make_image.mjs` already stamps the same 32-bit value in the flash
header (`words[4] = parseInt(build.slice(0, 8), 16)`); the DS cell makes it
reachable from Forth without a new BIOS call. Split the same value into
`build_lo = value & 0xFFFF` and `build_hi = value >>> 16`.

### 5.4 `dir` and type names

Add `13 of ." DICT   " endof` to `.slice-type` in
`screens/flash/essentials.fth`, and add `DICT: 0x0D` to `TYPES` in
`scripts/make_slices.mjs`. Snapshots show up in `dir` like any other object.
`slice-valid?` already accepts the magic-5 continuation slices.

### 5.5 On-device `save-dict` (phase 3, implemented)

A user-facing save is useful once the host path works:

```forth
s" myprof-dict" save-dict
```

The implemented semantics are a **profile**: capture `[snapshot-base @, here)`,
with `prior_head = snapshot-prior-head @`, `head_cell = snapshot-head-cell @`,
and `init_xt = snapshot-init @` (`boot-finish`). A profile saved after loading
dictionary-only modules can replace the boot baseline on the next boot. It is
append-only, so a profile can only be **loaded** when `here` equals its
`start_here` (for a full profile, right after `1 screen`); a board already past
that point must reboot or rewind (for example with a `MARKER`) before loading
it.

`save-dict` must run in the default FORTH vocabulary. A snapshot captured under
another `current` would link its first header to the FORTH head while setting
`head_cell` to the other wordlist; the loader’s guard 5 rejects such a snapshot
instead of corrupting the chain.

`snapshot-prior-head` is recorded at start time with the `marker` trick:
`marker snapshot-marker` leaves the prior head in its body, so
`' snapshot-marker 1 cells + @` is the head cell and `snapshot-head-cell @ @`
is the prior head (the marker's own xt). No new kernel word is needed. On
every boot, dict.fth re-establishes both cells, so a profile can use them
without storing them in the snapshot.

Profiles carry only the baseline `boot-finish`; a module delta that supplies its
own `init_xt` is not replayed by a profile unless its setup is captured in
dictionary cells. Keep module inits to state that is in the snapshot, or extend
the format with an init chain later.

Implementation notes:

- Allocate a new chain with `slice-alloc`/`slice-create`; fill each slice with
  the header + metadata/data; `slice-flush` each one; add the directory entry
  last. The old entry is removed after the new entry is in place, so a power
  loss before `dir-add` leaves the old snapshot bootable (a loss between
  `dir-add` and `dir-remove` leaves both, and `slice-find` still returns the
  old one).
- `save-dict` uses `snapshot-head-cell @` for `head_cell` and its value for
  `head_value`, and `snapshot-prior-head @` for `prior_head`; the `marker`
  trick above supplies both without a kernel word.
- The writer's state cells (`sd-*`, `sd-meta`) live in dict.fth below
  `snapshot-base`, so they are not part of the captured range. The data check
  is computed after `slice-name!` and before the copy; `dir-add` mutates
  `add-n`/`dir-tmp` only after the copy, so the checksum matches the cells the
  loader reads back.
- Flash writes are slow and wear-limited; save is explicit and reports the
  slice count. `dir-add`/`dir-remove` now scan the entries after the slice
  header (cell 8), so the directory's own `master` header is preserved.

Module deltas can stay host-generated. On-device deltas would need a recorded
“start” cell per module and the same top-level-effect audit.

---

## 6. Expected impact

Using the measured 120 K steps per slice (cf-burst + move) and the measured
boot split:

| Path | Today | Snapshot | Slices | Speed-up |
|---|---:|---:|---:|---:|
| Boot, post-`start` baseline | 9,861,373 | ~2.20 M (1.145 M pre-start + 0.48 M copy + 0.572 M banner/BDOS/prompt) | 4 | ~4.5× |
| Boot, whole dictionary | 9,861,373 | ~1.3 M (0.026 M entry + 0.72 M copy + 0.57 M init/banner) | 6 | ~7.5×, but needs a kernel-resident loader |
| `graphics` | 1,732,701 | ~0.12–0.14 M | 1 | ~12–14× |
| `sd-card` | 2,308,733 | ~0.48–0.52 M | 4 | ~4.5–4.8× |
| `lila` (indicative) | 6,953,653 | ~0.60–0.65 M | 5 | ~11× |

Slice counts use 2,022 data words in the first slice (18 metadata cells) and
2,040 in each continuation. The data guard is not included: a pure Forth CRC
would erase the gain (§4.2), so phase 1 must use a kernel CRC or the word-wise
Fletcher-style check; with that, validation adds roughly 0.06–0.1 M steps to
the baseline. The current tree’s post-start `here` is `0x4E08` and the baseline
is 7,490 words (`0x6B4A - 0x4E08`); the new kernel words and `snapshot-base`
variables move the start up, so the generator must re-measure. The full
dictionary is 11,143 words.

The pre-start 1.145 M steps are the boot words plus `start.fth`. If that cost
matters later, phase 4 can snapshot the whole dictionary and move the loader
into kernel code; the post-start baseline is the low-risk first step.

---

## 7. Phases

**Phase 1 — format and boot baseline (host-generated).**
- Add `TYPES.DICT`, metadata encode/decode, slice builder and generator.
- Add `image_build_id`/`image-id`, `current-head`, `search-order`,
  `cache-clear`, `boot-loaded`, `snapshot-init`, `snapshot-prior-head`,
  `snapshot-base`, `load-dict`, `boot-dict`, `boot-finish`.
- Change the boot script, regenerate `asm/forth_nano.asm`.
- Loader uses `cf-burst` + `move`; add a kernel `crc-words` primitive or the
  Fletcher-style loop. Do not use a pure Forth CRC (§4.2).
- Tests: format, boot equivalence, guards, fallback, determinism.
- Target: boot under ~2.5 M steps; all existing tests green.

The new kernel words and cells move `dict_free` (the dictionary base) and the
post-start `here` up by a few dozen cells. That is expected: the build id
changes, so old snapshots are rejected. Re-measure the baseline when phase 1
lands; §1’s addresses and step counts describe the current tree, not the
post-phase-1 image.

**Phase 2 — modules and the fast path.**
- Generate `util-dict`, `asm-dict` and `lila-dict`: `util-dict` starts after the
  `bx` helper, `asm-dict` at the util end, and `lila-dict` at the post-boot
  `here` from a fresh boot. *(Done.)* Graphics and SD deltas remain deferred.
- `dict-copy` is a Forth word in dict.fth: a continuation bursts to `dest-8`
  and saves/restores the eight clobbered cells. The first slice is staged in
  `slice-buf` and moved to `start_here`, because a delta starts above
  `snapshot-base`; no kernel primitive was added. *(Done.)*
- Measure and tune; keep source fallback for every module. *(Done.)*

**Phase 3 — on-device save.**
- `save-dict`, profile snapshots (using the `marker` head cell and
  `snapshot-prior-head`), replace/GC semantics, power-loss testing, flash
  budget reporting. *(Done for profiles; GC remains.)*

**Phase 4 — optional research.**
- Whole-dictionary snapshot with a kernel-resident loader and a bounce buffer
  outside the dictionary.
- Compression (RLE) if flash space becomes tight.
- Relocatable object format only if compiled code must survive kernel rebuilds;
  that needs a compiler fixup table, not just a loader.

---

## 8. Tests and acceptance

Add `tests/forth-dict.test.js` (and extend `tests/segmented.test.js`):

1. **Format round-trip:** metadata magic/version/CRC, first-slice capacity,
   continuation links, exact slice count for 1, 4, 5 and 6 slices.
2. **Guard algorithm:** host and kernel agree on the `"123456789"` CCITT-FALSE
   vector (`0x29B1`) and on a word-wise case. The existing Forth `crc-block`
   is XMODEM (`0x31C3`), so it is a separate algorithm and must not be reused
   as the host CRC. If the Fletcher-style check is chosen, pin its vectors and
   call the field a check, not a CRC.
3. **Boot equivalence:** boot with `boot-dict` and with snapshots removed;
   compare `here`, head cell/value, and the bytes
   `[snapshot-base @, here)` after both boots. Both must reach the prompt,
   print the banner, and have the full BDOS chapter loaded (`bd`).
4. **Step budget:** snapshot boot under 2.5 M steps; source boot remains the
   reference. Use a cap, not an exact step count.
5. **Guards (one mutation each):** wrong build id, wrong `dict_base`,
   wrong `dict_limit`, wrong `start_here`, wrong `prior_head`, wrong
   `head_cell`/`search_order`, zero `word_count`, `end_here` overflow,
   out-of-range `head_value`/`init_xt`, bad `meta_crc`, bad data guard,
   truncated/extra link, wrong continuation type. Each must leave `dp`/head
   unchanged, print one line, and fall back to `essentials` + `edit`.
6. **Rollback:** fail the data guard after several slices have been copied;
   then load a source module and verify it compiles over the partial data
   correctly.
7. **Init adoption:** after a baseline restore, `snapshot-init @` equals
   `init_xt`; after a module delta, it is unchanged.
8. **Modules:** load `graphics`, `dev` + `sd-expansion` (and `lila` once its
   harness is clean) from snapshots; call representative words; compare
   `here`/head and key data cells with the source load.
9. **Build:** `make_dicts` deterministic; manifest build id equals the image
   cell; total slices < 512; no source object index changed.
10. **Regression:** `tests/segmented.test.js`, `tests/nano-boot.test.js`,
    `tests/forth.test.js`, and the existing boot/slice tests.
11. **On-device (phase 3):** save/reboot/load, interrupted write, old snapshot
    still boots, full directory, write-protected slice handling.

Acceptance for phase 1: a board booted from a snapshot reaches the same prompt
with the same dictionary state as a source boot, in under a third of the steps,
and any missing/corrupt/incompatible snapshot leaves a fully usable
source-booted system.

---

## 9. Risks and mitigations

| Risk | Effect | Mitigation |
|---|---|---|
| Kernel code moves (xts change) | Wrong calls / crash | 32-bit image build id; reject and fall back |
| `dict_free`/limit changes | Wrong addresses | Store and check `dict_base`/`dict_limit` |
| `start.fth` changes | `here`/head mismatch | `start_here` + `prior_head` guards |
| Source file edited, snapshot stale | Old code runs | Regenerate on every build; name/version; optional source CRC later |
| Top-level side effects skipped | Missing BDOS/banner/hardware setup | `init_xt` (`boot-finish`); audit modules; no allocation in init |
| Loader overwritten mid-copy | Crash | Append-only from `snapshot-base @`; kernel loader only for `kind=1` |
| `slice-buf` overlap | Corrupt copy | Destination starts above `slice-buf`; direct kernel copy uses no bounce |
| Partial copy / bad data guard | Corrupt dictionary | Publish `dp`/head only at the end; check after copy; clear cache on failure |
| Forth data guard too slow | No speed-up | Kernel `crc-words` or the word-wise Fletcher-style check; measured `crc-block` cost in §1 |
| Header cache stale | Wrong word found | New `cache-clear` word (wraps `cache_clear`) after every restore |
| Wordlist/current changed | Definitions go to wrong list | Check `current-head` and `search-order`; store `prior_head`; v1 is FORTH-only |
| `snapshot-base` misdefined | `start_here` mismatch | Use the variable recipe in §4.4, never `here constant` |
| Flash power loss during save | Lost new snapshot | Write new chain, verify, update directory last; keep old chain |
| Flash wear | Limited saves | Explicit `save-dict`; profiles only; GC later |
| 16-bit overflow | Wrap into another region | Check `word_count`, `end_here > start_here`, `end_here <= dict_limit` |
| Slice image flashed onto older image | Snapshot runs on wrong xts | Build-id guard rejects; source fallback boots |
| Uninitialized `allot` buffers | Nondeterministic snapshot bytes | Do not depend on buffer contents; determinism test; zero-fill if needed |

---

## 10. Open decisions

1. **`need` preference.** Keep `need` source-only and add explicit
   `load-dict`/`need-dict`, or make `need` prefer `<name>-dict`? Recommendation:
   explicit for v1; source stays the documented default.
2. **Baseline scope.** Post-`start` (4 slices, ~2.2 M boot) now, or
   whole-dictionary (6 slices, ~1.3 M boot) with a kernel loader later?
   Recommendation: post-`start` first.
3. **Build-id stamping.** DS cell patched by `make_image` (recommended) versus
   reading the flash header through a new BDOS call.
4. **Data-guard kind.** Kernel CRC-16 (matches `crc16()` in
   `scripts/make_image.mjs`) or the word-wise Fletcher-style check. A pure
   Forth CRC is not viable (§4.2). If the Fletcher-style check is chosen, bump
   the version and use `*_check` names.
5. **Init-hook policy.** One `init_xt` per snapshot; require it to be
   allocation-free. Flags bit 1 decides whether a restore also updates
   `snapshot-init`; the baseline sets it, module deltas do not.
6. **Source staleness.** Rely on build regeneration, or add a source CRC to the
   manifest and warn at build/load time?
7. **On-device save semantics.** Profiles only, or per-module deltas? How to
   replace a chain and recover from a power loss?
8. **Compression and GC.** Defer until the slice budget or save frequency
   demands them.
9. **Relocation.** Keep the format fixed-address; revisit only if kernels must
   change without rebuilding snapshots.

---

## 11. Proposed file/symbol map

| File | Change |
|---|---|
| `scripts/make_slices.mjs` | `TYPES.DICT = 0x0E` (`0x0D` is SYSTEM); DICT slice builder; `dicts` option appends entries after source objects |
| `scripts/make_dicts.mjs` (new) | Boot the board image in the JS simulator, capture dictionary ranges, emit DICT slices + manifest |
| `scripts/make_image.mjs` | Stamp `image_build_id` from `build`; export/assert the symbol |
| `asm/forth_nano.asm` | `image_build_id` cell + `image-id`, `dict-publish`, `cache-clear`, `ps2`; no `dict-copy` primitive |
| `forth/boot.fth` | `boot-loaded` cell; slice-less `boot-once`/`boot-menu` stubs; `need` guard; the boot lines and the final `boot-menu` |
| `screens/flash/dict.fth` (new) | `snapshot-*` cells, `dict-sum`, `dict-copy`, `load-dict`, `boot-dict`, `marker snapshot-marker`, `snapshot-base` and the `slice-buf` first-slice staging |
| `screens/flash/essentials.fth` | `boot-finish` + `' boot-finish snapshot-init !`; `DICT` type name; `save-dict` and the `dir-add`/`dir-remove` entry scan |
| `screens/flash/edit.fth` | end with `boot-finish` instead of `boot.msg` + `bd` |
| `tests/forth-save-dict.test.js` (new) | capture a profile with `save-dict` and boot it back |
| `scripts/embed_forth.mjs` | regenerate the baked block after `boot.fth` changes |
| `tests/forth-dict.test.js` (new) | format, boot equivalence, guards, rollback, modules, determinism |
| `tests/segmented.test.js` | snapshot boot path and step cap |
| `USERFLASH.md` | document the `DICT` slice type and snapshot chains |
| `FORTH.md` | document `load-dict` / `save-dict` / `dict?` (phase 2/3) |
| `TODOPLAN.md` §9 | point at this plan; keep the guarded-prototype recommendation |

Existing symbols to build on: `dict_free`, `dp_var`, `dict_base_var`,
`dict_limit_var`, `forth_wl`, `current`, `search_order`, `word_marker` /
`marker_rt`, `define_name`, `word_do`, `word_does`, `branch`/`zbranch`,
`cf_burst_code` (`0x2F48` saved LR, `0x2F49` entry), `word_move`,
`word_bslice`/`bdos_read_slice` (the kernel `bdos-slice`), `cache_clear`
(`0x1A00`, 0x480 words), and the boot words `slice`, `screen`, `need`,
`slice-find`, `cf-burst` in `forth/boot.fth`. `slice-create`, `slice-flush`,
`slice-alloc`, `dir-add`, `dir-remove` and `slice-write` are the phase-3
write path.

---

## 12. Phase 1 result (implemented)

The prototype is `scripts/make_dicts.mjs` (host generator), `screens/flash/dict.fth`
(loader, comment-stripped for the device slice) and the kernel words
`image-id` and `dict-publish`. `npm run build:slices` now builds the source
slices, boots the real board image in the simulator, captures the dictionary
and writes `artifacts/image/slices.bin` with the `boot-dict` chain appended.

Measured on the shipping image, the baseline `boot-dict` is 4,057 dictionary
words in 2 DICT slices (`0x5278..0x6251`). The Forth boot then loads the
`bx` helper (`build:slices` puts it right after `utilities`) and the
`util-dict` delta: 6,348 words in 4 slices (`0x62f7..0x7bc3`). `asm-dict` is
a further delta on top of util: 1,287 words in 1 slice (`0x7bc3..0x80ca`).
`lila-dict` is still a delta on the base: 32,101 words in 16 slices
(`0x6251..0xdfb6`).

| Boot | Steps |
|---|---:|
| Source slices (`build:slices:source`) | 14,658,731 |
| Shipped `boot-dict` snapshot | **9,201,732** |

The snapshot boot publishes the same `dp` and wordlist head, and every cell in
`[snapshot-base, here)` matches the source boot. A wrong build id in the
metadata falls back to the source path and still reaches the same state. The
boot-menu question and the after-menu module loads add fixed work to both
paths, so the snapshot is about 38 % faster.

Corrections to the plan as written:

- **`DICT` is `0x0E`**, not `0x0D`: the SYSTEM chapter already owns `0x0D`.
- **The data guard is the Fletcher-style pair**, not a CRC, per §4.2's
  allowance. Fields are `data_check 1`/`data_check 2` and `meta_check`;
  `dict-sum` computes them in Forth. The metadata is copied out of `slice-buf`
  into a save buffer before the first continuation read — every `slice`
  overwrites `slice-buf`, and using the payload pointer afterwards silently
  reads the wrong cells.
- The loader keeps the `CALL`-frame discipline from the bulk evaluator: it is
  one colon word, so the compiler's placeholders are never crossed.
- `bd` remembers the caller's slice number and re-reads it after loading the
  BDOS chapter, because the boot source now lives in the same buffer.
- **The slice layout is boot-first**. The boot group is start (1), bdos (2–7),
  the dict loader (8–9), boot-dict (10–11), essentials (12–18) and bootmenu
  (19). The games group follows: games (20–21), Flappy (22–29), Frogger
  (30–34), Pac-Man (35–38). The optional group starts at 39: util-dict (39–42),
  asm-dict (43), lila-dict (44–59), utilities (60), bx (61), graphics (62–63),
  audio (64–65), sd-base (66–67), sd-expansion (68–73), sd-inc (74), dev
  (75–79), lilasd (80), hello (81), ping (82), swoosh (83–88), snake-simple
  (89–91), snake-pretty (92–105), snake-full (106), snake-art (107–117),
  lila (118–176), lila-lib (177–179), asm (180–182), ted (183–184) and
  lila-heap (185–196). The image is 197 slices / 806,912 bytes.
  The native `editor` binary is parked (broken, deferred); its block is still
  built for `tests/editor.test.js`. Its replacement, `ted`, is the type-4 app
  slice at 183–184; `ted` in Forth loads it and prompts for the text slice.
  The old `edit`/`devedit` source is retired; `utilities` keeps `type-slice`
  and `list`.
- **The PS/2 setup is BIOS-owned.** The reset/BAT/enable/flush sequence is a
  non-blocking state machine in `asm/forth_nano.asm`: BIOS function 8 arms it
  and the console poll points (functions 4, 5, 12 and 16) advance one bounded
  step each. `binit` starts it, and the kernel `ps2` word calls BIOS function 8
  directly. `boot-finish` no longer calls `ps2`, so the keyboard works when the
  boot image stages only the read-slice core and the full BDOS chapter is
  missing. The board runs the sequence; the simulator/IDE mirror build leaves
  it idle because it has no keyboard model.
- The **IDE** assembles the same kernel in the browser, but it has no source
  hash to stamp. `js/deep16_ui_core.js` fetches `slices.manifest.json` with the
  slice image and copies the shipped 32-bit build id into `image_build_id`
  before scattering the image, so the simulator exercises the snapshot too.
  A kernel edited in the IDE still meets the loader's structural guards
  (dict base/limit, `here`, head cells) if the layout moved.
