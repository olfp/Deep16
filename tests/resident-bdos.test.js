// Phase 1: the full BDOS/FAT chapter is resident before Forth runs.
//
// The boot image only carries the four read-slice windows (entry, dispatch,
// function 11 and its SPI/slice helpers). The native boot loader copies the
// full chapter from the BF `bdos` slice chain into segment 0x4000 before the
// banner, so no Forth `bd` word is needed to bring BDOS/FAT up.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  bdosBlockImage, bdosSource, loadBrowserScripts, MEM_WORDS, ROOT,
  makeIncludeResolver, placeSys, sysBlockImage,
} from './helpers.js';
import { buildSlices, SCREEN_BASE } from '../scripts/make_slices.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_linker.js',
                   'js/deep16_simulator.js', 'js/deep16_d16d_image.js');
const Deep16D16DImage = globalThis.Deep16D16DImage;
const Deep16Simulator = globalThis.Deep16Simulator;

const DS_SEG = 0x1000;
const BIOS_SEG = 0x3000;
const kernelSource = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');

const relocated = Deep16D16DImage.assembleNano({
  kernel: kernelSource,
  defines: { D16D: 1, CONSOLE_MIRROR: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
});
const sym = relocated.result.symbols;
const imageWords = relocated.words;
const slices = buildSlices();

function bootCoreWords() {
  const b = bdosBlockImage();
  const words = new Array(0x10000).fill(0xffff);
  for (const c of b.memoryChanges) words[c.address] = c.value & 0xffff;
  const table = b.symbols.BDOS_JTABLE;
  const unknown = b.symbols.bdos_unknown;
  const count = b.symbols.BDOS_FN_COUNT ?? 30;
  for (let fn = 0; fn < count; fn++) {
    if (fn !== 0 && fn !== 11) words[table + fn] = unknown;
  }
  return { b, words };
}

function placeBdosCore(mem) {
  for (let a = 0x40000; a < 0x50000; a++) mem[a] = 0xffff;
  const { words } = bootCoreWords();
  for (const [from, to] of [
    [0x0000, 0x00C5], [0x01EA, 0x0207], [0x0588, 0x05C7], [0x06D2, 0x06D5],
  ]) {
    for (let a = from; a < to; a++) mem[0x40000 + a] = words[a];
  }
}

function scattered() {
  const mem = new Array(MEM_WORDS).fill(0xffff);
  for (let a = 0; a < imageWords.length; a++) mem[a] = imageWords[a];
  const img = (a) => mem[a];
  for (let w = 0x3000; w <= sym.dict_free - 1; w++) mem[(DS_SEG << 4) + w] = img(w);
  for (const r of [
    ...relocated.headerRanges,
    { src: 0x4D20, len: 1, dst: 0xFFC0 },
    { src: 0x57DC, len: 1, dst: 0xFFC1 },
    { src: 0x52C0, len: 0x86, dst: 0xF000 },
  ]) {
    for (let i = 0; i < r.len; i++) mem[(DS_SEG << 4) + r.dst + i] = img(r.src + i);
  }
  for (let w = 0x4A00; w < imageWords.length; w++) {
    mem[(BIOS_SEG << 4) + (w - 0x4A00)] = img(w);
  }
  placeBdosCore(mem);
  placeSys(mem);
  return mem;
}

function runToBanner({ flash = slices.bytes } = {}) {
  const sim = new Deep16Simulator();
  sim.loadProgram(scattered());
  sim.spiFlash.mem.set(flash, SCREEN_BASE);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;
  let out = '';
  for (let i = 0; i < 40_000_000 && sim.running; i++) {
    sim.step();
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
    if (out.includes('Hello DeepForth!')) break;
  }
  return { sim, out };
}

test('native boot loads the full BDOS chapter before the banner', () => {
  const { sim, out } = runToBanner();
  assert.match(out, /Hello DeepForth!/);
  assert.doesNotMatch(out, /Loading /, 'the banner is before any Forth source load');
  const full = bdosBlockImage();
  // The loader's own function-11 calls leave bd_poll and the caller-DS/ES
  // scratch cells set; compare every other word of the chapter.
  const volatile = new Set([
    full.symbols.bd_src_ds, full.symbols.bd_src_dest, full.symbols.bd_src_es,
    full.symbols.bd_poll, full.symbols.bd_ds, full.symbols.bd_name,
    full.symbols.bd_left, full.symbols.bd_off, full.symbols.bd_seg,
    full.symbols.bd_entry, full.symbols.bd_link,
  ]);
  for (const c of full.memoryChanges) {
    if (volatile.has(c.address)) continue;
    assert.equal(sim.memory[0x40000 + c.address] & 0xffff, c.value & 0xffff,
                 `BDOS offset 0x${c.address.toString(16)}`);
  }
  // A function outside the four staged windows is real code, not the unknown
  // placeholder patched into the boot core.
  const table = full.symbols.BDOS_JTABLE;
  const mount = sim.memory[0x40000 + table + 33] & 0xffff;
  assert.notEqual(mount, full.symbols.bdos_unknown, 'function 33 is loaded');
});

test('a BF image without a bdos entry leaves the staged core untouched', () => {
  const flash = Buffer.from(slices.bytes);
  // Rename the master-directory `bdos` entry to `bdox` in placeholder slice 0.
  const base = SCREEN_BASE;
  for (let i = 0; i < 255; i++) {
    const at = 16 + i * 16;
    const name = String.fromCharCode(...Array.from({ length: 12 }, (_, k) => flash[at + 4 + k]))
      .replace(/\0+$/, '');
    if (name !== 'bdos') continue;
    flash[at + 4 + 3] = 'x'.charCodeAt(0);
    break;
  }
  const { sim, out } = runToBanner({ flash });
  assert.match(out, /Hello DeepForth!/);
  const full = bdosBlockImage();
  const slot = 0x40000 + full.symbols.BDOS_JTABLE + 33;
  assert.equal(sim.memory[slot] & 0xffff, full.symbols.bdos_unknown,
               'the un-loader core keeps its placeholder entry');
});

test('boot-finish no longer reads the bdos chain through Forth', () => {
  const essentials = fs.readFileSync(path.join(ROOT, 'screens', 'flash', 'essentials.fth'), 'utf8');
  const body = essentials.match(/: boot-finish \( -- \)[\s\S]*?;/);
  assert.ok(body, 'boot-finish is defined');
  assert.doesNotMatch(body[0], /\bbd\b/, 'boot-finish does not call bd');
  assert.equal(typeof sym.boot_bdos_load, 'number', 'the native loader is in the kernel');
  assert.equal(typeof sym.boot_bdos_lr, 'number', 'the native loader state is in the kernel');
});
