// ted, the assembler app-slice text editor (phase 1). This boots the slice
// directly, feeds a slice name and edit keys, and checks the tile map and the
// saved config-flash slice. The special app runs at CS=0x7000 and DS=SS=0x8000.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';
import { buildSlices, SCREEN_BASE, SLICE_BYTES } from '../scripts/make_slices.mjs';
import { buildTed } from '../scripts/make_showcase.mjs';
import { makeEvent } from '../scripts/make_ps2map.mjs';
import { buildVolume, DATA } from './fat-fixture.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const DEFINITIONS = { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 };
const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
                        { defines: DEFINITIONS });
assert.equal(kernel.success, true, kernel.errors?.join('; '));
const sym = kernel.symbols;
const bdos = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
                      { defines: DEFINITIONS });
assert.equal(bdos.success, true, bdos.errors?.join('; '));
const ted = buildTed();
const slices = buildSlices({ wp: false });
const hello = slices.manifest.objects.hello;
const TED_SEG = 0x7000;
const DATA_SEG = 0x8000;
const DS_SEG = 0x1000;
const BIOS_SEG = 0x3000;
const STATUS_ROW = 23;
const RETURN_OFF = 0x0F00;     // free tail word of ted's slice: the exit halt

function boot(sectors = null) {
  const mem = buildMemory(kernel);
  // buildMemory places the flat kernel, DS data, BIOS/system/BDOS chapters;
  // boot installs the SWI vector. ted calls BIOS getch (SWI 4), so a direct
  // boot needs the same path: the raw FIFO holds events, not ASCII.
  for (let w = 0x3000; w <= 0x57dc; w++) mem[(DS_SEG << 4) + w] = mem[w];
  mem[(DS_SEG << 4) + sym.ps2_layout] = 0;   // DE, the default layout
  mem[2] = sym.swi_to_bios;                  // SWI bridge entry
  for (const c of bdos.memoryChanges) mem[0x40000 + c.address] = c.value & 0xFFFF;
  for (const [addr, value] of ted.words) mem[(TED_SEG << 4) + addr] = value;
  // The far-call return lives at the tail of ted's own slice: 0x0200 is the
  // SWI bridge (0x01F3), so a halt there would break the getch call.
  mem[(TED_SEG << 4) + RETURN_OFF] = 0xFFFF;
  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(mem);
  sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
  // The content-build fixture fills all 64 BF slots; leave the top slots
  // erased so ted's fcreate and falloc saves have room in the 64-slot pool.
  for (const slice of [61, 62, 63]) {
    const off = SCREEN_BASE + slice * SLICE_BYTES;
    sim.spiFlash.mem[off] = 0xFF;
    sim.spiFlash.mem[off + 1] = 0xFF;
  }
  if (sectors) sim.sdCard.sectors = sectors;
  Object.assign(sim.segmentRegisters, { CS: TED_SEG, DS: DATA_SEG, SS: DATA_SEG, ES: 0 });
  sim.registers[13] = 0xD000;
  sim.registers[10] = TED_SEG;
  sim.registers[11] = RETURN_OFF;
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

function chainOf(sim, first) {
  const links = [];
  let n = first;
  while (n !== 0xFFFF) {
    const words = savedWords(sim, n);
    links.push({ slice: n, words });
    n = words[1];
    assert.ok(links.length <= 32, 'the BF chain terminates');
  }
  return links;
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
  assert.equal(sim.running, false, 'ted returned to the slice-tail halt');

  const words = savedWords(sim, hello.first);
  assert.equal(words[0], 0x5003, 'the saved slice is still type 3');
  assert.equal(words[1], 0xFFFF, 'single-slice file');
  assert.equal(words[8], 'X'.charCodeAt(0), 'the edit was written back');
  assert.equal(words[9], '\\'.charCodeAt(0), 'the rest of the line follows the edit');
});

