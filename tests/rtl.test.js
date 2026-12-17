// Third core: the Deep16 RTL model (Verilator + Emscripten) next to the JS and
// the Rust/WASM behavioural cores.
//
// The RTL is a behavioural port of js/deep16_simulator.js - that core is the
// golden reference, so every test here compares three-way and fails on the
// first core that disagrees. Two known divergences of the *WASM* core are
// pinned explicitly at the bottom, so they cannot change unnoticed: the RTL
// follows the JS core (sign-extended LD/ST offset, halt only on 0xFFFF).
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  assemble, loadBrowserScripts, loadRtl, loadWasm, runJs, runRtl, runWasm,
  readScreen, enc, rawProgram, ROOT, SCREEN_ADDR, MEM_WORDS,
} from './helpers.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const hex = (v) => '0x' + (v & 0xFFFF).toString(16).padStart(4, '0');

// Decode a 25x80 screen window as text. Row-based, like forth.test.js: cells
// carry attribute bits, so stopping at the first 0xFF would cut the screen
// short. readScreen() cannot be used here because it indexes a full memory
// image and adds SCREEN_ADDR itself.
function screenRows(window, rows_ = 25, cols = 80) {
  const out = [];
  for (let r = 0; r < rows_; r++) {
    let s = '';
    for (let c = 0; c < cols; c++) s += String.fromCharCode((window[r * cols + c] || 0) & 0xFF);
    out.push(s.replace(/\s+$/, ''));
  }
  return out.join('\n');
}

// Run the same program on all three cores and compare the observable state:
// registers, PSW, segments, the screen window and (where meaningful) the step
// count. WASM is skipped where the documented divergences below apply.
async function parity(res, {
  name,
  cs = 0xFFFF, ds = 0x0000, ss = 0x0000, es = 0x0000,
  maxSteps = 200000, keys = [], wasm = true, screenAt = SCREEN_ADDR, screenCount = 25 * 80,
} = {}) {
  assert.ok(res.success, `program does not assemble: ${res.errors.join('; ')}`);

  const js = runJs(res, { cs, ds, ss, es, maxSteps });
  const rtl = await runRtl(res, { cs, ds, ss, es, maxSteps, keys });
  const wa = wasm ? await runWasm(res, { cs, ds, ss, es, maxSteps, keys }) : null;
  const screenFrom = (image) => (image.slice ? image.slice(screenAt, screenAt + screenCount)
                                            : Array.from(image).slice(screenAt, screenAt + screenCount));

  const state = (r, memory) => ({
    registers: r.registers.slice(0, 15).map(hex).join(' '),
    pc: hex(r.registers[15]),
    psw: hex(r.psw ?? js.sim.psw),
    segments: (r.segments ?? [js.sim.segmentRegisters.CS, js.sim.segmentRegisters.DS,
      js.sim.segmentRegisters.SS, js.sim.segmentRegisters.ES]).map(hex).join(' '),
    screen: screenRows(memory, 25, 80),
  });

  const jsState = state({ registers: js.sim.registers, psw: js.sim.psw }, screenFrom(js.memory));
  const rtlState = state(rtl, rtl.memoryAt(screenAt, screenCount));

  assert.deepEqual(rtlState, jsState, `${name}: RTL core diverges from the JS core`);
  if (wa) {
    const waState = state(wa, wa.memoryAt(screenAt, screenCount));
    assert.deepEqual(rtlState, waState, `${name}: RTL core diverges from the WASM core`);
  }
  return { js, rtl, wasm: wa };
}

test('fresh machine state matches on all three cores', async () => {
  await parity(rawProgram([]), { name: 'fresh state', cs: 0xFFFF });
});

test('boot ROM reaches the program entry on all three cores', async () => {
  const res = assemble(`
        .org 0x0100
        LDI 0x1234
        HALT
  `);
  const { rtl } = await parity(res, { name: 'boot ROM', cs: 0xFFFF });
  assert.equal(rtl.registers[0], 0x1234);
  // the ROM's breadcrumb: the entry point is planted at physical 0..2
  assert.deepEqual(rtl.memoryAt(0, 3), [0x0100, 0x0100, 0x0100]);
});

test('reset returns the RTL core to the same state as the other cores', async () => {
  const r = await loadRtl();
  const w = await loadWasm();
  for (const core of [r, w]) {
    core.init(MEM_WORDS);
    core.set_psw(0x1234);
    core.set_segments(0x1111, 0x2222, 0x3333, 0x4444);
    core.set_registers(Uint16Array.from({ length: 16 }, (_, i) => 0x1000 + i));
    core.reset();
  }
  const rtlRegs = Array.from(r.get_registers());
  const wasmRegs = Array.from(w.get_registers());
  assert.deepEqual(rtlRegs, wasmRegs);
  assert.equal(r.get_psw(), 0x0000);
  assert.deepEqual(Array.from(r.get_segments()), [0xFFFF, 0x0000, 0x0000, 0x0000]);
  assert.deepEqual(Array.from(r.get_shadow_state()), [0x0000, 0x0000, 0x0000]);
  assert.equal(rtlRegs[13], 0x7FFF, 'SP parks at the top of the flat segment');
  assert.equal(rtlRegs[15], 0x0000);
});

