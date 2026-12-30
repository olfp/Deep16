// sd-dir through the booted console. The directory walk must print the 8.3
// names and sizes and then return to the prompt. The extension loop used to
// count from 11 to 8, so every entry dumped dictionary memory as characters
// until the console looked hung.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, forth, FORTH_CS_SEG, FORTH_DS_SEG } from './dict-harness.js';
import { assemble } from './helpers.js';
import { bdosBlockImage } from './helpers.js';
import { SCREEN_BASE, SLICE_BYTES } from '../scripts/make_slices.mjs';
import fs from 'node:fs';
import {
  buildIfImage, IF_SECTOR, IF_CLUSTER_SECTORS, IF_ROOT_LBA, IF_ROOT_ENTRIES, IF_DATA_LBA,
} from '../scripts/make_if_image.mjs';
import { buildSamples } from '../scripts/make_samples.mjs';
import { fileAttribute, exeFile } from '../scripts/make_if_content.mjs';

const RESERVED = 32, NUMFATS = 2, FATSZ = 520, TOTSEC = 70000;
const DATA = RESERVED + NUMFATS * FATSZ;

const blank = () => new Uint8Array(512);
const put16 = (b, o, v) => { b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff; };
const put32 = (b, o, v) => {
  b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff;
  b[o + 2] = (v >>> 16) & 0xff; b[o + 3] = (v >>> 24) & 0xff;
};
const putName = (b, o, s) => { for (let i = 0; i < s.length; i++) b[o + i] = s.charCodeAt(i); };

function entry(sector, slot, name, cluster, size) {
  const off = slot * 32;
  for (let i = 0; i < 11; i++) sector[off + i] = 0x20;
  putName(sector, off, name);
  sector[off + 11] = 0x20;
  put16(sector, off + 20, (cluster >>> 16) & 0xffff);
  put16(sector, off + 26, cluster & 0xffff);
  put32(sector, off + 28, size);
}

// A minimal FAT32 volume: two root entries, HELLO.TXT in cluster 3 and
// BIG.BIN across clusters 4..6. `serial` and `rows` let a test model a
// different card.
function volume({ serial = 0x12345678, rows } = {}) {
  const sectors = new Map();
  const bs = blank();
  bs[0] = 0xeb; bs[1] = 0x58; bs[2] = 0x90;
  putName(bs, 3, 'MSWIN4.1');
  put16(bs, 11, 512);
  bs[13] = 1;                            // one sector per cluster
  put16(bs, 14, RESERVED);
  bs[16] = NUMFATS;
  put16(bs, 17, 0); put16(bs, 19, 0);
  bs[21] = 0xf8;
  put16(bs, 22, 0); put16(bs, 24, 63); put16(bs, 26, 255);
  put32(bs, 28, 0);
  put32(bs, 32, TOTSEC);
  put32(bs, 36, FATSZ);
  put16(bs, 40, 0); put16(bs, 42, 0);
  put32(bs, 44, 2);                      // root cluster
  put16(bs, 48, 1);                      // FSInfo sector
  put16(bs, 50, 6);
  bs[64] = 0x80; bs[66] = 0x29;
  put32(bs, 67, serial);
  putName(bs, 71, 'NO NAME    ');
  putName(bs, 82, 'FAT32   ');
  bs[510] = 0x55; bs[511] = 0xaa;
  sectors.set(0, bs);

  const info = blank();
  put32(info, 0, 0x41615252);
  put32(info, 0x1e4, 0x61417272);
  put32(info, 0x1e8, 68000);
  put32(info, 0x1ec, 7);
  put16(info, 0x1fe, 0xaa55);
  sectors.set(1, info);

  const fat = blank();
  put32(fat, 0, 0x0ffffff8); put32(fat, 4, 0x0fffffff);
  put32(fat, 8, 0x0fffffff);             // cluster 2: root, end of chain
  put32(fat, 12, 0x0fffffff);            // cluster 3: HELLO.TXT
  put32(fat, 16, 5);                     // cluster 4 -> 5
  put32(fat, 20, 6);                     // cluster 5 -> 6
  put32(fat, 24, 0x0fffffff);            // cluster 6: end
  for (let c = 7; c <= 8; c++) put32(fat, c * 4, 0x0fffffff);
  sectors.set(RESERVED, fat);
  sectors.set(RESERVED + FATSZ, fat);

  const root = blank();
  const list = rows ?? [
    ['HELLO   TXT', 3, 5],
    ['BIG     BIN', 4, 1500],
  ];
  list.forEach(([name, clus, size], slot) => entry(root, slot, name, clus, size));
  sectors.set(DATA, root);
  const hello = blank();
  putName(hello, 0, 'hello');
  sectors.set(DATA + 1, hello);          // cluster 3: HELLO.TXT
  for (let c = 4; c <= 6; c++) {
    const data = blank();
    for (let i = 0; i < data.length; i++) data[i] = (c * 31 + i) & 0xff;
    sectors.set(DATA + (c - 2), data);   // clusters 4..6: BIG.BIN
  }
  return sectors;
}

const bdosSym = bdosBlockImage().symbols;
const forceMediaCheck = (h) => {
  const now = h.sim.msTimer() & 0xFFFF;
  h.sim.memory[0x40000 + bdosSym.f_last_check] = (now - 1000) & 0xFFFF;
};

// sd-base is pre-loaded in the boot snapshot. sd-expansion supplies sd-dir and
// the console hooks; dev owns the hook cells, so load it first.
function bootWithSd(sectors) {
  const h = bootConsole(shipped);
  h.sim.sdCard.sectors = sectors;
  h.type('s" utilities" need');
  h.type('s" dev" need');
  h.type('s" sd-expansion" need');
  return h;
}

function flashWord(sim, slice, cell) {
  const off = SCREEN_BASE + slice * SLICE_BYTES + cell * 2;
  return sim.spiFlash.mem[off] | (sim.spiFlash.mem[off + 1] << 8);
}

function bfEntry(sim, name) {
  for (let i = 0; i < 255; i++) {
    const at = SCREEN_BASE + 16 + i * 16;
    let n = '';
    for (let k = 0; k < 12; k++) {
      const c = sim.spiFlash.mem[at + 4 + k];
      if (!c) break;
      n += String.fromCharCode(c);
    }
    if (n === name) {
      return { type: sim.spiFlash.mem[at] & 0xff,
               first: sim.spiFlash.mem[at + 2] | (sim.spiFlash.mem[at + 3] << 8) };
    }
  }
  return null;
}

