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
import { ASSET_BASE } from './make_flash_assets.mjs';
import { execSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { buildPacman, buildFlappy, buildFrogger, buildPole, buildPoleBench, buildEditor, buildTed } from './make_showcase.mjs';
import { buildSamples } from './make_samples.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const SLICE_WORDS = 2048;
export const SLICE_BYTES = 4096;
export const SLICE_PAYLOAD = 2040;
export const SCREEN_BASE = 0x200000;       // byte address of slice 0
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

function binarySlices(sparse, firstIndex, baseName, entryOffset = 0,
                      segment = 0x2000, flags = 0, wp = false,
                      type = TYPES.BINARY) {
  const max = sparse.reduce((m, [a]) => Math.max(m, a), -1);
  const dense = new Array(Math.max(0, max + 1)).fill(0xffff);
  for (const [a, v] of sparse) dense[a] = v & 0xffff;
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
  const start = read('forth/start.fth');
  const essentialsRaw = read('screens/flash/essentials.fth');
  const utilities = read('screens/flash/utilities.fth');
  const bx = read('screens/flash/bx.fth');
  const buildStamp = (() => {
    if (process.env.SLICES_BUILD_ID) return process.env.SLICES_BUILD_ID;
    const contentFiles = [
      'forth/start.fth',
      'screens/flash/essentials.fth',
      'screens/flash/utilities.fth',
      'screens/flash/bx.fth',
      'screens/flash/graphics.fth',
      'screens/flash/audio.fth',
      'screens/flash/games.fth',
      'screens/flash/sd-base.fth',
      'screens/flash/sd-expansion.fth',
      'screens/flash/sd-inc.fth',
      'screens/flash/dev.fth',
      'screens/flash/lilasd.fth',
      'screens/flash/hello.fth',
      'screens/flash/dict.fth',
      'screens/flash/asm.fth',
      'screens/flash/chess.fth',
      'screens/flash/chessui.fth',
      'screens/flash/chessui-art.fth',
      'screens/flash/chess-sound.fth',
      'screens/flash/bootmenu.fth',
      'lila/native/lila-native.fth',
      'asm/bdos_block.asm',
      'asm/ted.asm',
    ];
    const buildFiles = [
      'scripts/make_slices.mjs',
      'scripts/make_showcase.mjs',
      'scripts/make_samples.mjs',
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
  const essentials = essentialsRaw + `\n: build-id ." slices ${buildStamp}" cr ;\n`;
  const graphics = read('screens/flash/graphics.fth');
  const audio = read('screens/flash/audio.fth');
  const games = read('screens/flash/games.fth');
  const sdBase = read('screens/flash/sd-base.fth');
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
  // CHESS.F, preprocessed for this dialect by research/chess/prep_chess.py.
  // It is one TEXT object named `chess`:  s" chess" need
  const chess = read('screens/flash/chess.fth');
  const chessUiArt = read('screens/flash/chessui-art.fth');
  const chessUi = read('screens/flash/chessui.fth');
  const chessSound = read('screens/flash/chess-sound.fth');
  const bootmenu = read('screens/flash/bootmenu.fth');
  const dictSource = stripComments(read('screens/flash/dict.fth'));
  if (start.length > SLICE_PAYLOAD) {
    throw new Error(`forth/start.fth is ${start.length} chars, past one ${SLICE_PAYLOAD}-char screen`);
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
  // Boot-required slices first: start, bdos, the dict loader, boot-dict,
  // essentials and the boot question. Then the games group, then the optional
  // modules and DICT deltas.
  const dictFirst = bdosFirst + bdosSlices.length;
  const dictSlices = sourceSlices(dictSource, dictFirst, 'dict');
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

  const boot = dictChains(bootDicts, dictFirst + dictSlices.length);
  const essFirst = boot.next;
  const essSlices = sourceSlices(essentials, essFirst, 'essentials');
  const bootmenuFirst = essFirst + essSlices.length;
  const bootmenuSlices = sourceSlices(bootmenu, bootmenuFirst, 'bootmenu');

  const gameFlag = (name) => FLAG_APP | (GAME_NAMES.has(name) ? FLAG_GAME : 0);
  const gamesFirst = bootmenuFirst + bootmenuSlices.length;
  const gameSlices = sourceSlices(games, gamesFirst, 'games');
  const flappyFirst = gamesFirst + gameSlices.length;
  const flappy = buildFlappy();
  const flappySlices = binarySlices(flappy.words, flappyFirst, 'flappy', 0, flappy.seg,
                                    gameFlag('flappy'));
  const froggerFirst = flappyFirst + flappySlices.length;
  const frogger = buildFrogger();
  const froggerSlices = binarySlices(frogger.words, froggerFirst, 'frogger', 0,
                                     frogger.seg, gameFlag('frogger'));
  const pacFirst = froggerFirst + froggerSlices.length;
  const pac = buildPacman();
  const pacSlices = binarySlices(pac.words, pacFirst, 'pacman', 0, 0x2000,
                                  gameFlag('pacman'));
  // The Pole road renderer and its on-board timing harness. They are loaded
  // into segment 0x7000; they are opt-in (--with-pole) while Pole stays
  // developer-only.
  let pole = null;
  let poleSlices = [];
  const poleFirst = pacFirst + pacSlices.length;
  if (includePole) {
    pole = buildPole();
    poleSlices = binarySlices(pole.words, poleFirst, 'pole', 0, pole.seg, 1);
  }

  const rest = dictChains(restDicts, poleFirst + poleSlices.length);
  const utilitiesFirst = rest.next;
  const utilitiesSlices = sourceSlices(utilities, utilitiesFirst, 'utilities');
  const bxFirst = utilitiesFirst + utilitiesSlices.length;
  const bxSlices = sourceSlices(bx, bxFirst, 'bx');
  const gfxFirst = bxFirst + bxSlices.length;
  const gfxSlices = sourceSlices(graphics, gfxFirst, 'graphics');
  const audioFirst = gfxFirst + gfxSlices.length;
  const audioSlices = sourceSlices(audio, audioFirst, 'audio');
  const sdBaseFirst = audioFirst + audioSlices.length;
  const sdBaseSlices = sourceSlices(sdBase, sdBaseFirst, 'sd-base');
  const sdExpFirst = sdBaseFirst + sdBaseSlices.length;
  const sdExpSlices = sourceSlices(sdExpansion, sdExpFirst, 'sd-expansion');
  const sdIncFirst = sdExpFirst + sdExpSlices.length;
  const sdIncSlices = sourceSlices(sdInc, sdIncFirst, 'sd-inc');
  const devFirst = sdIncFirst + sdIncSlices.length;
  const devSlices = sourceSlices(dev, devFirst, 'dev');
  const lilasdFirst = devFirst + devSlices.length;
  const lilasdSlices = sourceSlices(lilasd, lilasdFirst, 'lilasd');
  const helloFirst = lilasdFirst + lilasdSlices.length;
  const helloSlices = sourceSlices(hello, helloFirst, 'hello');
  const samples = buildSamples();
  const ping = samples.ping;
  const pingFirst = helloFirst + helloSlices.length;
  const pingSlices = sampleSlices(ping.bytes, pingFirst, ping.name, ping.rate);
  const swoosh = samples.swoosh;
  const swooshFirst = pingFirst + pingSlices.length;
  const swooshSlices = sampleSlices(swoosh.bytes, swooshFirst, swoosh.name, swoosh.rate);
  const snakeSimpleFirst = swooshFirst + swooshSlices.length;
  const snakeSimple = read('screens/flash/snake-simple.fth');
  const snakeSimpleSlices = sourceSlices(snakeSimple, snakeSimpleFirst, 'snake-simple');
  const snakePrettyFirst = snakeSimpleFirst + snakeSimpleSlices.length;
  const snakePretty = read('screens/flash/snake-pretty.fth');
  const snakePrettySlices = sourceSlices(snakePretty, snakePrettyFirst, 'snake-pretty');
  const snakeFullFirst = snakePrettyFirst + snakePrettySlices.length;
  const snakeFull = read('screens/flash/snake-full.fth');
  const snakeFullSlices = sourceSlices(snakeFull, snakeFullFirst, 'snake-full');
  const snakeArtFirst = snakeFullFirst + snakeFullSlices.length;
  const snakeArt = read('screens/flash/snake-art.fth');
  const snakeArtSlices = sourceSlices(snakeArt, snakeArtFirst, 'snake-art');
  const lilaFirst = snakeArtFirst + snakeArtSlices.length;
  const lilaSlices = sourceSlices(lila, lilaFirst, 'lila');
  // The on-board Pole timing harness, then the LILA prelude and the loadable
  // assembler, stay at the end of the optional group.
  let poleBench = null;
  let poleBenchSlices = [];
  const poleBenchFirst = lilaFirst + lilaSlices.length;
  if (includePole) {
    poleBench = buildPoleBench();
    poleBenchSlices = binarySlices(poleBench.words, poleBenchFirst, 'polebench', 0,
                                   poleBench.seg, 1);
  }
  const lilaLibFirst = poleBenchFirst + poleBenchSlices.length;
  const lilaLibSlices = sourceSlices(lilaLib, lilaLibFirst, 'lila-lib');
  const asmFirst = lilaLibFirst + lilaLibSlices.length;
  const asmSlices = sourceSlices(asmSource, asmFirst, 'asm');
  // ted, the assembler text editor, is a runnable app slice. It is appended
  // after the source objects so the established slice numbers do not move.
  const tedFirst = asmFirst + asmSlices.length;
  const ted = buildTed();
  const tedSlices = binarySlices(ted.words, tedFirst, 'ted', 0, ted.seg, FLAG_APP);
  // chess.fth is a demand-loaded TEXT object, appended after the other
  // sources so no established slice number moves.
  const chessFirst = tedFirst + tedSlices.length;
  const chessSlices = sourceSlices(chess, chessFirst, 'chess');
  // The UI art pack and the GUI slice are demand-loaded TEXT objects too.
  const chessUiArtFirst = chessFirst + chessSlices.length;
  const chessUiArtSlices = sourceSlices(chessUiArt, chessUiArtFirst, 'chessui-art');
  const chessUiFirst = chessUiArtFirst + chessUiArtSlices.length;
  const chessUiSlices = sourceSlices(chessUi, chessUiFirst, 'chessui');
  const chessSoundFirst = chessUiFirst + chessUiSlices.length;
  const chessSoundSlices = sourceSlices(chessSound, chessSoundFirst, 'chess-sound');
  // Test fixtures: callers may append small TEXT objects (the chain-loader
  // test builds two slices that load each other). They follow chessui so no
  // shipped slice number moves.
  const extra = options.extra ?? [];
  let extraFirst = chessSoundFirst + chessSoundSlices.length;
  const extraSlices = [];
  const extraEntries = [];
  const extraInfo = {};
  for (const o of extra) {
    const arr = sourceSlices(o.source, extraFirst, o.name);
    extraSlices.push(...arr);
    extraEntries.push(entry({ type: TYPES.TEXT, first: extraFirst, name: o.name }));
    extraInfo[o.name] = { first: extraFirst, count: arr.length, chars: o.source.length };
    extraFirst += arr.length;
  }
  // The precompiled Lila preamble heap, supplied by scripts/make_dicts.mjs.
  let heapSlices = [];
  const heapFirst = extraFirst;
  if (options.libheap) {
    heapSlices = heapChain(options.libheap.meta, options.libheap.data, heapFirst, 'lila-heap', options.libheap.lens ?? []);
  }

  const dictBuilt = [...boot.built, ...rest.built];
  const slices = [directory([
    entry({ type: TYPES.TEXT, first: startFirst, name: 'start' }),
    entry({ type: TYPES.SYSTEM, flags: 1, first: bdosFirst, name: 'bdos' }),
    entry({ type: TYPES.TEXT, first: dictFirst, name: 'dict' }),
    ...boot.entries,
    entry({ type: TYPES.TEXT, first: essFirst, name: 'essentials' }),
    entry({ type: TYPES.TEXT, first: bootmenuFirst, name: 'bootmenu' }),
    entry({ type: TYPES.TEXT, first: gamesFirst, name: 'games' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('flappy'), first: flappyFirst, name: 'flappy' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('frogger'), first: froggerFirst, name: 'frogger' }),
    entry({ type: TYPES.BINARY, flags: gameFlag('pacman'), first: pacFirst, name: 'pacman' }),
    ...(includePole ? [entry({ type: TYPES.BINARY, flags: 1, first: poleFirst, name: 'pole' })] : []),
    ...rest.entries,
    entry({ type: TYPES.TEXT, first: utilitiesFirst, name: 'utilities' }),
    entry({ type: TYPES.TEXT, first: bxFirst, name: 'bx' }),
    entry({ type: TYPES.TEXT, first: gfxFirst, name: 'graphics' }),
    entry({ type: TYPES.TEXT, first: audioFirst, name: 'audio' }),
    entry({ type: TYPES.TEXT, first: sdBaseFirst, name: 'sd-base' }),
    entry({ type: TYPES.TEXT, first: sdExpFirst, name: 'sd-expansion' }),
    entry({ type: TYPES.TEXT, first: sdIncFirst, name: 'sd-inc' }),
    entry({ type: TYPES.TEXT, first: devFirst, name: 'dev' }),
    entry({ type: TYPES.TEXT, first: lilasdFirst, name: 'lilasd' }),
    entry({ type: TYPES.TEXT, first: helloFirst, name: 'hello' }),
    entry({ type: TYPES.ULAW, flags: ping.rate, first: pingFirst, name: ping.name }),
    entry({ type: TYPES.ULAW, flags: swoosh.rate, first: swooshFirst, name: swoosh.name }),
    entry({ type: TYPES.TEXT, first: snakeSimpleFirst, name: 'snake-simple' }),
    entry({ type: TYPES.TEXT, first: snakePrettyFirst, name: 'snake-pretty' }),
    entry({ type: TYPES.TEXT, first: snakeFullFirst, name: 'snake-full' }),
    entry({ type: TYPES.TEXT, first: snakeArtFirst, name: 'snake-art' }),
    entry({ type: TYPES.TEXT, first: lilaFirst, name: 'lila' }),
    ...(includePole ? [entry({ type: TYPES.BINARY, flags: 1, first: poleBenchFirst, name: 'polebench' })] : []),
    entry({ type: TYPES.TEXT, first: lilaLibFirst, name: 'lila-lib' }),
    entry({ type: TYPES.TEXT, first: asmFirst, name: 'asm' }),
    entry({ type: TYPES.BINARY, flags: FLAG_APP, first: tedFirst, name: 'ted' }),
    entry({ type: TYPES.TEXT, first: chessFirst, name: 'chess' }),
    entry({ type: TYPES.TEXT, first: chessUiArtFirst, name: 'chessui-art' }),
    entry({ type: TYPES.TEXT, first: chessUiFirst, name: 'chessui' }),
    entry({ type: TYPES.TEXT, first: chessSoundFirst, name: 'chess-sound' }),
    ...extraEntries,
    ...(heapSlices.length ? [entry({ type: TYPES.HEAP, first: heapFirst, name: 'lila-heap' })] : []),
  ]), ...startSlices, ...bdosSlices, ...dictSlices, ...boot.slices, ...essSlices,
     ...bootmenuSlices, ...gameSlices, ...flappySlices, ...froggerSlices,
     ...pacSlices, ...poleSlices, ...rest.slices, ...utilitiesSlices, ...bxSlices, ...gfxSlices,
     ...audioSlices, ...sdBaseSlices, ...sdExpSlices, ...sdIncSlices, ...devSlices,
     ...lilasdSlices, ...helloSlices, ...pingSlices, ...swooshSlices,
     ...snakeSimpleSlices, ...snakePrettySlices, ...snakeFullSlices, ...snakeArtSlices,
     ...lilaSlices, ...poleBenchSlices, ...lilaLibSlices, ...asmSlices, ...tedSlices,
     ...chessSlices, ...chessUiArtSlices, ...chessUiSlices, ...chessSoundSlices, ...extraSlices, ...heapSlices];
  const imageEnd = SCREEN_BASE + slices.length * SLICE_BYTES;
  if (imageEnd > ASSET_BASE) {
    throw new Error(`slice image ends at 0x${imageEnd.toString(16)}, ` +
                    `past the graphics blob at 0x${ASSET_BASE.toString(16)}`);
  }
  const words = new Uint16Array(slices.length * SLICE_WORDS);
  slices.forEach((w, i) => words.set(w, i * SLICE_WORDS));
  const bytes = Buffer.alloc(slices.length * SLICE_BYTES, 0xff);
  for (let i = 0; i < words.length; i++) {
    bytes.writeUInt16LE(words[i], i * 2);
  }
  const manifest = {
    build_id: buildStamp,
    base: `0x${SCREEN_BASE.toString(16)}`,
    slice_bytes: SLICE_BYTES,
    slices: slices.length,
    objects: {
      start: { first: startFirst, count: startSlices.length, chars: start.length },
      bdos: { first: bdosFirst, count: bdosSlices.length, words: bdosSize,
              segment: '0x4000' },
      dict: { first: dictFirst, count: dictSlices.length, chars: dictSource.length },
      essentials: { first: essFirst, count: essSlices.length, chars: essentials.length },
      utilities: { first: utilitiesFirst, count: utilitiesSlices.length, chars: utilities.length },
      bx: { first: bxFirst, count: bxSlices.length, chars: bx.length },
      graphics: { first: gfxFirst, count: gfxSlices.length, chars: graphics.length },
      audio: { first: audioFirst, count: audioSlices.length, chars: audio.length },
      games: { first: gamesFirst, count: gameSlices.length, chars: games.length },
      'sd-base': { first: sdBaseFirst, count: sdBaseSlices.length, chars: sdBase.length },
      'sd-expansion': { first: sdExpFirst, count: sdExpSlices.length, chars: sdExpansion.length },
      'sd-inc': { first: sdIncFirst, count: sdIncSlices.length, chars: sdInc.length },
      dev: { first: devFirst, count: devSlices.length, chars: dev.length },
      lilasd: { first: lilasdFirst, count: lilasdSlices.length, chars: lilasd.length },
      pacman: { first: pacFirst, count: pacSlices.length, words: pac.max + 1 },
      flappy: { first: flappyFirst, count: flappySlices.length, words: flappy.max + 1 },
      frogger: { first: froggerFirst, count: froggerSlices.length, words: frogger.max + 1 },
      ...(includePole ? {
        pole: { first: poleFirst, count: poleSlices.length, words: pole.max + 1,
                segment: `0x${pole.seg.toString(16)}` },
        polebench: { first: poleBenchFirst, count: poleBenchSlices.length,
                     words: poleBench.max + 1, segment: `0x${poleBench.seg.toString(16)}` },
      } : {}),
      hello: { first: helloFirst, count: helloSlices.length, chars: hello.length },
      ping: { first: pingFirst, count: pingSlices.length, samples: ping.bytes.length,
              rate: ping.rate },
      swoosh: { first: swooshFirst, count: swooshSlices.length, samples: swoosh.bytes.length,
                rate: swoosh.rate },
      'snake-simple': { first: snakeSimpleFirst, count: snakeSimpleSlices.length, chars: snakeSimple.length },
      'snake-pretty': { first: snakePrettyFirst, count: snakePrettySlices.length, chars: snakePretty.length },
      'snake-full': { first: snakeFullFirst, count: snakeFullSlices.length, chars: snakeFull.length },
      'snake-art': { first: snakeArtFirst, count: snakeArtSlices.length, chars: snakeArt.length },
      lila: { first: lilaFirst, count: lilaSlices.length, chars: lila.length },
      'lila-lib': { first: lilaLibFirst, count: lilaLibSlices.length,
                    chars: lilaLib.length },
      asm: { first: asmFirst, count: asmSlices.length, chars: asmSource.length },
      ted: { first: tedFirst, count: tedSlices.length, words: ted.max + 1,
             segment: `0x${ted.seg.toString(16)}` },
      chess: { first: chessFirst, count: chessSlices.length, chars: chess.length },
      'chessui-art': { first: chessUiArtFirst, count: chessUiArtSlices.length, chars: chessUiArt.length },
      chessui: { first: chessUiFirst, count: chessUiSlices.length, chars: chessUi.length },
      'chess-sound': { first: chessSoundFirst, count: chessSoundSlices.length, chars: chessSound.length },
      ...extraInfo,
      ...(heapSlices.length ? {
        'lila-heap': { first: heapFirst, count: heapSlices.length,
                       words: options.libheap.data.length, segment: '0xb000' },
      } : {}),
      bootmenu: { first: bootmenuFirst, count: bootmenuSlices.length, chars: bootmenu.length },
    },
    dicts: dictBuilt,
  };
  return { words, bytes, manifest };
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