test('ALU group: logic, shifts, rotates, multiply and divide', async () => {
  const res = assemble(`
        LDI 0x1234
        MOV R1, R0, 0
        LSI R2, 7
        AND R1, R2
        OR R1, R2
        XOR R1, R2
        OR R3, 4
        CLRB R3, 1
        XOR R3, 2
        ADD R1, R2
        SUB R1, R0
        CMP R1, R2
        TBC R3, 2
        TBS R3, 1
        SL R1, 3
        SR R1, 2
        ROL R1, 5
        ROR R1, 5
        SRA R1, 1
        SLA R1, 1
        MUL R1, R2
        DIV R1, R2
        HALT
  `);
  await parity(res, { name: 'ALU group', cs: 0x0000 });
});

test('shift count 0 keeps the carry flag', async () => {
  // SLAC/SRC/RLC/RRC with count 0 must leave C untouched (spec Table 7)
  const res = assemble(`
        LDI 0x0001
        MOV R1, R0, 0
        ADD R1, R1
        ADD R1, R1
        SLAC R1, 0
        HALT
  `);
  await parity(res, { name: 'shift count 0', cs: 0x0000 });
});

test('MUL32/DIV32 pair semantics and the odd-destination refusal', async () => {
  const even = assemble(`
        LSI R2, 12
        LSI R3, 5
        MUL32 R2, R3
        DIV32 R2, R3
        HALT
  `);
  await parity(even, { name: 'MUL32/DIV32', cs: 0x0000 });

  // an odd destination writes nothing at all and reports an all-ones result
  const odd = rawProgram([
    enc.LSI(1, 12), enc.LSI(3, 5),
    enc.MUL32(1, 3), enc.DIV32(1, 3),
    enc.HLT,
  ]);
  const { rtl } = await parity(odd, { name: 'odd destination', cs: 0x0000 });
  assert.equal(rtl.registers[1], 0x000C, 'the refused MUL32 must not write Rd');
  assert.equal(rtl.registers[2], 0x0000);
});

test('back-to-back divisions each run the divider again', async () => {
  // The iterative divider holds the pipeline for ~17 clocks per division. Its
  // start pulse must re-arm once per DIV, not once per residence in EX: two
  // DIVs in a row keep div_req high the whole time, so an arming scheme keyed
  // on div_req never re-fires and the second DIV silently reuses the first
  // quotient. Nothing else in the suite issues two divisions in a row.
  const chain = assemble(`
        LDI 1000
        MOV R1, R0, 0
        LSI R2, 7
        DIV R1, R2
        DIV R1, R2
        DIV R1, R2
        DIV R1, R2
        HALT
  `);
  const { rtl } = await parity(chain, { name: 'DIV chain', cs: 0x0000 });
  // 1000 -> 142 -> 20 -> 2 -> 0
  assert.equal(rtl.registers[1], 0x0000);

  // the same for DIV32, which takes its dividend from the R[d]:R[d+1] pair
  const pair = assemble(`
        LSI R2, 12
        LSI R3, 3
        DIV32 R2, R3
        DIV32 R2, R3
        DIV32 R2, R3
        HALT
  `);
  await parity(pair, { name: 'DIV32 chain', cs: 0x0000 });
});

test('DIV is signed on all three cores', async () => {
  const res = assemble(`
        LSI R0, -7
        MOV R1, R0
        LDI 2
        MOV R2, R0
        DIV R1, R2          ; -3
        LDI 7
        MOV R3, R0
        LSI R0, -2
        MOV R4, R0
        DIV R3, R4          ; -3
        LSI R0, -8
        MOV R5, R0
        LSI R0, -3
        MOV R6, R0
        DIV R5, R6          ; 2
        HALT
  `);
  await parity(res, { name: 'signed DIV', cs: 0x0000 });
});

test('DIV32 is signed on all three cores', async () => {
  const res = assemble(`
        LSI R0, -1
        MOV R2, R0
        LSI R0, -7
        MOV R3, R0
        LDI 2
        MOV R4, R0
        DIV32 R2, R4        ; q -3, r -1
        HALT
  `);
  await parity(res, { name: 'signed DIV32', cs: 0x0000 });
});

test('a load immediately before DIV reaches the divider', async () => {
  // The RTL core armed the iterative divider while a load-use stall still held
  // the DIV with stale operands, so Forth `/` read 0 on that core. The load
  // result has to be forwarded (or the DIV held) before the divider starts.
  const res = assemble(`
        LDI 10
        SUB SP, 1
        ST R0, SP, 0
        LSI R2, 3
        LD R1, SP, 0
        DIV R1, R2
        HALT
  `);
  const { rtl } = await parity(res, { name: 'LD then DIV', cs: 0x0000 });
  assert.equal(rtl.registers[1], 3, 'the loaded dividend must reach the divider');
});

test('load/store with a negative offset', async () => {
  const res = assemble(`
        LSI SP, 15
        LDI 0x7DF7
        MOV R0, R0 << 1 + 1
        MOV R1, R0, 0
        ST R1, SP, -2
        LD R2, SP, -2
        HALT
  `);
  await parity(res, { name: 'negative offset', cs: 0x0000 });
});

test('branch, delay slot and the conditional jump table', async () => {
  const res = assemble(`
        LSI R1, 3
        CMP R1, R1
        JZ SKIP
        LDI 0xEE
        SKIP:
        LSI R2, 7
        JN TAKEN
        LSI R3, 9
        TAKEN:
        LSI R4, 11
        HALT
  `);
  await parity(res, { name: 'branches', cs: 0x0000 });
});

