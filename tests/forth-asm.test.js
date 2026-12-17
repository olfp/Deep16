// The loadable asm slice: s" asm" need brings in CODE ... END-CODE and
// assembles a code word into the CS window.  This boots the real D16SEG image
// with the UART mirror (the board's tile console is not readable here), loads
// the source slice by name, defines two code words and runs them.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { ROOT, makeIncludeResolver } from './helpers.js';

process.env.D16NANO = '1';
process.env.D16D = '1';
process.env.D16SEG = '1';

vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_assembler.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_linker.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_simulator.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_d16d_image.js'), 'utf8'));
const D = vm.runInThisContext('Deep16D16DImage');
const Simulator = vm.runInThisContext('Deep16Simulator');

const { buildImage } = await import('../scripts/make_image.mjs');
const { buildSlices, SCREEN_BASE } = await import('../scripts/make_slices.mjs');

const image = buildImage();
const source = buildSlices();

// CONSOLE_MIRROR swaps only the BIOS mirror: it does not move a dictionary
// address.  The build id is patched so a DICT snapshot would still match, and
// the mirror's boot path is identical to the shipping image otherwise.
const mirror = D.assembleNano({
  kernel: fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
  softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
  forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
  bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
  illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
  defines: { D16D: 1, CONSOLE_MIRROR: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
});
const sym = mirror.result.symbols;
mirror.words[sym.image_build_id] = image.words[sym.image_build_id];
mirror.words[sym.image_build_id + 1] = image.words[sym.image_build_id + 1];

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

test('the source image reaches the prompt', () => {
  assert.ok(pump(90_000_000, () => out.endsWith('shell> ') || out.endsWith('\n> ')),
            'no prompt');
  if (out.endsWith('shell> ')) {
    for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    assert.ok(pump(120_000_000, () => out.endsWith('\n> ')), 'no Forth prompt');
  }
});

function type(text) {
  const from = out.length;
  for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(pump(120_000_000, () => out.slice(from).includes('\r\n> ')),
            `no prompt after ${JSON.stringify(text)}: ${JSON.stringify(out.slice(from).slice(-200))}`);
  return out.slice(from);
}

test('the asm slice is found by name and defines CODE', () => {
  const body = type('s" asm" need');
  assert.match(body, /Loading asm/);
  assert.doesNotMatch(body, /Err/);
});

test('CODE assembles a code word that runs and decompiles as code', () => {
  let body = type('CODE SEVEN 7 LDI, SP 1 SUBI, R0 SP 0 ST, END-CODE');
  assert.doesNotMatch(body, /Err/, body);
  body = type('SEVEN .');
  assert.match(body, /7\s+ok/, body);
  body = type('see SEVEN');
  assert.match(body, /code SEVEN/, body);
});

test('CODE assembles register and memory instructions', () => {
  const body = type('CODE TWICE R0 SP 0 LD, R1 R0 MOV, R1 R0 ADD, R1 SP 0 ST, END-CODE');
  assert.doesNotMatch(body, /Err/, body);
  assert.match(type('5 TWICE .'), /10\s+ok/);
});

test('the emitted words match the host assembler', () => {
  // SEVEN starts at 0x8000 and occupies six cells; TWICE follows it.
  const cs = Array.from(sim.memory.slice(0x8000, 0x8000 + 13));
  assert.deepEqual(cs, [
    0x0007, 0xC3D1, 0xA1A0, 0x2000, 0xFBC0, 0xFFF0, // SEVEN
    0x81A0, 0xF840, 0xC010, 0xA3A0, 0x2000, 0xFBC0, 0xFFF0, // TWICE
  ]);
});

test('END-CODE outside CODE is reported and the prompt survives', () => {
  const body = type('END-CODE');
  assert.match(body, /asm: END-CODE without CODE/);
  assert.match(type('1 2 + .'), /3\s+ok/);
});
