// FAT32 on the simulated SD card, through BDOS functions 30..39.
//
// The fixture is a sparse 16 MB FAT32 volume built in JavaScript: only the
// boot sector, FSInfo, the used FAT sectors, the root directory and the file
// clusters are populated. It is deliberately small so the tests stay fast, but
// the geometry is a real FAT32 layout (reserved sectors, two FATs, a data
// region). `HELLO.TXT` is one cluster, `BIG.BIN` spans three.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');
const Deep16Simulator = globalThis.Deep16Simulator;

const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm/forth_nano.asm'), 'utf8'),
  { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 } });
assert.equal(kernel.success, true, kernel.errors?.join('; '));

// ---- sparse FAT32 fixture -------------------------------------------------
const RESERVED = 32, NUMFATS = 2, FATSZ = 520, TOTSEC = 70000;
const FAT1 = RESERVED, FAT2 = RESERVED + FATSZ, DATA = RESERVED + NUMFATS * FATSZ;

const blank = () => new Uint8Array(512);
const put16 = (b, o, v) => { b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff; };
const put32 = (b, o, v) => {
  b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff;
  b[o + 2] = (v >>> 16) & 0xff; b[o + 3] = (v >>> 24) & 0xff;
};
const putName = (b, o, s) => { for (let i = 0; i < s.length; i++) b[o + i] = s.charCodeAt(i); };
const fat = new Uint8Array(512);
const setFat = (c, v) => put32(fat, c * 4, v);
setFat(0, 0x0ffffff8); setFat(1, 0x0fffffff); setFat(2, 0x0fffffff); setFat(3, 0x0fffffff);
setFat(4, 5); setFat(5, 6); setFat(6, 0x0fffffff);

const BIG = new Uint8Array(1500);
for (let i = 0; i < BIG.length; i++) BIG[i] = 0x41 + (i % 26);

function bootSector() {
  const b = blank();
  b[0] = 0xeb; b[1] = 0x58; b[2] = 0x90;
  putName(b, 3, 'MSWIN4.1');
  put16(b, 11, 512);            // bytes per sector
  b[13] = 1;                    // sectors per cluster
  put16(b, 14, RESERVED);
  b[16] = NUMFATS;
  put16(b, 17, 0); put16(b, 19, 0);
  b[21] = 0xf8;
  put16(b, 22, 0); put16(b, 24, 63); put16(b, 26, 255);
  put32(b, 28, 0);
  put32(b, 32, TOTSEC);
  put32(b, 36, FATSZ);
  put16(b, 40, 0); put16(b, 42, 0);
  put32(b, 44, 2);              // root cluster
  put16(b, 48, 1);              // FSInfo sector
  put16(b, 50, 6);              // backup boot sector
  b[64] = 0x80; b[66] = 0x29;
  put32(b, 67, 0x12345678);
  putName(b, 71, 'NO NAME    ');
  putName(b, 82, 'FAT32   ');
  b[510] = 0x55; b[511] = 0xaa;
  return b;
}

function fsInfo() {
  const b = blank();
  put32(b, 0, 0x41615252);
  put32(b, 0x1e4, 0x61417272);
  put32(b, 0x1e8, 68000);
  put32(b, 0x1ec, 7);
  put16(b, 0x1fe, 0xaa55);
  return b;
}

function dirEntry(b, off, name, clus, size) {
  putName(b, off, name);
  b[off + 11] = 0x20;
  put16(b, off + 20, (clus >>> 16) & 0xffff);
  put16(b, off + 26, clus & 0xffff);
  put32(b, off + 28, size);
}

