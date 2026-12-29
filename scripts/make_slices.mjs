#!/usr/bin/env node
// scripts/make_slices.mjs - build the config-flash slice image.
//
// A slice is one 4 KB sector (2048 cells): 8 header cells, 2040 payload cells.
// Slice 0 is the master directory; the source objects follow. The image is
// written at 0x200000 by `npm run flash:tile` (the upper, unprotected half of
// the P25Q32U).
//
//   node scripts/make_slices.mjs                 # artifacts/image/slices.bin
//   node scripts/make_slices.mjs --out=FILE
//   node scripts/make_slices.mjs --with-pole     # local developer image
//
// Pole is omitted by default: it is developer-only and not part of the
// verified release. The sources and unit tests stay in the repo.
//
// Header word 0: bit15 WP, bits14:12 magic 5, bits11:8 flags/rate, bits7:0
// type. Bit 7 of the type marks a continuation slice: the low seven bits are
// the real type and the name repeats the first slice's. Cell 1 link (0xFFFF
// none), cells 2..7 name (12 chars, 2/cell, low byte first), payload from
// cell 8. A directory entry is 8 cells: word0 type (flags bits11:8), word1
// first slice, cells 2..7 name.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import crypto from 'node:crypto';
import { execSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { buildPacman, buildFlappy, buildFrogger, buildPole, buildPoleBench, buildEditor, buildTed } from './make_showcase.mjs';
import { buildSamples } from './make_samples.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const SLICE_WORDS = 2048;
export const SLICE_BYTES = 4096;
export const SLICE_PAYLOAD = 2040;
export const SCREEN_BASE = 0x0A0000;       // byte address of slice 0
export const BF_SLOTS = 64;               // BF pool: slices 0..63
export const MAGIC = 5;

export const TYPES = {
  EMPTY: 0x00, TEST: 0x01, SPRITE: 0x02, TEXT: 0x03, BINARY: 0x04,
  PCM: 0x05, FONT: 0x06, DIRECTORY: 0x07, PACKED: 0x08, RLL: 0x09,
  ULAW: 0x0A, CHUNK: 0x0B, SCREEN: 0x0C, SYSTEM: 0x0D, DICT: 0x0E,
  HEAP: 0x0F,
};

// A HEAP chain stores a fixed-address copy of the Lila heap after the library
// prelude has been compiled.  The metadata is taller than a DICT snapshot:
// baseline/end, the heap bookkeeping cells, the session block addresses, the
// image build id and two data sums.
export const HEAP_META = 18;

// Header word 0 and a directory entry word 0 both carry a four-bit flags
// field in bits 11:8.  Bit 0 marks a runnable app; bit 1 is the game flag the
// boot games menu scans for.  Both bits are set on a game so existing app
// users keep working.
export const FLAG_APP = 0x1;
export const FLAG_GAME = 0x2;
export const GAME_NAMES = new Set(['flappy', 'frogger', 'pacman']);

function loadAssembler() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16Assembler'); } catch { /* not yet */ }
  const file = path.join(ROOT, 'js', 'deep16_assembler.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: 'deep16_assembler.js' });
  return vm.runInThisContext('Deep16Assembler');
}

let shellBinaryCache = null;
function buildShellWords() {
  if (shellBinaryCache) return shellBinaryCache;
  const source = fs.readFileSync(path.join(ROOT, 'asm', 'shell.asm'), 'utf8');
  const asm = new (loadAssembler())().assemble(source, {
    defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1, D16BOARD: 1 },
  });
  if (!asm.success) throw new Error('asm/shell.asm: ' + asm.errors.join('; '));
  const words = asm.memoryChanges.map((c) => [c.address, c.value & 0xffff])
    .sort((a, b) => a[0] - b[0]);
  const size = words.reduce((m, [a]) => Math.max(m, a), 0) + 1;
  shellBinaryCache = { words, size };
  return shellBinaryCache;
}

function packName(name = '') {
  const cells = new Uint16Array(6);
  const s = name.slice(0, 12);
  for (let i = 0; i < s.length; i++)
    cells[i >> 1] |= (s.charCodeAt(i) & 0xff) << ((i & 1) * 8);
  return cells;
}

function header({ type, flags = 0, wp = false, link = 0xffff, name = '' }) {
  const cells = new Uint16Array(8);
  cells[0] = (wp ? 0x8000 : 0) | (MAGIC << 12) | ((flags & 0xf) << 8) | (type & 0xff);
  cells[1] = link & 0xffff;
  cells.set(packName(name), 2);
  return cells;
}

