// The M2 ood16 binaries ship as resident-shell .EXEs in the IF volume, like
// FLAPPY.EXE: chunks load at CS=0xC000 and DS=0xD000, the entry shim sets the
// ood16 segments/stack and restores the shell far-return pair on exit.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { ROOT } from './helpers.js';
import { bootConsole, shipped } from './dict-harness.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { buildVolume } from './fat-fixture.js';
import { buildExeFromLinkedAsm } from '../ood16/make-exe.mjs';

const EXE_DIR = path.join(ROOT, 'ood16', 'exe');

function tilemapText(sim) {
  const rows = [];
  for (let r = 0; r < 26; r++) {
    let line = '';
    for (let c = 0; c < 80; c++) {
      const w = sim.memory[0xF1000 + r * 82 + c] & 0xffff;
      const glyph = w & 0x1ff;
      line += (w & 0x8000) && glyph < 128 ? String.fromCharCode(32 + glyph) : ' ';
    }
    rows.push(line);
  }
  return rows.join('\n');
}

function customIf(exes) {
  const files = exes.map((name) => ({
    name,
    data: fs.readFileSync(path.join(EXE_DIR, name)),
    attr: 0x20,
  }));
  return buildIfImage({ files }).image;
}

test('M2TEST.EXE is a valid active-slot .EXE and runs under the resident shell', () => {
  const exe = fs.readFileSync(path.join(EXE_DIR, 'M2TEST.EXE'));
  assert.equal(exe.readUInt16LE(0), 0xd16e, 'EXE magic');
  assert.equal(exe.readUInt16LE(2), 1, 'EXE version');
  assert.equal(exe.readUInt16LE(8), 0xc000, 'entry segment');
  assert.equal(exe.readUInt16LE(10), 0, 'entry offset');
  const image = customIf(['M2TEST.EXE']);
  const h = bootConsole(shipped, { stayShell: true });
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  const out = h.send('M2TEST', 40_000_000, (s) => s.endsWith('shell> '));
  assert.match(out, /M2TEST str=1 files=1 size=5 gone=-1 ok=1/);
  assert.ok(out.endsWith('shell> '), 'returns to the shell prompt');
});

test('the M2 .EXE set runs from the shell and returns to the prompt', () => {
  const names = ['HELLO.EXE', 'CONTROL.EXE', 'OUTTEST.EXE', 'IMPOUT.EXE',
                 'STRINGS.EXE', 'FILESWRT.EXE', 'FILERR.EXE', 'M2TEST.EXE',
                 'SDWORK.EXE', 'SDCOPY.EXE'];
  const h = bootConsole(shipped, { stayShell: true });
  h.sim.spiFlash.mem.set(customIf(names), 0x0E0000);
  h.sim.sdCard.sectors = buildVolume();
  const run = (cmd) => h.send(cmd, 60_000_000, (s) => s.endsWith('shell> '));
  const helloOut = run('HELLO');
  assert.match(helloOut, /hello from ood16\n/);
  const screenAfterHello = tilemapText(h.sim);
  assert.match(screenAfterHello, /hello from ood16/,
               '.EXE output stays on the console tilemap after reset-gfx');
  assert.match(screenAfterHello, /shell> /,
               'the shell prompt follows the preserved output');
  assert.match(run('CONTROL'), /CONTROL\r\nshell> $/);
  assert.match(run('OUTTEST'), /hi 0    42   -7  -32768\nliteral/);
  assert.match(run('IMPOUT'), /Hi\n/);
  assert.match(run('STRINGS'), /strings len=5 pos=3 extract=3 append=5 insert=7 delete=5 miss=-1 cap=1 ok=1/);
  assert.match(run('FILESWRT'), /files create=223 wrote=2048 size=5 bad=0 found=1 deleted=0 gone=-1 goneErr=2 ok=1/);
  assert.match(run('FILERR'), /filerr del=-1 delErr=8 size=-1 sizeErr=6 find=-1 findErr=2 write=-1 writeErr=6 ok=1/);
  assert.match(run('M2TEST'), /M2TEST str=1 files=1 size=5 gone=-1 ok=1/);
  assert.match(run('SDWORK'), /m2 init=0 mount=0 wrote=700 close=0 rename=0 old=-1 oldErr=5 new=0 newSize=700 exists=-1 existsErr=10 read=700 bad=0 deleted=0 gone=-1 goneErr=5 ok=1/);
  assert.match(run('SDCOPY'), /sdcopy mount=0 hello=5 helloSize=5 helloRead=5 big=1500 bigSize=1500 bigRead=1500 bad=0 miss=-1 missErr=5 deleted=0 gone=-1 goneErr=5/);
});

test('compiled NIL/bounds/guard/assert traps report and return to the shell', () => {
  const names = ['TRAPNIL.EXE', 'TRAPBND.EXE', 'TRAPGRD.EXE', 'TRAPAST.EXE'];
  const h = bootConsole(shipped, { stayShell: true });
  h.sim.spiFlash.mem.set(customIf(names), 0x0E0000);
  const run = (cmd) => h.send(cmd, 40_000_000, (s) => s.endsWith('shell> '));
  assert.match(run('TRAPNIL'), /NIL!\nshell> $/);
  assert.match(run('TRAPBND'), /BOUND!\nshell> $/);
  assert.match(run('TRAPGRD'), /GUARD!\nshell> $/);
  assert.match(run('TRAPAST'), /ASSERT!\nshell> $/);
});

test('a trap in a shell .EXE reports and returns to the shell prompt', () => {
  const trapStub = fs.readFileSync(path.join(ROOT, 'ood16', 'stubs', 'TrapStub.asm'), 'utf8');
  const prog = `
.equ ood16_entry, 0x10
.equ ood16_HEAP, 0x2010
.org 0x10
        LWI ood16_HEAP
        MOV R11, R0
        LDI 0
        MOV R6, R0
        LDI 1
        SUB R13, 1
        ST R0, R13, 0
        LDI Ood16_Trap
        MOV R4, R0
        LINK
        JMP R4
        NOP
        HLT
` + '\n' + trapStub;
  const built = buildExeFromLinkedAsm(prog, { name: 'TRAP.EXE' });
  const { image } = buildIfImage({
    files: [{ name: 'TRAP.EXE', data: built.bytes, attr: 0x20 }],
  });
  const h = bootConsole(shipped, { stayShell: true });
  h.sim.spiFlash.mem.set(image, 0x0E0000);
  const out = h.send('TRAP', 40_000_000, (s) => s.endsWith('shell> '));
  assert.match(out, /NIL!\n/);
  assert.ok(out.endsWith('shell> '), 'a trap returns to the shell prompt');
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
  const built = buildExeFromLinkedAsm(linked, { name: 'T.EXE' });
  assert.equal(built.entrySeg, 0xc000);
  assert.equal(built.entryOff, 0);
  assert.deepEqual(built.bytes.subarray(0, 2).toString('hex'), '6ed1', 'magic little-endian');
  assert.ok(built.codeWords >= 16);
  assert.equal(built.dataBase, 0x2000);
  assert.equal(built.dataWords, 1);
});
