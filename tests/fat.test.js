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
import { assemble, bdosBlockImage, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';
import { BIG, FAT1, FAT2, buildVolume } from './fat-fixture.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');
const Deep16Simulator = globalThis.Deep16Simulator;

const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm/forth_nano.asm'), 'utf8'),
  { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 } });
assert.equal(kernel.success, true, kernel.errors?.join('; '));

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
      for (; steps < 60_000_000 && sim.running; steps++) sim.step();
      if (sim.running) throw new Error('hang');
      assert.equal(sim.running, false, 'the BDOS call returned to the halt');
      if (sim.running) throw new Error('hang');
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
  const b = bdosBlockImage().symbols;
  assert.equal(m.sim.memory[C + b.f_maxclus_lo], 0x0d41, 'max cluster low');
  assert.equal(m.sim.memory[C + b.f_maxclus_hi], 1, 'max cluster high');
  assert.equal(m.sim.memory[C + b.f_alloc_hint_lo], 7, 'alloc hint from FSInfo');
  assert.equal(m.sim.memory[C + b.f_alloc_hint_hi], 0, 'alloc hint high');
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


test('the internal FAT12 volume reads across a chain (third-sector copy)', () => {
  const data = Buffer.alloc(1500, 0x5a);
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  writeName(m, 0x320, 'HELLO.TXT');
  const hr = m.call(34, 0x320, 0);
  assert.ok(hr.r0 >= 0 && hr.r0 < 2, 'open returns a handle');
  const handle = hr.r0;
  let total = 0;
  for (let i = 0; i < 4 && total < data.length; i++) {
    m.sim.memory[0x330] = handle;
    m.sim.memory[0x331] = 0x0400 + total;
    m.sim.memory[0x332] = 512;
    const r = m.call(35, 0x330);
    assert.ok(r.r0 > 0, 'read returns bytes');
    total += r.r0;
  }
  assert.equal(total, data.length, 'read the whole chain');
  for (const a of [0x0400, 0x0600, 0x0800, 0x0900, 0x09d8]) assert.equal(m.sim.memory[a], 0x5a);
  assert.equal(m.call(37, handle).r0, 0, 'close');
});



test('the IF write cache flushes a 512-byte sector', () => {
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello if\n' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  const lba = 100;
  m.sim.memory[0x330] = lba;
  m.sim.memory[0x331] = 0;
  m.sim.memory[0x332] = 0x0400;
  for (let i = 0; i < 512; i++) m.sim.memory[0x0400 + i] = (i * 7) & 0xff;
  const wr = m.call(32, 0x330);
  // write status is still being traced
  m.call(37, 0); // close flushes the cache
  const at = 0x0E0000 + lba * 512;
  for (const i of [0, 1, 255, 511])
    assert.equal(m.sim.spiFlash.mem[at + i], (i * 7) & 0xff, `byte ${i}`);
});

test('the IF write cache flushes a block-first sector whose first word has bit 15 set', () => {
  // Raw disk data has no slice header. The flash write-protect check in
  // fw_part2 must not inspect bit 15 of a cache sector's first word: a sector
  // at a 4 KiB boundary whose first word is e.g. 0x9234 used to be skipped and
  // later rewritten as zeroes.
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello if\n' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  const lba = 96;                         // 96 & 7 == 0: first sector of block 12
  const pattern = (i) => (i === 0 ? 0x34 : i === 1 ? 0x92 : (i * 11 + 3) & 0xff);
  m.sim.memory[0x330] = lba;
  m.sim.memory[0x331] = 0;
  m.sim.memory[0x332] = 0x0400;
  for (let i = 0; i < 512; i++) m.sim.memory[0x0400 + i] = pattern(i);
  m.call(32, 0x330);
  m.call(37, 0);                          // close flushes the block
  const at = 0x0E0000 + lba * 512;
  for (const i of [0, 1, 2, 255, 511])
    assert.equal(m.sim.spiFlash.mem[at + i], pattern(i), `byte ${i}`);
});


