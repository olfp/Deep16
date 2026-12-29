// Phase 1 native storage checks: IF/SD FAT and BF slice services called
// directly through the resident BDOS chapter, without Forth words in between.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, bdosBlockImage, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';
import { buildVolume, DATA } from './fat-fixture.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { buildSlices, SCREEN_BASE } from '../scripts/make_slices.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');
const Deep16Simulator = globalThis.Deep16Simulator;

const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm/forth_nano.asm'), 'utf8'),
  { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 } });
assert.equal(kernel.success, true, kernel.errors?.join('; '));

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
      assert.equal(sim.running, false, 'the BDOS call returned to the halt');
      return { r0: sim.registers[0] & 0xffff, r1: sim.registers[1] & 0xffff, steps };
    },
  };
}

function writeName(m, addr, name) {
  for (let i = 0; i < name.length; i++) m.sim.memory[addr + i] = name.charCodeAt(i);
  m.sim.memory[addr + name.length] = 0;
}
function find(m, name, out = 0x6000) {
  writeName(m, 0x320, name);
  m.sim.memory[0x330] = 0x320;
  m.sim.memory[0x331] = out;
  const r = m.call(39, 0x330);
  if (r.r0 !== 0) return null;
  let label = '';
  for (let i = 0; i < 11; i++) label += String.fromCharCode(m.sim.memory[out + i] & 0xff);
  const size = ((m.sim.memory[out + 14] & 0xffff) |
                ((m.sim.memory[out + 15] & 0xffff) << 16)) >>> 0;
  return { name: label, size };
}
function readFile(m, name, max = 4096) {
  writeName(m, 0x320, name);
  const open = m.call(34, 0x320, 0);
  assert.ok(open.r0 >= 0 && open.r0 < 2, `open ${name}`);
  const out = [];
  let total = 0;
  for (;;) {
    m.sim.memory[0x340] = open.r0;
    m.sim.memory[0x341] = 0x5000;
    m.sim.memory[0x342] = Math.max(1, max - total);
    const r = m.call(35, 0x340);
    if (r.r0 <= 0) break;
    for (let i = 0; i < r.r0; i++) out.push(m.sim.memory[0x5000 + i] & 0xff);
    total += r.r0;
  }
  assert.equal(m.call(37, open.r0).r0, 0, 'close');
  return Buffer.from(out);
}

test('IF native mount, find, create/write, rename, delete and two-handle copy', () => {
  const { image } = buildIfImage({
    files: [
      { name: 'HELLO.TXT', data: 'hello if\n' },
      { name: 'BIG.BIN', data: Buffer.from(Array.from({ length: 1500 }, (_, i) => (i * 7) & 0xff)) },
    ],
  });
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(image, 0x0E0000);

  assert.equal(m.call(33, 1).r0, 0, 'mount IF');
  assert.equal(find(m, 'HELLO.TXT').size, 9, '3-character extension lookup');
  assert.equal(find(m, 'BIG.BIN').size, 1500, 'second file found');
  assert.equal(find(m, 'MISS.TXT'), null, 'find reports end of directory');

  // Create, write 700 bytes across the 1 KiB cluster boundary, flush/remount,
  // then read the chain back byte for byte.
  const body = Buffer.from(Array.from({ length: 700 }, (_, i) => 0x30 + (i % 10)));
  writeName(m, 0x320, 'NEW.TXT');
  const created = m.call(34, 0x320, 1);
  assert.ok(created.r0 >= 0 && created.r0 < 2, 'create handle');
  for (let i = 0; i < body.length; i++) m.sim.memory[0x500 + i] = body[i];
  m.sim.memory[0x340] = created.r0;
  m.sim.memory[0x341] = 0x500;
  m.sim.memory[0x342] = body.length;
  assert.equal(m.call(36, 0x340).r0, body.length, 'write 700 bytes');
  assert.equal(m.call(37, created.r0).r0, 0, 'close create');
  assert.equal(m.call(33, 1).r0, 0, 'remount IF after write');
  assert.equal(find(m, 'NEW.TXT').size, 700, 'directory size after remount');
  assert.deepEqual(readFile(m, 'NEW.TXT'), body, 'read back across clusters');

  // Rename in place keeps the body, then delete removes the entry.
  writeName(m, 0x320, 'NEW.TXT');
  writeName(m, 0x360, 'REN.TXT');
  m.sim.memory[0x340] = 0x320;
  m.sim.memory[0x341] = 0x360;
  assert.equal(m.call(9, 0x340).r0, 0, 'rename IF');
  assert.equal(find(m, 'NEW.TXT'), null, 'old name gone');
  assert.equal(find(m, 'REN.TXT').size, 700, 'new name keeps the body');
  writeName(m, 0x320, 'REN.TXT');
  assert.equal(m.call(38, 0x320).r0, 0, 'delete IF');
  assert.equal(find(m, 'REN.TXT'), null, 'deleted file gone');

  // Two open handles: copy HELLO.TXT to HELLO2.TXT.
  writeName(m, 0x320, 'HELLO.TXT');
  const src = m.call(34, 0x320, 0);
  assert.ok(src.r0 >= 0 && src.r0 < 2, 'source open');
  writeName(m, 0x320, 'HELLO2.TXT');
  const dst = m.call(34, 0x320, 1);
  assert.ok(dst.r0 >= 0 && dst.r0 < 2, 'destination create');
  assert.notEqual(src.r0, dst.r0, 'two independent handles');
  for (;;) {
    m.sim.memory[0x340] = src.r0;
    m.sim.memory[0x341] = 0x6000;
    m.sim.memory[0x342] = 512;
    const r = m.call(35, 0x340);
    if (r.r0 === 0) break;
    assert.ok(r.r0 > 0, 'copy read');
    m.sim.memory[0x340] = dst.r0;
    m.sim.memory[0x341] = 0x6000;
    m.sim.memory[0x342] = r.r0;
    assert.equal(m.call(36, 0x340).r0, r.r0, 'copy write');
  }
  assert.equal(m.call(37, src.r0).r0, 0, 'close source');
  assert.equal(m.call(37, dst.r0).r0, 0, 'close destination');
  assert.equal(readFile(m, 'HELLO2.TXT').toString('latin1'), 'hello if\n');
});