test('LINK/MOV imm2 table and a return through LR', async () => {
  const res = assemble(`
        MOV LR, PC, 2
        LSI R2, 11
        SKIP:
        LSI R3, 13
        MOV PC, LR
        HALT
  `);
  await parity(res, { name: 'LINK', cs: 0x0000 });
});

test('a jump inside a delay slot reproduces the cores quirk', async () => {
  // the inner branch wins and the outer transfer is dropped - both cores do
  // this, so the RTL has to reproduce it rather than "fix" it
  const res = assemble(`
        LSI R1, 3
        CMP R1, R1
        JZ OUTER
        JNZ OUTER
        LSI R2, 1
        OUTER:
        LSI R3, 2
        HALT
  `);
  await parity(res, { name: 'nested branch', cs: 0x0000 });
});

test('MVS/SMV/SOP and the segment registers', async () => {
  const res = assemble(`
        LDI 0x0100
        MOV R1, R0, 0
        MVS DS, R1
        ST R1, R1, 0
        MVS R2, DS
        SMV R3, ADS
        LPSW R4
        INV R5
        NEG R6
        HALT
  `);
  await parity(res, { name: 'segments', cs: 0x0000 });
});

test('SWI enters the handler and RETI restores the context', async () => {
  const base = assemble(`
        LSI R1, 8
        MVS DS, R1
        SWI
        LSI R5, 9
        HALT
        HANDLER:
        LSI R2, 4
        RETI
        HALT
  `);
  assert.ok(base.success, base.errors.join('; '));
  // the handler entry is the vector word at 0000:0002
  const res = {
    success: true,
    errors: [],
    memoryChanges: [...base.memoryChanges, { address: 2, value: 0x0090 }],
  };
  await parity(res, { name: 'SWI/RETI', cs: 0x0000 });
});

// The SWI vector is read through the *data port* (deep16_core.sv, the SWI
// branch): the word is issued in the SWI's MEM cycle and becomes the handler
// entry in WB, one stage later than the old combinational read of mem[2]. Two
// things go wrong if the fetch does not respect that: it takes the still-stale
// target in EX (whatever sits at physical 0), and the wrong-path words fetched
// while the read is in flight enter the pipe - a halt word directly behind the
// SWI used to stop the machine before the handler ever ran.
test('the SWI vector comes from the data port, with a halt word behind it', async () => {
  const res = assemble(`
        .org 0x0100
main:
        LSI R6, 8
        LSI R4, 2
        LDI 0x0120
        STS R0, CS, R4        ; mem[2] = handler
        LDI 0x1234
        MOV R8, R0, 0         ; R8 is not shadowed, so the handler still sees it
        SWI
        HALT                  ; a halt word directly behind the SWI
        .org 0x0120
handler:
        STS R8, DS, R6        ; DS:8 = 0x1234 - proof the handler ran
        RETI                  ; back to the normal context, so the cores end alike
        HALT
  `);
  const { rtl } = await parity(res, { name: 'SWI vector via the data port', cs: 0xFFFF });
  assert.equal(rtl.memoryAt(8, 1)[0], 0x1234, 'the handler did not run');
});

// The other redirect that takes its target from the data port: a load into R15.
// It shares the fetch handling with the SWI and had no test of its own.
test('a load into R15 redirects through the data port', async () => {
  const res = assemble(`
        .org 0x0100
main:
        LSI R6, 8
        LDI 0x0120
        MOV R3, R0, 0         ; R3 = 0x0120 (the target)
        LDI 0x0140
        MOV R4, R0, 0         ; R4 = 0x0140 (a cell holding it)
        STS R3, DS, R4        ; mem[0x140] = 0x0120
        LDI 0x1234
        MOV R8, R0, 0         ; R8 = 0x1234
        LD R15, R4, 0         ; jump through the loaded word
        HALT                  ; must not run
        .org 0x0120
target:
        STS R8, DS, R6        ; DS:8 = 0x1234
        HALT
  `);
  const { rtl } = await parity(res, { name: 'load into R15', cs: 0xFFFF });
  assert.equal(rtl.memoryAt(8, 1)[0], 0x1234, 'the loaded target did not run');
});

test('R15 as an ALU operand: jump, source read, handler read', async () => {
  // Three R15 contracts pinned across JS, WASM and the five-stage RTL:
  //   ADD R15, R4  jumps to PC + 1 + R4 and flushes the next word (no slot)
  //   ADD R3, R15  reads PC + 1 in normal context
  //   ADD R5, R15  reads the normal-bank PC inside an SWI handler
  // The word after the ADD stores R4 to 0x0306 if it ever runs as a delay
  // slot; the cell must stay 0xFFFF. The SWI vector at address 2 is written
  // at run time because the boot ROM stores its entry breadcrumb there.
  const res = assemble(`
        .org 0x0100
        LDI 0x0306
        MOV R7, R0
        LDI 0x000D
        MOV R4, R0
        ADD R15, R4
        ST R4, R7, 0
        HLT
        .org 0x0112
        LDI 0x1111
        MOV R1, R0
        LDI 0x0300
        MOV R2, R0
        ST R1, R2, 0
        LDI 0x0302
        MOV R2, R0
        ADD R3, R15
        ST R3, R2, 0
        LDI 0x0200
        MOV R3, R0
        LDI 0x0002
        MOV R1, R0
        ST R3, R1, 0
        SWI
        HLT
        .org 0x0200
        LDI 0x0304
        MOV R2, R0
        ADD R5, R15
        ST R5, R2, 0
        RETI
        NOP
  `);
  const { rtl } = await parity(res, { name: 'R15 ALU operand' });
  assert.equal(rtl.memoryAt(0x300, 1)[0], 0x1111, 'ADD R15, R4 jumped');
  assert.equal(rtl.memoryAt(0x302, 1)[0], 0x011A, 'ADD R3, R15 read PC + 1');
  assert.equal(rtl.memoryAt(0x304, 1)[0], 0x0121,
    'handler ADD R5, R15 read the normal-bank PC');
  assert.equal(rtl.memoryAt(0x306, 1)[0], 0xFFFF,
    'the word after ADD R15, R4 was flushed, not executed as a slot');
});

