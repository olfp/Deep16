// BIOS chapter contract: a standalone dense segment-relative chapter at
// CS=0x3000 (entry offset 0) with its own data block, fixed ABI pins, the
// 0..27 function table, embedded PS/2 layouts, and clean vector 0/2 boots.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import {
  assemble, biosBlockImage, loadBrowserScripts, placeBios, placeSys, MEM_WORDS, ROOT,
  sysBlockImage, makeIncludeResolver,
} from './helpers.js';
import { layoutWords, LAYOUT_WORDS, LAYOUT_COUNT } from '../scripts/make_ps2map.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

const BIOS_DEFINES = { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1, D16BOARD: 1 };
const source = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
const res = new globalThis.Deep16Assembler().assemble(source, { defines: BIOS_DEFINES });
const sym = res.symbols;

function equ(name) {
  const text = fs.readFileSync(path.join(ROOT, 'asm', 'bios_abi.inc'), 'utf8');
  const m = text.match(new RegExp(`^\\.equ\\s+${name},\\s*(0x[0-9A-Fa-f]+|\\d+)`, 'm'));
  assert.ok(m, `bios_abi.inc defines ${name}`);
  return Number(m[1]);
}

test('asm/bios.asm assembles standalone with no unresolved kernel labels', () => {
  assert.equal(res.success, true, res.errors.join('; '));
  assert.deepEqual(res.overlap ?? [], [], 'no BIOS word is emitted twice');
  const code = source.replace(/;.*$/gm, '');
  assert.doesNotMatch(code, /\.include\b/, 'BIOS chapter needs no kernel include');
  assert.doesNotMatch(code, /\bBIOS_BASE\b/, 'BIOS has no flat base deltas');
  assert.doesNotMatch(code, /\.org\s+0x4A00\b/i, 'BIOS has no flat origin');
  assert.doesNotMatch(code, /\.org\s+0x4D24\b/i, 'BIOS has no flat trampoline slot');
  assert.doesNotMatch(code, /\bill_trampoline\b/, 'the flat ILL trampoline is kernel-owned');
});

test('the ABI include pins the shared chapter and data contract', () => {
  assert.equal(equ('BIOS_SEG'), 0x3000);
  assert.equal(equ('BIOS_ENTRY'), 0);
  assert.equal(equ('BIOS_FN_COUNT'), 28);
  assert.equal(equ('BIOS_UART_READY'), 13);
  assert.equal(equ('BIOS_TEXT_ATTR'), 0x0030);
  assert.equal(equ('SYS_BASE'), 0x1000);
  assert.equal(equ('SYS_ILL_HANDLER'), 0x1060);
  assert.equal(equ('BIOS_PS2_LAYOUT_CELL'), 0xFFC1);
  assert.equal(equ('BIOS_SHOWCASE_SEG'), 0x04A0);
  assert.equal(equ('BIOS_SHOWCASE_ENTRY'), 0x0334);
  assert.equal(equ('BIOS_SHOWCASE_HEADER'), 0x03E4);
  assert.equal(sym.bios_entry, equ('BIOS_ENTRY'), 'chapter entry is offset 0');
  assert.equal(sym.bios_text_attr, equ('BIOS_TEXT_ATTR'), 'fixed text attribute cell');
});

test('the BIOS chapter is dense and pins its owned data block', () => {
  assert.equal(sym.bios_text_attr, 0x30);
  assert.equal(sym.bios_out_col, 0x31);
  assert.equal(sym.bios_ps2_layout, 0xc4);
  assert.equal(sym.ps2_decode, 0xbaf);
  assert.equal(sym.ill_pc_save_bios, 0x4c);
  assert.equal(sym.bios_div16_call, 0x887);
  assert.equal(sym.bios_sdiv32, 0x819);
  assert.equal(sym.bios_pal_set, 0x84);
  let max = 0;
  for (const c of res.memoryChanges) max = Math.max(max, c.address);
  assert.equal(max, 0xD3F, 'dense BIOS span ends at 0x0D3F');
  assert.ok(max + 1 <= 0xFFF, 'one format-2 entry holds the BIOS chapter');
});

test('the jump table pins all 28 function entries', () => {
  const expected = [
    ['bios_f0', 0x2c4], ['bios_f1', 0x4b1], ['bios_f2', 0x520],
    ['bios_f3', 0x52b], ['bios_f4', 0x542], ['bios_f5', 0x5cf],
    ['bios_f6', 0x562], ['bios_f7', 0x735], ['bios_f8', 0x740],
    ['bios_sfx', 0x89c], ['bios_sfx_tick', 0x97c], ['bios_sfx_pump', 0x98f],
    ['bios_kbd_read', 0x9e4], ['bios_uart_ready', 0x508],
    ['bios_f14', 0x6b9], ['bios_f15', 0x6f7], ['bios_f16', 0x6a4],
    ['bios_f17', 0x667], ['bios_f18', 0x66c], ['bios_f19', 0x672],
    ['bios_f20', 0x678], ['bios_f21', 0x686], ['bios_f22', 0x690],
    ['bios_f23', 0x71d], ['bios_f24', 0xb2e], ['bios_f25', 0xb52],
    ['bios_f26', 0xce0], ['bios_f27', 0xd0f],
  ];
  assert.equal(expected.length, 28);
  const words = new Array(0x1000).fill(0xFFFF);
  for (const c of res.memoryChanges) words[c.address] = c.value & 0xFFFF;
  const table = sym.BIOS_JTABLE;
  assert.equal(typeof table, 'number', 'BIOS_JTABLE symbol is exported');
  expected.forEach(([name, offset], i) => {
    assert.equal(sym[name], offset, `${name} offset`);
    assert.equal(words[table + i], offset, `jump table entry ${i} -> ${name}`);
  });
});

