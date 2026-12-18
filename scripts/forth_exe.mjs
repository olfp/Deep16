#!/usr/bin/env node
// scripts/forth_exe.mjs - build the FORTH.EXE active-slot application.
//
// FORTH.EXE is the full Forth environment as a normal application:
//   - code chunk at active segment 0x5000 (entry offset 0x0100),
//   - private data/dictionary chunks at active data segment 0x6000,
//   - high DS cells and relocated built-in headers included as chunks.
// The boot image no longer carries Forth; the shell EXE loader loads this file.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { makeIncludeResolver } from './asm_source.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const FORTH_CS = 0x5000;
export const FORTH_DS = 0x6000;
export const FORTH_ENTRY = 0x0100;
export const EXE_MAGIC = 0xd16e;
export const EXE_VERSION = 1;
export const EXE_HEADER = 7;

export function encodeExe({ entrySeg = FORTH_CS, entryOff = FORTH_ENTRY,
                            flags = 0, chunks = [] } = {}) {
  const body = [];
  for (const chunk of chunks) {
    const words = Array.from(chunk.words ?? [], (w) => w & 0xffff);
    body.push(chunk.segment & 0xffff, (chunk.offset ?? 0) & 0xffff, words.length & 0xffff,
              ...words);
  }
  const checksum = body.reduce((sum, w) => (sum + (w & 0xffff)) & 0xffff, 0);
  const cells = [EXE_MAGIC, EXE_VERSION, flags & 0xffff, checksum,
                 entrySeg & 0xffff, entryOff & 0xffff, chunks.length & 0xffff, ...body];
  const buf = Buffer.alloc(cells.length * 2);
  cells.forEach((w, i) => buf.writeUInt16LE(w & 0xffff, i * 2));
  return buf;
}

function loadAssembler() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16Assembler'); } catch { /* not yet */ }
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_assembler.js'), 'utf8'));
  return vm.runInThisContext('Deep16Assembler');
}
function loadLinker() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16Linker'); } catch { /* not yet */ }
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_linker.js'), 'utf8'));
  return vm.runInThisContext('Deep16Linker');
}
function loadImageBuilder() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16D16DImage'); } catch { /* not yet */ }
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, 'js', 'deep16_d16d_image.js'), 'utf8'));
  return vm.runInThisContext('Deep16D16DImage');
}

let cache = null;
export function buildForthExe({ force = false } = {}) {
  if (cache && !force) return cache;
  const A = loadAssembler();
  const L = loadLinker();
  const Image = loadImageBuilder();
  const kernel = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
  const softfloat = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
  const forthFloat = fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8');
  const bdosBlock = fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8');
  const illBlock = fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8');
  const bios = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
  const abi = fs.readFileSync(path.join(ROOT, 'asm', 'forth_abi.inc'), 'utf8');
  const defines = {
    CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1, D16BOARD: 1,
    FORTH_APP: 1, FPU_KERNEL: 1, FPU_WORDS: 1, SYS_RELATIVE: 1,
  };
  const chapters = [
    L.flat({ id: 'flat', sources: [kernel, forthFloat] }),
    { id: 'bios', seg: 0x3000, base: 0, relative: true, sources: [bios] },
    { id: 'sys', seg: 0x3000, base: 0, relative: true, sources: [illBlock, softfloat] },
    { id: 'bdos', seg: 0x4000, base: 0, relative: true, sources: [bdosBlock] },
  ];
  const imports = {
    sys: ['bios_div16_call', 'bios_sdiv32', 'ill_pc_save_bios'],
    flat: ['i2f', 'u2f', 'f2i', 'fpu_app_i2f_ret', 'fpu_app_f2i_ret'],
  };
  const linked = new L(A).link({
    chapters, defines, window: 0x7000, fill: 0xFFFF, flatChapter: 'flat', imports,
    resolveInclude: makeIncludeResolver(ROOT),
  });
  const res = linked.flatView.result;
  if (!linked.flatView.success || !res.success) {
    throw new Error('FORTH.EXE does not assemble: ' +
      (linked.flatView.errors.join('; ') || res.errors.join('; ')));
  }
  const words = Array.from(linked.flatView.words, (w) => w & 0xffff);
  const sym = linked.symbols;
  const relocated = Image.relocateHeaders(words, { ...res, symbols: sym });
  const build = crypto.createHash('sha256')
    .update(kernel).update(forthFloat).update(abi)
    .digest('hex').slice(0, 16);
  if (sym.image_build_id !== undefined) {
    const id = parseInt(build.slice(0, 8), 16);
    words[sym.image_build_id] = id & 0xffff;
    words[sym.image_build_id + 1] = (id >>> 16) & 0xffff;
  }
  const dictFree = sym.dict_free;
  const chunks = [
    { segment: FORTH_CS, offset: 0, words: words.slice(0, 0x7000) },
    { segment: FORTH_DS, offset: 0x3000, words: words.slice(0x3000, dictFree) },
    ...relocated.headerRanges.map((r) => ({
      segment: FORTH_DS, offset: r.dst,
      words: words.slice(r.src, r.src + r.len),
    })),
  ];
  const bytes = encodeExe({ entrySeg: FORTH_CS, entryOff: FORTH_ENTRY, chunks });
  cache = {
    bytes, words, symbols: sym, dictFree, build, chunks,
    headerRanges: relocated.headerRanges, headerMap: relocated.headerMap,
    dictLimit: relocated.dictLimit,
  };
  return cache;
}

export function forthExeFile() {
  return buildForthExe().bytes;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const f = buildForthExe();
  console.log(`FORTH.EXE: ${f.bytes.length} bytes, build ${f.build}, chunks ${f.chunks.length}, dict_free 0x${f.dictFree.toString(16)}`);
  for (const c of f.chunks) console.log(`  seg 0x${c.segment.toString(16)} off 0x${c.offset.toString(16)} words ${c.words.length}`);
}