// partStart shifts the whole volume, and an MBR at LBA 0 points at it.
function buildVolume({ partStart = 0, extraRoot = 0 } = {}) {
  const sectors = new Map();
  const at = (lba) => partStart + lba;
  if (partStart) {
    const mbr = blank();
    mbr[446 + 4] = 0x0c;                    // type: FAT32 LBA
    put32(mbr, 446 + 8, partStart);
    put32(mbr, 446 + 12, TOTSEC);
    mbr[510] = 0x55; mbr[511] = 0xaa;
    sectors.set(0, mbr);
  }
  sectors.set(at(0), bootSector());
  sectors.set(at(1), fsInfo());
  sectors.set(at(FAT1), fat);
  sectors.set(at(FAT2), fat);
  const root = blank();
  let slot = 0;
  dirEntry(root, slot * 32, 'HELLO   TXT', 3, 5); slot++;
  dirEntry(root, slot * 32, 'BIG     BIN', 4, 1500); slot++;
  for (let i = 0; i < extraRoot; i++, slot++) {
    const name = `F${String(i).padStart(2, '0')}     DAT`;
    dirEntry(root, slot * 32, name, 0, 0);
  }
  if (slot < 16) root[slot * 32] = 0;
  sectors.set(at(DATA), root);
  const hello = blank(); putName(hello, 0, 'HELLO');
  sectors.set(at(DATA + 1), hello);
  for (let s = 0; s < 3; s++) {
    const b = blank();
    b.set(BIG.subarray(s * 512, Math.min(BIG.length, (s + 1) * 512)));
    sectors.set(at(DATA + 2 + s), b);
  }
  return sectors;
}

// ---- BDOS harness ---------------------------------------------------------
function loadImm(value) {
  const pattern = value & 0xffff;
  const lines = [`LDI 0x${(pattern & 0x3fff).toString(16)}`];
  if (pattern & 0x4000) lines.push('OR R0, 14');
  if (pattern & 0x8000) lines.push('OR R0, 15');
  return lines.map((l) => `        ${l}`).join('\n');
}

function machine(sectors) {
  const sim = new Deep16Simulator();
  sim.loadProgram(buildMemory(kernel));
  sim.sdCard.sectors = sectors;
  return {
    sim,
    call(fn, arg = 0, arg4 = 0) {
      const stub = assemble(`
        .org 0x0100
${loadImm(arg4)}
        MOV R4, R0
        LDI ${fn}
        MOV R8, R0
${loadImm(arg)}
        MOV R9, R0
        LSI R2, 0
        MOV R10, R2
        LDI 0x0200
        MOV R11, R0
        LSI R0, 0
        MOV R3, R0
        LDI 0x2000
        SL R0, 1
        MOV R2, R0
        MOV R1, R9
        MOV R0, R8
        JML R2
        NOP
        .org 0x0200
        HALT
      `);
      assert.equal(stub.success, true, stub.errors?.join('; '));
      for (const c of stub.memoryChanges) sim.memory[c.address] = c.value & 0xffff;
      sim.segmentRegisters = { CS: 0, DS: 0, SS: 0, ES: 0 };
      sim.registers.fill(0);
      sim.registers[13] = 0x7fff;
      sim.registers[15] = 0x0100;
      sim.running = true;
      sim.delaySlotActive = false;
      let steps = 0;
      for (; steps < 8_000_000 && sim.running; steps++) sim.step();
      assert.equal(sim.running, false, 'the BDOS call returned to the halt');
      return { r0: sim.registers[0] & 0xffff, r1: sim.registers[1] & 0xffff, steps };
    },
  };
}

function writeName(m, addr, name) {
  for (let i = 0; i < name.length; i++) m.sim.memory[addr + i] = name.charCodeAt(i);
  m.sim.memory[addr + name.length] = 0;
}
function readBytes(m, addr, n) {
  const out = [];
  for (let i = 0; i < n; i++) out.push(m.sim.memory[addr + i] & 0xff);
  return out;
}
function listRoot(m, out = 0x340, max = 64) {
  m.sim.memory[0x300] = 0;
  m.sim.memory[0x301] = out;
  const rows = [];
  for (let i = 0; i < max; i++) {
    const r = m.call(39, 0x300);
    assert.equal(r.r0 === 0 || r.r0 === 1, true, `find returned ${r.r0}`);
    let name = '';
    for (let j = 0; j < 11; j++) name += String.fromCharCode(m.sim.memory[out + j] & 0xff);
    if (r.r0 !== 0) break;
    rows.push({
      name,
      clus: m.sim.memory[out + 12] & 0xffff,
      size: ((m.sim.memory[out + 14] & 0xffff) | ((m.sim.memory[out + 15] & 0xffff) << 16)) >>> 0,
    });
  }
  return rows;
}

