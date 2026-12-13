// ood16 M0: the emitter's three ISA contracts, proven in the simulator.
//
// These are not assembler tests - js/deep16_assembler.js has those. Each test
// here asks whether the *emitter* can be trusted to produce code that behaves,
// which is the M0 exit criterion in OOD16PLAN.md §4: emitted assembly
// round-trips through the assembler and disassembler, runs in the JS core, and
// includes a delay-slot case and a constant in 0x4000-0xBFFF.
import test from 'node:test';
import assert from 'node:assert/strict';
import { assemble, buildMemory, loadBrowserScripts } from './helpers.js';

loadBrowserScripts(
  'js/deep16_assembler.js',
  'js/deep16_simulator.js',
  'js/deep16_disassembler.js',
  'js/ood16_emitter.js',
);

const Ood16Emitter = globalThis.Ood16Emitter;
const Ood16Codegen = globalThis.Ood16Codegen;
const Deep16Disassembler = globalThis.Deep16Disassembler;

const SP_TOP = 0x0400;

function emitter(build) {
  const e = new Ood16Emitter({ org: 0x0000 });
  build(e);
  return e;
}

// Assemble, load, run to HLT, return the finished simulator.
function runAsm(asm, setup = () => {}) {
  const res = assemble(asm);
  assert.equal(res.success, true, `assembler refused the emitted code: ${res.errors.join('; ')}`);

  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(buildMemory(res));
  Object.assign(sim.segmentRegisters, { CS: 0, DS: 0, SS: 0, ES: 0 });
  sim.registers.fill(0);
  sim.registers[13] = SP_TOP;
  sim.psw = 0;
  setup(sim, res);

  sim.running = true;
  let steps = 0;
  while (sim.running && steps < 100_000) {
    sim.step();
    steps++;
  }
  assert.ok(steps < 100_000, 'program never halted - a delayed jump probably went to the wrong place');
  return { sim, res };
}

function reg(sim, n) {
  return sim.registers[n] & 0xFFFF;
}

// ---------------------------------------------------------------- constants

test('lwi loads every reachable value in one instruction', () => {
  for (const v of [0x0000, 0x0001, 0x1234, 0x3FFF, 0xC000, 0xFFF0, 0xFFFF]) {
    const asm = emitter((e) => {
      e.lwi(1, v);
      e.ins('HLT');
    }).toAsm();
    const { sim } = runAsm(asm);
    assert.equal(reg(sim, 1), v, `lwi 0x${v.toString(16)}`);
  }
});

// The point of the next two: 0x4000-0xBFFF cannot come out of one LDI, and the
// failure mode of ignoring that is a *wrong value*, not an assembler error.
test('lwi composes the constants a single LDI cannot reach', () => {
  for (const v of [0x4000, 0x7000, 0x8000, 0x8001, 0xBEEF, 0xA5A5]) {
    const asm = emitter((e) => {
      e.lwi(1, v);
      e.ins('HLT');
    }).toAsm();
    const { sim } = runAsm(asm);
    assert.equal(reg(sim, 1), v, `lwi 0x${v.toString(16)} lost through the LDI hole`);
  }
});

test('lwi into R0 needs no MOV and leaves R0 equal to the constant', () => {
  const asm = emitter((e) => {
    e.lwi(0, 0x7000);
    e.ins('HLT');
  }).toAsm();
  assert.equal(asm.match(/MOV R0, R0/), null, 'a pointless self-move was emitted');
  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 0), 0x7000);
});

test('emitting the same program twice is byte-identical', () => {
  const make = () => emitter((e) => {
    e.lwi(3, 0xBEEF);
    e.branch('JZ', 'done');
    e.lwi(3, 0);
    e.label('done');
    e.ins('HLT');
  }).toAsm();
  assert.equal(make(), make());
});

// -------------------------------------------------------------- delay slots