function bfChain(sim, first) {
  const out = [];
  let n = first;
  while (n !== 0xFFFF) {
    const words = [];
    for (let i = 0; i < 2048; i++) words.push(flashWord(sim, n, i));
    out.push({ slice: n, words });
    n = words[1];
    if (out.length > 64) throw new Error('BF chain does not terminate');
  }
  return out;
}

function fatEntry(sectors, name) {
  const root = sectors.get(DATA);
  for (let i = 0; i < 16; i++) {
    const at = i * 32;
    let n = '';
    for (let k = 0; k < 11; k++) n += String.fromCharCode(root[at + k]);
    if (n === name) {
      const cluster = root[at + 26] | (root[at + 27] << 8);
      const size = root[at + 28] | (root[at + 29] << 8);
      return { cluster, size };
    }
  }
  return null;
}

function fatBytes(sectors, entry) {
  const out = [];
  for (let off = 0; off < entry.size; off += 512) {
    const s = sectors.get(DATA + entry.cluster - 2 + (off >> 9));
    for (let i = 0; i < 512 && out.length < entry.size; i++) out.push(s[i]);
  }
  return out;
}

const IF_BASE = 0x0E0000;

function ifRoot(sim) {
  const out = {};
  const root = IF_BASE + IF_ROOT_LBA * IF_SECTOR;
  for (let i = 0; i < IF_ROOT_ENTRIES; i++) {
    const o = root + i * 32;
    if (sim.spiFlash.mem[o] === 0 || sim.spiFlash.mem[o] === 0xe5) continue;
    let name = '';
    for (let k = 0; k < 11; k++) name += String.fromCharCode(sim.spiFlash.mem[o + k]);
    out[name] = {
      attr: sim.spiFlash.mem[o + 11],
      cluster: sim.spiFlash.mem[o + 26] | (sim.spiFlash.mem[o + 27] << 8),
      size: sim.spiFlash.mem[o + 28] | (sim.spiFlash.mem[o + 29] << 8),
    };
  }
  return out;
}

function ifFatNext(sim, cluster) {
  const fat = IF_BASE + IF_SECTOR;
  const off = fat + cluster + (cluster >> 1);
  const v = sim.spiFlash.mem[off] | (sim.spiFlash.mem[off + 1] << 8);
  return (cluster & 1) ? (v >>> 4) : (v & 0xfff);
}

function ifFileBytes(sim, entry) {
  const out = [];
  const clusterBytes = IF_CLUSTER_SECTORS * IF_SECTOR;
  let cluster = entry.cluster;
  while (out.length < entry.size && cluster < 0xff8) {
    const at = IF_BASE + (IF_DATA_LBA + (cluster - 2) * IF_CLUSTER_SECTORS) * IF_SECTOR;
    for (let i = 0; i < clusterBytes && out.length < entry.size; i++) {
      out.push(sim.spiFlash.mem[at + i]);
    }
    cluster = ifFatNext(sim, cluster);
  }
  return Buffer.from(out);
}

function codeWords(source) {
  const r = assemble(source);
  assert.equal(r.success, true, r.errors?.join('; '));
  const max = r.memoryChanges.reduce((m, c) => Math.max(m, c.address), -1);
  const words = new Array(max + 1).fill(0);
  for (const c of r.memoryChanges) words[c.address] = c.value & 0xffff;
  return words;
}

function markerWords(offset, value) {
  return codeWords(`.org 0
    MVS R0, CS
    MVS DS, R0
    LDI 0x${offset.toString(16)}
    MOV R2, R0
    LDI 0x${value.toString(16)}
    MOV R3, R0
    ST R3, R2, 0
    JML R10
    NOP`);
}

function remountIf(h) {
  h.type('1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !', 10_000_000);
}

function tileRow(sim, row, count = 80) {
  let out = '';
  for (let c = 0; c < count; c++) {
    const w = sim.memory[0xF1000 + row * 82 + c] & 0xFFFF;
    out += (w & 0x8000) ? String.fromCharCode(0x20 + (w & 0x1FF)) : ' ';
  }
  return out;
}

