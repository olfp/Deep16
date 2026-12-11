// The Asm module DICT delta. The boot baseline loads, then `asm-dict` restores
// the assembler words at the same post-boot `here` and `code-base` works.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest, symbols, withStartMode } from './dict-harness.js';

const h = bootConsole(withStartMode(shipped, 0), { noUtil: true });
const baseHere = h.ds(symbols.dp_var);
const util = manifest.snapshot.deltas.find((d) => d.name === 'util-dict');
const delta = manifest.snapshot.deltas.find((d) => d.name === 'asm-dict');

test('the asm delta starts at the util-dict end', () => {
  assert.equal(baseHere, manifest.snapshot.end);
  assert.ok(util && delta, 'the manifest records util-dict and asm-dict');
  assert.equal(util.start, baseHere, 'util-dict starts at the base end');
  assert.equal(delta.start, util.end, 'asm-dict starts at the util end');
});

test('asm-dict restores the assembler at the recorded end', () => {
  h.type('s" util-dict" load-dict drop');
  assert.equal(h.ds(symbols.dp_var), util.end, 'util-dict restored');
  const load = h.type('s" asm-dict" load-dict .');
  assert.match(load, /-1\s+ok/);
  assert.equal(h.ds(symbols.dp_var), delta.end, 'here is the delta end');
  assert.equal(h.number('dict-err @ .'), 0, 'no guard failed');
  assert.equal(h.number('code-base .'), -32768, 'the assembler words are present');
  assert.equal(h.number('code-here @ .'), -32768, 'the code pointer is initialised');
});
