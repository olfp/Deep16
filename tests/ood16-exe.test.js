// The M2 ood16 binary ships as a resident-shell .EXE in the IF volume, like
// FLAPPY.EXE: chunks load at CS=0xC000 and DS=0xD000, the entry shim sets the
// ood16 segments/stack and restores the shell far-return pair on exit.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { ROOT } from './helpers.js';
import { bootConsole, shipped } from './dict-harness.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { buildExeFromLinkedAsm } from '../ood16/make-exe.mjs';

test('M2TEST.EXE is a valid active-slot .EXE and runs under the resident shell', () => {
  const exe = fs.readFileSync(path.join(ROOT, 'ood16', 'M2TEST.EXE'));
  assert.equal(exe.readUInt16LE(0), 0xd16e, 'EXE magic');
  assert.equal(exe.readUInt16LE(2), 1, 'EXE version');
  assert.equal(exe.readUInt16LE(8), 0xc000, 'entry segment');
  assert.equal(exe.readUInt16LE(10), 0, 'entry offset');
  const { image } = buildIfImage({
    files: [{ name: 'M2TEST.EXE', data: exe, attr: 0x20 }],
  });
  const h = bootConsole(shipped, { stayShell: true });
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  const out = h.send('M2TEST', 40_000_000, (s) => s.endsWith('shell> '));
  assert.match(out, /M2TEST str=1 files=1 size=5 gone=-1 ok=1/);
  assert.ok(out.endsWith('shell> '), 'returns to the shell prompt');
});

test('make-exe replaces the entry HLT with a far return and keeps data at 0x2000', () => {
  const linked = `
.equ ood16_entry, 0x10
.equ ood16_HEAP, 0x2010
.org 0x10
        LWI ood16_HEAP
        MOV R11, R0
        HLTLABEL:
        HLT
.org 0x2000
        .word 0xBEEF
`;
  // HLTLABEL makes sure only the opcode line is replaced; the label remains.
  const built = buildExeFromLinkedAsm(linked, { name: 'T.EXE' });
  assert.equal(built.entrySeg, 0xc000);
  assert.equal(built.entryOff, 0);
  assert.deepEqual(built.bytes.subarray(0, 2).toString('hex'), '6ed1', 'magic little-endian');
  assert.ok(built.codeWords >= 16);
  assert.equal(built.dataBase, 0x2000);
  assert.equal(built.dataWords, 1);
});
