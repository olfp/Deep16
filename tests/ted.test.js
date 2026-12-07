// ted, the assembler app-slice text editor (phase 1). This boots the slice
// directly, feeds a slice name and edit keys, and checks the tile map and the
// saved config-flash slice. The app runs with CS=0x0800 and DS=SS=0x9000.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';
import { buildSlices, SCREEN_BASE, SLICE_BYTES } from '../scripts/make_slices.mjs';
import { buildTed } from '../scripts/make_showcase.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const DEFINITIONS = { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 };
const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
                        { defines: DEFINITIONS });
assert.equal(kernel.success, true, kernel.errors?.join('; '));
const bdos = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
                      { defines: DEFINITIONS });
assert.equal(bdos.success, true, bdos.errors?.join('; '));
const ted = buildTed();
const slices = buildSlices();
const hello = slices.manifest.objects.hello;
const TED_SEG = 0x0800;
const DATA_SEG = 0x9000;
const STATUS_ROW = 23;

function boot() {
  const mem = buildMemory(kernel);
  for (const c of bdos.memoryChanges) mem[0x40000 + c.address] = c.value & 0xFFFF;
  for (const [addr, value] of ted.words) mem[(TED_SEG << 4) + addr] = value;
  mem[0x0200] = 0xFFFF;                 // HALT: the far-call return
  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(mem);
  sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
  Object.assign(sim.segmentRegisters, { CS: TED_SEG, DS: DATA_SEG, SS: DATA_SEG, ES: 0 });
  sim.registers[13] = 0xD000;
  sim.registers[10] = 0;
  sim.registers[11] = 0x0200;
  sim.registers[15] = 0;
  sim.running = true;
  return sim;
}

function typeKeys(sim, text) {
  for (const ch of text) sim.kbdBuffer.push(ch.charCodeAt(0));
}

function cell(sim, row, col) {
  return sim.memory[0xF1000 + row * 82 + col] & 0xFFFF;
}

function rowText(sim, row, count = 80) {
  let out = '';
  for (let c = 0; c < count; c++) {
    const word = cell(sim, row, c);
    out += (word & 0x8000) ? String.fromCharCode(0x20 + (word & 0x1FF)) : ' ';
  }
  return out;
}

function runUntil(sim, predicate, limit = 20_000_000) {
  let steps = 0;
  while (sim.running && steps < limit) {
    if (predicate(sim)) return steps;
    sim.step();
    steps++;
  }
  return steps;
}

function savedWords(sim, first) {
  const off = SCREEN_BASE + first * SLICE_BYTES;
  const words = [];
  for (let i = 0; i < 2048; i++) {
    words.push(sim.spiFlash.mem[off + i * 2] | (sim.spiFlash.mem[off + i * 2 + 1] << 8));
  }
  return words;
}

test('ted draws the text area and line 24 status, edits and saves', () => {
  const sim = boot();
  typeKeys(sim, 'hello\n');
  for (const k of [0x01, 'X'.charCodeAt(0), 0x13]) sim.kbdBuffer.push(k);

  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('saved'));

  // Rows 0..22 are the text area. The edit is at the start of the file and the
  // cursor is inverted on the first cell.
  assert.ok(rowText(sim, 0, 40).startsWith('X\\ screens/flash/hello.fth'),
            `row 0 shows the edited line: ${JSON.stringify(rowText(sim, 0, 40))}`);
  assert.equal(cell(sim, 0, 0) & 0x7000, 0, 'the inserted character is normal text');
  assert.equal(cell(sim, 0, 1) & 0x7000, 0x7000, 'the cursor cell is inverted');

  // The last display line is the status line, not another text row.
  const status = rowText(sim, STATUS_ROW, 80);
  assert.match(status, /^hello\s/);
  assert.match(status, /L0001:0002/);
  assert.match(status, /saved/);
  assert.equal(cell(sim, STATUS_ROW, 0) & 0x7000, 0x7000, 'the status row is drawn');

  sim.kbdBuffer.push(0x11);             // ^Q
  runUntil(sim, () => !sim.running);
  assert.equal(sim.running, false, 'ted returned to the halt at 0x0200');

  const words = savedWords(sim, hello.first);
  assert.equal(words[0], 0x5003, 'the saved slice is still type 3');
  assert.equal(words[1], 0xFFFF, 'single-slice file');
  assert.equal(words[8], 'X'.charCodeAt(0), 'the edit was written back');
  assert.equal(words[9], '\\'.charCodeAt(0), 'the rest of the line follows the edit');
});

test('ted draws and saves a German character and scrolls to the cursor', () => {
  const sim = boot();
  typeKeys(sim, 'hello\n');
  for (const k of [0x05, 0xE4, 0x13]) sim.kbdBuffer.push(k);   // End, ä, ^S

  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('saved'));

  let found = false;
  for (let r = 0; r < 23 && !found; r++) {
    for (let c = 0; c < 80; c++) {
      if ((cell(sim, r, c) & 0x1FF) === 100) { found = true; break; }
    }
  }
  assert.ok(found, 'the ä uses glyph slot 100 on the screen');
  assert.match(rowText(sim, STATUS_ROW, 80), /L0001:0082/,
               'the status line follows the horizontally scrolled cursor');

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
  const words = savedWords(sim, hello.first);
  assert.ok(words.slice(8, 2040).includes(0xE4),
            'the saved slice carries the Latin-1 byte 0xE4');
});
