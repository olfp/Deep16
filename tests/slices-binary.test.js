// The type-4 binary slice: Pac-Man, Flappy and Frogger stored in config flash
// instead of being baked into the image. Pole and its timing harness are
// opt-in because Pole is developer-only. Payload cell 0 is
// the magic, then version, entry offset and word count, then the block words
// (which include the tile pack at 0x1000). A block may span linked
// continuation slices.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildSlices, SLICE_WORDS, SLICE_PAYLOAD, TYPES, BINARY_MAGIC, BINARY_VERSION,
  FLAG_APP, FLAG_GAME,
} from '../scripts/make_slices.mjs';
import { buildPacman, buildPole, buildPoleBench, buildTed } from '../scripts/make_showcase.mjs';

function payloadWord(words, first, i) {
  const n = Math.floor(i / SLICE_PAYLOAD);
  return words[(first + n) * SLICE_WORDS + 8 + (i % SLICE_PAYLOAD)];
}

test('the pacman block is a valid binary slice', () => {
  const { words, manifest } = buildSlices();
  const man = manifest.objects.pacman;
  assert.ok(man, 'the directory lists pacman');
  assert.ok(man.count >= 1, 'at least one slice');
  const base = man.first * SLICE_WORDS;
  assert.equal(words[base] & 0xff, TYPES.BINARY, 'slice type is binary');
  assert.equal((words[base] >> 8) & 0xf, FLAG_APP | FLAG_GAME,
               'the game flag is in the slice header');
  assert.equal(words[base + 8], BINARY_MAGIC, 'payload magic');
  assert.equal(words[base + 9], BINARY_VERSION, 'payload version');
  assert.equal(words[base + 10], 0, 'entry offset');
  assert.equal(words[base + 11], man.words, 'word count matches the manifest');
  assert.equal(words[base + 12], 0x5000, 'load segment');
  const pac = buildPacman();
  assert.equal(man.words, pac.max + 1);
  for (const [addr, value] of pac.words) {
    assert.equal(payloadWord(words, man.first, 5 + addr), value,
                 `word 0x${addr.toString(16)}`);
  }
});

test('the ted editor block is a valid runnable app slice', () => {
  const { words, manifest } = buildSlices();
  const man = manifest.objects.ted;
  assert.ok(man, 'the directory lists ted');
  assert.ok(man.count >= 1, 'at least one slice');
  const base = man.first * SLICE_WORDS;
  assert.equal(words[base] & 0xff, TYPES.BINARY, 'slice type is binary');
  assert.equal((words[base] >> 8) & 0xf, FLAG_APP,
               'ted carries the app flag and not the game flag');
  assert.equal(words[base + 8], BINARY_MAGIC, 'payload magic');
  assert.equal(words[base + 9], BINARY_VERSION, 'payload version');
  assert.equal(words[base + 10], 0, 'entry offset');
  assert.equal(words[base + 11], man.words, 'word count matches the manifest');
  assert.equal(words[base + 12], 0x7000, 'load segment');
  const block = buildTed();
  assert.equal(man.words, block.max + 1);
  for (const [addr, value] of block.words) {
    assert.equal(payloadWord(words, man.first, 5 + addr), value,
                 `word 0x${addr.toString(16)}`);
  }
});

test('the BDOS chapter is a SYSTEM slice right after start', () => {
  const { words, manifest } = buildSlices();
  const man = manifest.objects.bdos;
  assert.ok(man, 'the directory lists bdos');
  assert.equal(man.first, manifest.objects.start.first + manifest.objects.start.count,
               'bdos follows start');
  assert.ok(man.count >= 1, 'the chapter fits its slices');
  const base = man.first * SLICE_WORDS;
  assert.equal(words[base] & 0xff, TYPES.SYSTEM, 'slice type is system');
  assert.equal(words[base] & 0x8000, 0x8000, 'the system slice is write protected');
  assert.equal(words[base + 8], BINARY_MAGIC, 'payload magic');
  assert.equal(words[base + 9], BINARY_VERSION, 'payload version');
  assert.equal(words[base + 10], 0, 'entry offset');
  assert.equal(words[base + 11], man.words, 'word count matches the manifest');
  assert.equal(words[base + 12], 0x4000, 'load segment');
});

