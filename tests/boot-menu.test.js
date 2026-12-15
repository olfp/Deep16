// The boot path is selected by the first line of `start`:
//   0 base only, 1 Forth, 2 Forth+Asm, 3 Lila.
// The menu is gone; these tests rewrite the start slice and boot each mode.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest, symbols, withStartMode } from './dict-harness.js';

const utilDelta = manifest.snapshot.deltas.find((d) => d.name === 'util-dict');
const asmDelta = manifest.snapshot.deltas.find((d) => d.name === 'asm-dict');

const forth = bootConsole(shipped, { noUtil: true });
test('start-mode 1 boots Forth with util-dict and reaches the prompt', () => {
  assert.equal(forth.ds(symbols.dp_var), utilDelta.end, 'here is the util end');
  assert.match(forth.out(), /> $/);
});

test('start-mode 2 boots Forth+Asm', () => {
  const h = bootConsole(withStartMode(shipped, 2), { noUtil: true });
  assert.equal(h.ds(symbols.dp_var), asmDelta.end, 'here is the asm end');
  assert.equal(h.number('code-base .'), -32768, 'the assembler is loaded');
});

test('start-mode 3 boots Lila', () => {
  const h = bootConsole(withStartMode(shipped, 3), { noUtil: true, ready: 'Lila ready.' });
  assert.ok(h.out().includes('Lila ready.'), 'the Lila session starts');
});
