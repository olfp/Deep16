// The keyboard's setup is BIOS-owned now: function 8 arms a non-blocking state
// machine, and BIOS function 24 performs one bounded step and returns the
// state. The kernel polls function 24 before the banner; the console poll
// points (functions 4, 5, 12 and 16) remain as the fallback. This file drives
// function 8 and then function 16 (constat), advancing the millisecond timer
// across the settle, ACK, BAT and retry deadlines.
//
// The JS core has no PS/2 model, so the erased-status guard (0xFFFF) leaves the
// sequence idle under the normal REPL tests. Here the keyboard side of the wire
// is emulated: the host drives CLK/DATA through control 6 (0x200C) and the
// keyboard clocks each 11-bit frame and flips the frame toggle. That pins the
// enable-first ACK path, the reset fallback, the no-keyboard timeout and the
// start call's boundedness.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, loadBrowserScripts, MEM_WORDS, ROOT } from './helpers.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
                        { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 } });
const sym = kernel.symbols;
const BIOS = 0x3000;                   // the loader's BIOS segment
const DS = 0x1000;                     // the kernel data segment
const CTRL = 0xF200C;                  // control 6: CLK/DATA out
const STATUS = 0xF0066;                // display status: CLK/DATA in
const MS = 6750;                       // cycles per millisecond, as the board divides

function machine() {
  const mem = new Array(MEM_WORDS).fill(0xFFFF);
  for (const c of kernel.memoryChanges) if (c.address < 0x7000) mem[c.address] = c.value & 0xFFFF;
  for (let w = 0x3000; w <= 0x57dc; w++) mem[(DS << 4) + w] = mem[w];
  for (let w = 0x4a00; w <= 0x6fff; w++) mem[(BIOS << 4) + (w - 0x4a00)] = mem[w];

  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(mem);
  sim.d16nano = true;
  sim.cycleCount = 0;
  sim.memory[STATUS] = 0x0060;         // CLK/DATA released
  sim.segmentRegisters.CS = 0;
  sim.segmentRegisters.DS = 0;
  sim.segmentRegisters.SS = 0;
  sim.segmentRegisters.ES = 0xF000;
  sim.running = true;
  return sim;
}

// The keyboard side of the wire. It watches the host's control word, clocks a
// frame for every request, and reflects CLK/DATA in the display status that
// ps2_send polls. `ignore` drops that many requests by never clocking, which is
// what a keyboard that missed the reset looks like from the host.
function keyboard({ present = true, ignore = 0 } = {}) {
  let clk = 1, data = 1, toggle = 0;
  let state = 'idle', phase = 'low', bit = 0, wait = 0, ignored = 0;
  let bits = [];
  const sent = [];
  const status = () => (toggle ? 0x80 : 0) | (clk ? 0x20 : 0) | (data ? 0x40 : 0);
  return {
    sent,
    tick(sim) {
      if (!present) return;
      const ctrl = sim.memory[CTRL] & 0xFFFF;
      const ck = (ctrl >> 9) & 1, cd = (ctrl >> 10) & 1;
      if (state === 'idle') {
        if (ck === 1 && cd === 0) state = 'request';
      } else if (state === 'request') {
        if (ck === 0 && cd === 1) {
          if (ignored < ignore) { ignored++; state = 'ignoring'; }
          else { state = 'clocking'; phase = 'low'; bit = 0; bits = []; wait = 0; clk = 0; data = 1; }
        }
      } else if (state === 'ignoring') {
        if (ck === 0 && cd === 0) state = 'idle';
      } else if (++wait >= 12) {
        wait = 0;
        if (phase === 'low') {
          const now = (sim.memory[CTRL] >> 10) & 1;
          bits.push(now ? 0 : 1);
          if (bit === 11) {
            state = 'idle'; clk = 1; data = 1;
            const byte = bits.slice(1, 9).reduce((a, b, n) => a | (b << n), 0);
            const ones = bits.slice(1, 9).reduce((a, b) => a + b, 0);
            const good = bits[0] === 0 && bits[10] === 1 && ((ones + bits[9]) & 1) === 1;
            if (!good) throw new Error(`malformed host frame: ${bits.join('')}`);
            sent.push(byte);
            toggle ^= 1;
          } else { clk = 1; phase = 'high'; }
        } else { clk = 0; phase = 'low'; bit++; }
      }
      sim.memory[STATUS] = status();
    },
  };
}