function entry({ type, flags = 0, first = 0xffff, name = '' }) {
  const cells = new Uint16Array(8);
  cells[0] = ((flags & 0xf) << 8) | (type & 0xff);
  cells[1] = first & 0xffff;
  cells.set(packName(name), 2);
  return cells;
}

// The loader interprets a line at a time and `evaluate` takes at most 128
// characters, so a longer line cannot be loaded at all. Catch it here rather
// than on the board.
const MAX_LINE = 128;

// The LILA compiler carries a lot of hand-written commentary that the device
// does not need. Drop whole-line comments and blank lines for that source only;
// the repo keeps the full file. This removes loader/evaluate work from the
// largest module without changing any token.
function stripComments(text) {
  return text.split('\n')
    .filter((line) => {
      const t = line.trim();
      return t !== '' && !t.startsWith('\\');
    })
    .join('\n') + '\n';
}

// Drop parenthesis comments `( ... )` outside strings and backslash comments.
// The tokenizer ignores them, so packing them into the slice budget only
// spends space that the boot image doesn't need. A comment without a closing
// `)` on its line ends the line, matching the kernel's `paren_scan`.
function stripParenComments(text) {
  return text.split('\n').map((line) => {
    let out = '';
    let quoted = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line[i];
      if (quoted) {
        out += ch;
        if (ch === '"') quoted = false;
        continue;
      }
      if (ch === '"') { quoted = true; out += ch; continue; }
      if (ch === '\\') { out += line.slice(i); break; }
      if (ch === '(') {
        const close = line.indexOf(')', i + 1);
        if (close < 0) break;
        out += ' ';
        i = close;
        continue;
      }
      out += ch;
    }
    return out;
  }).join('\n');
}

// Conservative whitespace packer for the boot-layer Forth sources: keep the
// token stream and string literals intact, trim indentation and pack lines up
// to 127 characters so the 64-slice BF budget is not spent on whitespace.
function packSource(text) {
  const lines = stripComments(text).split('\n').map((l) => l.trim()).filter(Boolean)
    .map((line) => {
      let out = '';
      let quoted = false;
      for (let i = 0; i < line.length; i++) {
        const ch = line[i];
        if (ch === '"') quoted = !quoted;
        if (!quoted && ch === ' ' && out.endsWith(' ')) continue;
        out += ch;
      }
      return out;
    });
  const out = [];
  let cur = '';
  for (const l of lines) {
    if (l.includes('\\')) {
      if (cur) { out.push(cur); cur = ''; }
      out.push(l);
    } else if (!cur) cur = l;
    else if (cur.length + 1 + l.length <= 127) cur += ' ' + l;
    else { out.push(cur); cur = l; }
  }
  if (cur) out.push(cur);
  return out.join('\n') + '\n';
}

// The cuts between the slices of a text source. A slice holds 2040
// characters and the cut falls on a line boundary: the loader reads one slice
// at a time and interprets a line at a time, so a line that straddled a cut
// would be split in two.
function sourceCuts(text) {
  const cuts = [];
  let pos = 0;
  while (pos < text.length) {
    let end = Math.min(pos + SLICE_PAYLOAD, text.length);
    if (end < text.length) {
      const nl = text.lastIndexOf('\n', end - 1);
      if (nl >= pos) end = nl + 1;
    }
    cuts.push([pos, end]);
    pos = end;
  }
  return cuts;
}

function dictChain(meta, data, firstIndex, name, type = TYPES.DICT) {
  const firstCount = Math.min(SLICE_PAYLOAD - 18, data.length);
  const count = 1 + Math.ceil(Math.max(0, data.length - firstCount) / SLICE_PAYLOAD);
  const out = [];
  let at = 0;
  for (let i = 0; i < count; i++) {
    const words = new Uint16Array(SLICE_WORDS);
    const h = header({
      type: i === 0 ? type : (type | 0x80),
      link: i === count - 1 ? 0xffff : firstIndex + i + 1,
      name,
    });
    words.set(h, 0);
    if (i === 0) {
      for (let j = 0; j < 18; j++) words[8 + j] = meta[j] & 0xffff;
      const n = firstCount;
      for (let j = 0; j < n; j++) words[8 + 18 + j] = data[j] & 0xffff;
      at = n;
    } else {
      const n = Math.min(SLICE_PAYLOAD, data.length - at);
      for (let j = 0; j < n; j++) words[8 + j] = data[at + j] & 0xffff;
      at += n;
    }
    out.push(words);
  }
  return out;
}