// A store commits in WB and the array write lands a cycle after a load's read,
// so a load *straight behind* a store to the same address used to read the old
// word. Stepped runs never see it - the store has retired by the time the load
// executes - so it survived the whole suite and only free-run (the board's mode)
// shows it. The read result is now bypassed from the store.
test('a load behind a store sees the stored word in free-run', async () => {
  const res = assemble(`
        .org 0x0100
        LDI 0x0140
        MOV R4, R0            ; R4 = 0x140
        LDI 0x1234
        MOV R8, R0            ; R8 = 0x1234
        STS R8, DS, R4        ; mem[0x140] = 0x1234
        LDS R9, DS, R4        ; straight back, one instruction behind the store
        LDI 0x0142
        MOV R5, R0            ; R5 = 0x142
        STS R9, DS, R5        ; mem[0x142] = what the load saw
        HALT
  `);
  const js = runJs(res, { cs: 0xFFFF });
  assert.equal(js.memory[0x142], 0x1234, 'the JS core sees the stored word');
  const r = await loadRtl();
  r.init(MEM_WORDS);
  for (const c of res.memoryChanges) {
    r.load_program(c.address, new Uint16Array([c.value & 0xFFFF]));
  }
  r.set_segments(0xFFFF, 0x0000, 0x0000, 0x0000);
  for (let i = 0; i < 40; i++) r.run_cycles(20);   // free-run, not step()
  assert.equal(r.get_memory_word(0x142), 0x1234, 'the free-run load read the stale word');
});

test('shadow banking: SPSW enters the shadow set, SMV reads across', async () => {
  const res = assemble(`
        LDI 0x1111
        LSI R1, 0
        SPSW R1
        LSI R2, 3
        SMV R3, AR0
        RETI
        HALT
  `);
  await parity(res, { name: 'shadow', cs: 0x0000 });
});

test('the polled keyboard port behaves like the other cores', async () => {
  // LDS R1, [KBD_STATUS] / LDS R2, [KBD_DATA] through CS=0x000F (0xF0060/2)
  const res = assemble(`
        LDI 0x0060
        MOV R1, R0, 0
        MVS CS, R1
        LDS R5, CS, R1
        LDS R6, CS, R1
        HALT
  `);
  await parity(res, { name: 'keyboard', cs: 0x0000, keys: [0x0041, 0x000A] });
});