for (const [name, build] of [['pole', buildPole], ['polebench', buildPoleBench]]) {
  test(`the ${name} block is a valid binary slice`, () => {
    const { words, manifest } = buildSlices({ includePole: true });
    const man = manifest.objects[name];
    assert.ok(man, `the directory lists ${name}`);
    assert.ok(man.count >= 1, 'at least one slice');
    const base = man.first * SLICE_WORDS;
    assert.equal(words[base] & 0xff, TYPES.BINARY, 'slice type is binary');
    assert.equal(words[base + 8], BINARY_MAGIC, 'payload magic');
    assert.equal(words[base + 9], BINARY_VERSION, 'payload version');
    assert.equal(words[base + 10], 0, 'entry offset');
    assert.equal(words[base + 11], man.words, 'word count matches the manifest');
    assert.equal(words[base + 12], 0x7000, 'load segment');
    const block = build();
    assert.equal(man.words, block.max + 1);
    // The block carries its art, so it spans several slices: the loader
    // follows the link and copies the continuations.
    assert.ok(man.count > 1, `${name} carries its art and spans several slices`);
    for (const [addr, value] of block.words) {
      assert.equal(payloadWord(words, man.first, 5 + addr), value,
                   `word 0x${addr.toString(16)}`);
    }
  });
}

test('the default image excludes the pole objects', () => {
  const shipped = buildSlices();
  const full = buildSlices({ includePole: true });
  assert.equal(shipped.manifest.objects.pole, undefined);
  assert.equal(shipped.manifest.objects.polebench, undefined);
  assert.equal(full.manifest.slices, shipped.manifest.slices + 10,
    'opting in adds the two five-slice pole blocks');
  // The directory must not name them either.
  const dir = shipped.words.slice(0, SLICE_WORDS);
  const names = [];
  for (let i = 0; i < 255; i++) {
    const type = dir[8 + i * 8] & 0xff;
    if (type === 0xff) break;
    const name = [];
    for (let c = 0; c < 6; c++) {
      const w = dir[8 + i * 8 + 2 + c];
      for (const b of [w & 0xff, w >> 8]) if (b) name.push(String.fromCharCode(b));
    }
    names.push(name.join(''));
  }
  assert.equal(names.includes('pole'), false);
  assert.equal(names.includes('polebench'), false);
});

test('the directory lists the apps and their flags', () => {
  const { words } = buildSlices();
  const dir = words.slice(0, SLICE_WORDS);
  const entries = [];
  for (let i = 0; i < 255; i++) {
    const type = dir[8 + i * 8] & 0xff;
    if (type === 0xff) break;
    const name = [];
    for (let c = 0; c < 6; c++) {
      const w = dir[8 + i * 8 + 2 + c];
      for (const b of [w & 0xff, w >> 8]) if (b) name.push(String.fromCharCode(b));
    }
    entries.push({ type, flags: (dir[8 + i * 8] >> 8) & 0xf, name: name.join('') });
  }
  const apps = entries.filter((e) => e.flags & FLAG_APP).map((e) => e.name);
  assert.deepEqual(apps.sort(), ['bdos', 'flappy', 'frogger', 'pacman', 'ted']);
  const games = entries.filter((e) => e.type === TYPES.BINARY && (e.flags & FLAG_GAME))
    .map((e) => e.name);
  assert.deepEqual(games.sort(), ['flappy', 'frogger', 'pacman'],
                   'the game flag marks exactly the games');
  assert.ok(entries.some((e) => e.name === 'games' && e.type === TYPES.TEXT));
  assert.equal(entries.some((e) => e.name === 'ps2host'), false, 'the sender lives in the BIOS');
});

test('the shipping image write-protects every BF slice except the start chain', () => {
  const { words, manifest } = buildSlices();
  const start = manifest.objects.start;
  for (let i = 0; i < manifest.slices; i++) {
    const wp = (words[i * SLICE_WORDS] & 0x8000) !== 0;
    const inStart = i >= start.first && i < start.first + start.count;
    assert.equal(wp, !inStart, `slice ${i} WP`);
  }
  assert.equal(manifest.write_protected, true);
  const writable = buildSlices({ wp: false });
  for (let i = 0; i < writable.manifest.slices; i++)
    assert.equal(writable.words[i * SLICE_WORDS] & 0x8000, 0, `writable slice ${i}`);
});