test('a not-taken branch still executes its delay slot', () => {
  const asm = emitter((e) => {
    e.lwi(1, 5);
    e.lwi(2, 9);
    e.ins('CMP R1, R2');            // not equal -> Z=0
    e.branch('JZ', 'far', 'ADD R1, 1'); // slot runs: R1 = 6
    e.ins('HLT');
    e.label('far');
    e.lwi(1, 0);
    e.ins('HLT');
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 1), 6,
    'the slot did not run, or the branch was taken: R1 must be 6 either way');
});

test('a taken branch still executes its delay slot', () => {
  const asm = emitter((e) => {
    e.lwi(1, 5);
    e.ins('CMP R1, R1');                // equal -> Z=1
    e.branch('JZ', 'far', 'ADD R1, 1'); // slot runs: R1 = 6
    e.lwi(1, 0);                        // must be skipped
    e.ins('HLT');
    e.label('far');
    e.ins('HLT');
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 1), 6, 'the branch was not taken, or the delay slot was dropped');
});

test('an ALU write to R15 is refused, because it is not a jump on the board', () => {
  // rtl/deep16_core.sv:1201-1203 patches the PC only for a load into R15 and
  // the SWI vector; the register file's index 15 is unused. The JS core's
  // executeALUOp writes R15 through writeGPR, so `ADD R15, R4` looks like an
  // unconditional jump there and does nothing in hardware.
  //
  // PENDING: an RTL fix for ADD R15 is expected (announced 2026-12-13). If it
  // makes ALU writes to R15 a real jump, this test must be replaced by one
  // that pins down the new form (delayed or not) - see OOD16PLAN.md 2.8.1.
  const e = new Ood16Emitter({ org: 0x0000 });
  const cg = new Ood16Codegen(e);
  assert.throws(() => e.lwi(15, 0x1234), /cannot write R15/);
  assert.throws(() => e.loadAddress(15, 'x'), /cannot write R15/);
  assert.throws(() => cg.emit({ op: 'copy', d: 15, a: 1 }), /cannot write R15/);
  assert.throws(() => cg.emit({ op: 'add', d: 15, a: 1, b: 2 }), /cannot write R15/);
  assert.throws(() => cg.emit({ op: 'neg', d: 15, a: 1 }), /cannot write R15/);
  assert.throws(() => cg.emit({ op: 'load', d: 15, a: 1, off: 0 }), /cannot write R15/);
});

test('a delayed transfer in a delay slot is refused at emit time', () => {
  const e = new Ood16Emitter({ org: 0x0000 });
  assert.throws(() => e.branch('JZ', 'somewhere', 'JMP R4'), /delay slot/);
  assert.throws(() => e.callReg(4, 'JNZ somewhere'), /delay slot/);
  assert.throws(() => e.jmpReg(4, 'ADD R1, 1\nNOP'), /one instruction/);
});

// ------------------------------------------------------------------- calls

test('callLabel returns past the delay slot', () => {
  const asm = emitter((e) => {
    e.lwi(2, 21);              // argument in R2: callLabel clobbers R0 loading the target
    e.callLabel('double');
    e.ins('HLT');              // the return must land here
    e.label('double');
    e.ins('ADD R2, R2');
    e.ret();
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 2), 42, 'return address was not the instruction after the slot');
});

test('a scheduled call slot runs before the callee', () => {
  const asm = emitter((e) => {
    e.lwi(2, 21);
    e.lwi(3, 0);
    e.loadAddress(4, 'double');
    e.callReg(4, 'ADD R3, 1'); // useful work in the slot
    e.ins('HLT');
    e.label('double');
    e.ins('ADD R2, R2');
    e.ret();
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 2), 42);
  assert.equal(reg(sim, 3), 1, 'the slot instruction did not run');
});

// ------------------------------------------------------------------ frames

test('prologue and epilogue leave SP and the frame exactly as they found them', () => {
  const asm = emitter((e) => {
    e.loadAddress(14, 'exit');     // stand-in caller return address
    e.prologue({ locals: 2 });
    e.lwi(1, 0x1234);
    e.ins('ST R1, R12, -1');       // local at FP-1
    e.ins('LD R2, R12, -1');
    e.epilogue();                  // returns through LR to exit
    e.label('exit');
    e.ins('HLT');
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 2), 0x1234, 'the local did not survive the round trip');
  assert.equal(reg(sim, 13), SP_TOP, 'SP was not restored');
  assert.equal(sim.memory[SP_TOP - 2], 0x1234, 'the local is not where FP-1 says');
  assert.equal(sim.memory[SP_TOP - 1], 0, 'the saved FP slot was not the caller frame pointer');
});