function boot(m) {
  const init = m.call(30);
  assert.equal(init.r0, 0, 'sd-init');
  const mount = m.call(33);
  assert.equal(mount.r0, 0, 'mount');
}

test('sd-init and mount read the FAT32 BPB and FSInfo', () => {
  const m = machine(buildVolume());
  const init = m.call(30);
  assert.equal(init.r0, 0, 'sd-init');
  const mount = m.call(33);
  assert.equal(mount.r0, 0, 'mount');
  // maxclus = (70000 - 1072) + 1, and the FSInfo hint is 7.
  const C = 0x40000;
  assert.equal(m.sim.memory[C + 0x746], 0x0d41, 'max cluster low');
  assert.equal(m.sim.memory[C + 0x747], 1, 'max cluster high');
  assert.equal(m.sim.memory[C + 0x748], 7, 'alloc hint from FSInfo');
  assert.equal(m.sim.memory[C + 0x749], 0, 'alloc hint high');
});

test('the root directory lists short names with their size', () => {
  const m = machine(buildVolume());
  boot(m);
  assert.deepEqual(listRoot(m), [
    { name: 'HELLO   TXT', clus: 3, size: 5 },
    { name: 'BIG     BIN', clus: 4, size: 1500 },
  ]);
});

test('a one-cluster file reads exactly its size', () => {
  const m = machine(buildVolume());
  boot(m);
  writeName(m, 0x320, 'HELLO.TXT');
  assert.equal(m.call(34, 0x320, 0).r0, 0, 'open');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x400; m.sim.memory[0x332] = 64;
  const r = m.call(35, 0x330);
  assert.equal(r.r0, 5, 'read stops at EOF');
  assert.deepEqual(readBytes(m, 0x400, 5), [72, 69, 76, 76, 79], '"HELLO"');
  assert.equal(m.call(37, 0).r0, 0, 'close');
});

test('a multi-cluster file reads across the chain, in several calls', () => {
  const m = machine(buildVolume());
  boot(m);
  writeName(m, 0x320, 'BIG.BIN');
  assert.equal(m.call(34, 0x320, 0).r0, 0, 'open');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x6000; m.sim.memory[0x332] = 1000;
  assert.equal(m.call(35, 0x330).r0, 1000, 'first read');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x63e8; m.sim.memory[0x332] = 1000;
  assert.equal(m.call(35, 0x330).r0, 500, 'second read stops at EOF');
  const got = readBytes(m, 0x6000, 1500);
  assert.deepEqual(got, Array.from(BIG));
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x6000; m.sim.memory[0x332] = 1;
  assert.equal(m.call(35, 0x330).r0, 0, 'a read at EOF returns 0');
  assert.equal(m.call(37, 0).r0, 0, 'close');
});

test('a missing name is not found, not an I/O error', () => {
  const m = machine(buildVolume());
  boot(m);
  writeName(m, 0x320, 'NOPE.TXT');
  const r = m.call(34, 0x320, 0);
  assert.equal(r.r0, 0xffff, 'open fails');
  assert.equal(r.r1, 5, 'FAT_ENOTFOUND');
});

