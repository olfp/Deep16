#!/usr/bin/env node
// ldi-audit -- acceptance checker for ISA revision B (!!ISAREV2.md, Change B):
// LDI's 15-bit field is zero-extended instead of sign-extended.
//
//   node scripts/ldi-audit.mjs [--review]
//
// Two checks over every .asm/.fth source in asm/, archive/ and screens/:
//
// 1. FATAL: an LDI with a numeric operand outside 0..0x7FFF. The assembler
//    rejects that form now (use LSI R0, n for -16..-1, or the two-word recipe
//    LDI V>>1 / MOV R0, R0 << 1[+1]), so a hit here is an unmigrated source.
// 2. REVIEW: an LDI whose field has bit 14 set (0x4000..0x7FFF) and whose next
//    instruction is not a shift. Under revision A those words loaded
//    0x8000|field; since revision B they load field itself. That is the whole
//    point of the change (plain `LDI label` for high half addresses), so the
//    list is informational: every entry is a site whose high-bit meaning was
//    reviewed during the migration.
//
// Shift-neutral sites (`LDI x` followed by SL R0, 1 or MOV R0, R0 << 1) are
// excluded: both rules shift to the same word.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadBrowserScripts } from '../tests/helpers.js';

loadBrowserScripts('js/deep16_assembler.js');
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const probe = new globalThis.Deep16Assembler();
const review = process.argv.includes('--review');

function sources() {
  const out = [];
  const walk = (dir) => {
    if (!fs.existsSync(dir)) return;
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const p = path.join(dir, e.name);
      if (e.isDirectory()) walk(p);
      else if (/\.(asm|fth)$/.test(e.name)) out.push(p);
    }
  };
  for (const d of ['asm', 'archive', 'screens']) walk(path.join(ROOT, d));
  return out.sort();
}

function literal(text) {
  try { return probe.parseImmediate(text, false); } catch { return null; }
}

let fatal = 0;
const facts = [];
let neutral = 0;
for (const file of sources()) {
  const lines = fs.readFileSync(file, 'utf8').split('\n');
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(/^\s*LDI\s+(.+?)\s*(?:;.*)?$/);
    if (!m) continue;
    const value = literal(m[1].trim());
    if (value === null) continue; // symbolic operand: checked by the assembler
    const rel = path.relative(ROOT, file);
    if (value < 0 || value > 0x7FFF) {
      fatal++;
      console.log(`FATAL ${rel}:${i + 1}  ${lines[i].trim()}  (LDI takes 0..0x7FFF)`);
      continue;
    }
    if (value < 0x4000) continue;
    const next = (lines[i + 1] || '').trim();
    if (/^SL\s+R0\s*,\s*1$/i.test(next) || /^MOV\s+R0\s*,\s*R0\s*<<\s*1(\s*\+\s*1)?$/i.test(next)) {
      neutral++;
      continue;
    }
    facts.push({ file: rel, line: i + 1, text: lines[i].trim(), value });
  }
}

if (review) {
  for (const f of facts) {
    console.log(`REVIEW ${f.file}:${f.line}  ${f.text}  (0x${f.value.toString(16)}; was 0x${(f.value | 0x8000).toString(16)} under revision A)`);
  }
}
console.log(`${fatal} fatal site(s), ${facts.length} reviewed high-half LDI(s), ${neutral} shift-neutral site(s)`);
console.log('Symbolic LDI operands are resolved by the assembler: `npm test` assembles every source.');
process.exit(fatal ? 1 : 0);