test('decode sweep: every instruction word matches the JS core', async () => {
  // 65536 words, one normal fetch and one delay-slot execution each. This is
  // what pins down the reserved words and the SYS defaults - no program ever
  // executes those, but a behavioural port can still get them wrong.
  // scripts/rtl_sweep.mjs runs the same sweep with four register/PSW seeds.
  const { Deep16Simulator } = globalThis;
  const sim = new Deep16Simulator();
  const r = await loadRtl();
  r.init(MEM_WORDS);

  const jsWrites = new Set();
  sim.memory = new Proxy(sim.memory, {
    set(target, key, value) { jsWrites.add(key); target[key] = value; return true; },
  });

  const SEED_REGS = [0x0000, 0x0001, 0x0002, 0x0003, 0x0004, 0x0005, 0x0006, 0x0007,
                     0x0010, 0x0020, 0x0040, 0x0080, 0x0100, 0x7FFF, 0xBEEF, 0x0100];
  const CODE = 0x0100;

  const jsSeed = (delaySlot) => {
    sim.registers.fill(0);
    for (let i = 0; i < 16; i++) sim.registers[i] = SEED_REGS[i];
    sim.psw = 0x0000;
    sim.segmentRegisters = { CS: 0x0000, DS: 0x0000, SS: 0x0000, ES: 0x0000 };
    for (const k of Object.keys(sim.shadowRegisters)) sim.shadowRegisters[k] = 0;
    sim.delaySlotActive = delaySlot;
    sim.branchTaken = delaySlot;
    sim.delayedPC = delaySlot ? CODE : 0;
    sim.delayedCS = 0x0000;
    sim.delayedToShadow = false;
    sim.lastOperationWasALU = false;
    sim.lastALUResult = 0;
    sim.lastALUOverflow = false;
    sim.shiftCarryOut = null;
    sim.recentMemoryAccess = null;
    sim.running = true;
    sim.memory[CODE] = 0xFFFF;
    sim.memory[2] = CODE;
  };

  const rtlSeed = (delaySlot) => {
    r.set_psw(0x0000);
    r.set_segments(0x0000, 0x0000, 0x0000, 0x0000);
    r.set_registers(Uint16Array.from(SEED_REGS));
    for (let i = 0; i < 12; i++) r.set_debug_state(0x15 + i, 0);
    for (let i = 0; i < 6; i++) r.set_debug_state(0x1B + i, 0);
    r.set_debug_state(0x21, delaySlot ? 0x03 : 0x00);
    r.set_debug_state(0x22, delaySlot ? CODE : 0);
    r.set_debug_state(0x23, 0x0000);
    // sentinel address, so "no memory access" is distinguishable
    r.set_debug_state(0x27, 0xFFFF);
    r.set_debug_state(0x28, 0x000F);
    r.set_debug_state(0x29, 0);
    r.set_debug_state(0x2A, 0);
    r.set_debug_state(0x2B, 0);
    r.set_debug_state(0x2C, 0x0001);
    r.poke(CODE, 0xFFFF);
    r.poke(2, CODE);
  };

  const snapshotJs = () => {
    const acc = sim.recentMemoryAccess;
    // get_registers() (and therefore the RTL core) reports the shadow PC in
    // element 15 while PSW.S=1; the JS core keeps it in the shadow record.
    const regs = Array.from(sim.registers);
    if ((sim.psw & 0x20) !== 0) regs[15] = sim.shadowRegisters.PC;
    return {
      ret: sim.running ? 1 : 0,
      regs: regs.join(','),
      psw: sim.psw,
      segs: [sim.segmentRegisters.CS, sim.segmentRegisters.DS,
             sim.segmentRegisters.SS, sim.segmentRegisters.ES].join(','),
      shadow: [sim.shadowRegisters.PC, sim.shadowRegisters.CS, sim.shadowRegisters.PSW].join(','),
      shadowRegs: [sim.shadowRegisters.R0, sim.shadowRegisters.R1, sim.shadowRegisters.R2,
                    sim.shadowRegisters.R3, sim.shadowRegisters.R13, sim.shadowRegisters.R14].join(','),
      delay: [sim.delaySlotActive ? 1 : 0, sim.delayedPC, sim.delayedCS,
              sim.branchTaken ? 1 : 0, sim.delayedToShadow ? 1 : 0].join(','),
      recent: acc ? `${acc.address}:${acc.type}` : 'none',
    };
  };

  const RECENT_SENTINEL = 0xFFFFF;   // "no memory access" (written by rtlSeed)

  const snapshotRtl = (ret) => {
    const recent = Array.from(r.get_recent_access());
    return {
      ret: ret ? 1 : 0,
      regs: Array.from(r.get_registers()).join(','),
      psw: r.get_psw(),
      segs: Array.from(r.get_segments()).join(','),
      shadow: Array.from(r.get_shadow_state()).join(','),
      shadowRegs: [0x1B, 0x1C, 0x1D, 0x1E, 0x1F, 0x20].map((i) => r.get_debug_state(i)).join(','),
      delay: Array.from(r.get_delay_state()).join(','),
      recent: recent[0] === RECENT_SENTINEL ? 'none' : `${recent[0]}:${recent[5] ? 'ST' : 'LD'}`,
    };
  };

  let mismatches = 0;
  const report = [];
  for (const delaySlot of [false, true]) {
    for (let word = 0; word <= 0xFFFF; word++) {
      jsSeed(delaySlot);
      sim.memory[CODE] = word;
      const jsRet = sim.step();
      const js = snapshotJs();

      rtlSeed(delaySlot);
      r.poke(CODE, word);
      const rtlRet = r.step();
      const hw = snapshotRtl(rtlRet);

      if (JSON.stringify(js) !== JSON.stringify(hw)) {
        mismatches++;
        if (report.length < 8) {
          report.push(`word ${hex(word)}${delaySlot ? ' (delay slot)' : ''}: ` +
            Object.keys(js).filter((k) => String(js[k]) !== String(hw[k]))
              .map((k) => `${k} js=${js[k]} rtl=${hw[k]}`).join('; '));
        }
      }

      // clean up: undo every store this word performed on either core
      for (const addr of jsWrites) {
        if (addr !== CODE && addr !== 2) sim.memory[addr] = 0xFFFF;
      }
      jsWrites.clear();
      sim.memory[CODE] = word;
      const recent = Array.from(r.get_recent_access());
      if (recent[5] && recent[0] < MEM_WORDS && recent[0] !== CODE && recent[0] !== 2) {
        r.poke(recent[0], 0xFFFF);
      }
      r.poke(CODE, word);
      void jsRet;
    }
  }
  assert.equal(mismatches, 0, `decode sweep diverged:\n${report.join('\n')}`);
});

test('the example programs produce the same screen output on all cores', async () => {
  const asmDir = path.join(ROOT, 'asm');
  for (const file of ['far_call.asm', 'fibonacci.asm', 'link_delay_slot.asm',
                      'string_demo.asm', 'swi-test.asm']) {
    const res = assemble(fs.readFileSync(path.join(asmDir, file), 'utf8'));
    await parity(res, { name: file, cs: 0xFFFF, maxSteps: 400000 });
  }
});

test('the archived Forth REPL boots and answers on the RTL core', async () => {
  const res = assemble(fs.readFileSync(path.join(ROOT, 'archive', 'forth.asm'), 'utf8'));
  assert.ok(res.success, res.errors.join('; '));
  const keys = [...'1 2 + .\n'].map((c) => (c === '\n' ? 10 : c.charCodeAt(0)));
  const rtl = await runRtl(res, { cs: 0xFFFF, maxSteps: 600000, keys });
  const wa = await runWasm(res, { cs: 0xFFFF, maxSteps: 600000, keys });
  const screen = screenRows(rtl.memoryAt(SCREEN_ADDR, 25 * 80));
  assert.match(screen, /DeepForth/, 'the banner is missing');
  assert.match(screen, /\b3\b/, '1 2 + did not print');
  const waScreen = screenRows(wa.memoryAt(SCREEN_ADDR, 25 * 80));
  assert.equal(screen, waScreen, 'the RTL screen differs from the WASM core');
});

