// Precompiled dictionary snapshots (COMPFORTH.md phase 1).
//
// The shipped slice image carries a `boot-dict` DICT chain captured by
// scripts/make_dicts.mjs, right after the `dict` loader at the top of the
// image. This boots the board image from source slices and from the shipped
// image, and checks that the snapshot takes over and reaches the same state.
// The guard fallbacks live in tests/forth-dict-guards.test.js so each process
// keeps at most two simulator memories alive.
import test from 'node:test';
import assert from 'node:assert/strict';
import { boot, directoryEntry, shipped, source, manifest, BASE, SLICE_WORDS, TYPES } from './dict-harness.js';

const baseline = boot(source.bytes, { noUtil: true });
const snapshot = boot(shipped, { noUtil: true });

test('the shipped image is the source image plus the DICT chains and heap', () => {
  assert.ok(shipped.length > source.bytes.length, 'the snapshot adds slices');
  assert.equal(shipped.length % 4096, 0);
  const entry = directoryEntry(shipped, 'boot-dict');
  assert.ok(entry, 'the directory lists boot-dict');
  assert.equal(entry.type, TYPES.DICT, 'DICT type');
  const dict = source.manifest.objects.dict;
  assert.equal(entry.first, dict.first + dict.count,
               'the boot chain sits right after the dict loader');
  // Slice 0's directory gains the entries; the chains are spliced in after the
  // dict object, so the other source slices are byte-for-byte unchanged.
  const at = entry.first * 4096;
  const chainSlices = manifest.dicts.reduce((n, d) => n + d.count, 0)
    + manifest.objects['lila-heap'].count;
  const chainBytes = shipped.length - source.bytes.length;
  assert.equal(chainBytes, chainSlices * 4096, 'the chains and heap are the only insertion');
  assert.equal(Buffer.compare(shipped.subarray(4096, at), source.bytes.subarray(4096, at)), 0,
               'the slices before the chain are unchanged');
  // The slices after it carry absolute link fields, so they are rebuilt with
  // the new indices rather than copied; the directory still names them all.
  for (const name of ['start', 'bdos', 'dict', 'essentials', 'utilities', 'lila', 'asm', 'bootmenu', 'lila-heap']) {
    assert.ok(directoryEntry(shipped, name), `${name} is still in the directory`);
  }
  const heap = directoryEntry(shipped, 'lila-heap');
  assert.equal(heap.type, TYPES.HEAP, 'the library heap is a HEAP object');
  assert.ok(manifest.objects['lila-heap'].words >= 20000, 'the snapshot carries the heap');
  for (const d of manifest.dicts) {
    const e = directoryEntry(shipped, d.name);
    assert.ok(e, `the directory lists ${d.name}`);
    assert.equal(e.type, TYPES.DICT, `${d.name} is a DICT`);
    assert.equal(e.first, d.first, `${d.name} first slice`);
  }
  const head = entry.first * SLICE_WORDS;
  assert.equal((shipped.readUInt16LE(head * 2) >> 12) & 0xf, 5, 'slice magic');
  assert.equal(shipped.readUInt16LE(head * 2) & 0xff, TYPES.DICT, 'first slice is DICT');
});

test('the snapshot boot reaches the same dictionary and is faster', () => {
  assert.equal(snapshot.dp, baseline.dp, 'here matches the source boot');
  assert.equal(snapshot.headValue, baseline.headValue, 'the wordlist head matches');
  const start = manifest.snapshot.start;
  const count = manifest.snapshot.words;
  for (let i = 0; i < count; i++) {
    assert.equal(snapshot.words[start - BASE + i], baseline.words[start - BASE + i],
                 `cell 0x${(start + i).toString(16)}`);
  }
  // The boot menu adds a fixed slice load and its wait to both paths.
  assert.ok(snapshot.steps < baseline.steps * 0.85,
            `snapshot ${snapshot.steps} vs source ${baseline.steps}`);
});
