// The chess UI slice: engine + art pack + static tile-GUI screen.
//
// M1 of CHESSGUI.md: load the engine, install the 32x30 art, initialise the
// board and draw the chrome/start position.  The blocking `chessui` word is
// not called; the test uses `chessui-draw`.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { bootConsole, shipped, manifest } from './dict-harness.js';
import { CHESSUI_FILE } from '../scripts/make_if_content.mjs';

const h = bootConsole(shipped);
const cell = (row, col) => h.sim.memory[0xF1000 + row * 82 + col] & 0xFFFF;
const spritePixel = (group, row, col) => {
  const tile = (row >> 3) * 4 + (col >> 3);
  const word = h.sim.memory[0xF4000 + group * 256 + tile * 16 +
                            (row & 7) * 2 + ((col & 7) >> 2)] || 0;
  return (word >> (((col & 7) & 3) * 4)) & 0xF;
};

test('the image lists chessui and its packed binary asset', () => {
  assert.ok(manifest.objects.chessui, 'manifest.objects.chessui');
  assert.equal(manifest.objects['chessui-art'], undefined, 'art is not a text slice');
  assert.equal(manifest.objects['chess-sound'], undefined, 'sound is not a text slice');
  assert.ok(manifest.objects.chessui.chars > 3000,
            `chessui chars ${manifest.objects.chessui.chars}`);
  assert.ok(fs.existsSync(`artifacts/if/${CHESSUI_FILE}`), `${CHESSUI_FILE} on IF`);
  assert.ok(!fs.existsSync('artifacts/if/CHESSART.FTH'), 'old art source removed');
  assert.ok(!fs.existsSync('artifacts/if/CHESSSND.FTH'), 'old sound source removed');
  assert.ok(!fs.existsSync('artifacts/if/FITDEMO.BIN'), 'archived fitdemo asset not on IF');
  assert.ok(!fs.existsSync('artifacts/if/ASSETS.BIN'), 'old generic asset name removed');
  assert.ok(fs.existsSync('archive/fitdemo/FITDEMO.BIN'), 'asset kept in the archive');
});

test('chessui-draw builds the static screen and start board', () => {
  // One command: the slice NEEDs the engine itself; the art and sound data
  // come from CHESSUI.BIN when the screen is first used.
  const loaded = h.type('s" chessui" need', 2_000_000_000);
  assert.match(loaded, /ok/);
  assert.match(loaded, /Loading chess/);
  assert.doesNotMatch(loaded, /Loading chessui-art|Loading chess-sound/);
  const out = h.type('chessui-draw', 800_000_000);
  assert.match(out, /ok/);

  // Header text: "Deep16 Chess", pair 0, glyph D = 0x24.
  assert.equal(cell(0, 2), 0x8024, 'header starts with D');
  // Panel title: "MOVE TRANSCRIPT", pair 1, glyph M = 0x2d.
  assert.equal(cell(1, 44), 0x902d, 'panel title starts with M');
  // Status: "White to move", pair 1, glyph W = 0x37.
  assert.equal(cell(21, 2), 0x9037, 'status starts with W');
  // Frame light tile and a dark gap cell.
  assert.equal(cell(2, 2), 49, 'frame is the light board tile');
  assert.equal(cell(5, 40), 0x9000, 'gap is a dark text cell');
  // Start board: a8 is a black rook on light; a1 is a white rook on dark.
  assert.equal(cell(3, 4), 172, 'a8 black rook light tile');
  assert.equal(cell(17, 4), 89, 'a1 white rook dark tile');
  // An empty square (e4) is the light board tile.
  assert.equal(cell(11, 20), 49, 'e4 is the light board tile');

  // Read the packed asset state only after the tilemap snapshot: console
  // output from these commands paints over the tile screen.
  assert.equal(h.number('cui-loaded @ 1 and .'), 1, 'packed asset loaded');
  assert.equal(h.number('0 cui-word@ u.'), 0xD16C, 'magic in segment 0xD000');
  assert.equal(h.number('8551 cui-word@ .'), 420, 'sound cue table loaded with the art');
});

