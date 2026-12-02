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
import { ROOT } from './helpers.js';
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
  defines: { D16D: 1 },
}).result.symbols;

export const shipped = fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.bin'));
export const manifest = JSON.parse(
  fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.manifest.json'), 'utf8'));
export const source = buildSlices();
export { BASE, SLICE_WORDS, TYPES, SCREEN_BASE };

export function boot(bytes) {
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
