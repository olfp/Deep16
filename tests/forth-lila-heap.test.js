// The precompiled Lila library heap: a fresh session runs !lib as its first
// line, so the fixed-address snapshot is restored instead of compiling the
// three source slices.  A slow source path would show dots and millions of
// steps; the fast path prints Loading, then library loaded.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, withStartMode } from './dict-harness.js';

const h = bootConsole(withStartMode(shipped, 3), { noUtil: true, ready: 'Lila ready.' });

test('a fresh session restores the library heap instead of compiling it', () => {
  const steps0 = h.steps();
  const start = h.out().length;
  for (const ch of '!lib\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(120_000_000, () => h.out().slice(start).includes('library loaded')),
            'the snapshot loads');
  assert.match(h.out().slice(start), /Loading lila-lib/);
  assert.ok(h.steps() - steps0 < 120_000_000,
            `the snapshot took ${h.steps() - steps0} steps`);
  assert.equal((h.out().slice(start).match(/\./g) || []).length, 0,
               'the source-compile progress dots are not printed');
});

test('the restored library answers its functions', () => {
  const start = h.out().length;
  for (const ch of 'print(math["abs"](-3), math["floor"](1.8), string.upper("aBc"))\n') {
    h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  }
  assert.ok(h.pump(20_000_000, () => h.out().slice(start).includes('3\t1\tABC')),
            'math/string from the restored heap');
  const prog = h.out().length;
  for (const ch of '10 print(7)\n!run\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(20_000_000, () => h.out().slice(prog).includes('7')),
            'the program buffer still works after the heap restore');
  const again = h.out().length;
  for (const ch of '!lib\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(5_000_000, () => h.out().slice(again).includes('library is loaded')),
            'a second !lib reports the loaded library');
});
