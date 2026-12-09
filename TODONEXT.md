# TODO — next

The open backlog, as recorded in the project todos (2026-12-09).

- [x] Number parser checked: `0x0FD1`, `0X0FD1` and `$0FD1` all parse as 4049 (covered in `tests/forth.test.js`). The snake art now uses decimal 4049 and no longer carries the literal.
- [ ] Research if DEFER/IS should be implemented in forth for the benefit of the file tools
- [ ] explore how to extend ted to edit files on the SD card
- [ ] Flappy, Pacman and Frogger seem all to be using different core addresses - a legacy from beeing baked into the image? Make them all load at a common address where all apps/games run (including ted, ...)
- [ ] Make Lila's !edit use "ted"
- [x] Remove the "edit" slice-set moving non editor forth words like "list" to essentials
- [ ] Add argument with single trailing asterisk wildcard to "dir": "dir pac*" (on FAT make this list files starting with pac, regardless of extension, i.e. pac*.*)
- [ ] Make "dir" default to multi-column (3?) output, making the file type 3-char (SYS,DIC,BIN,TXT,ULW...)
- [ ] explore having only minimal slices (BDOS, ..?) in slices in the lower flash-half, dedicatin the upper half to a FAT fs
- [ ] Move the start mode from boot-menu to a persitent selection in the start slice (user editable via "startup! ( n -- )" with "startup" printing the list, current value and howto), defaulting to starting Lila
- [ ] add filesys tools: ren(ame), copy (single file but cross device for now) for forth and lila