// Build a HEAP chain: 18 metadata cells, then raw heap cells.  It has the
// same payload geometry as a DICT chain; only the type differs.
function heapChain(meta, data, firstIndex, name, lens = []) {
  const firstCount = Math.min(SLICE_PAYLOAD - 18 - lens.length, data.length);
  const count = 1 + Math.ceil(Math.max(0, data.length - firstCount) / SLICE_PAYLOAD);
  const out = [];
  let at = 0;
  for (let i = 0; i < count; i++) {
    const words = new Uint16Array(SLICE_WORDS);
    const h = header({
      type: i === 0 ? TYPES.HEAP : (TYPES.HEAP | 0x80),
      link: i === count - 1 ? 0xffff : firstIndex + i + 1,
      name,
    });
    words.set(h, 0);
    if (i === 0) {
      for (let j = 0; j < 18; j++) words[8 + j] = meta[j] & 0xffff;
      for (let j = 0; j < lens.length; j++) words[8 + 18 + j] = lens[j] & 0xffff;
      const n = firstCount;
      for (let j = 0; j < n; j++) words[8 + 18 + lens.length + j] = data[j] & 0xffff;
      at = n;
    } else {
      const n = Math.min(SLICE_PAYLOAD, data.length - at);
      for (let j = 0; j < n; j++) words[8 + j] = data[at + j] & 0xffff;
      at += n;
    }
    out.push(words);
  }
  return out;
}

// Split a text source into 2040-char slices, LF-padded. The first slice is a
// TEXT source; continuations carry TEXT | 0x80 and the same name, linked.
function sourceSlices(text, firstIndex, baseName) {
  const lines = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].length > MAX_LINE) {
      throw new Error(`${baseName}: line ${i + 1} is ${lines[i].length} characters, `
        + `past the ${MAX_LINE} the loader reads per line`);
    }
  }
  const cuts = sourceCuts(text);
  const count = Math.max(1, cuts.length);
  const out = [];
  for (let i = 0; i < count; i++) {
    const words = new Uint16Array(SLICE_WORDS);
    const h = header({
      type: i === 0 ? TYPES.TEXT : (TYPES.TEXT | 0x80),
      link: i === count - 1 ? 0xffff : firstIndex + i + 1,
      name: baseName,
    });
    words.set(h, 0);
    const [from, to] = cuts[i] ?? [0, 0];
    for (let j = 0; j < SLICE_PAYLOAD; j++) {
      const at = from + j;
      words[8 + j] = at < to ? (text.charCodeAt(at) & 0xff) : 10;
    }
    out.push(words);
  }
  return out;
}

// Type-4 binary slices: payload cell 0 = magic 'D16B', 1 = version, 2 = entry
// offset, 3 = word count, 4 = load segment, then the words. Continuations
// carry BINARY|0x80 and the same name, so a game may span any number of
// 4KB slices.
export const BINARY_MAGIC = 0xd16b;
export const BINARY_VERSION = 1;

function denseWords(sparse) {
  const max = sparse.reduce((m, [a]) => Math.max(m, a), -1);
  const dense = new Array(Math.max(0, max + 1)).fill(0xffff);
  for (const [a, v] of sparse) dense[a] = v & 0xffff;
  return dense;
}

function binarySlices(sparse, firstIndex, baseName, entryOffset = 0,
                      segment = 0x2000, flags = 0, wp = false,
                      type = TYPES.BINARY) {
  const dense = denseWords(sparse);
  const payload = [BINARY_MAGIC, BINARY_VERSION, entryOffset, dense.length,
                   segment & 0xffff, ...dense];
  const count = Math.max(1, Math.ceil(payload.length / SLICE_PAYLOAD));
  const out = [];
  for (let i = 0; i < count; i++) {
    const words = new Uint16Array(SLICE_WORDS);
    words.set(header({
      type: i === 0 ? type : (type | 0x80),
      flags,
      wp: i === 0 && wp,
      link: i === count - 1 ? 0xffff : firstIndex + i + 1,
      name: baseName,
    }), 0);
    for (let j = 0; j < SLICE_PAYLOAD; j++) {
      const at = i * SLICE_PAYLOAD + j;
      words[8 + j] = at < payload.length ? payload[at] : 0xffff;
    }
    out.push(words);
  }
  return out;
}

