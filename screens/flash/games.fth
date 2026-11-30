\ screens/flash/games.fth - the flash game loader.
\
\ The generic slice loader now lives in essentials.fth: game-load, slice-run,
\ run and nedit. This source stays as the games module's documentation and as
\ a no-op slice for `s" games" need`, which older boot scripts still use.
\
\ A game is a type-4 binary slice; its payload is
\   cell 0  magic 'D16B' (0xD16B)
\   cell 1  format version (1)
\   cell 2  entry offset inside the load segment (must be 0 today)
\   cell 3  word count of the block
\   cell 4  load segment
\   cell 5+ the block words
\ Continuations are a raw payload and linked, so a game may span any number of
\ 4 KB slices. game-load copies the block into its segment and answers the
\ segment; slice-run far-calls the entry and returns to the interpreter. The
\ game itself copies the tile pack at 0x1000 into the tile bank on entry.
