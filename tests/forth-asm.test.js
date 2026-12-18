// The loadable asm slice: s" asm" need brings in CODE ... END-CODE and
// assembles a code word into the FORTH.EXE CS window (CS=0x5000). This boots
// the shipped image through the shell into FORTH.EXE, loads the source by
// name, defines two code words and runs them.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, FORTH_CS_SEG } from './dict-harness.js';

const h = bootConsole(shipped);
const sim = h.sim;
const type = (text, cap = 120_000_000) => h.type(text, cap);

test('the source image reaches the prompt', () => {
  assert.match(h.out(), /Hello DeepForth!/);
  assert.ok(h.out().endsWith('\n> '), 'the Forth prompt is up');
});

test('the asm slice is found by name and defines CODE', () => {
  const body = type('s" asm" need');
  assert.match(body, /Loading asm/);
  assert.doesNotMatch(body, /Err/);
});

test('CODE assembles a code word that runs and decompiles as code', () => {
  let body = type('CODE SEVEN 7 LDI, SP 1 SUBI, R0 SP 0 ST, END-CODE');
  assert.doesNotMatch(body, /Err/, body);
  body = type('SEVEN .');
  assert.match(body, /7\s+ok/, body);
  body = type('see SEVEN');
  assert.match(body, /code SEVEN/, body);
});

test('CODE assembles register and memory instructions', () => {
  const body = type('CODE TWICE R0 SP 0 LD, R1 R0 MOV, R1 R0 ADD, R1 SP 0 ST, END-CODE');
  assert.doesNotMatch(body, /Err/, body);
  assert.match(type('5 TWICE .'), /10\s+ok/);
});

test('the emitted words match the host assembler', () => {
  // SEVEN starts at CS offset 0x8000 and occupies six cells; TWICE follows it.
  const at = FORTH_CS_SEG * 16 + 0x8000;
  const cs = Array.from(sim.memory.slice(at, at + 13));
  assert.deepEqual(cs, [
    0x0007, 0xC3D1, 0xA1A0, 0x2000, 0xFBC0, 0xFFF0, // SEVEN
    0x81A0, 0xF840, 0xC010, 0xA3A0, 0x2000, 0xFBC0, 0xFFF0, // TWICE
  ]);
});

test('END-CODE outside CODE is reported and the prompt survives', () => {
  const body = type('END-CODE');
  assert.match(body, /asm: END-CODE without CODE/);
  assert.match(type('1 2 + .'), /3\s+ok/);
});
