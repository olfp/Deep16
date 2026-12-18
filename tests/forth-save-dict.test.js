// save-dict (COMPFORTH.md phase 3): capture the running dictionary as a DICT
// chain and boot it back.
//
// This boots the source image through the shell and FORTH.EXE, runs
// `s" boot-dict" save-dict`, then boots the saved flash with the shipping
// image. The second boot must take the snapshot path (no essentials/edit
// compile), reach the same `here` and wordlist head, and find the new chain in
// the directory.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  image, mirror, ifImage, symbols, source, manifest, boot, directoryEntry,
  SLICE_WORDS, TYPES, SCREEN_BASE, Deep16D16DImage, Deep16Simulator,
} from './dict-harness.js';

function capture() {
  const sim = new Deep16Simulator();
  Deep16D16DImage.scatterD16SEG(mirror.words, {
    bdos: mirror.bdos, sys: mirror.sys, bios: mirror.bios, memory: sim.memory,
    headerRanges: mirror.headerRanges, dictFree: mirror.dictFree,
  });
  sim.spiFlash.mem.set(source.bytes, SCREEN_BASE);
  if (ifImage) sim.spiFlash.mem.set(ifImage, 0x0E0000);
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
  if (!pump(120_000_000, () => out.endsWith('shell> '))) {
    throw new Error('the source image did not reach the shell prompt');
  }
  const shellEnd = out.length;
  for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  if (!pump(500_000_000, () => out.slice(shellEnd).endsWith('\n> '))) {
    throw new Error('the source image did not reach the Forth prompt');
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
  // Keep the BF area below the IF volume (64 slices).
  const flash = Buffer.from(sim.spiFlash.mem.subarray(SCREEN_BASE, SCREEN_BASE + 64 * 4096));
  return { flash, out: out.slice(from) };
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
  const baseline = boot(source.bytes);
  assert.equal(run.dp, baseline.dp, 'here matches the fresh boot');
  assert.equal(run.headValue, baseline.headValue, 'the head matches');
  assert.ok(run.steps < baseline.steps * 0.85,
            `saved snapshot ${run.steps} vs source ${baseline.steps}`);
});
