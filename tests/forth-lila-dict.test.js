// The Lila module DICT delta. Loading `lila-dict` at the post-boot `here`
// restores the compiler, runs h-init and leaves a working Lila session.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest, symbols } from './dict-harness.js';

const h = bootConsole(shipped, { noUtil: true });
const baseHere = h.ds(symbols.dp_var);
const delta = manifest.snapshot.deltas.find((d) => d.name === 'lila-dict');

test('the lila delta starts at the post-boot dictionary', () => {
  assert.equal(baseHere, manifest.snapshot.end);
  assert.ok(delta, 'the manifest records lila-dict');
  assert.equal(delta.start, baseHere, 'the delta starts at the boot end');
});

test('lila-dict restores the compiler and starts a session', () => {
  // Menu 2 is the device path: the boot question loads the DICT delta and
  // enters Lila directly.
  h.sim.tileStatus = 2;
  const from = h.out().length;
  for (const ch of 'boot-menu\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(10_000_000, () => h.out().slice(from).includes('0: Forth;')),
            'the boot menu appears');
  h.sim.kbdBuffer.push(0x32);           // 2: Lila
  assert.ok(h.pump(60_000_000, () => h.out().slice(from).includes('Lila ready.')),
            'the Lila session starts');
  assert.equal(h.ds(symbols.dp_var), delta.end, 'here is the delta end');
  for (const ch of 'print(2 + 3)\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(20_000_000, () => h.out().slice(from).includes('5')),
            'the restored compiler runs a program');
  for (const ch of '!quit\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(20_000_000, () => h.out().slice(from).includes('Lila ended.')),
            '!quit leaves the session');
  assert.ok(h.pump(10_000_000, () => h.out().slice(from).endsWith('\r\n> ')),
            'the Forth prompt returns');
  assert.equal(h.number('dict-err @ .'), 0, 'no guard failed');
  assert.ok(h.sim.running);
});
