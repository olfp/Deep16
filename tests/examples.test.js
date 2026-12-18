// The shipped example programs must keep assembling and running.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, loadBrowserScripts, runJs, readScreen, readTileText, ROOT } from './helpers.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const ASM_DIR = path.join(ROOT, 'asm');

// Not every asm/*.asm is a shipped example. These are legacy or build-support
// sources: bios_test loops on the BIOS by design, deep16_rom needs .binary /
// .include, deep16bios is the BIOS implementation that file pulls in, and
// test_suite is generated with syntax from an older assembler.
// tests/generate_test_suite.js and the root build_rom.js/test_bios.js scripts
// still own them.
const LEGACY = new Set([
  'bios_test.asm',
  'deep16_rom.asm',
  'deep16bios.asm',
  'test_suite.asm',
  // Slice programs: they expect their own CS/DS segments and poll the
  // keyboard, so tests/editor.test.js and tests/ted.test.js boot them with
  // their own segments instead.
  'editor.asm',
  'ted.asm',
  // Libraries included by the FPU kernel, not standalone examples. They have
  // no entry point or HALT; tests/softfloat.test.js and tests/forth-float.test.js
  // exercise every routine and word.
  'softfloat.asm',
  'forth_float.asm',
  // The CS=0x4000 BDOS chapter: build-support source, not a standalone
  // example. tests/bdos.test.js and tests/editor.test.js place it at 0x40000.
  'bdos_block.asm',
  // The CS=0x3000 system chapter: build-support source, not a standalone
  // example. tests/segmented.test.js and tests/d16d-fpu.test.js place it.
  'ill_block.asm',
  // The BIOS implementation, pulled in by forth_nano.asm with `.include`.
  'bios.asm',
  // Flat compatibility copy for non-D16D profiles.
  'bios_compat.asm',
  // The resident native shell binary: it loops reading the keyboard and is
  // built into the shbin BF slices by scripts/make_slices.mjs.
  'shell.asm',
]);

const EXAMPLES = fs.readdirSync(ASM_DIR)
  .filter(f => f.endsWith('.asm') && !LEGACY.has(f))
  .sort();

test('the expected examples are present', () => {
  assert.deepEqual(EXAMPLES, [
    'boot.asm',
    'far_call.asm',
    'fibonacci.asm',
    'forth.asm',
    'forth_nano.asm',
    'link_delay_slot.asm',
    'screen_demo.asm',
    'string_demo.asm',
    'swi-test.asm',
  ]);
});

test('asm/forth.asm links to the canonical Forth kernel', () => {
  const link = path.join(ASM_DIR, 'forth.asm');
  const canonical = path.join(ASM_DIR, 'forth_nano.asm');
  assert.ok(fs.lstatSync(link).isSymbolicLink(), 'asm/forth.asm must be a symlink');
  assert.equal(fs.readlinkSync(link), 'forth_nano.asm');
  assert.equal(fs.realpathSync(link), fs.realpathSync(canonical));
  assert.equal(fs.readFileSync(link, 'utf8'), fs.readFileSync(canonical, 'utf8'));
});

for (const file of EXAMPLES) {
  test(`${file} assembles`, () => {
    const src = fs.readFileSync(path.join(ASM_DIR, file), 'utf8');
    const res = assemble(src);
    assert.equal(res.success, true, res.errors.join('; '));
    assert.ok(res.memoryChanges.length > 0, 'no words were emitted');
  });

  // forth.asm and its D16nano variant are REPLs: they print a banner and
  // wait for input, so they never reach HALT. They only have to keep running.
  const mustHalt = file !== 'forth.asm' && file !== 'forth_nano.asm';

  test(`${file} runs`, () => {
    const src = fs.readFileSync(path.join(ASM_DIR, file), 'utf8');
    const res = assemble(src);
    assert.equal(res.success, true, res.errors.join('; '));
    const { sim, steps } = runJs(res, { maxSteps: 200000 });
    if (mustHalt) {
      assert.equal(sim.running, false, `${file} did not halt within the step limit`);
    }
    assert.ok(steps > 0);
  });
}

test('fibonacci writes F(0)..F(10) to memory', () => {
  const src = fs.readFileSync(path.join(ASM_DIR, 'fibonacci.asm'), 'utf8');
  const { memory } = runJs(assemble(src));
  const out = [];
  for (let i = 0; i < 11; i++) out.push(memory[0x0200 + i] & 0xFFFF);
  assert.deepEqual(out, [0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55]);
});

test('screen_demo writes HELLO DEEP16! as FiT text cells', () => {
  const src = fs.readFileSync(path.join(ASM_DIR, 'screen_demo.asm'), 'utf8');
  const { memory } = runJs(assemble(src));
  assert.equal(readTileText(memory, 12, 34, 13), 'HELLO DEEP16!');
});

test('string_demo prints its greeting as FiT text cells', () => {
  const src = fs.readFileSync(path.join(ASM_DIR, 'string_demo.asm'), 'utf8');
  const { memory } = runJs(assemble(src));
  assert.equal(readTileText(memory, 12, 34, 14), 'Hello, Deep16!');
});

test('swi-test prints the OS version banner', () => {
  const src = fs.readFileSync(path.join(ASM_DIR, 'swi-test.asm'), 'utf8');
  const { memory } = runJs(assemble(src));
  assert.match(readScreen(memory), /SWI Version Demo/);
});

test('the Forth kernel greets and stays in its REPL loop', () => {
  const src = fs.readFileSync(path.join(ASM_DIR, 'forth.asm'), 'utf8');
  const { memory, sim, steps } = runJs(assemble(src), { maxSteps: 200000 });
  assert.match(readScreen(memory), /Hello DeepForth!/);
  // It is waiting for keyboard input, so it is still running and burning steps.
  assert.equal(sim.running, true);
  assert.ok(steps > 1000, `expected the REPL to keep executing, stopped after ${steps} steps`);
});