// The human path reads keys after the line's final CR, the way the kernel's
// line editor leaves them: `person` then blocks in ASK-MOVE.
function runKeys(h, line, keys, cap = 2_000_000_000) {
  const from = h.out().length;
  for (const ch of `${line}\n`) h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  for (const ch of keys) h.sim.kbdBuffer.push(ch.charCodeAt(0));
  const done = h.pump(cap, () => h.out().slice(from).includes('\r\n> '));
  assert.ok(done, `${line} did not return to the prompt`);
  return h.out().slice(from);
}

test('the cursor sprite is one 32x32 border', () => {
  h.type('chessui-draw', 800_000_000);
  // A full top border, both side borders, an empty interior, and the bottom
  // two rows transparent.  This catches the word-packing bug that turned the
  // border into two vertical strips.
  assert.equal(spritePixel(0, 0, 0), 1, 'top-left');
  assert.equal(spritePixel(0, 0, 16), 1, 'top-middle');
  assert.equal(spritePixel(0, 10, 0), 1, 'left edge');
  assert.equal(spritePixel(0, 10, 31), 1, 'right edge');
  assert.equal(spritePixel(0, 10, 16), 0, 'interior');
  assert.equal(spritePixel(0, 29, 31), 1, 'bottom-right');
  assert.equal(spritePixel(0, 30, 0), 0, 'row 30 transparent');
  assert.equal(spritePixel(0, 31, 31), 0, 'row 31 transparent');
});

test('cui-draw turns the text cursor off', () => {
  assert.equal(h.number('cui-draw 0x2000 gfx@ 1 and .'), 0,
               'hardware cursor disabled');
  assert.equal(h.number('cui-cursor-on 0x2000 gfx@ 1 and .'), 1,
               'cursor can be restored');
});

test('cui-draw keeps the chrome after the first frame', () => {
  h.type('chessui-draw', 800_000_000);
  // Scribble over the header; an incremental draw must leave it alone.
  h.sim.memory[0xF1000 + 2] = 0x1234;
  h.type('cui-draw', 100_000_000);
  assert.equal(cell(0, 2), 0x1234, 'header was not repainted');
});

test('a human move E2-E4 updates the board, move number and transcript', () => {
  const drawn = h.type('chessui-draw', 800_000_000);
  assert.match(drawn, /ok/);
  h.type('0 sound-on? !', 100_000_000);

  const out = runKeys(h, 'person', 'e2e4');
  assert.match(out, /ok/);

  // Read the tilemap before further console lines can paint over it.  The
  // top-left tile of a white pawn on light is the board tile, so look one
  // cell into the piece: 125 is the pawn's top-middle tile.
  assert.equal(cell(11, 21), 125, 'e4 carries the white-pawn art');
  assert.equal(cell(15, 21), 49, 'e2 is the empty light tile again');

  // Transcript row 3: "  1. E2-E4".
  assert.equal(cell(3, 46), 0x9011, 'move number 1, highlighted');
  assert.equal(cell(3, 47), 0x900e, 'the dot, highlighted');
  assert.equal(cell(3, 49), 0x9025, 'E');
  assert.equal(cell(3, 50), 0x9012, '2');
  assert.equal(cell(3, 51), 0x900d, '-');
  assert.equal(cell(3, 52), 0x9025, 'E');
  assert.equal(cell(3, 53), 0x9014, '4');
  assert.equal(cell(3, 78), 0x9000, 'scrollbar thumb');
  // Black is to move, so the B clock is the inverse pair and W is idle.
  assert.equal(cell(0, 56), 0x8037, 'W clock idle');
  assert.equal(cell(0, 65), 0x9022, 'B clock active');

  // Status follows the side to move.
  assert.equal(cell(21, 2), 0x9022, 'status starts with B for Black to move');

  // Engine state: e2 empty, e4 holds the white pawn (0x81).
  assert.equal(h.number('bp0 0x86 + c@ .'), 0, 'e2 is empty');
  assert.equal(h.number('bp0 0x66 + c@ .'), 0x81, 'e4 holds the white pawn');
  assert.equal(h.number('move# @ .'), 1, 'one move played');
  assert.equal(h.number('cui-total @ .'), 1, 'one ply in the transcript');
  assert.equal(h.number('cui-pending @ .'), 0, 'the move was accepted');
  assert.equal(h.number('sfx-move-count @ .'), 1, 'move cue fired once');
  assert.equal(h.number('sfx-error-count @ .'), 0, 'no error cue');
});

