// Shared helpers for the Deep16 test suite.
//
// js/*.js are plain browser scripts (no modules, no exports), so they are
// loaded into the global context the same way index.html pulls them in.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import { makeIncludeResolver, readAsmSource } from '../scripts/asm_source.mjs';

globalThis.window = globalThis.window || {};

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const MEM_WORDS = 1048576;   // 20-bit address space, 16-bit words
export const SCREEN_ADDR = 0xF1000;

// FiT tile-screen geometry and text-cell decoding. A text cell is
// 0x8000 | (pair << 12) | (glyph << 5) | style; the ordinary ASCII font uses
// glyph = ascii - 0x20, pair 0 and style 0.
export const TILE_MAP_ADDR = 0xF1000;
export const TILE_MAP_COLS = 82;
export const TILE_MAP_ROWS = 26;

export function decodeTileCell(cell) {
    const word = cell & 0xFFFF;
    if ((word & 0x8000) === 0) return null;
    return String.fromCharCode(0x20 + (word & 0x1FF));
}

export function readTileText(memory, row = 0, column = 0, count = TILE_MAP_COLS) {
    let out = '';
    for (let i = 0; i < count; i++) {
        const address = TILE_MAP_ADDR + row * TILE_MAP_COLS + column + i;
        const ch = decodeTileCell(memory[address]);
        if (ch === null) break;
        out += ch;
    }
    return out;
}

// The high byte the kernel writes on the cell the cursor sits on: four bits of
// background and four of foreground, reversed against the terminal default
// (black on light grey instead of light grey on black). There is no separate
// cursor bit - with both nibbles in use there is no room left for one, and
// reverse video is exactly the two nibbles swapped, so the cursor is the
// colour itself. Mirrors CURSOR_ATTR in the Forth kernels; the tests only ever
// look at cell contents, never at the kernel's internals, so the two files are
// compared by what they write, not by how.
export const CURSOR_ATTR = 0x7000;

// A top-level `class` in a script lands in the global lexical scope, not on
// globalThis, so the classes are read back by evaluating their names.
export function loadBrowserScripts(...files) {
  for (const f of files) {
    vm.runInThisContext(fs.readFileSync(path.join(ROOT, f), 'utf8'), { filename: f });
  }
  for (const name of ['Deep16Assembler', 'Deep16Disassembler', 'Deep16Simulator', 'Deep16Optimizer', 'SdCard', 'Deep16Linker', 'Deep16D16DImage', 'Ood16Emitter', 'Ood16Codegen']) {
    try {
      globalThis[name] = vm.runInThisContext(name);
    } catch {
      // not defined by this set of files
    }
  }
  return globalThis;
}

export function assemble(source, options = {}) {
  // Some tests load the browser script with vm.runInThisContext directly; the
  // class then exists in the lexical scope without a globalThis property.
  const A = globalThis.Deep16Assembler ?? vm.runInThisContext('Deep16Assembler');
  const opts = { ...options };
  // Node tests get the repository include resolver by default; a test that
  // exercises the browser path passes includeFiles or resolveInclude itself.
  if (opts.resolveInclude === undefined && opts.includeFiles === undefined) {
    opts.resolveInclude = makeIncludeResolver(ROOT);
  }
  const res = new A().assemble(source, opts);
  // D16D direct kernel assemblies no longer contain the BIOS chapter. Merge
  // the BIOS chapter's symbols and mark the result so buildMemory() places
  // the BIOS/system chapters in the simulator image; the full image builders
  // perform the same placement through the format-2 chapter table.
  if (res && res.success && opts.defines && opts.defines.D16D &&
      res.symbols && res.symbols.BIOS_TEXT_ATTR !== undefined &&
      res.symbols.bios_entry === undefined) {
    const bios = biosBlockImage(opts.defines);
    res.symbols = { ...bios.symbols, ...res.symbols };
    res._biosChapter = true;
    res._biosDefines = opts.defines;
  }
  return res;
}

export { makeIncludeResolver, readAsmSource };

// The serial terminal model - the host-side decoder for the UART byte stream.
// It was the IDE's serial screen and was archived together with the rest of the
// serial/text front-end (archive/frontend-serial-text/), but the kernel's UART
// build (archive/forth.asm with CONSOLE_UART) is still tested and its tests need a
// terminal to turn the TX bytes back into a grid. The archive keeps the one
// implementation, so nothing has to be copied here.
let serialTerminal = null;

