# TODO — next

The open backlog, as recorded in the project todos (2026-12-09).

- [x] `delete foo` removes the directory entry (`dir-remove` fills it with 0xFFFF) and frees the BF chain.
- [x] Number parser checked: `0x0FD1`, `0X0FD1` and `$0FD1` parse at the prompt and through `load SD:` (`tests/forth.test.js`, `tests/fat-forth.test.js`); no parser bug reproduced. The snake art decimal workaround is harmless.
- [x] DEFER/IS in Forth for the file tools: `defer`, `is` and `[is]` are in `forth/start.fth`, with `to`'s store serving `is` and `>body` addressing the defer's body (`tests/forth-defer.test.js`).
- [x] Phase A: ted optional BF target (`ted foo`) via the startup block; a missing name becomes a named buffer and is created on first save.
- [x] Phase B: multi-slice BF files in ted (load/save chains via falloc/ffree).
- [x] Phase C: SD files in ted (`ted SD:name` loads and saves a FAT text file).
- [x] Phase D1/D2: Lila BF/SD file specifiers for `!edit`/`!load`/`!save`.
- [x] BF↔SD `copy` and Forth `save` follow the BF continuation chain.
- [ ] Flappy, Pacman and Frogger seem all to be using different core addresses - a legacy from beeing baked into the image? Make them all load at a common address where all apps/games run (including ted, ...)
- [x] Make Lila's !edit use "ted"
- [x] Remove the "edit" slice-set moving non editor forth words like "list" to essentials
- [x] `dir` wildcards: a trailing `*` is a name prefix; a leading `*Xfoo` (X any non-alphanumeric separator) matches the BF type code or the FAT extension; a bare pattern defaults to BF.
- [x] Make "dir" default to multi-column output: 3×26 columns; BF is NAME/TYP START, FAT is NAME SIZE.
- [ ] explore having only minimal slices (BDOS, ..?) in slices in the lower flash-half, dedicatin the upper half to a FAT fs
- [ ] Move the start mode from boot-menu to a persitent selection in the start slice (user editable via "startup! ( n -- )" with "startup" printing the list, current value and howto), defaulting to starting Lila
- [x] Forth: rename SD: (BDOS 9), copy SD:->SD: (two handles) and BF:<->SD: are in; Lila wrappers are still open.
- [x] Lila file wrappers: `!copy`, `!delete` and `!rename` cover BF and SD files.
- [ ] explore having only minimal slices (BDOS, ..?) in slices in the lower flash-half, dedicatin the upper half to a FAT fs
