# CONSOLIDATIONPLAN — consolidating the remaining root plans and open issues

Status: **proposal, 2026-12-15.** Nothing implemented by this note itself.
It is the follow-up to the root-plan cleanup that archived the completed/
superseded plans and moved the reference documents into `doc/`.

## 1. What is left in the root

After the cleanup, the root still holds 30 live markdown files. They fall into
five groups:

### 1.1 Core system / architecture (keep, but cross-reference)

- `ADVARCH.md` — config flash, software PCM, interrupts (phase 1 in progress)
- `ARCHREV.md` (now `doc/ArchRev.md`) — ISA revision log
- `MEMFIXPLAN.md` — memory map cleanup, phase 5 remaining
- `SLIMPLAN.md` + `SLIMPLAN-IMPL.md` — 9K area budget and implementation
- `ERRPLAN.md` — open error investigations
- `SCROLLPLAN.md` — four-direction scrolling (in progress)
- `IMPROVE.md` — RTL decode cleanup (planned, not applied)

### 1.2 Storage, flash and filesystem

- `FLASHFAT.md` — internal FAT (`if:`) and final flash layout
- `FLASHSTATUS.md` — config-flash occupancy
- `COMPFORTH.md` — precompiled dictionaries (phases 1–3 done; graphics/SD deltas deferred)
- `USERFLASH.md` (now `doc/User-Flash.md`) — config-flash boot

### 1.3 Graphics, games and input

- `COLORTEXT.md` — multi-colour text (prototype on board)
- `COMPANION.md` — companion board (USB keyboard + sound)
- `BIRDPLAN.md`, `FROGPLAN.md`, `PACMAZE.md`, `POLEPLAN.md`, `SNAKEPLAN.md` — game plans
- `TILESIM-IMPL.md` — FiT graphics in the simulation (active)
- `GFX.md`, `GFXOVERV.md` — far-future graphics co-processor

### 1.4 LILA / Lua profile

- `LILADEVFULL.md` — full LILA language on the device (plan of record)
- `LILALIB.md` — native LILA library
- `LUAHEAP.md` — heap for the native profile
- `LUAPARITY.md` — on-device profile vs Lua 5.4
- `TYPEPLAN.md` — archived; tagged values implemented
- `FLOATIMPL.md` — integer/float conversion (C4 pending)

### 1.5 Meta, status and todos

- `README.md`, `STATUS.md`, `STYLE.md`, `AGENTS.md`, `VERSIONING.md`
- `TODO.md`, `TODONEXT.md`, `TODOPLAN.md`, `NEXT.md`

## 2. Open issues (internal backlog)

From `TODO.md` (unchecked):

1. Slice-DOS commands (new/delete/copy/rename/size over existing machinery).
2. Archive format 1 retirement (keep only as legacy path).
3. `echo` must preserve the serial-mirror bit.
4. Remove the dead showcase BIOS entry / showcase block.
5. `games.fth` is now a no-op slice (keep/remove/reuse decision).
6. Assembler `include` directive (`NEXT.md`).
7. !!! THIS IS PRIORITY #1: Factor the BIOS out of `forth_nano.asm` (`NEXT.md`).
8. Keep the catalog `text-attr` literal in sync with linker output.
9. Docs still describe the removed boot menu / `gfx` command.
10. Games need to clean up after themselves (sprites-off, clear screen).

From `TODONEXT.md` (unchecked):

11. Research DEFER/IS for the benefit of the file tools.
12. Unify game load addresses (common address for all apps/games).
13. Explore minimal slices in lower flash half, FAT filesystem in upper half.
14. Persistent start-mode selection in the start slice.

Remaining phases inside the live plans:

15. `MEMFIXPLAN.md` phase 5.
16. `PS2PLAN.md` phase C (Set-2 → ASCII mapping).
17. `COMPFORTH.md` graphics/SD deltas and snapshot GC.
18. `FLOATIMPL.md` C4 (Forth words).
19. `EDITPLAN.md` native editor milestones after `ted` phase 1.
20. `FLASHFAT.md` final 64-slot cut.
21. `SCROLLPLAN.md` Gowin-CLS closure.
22. `ADVARCH.md` phase 1 config-flash bring-up completion.

## 3. Proposed consolidation

### 3.1 Merge pairs that duplicate each other

- `SLIMPLAN.md` (budget/analysis) + `SLIMPLAN-IMPL.md` (implementation) → one
  `SLIMPLAN.md` with a short "implementation status" section. The impl file is
  already marked inactive for simulation work.
- `TILESIM.md` is already archived in favour of `TILESIM-IMPL.md`; delete the
  stale references in `TODO.md` and the other docs.
- `GFX.md` + `GFXOVERV.md` → one `GFX.md` (overview folded into §0).
- `MEMMAP.md` + `MEMLAYOUT.md` → `doc/Memory-Map.md` carrying the audit as an
  appendix (already moved; merge content).
- `PS2PLAN.md` + `PS2LAYOUT.md` → one PS/2 plan (layout section appended).

### 3.2 Turn the game plans into one tracker

`BIRDPLAN.md`, `FROGPLAN.md`, `PACMAZE.md`, `POLEPLAN.md`, `SNAKEPLAN.md`
are five near-duplicate game templates. Replace them with a single
`GAMES.md` table: game, status, load address, sprite groups, known gaps.
Keep the per-game art notes as appendices or move them under `assets/`.

### 3.3 Consolidate the todo surface

- Fold `TODONEXT.md` into `TODO.md` (one backlog, newest first).
- Retire `TODOPLAN.md` (draft implementation report) by merging its
  measurements into `STATUS.md` and archiving it.
- Keep `NEXT.md` as the short "next actions" pointer, but make it generated
  from `TODO.md`'s open section rather than hand-maintained.

### 3.4 Consolidate the LILA plans

- `LILADEVFULL.md` is the plan of record; `LILALIB.md`, `LUAHEAP.md` and
  `LUAPARITY.md` are sub-notes. Fold their status into `LILADEVFULL.md`
  sections and archive the sub-notes once their content is absorbed
  (keep them as appendices until then).
- `FLOATIMPL.md` stays live until C4 lands; then archive.

### 3.5 Documentation hygiene

- Finish the doc move: update stale references to the moved files
  (`D16MINI.md`, `MEMMAP.md`, `FORTH.md`, `USERFLASH.md`, …) in code
  comments and `README.md`.
- Regenerate `openwiki/` after the moves so its source paths stay valid.
- Update `STATUS.md`'s "Pläne und Revisionsdokumente" table in the same
  commit as any plan merge, so it remains the single inventory.

### 3.6 Suggested order of execution

1. Documentation reference cleanup (low risk, unblocks wiki regeneration).
2. Game-plan merge into `GAMES.md` (reduces five files to one).
3. Storage plan merge (`FLASHFAT` + `FLASHSTATUS` into one flash-status doc).
4. Todo surface consolidation.
5. LILA sub-note absorption.
6. `SLIMPLAN` merge.

## 4. Success criteria

- Root holds at most ~15 markdown files: `README`, `STATUS`, `STYLE`,
  `AGENTS`, `VERSIONING`, the five consolidated plans (`ADVARCH`, `MEMFIXPLAN`,
  `SLIMPLAN`, `FLASHFAT`, `LILADEVFULL`), `ERRPLAN`, `COMPFORTH`,
  `SCROLLPLAN`, `EDITPLAN`, `CONSOLIDATIONPLAN` and `TODO`.
- Every archived plan is listed in `archive/README.md` with a reason.
- `STATUS.md`'s inventory matches the root file set exactly.
- No unchecked todo lives in more than one file.
EOF
echo done