export function loadSerialTerminal() {
  if (serialTerminal) return serialTerminal;
  const file = path.join(ROOT, 'archive', 'frontend-serial-text', 'js', 'deep16_terminal.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: file });
  serialTerminal = vm.runInThisContext('SerialTerminal');
  return serialTerminal;
}

// Run the peephole optimizer over source text. The result keeps labels
// symbolic, so it feeds straight back into assemble().
export function optimize(source, options = {}) {
  const { Deep16Optimizer } = globalThis;
  return new Deep16Optimizer().optimize(source, options);
}

export function bdosSource() {
  return fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8');
}

// The BDOS chapter (phase 2c) is a separate segment image. Booting the kernel
// now enters CS=0x4000, so the JS harnesses place it at 0x40000 like the
// scatter does. Assemble once and cache; the chapter's addresses are offsets.
let bdosImageCache = null;
export function bdosBlockImage() {
  if (bdosImageCache) return bdosImageCache;
  const source = fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8');
  const res = assemble(source, {
    defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1 },
  });
  if (!res.success) throw new Error('bdos_block.asm: ' + res.errors.join('; '));
  bdosImageCache = res;
  return res;
}

export function placeBdos(mem) {
  for (const ch of bdosBlockImage().memoryChanges) {
    mem[0x40000 + ch.address] = ch.value & 0xFFFF;
  }
  return mem;
}

// The BIOS chapter (D16D): dense segment-relative image at CS=0x3000,
// entry offset 0. It carries its own data block and PS/2 layout tables.
const biosImageCache = new Map();
export function biosBlockImage(defines = null) {
  const defsIn = defines ?? { D16SEG: 1, D16BOARD: 1 };
  const seg = !!(defsIn.D16SEG || defsIn.D16BOARD);
  const key = `${defsIn.CONSOLE_MIRROR ? 'mirror' : 'plain'}-${seg ? 'seg' : 'flat'}`;
  if (biosImageCache.has(key)) return biosImageCache.get(key);
  const source = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
  const defs = { CONSOLE_UART: 1, D16NANO: 1, D16D: 1 };
  if (defsIn.CONSOLE_MIRROR) defs.CONSOLE_MIRROR = 1;
  if (seg) { defs.D16SEG = 1; defs.D16BOARD = 1; }
  const res = assemble(source, { defines: defs });
  if (!res.success) throw new Error('asm/bios.asm: ' + res.errors.join('; '));
  biosImageCache.set(key, res);
  return res;
}

export function placeBios(mem, res = biosBlockImage()) {
  for (const ch of res.memoryChanges) {
    mem[0x30000 + ch.address] = ch.value & 0xFFFF;
  }
  return mem;
}

// The system chapter (phase 3): dense ILL handler + FloatLib at CS=0x3000
// starting at SYS_BASE (0x1000). Cross-chapter BIOS symbols are imported as
// constants from the BIOS chapter, matching the builder's linker imports.
const sysImageCache = new Map();
export function sysBlockImage(defines = null) {
  const defsIn = defines ?? { D16SEG: 1, D16BOARD: 1 };
  const seg = !!(defsIn.D16SEG || defsIn.D16BOARD);
  const key = `${defsIn.CONSOLE_MIRROR ? 'mirror' : 'plain'}-${seg ? 'seg' : 'flat'}`;
  if (sysImageCache.has(key)) return sysImageCache.get(key);
  const bio = biosBlockImage(defines).symbols;
  const ill = fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8');
  const soft = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
  const pro = `.equ bios_div16_call, ${bio.bios_div16_call}\n` +
              `.equ bios_sdiv32, ${bio.bios_sdiv32}\n` +
              `.equ ill_pc_save_bios, ${bio.ill_pc_save_bios}\n`;
  const defs = { CONSOLE_UART: 1, D16NANO: 1, D16D: 1,
                 FPU_KERNEL: 1, SYS_RELATIVE: 1 };
  if (defsIn.CONSOLE_MIRROR) defs.CONSOLE_MIRROR = 1;
  if (seg) { defs.D16SEG = 1; defs.D16BOARD = 1; }
  const res = assemble(pro + ill + '\n' + soft, { defines: defs });
  if (!res.success) throw new Error('ill_block.asm: ' + res.errors.join('; '));
  sysImageCache.set(key, res);
  return res;
}

export function placeSys(mem, res = sysBlockImage()) {
  for (const ch of res.memoryChanges) {
    mem[0x30000 + ch.address] = ch.value & 0xFFFF;
  }
  return mem;
}

