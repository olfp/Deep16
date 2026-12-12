// The `chess` slice: CHESS.F preprocessed for this dialect, shipped as a
// demand-loaded TEXT object (screens/flash/chess.fth, built by
// research/chess/prep_chess.py). Loading it must reach the prompt and leave
// the engine's words defined; it is not loaded at boot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest } from './dict-harness.js';

const h = bootConsole(shipped);

test('the image lists a chess object', () => {
  const o = manifest.objects.chess;
  assert.ok(o, 'manifest.objects.chess');
  assert.ok(o.count >= 2, `the source needs several slices, got ${o.count}`);
  assert.ok(o.chars > 20000, `expected the full source, got ${o.chars} chars`);
});

test('s" chess" need loads the engine', () => {
  // CHESS.F sets HEX for its own literals and leaves it set, so ask
  // decimal explicitly before reading a cell count back.
  const before = Number(h.type('decimal unused .').match(/(\d+)\s+ok/)[1]);
  const out = h.type('s" chess" need', 400_000_000);
  assert.match(out, /Loading chess/);
  assert.match(out, /ok/);
  const after = Number(h.type('decimal unused .').match(/(\d+)\s+ok/)[1]);
  assert.ok(after < before, `the load used cells: ${before} -> ${after}`);
  // The move generator and the deferred hook the search installs on it.
  assert.match(h.type("' piecemove ."), /ok/);
  assert.match(h.type("' allmoves ."), /ok/);
  assert.match(h.type('defer'), /ok/);
});