test('create, extend across a new cluster, read back and delete', () => {
  const sectors = buildVolume();
  const m = machine(sectors);
  boot(m);
  writeName(m, 0x320, 'NEW.TXT');
  assert.equal(m.call(34, 0x320, 1).r0, 0, 'create');
  for (let i = 0; i < 700; i++) m.sim.memory[0x500 + i] = 0x30 + (i % 10);
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x500; m.sim.memory[0x332] = 700;
  assert.equal(m.call(36, 0x330).r0, 700, 'write 700 bytes');
  assert.equal(m.call(37, 0).r0, 0, 'close');

  // Two clusters were allocated and linked; both FAT copies agree.
  const f = sectors.get(FAT1);
  const entry = (c) => ((f[c * 4] | (f[c * 4 + 1] << 8) | (f[c * 4 + 2] << 16) | (f[c * 4 + 3] << 24)) >>> 0);
  assert.equal(entry(7), 8, 'cluster 7 links to 8');
  assert.equal(entry(8), 0x0fffffff, 'cluster 8 ends the chain');
  assert.deepEqual(Array.from(sectors.get(FAT2)), Array.from(f), 'second FAT is kept in step');

    const rows = listRoot(m);
  assert.deepEqual(rows, [
    { name: 'HELLO   TXT', clus: 3, size: 5 },
    { name: 'BIG     BIN', clus: 4, size: 1500 },
    { name: 'NEW     TXT', clus: 7, size: 700 },
  ]);

  writeName(m, 0x320, 'NEW.TXT');
  assert.equal(m.call(34, 0x320, 0).r0, 0, 'reopen for read');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x7000; m.sim.memory[0x332] = 700;
  assert.equal(m.call(35, 0x330).r0, 700, 'read back');
  for (let i = 0; i < 700; i++) {
    assert.equal(m.sim.memory[0x7000 + i] & 0xff, 0x30 + (i % 10), `byte ${i}`);
  }
  assert.equal(m.call(37, 0).r0, 0, 'close');

  writeName(m, 0x320, 'NEW.TXT');
  assert.equal(m.call(38, 0x320).r0, 0, 'delete');
  writeName(m, 0x320, 'NEW.TXT');
  const gone = m.call(34, 0x320, 0);
  assert.equal(gone.r0, 0xffff, 'deleted file is gone');
  assert.equal(gone.r1, 5, 'FAT_ENOTFOUND');
});

test('opening for write truncates the old chain', () => {
  const m = machine(buildVolume());
  boot(m);
  writeName(m, 0x320, 'BIG.BIN');
  assert.equal(m.call(34, 0x320, 1).r0, 0, 'truncate BIG.BIN');
  for (let i = 0; i < 3; i++) m.sim.memory[0x500 + i] = 0x41 + i;
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x500; m.sim.memory[0x332] = 3;
  assert.equal(m.call(36, 0x330).r0, 3, 'write 3 bytes');
  assert.equal(m.call(37, 0).r0, 0, 'close');
  const rows = listRoot(m);
  assert.deepEqual(rows.find((r) => r.name === 'BIG     BIN'), { name: 'BIG     BIN', clus: 7, size: 3 });
});

test('the root directory grows a new cluster when it is full', () => {
  // 14 extra names fill all 16 slots (HELLO and BIG plus 14), so the scan must
  // extend the root chain before the new entry can be written.
  const m = machine(buildVolume({ extraRoot: 14 }));
  boot(m);
  writeName(m, 0x320, 'EXTRA.TXT');
  assert.equal(m.call(34, 0x320, 1).r0, 0, 'create in an extended root');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x500; m.sim.memory[0x332] = 1;
  m.sim.memory[0x500] = 0x21;
  assert.equal(m.call(36, 0x330).r0, 1, 'write');
  assert.equal(m.call(37, 0).r0, 0, 'close');
  const names = listRoot(m).map((r) => r.name);
  assert.equal(names.length, 17, 'all 17 entries are listed');
  assert.ok(names.includes('EXTRA   TXT'), 'new entry reached the root');
  // Cluster 2, the root, now links to a fresh cluster.
  const f = m.sim.sdCard.sectors.get(FAT1);
  const next = ((f[2 * 4] | (f[2 * 4 + 1] << 8) | (f[2 * 4 + 2] << 16) | (f[2 * 4 + 3] << 24)) >>> 0);
  assert.ok(next >= 2 && next <= 0x0fffffff, 'root has a successor');
});

test('mount follows an MBR FAT32 partition', () => {
  const m = machine(buildVolume({ partStart: 2048 }));
  assert.equal(m.call(30).r0, 0, 'sd-init');
  assert.equal(m.call(33).r0, 0, 'mount via MBR');
  writeName(m, 0x320, 'HELLO.TXT');
  assert.equal(m.call(34, 0x320, 0).r0, 0, 'open');
  m.sim.memory[0x330] = 0; m.sim.memory[0x331] = 0x400; m.sim.memory[0x332] = 5;
  assert.equal(m.call(35, 0x330).r0, 5, 'read');
  assert.deepEqual(readBytes(m, 0x400, 5), [72, 69, 76, 76, 79]);
});
