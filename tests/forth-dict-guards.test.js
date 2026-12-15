// The DICT guard fallbacks: a snapshot from another build, and a corrupt data
// check. Both must reach the same `here` and wordlist head as the source boot.
// The manifest records the captured end and head value, so no extra boot is
// needed here.
import test from 'node:test';
import assert from 'node:assert/strict';
import { boot, directoryEntry, shipped, manifest, SLICE_WORDS, withStartMode } from './dict-harness.js';

const end = manifest.snapshot.end;
const headValue = manifest.snapshot.head_value ?? null;

function corrupted(cell, value) {
  const bad = Buffer.from(withStartMode(shipped, 0));
  const entry = directoryEntry(shipped, 'boot-dict');
  const meta = (entry.first * SLICE_WORDS + 8) * 2;
  bad.writeUInt16LE(value, meta + cell * 2);
  return bad;
}

function metaCell(cell) {
  const entry = directoryEntry(shipped, 'boot-dict');
  return shipped.readUInt16LE((entry.first * SLICE_WORDS + 8 + cell) * 2);
}

test('a snapshot from another build falls back to the sources', () => {
  const run = boot(corrupted(11, metaCell(11) ^ 0xffff), { noUtil: true });
  assert.equal(run.dp, end, 'the source path reaches the captured here');
});

test('a bad data check falls back and leaves the source dictionary', () => {
  const run = boot(corrupted(15, metaCell(15) ^ 0xffff), { noUtil: true });
  assert.equal(run.dp, end, 'the source path reaches the captured here');
  if (headValue !== null) {
    assert.equal(run.headValue, headValue, 'the head is unchanged');
  }
});