test('an illegal move leaves the board unchanged and a later move applies', () => {
  h.type('chessui-draw', 800_000_000);
  h.type('0 sound-on? !', 100_000_000);

  // E2-E5 is rejected inside PERSON, which asks again; D2-D4 then applies.
  const out = runKeys(h, 'person', 'e2e5d2d4');
  assert.match(out, /ok/);

  // d4 is dark: the white pawn's top-middle tile is 135 there.  e4 and e5
  // never received the rejected E2-E5 pawn (empty light 49, empty dark 50).
  assert.equal(cell(11, 17), 135, 'd4 carries the white-pawn art');
  assert.equal(cell(11, 21), 49, 'e4 is still empty');
  assert.equal(cell(9, 21), 50, 'e5 is still empty');

  // The transcript names D2-D4, not the rejected E2-E5.
  assert.equal(cell(3, 49), 0x9024, 'D');
  assert.equal(cell(3, 50), 0x9012, '2');
  assert.equal(cell(3, 52), 0x9024, 'D');
  assert.equal(cell(3, 53), 0x9014, '4');

  assert.equal(h.number('move# @ .'), 1, 'only the legal move counted');
  assert.equal(h.number('cui-total @ .'), 1, 'only the legal move is recorded');
  assert.equal(h.number('bp0 0x86 + c@ .'), 0x81, 'e2 kept its pawn');
  assert.equal(h.number('bp0 0x56 + c@ .'), 0, 'e5 was never occupied');
  assert.equal(h.number('bp0 0x66 + c@ .'), 0, 'e4 was never occupied');
  assert.equal(h.number('bp0 0x85 + c@ .'), 0, 'd2 is empty after D2-D4');
  assert.equal(h.number('bp0 0x65 + c@ .'), 0x81, 'd4 holds the white pawn');
  assert.equal(h.number('sfx-error-count @ .'), 1, 'illegal move buzzed once');
  assert.equal(h.number('sfx-move-count @ .'), 1, 'only the legal move clicked');
});

test('Enter on the sprite selects the source and plays E2-E4', () => {
  h.type('chessui-draw', 800_000_000);

  // The browser maps Enter to 10 (LF), not 13.  The cursor starts on e2;
  // Enter selects it, Up twice moves to e4, Enter plays the move.
  const out = runKeys(h, 'person', '\n\x10\x10\n', 50_000_000);
  assert.match(out, /ok/);

  assert.equal(cell(11, 21), 125, 'e4 carries the white-pawn art');
  assert.equal(cell(15, 21), 49, 'e2 is the empty light tile again');
  assert.equal(h.number('bp0 0x86 + c@ .'), 0, 'e2 is empty');
  assert.equal(h.number('bp0 0x66 + c@ .'), 0x81, 'e4 holds the white pawn');
  assert.equal(h.number('cui-total @ .'), 1, 'one ply in the transcript');
});

test('the computer replies after a human move', () => {
  h.type('chessui-draw', 800_000_000);
  h.type('0 sound-on? !', 100_000_000);
  runKeys(h, 'person', 'e2e4', 200_000_000);

  const out = h.type('setmove', 2_000_000_000);
  assert.match(out, /ok/);
  assert.equal(h.number('cui-total @ .'), 2, 'human and computer plies');
  assert.equal(h.number('endf @ .'), 0, 'game still running');
  assert.equal(h.number('cui-thinking? @ .'), 0, 'thinking flag cleared');
  assert.equal(h.sim.memory[0xF6004], 0, 'thinking sprite hidden');
  assert.ok(h.number('cui-think-frame @ .') > 0,
            'the search advanced the hourglass');
});

