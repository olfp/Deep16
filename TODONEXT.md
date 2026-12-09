# TODO — next

The open backlog, as recorded in the project todos (2026-12-09).

- [ ] ATTN! That just a work-arounf, please check the number parser! It should be capable of rreading hex literals. Number parser checked: `0x0FD1`, `0X0FD1` and `$0FD1` all parse as 4049 (covered in `tests/forth.test.js`). The snake art now uses decimal 4049 and no longer carries the literal.
- [ ] Research if DEFER/IS should be implemented in forth for the benefit of the file tools
- [ ] explore how to extend ted to edit files on the SD card
- [ ] Flappy, Pacman and Frogger seem all to be using different core addresses - a legacy from beeing baked into the image? Make them all load at a common address where all apps/games run (including ted, ...)
- [ ] Make Lila's !edit use "ted"
- [x] Remove the "edit" slice-set moving non editor forth words like "list" to essentials
- [x] `dir` wildcards: a trailing `*` is a name prefix; a leading `*Xfoo` (X any non-alphanumeric separator) matches the BF type code or the FAT extension; a bare pattern defaults to BF.
- [x] Make "dir" default to multi-column output: 3×26 columns; BF is NAME/TYP START, FAT is NAME SIZE.
- [ ] explore having only minimal slices (BDOS, ..?) in slices in the lower flash-half, dedicatin the upper half to a FAT fs
- [ ] Move the start mode from boot-menu to a persitent selection in the start slice (user editable via "startup! ( n -- )" with "startup" printing the list, current value and howto), defaulting to starting Lila
- [x] Forth: rename SD: (BDOS 9), copy SD:->SD: (two handles) and BF:<->SD: are in; Lila wrappers are still open.
- [ ] Lila file wrappers: !frename/!fcopy for SD files.