test('ted IF: loads and saves an internal FAT12 text file', () => {
  const { image } = buildIfImage({
    files: [
      { name: 'HELLO.TXT', data: 'hello internal\n' },
      { name: 'TED.EXE', data: fs.readFileSync('artifacts/if/TED.EXE'),
        attr: fileAttribute('TED.EXE') },
    ],
  });
  const h = bootWithSd(volume());
  const sim = h.sim;
  sim.spiFlash.mem.set(image, 0x0E0000);
  h.type('1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !');
  for (const ch of 'ted if:HELLO.TXT\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  h.pump(60_000_000, () => tileRow(sim, 23, 60).includes('ted HELLO.TXT'));
  assert.match(tileRow(sim, 0, 20), /^hello/);

  sim.kbdBuffer.push('X'.charCodeAt(0), 0x13);    // insert and save
  h.pump(60_000_000, () => tileRow(sim, 23, 80).includes('saved'));
  assert.match(tileRow(sim, 23, 80), /saved/);
  sim.kbdBuffer.push(0x11);
  h.pump(60_000_000, () => h.out().endsWith('\r\n> '));

  const entry = ifRoot(sim)['HELLO   TXT'];
  assert.equal(entry.size, 16, 'the IF file grew by the inserted byte');
  assert.equal(ifFileBytes(sim, entry).toString('latin1'), 'Xhello internal\n');
});

test('ted SD: loads and saves a FAT text file', () => {
  const sectors = volume();
  const h = bootWithSd(sectors);
  const sim = h.sim;
  for (const ch of 'ted SD:HELLO.TXT\n') {
    sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  }
  h.pump(20_000_000, () => tileRow(sim, 23, 60).includes('ted HELLO.TXT'));
  assert.match(tileRow(sim, 0, 20), /^hello/);

  sim.kbdBuffer.push('X'.charCodeAt(0), 0x13);    // insert and save
  h.pump(20_000_000, () => tileRow(sim, 23, 80).includes('saved'));
  sim.kbdBuffer.push(0x11);                        // ^Q
  h.pump(20_000_000, () => h.out().endsWith('\r\n> '));

  const root = sim.sdCard.sectors.get(DATA);
  const cluster = root[26] | (root[27] << 8);
  const data = sim.sdCard.sectors.get(DATA + cluster - 2);
  assert.equal(String.fromCharCode(...data.slice(0, 6)), 'Xhello');
});

test('sd-dir lists the 8.3 names and returns to the prompt', () => {
  const h = bootWithSd(volume());
  assert.equal(h.number('fat-mount . cr'), 0, 'the volume mounts');

  const body = h.type('sd-dir');
  assert.match(body, /HELLO\.TXT\s+5\s+BIG\.BIN\s+1500\s+\r\n ok\r\n> $/,
               'two rows, then the prompt');
  assert.ok(body.length < 200, `sd-dir printed ${body.length} bytes`);
});

test('list SD: prints a file body, including a two-character extension', () => {
  const data = volume({
    rows: [
      ['HELLO   TXT', 3, 5],
      ['README  MD', 7, 12],
    ],
  });
  const hello = new Uint8Array(512);
  putName(hello, 0, 'hello');
  data.set(DATA + 1, hello);
  const readme = new Uint8Array(512);
  putName(readme, 0, 'hello readme');
  data.set(DATA + 5, readme);
  const h = bootWithSd(data);

  assert.match(h.type('list SD:HELLO.TXT'), /hello ok\r\n> $/);
  assert.match(h.type('list SD:README.MD'), /hello readme ok\r\n> $/,
               'the 8.3 name matcher pads a two-character extension');
  assert.equal(h.number('depth . cr'), 0, 'list leaves the stack clean');
});

test('dir SD: selects the SD volume after an IF command', () => {
  const h = bootWithSd(volume());
  const ifList = h.type('dir if:');
  assert.match(ifList, /TED\.BIN|LILA\.FTH/, 'the IF listing comes from the IF volume');
  const sdList = h.type('dir SD:');
  assert.match(sdList, /HELLO\.TXT\s+5/);
  assert.doesNotMatch(sdList, /TED\.BIN|LILA\.FTH/, 'SD: re-selects the SD card');
  h.type('dir if:');
  assert.match(h.type('list SD:HELLO.TXT'), /hello/, 'list SD: follows the switch');
  assert.equal(h.number('depth . cr'), 0, 'the switch leaves the stack clean');
});

test('dir SD: filters a trailing * and accepts an exact name', () => {
  const h = bootWithSd(volume({
    rows: [
      ['HELLO   TXT', 3, 5],
      ['BIG     BIN', 4, 1500],
      ['README  MD', 7, 30],
    ],
  }));
  assert.match(h.type('dir SD:HEL*'), /HELLO\.TXT\s+5/);
  assert.doesNotMatch(h.type('dir SD:HEL*'), /BIG\.BIN/);
  assert.match(h.type('dir SD:hello.txt'), /HELLO\.TXT\s+5/,
               'matching is case-insensitive');
  assert.match(h.type('dir SD:BIG.BIN'), /BIG\.BIN\s+1500/);
  assert.match(h.type('dir SD:README.MD'), /README\.MD\s+30/,
               'a two-character extension matches exactly');
  assert.match(h.type('dir SD:*'), /HELLO\.TXT\s+5\s+BIG\.BIN\s+1500/);
  const none = h.type('dir SD:Z*');
  assert.doesNotMatch(none, /HELLO|BIG|README/);
  assert.match(h.type('dir SD:HEL*X'), /dir: bad wildcard/);
  assert.match(h.type('dir SD:*.TXT'), /HELLO\.TXT\s+5/);
  assert.doesNotMatch(h.type('dir SD:*.TXT'), /BIG\.BIN/);
  assert.match(h.type('dir SD:*.BIN'), /BIG\.BIN\s+1500/);
  assert.match(h.type('dir SD:*.MD'), /README\.MD\s+30/);
  assert.match(h.type('dir SD:*_TXT'), /HELLO\.TXT/,
               'the separator before the extension is arbitrary');
  assert.doesNotMatch(h.type('dir SD:*.ZZZ'), /HELLO|BIG|README/);
  assert.match(h.type('dir SD:*TXT'), /dir: bad wildcard/);
  assert.equal(h.number('depth . cr'), 0, 'dir leaves the stack clean');
});

test('copy handles SD to SD, BF to SD and SD to BF', () => {
  const h = bootWithSd(volume());
  assert.match(h.type('copy SD:HELLO.TXT SD:COPY.TXT'), /copied/);
  assert.match(h.type('dir SD:'), /COPY\.TXT\s+5/);
  assert.match(h.type('list SD:COPY.TXT'), /hello ok/);
  assert.match(h.type('copy SD:BIG.BIN SD:BIG2.BIN'), /copied/);
  assert.match(h.type('dir SD:'), /BIG2\.BIN\s+1500/);
  assert.equal(h.number('depth . cr'), 0, 'copy leaves the stack clean');
});

test('the chess engine and the packed chessui asset load from IF', () => {
  const h = bootWithSd(volume());
  assert.match(h.type('s" chess" need', 400_000_000), /ok/);
  const h2 = bootWithSd(volume());
  assert.match(h2.type('s" chessui" need', 900_000_000), /ok/);
  assert.match(h2.type('cui-load', 400_000_000), /ok/);
  assert.equal(h2.number('0 cui-word@ u.'), 0xd16c, 'CHESSUI.BIN loaded into 0xD000');
});

test('IF files extend across clusters and copy byte-exact', () => {
  const h = bootWithSd(volume());
  h.type('dir if:');
  assert.match(h.type('copy if:GFX.FTH if:GFXCOPY.FTH'), /copied/);

  const src = h.type('list if:GFX.FTH');
  const dst = h.type('list if:GFXCOPY.FTH');
  const srcBody = src.slice('list if:GFX.FTH'.length);
  const dstBody = dst.slice('list if:GFXCOPY.FTH'.length);
  assert.equal(dstBody, srcBody, 'the 3 KB source copies byte for byte');

  h.type('create b 2000 allot b 2000 65 fill');
  h.type('b 2000 save if:BIG2000.TXT');
  assert.match(h.type('dir if:BIG2000.TXT'), /BIG2000\.TXT\s+2000/,
               'a save past one cluster records the full size');
  assert.equal(h.number('depth . cr'), 0);
});

test('copy selects the FAT volume named by the target', () => {
  const h = bootWithSd(volume());
  // After an IF command the selected FAT device is IF; SD: must switch back.
  h.type('dir if:');
  assert.match(h.type('copy SD:HELLO.TXT SD:COPY2.TXT'), /copied/);
  assert.match(h.type('list SD:COPY2.TXT'), /hello/);

  // And IF: must switch back after an SD operation.
  h.type('list SD:COPY2.TXT');
  assert.match(h.type('copy if:HELLO.FTH if:HCOPY.FTH'), /copied/);
  assert.match(h.type('list if:HCOPY.FTH'), /hello from the user flash/);

  // A FAT-to-FAT copy across volumes would drop the open handles.
  assert.match(h.type('copy if:HCOPY.FTH SD:NO.TXT'),
               /different FAT volumes/);
  assert.equal(h.number('depth . cr'), 0, 'the copy leaves the stack clean');
});

test('rename SD: moves the name and keeps the body', () => {
  const h = bootWithSd(volume());
  assert.match(h.type('rename SD:HELLO.TXT SD:HI.TXT'), /renamed/);
  assert.match(h.type('dir SD:'), /HI\.TXT\s+5/);
  assert.doesNotMatch(h.type('dir SD:'), /HELLO\.TXT/);
  assert.match(h.type('rename SD:HI.TXT SD:BIG.BIN'), /destination exists/);
  assert.match(h.type('dir SD:'), /HI\.TXT\s+5/);
  assert.match(h.type('rename SD:HI.TXT SD:HI.TXT'), /same name/);
  assert.equal(h.number('depth . cr'), 0, 'rename leaves the stack clean');
});

test('ted-start writes the app startup block', () => {
  const h = bootConsole(shipped);
  h.type('s" hello" 0 ted-start');
  const at = (0x8000 << 4) + 0x2F00;
  assert.equal(h.sim.memory[at], 0x2ED7, 'startup magic');
  assert.equal(h.sim.memory[at + 1], 0, 'BF device');
  assert.equal(h.sim.memory[at + 3], 5, 'name length');
  let name = '';
  for (let i = 0; i < 5; i++) name += String.fromCharCode(h.sim.memory[at + 4 + i]);
  assert.equal(name, 'hello');
  h.type('ted-clear');
  assert.equal(h.sim.memory[at], 0, 'ted-clear removes the target');
  assert.equal(h.number('depth . cr'), 0);
});

test('a hex literal parses through load SD:', () => {
  const h = bootWithSd(volume());
  h.type('s" : hx 0x0FD1 ;" save SD:HEX.FTH');
  assert.match(h.type('dir SD:'), /HEX\.FTH\s+13/);
  assert.match(h.type('load SD:HEX.FTH'), /ok/);
  assert.equal(h.number('hx . cr'), 4049);
});

test('two handles stay independent and a third open fails', () => {
  const h = bootWithSd(volume());
  const out = h.type('s" HELLO.TXT" 0 sopen s" BIG.BIN" 0 sopen ' +
                     's" HELLO.TXT" 0 sopen . cr swap sclose drop sclose drop');
  assert.match(out, /-1\s+ok/, 'the third open reports -1');
  assert.equal(h.number('depth . cr'), 0, 'both closes leave the stack clean');

  const again = h.type('s" HELLO.TXT" 0 sopen dup . cr sclose drop');
  assert.match(again, /[01]\s+ok/, 'closing frees a slot for the next open');
  assert.equal(h.number('depth . cr'), 0);
});

test('sd-dir auto-inits and mounts, and hides AppleDouble aliases', () => {
  const sectors = volume();
  // macOS leaves a ._AGENT.md AppleDouble file behind; its 8.3 alias is
  // _AGENT~7.MD. The listing must not show the alias.
  const root = sectors.get(DATA);
  putName(root, 2 * 32, '_AGENT~7.MD');
  root[2 * 32 + 11] = 0x20;
  put32(root, 2 * 32 + 28, 0);
  const h = bootWithSd(sectors);

  const body = h.type('sd-dir');
  assert.match(body, /HELLO\.TXT\s+5\s+BIG\.BIN\s+1500\s+\r\n ok\r\n> $/,
               'the first access mounted the card');
  assert.doesNotMatch(body, /_AGENT/, 'the AppleDouble alias is hidden');
});

test('the BDOS media check remounts a swapped card', () => {
  const h = bootWithSd(volume());
  assert.match(h.type('dir SD:'), /HELLO\.TXT\s+5\s+BIG\.BIN\s+1500/);

  h.sim.sdCard.sectors = volume({
    serial: 0x87654321,
    rows: [
      ['SECOND  TXT', 3, 6],
      ['OTHER   BIN', 4, 900],
    ],
  });
  // Force the quiet period so the next access fingerprint the card.
  forceMediaCheck(h);

  const body = h.type('dir SD:');
  assert.match(body, /SECOND\.TXT\s+6\s+OTHER\.BIN\s+900/, 'the new card is listed');
  assert.doesNotMatch(body, /HELLO/, 'the old card is gone');
  assert.equal(h.number('depth . cr'), 0, 'dir SD: leaves the stack clean');
});

test('the BDOS media check reports a pulled card and recovers', () => {
  const h = bootWithSd(volume());
  assert.match(h.type('dir SD:'), /HELLO\.TXT\s+5/);

  // An empty card has no BPB, so the media check sees the volume disappear.
  h.sim.sdCard.sectors = new Map();
  forceMediaCheck(h);
  const gone = h.type('dir SD:');
  assert.match(gone, /SD: card not ready/);
  assert.equal(h.number('depth . cr'), 0);

  // Put a card back; the next access after the quiet period mounts it.
  h.sim.sdCard.sectors = volume({ serial: 0x0BADF00D });
  forceMediaCheck(h);
  assert.match(h.type('dir SD:'), /HELLO\.TXT\s+5\s+BIG\.BIN\s+1500/);
  assert.equal(h.number('depth . cr'), 0);
});


test('BDOS 41 device ABI probe', () => {
  const h = bootConsole(shipped);
  assert.ok(true);
});


test('IF: routes dir and list to the internal FAT12 volume', () => {
  const { image } = buildIfImage({
    files: [
      { name: 'HELLO.TXT', data: 'hello internal\n' },
      { name: 'HI.FTH', data: ': hi ." hi" ;\n' },
    ],
  });
  const h = bootWithSd(volume());
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  const d = h.type('dir if:');
  assert.match(d, /HELLO\.TXT/);
  assert.match(d, /HI\.FTH/);
  assert.match(h.type('list if:HELLO.TXT'), /hello internal/);
  h.type('load if:HI.FTH');
  assert.match(h.type('hi'), /hi/);
  h.type('s" saved" save if:NEW.TXT');
  const after = h.type('dir if:');
  assert.match(after, /NEW\.TXT/);
  assert.match(after, /HELLO\.TXT/);
  h.type('delete if:HI.FTH');
  assert.doesNotMatch(h.type('dir if:'), /HI\.FTH/);
});




test('Forth refuses run and the shell runs an EXE from IF', () => {
  const app = exeFile({
    entrySeg: 0x5000,
    chunks: [{ segment: 0x5000, offset: 0, words: codeWords(`.org 0
      LDI 0x3000
      SL R0, 1
      MVS DS, R0
      LDI 0x1234
      MOV R3, R0
      LDI 0x500
      MOV R2, R0
      ST R3, R2, 0
      JML R10
      NOP`) }],
  });
  const { image } = buildIfImage({
    files: [
      { name: 'FORTH.EXE', data: fs.readFileSync('artifacts/if/FORTH.EXE'),
        attr: fileAttribute('FORTH.EXE') },
      { name: 'TEST.EXE', data: app },
    ],
  });
  const h = bootConsole(shipped, { ifBytes: image });
  h.sim.memory[0x60500] = 0;
  assert.match(h.type('run if:TEST.EXE'), /run: exit Forth \(bye\) to launch apps/);
  assert.equal(h.sim.memory[0x60500], 0, 'Forth did not launch the app');
  const back = h.send('bye', 60_000_000, (s) => s.endsWith('shell> '));
  assert.ok(back.endsWith('shell> '), 'bye returns to the shell');
  const out = h.shell('run IF:TEST.EXE', 60_000_000);
  assert.ok(out.endsWith('shell> '), 'shell run returns to the prompt');
  assert.equal(h.sim.memory[0x60500], 0x1234, 'the app ran from the shell');
});

test('load if: streams a text file larger than one buffer', () => {
  const pad = '\\ ' + 'x'.repeat(60);
  const lines = [': big-a 111 ;', ...Array.from({ length: 60 }, () => pad)];
  lines.push(': big-ok 4242 ;');
  const text = lines.join('\n') + '\n';
  assert.ok(text.length > 2040, `fixture is ${text.length} bytes`);
  const { image } = buildIfImage({ files: [{ name: 'BIG.FTH', data: text }] });
  const h = bootWithSd(volume());
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  h.type('load if:BIG.FTH');
  assert.equal(h.number('big-ok .'), 4242, 'the last line still runs');
  assert.equal(h.number('depth .'), 0, 'no stack left after a simple long file');
});

test('load names a slice that is not in the image', () => {
  const h = bootWithSd(volume());
  // A miss used to be silent: the load looked successful and the caller's
  // words stayed undefined, which is impossible to tell from the prompt.
  assert.match(h.type('load nosuch'), /load: not found: NOSUCH\.FTH/);
  assert.match(h.type('load bx'), /Loading bx/);
});

test('a nested need resumes its parent after the child and after the token', () => {
  const { image } = buildIfImage({
    files: [
      { name: 'CHILD.FTH', data: ': child-val 41 ;\n' },
      { name: 'CHILD2.FTH', data: ': child2-val 7 ;\n' },
      {
        name: 'PARENT.FTH',
        data: [
          ': before-val 1 ;',
          's" CHILD.FTH" need',
          ': parent-val child-val 1+ ;',
          's" CHILD.FTH" need s" CHILD2.FTH" need',
          ': multi-val child2-val parent-val + ;',
        ].join('\n') + '\n',
      },
    ],
  });
  const h = bootWithSd(volume());
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  const out = h.type('load if:PARENT.FTH', 120_000_000);
  assert.match(out, /Loading CHILD\.FTH\r?\n/, out);
  assert.match(out, /Loading CHILD2\.FTH/, out);
  assert.equal(h.number('parent-val .'), 42, 'the line after the nested need runs');
  assert.equal(h.number('multi-val .'), 49, 'two needs on one line both run');
  assert.equal(h.number('depth .'), 0, 'the loader leaves the stack clean');
});

test('load if:chessui.fth pulls in its engine and leaves the asset to runtime', () => {
  const h = bootConsole(shipped);
  const out = h.type('load if:chessui.fth', 400_000_000);
  assert.match(out, /Loading chessui[\s\S]*Loading chess(?:\r?\n)/, out);
  assert.doesNotMatch(out, /Loading chessui-art|Loading chess-sound/, out);
  assert.match(h.type("' chessui ."), /-?\d+\s+ ok/);
  assert.match(h.type("' chess ."), /-?\d+\s+ ok/, 'the nested engine is defined');
  assert.match(h.type("' cui-load ."), /-?\d+\s+ ok/, 'the binary loader is defined');
});

test('load if:snakefu.fth loads the snake full source from IF', () => {
  const h = bootConsole(shipped);
  const out = h.type('load if:snakefu.fth', 150_000_000);
  assert.match(out, / ok/, out);
  assert.match(h.type("' snake ."), /-?\d+\s+ ok/);
});



test('obj-load reads a typed object and rejects a bad header', () => {
  const app = assemble(`
        .org 0
        LDI 0x1000
        OR R0, 15
        MVS DS, R0
        LDI 0x2321
        MOV R3, R0
        LSI R2, 0
        ST R3, R2, 0
        JML R10
        NOP
  `);
  assert.equal(app.success, true, app.errors?.join('; '));
  const max = app.memoryChanges.reduce((m, c) => Math.max(m, c.address), -1);
  const code = new Array(max + 1).fill(0);
  for (const c of app.memoryChanges) code[c.address] = c.value & 0xffff;
  const typed = (magic, type, segment, words) => {
    const cells = [magic, type, 0, words.length, segment, ...words];
    const b = Buffer.alloc(cells.length * 2);
    cells.forEach((w, i) => b.writeUInt16LE(w & 0xffff, i * 2));
    return b;
  };
  const packed = typed(0xd16f, 8, 0x9000, [0x1111, 0x2222, 0x3333, 0x4444]);
  const binary = typed(0xd16f, 4, 0x9000, code);
  const bad = typed(0x1234, 8, 0x9000, [1]);
  const { image } = buildIfImage({
    files: [{ name: 'PACK.BIN', data: packed }, { name: 'APP.BIN', data: binary },
            { name: 'BAD.BIN', data: bad }],
  });
  const h = bootWithSd(volume());
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  h.type('1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !');
  assert.match(h.type('s" PACK.BIN" obj-load .'), /8\s+ok/);
  assert.equal(h.sim.memory[0x90000], 0x1111, 'the packed payload is copied');
  assert.equal(h.sim.memory[0x90003], 0x4444);
  assert.match(h.type('s" APP.BIN" obj-load .'), /4\s+ok/);
  assert.equal(h.sim.memory[0x90000], 0x2321, 'the typed binary ran');
  assert.match(h.type('s" BAD.BIN" obj-load .'), /-1\s+ok/);
});


test('sample-file plays a ULAW file from IF', () => {
  const ping = buildSamples().ping;
  const { image } = buildIfImage({ files: [{ name: 'PING.ULW', data: ping.bytes }] });
  const h = bootWithSd(volume());
  h.type('s" audio" need');
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  h.type('1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !');
  const out = h.type('s" PING.ULW" sample-file');
  assert.match(out, / ok/, 'sample output: ' + JSON.stringify(out));
  const win = 0xE0000;
  assert.equal(h.sim.memory[win] & 0xffff, 1, 'run flag set: ' + JSON.stringify(out));
});

test('sd-load-word evaluates a control-flow definition across chunks', () => {
  const pad = '\\ ' + 'x'.repeat(58);
  const lines = [': big-check ( n -- n )', '  dup 0= if'];
  for (let i = 0; i < 300; i++) lines.push(pad);
  lines.push('    1 +', '  then', '  1000 0 do i drop loop', '  ;');
  const text = lines.join('\n') + '\n';
  assert.ok(text.length > 3 * 2040, `fixture is ${text.length} bytes`);
  const { image } = buildIfImage({ files: [{ name: 'BIG.FTH', data: text }] });
  const h = bootWithSd(volume());
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  h.type('1 0 41 bdos drop 0 fat-mounted ! 0 sd-inited !');
  h.type('s" BIG.FTH" sd-load-word');
  assert.equal(h.number('0 big-check .'), 1);
  assert.equal(h.number('5 big-check .'), 5);
  assert.equal(h.number('depth .'), 0, 'the loader balances the data stack');
});

test('resident shell dir defaults to IF and keeps wildcard and device filters', () => {
  const h = bootConsole(shipped);
  const d = h.type('dir', 30_000_000);
  assert.match(d, /SHELL\.FTH/);
  assert.match(d, /TED\.EXE/);
  assert.doesNotMatch(d, /start\/TXT/, 'default dir lists IF, not BF');

  const bf = h.type('dir BF:', 30_000_000);
  assert.match(bf, /start\/TXT/);
  assert.doesNotMatch(bf, /SHELL\.FTH/);

  const exes = h.type('dir IF:*.EXE', 30_000_000);
  for (const name of ['TED.EXE', 'PACMAN.EXE', 'FLAPPY.EXE', 'FROGGER.EXE', 'FORTH.EXE']) {
    assert.match(exes, new RegExp(name.replace('.', '\\.')), name);
  }
  assert.doesNotMatch(exes, /SHELL\.FTH/);
  assert.match(h.type('dir IF:*.FTH', 30_000_000), /SHELL\.FTH/);
  assert.match(h.type('dir IF:TED*', 30_000_000), /TED\.EXE/);
  assert.doesNotMatch(h.type('dir IF:*.ZZZ', 30_000_000), /TED\.EXE|SHELL\.FTH/);
  assert.match(h.type('dir IF:*.EXE*', 30_000_000), /dir: bad wildcard/);
  assert.equal(h.number('depth . cr'), 0);
});

test('shell copy, rename and delete keep FAT attributes and persist on IF', () => {
  const h = bootConsole(shipped);
  assert.match(h.type('copy TED.EXE SP.EXE', 100_000_000), /copied/);
  let root = ifRoot(h.sim);
  assert.equal(root['TED     EXE'].attr, 0xE0, 'TED.EXE is archive|special|resident');
  assert.equal(root['SP      EXE'].attr, 0xE0, 'copy keeps the attribute');
  assert.deepEqual(ifFileBytes(h.sim, root['SP      EXE']),
                   ifFileBytes(h.sim, root['TED     EXE']), 'copy is byte-exact');

  assert.match(h.type('ren SP.EXE SP2.EXE', 100_000_000), /renamed/);
  root = ifRoot(h.sim);
  assert.equal(root['SP      EXE'], undefined);
  assert.equal(root['SP2     EXE'].attr, 0xE0, 'rename keeps the attribute');
  assert.match(h.type('dir *.EXE', 30_000_000), /SP2\.EXE/);

  remountIf(h);
  root = ifRoot(h.sim);
  assert.equal(root['SP2     EXE'].attr, 0xE0, 'renamed attribute persisted');
  assert.match(h.type('dir *.EXE', 30_000_000), /SP2\.EXE/);
  assert.match(h.type('del SP2.EXE', 100_000_000), /ok/);
  assert.equal(ifRoot(h.sim)['SP2     EXE'], undefined, 'delete persisted in flash');

  assert.match(h.type('s" persist-if" save IF:PERSIST.TXT', 100_000_000), /ok/);
  assert.equal(ifRoot(h.sim)['PERSIST TXT'].size, 10);
  remountIf(h);
  assert.match(h.type('list IF:PERSIST.TXT', 30_000_000), /persist-if/);
  assert.match(h.type('delete IF:PERSIST.TXT', 100_000_000), /ok/);
  assert.equal(ifRoot(h.sim)['PERSIST TXT'], undefined);
  remountIf(h);
  assert.doesNotMatch(h.type('dir IF:PERSIST.TXT', 30_000_000), /PERSIST\.TXT\s+10/);
  assert.equal(h.number('depth . cr'), 0);
});

test('shell runs .EXE images in active and special slots and rejects malformed files', () => {
  const active = exeFile({
    entrySeg: 0x5000, entryOff: 4,
    chunks: [
      { segment: 0x5000, offset: 0, words: [0, 0, 0, 0, ...markerWords(0x100, 0x1234)] },
      { segment: 0x6000, offset: 0, words: [0xBEEF] },
    ],
  });
  const dir = exeFile({
    entrySeg: 0x5000,
    chunks: [{ segment: 0x5000, offset: 0, words: markerWords(0x200, 0x7777) }],
  });
  const specialWords = codeWords(`.org 0
    LDI 0x0200
    MOV R2, R0
    MVS R3, CS
    ST R3, R2, 0
    LDI 0x0201
    MOV R2, R0
    MVS R3, DS
    ST R3, R2, 0
    LDI 0x0202
    MOV R2, R0
    MVS R3, SS
    ST R3, R2, 0
    JML R10
    NOP`);
  const special = exeFile({
    entrySeg: 0x7000,
    chunks: [{ segment: 0x7000, offset: 0, words: specialWords }],
  });
  const badAttr = exeFile({
    entrySeg: 0x5000,
    chunks: [{ segment: 0x5000, offset: 0, words: markerWords(0x300, 0x1999) }],
  });
  const base = exeFile({
    entrySeg: 0x5000,
    chunks: [{ segment: 0x5000, offset: 0, words: markerWords(0x300, 0x1999) }],
  });
  const badMagic = Buffer.from(base);
  badMagic.writeUInt16LE(0, 0);
  const badVersion = Buffer.from(base);
  badVersion.writeUInt16LE(2, 2);
  const badSum = Buffer.from(base);
  badSum[badSum.length - 1] ^= 1;
  const malformed = {
    'BADMAG.EXE': badMagic,
    'BADVER.EXE': badVersion,
    'BADSUM.EXE': badSum,
    'TRUNC.EXE': base.subarray(0, 20),
    'BADSEG.EXE': exeFile({
      entrySeg: 0x4000,
      chunks: [{ segment: 0x4000, offset: 0, words: markerWords(0x300, 0x1999) }],
    }),
    'ZERO.EXE': exeFile({ entrySeg: 0x5000, chunks: [] }),
    'BADENT.EXE': exeFile({
      entrySeg: 0x5000, entryOff: 100,
      chunks: [{ segment: 0x5000, offset: 0, words: markerWords(0x300, 0x1999) }],
    }),
  };
  const files = [
    { name: 'FOO.EXE', data: active, attr: 0x20 },
    { name: 'DIR.EXE', data: dir, attr: 0x20 },
    { name: 'SPEC.EXE', data: special, attr: 0xE0 },
    { name: 'BAD.EXE', data: badAttr, attr: 0x80 },
    ...Object.entries(malformed).map(([name, data]) => ({ name, data, attr: 0x20 })),
  ];
  const { image } = buildIfImage({ files });
  const h = bootConsole(shipped, { stayShell: true });
  const sim = h.sim;
  sim.spiFlash.mem.set(image, IF_BASE);
  const seg = (s, off) => (s << 4) + off;
  const activeMarker = () => sim.memory[seg(0x5000, 0x100)];

  const foo = h.shell('FOO', 10_000_000);
  assert.ok(foo.endsWith('shell> '), 'bare foo returns to the shell');
  assert.equal(activeMarker(), 0x1234, 'bare foo runs FOO.EXE at entryOff 4');
  assert.equal(sim.memory[seg(0x6000, 0)], 0xBEEF, 'secondary data chunk loaded');
  sim.memory[seg(0x5000, 0x100)] = 0;
  assert.ok(h.shell('FOO.EXE', 10_000_000).endsWith('shell> '));
  assert.equal(activeMarker(), 0x1234, 'explicit .EXE extension works');

  sim.memory[seg(0x5000, 0x200)] = 0;
  const listing = h.shell('dir IF:*.EXE', 30_000_000);
  assert.match(listing, /DIR\.EXE/);
  assert.match(listing, /SPEC\.EXE/);
  assert.match(listing, /BAD\.EXE/, 'attribute 0x80 is not hidden');
  assert.equal(sim.memory[seg(0x5000, 0x200)], 0, 'built-in dir wins over DIR.EXE');
  assert.ok(h.shell('DIR.EXE', 10_000_000).endsWith('shell> '));
  assert.equal(sim.memory[seg(0x5000, 0x200)], 0x7777, 'DIR.EXE runs explicitly');

  for (let i = 0; i < 16; i++) {
    sim.memory[seg(0x5000, 0x400 + i)] = 0xA500 + i;
    sim.memory[seg(0x6000, 0x400 + i)] = 0xB600 + i;
  }
  assert.ok(h.shell('SPEC', 10_000_000).endsWith('shell> '));
  assert.equal(sim.memory[seg(0x8000, 0x200)], 0x7000, 'special CS');
  assert.equal(sim.memory[seg(0x8000, 0x201)], 0x8000, 'special DS');
  assert.equal(sim.memory[seg(0x8000, 0x202)], 0x8000, 'special SS');
  for (let i = 0; i < 16; i++) {
    assert.equal(sim.memory[seg(0x5000, 0x400 + i)], 0xA500 + i, `active code marker ${i}`);
    assert.equal(sim.memory[seg(0x6000, 0x400 + i)], 0xB600 + i, `active data marker ${i}`);
  }

  sim.memory[seg(0x5000, 0x300)] = 0;
  assert.match(h.shell('BAD', 10_000_000), /invalid attribute/);
  assert.equal(sim.memory[seg(0x5000, 0x300)], 0, 'resident-without-special is rejected');
  for (const name of Object.keys(malformed)) {
    const out = h.shell(name, 10_000_000);
    assert.match(out, /bad executable/, name);
    assert.ok(out.endsWith('shell> '), `${name} returns to the prompt`);
    assert.equal(sim.memory[seg(0x5000, 0x300)], 0, `${name} did not execute`);
  }
});

test('ted special call preserves the active slot and caller state', () => {
  const h = bootConsole(shipped);
  const sim = h.sim;
  const seg = (s, off) => (s << 4) + off;
  for (let i = 0; i < 16; i++) {
    sim.memory[seg(0x5000, 0x400 + i)] = 0xA500 + i;
    sim.memory[seg(0x6000, 0x400 + i)] = 0xB600 + i;
  }
  h.type('123 456', 10_000_000);
  let entered = false;
  h.send('ted', 30_000_000, () => {
    entered = sim.segmentRegisters.CS === 0x7000;
    return entered;
  });
  assert.ok(entered, 'ted runs the special app by its FAT attribute into CS=0x7000');
  assert.equal(sim.segmentRegisters.DS, 0x8000, 'special DS');
  assert.equal(sim.segmentRegisters.SS, 0x8000, 'special SS');
  assert.equal(sim.segmentRegisters.CS, 0x7000, 'special CS');
  h.pump(1_000_000, () => false);
  const from = h.out().length;
  sim.kbdBuffer.push(0x11);                         // ^Q
  assert.ok(h.pump(30_000_000, () => h.out().slice(from).endsWith('\r\n> ')),
            'ted returns to the Forth prompt');
  assert.equal(h.number('+ . cr'), 579, 'caller data stack survived the special call');
  assert.equal(h.number('depth . cr'), 0, 'stack balanced after the caller values');
  for (let i = 0; i < 16; i++) {
    assert.equal(sim.memory[seg(0x5000, 0x400 + i)], 0xA500 + i, `active code marker ${i}`);
    assert.equal(sim.memory[seg(0x6000, 0x400 + i)], 0xB600 + i, `active data marker ${i}`);
  }
  assert.equal(h.sysDs(0xFA00), 0, 'system shell hook cell remains clear');
});

test('FORTH.EXE and a game reuse the active slot and return to the prompt', () => {
  const h = bootConsole(shipped, { stayShell: true });
  const sim = h.sim;
  const codeChunk = forth.chunks.find((c) => c.segment === FORTH_CS_SEG && (c.offset ?? 0) === 0);
  const dataChunk = forth.chunks.find((c) => c.segment === FORTH_DS_SEG && (c.offset ?? 0) === 0x3000);
  assert.ok(codeChunk && dataChunk, 'FORTH.EXE carries code and data chunks');
  const captureForth = () => {
    const img = { code: [], data: [] };
    for (let i = 0; i < 8; i++) {
      img.code.push(sim.memory[(FORTH_CS_SEG << 4) + 0x100 + i]);
      img.data.push(sim.memory[(FORTH_DS_SEG << 4) + 0x3000 + i]);
    }
    return img;
  };
  const checkForth = (want) => {
    const now = captureForth();
    assert.deepEqual(now.code, want.code, 'FORTH code chunk reloaded');
    assert.deepEqual(now.data, want.data, 'FORTH data chunk reloaded');
  };
  const entered = h.send('FORTH.EXE', 120_000_000, (s) => s.endsWith('\n> '));
  assert.match(entered, /Hello DeepForth!/);
  assert.equal(sim.segmentRegisters.CS, FORTH_CS_SEG, 'FORTH runs at CS=0x5000');
  assert.equal(sim.segmentRegisters.DS, FORTH_DS_SEG, 'FORTH private DS=0x6000');
  assert.equal(sim.memory[(FORTH_CS_SEG << 4) + 0x100], codeChunk.words[0x100],
               'FORTH code chunk loaded');
  const forthImage = captureForth();
  assert.ok(h.send('bye', 60_000_000, (s) => s.endsWith('shell> ')).endsWith('shell> '));

  const original = sim.step.bind(sim);
  let ticks = 0, frameMilestone = 0, enteredGame = false, sent = false;
  sim.step = function () {
    const r = original();
    if (sim.segmentRegisters.CS === 0x5000) {
      enteredGame = true;
      if (++ticks % 0x400 === 0) {
        frameMilestone++;
        sim.memory[0xF0066] = ((frameMilestone & 1) ? 2 : 0) | (sim.uartRxAvailable() ? 8 : 0);
        if (frameMilestone === 40 && !sent) { sim.kbdBuffer.push(0x71); sent = true; }
      }
    }
    return r;
  };
  let out;
  try {
    out = h.shell('FROGGER', 30_000_000);
  } finally {
    sim.step = original;
  }
  assert.ok(enteredGame, 'FROGGER.EXE ran in the active slot');
  assert.ok(out.endsWith('shell> '), 'the game returned to the shell prompt');

  const again = h.send('forth', 120_000_000, (s) => s.endsWith('\n> '));
  assert.match(again, /Hello DeepForth!/);
  assert.equal(sim.segmentRegisters.CS, FORTH_CS_SEG, 'FORTH reloaded at CS=0x5000');
  assert.equal(sim.segmentRegisters.DS, FORTH_DS_SEG, 'FORTH reloaded private DS=0x6000');
  checkForth(forthImage);
  assert.ok(h.send('bye', 60_000_000, (s) => s.endsWith('shell> ')).endsWith('shell> '));
});

test('shell FAT commands report a missing SD card and keep the prompt', () => {
  const h = bootConsole(shipped);
  h.sim.sdCard.sectors = new Map();
  const commands = [
    'dir SD:',
    'list SD:HELLO.TXT',
    'delete SD:HELLO.TXT',
    'copy SD:HELLO.TXT SD:COPY.TXT',
    'rename SD:HELLO.TXT SD:HI.TXT',
    's" x" save SD:NEW.TXT',
    'load SD:HELLO.FTH',
  ];
  for (const cmd of commands) {
    const out = h.type(cmd, 30_000_000);
    assert.match(out, /SD: card not ready/, cmd);
    assert.ok(out.endsWith('\r\n> '), `${cmd} leaves the prompt`);
  }
  const refusal = h.type('run SD:FOO', 30_000_000);
  assert.match(refusal, /run: exit Forth \(bye\) to launch apps/);
  assert.equal(h.number('depth . cr'), 0);
  assert.ok(h.send('bye', 60_000_000, (s) => s.endsWith('shell> ')).endsWith('shell> '));
  const shellRun = h.shell('run SD:FOO', 30_000_000);
  assert.match(shellRun, /SD: card not ready/);
  assert.ok(shellRun.endsWith('shell> '), 'shell run leaves the prompt');
});