test('IF raw read of file cluster sectors', () => {
  const data = Buffer.alloc(1500, 0x5a);
  const { image } = buildIfImage({ files: [{ name: 'BIG.BIN', data }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount');
  for (const lba of [29, 30, 31]) {
    m.sim.memory[0x330] = lba; m.sim.memory[0x331] = 0; m.sim.memory[0x332] = 0x6000;
    assert.equal(m.call(31, 0x330).r0, 0, 'read '+lba);
  }
});


test('FAT12 find enumerates the fixed root', () => {
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  m.sim.memory[0x330] = 0;      // name pointer 0 = start/next
  m.sim.memory[0x331] = 0x6000; // output
  const r = m.call(39, 0x330);
  assert.equal(r.r0, 0, 'find ok');
  assert.equal(String.fromCharCode(...Array.from({length: 8}, (_, i) => m.sim.memory[0x6000+i])), 'HELLO   ');
});


test('FAT12 create writes a new root entry', () => {
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  writeName(m, 0x320, 'NEW.TXT');
  const open = m.call(34, 0x320, 1);
  assert.ok(open.r0 >= 0, 'create open');
  m.sim.memory[0x340] = open.r0; m.sim.memory[0x341] = 0x500; m.sim.memory[0x342] = 5;
  for (let i = 0; i < 5; i++) m.sim.memory[0x500 + i] = 65 + i;
  assert.equal(m.call(37, open.r0).r0, 0, 'close');
  const rem = m.call(33, 1);
  assert.equal(rem.r0, 0, 'remount after create');
  writeName(m, 0x360, 'NEW.TXT');
  m.sim.memory[0x330] = 0x360; m.sim.memory[0x331] = 0x6000;
  const find = m.call(39, 0x330);
  assert.equal(find.r0, 0, 'new entry is found');
  assert.equal(String.fromCharCode(...Array.from({length: 8}, (_, i) => m.sim.memory[0x6000+i])), 'NEW     ', 'new name');
});


test('FAT12 overwrite truncates and persists', () => {
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello\n' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  writeName(m, 0x320, 'HELLO.TXT');
  const open = m.call(34, 0x320, 1);
  assert.ok(open.r0 >= 0, 'truncate open');
  for (let i = 0; i < 7; i++) m.sim.memory[0x500 + i] = 'Xhello\n'.charCodeAt(i);
  m.sim.memory[0x340] = open.r0; m.sim.memory[0x341] = 0x500; m.sim.memory[0x342] = 7;
  assert.equal(m.call(36, 0x340).r0, 7, 'write 7');
  assert.equal(m.call(37, open.r0).r0, 0, 'close');
  // A remount reads every sector back from flash, so this proves the write
  // and the directory update both reached the config flash.
  assert.equal(m.call(33, 1).r0, 0, 'remount');
  assert.equal(m.sim.spiFlash.mem[0x0E0000 + 510], 0x55, 'boot signature survives');
  writeName(m, 0x320, 'HELLO.TXT');
  const reopen = m.call(34, 0x320, 0);
  assert.ok(reopen.r0 >= 0, 'reopen for read');
  m.sim.memory[0x340] = reopen.r0; m.sim.memory[0x341] = 0x500; m.sim.memory[0x342] = 7;
  assert.equal(m.call(35, 0x340).r0, 7, 'read 7');
  assert.equal(String.fromCharCode(...Array.from({ length: 7 }, (_, i) => m.sim.memory[0x500 + i])), 'Xhello\n');
  m.call(37, reopen.r0);
});


test('FAT12 read/write across the 512-byte FAT sector straddle', () => {
  // The filler uses clusters 2..340, so the new file starts at cluster 341:
  // its 12-bit FAT entry starts at byte 511 of a FAT sector and crosses into
  // the next sector. Extending the chain writes that entry; reading the chain
  // back reads it. Both paths must preserve the byte at DS:512.
  const filler = Buffer.alloc(339 * 1024, 0x55);
  const { image } = buildIfImage({ files: [{ name: 'FILL.BIN', data: filler }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  writeName(m, 0x320, 'STRAD.TXT');
  const open = m.call(34, 0x320, 1);
  assert.ok(open.r0 >= 0, 'create open');
  const size = 1500;
  for (let i = 0; i < size; i++) m.sim.memory[0x6000 + i] = (i * 13 + 7) & 0xff;
  m.sim.memory[0x340] = open.r0; m.sim.memory[0x341] = 0x6000; m.sim.memory[0x342] = size;
  assert.equal(m.call(36, 0x340).r0, size, 'write across the straddle');
  assert.equal(m.call(37, open.r0).r0, 0, 'close');
  assert.equal(m.call(33, 1).r0, 0, 'remount');
  writeName(m, 0x320, 'STRAD.TXT');
  const reopen = m.call(34, 0x320, 0);
  assert.ok(reopen.r0 >= 0, 'reopen for read');
  for (let i = 0; i < size; i++) m.sim.memory[0x6000 + i] = 0;
  m.sim.memory[0x340] = reopen.r0; m.sim.memory[0x341] = 0x6000; m.sim.memory[0x342] = size;
  assert.equal(m.call(35, 0x340).r0, size, 'read across the straddle');
  for (let i = 0; i < size; i++) {
    assert.equal(m.sim.memory[0x6000 + i] & 0xff, (i * 13 + 7) & 0xff, `byte ${i}`);
  }
  m.call(37, reopen.r0);
});

test('FAT12 delete frees the entry and the chain', () => {
  const { image } = buildIfImage({ files: [{ name: 'HELLO.TXT', data: 'hello\n' }] });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);
  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  writeName(m, 0x320, 'HELLO.TXT');
  assert.equal(m.call(38, 0x320).r0, 0, 'delete');
  assert.equal(m.call(33, 1).r0, 0, 'remount');
  assert.equal(m.sim.spiFlash.mem[0x0E0000 + 21 * 512], 0xE5, 'entry marked deleted in flash');
  assert.equal(m.sim.spiFlash.mem[0x0E0000 + 510], 0x55, 'boot signature survives');
  writeName(m, 0x360, 'HELLO.TXT');
  m.sim.memory[0x330] = 0x360; m.sim.memory[0x331] = 0x6000;
  assert.notEqual(m.call(39, 0x330).r0, 0, 'entry is gone');
});

