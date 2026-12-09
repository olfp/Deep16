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
  tiles 96..169): four head directions, body, four bends, four tails,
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

- Smooth movement: the head and tail are 32x32 OAM sprites placed with
  pixel coordinates, gliding 16 px from the old to the new cell over six
  frames; the logical grid stays 38x22 for collision and food. The body
  tiles are redrawn on logical steps only, which is invisible because the
  skin repeats every double tile; only the head and tail ends move
  continuously.
- The head sprite art (right/up) and tail sprite art (right/up) are baked
  into OAM groups 0..3; left/down use the OAM hflip/vflip bits. Slot 0 is
  the head, slot 1 the tail; both are disabled (and the head/tail tiles
  settled) at game over so the dead snake is complete and nothing is left
  on the console.
- Direction changes are committed on logical-step boundaries; the head
  uses the new direction for the glide. The cell behind the head is a
  normal neck tile.
- Fruit stays a tile for now (the OAM groups are used for the snake);
  adding fruit sprites later is only a matter of baking more groups.

## Packaging / build

- Forth sources live in `screens/flash/` (`snake-simple.fth`, `snake-pretty.fth`, `snake-full.fth`, `snake-art.fth`).
- `snake-full` also carries the OAM art: head/tail sprites in groups 0..3,
  sprite palette at `0x60A0`. Loading it overwrites those bird-sprite groups;
  the other groups are untouched.
- `snake-pretty` carries the art loader inline: a slice cannot `need` another
  slice while it is still being evaluated, so the `snake-art` code is baked
  into both files (regenerate with the art script, which writes both).
- Slice-set registration/build: `scripts/make_slices.mjs` (directory entries + slice packing + manifest).
- Rebuild slice image: `node scripts/make_slices.mjs --out=artifacts/image/slices.bin` (source-only rebuild) or `npm run build:slices` for the normal full dict+slice build.
- Local sim serves the repo no-cache (`node scripts/serve.mjs --port=8000`); reload/reset the sim after rebuilding slices so it picks up the new `artifacts/image/slices.bin`.