// Full flat memory image for the JS core.
export function buildMemory(res, fill = 0xFFFF) {
  const mem = new Array(MEM_WORDS).fill(fill);
  for (const ch of res.memoryChanges) mem[ch.address] = ch.value & 0xFFFF;
  const defs = res._biosDefines ?? {};
  if (res._biosChapter) placeBios(mem, biosBlockImage(defs));
  if (res.symbols && res.symbols.bdos_seg_cell) {
    for (const ch of bdosBlockImage().memoryChanges) {
      mem[0x40000 + ch.address] = ch.value & 0xFFFF;
    }
  }
  if (res.symbols && res.symbols.ill_trampoline) {
    for (const ch of sysBlockImage(defs).memoryChanges) {
      mem[0x30000 + ch.address] = ch.value & 0xFFFF;
    }
  }
  return mem;
}

// Run a program on the JS core. cs defaults to 0xFFFF so the built-in ROM
// boots the way it does in the IDE.
export function runJs(res, { cs = 0xFFFF, ds = 0x0000, ss = 0x0000, es = 0x0000, maxSteps = 200000, fill = 0xFFFF, keys = [], nano = false } = {}) {
  const { Deep16Simulator } = globalThis;
  if (!res.success) throw new Error(`program does not assemble: ${res.errors.join('; ')}`);
  const sim = new Deep16Simulator();
  sim.loadProgram(buildMemory(res, fill));
  sim.segmentRegisters.CS = cs;
  sim.segmentRegisters.DS = ds;
  sim.segmentRegisters.SS = ss;
  sim.segmentRegisters.ES = es;
  sim.d16nano = nano;
  sim.running = true;
  for (const code of keys) sim.enqueueKeyCode(code & 0xFFFF);
  // Serial line (archive/SERPLAN.md): preload the queue, then optionally raise EOF.
  let steps = 0;
  while (sim.running && steps < maxSteps) { sim.step(); steps++; }
  return { sim, steps, registers: sim.registers, memory: sim.memory };
}

export function readScreen(memory, count = 200) {
  let out = '';
  for (let i = 0; i < count; i++) {
    const c = memory[SCREEN_ADDR + i] & 0xFF;
    if (c === 0x00 || c === 0xFF) break;
    out += String.fromCharCode(c);
  }
  return out;
}

let wasm = null;

// The WASM core is a singleton with module-level state, so it can only be
// instantiated once per process.
export async function loadWasm() {
  if (wasm) return wasm;
  const mod = await import(path.join(ROOT, 'wasm/pkg/deep16_wasm.js'));
  await mod.default({
    module_or_path: new WebAssembly.Module(fs.readFileSync(path.join(ROOT, 'wasm/pkg/deep16_wasm_bg.wasm'))),
  });
  wasm = mod;
  return wasm;
}

// Run a program on the WASM core and return the same shape as runJs.
export async function runWasm(res, { cs = 0xFFFF, ds = 0x0000, ss = 0x0000, es = 0x0000, maxSteps = 200000, keys = [] } = {}) {
  if (!res.success) throw new Error(`program does not assemble: ${res.errors.join('; ')}`);
  const w = await loadWasm();
  w.init(MEM_WORDS);
  for (const ch of res.memoryChanges) {
    w.load_program(ch.address, new Uint16Array([ch.value & 0xFFFF]));
  }
  w.set_segments(cs, ds, ss, es);
  // Preload the polled keyboard port (parity with Deep16Simulator.enqueueKeyCode):
  // the Forth REPL's BIOS getch/getstr read KBD_STATUS/KBD_DATA at 0xF0060/2.
  for (const code of keys) w.kbd_push(code & 0xFFFF);
  // Serial line (archive/SERPLAN.md): characters first, then the EOF flag.
  let steps = 0;
  let cont = true;
  while (cont && steps < maxSteps) { cont = w.step(); steps++; }
  return {
    steps,
    registers: Array.from(w.get_registers()),
    psw: w.get_psw(),
    segments: Array.from(w.get_segments()),
    memoryAt: (addr, count) => Array.from(w.get_memory_slice(addr, count)),
    kbdPush: (code) => w.kbd_push(code & 0xFFFF),
    kbdAvailable: () => w.kbd_available(),
  };
}

// The RTL core (Verilator + Emscripten) is a third core with the same export
// surface as the WASM one. rtl/pkg/ is committed, so no build step is needed.
let rtl = null;

export async function loadRtl() {
  if (rtl) return rtl;
  const mod = await import(path.join(ROOT, 'rtl/pkg/deep16_rtl.js'));
  rtl = await mod.default({
    wasmBinary: fs.readFileSync(path.join(ROOT, 'rtl/pkg/deep16_rtl_gen.wasm')),
  });
  return rtl;
}

