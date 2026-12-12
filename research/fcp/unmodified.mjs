#!/usr/bin/env node
// Show how far FCP 1.4 gets on DeepForth with no preprocessing at all.
//
//   node research/fcp/unmodified.mjs FCP.F
//
// Two attempts, each in a fresh console:
//   1. the file byte for byte;
//   2. the same file with every character lower-cased, which is the least
//      invasive way to satisfy DeepForth's case-sensitive dictionary.
//
// Both stop early; the output is the line and the error that stopped them.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
const { bootConsole, source } = await import(path.join(ROOT, 'tests', 'dict-harness.js'));

const file = process.argv[2];
if (!file) {
  console.error('usage: node research/fcp/unmodified.mjs <FCP.F>');
  process.exit(2);
}
const raw = fs.readFileSync(file, 'utf8');

function load(text, label) {
  const ctx = bootConsole(source.bytes);
  const lines = text.split('\n');
  for (let n = 1; n <= lines.length; n++) {
    const line = lines[n - 1];
    if (!line.trim()) continue;
    const out = ctx.type(line, 30_000_000);
    if (/ Err\r?\n|uncaught exception|undefined word|stack underflow/i.test(out)) {
      console.log(`\n== ${label}`);
      console.log(`first failure: line ${n} of ${lines.length}`);
      console.log(`source: ${JSON.stringify(line)}`);
      console.log(`output: ${JSON.stringify(out.slice(0, 300))}`);
      return;
    }
  }
  console.log(`\n== ${label}\nloaded with no error`);
}

console.log(`${file}: ${raw.length} bytes, ${raw.split('\n').length} lines`);
load(raw, 'byte for byte, as shipped');
load(raw.toLowerCase(), 'lower-cased only');