test('the promotion strip returns Q and clears', () => {
  h.type('0 sound-on? !', 100_000_000);
  const out = runKeys(h, 'cui-ask-promotion .', 'q', 200_000_000);
  assert.match(out, /81\s+ok/);
  assert.equal(cell(2, 44), 0x8000, 'promotion strip cleared');

  // Esc returns 0 and clears the pending move, so the next ask is not
  // labelled "Invalid move".
  h.type('-1 cui-pending !', 100_000_000);
  const esc = runKeys(h, 'cui-ask-promotion .', '\x1b', 200_000_000);
  assert.match(esc, /0\s+ok/);
  assert.equal(h.number('cui-pending @ .'), 0, 'pending move cleared');
});

test('a promotion is written as E2-E4=Q', () => {
  const out = h.type(
    '0 cui-total ! 5 advance c! 0x86 0x66 cui-hist! 0 cui-mv! type',
    100_000_000);
  assert.match(out, /E2-E4=Q/);
});

test('showing a move hides the source marker', () => {
  h.type('chessui-draw', 800_000_000);
  h.type('0 sound-on? !', 100_000_000);
  h.type('cui-pick', 100_000_000);
  assert.equal(h.sim.memory[0xF6002], 0x08A0, 'source marker shown');
  h.type('0x86 0x66 cui-show-move', 100_000_000);
  assert.equal(h.sim.memory[0xF6002], 0, 'source marker hidden after the move');
});

test('the cursor selects a source, animates and Tab moves focus', () => {
  h.type('chessui-draw', 800_000_000);

  // The cursor starts on e2.
  assert.equal(h.number('cui-cfile @ .'), 4, 'cursor file e');
  assert.equal(h.number('cui-crank @ .'), 6, 'cursor rank 2');

  h.type('cui-right');
  assert.equal(h.number('cui-cfile @ .'), 5, 'right moves one file');
  h.type('cui-left');
  assert.equal(h.number('cui-cfile @ .'), 4, 'left moves back');

  // First Enter selects e2: source marker (slot 1) and ants (group 1) show.
  h.type('cui-pick');
  assert.equal(h.number('cui-msrc @ .'), 0x86, 'e2 selected');
  assert.equal(h.sim.memory[0xF6002], 0x08A0, 'source sprite enabled at e2');
  assert.equal(h.sim.memory[0xF6003], 0x00E1, 'source marker uses group 0');
  assert.equal(h.sim.memory[0xF6000], 0x08A0, 'cursor sprite enabled at e2');
  assert.equal(h.sim.memory[0xF6001], 0x08E1, 'ants start on group 1');

  // A marching-ants step switches the cursor to the other dash group.
  h.type('cui-ants');
  assert.equal(h.sim.memory[0xF6001], 0x10E1, 'ants advanced to group 2');

  // Tab hides the board border and gives the transcript focus; Tab back
  // restores the cursor at the source selection.
  h.type('cui-tab');
  assert.equal(h.number('cui-focus @ .'), 1, 'transcript has focus');
  assert.equal(h.sim.memory[0xF6000], 0, 'board cursor hidden with focus off');
  h.type('cui-tab');
  assert.equal(h.number('cui-focus @ .'), 0, 'board has focus again');
  assert.equal(h.sim.memory[0xF6000], 0x08A0, 'cursor is visible again');

  // Esc cancels the source selection and returns to the solid cursor.
  h.type('cui-esc');
  assert.equal(h.sim.memory[0xF6002], 0, 'source marker hidden');
  assert.equal(h.sim.memory[0xF6000], 0x08A0, 'cursor still visible');
  assert.equal(h.sim.memory[0xF6001], 0x00E1, 'solid group 0');
  assert.equal(h.number('cui-msrc @ .'), 0, 'source cleared');
});