test('the RTL core runs a do/loop the same way the WASM core does', async () => {
  // The loop frame lives on the return stack, four cells below the call frames,
  // and `loop` drops it with one add. An off-by-a-cell pop does not fail here:
  // `exit` takes the loop's limit for a return address and the core walks into
  // unwritten memory, which is a halt, not a wrong number - so both cores have
  // to come back with a prompt.
  const res = assemble(fs.readFileSync(path.join(ROOT, 'archive', 'forth.asm'), 'utf8'));
  assert.ok(res.success, res.errors.join('; '));
  const keys = [...': sum 0 swap 0 do i + loop ;\n10 sum .\n: e 10 0 do i 3 = if leave then i . loop ;\ne\n']
    .map((c) => (c === '\n' ? 10 : c.charCodeAt(0)));
  const rtl = await runRtl(res, { cs: 0xFFFF, maxSteps: 8000000, keys });
  const wa = await runWasm(res, { cs: 0xFFFF, maxSteps: 8000000, keys });
  const screen = screenRows(rtl.memoryAt(SCREEN_ADDR, 25 * 80));
  const waScreen = screenRows(wa.memoryAt(SCREEN_ADDR, 25 * 80));
  assert.match(screen, /45/, 'the loop did not sum 0..9');
  assert.match(screen, /0 {2}1 {2}2/, 'leave did not stop the loop at three');
  assert.equal(screen, waScreen, 'the RTL screen differs from the WASM core');
});

test('the RTL core counts cycles per retired instruction', async () => {
  const res = assemble(`
        LDI 0x0001
        LSI R1, 2
        ADD R1, R1
        HALT
  `);
  const rtl = await runRtl(res, { cs: 0x0000 });
  assert.equal(rtl.steps, 4);
  const cycles = rtl.cycleCount();
  // One clock per pipeline stage is filled once, then the five stages retire
  // one instruction per cycle. Every step costs at least one cycle, and the
  // straight-line program here must stay well below the four cycles per
  // instruction the multi-cycle core of phase 1 needed.
  assert.ok(cycles >= rtl.steps, `cycle counter looks wrong: ${cycles} for ${rtl.steps} steps`);
  assert.ok(cycles < 4 * rtl.steps, `the pipeline lost its advantage: ${cycles} cycles for ${rtl.steps} steps`);
  assert.equal(rtl.stepCount(), rtl.steps);
});

test('free-run retires exactly like n steps, and reports a usable CPI', async () => {
  // The contract of run_cycles(): same observable state as n calls of step(),
  // but the pipeline keeps running across retirements so the cycle counter
  // measures the core instead of the per-step refill.
  //
  // 16-bit down counter in R4:R5, so the loop is long enough to be worth
  // measuring and deterministic in length.
  const program = `
        LSI R1, 5
        LSI R2, 7
        LDI 255
        MOV R4, R0
        MOV R5, R0
outer:
        ADD R1, R2
        SUB R5, 1
        JNZ outer
        NOP
        SUB R4, 1
        JNZ outer
        NOP
  `;
  const N = 100000;

  const stepped = await runRtl(assemble(program), { cs: 0x0000, maxSteps: N });
  assert.ok(stepped.steps === N,
    `the reference run stopped early (${stepped.steps} of ${N}); the test program is wrong`);

  // Same work through the free-run entry point, on a fresh machine.
  const res = assemble(program);
  const r = await loadRtl();
  r.init(MEM_WORDS);
  for (const ch of res.memoryChanges) {
    r.load_program(ch.address, new Uint16Array([ch.value & 0xFFFF]));
  }
  r.set_segments(0x0000, 0, 0, 0);
  const retired = r.run_cycles(N);

  assert.equal(retired, N, 'free-run did not retire the requested number of instructions');
  assert.deepEqual(Array.from(r.get_registers()), Array.from(stepped.registers),
    'free-run left different registers than n steps');
  assert.equal(r.get_psw(), stepped.psw, 'free-run left a different PSW');
  assert.deepEqual(Array.from(r.get_segments()), Array.from(stepped.segments),
    'free-run left different segment registers');
  assert.deepEqual(Array.from(r.get_shadow_state()), Array.from(stepped.shadow),
    'free-run left different shadow state');

  // The point of the exercise: a CPI that is not pinned at 2.0 by the
  // step-at-a-time refill. One taken branch per two instructions here, so the
  // result must sit strictly between the one-per-cycle floor and 2.0.
  assert.equal(r.get_free_instr(), N, 'free-run sampled the wrong instruction count');
  const cpi = r.get_free_cycles() / r.get_free_instr();
  assert.ok(cpi > 1.0, `CPI ${cpi.toFixed(3)} is below the one-per-cycle floor`);
  assert.ok(cpi < 2.0, `CPI ${cpi.toFixed(3)} still shows the per-step refill`);
});