test('ted decodes raw PS/2 events through the BIOS, not as ASCII', () => {
  const sim = boot();
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  openFile(sim, 'hello');

  // Set-2 make codes: d = 0x23, f = 0x2B, g = 0x34. Read as ASCII they would
  // be "#+4", the device symptom when the app polls the FIFO directly.
  for (const event of [makeEvent(0x23), makeEvent(0x2b), makeEvent(0x34)]) {
    sim.kbdBuffer.push(event);
  }
  runUntil(sim, (s) => rowText(s, 0, 3) === 'dfg');
  assert.equal(rowText(sim, 0, 3), 'dfg', 'raw d/f/g decode through the layout');

  // Return is make code 0x5A, which reads as 'Z' without the decoder.
  sim.kbdBuffer.push(makeEvent(0x5a));
  runUntil(sim, (s) => rowText(s, 1, 24) === '\\ screens/flash/hello.f');
  assert.match(rowText(sim, 1, 40), /^\\ screens\/flash\/hello\.fth/,
               'Return splits the line');

  // Ctrl-Q is 0x8815 on the wire; the decoder turns it into ^Q (0x11).
  // A dirty named buffer warns once, then the second ^Q discards and leaves.
  sim.kbdBuffer.push(makeEvent(0x15, { ctrl: true }));
  sim.kbdBuffer.push(makeEvent(0x15, { ctrl: true }));
  runUntil(sim, () => !sim.running);
  assert.equal(sim.running, false, 'raw Ctrl-Q quits');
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
  sim.kbdBuffer.push(makeEvent(0x74, { extended: true }));   // Right -> C-F / 0x06
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('L0001:0002'));
  assert.equal(cell(sim, 0, 0) & 0x7000, 0, 'the old cell is normal text again');
  assert.equal(cell(sim, 0, 1) & 0x7000, 0x7000, 'the cursor moved one cell right');

  sim.kbdBuffer.push(makeEvent(0x72, { extended: true }));   // Down -> C-N / 0x0E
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

const START = (DATA_SEG << 4) + 0x2F00;

function setStart(sim, name, device = 0) {
  sim.memory[START] = 0x2ED7;
  sim.memory[START + 1] = device;         // 0 = BF, 1 = SD
  sim.memory[START + 2] = 0;
  sim.memory[START + 3] = name.length;
  for (let i = 0; i < name.length; i++) sim.memory[START + 4 + i] = name.charCodeAt(i);
}

function findEntry(sim, name) {
  for (let i = 0; i < 255; i++) {
    const at = SCREEN_BASE + 16 + i * 16;
    let n = '';
    for (let k = 0; k < 12; k++) {
      const c = sim.spiFlash.mem[at + 4 + k];
      if (!c) break;
      n += String.fromCharCode(c);
    }
    if (n === name) return { first: sim.spiFlash.mem[at + 2] | (sim.spiFlash.mem[at + 3] << 8) };
  }
  return null;
}

test('a startup target loads the named slice', () => {
  const sim = boot();
  setStart(sim, 'hello');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted hello'));
  assert.match(rowText(sim, 0, 40), /^\\ screens\/flash\/hello\.fth/);
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted hello/);
  assert.equal(sim.memory[START], 0, 'the startup magic is consumed');

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('a missing startup target becomes a named new buffer', () => {
  const sim = boot();
  setStart(sim, 'notes');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted notes'));
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted notes/);
  assert.equal(sim.memory[START], 0, 'the startup magic is consumed');

  typeKeys(sim, 'abc');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('L0001:0004'));
  sim.kbdBuffer.push(0x13);             // ^S: the name is already known
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('saved'));
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted notes/);

  const entry = findEntry(sim, 'notes');
  assert.ok(entry, 'the save creates the notes slice');
  const words = savedWords(sim, entry.first);
  assert.equal(words[0], 0x5003, 'notes is a text slice');
  assert.equal(words[1], 0xFFFF, 'single-slice file');
  assert.equal(words[8], 'a'.charCodeAt(0), 'the buffer was written');

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('ted saves and reloads a multi-slice BF chain', () => {
  const sim = boot();
  const base = DATA_SEG << 4;
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  openFile(sim, 'hello');

  // Install a 5000-character buffer directly: the editor's gap state is
  // cur=0, pre=0x4000, post=0xC000-len, exactly what td_load builds.
  const len = 5000;
  const post = 0xC000 - len;
  const text = Array.from({ length: len }, (_, i) => 'abcdefghij'.charCodeAt(i % 10));
  sim.memory[base + 0x3C07] = len;       // td_len
  sim.memory[base + 0x3C06] = 0;         // td_cur
  sim.memory[base + 0x3C05] = post;      // td_post
  sim.memory[base + 0x3C04] = 0x4000;    // td_pre
  for (let i = 0; i < len; i++) sim.memory[base + post + i] = text[i];

  sim.kbdBuffer.push(0x13);              // ^S
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('saved'));
  assert.match(rowText(sim, STATUS_ROW, 80), /saved/, 'the chain save reports success');

  const chain = chainOf(sim, hello.first);
  assert.equal(chain.length, 3, '5000 characters need three slices');
  assert.equal(chain[0].words[0] & 0xff, 3, 'the first slice stays TEXT');
  const firstName = chain[0].words.slice(2, 8);
  for (let i = 1; i < chain.length; i++) {
    assert.equal(chain[i].words[0] & 0xFF, 0x83,
                 `continuation ${i} is TEXT | 0x80`);
    assert.equal(chain[i].words[0] >> 12, 5, 'the continuation keeps magic 5');
    assert.deepEqual(chain[i].words.slice(2, 8), firstName,
                     `continuation ${i} carries the same name`);
  }

  const stored = [];
  for (const c of chain) {
    for (let j = 0; j < 2040; j++) stored.push(c.words[8 + j]);
  }
  for (let i = 0; i < len; i++) {
    assert.equal(stored[i], text[i], `saved character ${i}`);
  }

  // Reload the chain and compare the buffer it rebuilt.
  openFile(sim, 'hello');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('ted hello'));
  assert.equal(sim.memory[base + 0x3C07], len, 'the whole chain was loaded');
  const loadedPost = sim.memory[base + 0x3C05];
  for (let i = 0; i < len; i++) {
    assert.equal(sim.memory[base + loadedPost + i], text[i],
                 `loaded character ${i}`);
  }

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('ted reports buffer full instead of silently dropping input', () => {
  const sim = boot();
  const base = DATA_SEG << 4;
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 40).includes('ted (new buffer)'));
  openFile(sim, 'hello');

  // A full gap buffer: pre == post and all 32 KiB are text.
  sim.memory[base + 0x3C07] = 0x8000;    // td_len
  sim.memory[base + 0x3C06] = 0;         // td_cur
  sim.memory[base + 0x3C05] = 0x4000;    // td_post
  sim.memory[base + 0x3C04] = 0x4000;    // td_pre
  sim.kbdBuffer.push('A'.charCodeAt(0));
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('buffer full'));

  assert.match(rowText(sim, STATUS_ROW, 80), /ted hello\s+\*?.*L0001:0001 buffer full/);
  assert.equal(sim.memory[base + 0x3C07], 0x8000, 'the buffer length is unchanged');
  assert.equal(sim.memory[base + 0x3C04], 0x4000, 'the gap did not overrun');

  sim.kbdBuffer.push(0x11);
  runUntil(sim, () => !sim.running);
});

