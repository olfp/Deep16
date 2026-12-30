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
// Symbolic `LDI Proc` calls are expanded the same way if the linked code label
// is above 0x7FFF.  `--halt-stub <words>` tells the linker that an EXE
// packager will replace the first HLT with a return stub of that many code
// words, so address expansion accounts for the final code layout.
// `--data-org <hex>` places the assembler namespace for data at that offset
// while keeping `.equ <Module>_D` as the runtime DS offset; the compiler uses
// it to give its separate CS/DS segments independent 64 K-word namespaces
// (`make-exe --dataStart/--dataNamespace` must match).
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
let dataOrg = 0;
let haltStub = 0;
const inputs = [];
for (let i = 1; i < args.length; i++) {
  if (args[i] === '--base') base = Number(args[++i]);
  else if (args[i] === '--data') dataBase = Number(args[++i]);
  else if (args[i] === '--data-org') dataOrg = Number(args[++i]);
  else if (args[i] === '--halt-stub') haltStub = Number(args[++i]);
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
  text += `\n.org ${hex(dataOrg + m.base)}\n; ---- ${m.file} data ----\n${m.data}\n`;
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

// Resolve code labels and expand any symbolic LDI target above 0x7FFF.
// Procedure calls are emitted as `LDI Proc`; once the compiler image grows
// past the 15-bit LDI range the linker builds the address in two words just
// like the high-data recipe.  Labels after an expansion move by one word, so
// repeat the address pass until no more LDI lines need expanding.
const parseAddr = (s) => {
  const t = s.trim();
  if (/^0x[0-9a-f]+$/i.test(t)) return Number.parseInt(t, 16);
  if (/^[0-9]+$/.test(t)) return Number.parseInt(t, 10);
  return Number.NaN;
};
const scanLabels = (src) => {
  const labels = new Map();
  let addr = 0;
  let haltSeen = false;
  for (const raw of src.split('\n')) {
    let line = raw.trim();
    if (!line || line.startsWith(';')) continue;
    const eq = /^\.equ\s+([A-Za-z_][A-Za-z0-9_]*)\s*,\s*(.+)$/i.exec(line);
    if (eq) {
      const v = parseAddr(eq[2]);
      if (Number.isFinite(v)) labels.set(eq[1], v);
      continue;
    }
    if (/^\.org\b/i.test(line)) {
      const v = parseAddr(line.slice(4));
      if (!Number.isFinite(v)) throw new Error(`bad .org in linked output: ${line}`);
      addr = v;
      continue;
    }
    const label = /^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$/.exec(line);
    if (label) {
      labels.set(label[1], addr);
      line = label[2].trim();
      if (!line || line.startsWith(';')) continue;
    }
    if (/^\.word\b/i.test(line)) {
      addr += line.slice(5).split(',').length;
      continue;
    }
    if (line.startsWith('.')) continue;
    if (!haltSeen && haltStub > 0 && /^HLT\b/i.test(line)) {
      haltSeen = true;
      addr += haltStub;
    } else {
      addr += 1;
    }
  }
  return labels;
};
const HI_LDI = /^(\s*)LDI\s+0x([0-9a-f]+)\s*;\s*@hi\s+([A-Za-z_][A-Za-z0-9_]*)\s*$/i;
const HI_MOV = /^(\s*)MOV R0, R0 << 1( \+ 1)?\s*;\s*@hi\s+([A-Za-z_][A-Za-z0-9_]*)\s*$/i;
for (let pass = 0; pass < 1000; pass++) {
  const labels = scanLabels(text);
  let changed = false;
  const lines = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const hiLdi = HI_LDI.exec(lines[i]);
    const hiMov = HI_MOV.exec(lines[i]);
    if (hiLdi || hiMov) {
      const name = hiLdi ? hiLdi[3] : hiMov[3];
      const value = labels.get(name);
      if (value === undefined || value <= 0x7FFF) continue;
      if (value > 0xFFFF) throw new Error(`linked code address out of 16-bit range: ${name} = 0x${value.toString(16)}`);
      const half = value >> 1;
      const odd = (value & 1) ? ' + 1' : '';
      const nextLdi = `${hiLdi ? hiLdi[1] : hiMov[1]}LDI 0x${half.toString(16)} ; @hi ${name}`;
      const nextMov = `${hiLdi ? hiLdi[1] : hiMov[1]}MOV R0, R0 << 1${odd} ; @hi ${name}`;
      if (hiLdi) {
        if (lines[i] !== nextLdi) { lines[i] = nextLdi; changed = true; }
        if (lines[i + 1] !== nextMov) {
          if (!HI_MOV.test(lines[i + 1] ?? '')) throw new Error(`missing high-LDI recipe tail for ${name}`);
          lines[i + 1] = nextMov; changed = true;
        }
        i++;
      } else {
        if (lines[i] !== nextMov) { lines[i] = nextMov; changed = true; }
      }
      continue;
    }
    const m = /^(\s*)LDI\s+([A-Za-z_][A-Za-z0-9_]*)(\s*;.*)?\s*$/.exec(lines[i]);
    if (!m) continue;
    const value = labels.get(m[2]);
    if (value === undefined || value <= 0x7FFF) continue;
    if (value > 0xFFFF) throw new Error(`linked code address out of 16-bit range: ${m[2]} = 0x${value.toString(16)}`);
    const half = value >> 1;
    const odd = (value & 1) ? ' + 1' : '';
    lines[i] = `${m[1]}LDI 0x${half.toString(16)} ; @hi ${m[2]}\n` +
               `${m[1]}MOV R0, R0 << 1${odd} ; @hi ${m[2]}`;
    changed = true;
  }
  if (!changed) break;
  text = lines.join('\n');
}
// Drop the internal high-LDI markers from the final listing.
text = text.split('\n').map((line) => {
  const l = HI_LDI.exec(line);
  if (l) return `${l[1]}LDI 0x${l[2]}`;
  const mv = HI_MOV.exec(line);
  if (mv) return `${mv[1]}MOV R0, R0 << 1${mv[2] ? ' + 1' : ''}`;
  return line;
}).join('\n');
fs.writeFileSync(out, text);