test('free-run leaves the core usable for further stepping', async () => {
  // run_cycles parks the core through the ordinary step path; a following
  // step() has to continue from exactly there - not skip, not repeat.
  const program = `
        LSI R1, 3
        LSI R2, 4
        ADD R1, R2
        ADD R1, R2
        ADD R1, R2
        ADD R1, R2
        ADD R1, R2
        HALT
  `;
  const res = assemble(program);
  const r = await loadRtl();
  r.init(MEM_WORDS);
  for (const ch of res.memoryChanges) {
    r.load_program(ch.address, new Uint16Array([ch.value & 0xFFFF]));
  }
  r.set_segments(0x0000, 0, 0, 0);
  r.run_cycles(3);
  // LSI R1,3 / LSI R2,4 / ADD -> R1 = 7.
  assert.equal(r.get_registers()[1], 7, 'unexpected register state after free-run');

  // The two remaining ADDs must still execute exactly once each.
  for (let i = 0; i < 2; i++) r.step();
  assert.equal(r.get_registers()[1], 7 + 4 + 4,
    'stepping after free-run skipped or repeated an instruction');
});

test('the RTL pipeline reports stalls and flushes, and only those', async () => {
  // Straight-line code: no load-use hazard, no redirect.
  const straight = assemble(`
        .org 0x0100
        LDI 0x0300
        LSI R1, 5
        ADD R1, R1
        OR R1, R0
        MOV R3, R1 << 1
        HALT
  `);
  // (both runs include the boot ROM, so the counters are compared, not zeroed)
  const a = await runRtl(straight);

  // A taken branch redirects the fetch once: the instruction fetched behind
  // the delay slot and the one behind it are wrong-path and get squashed.
  const branching = assemble(`
        .org 0x0100
        LDI 0x0002
        JNZ skip
        LDI 0x0000
    skip:
        HALT
  `);
  const b = await runRtl(branching);
  // Redirects happen at the boot ROM's JML too, so the absolute numbers are
  // not the point here - what matters is that both counters are exported, stay
  // sane, and that a program with a taken branch reports discarded fetches.
  assert.ok(b.flushCount() > 0, 'a program with redirects must discard fetches');
  assert.ok(a.stallCount() >= 0 && b.stallCount() >= 0, 'stall counter is nonsense');
  // steps counts the final halt step, which retires nothing, so the retired
  // count sits just below it - one instruction per step, never two.
  assert.ok(a.instrCount() > 0 && a.instrCount() <= a.steps, `retired ${a.instrCount()} in ${a.steps} steps`);
  assert.ok(b.instrCount() > 0 && b.instrCount() <= b.steps, `retired ${b.instrCount()} in ${b.steps} steps`);
});

// Only R0-R3, R13 and R14 have a shadow copy - R4-R12 are shared between the
// two contexts. Inside a handler (PSW.S=1) they must still read back their
// normal value; the EX bypass used to redirect every index to the shadow tap,
// which is invisible outside a handler and broke every program that uses one.
test('RTL core5: SAPF sets spsw[3:0] from R0\' and preserves the upper bits', async () => {
  const res = assemble(`
.org 0x0000
    LDI 2
    MOV R2, R0
    LDI sapf_handler
    MOV R1, R0
    STS R1, CS, R2
    LDI 0x0A
    SMV AR0, R0
    LDI 0x1210
    SPSW R0
    SWI
    HALT
sapf_handler:
    SAPF
    SMV R1, APSW
    SMV AR1, R1
    RETI
    NOP
`);
  assert.ok(res.success, res.errors.join('; '));
  const rtl = await runRtl(res, { cs: 0x0000 });
  assert.equal(rtl.registers[1] & 0xFFFF, 0x121A);
  assert.equal(rtl.psw & 0xFFFF, 0x121A);
});

test('a handler reads the registers it does not shadow', async () => {
  const res = assemble(`
        .org 0x0100
main:
        LSI R4, 2
        LSI R6, 4
        LDI 0x0120
        STS R0, CS, R4       ; mem[2] = handler, the boot ROM left 0x0100 there
        LSI R8, 0
        LDI 0x1234
        MOV R8, R0, 0         ; R8 = 0x1234 in the normal bank
        SWI
        HALT
        .org 0x0120
handler:
        STS R8, DS, R6        ; store what the handler read out of R8
        HALT
  `);
  const js = runJs(res, { cs: 0xFFFF });
  const rtl = await runRtl(res, { cs: 0xFFFF });
  assert.equal(js.sim.memory[4], 0x1234, 'the JS core should see R8 = 0x1234');
  assert.equal(rtl.memoryAt(4, 1)[0], 0x1234, 'the RTL handler read the wrong register');
});

// The keyboard FIFO is popped in EX, so an LDS KBD_DATA in the next cycle
// already sees the next key. Between two steps the EX stage is frozen, and a
// held instruction must not pop again - otherwise a single read swallows the
// whole queue and the program sees 0xFFFF for every key after the first.
test('every LDS KBD_DATA consumes exactly one key', async () => {
  const res = assemble(`
        .org 0x0100
main:
        LSI R6, 8
        LDI 0x0062           ; KBD_DATA
        MOV R5, R0, 0
        LDI 3
        MOV R7, R0, 0
loop:
        LDS R2, ES, R5
        STS R2, DS, R6
        ADD R6, 1
        SUB R7, 1
        JNZ loop
        HALT
  `);
  const keys = [0x0041, 0x0042, 0x0043];
  const js = runJs(res, { cs: 0xFFFF, es: 0xF000, maxSteps: 5000, keys });
  const rtl = await runRtl(res, { cs: 0xFFFF, es: 0xF000, maxSteps: 5000, keys });
  assert.deepEqual(js.sim.memory.slice(8, 11), keys, 'the JS core should read A, B, C');
  assert.deepEqual(rtl.memoryAt(8, 3), keys, 'the RTL core did not read the keys in order');
});