// Enter the BIOS the way an SWI does: shadow bank, CS = the BIOS segment,
// PC = 0, the function code in the caller's R0. Runs until RETI.
function callBios(sim, kbd, fn, maxSteps = 2_000_000) {
  sim.registers[0] = fn;
  sim.psw = 0x0020;
  sim.shadowRegisters.CS = BIOS;
  sim.shadowRegisters.PC = 0;
  sim.shadowRegisters.DS = 0;
  sim.shadowRegisters.ES = 0xF000;
  sim.shadowRegisters.SS = 0;
  let steps = 0;
  for (; steps < maxSteps; steps++) {
    if ((sim.psw & (1 << 5)) === 0) break;
    kbd.tick(sim);
    sim.step();
  }
  assert.equal(sim.psw & (1 << 5), 0, `BIOS function ${fn} returned`);
  return steps;
}

const stateCell = (sim, name) =>
  sim.memory[(BIOS << 4) + (sym[name] - sym.bios_entry)] & 0xFFFF;

// Arm function 8, then call function 16 once per simulated 300 ms. That is far
// enough apart to cross the 1200 ms settle, the 800 ms BAT wait and each
// 250 ms enable retry without ever making one call wait.
function run(opts = {}) {
  const sim = machine();
  const kbd = keyboard(opts.erased ? { present: false } : opts);
  if (opts.erased) sim.memory[STATUS] = 0xFFFF;

  const startSteps = callBios(sim, kbd, 8);
  let pumps = 0;
  for (let i = 0; i < 40; i++) {
    sim.cycleCount += 300 * MS;
    callBios(sim, kbd, 16);
    pumps++;
    if (i > 0 && stateCell(sim, 'ps2_st_state') === 0) break;
  }
  return { sim, kbd, startSteps, pumps };
}

test('BIOS function 8 starts the sequence without waiting for it', () => {
  const sim = machine();
  const kbd = keyboard();
  const steps = callBios(sim, kbd, 8);
  assert.ok(steps < 1000, `function 8 returned in ${steps} steps`);
  assert.deepEqual(kbd.sent, [], 'arming the sequence sends nothing');
  assert.equal(stateCell(sim, 'ps2_st_state'), 1, 'settle state armed');
  assert.equal(stateCell(sim, 'ps2_st_count'), 8, 'eight enable retries queued');
  assert.equal(stateCell(sim, 'ps2_st_deadline'), 1200, 'settle deadline is 1200 ms');

  // A poll before the deadline is just a timer check: no frame is sent and the
  // call returns in a few hundred instructions, not for the whole settle.
  sim.cycleCount += 300 * MS;
  const early = callBios(sim, kbd, 16);
  assert.ok(early < 1000, `an early poll returned in ${early} steps`);
  assert.deepEqual(kbd.sent, [], 'the early poll sent nothing');
  assert.equal(stateCell(sim, 'ps2_st_state'), 1, 'still waiting for the settle');
});

test('the fast path sends one enable after the settle and stops on its ACK', () => {
  const r = run();
  assert.deepEqual(r.kbd.sent, [0xF4], 'only the enable, no reset');
  assert.equal(stateCell(r.sim, 'ps2_st_state'), 0, 'sequence finished');
});

test('an enable the keyboard ignores is retried before the reset', () => {
  const r = run({ ignore: 1 });
  assert.deepEqual(r.kbd.sent, [0xF4], 'the second enable answered');
  assert.equal(stateCell(r.sim, 'ps2_st_state'), 0, 'sequence finished');
});

test('a keyboard that ignores every fast enable falls back to the reset', () => {
  const r = run({ ignore: 8 });
  assert.deepEqual(r.kbd.sent, [0xFF, 0xF4], 'the reset, then a fresh enable');
  assert.equal(stateCell(r.sim, 'ps2_st_state'), 0, 'sequence finished');
});

test('the sequence gives up when the keyboard never clocks', () => {
  const r = run({ present: false });
  assert.deepEqual(r.kbd.sent, [], 'nothing was clocked');
  assert.equal(stateCell(r.sim, 'ps2_st_state'), 0, 'sequence finished');
});

test('the erased-memory guard skips the init in the JS core', () => {
  const r = run({ erased: true });
  assert.deepEqual(r.kbd.sent, []);
  assert.equal(stateCell(r.sim, 'ps2_st_state'), 0, 'stays idle');
});