// ------------------------------------------------------- flags across loads

test('a load between CMP and the branch leaves the flags alone', () => {
  // This is the contract the emitter relies on to compare and then walk a
  // pointer: LD/ST must not touch ZNCV (doc/Deep16-Arch.md §3.4). Note the
  // hazard on the other side - LWI and MOV *do* set flags, so a constant load
  // placed here would break the branch.
  const asm = emitter((e) => {
    e.lwi(1, 7);
    e.lwi(2, 7);
    e.ins('CMP R1, R2');        // Z=1
    e.ins('LD R3, R4, 0');      // R4=0: reads word 0, leaves flags
    e.branch('JNZ', 'bad');     // must not be taken
    e.lwi(5, 1);
    e.ins('HLT');
    e.label('bad');
    e.lwi(5, 2);
    e.ins('HLT');
  }).toAsm();

  const { sim } = runAsm(asm);
  assert.equal(reg(sim, 5), 1, 'the load clobbered Z, or the branch was taken');
});

// ---------------------------------------------------------- disassembler

test('every emitted word decodes', () => {
  const asm = emitter((e) => {
    e.lwi(1, 0xBEEF);
    e.prologue({ locals: 1 });
    e.ins('ST R1, R12, -1');
    e.branch('JZ', 'done', 'ADD R1, 1');
    e.label('done');
    e.callLabel('leaf');
    e.epilogue();
    e.label('leaf');
    e.ret();
    e.ins('HLT');
  }).toAsm();

  const res = assemble(asm);
  assert.equal(res.success, true, res.errors.join('; '));

  const dis = new Deep16Disassembler();
  for (const change of res.memoryChanges) {
    const text = dis.disassemble(change.value & 0xFFFF);
    assert.ok(!String(text).startsWith('???'),
      `word 0x${change.value.toString(16)} at 0x${change.address.toString(16)} did not decode`);
  }
});

// ------------------------------------------------------- three-address code

test('TAC compiles a counted loop through the emitter', () => {
  // while R1 != R2 do R1 := R1 + R4;  with R1=0, R2=5, R4=1
  const e = new Ood16Emitter({ org: 0x0000 });
  new Ood16Codegen(e).program([
    { op: 'const', d: 1, v: 0 },
    { op: 'const', d: 2, v: 5 },
    { op: 'const', d: 4, v: 1 },
    { op: 'label', l: 'loop' },
    { op: 'cmp', a: 1, b: 2 },
    { op: 'branch', cond: 'JZ', l: 'done' },
    { op: 'add', d: 1, a: 1, b: 4 },
    { op: 'jmp', l: 'loop' },
    { op: 'label', l: 'done' },
    { op: 'halt' },
  ]);

  const { sim } = runAsm(e.toAsm());
  assert.equal(reg(sim, 1), 5, 'the loop did not run to the bound');
});

test('TAC compiles arithmetic with three distinct registers', () => {
  const e = new Ood16Emitter({ org: 0x0000 });
  new Ood16Codegen(e).program([
    { op: 'const', d: 1, v: 0x0123 },
    { op: 'const', d: 2, v: 0x0010 },
    { op: 'add', d: 3, a: 1, b: 2 },   // 0x0133
    { op: 'xor', d: 4, a: 3, b: 2 },   // 0x0123
    { op: 'neg', d: 5, a: 2 },         // -0x0010
    { op: 'halt' },
  ]);

  const { sim } = runAsm(e.toAsm());
  assert.equal(reg(sim, 3), 0x0133);
  assert.equal(reg(sim, 4), 0x0123);
  assert.equal(reg(sim, 5), 0xFFF0);
});
