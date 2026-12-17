// Shared setup for the precompiled-dictionary tests.
//
// One simulator per boot, and each boot copies only the dictionary window it
// needs; keeping several 1M-word simulator memories alive trips the process's
// memory cap. Test files that need more than two boots should split.
process.env.D16NANO = '1';
process.env.D16D = '1';
process.env.D16SEG = '1';

import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { ROOT, makeIncludeResolver } from './helpers.js';
import { buildSlices, SCREEN_BASE, SLICE_WORDS, TYPES } from '../scripts/make_slices.mjs';

const { buildImage } = await import('../scripts/make_image.mjs');

vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_assembler.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_linker.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_simulator.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_d16d_image.js'), 'utf8'));
const Deep16D16DImage = vm.runInThisContext('Deep16D16DImage');
const Deep16Simulator = vm.runInThisContext('Deep16Simulator');

const DS_SEG = 0x1000;
const BASE = 0x4000;

export const image = buildImage();
export const symbols = Deep16D16DImage.assembleNano({
  kernel: fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
  softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
  forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
  bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
  illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
  defines: { D16D: 1, CONSOLE_UART: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
}).result.symbols;

export const shipped = fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.bin'));
const ifPath = path.join(ROOT, 'artifacts', 'image', 'if.bin');
export const ifImage = fs.existsSync(ifPath) ? fs.readFileSync(ifPath) : null;
export const manifest = JSON.parse(
  fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.manifest.json'), 'utf8'));
export const source = buildSlices({ startMode: 0, content: false });
export { BASE, SLICE_WORDS, TYPES, SCREEN_BASE };

// Rewrite the first line of the start slice so a test can choose a boot path
// without a boot menu. The start slice is slice 1; its payload starts after
// the 8-cell header.
export function withStartMode(bytes, mode) {
  const out = Buffer.from(bytes);
  const words = new Uint16Array(out.buffer, out.byteOffset, out.length >> 1);
  const at = (4096 + 16) >> 1;
  let text = '';
  for (let i = 0; i < 2040; i++) text += String.fromCharCode(words[at + i] & 0xff);
  const next = text.replace(/^\d+ constant start-mode/m, `${mode} constant start-mode`);
  if (next === text) throw new Error('start-mode line not found in slice 1');
  for (let i = 0; i < 2040; i++) words[at + i] = next.charCodeAt(i) & 0xff;
  return out;
}

// The same kernel with the UART mirror, for tests that must type at the
// console. The mirror changes no dictionary address; make_dicts asserts it.
export const mirror = Deep16D16DImage.assembleNano({
  kernel: fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
  softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
  forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
  bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
  illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
  defines: { D16D: 1, CONSOLE_UART: 1, CONSOLE_MIRROR: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
});
mirror.words[symbols.image_build_id] = image.words[symbols.image_build_id];
mirror.words[symbols.image_build_id + 1] = image.words[symbols.image_build_id + 1];

// The no-util boot is selected by start-mode in the slice image, not by a
// different kernel. These aliases keep the existing test call sites.
export const noUtilImage = image;
export const noUtilSymbols = symbols;
export const noUtilMirror = mirror;

function machine(words, bytes, layout = image) {
  const sim = new Deep16Simulator();
  Deep16D16DImage.scatterD16SEG(words, {
    bdos: layout.bdos, sys: layout.sys, bios: layout.bios, memory: sim.memory,
    headerRanges: layout.headerRanges, dictFree: layout.dictFree,
  });
  sim.spiFlash.mem.set(bytes, SCREEN_BASE);
  // The IF volume occupies flash from 0x0E0000, which is slice 64 at the
  // BF base. A custom BF image with content slices exceeds that window, so
  // loading IF over it would overwrite the slices under test.
  if (ifImage && bytes.length <= 64 * 4096) sim.spiFlash.mem.set(ifImage, 0x0E0000);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;
  return sim;
}

// Boot with the UART mirror and drive the console. The caller gets `type` and
// `number`, which wait for the DeepForth prompt again.
export function bootConsole(bytes, { noUtil = false, ready = null, stayShell = false } = {}) {
  const layout = noUtil ? noUtilMirror : mirror;
  const sim = machine(layout.words, bytes, layout);
  let out = '';
  let steps = 0;
  const drain = () => {
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  };
  const pump = (cap, done) => {
    for (let i = 0; i < cap && !done(); i++) {
      sim.step();
      steps++;
      drain();
    }
    return done();
  };
  const atShell = () => out.endsWith('shell> ');
  const atForth = () => out.endsWith('\n> ');
  const booted = ready ? () => out.includes(ready) : () => atShell() || atForth();
  if (!pump(120_000_000, booted)) {
    throw new Error('the board image did not reach the prompt');
  }
  if (!stayShell && ready === null && atShell()) {
    const from = out.length;
    for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    if (!pump(120_000_000, () => out.slice(from).endsWith('\n> '))) {
      throw new Error('the shell did not enter Forth');
    }
  }
  const type = (text, cap = 30_000_000) => {
    const from = out.length;
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    pump(cap, () => out.slice(from).includes('\r\n> '));
    return out.slice(from);
  };
  const send = (text, cap, until) => {
    const from = out.length;
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    pump(cap, () => until(out.slice(from)));
    return out.slice(from);
  };
  const number = (text) => {
    const body = type(text);
    const m = body.match(/(-?\d+)\s+ok/);
    if (!m) throw new Error(`no number from ${JSON.stringify(text)}: ${JSON.stringify(body)}`);
    return Number(m[1]);
  };
  return {
    ds: (addr) => sim.memory[(DS_SEG << 4) + addr],
    type,
    send,
    number,
    pump,
    out: () => out,
    steps: () => steps,
    sim,
  };
}

export function boot(bytes, { noUtil = false } = {}) {
  const layout = noUtil ? noUtilImage : image;
  const sym = noUtil ? noUtilSymbols : symbols;
  const sim = machine(layout.words, bytes, layout);
  const waiting = () => sim.registers[15] >= sym.rl_getstr &&
                        sim.registers[15] < sym.rl_no_space;
  let steps = 0;
  for (let i = 0; i < 80_000_000; i++) {
    sim.step();
    steps++;
    if (steps > 1000 && waiting()) break;
    if (!sim.running) throw new Error(`stopped at 0x${sim.registers[15].toString(16)}`);
  }
  if (!waiting()) throw new Error('did not reach the interactive prompt');
  const ds = (addr) => sim.memory[(DS_SEG << 4) + addr];
  const dp = ds(symbols.dp_var);
  const headCell = ds(symbols.current);
  const headValue = ds(headCell);
  const words = new Uint16Array(BASE);
  for (let i = 0; i < words.length; i++) words[i] = ds(BASE + i);
  return { steps, dp, headCell, headValue, words };
}

export function directoryEntry(bytes, name) {
  for (let i = 0; i < 255; i++) {
    const at = 16 + i * 16;
    let n = '';
    for (let k = 0; k < 12 && bytes[at + 4 + k]; k++) n += String.fromCharCode(bytes[at + 4 + k]);
    if (n === name) return { type: bytes[at] & 0xff, first: bytes.readUInt16LE(at + 2) };
  }
  return null;
}

export { Deep16D16DImage, Deep16Simulator };