// μ-law samples: one byte per sample, packed two per cell, 0xFF silence pad.
function sampleSlices(bytes, firstIndex, baseName, rateCode) {
  const payload = [];
  for (let i = 0; i < bytes.length; i += 2) {
    payload.push(bytes[i] | ((i + 1 < bytes.length ? bytes[i + 1] : 0xff) << 8));
  }
  const count = Math.max(1, Math.ceil(payload.length / SLICE_PAYLOAD));
  const out = [];
  for (let i = 0; i < count; i++) {
    const words = new Uint16Array(SLICE_WORDS);
    words.set(header({
      type: i === 0 ? TYPES.ULAW : (TYPES.ULAW | 0x80),
      flags: i === 0 ? rateCode : 0,
      link: i === count - 1 ? 0xffff : firstIndex + i + 1,
      name: baseName,
    }), 0);
    for (let j = 0; j < SLICE_PAYLOAD; j++) {
      const at = i * SLICE_PAYLOAD + j;
      words[8 + j] = at < payload.length ? payload[at] : 0xffff;
    }
    out.push(words);
  }
  return out;
}

function directory(entries) {
  const words = new Uint16Array(SLICE_WORDS);
  words.set(header({ type: TYPES.DIRECTORY, wp: true, name: 'master' }), 0);
  for (let i = 0; i < 255; i++) {
    const e = entries[i] || entry({ type: 0xff, first: 0xffff });
    words.set(e, 8 + i * 8);
  }
  return words;
}