test('BIOS f2 mirrors a byte to the UART only when ECHO_FLAG bit 6 is set', () => {
  const pinned = new globalThis.Deep16Assembler().assemble(`
.equ SYS_ILL_HANDLER, 0x1060
.equ BIOS_ENTRY, 0
.org 0
    .word ill_tramp
    .word 0
    .word swi_tramp
.org 0x0200
ill_tramp:
    LDI 0x3000
    MOV R2, R0
    LDI SYS_ILL_HANDLER
    MOV R3, R0
    JML R2
    NOP
swi_tramp:
    LDI 0x3000
    MOV R2, R0
    LDI BIOS_ENTRY
    MOV R3, R0
    JML R2
    NOP
.org 0x0300
start:
    LDI 'A'
    MOV R1, R0
    LDI 2
    SWI
    HLT
`);
  assert.equal(pinned.success, true, pinned.errors.join('; '));
  for (const flags of [0x0000, 0x0040]) {
    const mem = new Array(MEM_WORDS).fill(0xFFFF);
    placeBios(mem, biosBlockImage(BIOS_DEFINES));
    placeSys(mem, sysBlockImage(BIOS_DEFINES));
    for (const c of pinned.memoryChanges) mem[c.address] = c.value & 0xFFFF;
    mem[0xF0064] = flags;
    const sim = new globalThis.Deep16Simulator();
    sim.loadProgram(mem);
    Object.assign(sim.segmentRegisters, { CS: 0, DS: 0, SS: 0, ES: 0 });
    sim.shadowRegisters.R13 = 0x5200;
    sim.psw = 0;
    sim.d16nano = true;
    sim.running = true;
    sim.registers[15] = pinned.symbols.start;
    for (let i = 0; i < 200000 && sim.running; i++) sim.step();
    assert.equal(sim.running, false, 'program halted');
    const uart = Buffer.from(sim.uartTx).toString('latin1');
    if (flags === 0) assert.equal(uart, '', 'tile-only path writes no UART bytes');
    else assert.equal(uart, 'A', 'bit 6 mirrors the console byte to the UART');
  }
});

test('the PS/2 layout table is embedded in BIOS data', () => {
  const words = new Array(0x1000).fill(0xFFFF);
  for (const c of res.memoryChanges) words[c.address] = c.value & 0xFFFF;
  assert.equal(sym.PS2_LAYOUT_COUNT, LAYOUT_COUNT);
  const reference = layoutWords();
  assert.equal(reference.length, LAYOUT_COUNT * LAYOUT_WORDS);
  for (let i = 0; i < reference.length; i++) {
    assert.equal(words[sym.bios_ps2_layout + i], reference[i],
                 `layout word ${i} at chapter offset 0x${(sym.bios_ps2_layout + i).toString(16)}`);
  }
});

test('a clean BIOS/system scatter boots SWI f0 and vector 0', () => {
  const pinned = new globalThis.Deep16Assembler().assemble(`
.equ SYS_ILL_HANDLER, ${equ('SYS_ILL_HANDLER')}
.equ BIOS_ENTRY, ${equ('BIOS_ENTRY')}
.org 0
    .word ill_tramp
    .word 0
    .word swi_tramp
.org 0x0200
ill_tramp:
    LDI 0x3000
    MOV R2, R0
    LDI SYS_ILL_HANDLER
    MOV R3, R0
    JML R2
    NOP
swi_tramp:
    LDI 0x3000
    MOV R2, R0
    LDI BIOS_ENTRY
    MOV R3, R0
    JML R2
    NOP
.org 0x0300
start:
    LDI 0
    SWI
    SMV R4, AR0
    LDI 0x0400
    MOV R10, R0
    ST R4, R10, 0
    LDI 100
    MOV R1, R0
    LDI 7
    MOV R2, R0
    MOV R0, R1
    DIV R0, R2
    ST R0, R10, 1
    LDI 26
    SWI
    HALT
`);
  assert.equal(pinned.success, true, pinned.errors.join('; '));

  const mem = new Array(MEM_WORDS).fill(0xFFFF);
  placeBios(mem, biosBlockImage(BIOS_DEFINES));
  placeSys(mem, sysBlockImage(BIOS_DEFINES));
  for (const c of pinned.memoryChanges) mem[c.address] = c.value & 0xFFFF;

  const sim = new globalThis.Deep16Simulator();
  sim.loadProgram(mem);
  Object.assign(sim.segmentRegisters, { CS: 0, DS: 0, SS: 0, ES: 0 });
  sim.shadowRegisters.R13 = 0x5200;
  sim.psw = 0;
  sim.d16nano = true;
  sim.running = true;
  sim.registers[15] = pinned.symbols.start;
  for (let i = 0; i < 200000 && sim.running; i++) sim.step();
  assert.equal(sim.running, false, 'bootstrap halted');
  assert.equal(sim.memory[0x0400], 0x0100, 'SWI vector 2 reached BIOS f0');
  assert.equal(sim.memory[0x0401], 14, 'vector 0 reached the system ILL handler');
  for (let i = 0; i < 5; i++) assert.equal(sim.memory[0xE0000 + i], 0, `reset-audio cleared sound window ${i}`);
});
