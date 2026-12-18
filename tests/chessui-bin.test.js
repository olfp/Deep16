// The chess GUI binary pack on the IF volume.
//
// CHESSUI.BIN is one typed 0xD16F PACKED object loaded into segment 0xD000 by
// chessui.fth (art tables followed by the sound cue table). The retired
// fitdemo pack is kept in archive/fitdemo/FITDEMO.BIN and is not on IF.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  CHESSUI_ART_DATA, CHESSUI_MAGIC, CHESSUI_OFFSETS, CHESSUI_SEGMENT,
  CHESSUI_SOUND, CHESSUI_TOTAL_WORDS, buildChessuiWords, readChessuiArtWords,
} from '../scripts/make_chessui_bin.mjs';
import { CHESSUI_FILE, typedFile } from '../scripts/make_if_content.mjs';
import { buildAssetWords } from '../scripts/make_flash_assets.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const IF_DIR = path.join(ROOT, 'artifacts', 'if');

test('the chessui payload has the documented header and section offsets', () => {
  const words = buildChessuiWords();
  assert.equal(words.length, CHESSUI_TOTAL_WORDS);
  assert.equal(words[0], CHESSUI_MAGIC);
  assert.equal(words[1], 1);
  assert.equal(words[2], 206, '206 art tiles');
  assert.equal(words[3], 206);
  assert.equal(words[4], 206 * 32);
  assert.equal(words[5], 208);
  assert.equal(words[6], 4 * 256);
  assert.equal(words[7], 512);
  assert.equal(words[8], 9);
  assert.equal(CHESSUI_OFFSETS.slots, 9);
  assert.equal(CHESSUI_OFFSETS.art, 215);
  assert.equal(CHESSUI_OFFSETS.cells, 6807);
  assert.equal(CHESSUI_OFFSETS.hourglass, 7015);
  assert.equal(CHESSUI_OFFSETS.italic, 8039);
  assert.equal(CHESSUI_OFFSETS.sound, 8551);

  const raw = readChessuiArtWords();
  const art = words.slice(9, CHESSUI_OFFSETS.sound);
  assert.deepEqual(art, raw, 'all art words come from the binary art source');
  assert.deepEqual(words.slice(CHESSUI_OFFSETS.slots, CHESSUI_OFFSETS.slots + 4),
                   [25, 26, 27, 28]);
  assert.equal(words[CHESSUI_OFFSETS.cells], 49);
  assert.deepEqual(words.slice(CHESSUI_OFFSETS.sound), [
    CHESSUI_SOUND.moveFreq, CHESSUI_SOUND.moveSamples,
    CHESSUI_SOUND.errorHi, CHESSUI_SOUND.errorSpan, CHESSUI_SOUND.errorSamples,
    CHESSUI_SOUND.tataFreq1, CHESSUI_SOUND.tataSamples1,
    CHESSUI_SOUND.tataFreq2, CHESSUI_SOUND.tataSamples2,
  ]);
  assert.ok(fs.existsSync(CHESSUI_ART_DATA), 'canonical art binary exists');
});

test('the IF volume carries CHESSUI.BIN and keeps the fitdemo asset archived', () => {
  const words = buildChessuiWords();
  const expected = typedFile({
    type: 8, flags: 0, words, segment: CHESSUI_SEGMENT,
  });
  assert.deepEqual(fs.readFileSync(path.join(IF_DIR, CHESSUI_FILE)), expected);
  assert.ok(!fs.existsSync(path.join(IF_DIR, 'CHESSART.FTH')));
  assert.ok(!fs.existsSync(path.join(IF_DIR, 'CHESSSND.FTH')));
  assert.ok(!fs.existsSync(path.join(IF_DIR, 'FITDEMO.BIN')));
  assert.ok(!fs.existsSync(path.join(IF_DIR, 'ASSETS.BIN')));

  const assets = buildAssetWords();
  const assetWords = [assets.tiles.length, assets.sprites.length,
                      assets.palette.length,
                      ...assets.tiles, ...assets.sprites, ...assets.palette];
  const expectedAssets = typedFile({ type: 8, flags: 0, words: assetWords });
  assert.deepEqual(
    fs.readFileSync(path.join(ROOT, 'archive', 'fitdemo', 'FITDEMO.BIN')),
    expectedAssets);
});
