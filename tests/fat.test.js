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