// Run a program on the RTL core and return the same shape as runWasm.
export async function runRtl(res, { cs = 0xFFFF, ds = 0x0000, ss = 0x0000, es = 0x0000, maxSteps = 200000, keys = [] } = {}) {
  if (!res.success) throw new Error(`program does not assemble: ${res.errors.join('; ')}`);
  const r = await loadRtl();
  r.init(MEM_WORDS);
  for (const ch of res.memoryChanges) {
    r.load_program(ch.address, new Uint16Array([ch.value & 0xFFFF]));
  }
  r.set_segments(cs, ds, ss, es);
  // The board keyboard FIFO is 16 deep and a push into a full one is dropped
  // silently. Preloading a whole typed line would lose everything past the
  // first 16 keys, so pace the pushes by the space the core reports - exactly
  // how the harness comment says a typed file has to be fed in.
  const pending = keys.map((code) => code & 0xFFFF);
  const kbdDepth = 16;
  while (pending.length && r.kbd_available() < kbdDepth) r.kbd_push(pending.shift());
  let steps = 0;
  let cont = true;
  while (cont && steps < maxSteps) {
    cont = r.step();
    steps++;
    while (pending.length && r.kbd_available() < kbdDepth) r.kbd_push(pending.shift());
  }
  return {
    steps,
    registers: Array.from(r.get_registers()),
    psw: r.get_psw(),
    segments: Array.from(r.get_segments()),
    shadow: Array.from(r.get_shadow_state()),
    memoryAt: (addr, count) => Array.from(r.get_memory_slice(addr, count)),
    kbdPush: (code) => r.kbd_push(code & 0xFFFF),
    kbdAvailable: () => r.kbd_available(),
    cycleCount: () => r.get_cycle_count(),
    stallCount: () => r.get_stall_count(),
    flushCount: () => r.get_flush_count(),
    instrCount: () => r.get_instr_count(),
    stepCount: () => r.get_step_count(),
    delayState: () => Array.from(r.get_delay_state()),
  };
}

// Instruction builders, so a test can bypass the assembler when it needs a
// word the assembler (correctly) refuses to produce. specs: Deep16-Arch.md
export const enc = {
  LDI: (imm) => imm & 0x7FFF,                              // 15-bit immediate
  LSI: (rd, imm) => 0xFC00 | (rd << 5) | (imm & 0x1F),     // 1111110 Rd4 imm5
  LD:  (rd, rb, off) => 0x8000 | (rd << 9) | (rb << 5) | (off & 0x1F),
  ST:  (rd, rb, off) => 0xA000 | (rd << 9) | (rb << 5) | (off & 0x1F),
  MUL32: (rd, rs) => (0b110 << 13) | (0b11101 << 8) | (rd << 4) | rs,
  DIV32: (rd, rs) => (0b110 << 13) | (0b11111 << 8) | (rd << 4) | rs,
  HLT: 0xFFFF,
};

// Assemble a raw word list as if it were a program, so both cores can run it.
export function rawProgram(words) {
  return {
    success: true,
    errors: [],
    memoryChanges: words.map((w, i) => ({ address: i, value: w & 0xFFFF })),
  };
}
// A minimal BIOS function 4 (getch) for the stand-alone game tests. They run a
// game slice with no kernel, so the old `RETI at 0xE000` made every SWI a
// no-op; the games now call BIOS getch to decode raw FIFO events. This handler
// pops the simulator's ASCII keyboard buffer and returns it in the caller's R0.
let fakeBiosGetch = null;
export function installFakeBiosGetch(sim) {
  if (!fakeBiosGetch) {
    const source = `
      .org 0xE000
      ; handler bank: R0 = caller's function code
      SMV R1, AR0
      LDI 4
      CMP R1, R0
      JNZ fake_ret
      NOP
      MVS R3, ES
      LDI 0x0FFF
      INV R0
      MVS ES, R0
      LDI 0x0060
      MOV R2, R0
      LDS R1, ES, R2
      LDI 1
      AND R1, R0
      JZ fake_empty
      NOP
      LDI 0x0062
      MOV R2, R0
      LDS R1, ES, R2
      LDI 0x00FF
      AND R1, R0
      MOV R0, R1
      SMV AR0, R0
      MVS ES, R3
      RETI
      NOP
    fake_empty:
      LSI R0, -1
      SMV AR0, R0
      MVS ES, R3
    fake_ret:
      RETI
      NOP
    `;
    fakeBiosGetch = assemble(source);
    if (!fakeBiosGetch.success) {
      throw new Error('fake BIOS getch does not assemble: ' +
                      fakeBiosGetch.errors.join('; '));
    }
  }
  for (const c of fakeBiosGetch.memoryChanges) sim.memory[c.address] = c.value & 0xFFFF;
  sim.memory[2] = 0xE000;
}