test('SD native select, init, mount and media-check remount sequence', () => {
  const m = machine(buildVolume());
  assert.equal(m.call(41, 0).r0, 0, 'select SD device');
  assert.equal(m.call(30).r0, 0, 'SD init');
  assert.equal(m.call(33, 0xffff).r0, 0, 'mount current SD device');
  assert.equal(find(m, 'HELLO.TXT').size, 5);
  assert.deepEqual(readFile(m, 'BIG.BIN'), Buffer.from(Array.from({ length: 1500 }, (_, i) =>
    0x41 + (i % 26))));

  // A swapped card: the native media check reports the change and the mount
  // sequence brings the new volume up.
  const next = buildVolume();
  const boot = next.get(0);
  boot[67] = 0x21; boot[68] = 0x43; boot[69] = 0x65; boot[70] = 0x87;
  const root = next.get(DATA);
  for (let i = 0; i < 11; i++) root[0 + i] = 'SECOND  TXT'[i].charCodeAt(0);
  const b = bdosBlockImage().symbols;
  // Move the quiet-period watermark safely into the past. (The media check
  // itself takes a couple of milliseconds while it reads the boot sector.)
  m.sim.memory[0x40000 + b.f_last_check] = (m.sim.msTimer() - 5000) & 0xffff;
  m.sim.sdCard.sectors = next;
  assert.equal(m.call(40, 0).r0, 1, 'media check reports the new card');
  assert.equal(m.call(33, 0xffff).r0, 0, 'remount after swap');
  assert.equal(find(m, 'SECOND.TXT').size, 5);
  assert.equal(find(m, 'HELLO.TXT'), null, 'old card entries are gone');
});

test('BF native catalog: directory, lookup, create, allocate/free chain, delete', () => {
  const slices = buildSlices();
  const m = machine(buildVolume());
  m.sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
  // The content-build fixture fills all 64 BF slots; leave two free for the
  // fcreate + falloc calls below.
  for (const slice of [63, 62]) {
    const off = SCREEN_BASE + slice * 4096;
    m.sim.spiFlash.mem[off] = 0xFF;
    m.sim.spiFlash.mem[off + 1] = 0xFF;
  }

  const firstHello = slices.manifest.objects.hello.first;
  function bfDir() {
    const out = [];
    for (let i = 0; i < 255; i++) {
      const at = (0x8000 << 4) + 8 + i * 8;
      const first = m.sim.memory[at + 1] & 0xffff;
      if (first === 0xffff) continue;
      let name = '';
      for (let k = 0; k < 6; k++) {
        const w = m.sim.memory[at + 2 + k] & 0xffff;
        for (const c of [w & 0xff, w >>> 8]) if (c) name += String.fromCharCode(c);
      }
      out.push({ name, first, type: m.sim.memory[at] & 0xff });
    }
    return out;
  }
  // fn 1 reads the master directory into segment 0x8000.
  assert.equal(m.call(1).r0, 0);
  const found = bfDir().find((e) => e.name === 'hello');
  assert.equal(found?.first, firstHello, 'dir entry first slice');

  // fn 2 lookup a NUL-terminated name in caller DS.
  writeName(m, 0x320, 'hello');
  const look = m.call(2, 0x320);
  assert.equal(look.r0, firstHello);
  assert.equal(look.r1, 0);

  // fn 27 fcreate a TEXT object, fn 8 append a continuation, free it, then
  // delete the directory entry with fn 28.
  writeName(m, 0x320, 'NEWBF.TXT');
  const made = m.call(27, 0x320, 3);
  assert.ok(made.r0 < 0xffff && made.r1 === 0, 'fcreate slice');
  const first = made.r0;
  m.sim.memory[0x340] = 0;
  m.sim.memory[0x341] = 0x320;
  m.sim.memory[0x342] = first;
  m.sim.memory[0x343] = 0;
  const cont = m.call(8, 0x340);
  assert.ok(cont.r0 < 0xffff && cont.r0 !== first, 'falloc continuation');
  const newSlice = cont.r0;

  m.sim.memory[0x340] = 1;
  m.sim.memory[0x341] = 0;
  m.sim.memory[0x342] = newSlice;
  m.sim.memory[0x343] = 0;
  assert.equal(m.call(8, 0x340).r0, 0, 'ffree continuation');
  m.sim.memory[0x340] = 2;
  m.sim.memory[0x342] = first;
  assert.equal(m.call(8, 0x340).r0, 0, 'ffree first slice');
  writeName(m, 0x320, 'NEWBF.TXT');
  assert.equal(m.call(28, 0x320).r0, 0, 'fdelete directory entry');
  assert.equal(m.call(1).r0, 0);
  assert.equal(bfDir().some((e) => e.first === first), false,
               'deleted entry cleared from the directory');
});