export function buildSlices(options = {}) {
  // Pole is developer-only, so the shipped image leaves it out by default;
  // pass --with-pole or includePole:true for a local build.
  const includePole = options.includePole === true;
  const read = (f) => fs.readFileSync(path.join(ROOT, f), 'utf8');
  const readIf = (f) => { try { return fs.readFileSync(path.join(ROOT, f), 'utf8'); } catch { return ''; } };
  const startHead = read('forth/start.fth');
  const startTail = read('forth/start-tail.fth');
  const essentialsRaw = read('screens/flash/essentials.fth');
  const utilities = packSource(read('screens/flash/utilities.fth'));
  const bx = read('screens/flash/bx.fth');
  const buildStamp = (() => {
    if (process.env.SLICES_BUILD_ID) return process.env.SLICES_BUILD_ID;
    const contentFiles = [
      'forth/start.fth',
      'forth/start-tail.fth',
      'screens/flash/essentials.fth',
      'screens/flash/utilities.fth',
      'screens/flash/bx.fth',
      'screens/flash/graphics.fth',
      'screens/flash/audio.fth',
      'screens/flash/games.fth',
      'screens/flash/sd-base.fth',
      'screens/flash/shell.fth',
      'screens/flash/shellui.fth',
      'screens/flash/sd-expansion.fth',
      'screens/flash/sd-inc.fth',
      'screens/flash/dev.fth',
      'screens/flash/lilasd.fth',
      'screens/flash/hello.fth',
      'screens/flash/dict.fth',
      'screens/flash/asm.fth',
      'screens/flash/chess.fth',
      'screens/flash/chessui.fth',
      'assets/chess/chessui-art.bin',
      'lila/native/lila-native.fth',
      'asm/bdos_block.asm',
      'asm/ted.asm',
      'asm/shell.asm',
    ];
    const buildFiles = [
      'scripts/make_slices.mjs',
      'scripts/make_showcase.mjs',
      'scripts/make_samples.mjs',
      'scripts/make_chessui_bin.mjs',
      'scripts/make_if_content.mjs',
    ];
    const inputFiles = [...contentFiles, ...buildFiles];
    const hash = crypto.createHash('sha1');
    for (const f of inputFiles) hash.update(readIf(f));
    const digest = hash.digest('hex').slice(0, 8);
    let d = new Date();
    try {
      const files = contentFiles.map((f) => `"${f}"`).join(' ');
      const ct = execSync(`git log -1 --format=%ct -- ${files}`, { cwd: ROOT, encoding: 'utf8' }).trim();
      if (ct) d = new Date(Number(ct) * 1000);
    } catch {}
    const pad = (n) => String(n).padStart(2, '0');
    // UTC so the stamp is the same on every machine that builds the image.
    const stamp = `${String(d.getUTCFullYear()).slice(-2)}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}-${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}`;
    return `${stamp} ${digest}`;
  })();
  const graphics = read('screens/flash/graphics.fth');
  const audio = read('screens/flash/audio.fth');
  const games = packSource(read('screens/flash/games.fth'));
  const sdBase = read('screens/flash/sd-base.fth');
  const shell = packSource(read('screens/flash/shell.fth'));
  const shellUi = read('screens/flash/shellui.fth');
  const base = packSource(stripParenComments(essentialsRaw + '\n' + sdBase))
    + `: build-id ." slices ${buildStamp}" cr ;\n`;
  const sdExpansion = read('screens/flash/sd-expansion.fth');
  const sdInc = read('screens/flash/sd-inc.fth');
  const dev = read('screens/flash/dev.fth');
  const lilasd = read('screens/flash/lilasd.fth');
  const hello = read('screens/flash/hello.fth');
  // The on-device LILA compiler. It is long enough to need eight TEXT
  // slices; a packed source (type 8) would halve that, but the packed
  // loader is one slice at a time - see lila/LILANATIVE.md.
  const lila = stripComments(read('lila/native/lila-native.fth'));
  const lilaLib = read('lila/native/lila-lib.lila');
  const asmSource = read('screens/flash/asm.fth');
  const chess = read('screens/flash/chess.fth');
  const chessUi = read('screens/flash/chessui.fth');
  const dictSource = stripComments(read('screens/flash/dict.fth'));
  const dictDefs = dictSource.slice(0, dictSource.indexOf('marker snapshot-marker'));
  if (!dictDefs) throw new Error('dict.fth: the snapshot marker is missing');
  const startMode = Number.isInteger(options.startMode) ? options.startMode : 1;
  const start = packSource(stripParenComments(
    startHead.replace(/^\d+ constant start-mode/m,
                      `${startMode} constant start-mode`)
    + dictDefs + bx + startTail));
  if (!start.startsWith(`${startMode} constant start-mode`)) {
    throw new Error('forth/start.fth: the start-mode line is missing');
  }

  const startFirst = 1;
  const startSlices = sourceSlices(start, startFirst, 'start');
  // The full BDOS chapter follows start directly. It is a SYSTEM object, not a
  // runnable app; bd loads it over the read-slice core.
  const bdosAsm = new (loadAssembler())().assemble(read('asm/bdos_block.asm'), {
    defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1, D16BOARD: 1 },
  });
  if (!bdosAsm.success) throw new Error('bdos_block.asm: ' + bdosAsm.errors.join('; '));
  const bdosWords = bdosAsm.memoryChanges.map((c) => [c.address, c.value & 0xffff])
    .sort((a, b) => a[0] - b[0]);
  const bdosSize = bdosWords.reduce((m, [a]) => Math.max(m, a), 0) + 1;
  const bdosFirst = startFirst + startSlices.length;
  const bdosSlices = binarySlices(bdosWords, bdosFirst, 'bdos', 0, 0x4000, 1,
                                  true, TYPES.SYSTEM);
  // Boot-required slices first: start (with the dict loader and bx helpers),
  // bdos, boot-dict and base. Then the games group, then the optional modules
  // and DICT deltas.
  const extraDicts = options.dicts ?? [];
  const bootDicts = extraDicts.filter((d) => d.name === 'boot-dict');
  const restDicts = extraDicts.filter((d) => d.name !== 'boot-dict');
  const dictChains = (dicts, first) => {
    let at = first;
    const slices = [];
    const entries = [];
    const built = [];
    for (const d of dicts) {
      const arr = dictChain(d.meta, d.data, at, d.name);
      slices.push(...arr);
      entries.push(entry({ type: TYPES.DICT, first: at, name: d.name }));
      built.push({
        name: d.name,
        first: at,
        count: arr.length,
        words: d.data.length,
        start: d.meta[5],
        end: d.meta[6],
        build: (d.meta[12] << 16) | d.meta[11],
        check: [d.meta[15], d.meta[16]],
      });
      at += arr.length;
    }
    return { slices, entries, built, next: at };
  };

  const withContent = options.content !== false;
  const gameFlag = (name) => FLAG_APP | (GAME_NAMES.has(name) ? FLAG_GAME : 0);
  const boot = dictChains(bootDicts, bdosFirst + bdosSlices.length);
  const baseFirst = boot.next;
  const baseSlices = sourceSlices(base, baseFirst, 'base');

  // System slices first: base, the module dicts and the heap. The content
  // group follows, so `content: false` is a truncation of the tail.
  const restFirst = baseFirst + baseSlices.length;
  const rest = dictChains(restDicts, restFirst);
  const heapFirst = rest.next;
  let heapSlices = [];
  if (options.libheap) {
    heapSlices = heapChain(options.libheap.meta, options.libheap.data, heapFirst,
                           'lila-heap', options.libheap.lens ?? []);
  }
  const shellBinary = buildShellWords();
  const shellBinFirst = heapFirst + heapSlices.length;
  const shellBinSlices = binarySlices(shellBinary.words, shellBinFirst, 'shbin',
                                     0, 0x9000, 0, true);
  const contentFirst = shellBinFirst + shellBinSlices.length;

  // Content payloads are built even when the BF image leaves them off: the
  // IF volume needs the same app, sample and source bytes.
  const ted = buildTed();
  const flappy = buildFlappy();
  const frogger = buildFrogger();
  const pac = buildPacman();
  const samples = buildSamples();
  const ping = samples.ping;
  const swoosh = samples.swoosh;
  const snakeSimple = read('screens/flash/snake-simple.fth');
  const snakePretty = read('screens/flash/snake-pretty.fth');
  const snakeFull = read('screens/flash/snake-full.fth');
  const snakeArt = read('screens/flash/snake-art.fth');

  const firsts = {};
  let contentSlices = [];
  let pole = null;
  let poleBench = null;
  const extra = options.extra ?? [];
  const extraEntries = [];
  const extraInfo = {};
  if (withContent) {
    let at = contentFirst;
    const addSource = (name, text) => {
      const sl = sourceSlices(text, at, name);
      firsts[name] = { first: at, count: sl.length };
      contentSlices.push(...sl);
      at += sl.length;
    };
    const addApp = (name, obj, segment, flags) => {
      const sl = binarySlices(obj.words, at, name, 0, segment, flags);
      firsts[name] = { first: at, count: sl.length };
      contentSlices.push(...sl);
      at += sl.length;
    };
    addApp('ted', ted, ted.seg, FLAG_APP);
    addSource('games', games);
    addApp('flappy', flappy, flappy.seg, gameFlag('flappy'));
    addApp('frogger', frogger, frogger.seg, gameFlag('frogger'));
    addApp('pacman', pac, 0x5000, gameFlag('pacman'));
    if (includePole) {
      pole = buildPole();
      addApp('pole', pole, pole.seg, 1);
    }
    addSource('utilities', utilities);
    addSource('graphics', graphics);
    addSource('audio', audio);
    addSource('sd-expansion', sdExpansion);
    addSource('sd-inc', sdInc);
    addSource('dev', dev);
    addSource('shell', shell);
    addSource('lilasd', lilasd);
    addSource('hello', hello);
    firsts.ping = { first: at, count: sampleSlices(ping.bytes, at, ping.name, ping.rate).length };
    contentSlices.push(...sampleSlices(ping.bytes, firsts.ping.first, ping.name, ping.rate));
    at += firsts.ping.count;
    firsts.swoosh = { first: at, count: sampleSlices(swoosh.bytes, at, swoosh.name, swoosh.rate).length };
    contentSlices.push(...sampleSlices(swoosh.bytes, firsts.swoosh.first, swoosh.name, swoosh.rate));
    at += firsts.swoosh.count;
    // The snake sources are IF text only: they are not part of the BF image.
    addSource('lila', lila);
    if (includePole) {
      poleBench = buildPoleBench();
      addApp('polebench', poleBench, poleBench.seg, 1);
    }
    addSource('lila-lib', lilaLib);
    addSource('asm', asmSource);
    addSource('chess', chess);
    addSource('chessui', chessUi);
    for (const o of extra) {
      addSource(o.name, o.source);
      extraInfo[o.name] = { ...firsts[o.name], chars: o.source.length };
      extraEntries.push(entry({ type: TYPES.TEXT, first: firsts[o.name].first, name: o.name }));
    }
  }

  const dictBuilt = [...boot.built, ...rest.built];
  const contentEntries = withContent ? [
    entry({ type: TYPES.BINARY, flags: FLAG_APP, first: firsts.ted.first, name: 'ted' }),
    entry({ type: TYPES.TEXT, first: firsts.games.first, name: 'games' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('flappy'), first: firsts.flappy.first, name: 'flappy' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('frogger'), first: firsts.frogger.first, name: 'frogger' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('pacman'), first: firsts.pacman.first, name: 'pacman' }),
    ...(includePole ? [entry({ type: TYPES.BINARY, flags: 1, first: firsts.pole.first, name: 'pole' })] : []),
    entry({ type: TYPES.TEXT, first: firsts.utilities.first, name: 'utilities' }),
    entry({ type: TYPES.TEXT, first: firsts.graphics.first, name: 'graphics' }),
    entry({ type: TYPES.TEXT, first: firsts.audio.first, name: 'audio' }),
    entry({ type: TYPES.TEXT, first: firsts['sd-expansion'].first, name: 'sd-expansion' }),
    entry({ type: TYPES.TEXT, first: firsts['sd-inc'].first, name: 'sd-inc' }),
    entry({ type: TYPES.TEXT, first: firsts.dev.first, name: 'dev' }),
    entry({ type: TYPES.TEXT, first: firsts.shell.first, name: 'shell' }),
    entry({ type: TYPES.TEXT, first: firsts.lilasd.first, name: 'lilasd' }),
    entry({ type: TYPES.TEXT, first: firsts.hello.first, name: 'hello' }),
    entry({ type: TYPES.ULAW, flags: ping.rate, first: firsts.ping.first, name: ping.name }),
    entry({ type: TYPES.ULAW, flags: swoosh.rate, first: firsts.swoosh.first, name: swoosh.name }),
    entry({ type: TYPES.TEXT, first: firsts.lila.first, name: 'lila' }),
    ...(includePole ? [entry({ type: TYPES.BINARY, flags: 1, first: firsts.polebench.first, name: 'polebench' })] : []),
    entry({ type: TYPES.TEXT, first: firsts['lila-lib'].first, name: 'lila-lib' }),
    entry({ type: TYPES.TEXT, first: firsts.asm.first, name: 'asm' }),
    entry({ type: TYPES.TEXT, first: firsts.chess.first, name: 'chess' }),
    entry({ type: TYPES.TEXT, first: firsts.chessui.first, name: 'chessui' }),
    ...extraEntries,
  ] : [];
  const slices = [directory([
    entry({ type: TYPES.TEXT, first: startFirst, name: 'start' }),
    entry({ type: TYPES.SYSTEM, flags: 1, first: bdosFirst, name: 'bdos' }),
    ...boot.entries,
    entry({ type: TYPES.TEXT, first: baseFirst, name: 'base' }),
    ...rest.entries,
    ...(heapSlices.length ? [entry({ type: TYPES.HEAP, first: heapFirst, name: 'lila-heap' })] : []),
    entry({ type: TYPES.BINARY, flags: 0, first: shellBinFirst, name: 'shbin' }),
    ...contentEntries,
  ]), ...startSlices, ...bdosSlices, ...boot.slices, ...baseSlices, ...rest.slices,
     ...heapSlices, ...shellBinSlices, ...contentSlices];
  if (!withContent && slices.length > 64) {
    throw new Error(`the BF image is ${slices.length} slices; the final layout holds 64`);
  }
  const words = new Uint16Array(slices.length * SLICE_WORDS);
  slices.forEach((w, i) => words.set(w, i * SLICE_WORDS));
  // Phase 3: every BF slice except the start chain carries the WP bit.
  // `slice-flush` refuses it; `slice-force` is the explicit override.
  const writeProtected = options.wp !== false;
  if (writeProtected) {
    for (let i = 0; i < slices.length; i++) {
      if (i < startFirst || i >= startFirst + startSlices.length)
        words[i * SLICE_WORDS] |= 0x8000;
    }
  } else {
    for (let i = 0; i < slices.length; i++) words[i * SLICE_WORDS] &= 0x7fff;
  }
  const slotCount = options.padSlices ? Math.max(BF_SLOTS, slices.length) : slices.length;
  const bytes = Buffer.alloc(slotCount * SLICE_BYTES, 0xff);
  for (let i = 0; i < words.length; i++) {
    bytes.writeUInt16LE(words[i], i * 2);
  }
  const manifest = {
    build_id: buildStamp,
    base: `0x${SCREEN_BASE.toString(16)}`,
    slice_bytes: SLICE_BYTES,
    slices: slices.length,
    write_protected: writeProtected,
    objects: {
      start: { first: startFirst, count: startSlices.length, chars: start.length },
      bdos: { first: bdosFirst, count: bdosSlices.length, words: bdosSize,
              segment: '0x4000' },
      base: { first: baseFirst, count: baseSlices.length, chars: base.length },
      ...(withContent ? {
        utilities: { ...firsts.utilities, chars: utilities.length },
        graphics: { ...firsts.graphics, chars: graphics.length },
        audio: { ...firsts.audio, chars: audio.length },
        games: { ...firsts.games, chars: games.length },
        'sd-expansion': { ...firsts['sd-expansion'], chars: sdExpansion.length },
        'sd-inc': { ...firsts['sd-inc'], chars: sdInc.length },
        dev: { ...firsts.dev, chars: dev.length },
        shell: { ...firsts.shell, chars: shell.length },
        lilasd: { ...firsts.lilasd, chars: lilasd.length },
        pacman: { ...firsts.pacman, words: pac.max + 1 },
        flappy: { ...firsts.flappy, words: flappy.max + 1 },
        frogger: { ...firsts.frogger, words: frogger.max + 1 },
        ...(includePole ? {
          pole: { ...firsts.pole, words: pole.max + 1,
                  segment: `0x${pole.seg.toString(16)}` },
          polebench: { ...firsts.polebench, words: poleBench.max + 1,
                       segment: `0x${poleBench.seg.toString(16)}` },
        } : {}),
        hello: { ...firsts.hello, chars: hello.length },
        ping: { ...firsts.ping, samples: ping.bytes.length, rate: ping.rate },
        swoosh: { ...firsts.swoosh, samples: swoosh.bytes.length, rate: swoosh.rate },
        lila: { ...firsts.lila, chars: lila.length },
        'lila-lib': { ...firsts['lila-lib'], chars: lilaLib.length },
        asm: { ...firsts.asm, chars: asmSource.length },
        chess: { ...firsts.chess, chars: chess.length },
        chessui: { ...firsts.chessui, chars: chessUi.length },
        ...extraInfo,
        ted: { ...firsts.ted, words: ted.max + 1,
               segment: `0x${ted.seg.toString(16)}` },
      } : {}),
      ...(heapSlices.length ? {
        'lila-heap': { first: heapFirst, count: heapSlices.length,
                       words: options.libheap.data.length, segment: '0xb000' },
      } : {}),
      shbin: { first: shellBinFirst, count: shellBinSlices.length,
               words: shellBinary.size, segment: '0x9000' },
    },
    dicts: dictBuilt,
  };
  // The FAT content: the same text, app payloads and samples the BF slices
  // carry, so the IF image and the BF image cannot drift apart.
  const content = {
    sources: {
      base, bx, utilities, graphics, audio, games, 'sd-expansion': sdExpansion,
      'sd-inc': sdInc, dev, shell, shellui: shellUi, lilasd, hello, 'snake-simple': snakeSimple,
      'snake-pretty': snakePretty, 'snake-full': snakeFull, 'snake-art': snakeArt,
      lila, 'lila-lib': lilaLib, asm: asmSource,
      chess, chessui: chessUi,
    },
    apps: {
      ted: { words: denseWords(ted.words), segment: ted.seg },
      pacman: { words: denseWords(pac.words), segment: 0x5000 },
      flappy: { words: denseWords(flappy.words), segment: flappy.seg },
      frogger: { words: denseWords(frogger.words), segment: frogger.seg },
    },
    samples: { ping: ping.bytes, swoosh: swoosh.bytes },
  };
  return { words, bytes, manifest, content };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const arg = process.argv.find((a) => a.startsWith('--out='));
  const out = path.resolve(ROOT, arg ? arg.slice(6) : 'artifacts/image/slices.bin');
  const { bytes, manifest } = buildSlices({
    includePole: process.argv.includes('--with-pole'),
  });
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, bytes);
  fs.writeFileSync(path.join(path.dirname(out), 'slices.manifest.json'),
                   JSON.stringify(manifest, null, 2) + '\n');
  console.log(`  ${path.relative(ROOT, out)}  ${bytes.length} bytes, ${manifest.slices} slices`);
  for (const [name, o] of Object.entries(manifest.objects))
    console.log(`    ${name.padEnd(8)} slice ${o.first}..${o.first + o.count - 1}  ` +
                (o.chars !== undefined ? `${o.chars} chars` : `${o.words} words`));
  console.log(`  flash at 0x${SCREEN_BASE.toString(16)} (sector 512)`);
}
