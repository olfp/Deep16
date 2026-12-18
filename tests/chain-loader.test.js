// The re-entrant slice loader: a slice may call NEED for another object while
// the outer slice is still being evaluated. The kernel SCREEN evaluates each
// slice in place in slice-buf, so without the reload a nested load would
// overwrite the text the outer slice is still reading.
//
// The image built here appends three tiny fixtures after chessui:
//   chain-a  needs chain-b, then defines chain-a-word
//   chain-b  needs chain-c, then defines chain-b-word
//   chain-c  defines chain-c-word
// chain-a -> chain-b is the one supported nested level. chain-b -> chain-c is
// a third level, so it must report `chain: too deep` and let chain-b continue.

import test from 'node:test';
import assert from 'node:assert/strict';

import { bootConsole } from './dict-harness.js';
import { buildSlices } from '../scripts/make_slices.mjs';

const chainA = [
  's" chain-b" need',
  ': chain-a-word 0x1234 ;',
  '." outer after" cr',
  '',
].join('\n');

const chainB = [
  's" chain-c" need',
  ': chain-b-word 0x5678 ;',
  '." inner after" cr',
  '',
].join('\n');

const chainC = [
  ': chain-c-word 0x9abc ;',
  '',
].join('\n');

const image = buildSlices({
  extra: [
    { name: 'chain-a', source: chainA },
    { name: 'chain-b', source: chainB },
    { name: 'chain-c', source: chainC },
  ],
});

test('a slice may need another slice and keep running', () => {
  const h = bootConsole(image.bytes, { directForth: true });
  const out = h.type('s" chain-a" need', 900_000_000);

  // Both slices loaded, and the outer slice ran its text after the NEED.
  assert.match(out, /Loading chain-a/);
  assert.match(out, /Loading chain-b/);
  assert.match(out, /outer after/);
  assert.match(out, /inner after/);

  // The deeper chain-c is refused before it touches slice-buf, so chain-b
  // still runs its text after the NEED.
  assert.match(out, /chain: too deep/);

  // Words from the nested slice and from the outer slice both exist.
  // 0x1234 + 0x5678 = 0x68ac = 26796.
  const sum = h.type('chain-b-word chain-a-word + .');
  assert.match(sum, /26796\s+ok/);

  // Nothing from the third level was defined: it never ran.
  const missing = h.type('chain-c-word');
  assert.match(missing, /undefined word: chain-c-word/);
});

test('load is need with the same re-entrant chain path', () => {
  // LOAD is only NEED without the boot-loaded shortcut. Typed at the console,
  // it must take the same CHAIN path so the nested NEED inside chain-a keeps
  // the outer text alive.
  const h = bootConsole(image.bytes, { directForth: true });
  const out = h.type('load chain-a', 900_000_000);

  assert.match(out, /Loading chain-a/);
  assert.match(out, /Loading chain-b/);
  assert.match(out, /outer after/);
  assert.match(out, /inner after/);
  assert.match(out, /chain: too deep/);

  // Both words exist after the LOAD-driven nested load.
  const sum = h.type('chain-b-word chain-a-word + .');
  assert.match(sum, /26796\s+ok/);
});
