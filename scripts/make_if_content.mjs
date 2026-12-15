#!/usr/bin/env node
// scripts/make_if_content.mjs - the files the internal FAT12 volume carries.
//
// The BF image keeps only the boot layer (start, bdos, dicts and base); the
// sources, apps, samples, the Lila heap and the typed assets live on `if:`.
// This module turns the build's objects into FAT files and gives each one the
// 8.3 name the runtime asks for. The names are explicit: a slice name such as
// `sd-expansion` does not fit 8.3 and shortening it automatically would leave
// `SD-EXPAN`, which is not what anyone would type.
//
// Encodings:
//   text     one byte per character, LF line ends (the FAT text loader)
//   app      little-endian words: 0xD16B, version, entry, count, segment, code
//   typed    0xD16F, type, flags, word count, segment, then the payload words
//   ulaw     raw G.711 bytes, played by `sample-start`
//   heap     the Lila heap chain payload: 18 meta cells, 128 name cells, heap
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const TYPED_MAGIC = 0xd16f;
export const APP_MAGIC = 0xd16b;
export const TYPED_HEADER = 5;      // magic, type, flags, words, segment

// Slice name -> 8.3 file on the IF volume.
export const SOURCE_FILES = {
  base: 'BASE.FTH',
  bx: 'BX.FTH',
  utilities: 'UTIL.FTH',
  graphics: 'GFX.FTH',
  audio: 'AUDIO.FTH',
  games: 'GAMES.FTH',
  'sd-expansion': 'SDEXP.FTH',
  'sd-inc': 'SDINC.FTH',
  dev: 'DEV.FTH',
  lilasd: 'LILASD.FTH',
  hello: 'HELLO.FTH',
  'snake-simple': 'SNAKESI.FTH',
  'snake-pretty': 'SNAKEPR.FTH',
  'snake-full': 'SNAKEFU.FTH',
  'snake-art': 'SNAKEAR.FTH',
  lila: 'LILA.FTH',
  'lila-lib': 'LILALIB.FTH',
  asm: 'ASM.FTH',
  chess: 'CHESS.FTH',
  'chessui-art': 'CHESSART.FTH',
  'chess-sound': 'CHESSSND.FTH',
  chessui: 'CHESSUI.FTH',
};

export const APP_FILES = {
  ted: 'TED.BIN',
  pacman: 'PACMAN.BIN',
  flappy: 'FLAPPY.BIN',
  frogger: 'FROGGER.BIN',
};

export const SAMPLE_FILES = {
  ping: 'PING.ULW',
  swoosh: 'SWOOSH.ULW',
};

export const HEAP_FILE = 'LILA.HEP';
export const ASSET_FILE = 'ASSETS.BIN';

// A typed asset object: magic, type, flags, word count, segment, payload.
export function typedFile({ type, flags = 0, words, segment = 0 }) {
  const cells = [TYPED_MAGIC, type & 0xffff, flags & 0xffff, words.length & 0xffff,
                 segment & 0xffff, ...words];
  const buf = Buffer.alloc(cells.length * 2);
  cells.forEach((w, i) => buf.writeUInt16LE(w & 0xffff, i * 2));
  return buf;
}

// An app file has the same payload as a BINARY slice: the five cells in
// front of the code are the 0xD16B header `sd-run-word` reads.
export function appFile({ words, segment = 0x2000, entry = 0 }) {
  const cells = [APP_MAGIC, 1, entry, words.length, segment, ...words];
  const buf = Buffer.alloc(cells.length * 2);
  cells.forEach((w, i) => buf.writeUInt16LE(w & 0xffff, i * 2));
  return buf;
}

export function textFile(text) {
  return Buffer.from(text, 'latin1');
}

export function ulawFile(bytes) {
  return Buffer.from(bytes);
}

export function heapFile({ meta, lens, data }) {
  const cells = [...meta, ...lens, ...data];
  const buf = Buffer.alloc(cells.length * 2);
  cells.forEach((w, i) => buf.writeUInt16LE(w & 0xffff, i * 2));
  return buf;
}

// Build every file the IF volume carries from the slice build's content and
// the Lila heap captured by make_dicts. `assets` is the graphics word list
// from make_flash_assets (tiles, then sprites, then palettes).
export function buildIfContentFiles(content, heap, assets = null) {
  const files = {};
  for (const [name, text] of Object.entries(content.sources)) {
    const file = SOURCE_FILES[name];
    if (file) files[file] = textFile(text);
  }
  for (const [name, app] of Object.entries(content.apps)) {
    const file = APP_FILES[name];
    if (file) files[file] = appFile(app);
  }
  for (const [name, bytes] of Object.entries(content.samples)) {
    const file = SAMPLE_FILES[name];
    if (file) files[file] = ulawFile(bytes);
  }
  if (heap) files[HEAP_FILE] = heapFile(heap);
  if (assets) {
    // 8 = PACKED. Word 0..2 of the payload describe the three sections.
    const words = [assets.tileWords ?? 0, assets.spriteWords ?? 0,
                   assets.paletteWords ?? 0, ...assets.words];
    files[ASSET_FILE] = typedFile({ type: 8, flags: 0, words });
  }
  return files;
}

export function writeIfContent(outDir, files) {
  fs.mkdirSync(outDir, { recursive: true });
  for (const [name, data] of Object.entries(files)) {
    fs.writeFileSync(path.join(outDir, name), data);
  }
}

export function readIfContent(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir)
    .filter((name) => /^[A-Z0-9_]{1,8}\.[A-Z0-9]{0,3}$/.test(name))
    .sort()
    .map((name) => ({ name, data: fs.readFileSync(path.join(dir, name)) }));
}

export const IF_CONTENT_DIR = path.join(ROOT, 'artifacts', 'if');
