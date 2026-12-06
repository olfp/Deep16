// The Asm module DICT delta. The boot baseline loads, then `asm-dict` restores
// the assembler words at the same post-boot `here` and `code-base` works.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest, symbols } from './dict-harness.js';

const h = bootConsole(shipped);
const baseHere = h.ds(symbols.dp_var);
const delta = manifest.snapshot.deltas.find((d) => d.name === 'asm-dict');

test('the asm delta starts at the post-boot dictionary', () => {
  assert.equal(baseHere, manifest.snapshot.end);
  assert.ok(delta, 'the manifest records asm-dict');
  assert.equal(delta.start, baseHere, 'the delta starts at the boot end');
});

test('asm-dict restores the assembler at the recorded end', () => {
  const load = h.type('s" asm-dict" load-dict .');
  assert.match(load, /-1\s+ok/);
  assert.equal(h.ds(symbols.dp_var), delta.end, 'here is the delta end');
  assert.equal(h.number('dict-err @ .'), 0, 'no guard failed');
  assert.equal(h.number('code-base .'), -32768, 'the assembler words are present');
  assert.equal(h.number('code-here @ .'), -32768, 'the code pointer is initialised');
});
