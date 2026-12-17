// save-dict (COMPFORTH.md phase 3): capture the running dictionary as a DICT
// chain and boot it back.
//
// This boots the source image with a console, runs `s" boot-dict" save-dict`,
// then boots the saved flash with the shipping image. The second boot must
// take the snapshot path (no essentials/edit compile), reach the same `here`
// and wordlist head, and find the new chain in the directory.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { ROOT, makeIncludeResolver } from './helpers.js';
import {
  image, symbols, source, manifest, boot, directoryEntry,
  SLICE_WORDS, TYPES, SCREEN_BASE,
} from './dict-harness.js';

const DS_SEG = 0x1000;
const D = vm.runInThisContext('Deep16D16DImage');
const Simulator = vm.runInThisContext('Deep16Simulator');

// The capture boot needs the UART mirror to type at the console. It is the
// same kernel with CONSOLE_MIRROR, which does not move a dictionary address;
// make_dicts asserts that, and the saved snapshot's build id makes the boot
// reject it if it ever does.
const mirror = D.assembleNano({
  kernel: fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
  softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
  forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
  bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
  illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
  defines: { D16D: 1, CONSOLE_MIRROR: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
});
mirror.words[symbols.image_build_id] = image.words[symbols.image_build_id];
mirror.words[symbols.image_build_id + 1] = image.words[symbols.image_build_id + 1];

function capture() {
  const sim = new Simulator();
  D.scatterD16SEG(mirror.words, {
    bdos: mirror.bdos, sys: mirror.sys, bios: mirror.bios, memory: sim.memory,
    headerRanges: mirror.headerRanges, dictFree: mirror.dictFree,
  });
  sim.spiFlash.mem.set(source.bytes, SCREEN_BASE);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;

  let out = '';
  const drain = () => {
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  };
  const pump = (cap, done) => {
    for (let i = 0; i < cap && !done(); i++) {
      sim.step();
      drain();
    }
    return done();
  };
  if (!pump(80_000_000, () => out.endsWith('\n> '))) {
    throw new Error('the source image did not reach the prompt');
  }
  const from = out.length;
  for (const ch of 's" boot-dict" save-dict\n') {
    sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  }
  if (!pump(300_000_000, () => out.slice(from).includes('saved ') &&
                                out.slice(from).includes('\r\n> '))) {
    throw new Error('save-dict did not finish: ' + JSON.stringify(out.slice(from).slice(-200)));
  }
  assert.match(out.slice(from), /saved \d+ words in \d+ slices/);
  return { flash: Buffer.from(sim.spiFlash.mem.subarray(SCREEN_BASE)), out: out.slice(from) };
}

const saved = capture();

test('save-dict writes a chain the directory names', () => {
  const entry = directoryEntry(saved.flash, 'boot-dict');
  assert.ok(entry, 'the directory lists boot-dict');
  assert.equal(entry.type, TYPES.DICT, 'DICT type');
  assert.ok(entry.first >= source.manifest.slices,
            `the new chain starts past the source image (${entry.first})`);
  const head = entry.first * SLICE_WORDS;
  const word = (a) => saved.flash[a * 2] | (saved.flash[a * 2 + 1] << 8);
  assert.equal((word(head) >> 12) & 0xf, 5, 'slice magic');
  assert.equal(word(head) & 0xff, TYPES.DICT, 'first slice is DICT');
});

test('the saved chain boots as a snapshot and reaches the same dictionary', () => {
  const run = boot(saved.flash);
  // The shipping boot loads the Forth utilities after the menu, so the saved
  // chain (captured at the prompt) carries them too. A fresh source boot with
  // the same kernel must reach the same `here` and wordlist head.
  const baseline = boot(source.bytes);
  assert.equal(run.dp, baseline.dp, 'here matches the fresh boot');
  assert.equal(run.headValue, baseline.headValue, 'the head matches');
  // A profile is a running-state capture, so mutable boot cells may differ
  // from a fresh source boot; `here` and the wordlist head must not.
  // The boot menu adds a fixed slice load and its wait to both paths.
  assert.ok(run.steps < baseline.steps * 0.85,
            `saved snapshot ${run.steps} vs source ${baseline.steps}`);
});
