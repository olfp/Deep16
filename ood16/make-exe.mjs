#!/usr/bin/env node
// Package a linked ood16 program as a type-4 .EXE for the resident shell.
//
// The shell loads .EXE chunks into their target segments and far-calls
// entrySeg:entryOff with R10:R11 = shell return pair. Our linked program uses
// CS=0xC000 and DS=SS=0xD000, so a small entry shim:
//   - switches DS/SS to 0xD000, ES=0, SP=0x1800;
//   - saves R10/R11 in DS:0x1FE0/0x1FE1 (free gap between stack and statics);
//   - jumps to the linked ood16_entry (default 0x10).
// The main module's final HLT is replaced by a far return after restoring
// R10/R11 from the saved pair. Data goes to segment 0xD000 at its linker offsets
// (usually 0x2000 upward).
//
// Usage:
//   node ood16/make-exe.mjs linked.asm --out M2TEST.EXE
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
import { exeFile } from '../scripts/make_if_content.mjs';
import { makeIncludeResolver } from '../scripts/asm_source.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function assembler() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16Assembler'); } catch { /* not loaded */ }
  const file = path.join(ROOT, 'js', 'deep16_assembler.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: 'deep16_assembler.js' });
  return vm.runInThisContext('Deep16Assembler');
}

function preludeFor(dataSeg) {
  if ((dataSeg & 1) !== 0 || dataSeg < 0x2000 || dataSeg > 0xE000) {
    throw new Error(`invalid ood16 data segment 0x${dataSeg.toString(16)}`);
  }
  const half = ((dataSeg >> 1) & 0xffff).toString(16).padStart(4, '0');
  return `; ---- ood16 .EXE entry shim ----
.org 0
        LDI 0x${half}
        MOV R0, R0 << 1         ; DS = SS = 0x${dataSeg.toString(16).toUpperCase()}
        MVS DS, R0
        MVS SS, R0
        LDI 0
        MVS ES, R0
        LDI 0x1FE0
        MOV R2, R0
        ST R10, R2, 0           ; save shell return pair
        ST R11, R2, 1
        LDI 0x1800
        MOV R13, R0             ; ood16 stack top
        LDI ood16_entry
        MOV PC, R0
        NOP
`;
}

const RETURN_STUB = `; ood16 EXE return through the shell pair
        LDI 0x1FE0
        MOV R2, R0
        LD R10, R2, 0
        LD R11, R2, 1
        JML R10
        NOP`;
// make-exe replaces the first HLT with this many code words; link-asm uses
// the same count so its high-code-address recipe matches the packaged image.
export const EXE_RETURN_STUB_WORDS = RETURN_STUB
  .split('\n')
  .filter((line) => { const t = line.trim(); return t && !t.startsWith(';'); })
  .length;

// `dataNamespace` is the assembler address added to data offsets (0 keeps the
// traditional single 64 K namespace; the active-slot compiler gives code and
// DS independent 64 K spaces by placing data at dataNamespace + runtime offset).
export function buildExeFromLinkedAsm(source, {
  name = 'M2TEST.EXE', codeSeg = 0xC000, dataSeg = 0xD000, dataStart = 0x2000,
  dataNamespace = 0,
} = {}) {
  if (typeof source !== 'string' || !source.trim()) {
    throw new Error('make-exe needs linked ood16 assembly');
  }
  let replaced = false;
  const withReturn = source.replace(/^[ \t]*HLT[ \t]*$/m, () => {
    replaced = true;
    return RETURN_STUB;
  });
  if (!replaced) {
    throw new Error('linked assembly has no main HLT (compile the entry module with -m)');
  }
  const res = new (assembler())().assemble(preludeFor(dataSeg) + withReturn, {
    resolveInclude: makeIncludeResolver(ROOT),
  });
  if (!res.success) throw new Error('linked program does not assemble:\n' + res.errors.join('\n'));

  const dataAt = dataNamespace + dataStart;
  const codeLimit = dataNamespace > 0 ? dataNamespace : dataStart;
  let codeLo = Infinity, codeHi = -1, dataLo = Infinity, dataHi = -1;
  for (const c of res.memoryChanges) {
    if (c.address < dataAt) {
      if (c.address < codeLo) codeLo = c.address;
      if (c.address > codeHi) codeHi = c.address;
    } else {
      const runtime = c.address - dataNamespace;
      if (runtime < dataLo) dataLo = runtime;
      if (runtime > dataHi) dataHi = runtime;
    }
  }
  if (codeHi < 0) throw new Error(`linked program has no code below 0x${codeLimit.toString(16)}`);
  if (codeHi >= codeLimit) throw new Error(`linked code overlaps the data namespace at 0x${codeLimit.toString(16)}`);
  if (dataLo < dataStart) dataLo = dataStart;
  const code = new Uint16Array(codeHi - codeLo + 1).fill(0xFFFF);
  for (const c of res.memoryChanges) {
    if (c.address >= codeLo && c.address <= codeHi) code[c.address - codeLo] = c.value & 0xFFFF;
  }
  let data = Buffer.alloc(0);
  let dataBase = dataStart;
  if (dataHi >= 0) {
    dataBase = Math.min(dataLo, dataStart);
    data = new Uint16Array(dataHi - dataBase + 1).fill(0);
    for (const c of res.memoryChanges) {
      if (c.address >= dataAt) {
        const runtime = c.address - dataNamespace;
        if (runtime >= dataBase && runtime <= dataHi) data[runtime - dataBase] = c.value & 0xFFFF;
      }
    }
  }
  const chunks = [
    { segment: codeSeg, offset: 0, words: Array.from(code) },
  ];
  if (data.length) {
    chunks.push({ segment: dataSeg, offset: dataBase, words: Array.from(data) });
  }
  const bytes = exeFile({
    entrySeg: codeSeg,
    entryOff: 0,
    flags: 0,
    chunks,
  });
  return {
    name,
    bytes,
    entrySeg: codeSeg,
    entryOff: 0,
    dataSeg,
    codeBase: codeLo,
    codeWords: code.length,
    dataBase,
    dataWords: data.length,
    symbols: res.symbols,
  };
}

function argValue(name, fallback) {
  const i = process.argv.indexOf(name);
  if (i >= 0) return process.argv[i + 1] ?? fallback;
  const hit = process.argv.find((a) => a.startsWith(`${name}=`));
  return hit ? hit.slice(name.length + 1) : fallback;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const input = process.argv.slice(2).find((a, i, all) =>
    !a.startsWith('--') && all[i - 1] !== '--out' && all[i - 1] !== '--name');
  if (!input) {
    console.error('usage: node ood16/make-exe.mjs <linked.asm> --out <NAME.EXE> [--name NAME.EXE]');
    process.exit(2);
  }
  const name = String(argValue('--name', path.basename(argValue('--out', 'M2TEST.EXE'))));
  const out = path.resolve(argValue('--out', path.join(ROOT, 'ood16', name)));
  const built = buildExeFromLinkedAsm(fs.readFileSync(path.resolve(input), 'utf8'), { name });
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, built.bytes);
  console.log(`${name}: ${built.bytes.length} bytes, ` +
              `code 0x${built.codeWords.toString(16)} words at CS=0xC000, ` +
              `data 0x${built.dataWords.toString(16)} words at DS=0xD000:0x${built.dataBase.toString(16)}`);
  console.log(`  wrote ${path.relative(ROOT, out)}`);
}