test('the clock counts down and times out', () => {
  h.type('chessui-draw', 800_000_000);
  assert.equal(cell(0, 56), 0x9037, 'W clock active');
  assert.equal(cell(0, 58), 0x9010, 'W 0');
  assert.equal(cell(0, 59), 0x9015, 'W 5');
  assert.equal(cell(0, 60), 0x901a, 'colon');
  assert.equal(cell(0, 67), 0x8010, 'B clock idle 0');

  h.type('59 cui-frame-count ! 0 cui-frame-last ! 300 clockw ! cui-clock-tick',
         100_000_000);
  assert.equal(h.number('clockw @ .'), 299, 'one second off the active clock');
  assert.equal(h.number('cui-frame-count @ .'), 0, 'frame counter wrapped');

  h.type('1 clockw ! 59 cui-frame-count ! 0 cui-frame-last ! cui-clock-tick',
         100_000_000);
  assert.equal(h.number('clockw @ .'), 0, 'clock reached zero');
  assert.equal(h.number('cui-timeout @ .'), 1, 'Black wins on time');
  assert.equal(h.number('endf @ .'), -1, 'game over');
  h.type('cui-game-over', 100_000_000);
  assert.equal(cell(21, 2), 0x9034, 'Time - Black wins');

  // A timeout during the human turn makes CUI-KEY return instead of waiting.
  const keyout = h.type('cui-key .', 100_000_000);
  assert.match(keyout, /0\s+ok/);
});

test('the attract banner hides the title and clock', () => {
  h.type('chessui-draw', 800_000_000);
  h.type('-1 cui-attract? ! 0 cui-drawn? ! cui-draw', 100_000_000);
  assert.equal(cell(0, 22), 0x9021, 'banner starts with A');
  assert.equal(cell(0, 56), 0x8000, 'clock hidden in attract');
  h.type('0 cui-attract? !', 100_000_000);
});

test('the palette and scene are restored', () => {
  const pal = h.number('0x6080 gfx@ .');
  const scene = h.number('0x200A gfx@ .');
  h.type('cui-save-state 0x1234 0x6080 gfx! 0x5678 0x200A gfx! cui-restore-state',
         100_000_000);
  assert.equal(h.number('0x6080 gfx@ .'), pal, 'text palette restored');
  assert.equal(h.number('0x200A gfx@ .'), scene, 'scene restored');
});

test('checkmate fires tata once', () => {
  h.type('chessui-draw', 800_000_000);
  h.type('0 sound-on? !', 100_000_000);
  h.type('-1 check c! -1 endf ! cui-game-over', 100_000_000);
  assert.equal(h.number('sfx-tata-count @ .'), 1, 'tata fired');
  h.type('cui-game-over', 100_000_000);
  assert.equal(h.number('sfx-tata-count @ .'), 1, 'tata did not repeat');
  h.type('0 check c! 0 endf !', 100_000_000);
});

test('the setup can choose Black and flips the board', () => {
  const out = runKeys(h, 'cui-setup', 'b', 200_000_000);
  assert.match(out, /ok/);
  assert.equal(h.number('compcolor @ .'), -1, 'computer is White');
  assert.equal(h.number('cui-flip? @ .'), -1, 'board flipped');

  h.type('chessui-draw', 800_000_000);
  // Read the tilemap before more console lines can paint over it.
  assert.equal(cell(17, 32), 0xac, 'black rook at display h8');
  assert.equal(cell(2, 5), 39, 'header starts with H');
  assert.equal(cell(3, 3), 243, 'rank 1 at the top');
  assert.equal(h.number('cui-cfile @ .'), 3, 'cursor starts on the e-file');
  assert.equal(h.number('4 6 cui-square-off .'), 0x35, 'display d7 is engine d7');
});
