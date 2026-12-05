// BIOS I2S/SIC calls (functions 14, 15 and the deprecated 23 alias).
//
// These run the real BIOS entry in the CS=0x3000 copy, the same way a game or
// a driver reaches it. The stub installs the SWI vector, calls the function
// with its arguments, and stores the handler's R0/R1 so the test can inspect
// both the I2S/SIC model and the returned pair.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, buildMemory, loadBrowserScripts, ROOT } from './helpers.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
                        { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 } });
assert.equal(kernel.success, true, kernel.errors?.join('; '));
const sym = kernel.symbols;

function run(fn, r1 = 0, r2 = 0, pre = null) {
  const stub = assemble(`
        .org 0x0100
        LDI ${sym.swi_to_bios}
        MOV R1, R0
        LSI R2, 2
        STS R1, CS, R2
        LDI ${r2 & 0xFFFF}
        MOV R2, R0
        LDI ${r1 & 0xFFFF}
        MOV R1, R0
        LDI ${fn}
        SWI
        SMV R4, AR0
        SMV R5, AR1
        LDI 0x0300
        MOV R2, R0
        ST R4, R2, 0
        ST R5, R2, 1
        HALT
`);
  assert.equal(stub.success, true, stub.errors?.join('; '));
  const mem = buildMemory(kernel);
  // The board loader copies the flat BIOS block to CS=0x3000. The test does
  // the same; the ILL/softfloat chapter is not needed here.
  for (let w = 0x4a00; w <= 0x6fff; w++) mem[0x30000 + (w - 0x4a00)] = mem[w];
  for (const c of stub.memoryChanges) mem[c.address] = c.value & 0xFFFF;
  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(mem);
  Object.assign(sim.segmentRegisters, { CS: 0, DS: 0, SS: 0, ES: 0 });
  sim.registers[15] = 0x0100;
  sim.running = true;
  if (pre) pre(sim);
  for (let i = 0; i < 2_000_000 && sim.running; i++) sim.step();
  assert.equal(sim.running, false, 'the stub reached its halt');
  return {
    sim,
    r0: sim.memory[0x0300] & 0xFFFF,
    r1: sim.memory[0x0301] & 0xFFFF,
  };
}

test('f14 writes the I2S sample and control registers', () => {
  const sample = run(14, 0, 0x1357);
  assert.equal(sample.sim.i2s.count, 1, 'sample queued');
  assert.equal(sample.sim.i2s.fifo[0], 0x1357, 'sample word');
  assert.equal(sample.r0, 0, 'write returns 0');

  const ctrl = run(14, 1, 0x0009);
  assert.equal(ctrl.sim.i2s.enable, true, 'enable');
  assert.equal(ctrl.sim.i2s.irqEnable, true, 'irq enable');
  assert.equal(ctrl.sim.i2s.loop, false, 'loop off');
});

test('f14 reads the I2S status and level', () => {
  const status = run(14, 2);
  assert.equal(status.r0 & 1, 1, 'empty bit');
  assert.equal(status.r0 & 4, 4, 'low bit');

  const level = run(14, 3);
  assert.equal(level.r0, 0, 'empty level');

  // One sample, then read both: status in R0, level in R1.
  const both = run(14, 4, 0, (sim) => sim.i2s.write(0, 0x1234));
  assert.equal(both.r0 & 1, 0, 'not empty');
  assert.equal(both.r1, 1, 'one sample queued');
});

test('f15 writes and reads the SIC registers', () => {
  const enable = run(15, 1, 0x000A);
  assert.equal(enable.sim.sicEnable & 0xF, 0x0A, 'enable mask');
  assert.equal(enable.r0, 0, 'write returns 0');

  const read = run(15, 2, 0, (sim) => { sim.sicEnable = 0x0A; });
  assert.equal(read.r0 & 0xF, 0x0A, 'enable read-back');

  const pending = run(15, 0, 0x0004, (sim) => { sim.sicPending = 0x0004; });
  assert.equal(pending.sim.sicPending & 4, 0, 'pending W1C');
});

test('f23 keeps the old SIC write ABI', () => {
  const pending = run(23, 0x0004, 0x00B0, (sim) => { sim.sicPending = 0x0004; });
  assert.equal(pending.sim.sicPending & 4, 0, 'pending W1C through the alias');

  const enable = run(23, 0x0002, 0x00B2);
  assert.equal(enable.sim.sicEnable & 0xF, 0x02, 'enable through the alias');

  const unknown = run(23, 0x0004, 0x00B4);
  assert.equal(unknown.r0, 0, 'unknown offset is ignored');
  assert.equal(unknown.sim.sicEnable & 0xF, 0, 'no register written');
});