// ---------------------------------------------------------------------------
// Documented divergences of the Rust/WASM core. These are pinned here so a
// change to either core shows up as a failing test instead of a silent
// difference; the RTL follows the JS core in both cases (see
// doc/Deep16-RTL.md for the full list).
// ---------------------------------------------------------------------------

test('pinned divergence (closed): LD/ST offsets are sign-extended everywhere', async () => {
  const res = assemble(`
        LSI R1, 4
        LDI 0x1234
        MOV R2, R0, 0
        ST R2, R1, -1
        LD R3, R1, -1
        HALT
  `);
  const js = runJs(res, { cs: 0x0000 });
  const rtl = await runRtl(res, { cs: 0x0000 });
  const wa = await runWasm(res, { cs: 0x0000 });
  assert.equal(rtl.registers[3], js.sim.registers[3], 'the RTL must follow the JS core');
  assert.equal(wa.registers[3], js.sim.registers[3],
    'the WASM core used to add the raw 0..31 offset here; that gap is closed');
});

test('pinned divergence: 0xFFF1 is FSH, a no-op - not a halt', async () => {
  const program = rawProgram([0xFFF1, enc.LDI(0x0042), enc.HLT]);
  const js = runJs(program, { cs: 0x0000 });
  const rtl = await runRtl(program, { cs: 0x0000 });
  assert.equal(js.sim.registers[0], 0x0042, 'the JS core executes past FSH');
  assert.equal(rtl.registers[0], 0x0042, 'the RTL must do the same');
  assert.equal(rtl.steps, js.steps);
});
// ---------------------------------------------------------------------------
// The keyboard queue level (kbd_available). The host reads it before it types a
// file in: this core's keyboard FIFO is 128 entries deep and drops a keystroke
// that arrives while it is full, so typing without pacing would lose the middle
// of a file here and on neither of the other two cores.
// ---------------------------------------------------------------------------

test('kbd_available counts down as the machine consumes keys', async () => {
  const res = assemble(`
        .org 0x0100
main:
        LDI 0x0062
        MOV R5, R0, 0
        LDI 2
        MOV R7, R0, 0
loop:
        LDI 0x0060
        MOV R4, R0, 0
        LDS R1, ES, R4
        LDI 0
        CMP R1, R0
        JZ loop
        NOP
        LDS R1, ES, R5
        SUB R7, 1
        JNZ loop
        NOP
        HALT
`);
  assert.ok(res.success, res.errors.join('; '));
  // Four keystrokes queued, the program takes two: two must be left.
  const r = await runRtl(res, { cs: 0xFFFF, es: 0xF000, maxSteps: 20000, keys: ['a', 'b', 'c', 'd'] });
  assert.equal(r.kbdAvailable(), 2, 'two of the four keystrokes are still queued');
});

// P1: NIO (SYS sub-op 7) and the reserved/FPU window 0xFFF8..0xFFFE are
// undefined, so the full core traps them to vector 0 like the behavioural
// cores. The handler marks R9 and RETIs; the word after the trap then runs.
test('the RTL core traps NIO and reserved words to vector 0', async () => {
  const program = (word) => assemble(`
.org 0
    .word handler
    .word 0x${word.toString(16)}
    LDI 7
    HALT
.org 0x20
handler:
    LDI 1
    MOV R9, R0
    RETI
    NOP
    HALT
`);
  for (const word of [0xFFF7, 0xFFF8, 0xFFFA, 0xFFFE]) {
    const res = program(word);
    const { js, rtl } = await parity(res, { name: `trap 0x${word.toString(16)}`, cs: 0x0000 });
    assert.equal(rtl.registers[0], 7, `0x${word.toString(16)} must trap and return`);
    assert.equal(rtl.registers[9], 1, `0x${word.toString(16)} must enter the handler`);
    assert.equal(rtl.steps, js.steps, `0x${word.toString(16)}: trap step count`);
  }
});

test('the RTL core double-faults on a trap inside the handler', async () => {
  const res = assemble(`
.org 0
    .word handler
    .word 0xFFF8
    LDI 7
    HALT
.org 0x20
handler:
    .word 0xFFF8
    RETI
    NOP
`);
  const rtl = await runRtl(res, { cs: 0x0000 });
  assert.equal(rtl.registers[0], 0x20, 'the handler must not return');
  assert.equal(rtl.steps, 3, 'the core stops on the double fault');
});

test('the RTL core drops a branch whose delay slot traps', async () => {
  const res = assemble(`
.org 0
    .word handler
    LDI over
    MOV R3, R0
    JMP R3
    .word 0xFFF8
    LDI 1
    MOV R8, R0
over:
    LDI 7
    HALT
.org 0x20
handler:
    LDI 9
    MOV R9, R0
    RETI
    NOP
`);
  const { js, rtl } = await parity(res, { name: 'trap in a delay slot', cs: 0x0000 });
  assert.equal(rtl.registers[8], 1, 'the branch must be dropped');
  assert.equal(rtl.registers[9], 9, 'the handler must run');
  assert.equal(rtl.steps, js.steps);
});
