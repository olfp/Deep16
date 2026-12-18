// Shared setup for the precompiled-dictionary tests.
//
// The boot image reaches the native shell; `forth` loads IF:FORTH.EXE into
// the normal active slots (CS=0x5000, DS=0x6000) through the EXE loader. The
// dictionary harness drives that real chain over the BIOS UART mirror.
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
const { buildForthExe } = await import('../scripts/forth_exe.mjs');

vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_assembler.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_linker.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_simulator.js'), 'utf8'));
vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_d16d_image.js'), 'utf8'));
const Deep16Simulator = vm.runInThisContext('Deep16Simulator');
const Deep16D16DImage = vm.runInThisContext('Deep16D16DImage');

const SYS_DS_SEG = 0x1000;
const FORTH_DS_SEG = 0x6000;
const FORTH_CS_SEG = 0x5000;
const FORTH_STACK_SEG = 0x2000;
const BASE = 0x4000;

// The shipped boot image is the minimal system/shell kernel; the Forth
// environment is the IF:FORTH.EXE payload built from asm/forth_nano.asm.
export const image = buildImage();
export const mirror = buildImage({ mirror: true });
export const forth = buildForthExe();
export const symbols = forth.symbols;
export const noUtilImage = image;
export const noUtilSymbols = symbols;
export const noUtilMirror = mirror;

export const shipped = fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.bin'));
const ifPath = path.join(ROOT, 'artifacts', 'image', 'if.bin');
export const ifImage = fs.existsSync(ifPath) ? fs.readFileSync(ifPath) : null;
export const manifest = JSON.parse(
  fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'slices.manifest.json'), 'utf8'));
export const source = buildSlices({ startMode: 0, content: false });
export { BASE, SLICE_WORDS, TYPES, SCREEN_BASE, FORTH_DS_SEG, FORTH_CS_SEG, Deep16D16DImage, Deep16Simulator };

// Rewrite the first line of the start slice so a test can choose a boot path
// without a boot menu. The start slice is slice 1; its payload starts after
// the 8-cell header.
export function withStartMode(bytes, mode) {
  const out = Buffer.from(bytes);
  const words = new Uint16Array(out.buffer, out.byteOffset, out.length >> 1);
  const at = (4096 + 16) >> 1;
  let text = '';
  for (let i = 0; i < 2040; i++) text += String.fromCharCode(words[at + i] & 0xff);
  const next = text.replace(/^\d+ start-mode/m, `${mode} start-mode`);
  // start.fth stores the first line as "<n> constant start-mode".
  const fixed = text.replace(/^\d+ constant start-mode/m, `${mode} constant start-mode`);
  const source = fixed === text ? next : fixed;
  if (source === text) throw new Error('start-mode line not found in slice 1');
  for (let i = 0; i < 2040; i++) words[at + i] = source.charCodeAt(i) & 0xff;
  return out;
}

export function copyForthExe(sim) {
  for (const chunk of forth.chunks) {
    const base = (chunk.segment << 4) + (chunk.offset ?? 0);
    for (let i = 0; i < chunk.words.length; i++) sim.memory[base + i] = chunk.words[i] & 0xffff;
  }
}

function machine(bytes, ifBytes = ifImage) {
  const sim = new Deep16Simulator();
  Deep16D16DImage.scatterD16SEG(mirror.words, {
    bdos: mirror.bdos, sys: mirror.sys, bios: mirror.bios, memory: sim.memory,
    headerRanges: mirror.headerRanges, dictFree: mirror.dictFree,
  });
  sim.spiFlash.mem.set(bytes, SCREEN_BASE);
  if (ifBytes) sim.spiFlash.mem.set(ifBytes, 0x0E0000);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;
  return sim;
}

// Boot shell -> FORTH.EXE through the real IF volume. The caller gets `type`
// and `number`, which wait for the Forth prompt again.
export function bootConsole(bytes, { noUtil = false, ready = null, stayShell = false,
                                      ifBytes = ifImage, directForth = false } = {}) {
  const sim = machine(bytes, directForth ? null : ifBytes);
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
  if (!pump(120_000_000, atShell)) {
    throw new Error('the board image did not reach the shell prompt');
  }
  if (directForth) {
    // Custom BF test images can exceed the 64-slice window before IF, so they
    // cannot also overlay the IF volume. Enter the live FORTH.EXE directly at
    // the same state the shell's sh_call_app would establish.
    copyForthExe(sim);
    sim.segmentRegisters.CS = FORTH_CS_SEG;
    sim.segmentRegisters.DS = SYS_DS_SEG;
    sim.segmentRegisters.SS = FORTH_STACK_SEG;
    sim.segmentRegisters.ES = 0xf000;
    sim.registers[13] = 0xf000;
    sim.registers[10] = 0x9000;
    sim.registers[11] = 0;
    sim.registers[15] = 0x0100;
    sim.psw = 0;
    sim.delaySlotActive = false;
    sim.branchTaken = false;
    sim.delayedToShadow = false;
    sim.running = true;
    const from = out.length;
    const done = ready
      ? () => out.slice(from).includes(ready)
      : () => atForthAfter(out, from);
    if (!pump(500_000_000, done)) {
      throw new Error('FORTH.EXE did not reach the Forth prompt');
    }
  } else if (!stayShell) {
    const from = out.length;
    for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    const done = ready
      ? () => out.slice(from).includes(ready)
      : () => atForthAfter(out, from);
    if (!pump(500_000_000, done)) {
      throw new Error('the shell did not enter Forth');
    }
  }
  const type = (text, cap = 60_000_000) => {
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
  const shell = (text, cap = 60_000_000) =>
    send(text, cap, (s) => s.endsWith('shell> '));
  return {
    ds: (addr) => sim.memory[(FORTH_DS_SEG << 4) + addr],
    sysDs: (addr) => sim.memory[(SYS_DS_SEG << 4) + addr],
    type,
    send,
    shell,
    number,
    pump,
    out: () => out,
    steps: () => steps,
    sim,
  };
}

function atForthAfter(out, from) {
  return out.length > from && out.endsWith('\n> ');
}

// Non-interactive boot to the Forth prompt; returns the dictionary window and
// the steps spent in the Forth boot itself (after the shell enters FORTH.EXE).
export function boot(bytes, { noUtil = false } = {}) {
  const sim = machine(bytes);
  let out = '';
  let steps = 0;
  let entered = false;
  let from = 0;
  const drain = () => {
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  };
  let done = false;
  let shellSeen = false;
  let fromShell = 0;
  for (let i = 0; i < 600_000_000 && !done; i++) {
    sim.step();
    drain();
    if (!shellSeen && out.endsWith('shell> ')) {
      shellSeen = true;
      fromShell = out.length;
      for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    }
    if (shellSeen && !entered && sim.segmentRegisters.CS === FORTH_CS_SEG &&
        sim.registers[15] === 0x0100) {
      entered = true;
      steps = 0;
      from = out.length;
    } else if (entered) {
      steps++;
      if (out.length > from && out.endsWith('\n> ')) done = true;
    }
    if (!sim.running) throw new Error(`stopped at 0x${sim.registers[15].toString(16)}`);
  }
  if (!done) throw new Error('did not reach the Forth prompt');
  const ds = (addr) => sim.memory[(FORTH_DS_SEG << 4) + addr];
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
