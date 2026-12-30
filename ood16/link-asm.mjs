// Link compiled ood16 modules into one image.
//
// OPV16 qualifies every label with its module name (Out_Char, ImportOutL3), so
// code links by concatenation. What is not concatenation is data and startup:
//
//   * each module names its static data through <Module>_D, and this linker
//     assigns the bases, so two modules no longer share DS offset 0;
//   * every non-entry module's body is called before the entry body runs,
//     because a library module's body is its initialisation;
//   * the heap starts after every module's statics.
//
// Static bases start at dataBase (default 0x2000).  Module code reaches a
// static cell through `LWI <Module>_D+offset`; when the resolved address is
// above the 15-bit LDI range (0x8000..0xFFFF), the linker expands that line to
// the two-instruction LDI/MOV recipe the ISA requires.  Low addresses keep the
// original one-word LWI so existing fixtures stay byte-identical.
//
//   node ood16/link-asm.mjs linked.asm Main.asm Library.asm
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const DATA_BEGIN = /^;\s*ood16 data begin\s*$([\s\S]*?)^;\s*ood16 data end\s*$/m;
const TRAP_STUB = fileURLToPath(new URL('./stubs/TrapStub.asm', import.meta.url));

const args = process.argv.slice(2);
if (args.length < 2) {
  console.error('usage: node ood16/link-asm.mjs <out.asm> <in.asm>...');
  process.exit(2);
}

// --base <hex> starts the code somewhere other than 0x10. The first 0x10 words
// stay reserved so a linked image never overlaps the segment-0 vector page.
// --data <hex> starts module statics somewhere other than 0x2000 (the active-
// slot compiler uses separate code/data segments and gives code room to grow).
const out = args[0];
let base = 0x10;
let dataBase = 0x2000;
const inputs = [];
for (let i = 1; i < args.length; i++) {
  if (args[i] === '--base') base = Number(args[++i]);
  else if (args[i] === '--data') dataBase = Number(args[++i]);
  else inputs.push(args[i]);
}
// Every ood16 image gets the callable runtime trap helper (Ood16_Trap).
if (!inputs.some((f) => path.resolve(f) === TRAP_STUB)) inputs.push(TRAP_STUB);
const modules = [];

for (const file of inputs) {
  const source = fs.readFileSync(file, 'utf8');
  // a hand-written stub has no module header: it has no data, no body and no
  // initialisation, it is only code to resolve references against
  const name = (source.match(/^;\s*ood16 module\s+(\S+)/m) ?? [])[1] ?? null;
  const cells = Number((source.match(/^;\s*ood16 datacells\s+(\d+)/m) ?? [])[1] ?? 0);
  const dataMatch = source.match(DATA_BEGIN);
  const data = dataMatch ? dataMatch[1].trim() : '';
  const code = source
    .replace(DATA_BEGIN, '')
    .split('\n')
    .filter((line) => !/^\s*\.org\b/i.test(line) && !/^;\s*ood16 (module|datacells)\b/.test(line))
    .join('\n')
    .trimEnd();
  modules.push({ file, name, stub: name === null, cells, data, code });
}

let cursor = dataBase;
for (const m of modules) {
  m.base = cursor;
  cursor += m.cells;
}
if (modules[0].stub) {
  console.error(`${modules[0].file}: the first input must be the entry module (it has a module header)`);
  process.exit(1);
}
const heap = cursor;
const hex = (n) => '0x' + n.toString(16);

let text = '';
for (const m of modules) {
  if (!m.stub) text += `.equ ${m.name}_D, ${hex(m.base)}\n`;
}
text += `.equ ood16_HEAP, ${hex(heap)}\n`;
text += `.equ ood16_entry, ${hex(base)}\n`;
text += `.org 0x${base.toString(16)}\n`;
text += "; the heap starts after every module's statics\n";
text += 'LWI ood16_HEAP\nMOV R11, R0\n';
for (const m of modules.slice(1)) {
  if (m.stub) continue;
  // LINK must sit immediately before the delayed JMP: LINK is MOV LR,PC,2 and
  // yields own+3, which is only the instruction after the slot when nothing
  // sits between them.
  text += `; initialise ${m.name}\nLDI ${m.name}_body\nMOV R4, R0\nLINK\nJMP R4\nNOP\n`;
}
for (const m of modules) text += `\n; ---- ${m.file} ----\n${m.code}\n`;
for (const m of modules) {
  if (!m.data) continue;
  text += `\n.org ${hex(m.base)}\n; ---- ${m.file} data ----\n${m.data}\n`;
}

// Resolve module-relative static addresses; expand LWI above 0x7FFF.
const moduleBases = new Map();
for (const m of modules) if (!m.stub) moduleBases.set(m.name, m.base);
const expandLwi = (line) => {
  const m = /^(\s*)LWI\s+([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)?)_D(?:\+(\d+))?\s*$/.exec(line);
  let value = null;
  let indent = '';
  if (m && moduleBases.has(m[2])) {
    indent = m[1];
    value = moduleBases.get(m[2]) + Number(m[3] ?? 0);
  } else {
    const h = /^(\s*)LWI\s+ood16_HEAP\s*$/.exec(line);
    if (h) { indent = h[1]; value = heap; }
  }
  if (value === null || value > 0x7FFF) {
    if (value === null) return line;
    if (value > 0xFFFF) throw new Error(`linked address out of 16-bit range: ${line}`);
    const half = value >> 1;
    const tail = (value & 1) ? 'MOV R0, R0 << 1 + 1' : 'MOV R0, R0 << 1';
    return `${indent}LDI 0x${half.toString(16)}\n${indent}${tail}`;
  }
  return line;
};
text = text.split('\n').map(expandLwi).join('\n');

fs.writeFileSync(out, text);
