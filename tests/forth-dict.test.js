// Precompiled dictionary snapshots (COMPFORTH.md phase 1).
//
// The shipped slice image carries a `boot-dict` DICT chain captured by
// scripts/make_dicts.mjs. This boots the board image twice: from source slices
// and from the shipped image, and checks that the snapshot takes over, that it
// reaches the same dictionary state, and that a bad build id falls back.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { loadBrowserScripts, ROOT } from './helpers.js';
import { buildSlices, SCREEN_BASE, SLICE_WORDS, TYPES } from '../scripts/make_slices.mjs';

process.env.D16NANO = '1';
process.env.D16D = '1';
process.env.D16SEG = '1';
const { buildImage } = await import('../scripts/make_image.mjs');

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_linker.js',
                   'js/deep16_simulator.js', 'js/deep16_d16d_image.js');
const Deep16D16DImage = vm.runInThisContext('Deep16D16DImage');
const Deep16Simulator = vm.runInThisContext('Deep16Simulator');

const DS_SEG = 0x1000;
const image = buildImage();
const kernel = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
const symbols = Deep16D16DImage.assembleNano({
  kernel,
  softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
  forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
  bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
  illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
  defines: { D16D: 1 },
}).result.symbols;

const shipped = fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.bin'));
const source = buildSlices();

// Boot the shipping image and stop when the kernel polls the keyboard.
function boot(bytes) {
  const sim = new Deep16Simulator();
  Deep16D16DImage.scatterD16SEG(image.words, {
    bdos: image.bdos, sys: image.sys, memory: sim.memory,
    headerRanges: image.headerRanges, dictFree: image.dictFree,
  });
  sim.spiFlash.mem.set(bytes, SCREEN_BASE);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;
  const waiting = () => sim.registers[15] >= symbols.rl_getstr &&
                        sim.registers[15] < symbols.rl_no_space;
  let steps = 0;
  for (let i = 0; i < 80_000_000; i++) {
    sim.step();
    steps++;
    if (steps > 1000 && waiting()) break;
    if (!sim.running) throw new Error(`stopped at 0x${sim.registers[15].toString(16)}`);
  }
  if (!waiting()) throw new Error('did not reach the interactive prompt');
  return {
    steps,
    ds: (addr) => sim.memory[(DS_SEG << 4) + addr],
  };
}

function directoryEntry(bytes, name) {
  for (let i = 0; i < 255; i++) {
    const at = 16 + i * 16;
    let n = '';
    for (let k = 0; k < 12 && bytes[at + 4 + k]; k++) n += String.fromCharCode(bytes[at + 4 + k]);
    if (n === name) return { type: bytes[at] & 0xff, first: bytes.readUInt16LE(at + 2) };
  }
  return null;
}

const baseline = boot(source.bytes);
const snapshot = boot(shipped);

test('the shipped image is the source image plus a boot-dict chain', () => {
  assert.ok(shipped.length > source.bytes.length, 'the snapshot adds slices');
  assert.equal(shipped.length % 4096, 0);
  // Slice 0's directory gains the boot-dict entry; every other source slice
  // must be byte-for-byte the source image.
  assert.deepEqual(shipped.subarray(4096, source.bytes.length),
                   source.bytes.subarray(4096), 'the source slices are unchanged');
  const entry = directoryEntry(shipped, 'boot-dict');
  assert.ok(entry, 'the directory lists boot-dict');
  assert.equal(entry.type, TYPES.DICT, 'DICT type');
  assert.equal(entry.first, source.manifest.slices, 'the chain follows the source image');
  const head = entry.first * SLICE_WORDS;
  assert.equal((shipped.readUInt16LE(head * 2) >> 12) & 0xf, 5, 'slice magic');
  assert.equal(shipped.readUInt16LE(head * 2) & 0xff, TYPES.DICT, 'first slice is DICT');
});

test('the snapshot boot reaches the same dictionary and is faster', () => {
  assert.equal(snapshot.ds(symbols.dp_var), baseline.ds(symbols.dp_var),
               'here matches the source boot');
  const headCell = baseline.ds(symbols.current);
  assert.equal(snapshot.ds(headCell), baseline.ds(headCell),
               'the wordlist head matches');
  const start = snapshot.ds(symbols.dp_var);   // both end at the same cell
  assert.ok(start > 0x4000);
  assert.ok(snapshot.steps < baseline.steps * 0.75,
            `snapshot ${snapshot.steps} vs source ${baseline.steps}`);
});

function corrupted(cell, value) {
  const bad = Buffer.from(shipped);
  const entry = directoryEntry(shipped, 'boot-dict');
  const meta = (entry.first * SLICE_WORDS + 8) * 2;
  bad.writeUInt16LE(value, meta + cell * 2);
  return bad;
}

test('a snapshot from another build falls back to the sources', () => {
  const entry = directoryEntry(shipped, 'boot-dict');
  const meta = (entry.first * SLICE_WORDS + 8) * 2;
  const bad = corrupted(11, shipped.readUInt16LE(meta + 2 * 11) ^ 0xffff);
  const run = boot(bad);
  assert.equal(run.ds(symbols.dp_var), baseline.ds(symbols.dp_var),
               'the source path still reaches the same here');
  assert.ok(run.steps > snapshot.steps, 'the fallback did not use the snapshot');
});

test('a bad data check falls back and leaves the source dictionary', () => {
  const entry = directoryEntry(shipped, 'boot-dict');
  const meta = (entry.first * SLICE_WORDS + 8) * 2;
  const bad = corrupted(15, shipped.readUInt16LE(meta + 2 * 15) ^ 0xffff);
  const run = boot(bad);
  assert.equal(run.ds(symbols.dp_var), baseline.ds(symbols.dp_var));
  const headCell = baseline.ds(symbols.current);
  assert.equal(run.ds(headCell), baseline.ds(headCell), 'the head is unchanged');
});
