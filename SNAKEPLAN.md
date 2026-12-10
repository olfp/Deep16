# Snake plan (Deep16 Forth)

## Goal

Deliver a Forth snake game as phased slice-sets, one per phase, plus a snake art/sprite slice:

- `snake-simple` — Phase 0 (POC)
- `snake-pretty` — Phase 1
- `snake-full` — Phase 3 (name as requested; Phase 2 not specified)
- `snake-art` — art tiles / sprites used by the visual phases

All three game variants are run with the same word after loading their slice:

- `s" snake-simple" need` then `snake`
- `s" snake-pretty" need` then `snake`
- `s" snake-full" need` then `snake`

## Display / coordinate model

- Visible screen: 80×24 character cells, 8×15 px each (640×360).
- Tilemap: 82×26 stride; screen cell offset = `row * 82 + col + 0x1000` (ES segment), written with `scr!`.
- **Double tile** (the snake/food unit): 2 horizontal cells = **16×15 px**.
- Full play area in double tiles: 40×24.
- **1-double-tile border** on all sides => playable field **38×22 double tiles**.
- Art cells use raw tile indices (bit 15 clear); text cells have bit 15 set.

## Phase 0 / POC — `snake-simple` (implemented)

Scope:
- 38×22 bordered playfield drawn with solid double tiles.
- Snake body segments are solid double tiles; food is a double tile.
- Fixed ring-buffer snake state (coords/length/head/tail/dir/grow/score/alive).
- Non-blocking input + frame-tick pacing (`es@` frame toggle); incremental render (draw new head, erase tail unless growing).
- Controls: WASD and Ctrl-B/F/P/N (arrow-equivalent control chars) to steer, `Q` to quit. 180° reversal blocked.
- Rules: food spawns on an empty double-tile cell; eating grows the snake and increments score; wall or self collision ends the game; game-over message, key to exit, screen/scroll restored on exit.

Implementation notes:
- Source: `screens/flash/snake-simple.fth` (Forth source slice, loaded via `need`).
- Uses runtime-generated solid 4bpp tiles + art palette entries (no external art pack required for POC).
- Registered in `scripts/make_slices.mjs`; slice image rebuilt (`artifacts/image/slices.bin` / manifest).

Known POC simplifications / follow-ups:
- Self-collision currently checks the current tail cell (moving into the tail is treated as a hit unless the snake is growing); easy to relax to “tail vacates unless growing”.
- Growth/score tuning is provisional (+2 segments per food).
- Confirm on real hardware/sim: key codes for arrow/control variants and frame pacing feel; adjust speed constant as needed.
- Art tiles are runtime-solid fills; Phase 1 moves to a proper baked art set.

## Phase 1 — `snake-pretty` (implemented)

- Art baked from `tmp/Snake-Tiles.png` into the tile pack (`snake-art`,
  tiles 96..169 plus tail-base tiles 242..249): four head directions, body, four bends, four tails,
  nine fruits (apple, banana, cherries, watermelon, grapes, orange,
  strawberry, pear, pineapple) and a stone-and-vine frame. The playfield
  is one plain dark-green palette entry, so there is no ground texture.
- The frame corners are unions of the horizontal and vertical border
  bands, which keeps the planks joined.
- Bends use dedicated corner tiles (rounded outer edge); the cell behind
  the head gets a rounded neck tile; the tail points away from the body.
- Sound effects for eating and crashing (existing Forth SFX path / `sfx!` +
  `sfx-ctl!`), non-blocking; mute on exit.
- Small UX: score/HUD line, restart/pause, optional speed ramp.

## Phase 3 — `snake-full` (implemented)

- Smooth movement with pre-rendered phase tiles: for each of the four
  directions the head and tail have three 4-pixel sub-cell tiles (tiles
  170..241), so the ends glide between cells while the body still moves
  on the 16-pixel grid. The head phases split into "neck + head back" in
  the old cell and "head face" in the new cell; the tail phases show the
  retracting tip in the vacated cell.
- The body tiles are redrawn on logical steps only, which stays invisible
  because the skin repeats per double tile. Collision/food remain on the
  logical 38x22 grid.
- During a growing step the tail phase is skipped (the tail did not move)
  and its cell is not erased.
- The tail is drawn procedurally from the body skin (full-height base,
  taper to the tip) because the sheet's thin curved tail did not join the
  body cleanly. The cell just before the tail uses a tail-base tile
  (rounded on the tail side) to soften the join, and the snake starts at
  five cells so there is always a body cell between the neck and the tail.

## Packaging / build

- Forth sources live in `screens/flash/` (`snake-simple.fth`, `snake-pretty.fth`, `snake-full.fth`, `snake-art.fth`).
- `snake-full` adds the phase tiles on top of the phase-1 art block.
- `snake-pretty` carries the art loader inline: a slice cannot `need` another
  slice while it is still being evaluated, so the `snake-art` code is baked
  into both files (regenerate with the art script, which writes both).
- Slice-set registration/build: `scripts/make_slices.mjs` (directory entries + slice packing + manifest).
- Rebuild slice image: `node scripts/make_slices.mjs --out=artifacts/image/slices.bin` (source-only rebuild) or `npm run build:slices` for the normal full dict+slice build.
- Local sim serves the repo no-cache (`node scripts/serve.mjs --port=8000`); reload/reset the sim after rebuilding slices so it picks up the new `artifacts/image/slices.bin`.
