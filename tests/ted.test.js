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

function openFile(sim, name = 'hello') {
  sim.kbdBuffer.push(0x0F);             // ^O
  typeKeys(sim, `${name}\n`);
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 60).includes(`ted ${name}`));
}

test('ted draws the text area and line 24 status, edits and saves', () => {
  const sim = boot();
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  openFile(sim, 'hello');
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
  assert.match(status, /^ted\s+hello/);
  assert.match(status, /L0001:0002/);
  assert.match(status, /saved/);
  assert.equal(cell(sim, STATUS_ROW, 0) & 0x7000, 0x7000, 'the status row uses reversed video');
  assert.equal(sim.memory[0xF608E] & 0xFF, 0xFE, 'pair 7 paper is light');
  assert.equal(sim.memory[0xF608F] & 0xFF, 0x00, 'pair 7 ink is black');

  // The map is 82x26 but only 80x24 is visible: columns 80/81 and rows 24/25
  // are scroll margins. ted must leave them untouched.
  for (let r = 0; r < 26; r++) {
    for (const c of [80, 81]) {
      assert.equal(cell(sim, r, c), 0xFFFF,
                   `the right margin at row ${r}, col ${c} is untouched`);
    }
  }
  for (let r = 24; r < 26; r++) {
    for (let c = 0; c < 82; c++) {
      assert.equal(cell(sim, r, c), 0xFFFF,
                   `the bottom margin at row ${r}, col ${c} is untouched`);
    }
  }

  sim.kbdBuffer.push(0x11);             // ^Q
  runUntil(sim, () => !sim.running);
  assert.equal(sim.running, false, 'ted returned to the halt at 0x0200');

  const words = savedWords(sim, hello.first);
  assert.equal(words[0], 0x5003, 'the saved slice is still type 3');
  assert.equal(words[1], 0xFFFF, 'single-slice file');
  assert.equal(words[8], 'X'.charCodeAt(0), 'the edit was written back');
  assert.equal(words[9], '\\'.charCodeAt(0), 'the rest of the line follows the edit');
});

test('ted resets a game video state and keeps the visible window', () => {
  const sim = boot();
  // What a game or the previous app can leave behind: hardware cursor on,
  // row offset, centred scroll, display page 1, palette set 2 and per-row
  // scroll enabled.
  sim.memory[0xF2000] = 0x0101;
  sim.memory[0xF2002] = 5;
  sim.memory[0xF2004] = 8;
  sim.memory[0xF2006] = 15;
  sim.memory[0xF2008] = 3;
  sim.memory[0xF200A] = 0x0200;
  sim.memory[0xF200C] = 0x0100;

  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  assert.equal(sim.memory[0xF608E] & 0xFF, 0xFE, 'pair 7 light paper was installed');
  assert.equal(sim.memory[0xF608F] & 0xFF, 0x00, 'pair 7 black ink was installed');
  openFile(sim, 'hello');

  for (const a of [0xF2000, 0xF2002, 0xF2004, 0xF2006, 0xF2008, 0xF200A, 0xF200C]) {
    assert.equal(sim.memory[a] & 0xFFFF, 0,
                 `tile control 0x${a.toString(16)} is back to the terminal default`);
  }
  assert.match(rowText(sim, 0, 20), /^\\ screens\/flash\//,
               'map row 0, column 0 is the first visible text row');

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('ted moves the inverse cursor with the arrow codes', () => {
  const sim = boot();
  openFile(sim, 'hello');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('L0001:0001'));

  assert.equal(cell(sim, 0, 0) & 0x7000, 0x7000, 'the cursor starts on cell 0,0');
  sim.kbdBuffer.push(0x06);             // C-F / right
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('L0001:0002'));
  assert.equal(cell(sim, 0, 0) & 0x7000, 0, 'the old cell is normal text again');
  assert.equal(cell(sim, 0, 1) & 0x7000, 0x7000, 'the cursor moved one cell right');

  sim.kbdBuffer.push(0x0E);             // C-N / down
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('L0002:0002'));
  assert.equal(cell(sim, 0, 1) & 0x7000, 0, 'the old row cell is restored');
  assert.equal(cell(sim, 1, 1) & 0x7000, 0x7000, 'the cursor moved down one row');

  sim.kbdBuffer.push(0x11);             // ^Q
  runUntil(sim, () => !sim.running);
});

test('startup is an unnamed buffer and the first save asks for a name', () => {
  const sim = boot();
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted \(new buffer\)/);
  assert.doesNotMatch(rowText(sim, STATUS_ROW, 80), /ted file:/,
                      'startup does not ask for a filename');

  typeKeys(sim, 'abc');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('L0001:0004'));
  assert.match(rowText(sim, 0, 10), /^abc/);

  sim.kbdBuffer.push(0x13);             // ^S
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 20).startsWith('ted file: '));
  assert.match(rowText(sim, STATUS_ROW, 20), /^ted file: /,
               'saving an unnamed buffer asks for a name');
  assert.equal(cell(sim, STATUS_ROW, 0) & 0x7000, 0x7000,
               'the prompt is reversed like the status line');

  typeKeys(sim, 'notes');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 20).startsWith('ted file: notes'));
  sim.kbdBuffer.push(13);
  runUntil(sim, (s) => {
    const st = rowText(s, STATUS_ROW, 80);
    return st.startsWith('ted notes') && st.includes('saved');
  });
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted notes/);
  assert.match(rowText(sim, STATUS_ROW, 80), /saved/);

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('quitting a dirty unnamed buffer asks for a name first', () => {
  const sim = boot();
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  typeKeys(sim, 'abc');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('*'));

  sim.kbdBuffer.push(0x11);             // ^Q
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 20).startsWith('ted file: '));
  assert.match(rowText(sim, STATUS_ROW, 20), /^ted file: /);

  sim.kbdBuffer.push(13);               // empty name: stay and warn
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('unsaved'));
  assert.equal(sim.running, true, 'an empty name does not discard the buffer');
  assert.match(rowText(sim, STATUS_ROW, 80), /ted \(new buffer\)/);

  sim.kbdBuffer.push(0x11);             // second ^Q discards
  runUntil(sim, () => !sim.running);
  assert.equal(sim.running, false);
});

test('ted draws and saves a German character and scrolls to the cursor', () => {
  const sim = boot();
  openFile(sim, 'hello');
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
