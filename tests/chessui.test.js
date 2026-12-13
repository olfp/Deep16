// The chess UI slice: engine + art pack + static tile-GUI screen.
//
// M1 of CHESSGUI.md: load the engine, install the 32x30 art, initialise the
// board and draw the chrome/start position.  The blocking `chessui` word is
// not called; the test uses `chessui-draw`.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest } from './dict-harness.js';

const h = bootConsole(shipped);
const cell = (row, col) => h.sim.memory[0xF1000 + row * 82 + col] & 0xFFFF;

test('the image lists chessui and its art', () => {
  assert.ok(manifest.objects.chessui, 'manifest.objects.chessui');
  assert.ok(manifest.objects['chessui-art'], 'manifest.objects.chessui-art');
  assert.ok(manifest.objects.chessui.chars > 3000,
            `chessui chars ${manifest.objects.chessui.chars}`);
  assert.ok(manifest.objects['chessui-art'].chars > 50000,
            `chessui-art chars ${manifest.objects['chessui-art'].chars}`);
});

test('chessui-draw builds the static screen and start board', () => {
  // One command: the slice NEEDs the engine and the art pack itself.
  const loaded = h.type('s" chessui" need', 2_000_000_000);
  assert.match(loaded, /ok/);
  assert.match(loaded, /Loading chess/);
  assert.match(loaded, /Loading chessui-art/);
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
});