test('ted rejects an oversized SD source with source too large', () => {
  const sectors = buildVolume();
  const root = sectors.get(DATA);
  // Second root slot is BIG.BIN; mark it larger than the 32 KiB gap buffer.
  root[32 + 28] = 0x00; root[32 + 29] = 0x90;
  root[32 + 30] = 0; root[32 + 31] = 0;   // 0x9000 bytes
  const sim = boot(sectors);
  setStart(sim, 'BIG.BIN', 1);
  runUntil(sim, (s) => s.segmentRegisters.CS === TED_SEG
                    && s.registers[15] === ted.symbols.td_wait);
  assert.match(rowText(sim, STATUS_ROW, 80), /source too large/);
  assert.doesNotMatch(rowText(sim, STATUS_ROW, 80), /not a text slice/);
});

test('ted opens and saves an SD file', () => {
  const sectors = buildVolume();
  const sim = boot(sectors);
  setStart(sim, 'HELLO.TXT', 1);
  runUntil(sim, (s) => s.segmentRegisters.CS === TED_SEG
                    && s.registers[15] === ted.symbols.td_wait);
  assert.match(rowText(sim, 0, 20), /^HELLO/, 'the FAT file was loaded');
  assert.match(rowText(sim, STATUS_ROW, 80), /^ted HELLO\.TXT/);

  sim.kbdBuffer.push('X'.charCodeAt(0), 0x13);   // insert, then ^S
  runUntil(sim, (s) => /saved|save failed|create failed/.test(rowText(s, STATUS_ROW, 80)));
  assert.match(rowText(sim, STATUS_ROW, 80), /saved/);

  const root = sim.sdCard.sectors.get(DATA);
  const cluster = root[26] | (root[27] << 8);
  const data = sim.sdCard.sectors.get(DATA + cluster - 2);
  assert.equal(String.fromCharCode(...data.slice(0, 6)), 'XHELLO',
               'the FAT file was rewritten');
});

test('ted creates a missing SD file on save', () => {
  const sectors = buildVolume();
  const sim = boot(sectors);
  setStart(sim, 'NOTES.TXT', 1);
  runUntil(sim, (s) => s.segmentRegisters.CS === TED_SEG
                    && s.registers[15] === ted.symbols.td_wait);
  assert.match(rowText(sim, STATUS_ROW, 80), /new file/);
  typeKeys(sim, 'abc');
  runUntil(sim, (s) => rowText(s, STATUS_ROW, 80).includes('L0001:0004'));

  sim.kbdBuffer.push(0x13);                       // ^S
  runUntil(sim, (s) => /saved|save failed|create failed/.test(rowText(s, STATUS_ROW, 80)));
  assert.match(rowText(sim, STATUS_ROW, 80), /saved/);

  const root = sim.sdCard.sectors.get(DATA);
  let entry = -1;
  for (let i = 0; i < 16; i++) {
    const at = i * 32;
    const name = String.fromCharCode(...root.slice(at, at + 11));
    if (name === 'NOTES   TXT') { entry = at; break; }
  }
  assert.ok(entry >= 0, 'the save added a directory entry');
  const cluster = root[entry + 26] | (root[entry + 27] << 8);
  const size = root[entry + 28] | (root[entry + 29] << 8);
  assert.equal(size, 3);
  const data = sim.sdCard.sectors.get(DATA + cluster - 2);
  assert.equal(String.fromCharCode(...data.slice(0, 3)), 'abc');
});
