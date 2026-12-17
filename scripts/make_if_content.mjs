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
//   exe      0xD16E, version, flags, checksum, entry seg, entry off, chunk count,
//            then chunks of {seg, offset, word count, words...}
//   typed    0xD16F, type, flags, word count, segment, then the payload words
//   ulaw     raw G.711 bytes, played by `sample-start`
//   heap     the Lila heap chain payload: 18 meta cells, 128 name cells, heap
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const TYPED_MAGIC = 0xd16f;
export const APP_MAGIC = 0xd16b;
export const EXE_MAGIC = 0xd16e;
export const EXE_VERSION = 1;
export const EXE_HEADER = 7;        // magic, version, flags, checksum, entry seg/off, count
export const TYPED_HEADER = 5;      // magic, type, flags, words, segment

// Active and special memory slots. The shell loader reads the segment from
// each chunk; the packaging carries the shared active slot here.
export const ACTIVE_CODE_SEG = 0x5000;
export const ACTIVE_DATA_SEG = 0x6000;
export const SPECIAL_CODE_SEG = 0x7000;
export const SPECIAL_DATA_SEG = 0x8000;

// FAT attribute byte. Bits 6 and 7 are reserved by FAT; this volume uses them
// for the special/resident application flag (TED.EXE). Archive stays set.
export const ATTR_ARCHIVE = 0x20;
export const ATTR_SPECIAL = 0x40;
export const ATTR_RESIDENT = 0x80;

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
  shell: 'SHELL.FTH',
  shellui: 'SHELLUI.FTH',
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
  ted: 'TED.EXE',
  pacman: 'PACMAN.EXE',
  flappy: 'FLAPPY.EXE',
  frogger: 'FROGGER.EXE',
};
export const FORTH_FILE = 'FORTH.EXE';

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

// Legacy app-file helper, kept for the BF/IF BINARY-slice tools and older
// custom test fixtures. New executables use exeFile().
export function appFile({ words, segment = 0x2000, entry = 0 }) {
  const cells = [APP_MAGIC, 1, entry, words.length, segment, ...words];
  const buf = Buffer.alloc(cells.length * 2);
  cells.forEach((w, i) => buf.writeUInt16LE(w & 0xffff, i * 2));
  return buf;
}

// EXE image: one or more loaded chunks. The checksum is the 16-bit wrapping
// sum of every word after the header (chunk descriptors and payload).
export function exeFile({ entrySeg = ACTIVE_CODE_SEG, entryOff = 0,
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

// The resident shell's FORTH.EXE: a valid active-slot image with code in
// 0x5000 and a small secondary data chunk in 0x6000. The kernel shell itself
// remains resident, so running this EXE returns cleanly to the prompt and the
// full Forth environment is available there.
export function forthExeFile() {
  return exeFile({
    entrySeg: ACTIVE_CODE_SEG, entryOff: 0,
    chunks: [
      // LDI 0x6000; MVS DS,R0; JML R10; NOP
      { segment: ACTIVE_CODE_SEG, offset: 0, words: [0x6000, 0xff41, 0xffea, 0xfff0] },
      { segment: ACTIVE_DATA_SEG, offset: 0, words: [0x464f, 0x5254] }, // "FO","RT"
    ],
  });
}

export function fileAttribute(name) {
  return name === 'TED.EXE' ? (ATTR_ARCHIVE | ATTR_SPECIAL | ATTR_RESIDENT) : ATTR_ARCHIVE;
}

export function isExecutable(name) {
  return /^[A-Z0-9_]{1,8}\.EXE$/.test(String(name).toUpperCase());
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
    if (!file) continue;
    const special = name === 'ted';
    const segment = special ? SPECIAL_CODE_SEG : ACTIVE_CODE_SEG;
    files[file] = exeFile({
      entrySeg: segment, entryOff: 0,
      chunks: [{ segment, offset: 0, words: app.words }],
    });
  }
  // The built-in shell itself is the resident kernel; its EXE file exists so
  // the IF volume carries the full executable set, with a real active-slot
  // code chunk and a secondary data chunk.
  files[FORTH_FILE] = forthExeFile();
  for (const [name, bytes] of Object.entries(content.samples)) {
    const file = SAMPLE_FILES[name];
    if (file) files[file] = ulawFile(bytes);
  }
  // ood16 target-library .EXE programs (CS=0xC000, DS=0xD000) built by
  // ood16/build-exe.mjs, shipped alongside FLAPPY.EXE and the other apps.
  const ood16Dir = path.join(ROOT, 'ood16', 'exe');
  if (fs.existsSync(ood16Dir)) {
    for (const name of fs.readdirSync(ood16Dir).sort()) {
      if (/^[A-Z0-9_]{1,8}\.EXE$/.test(name)) {
        files[name] = fs.readFileSync(path.join(ood16Dir, name));
      }
    }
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
  for (const name of fs.readdirSync(outDir)) {
    if (/^[A-Z0-9_]{1,8}\.[A-Z0-9]{0,3}$/.test(name) && !(name in files)) {
      fs.rmSync(path.join(outDir, name), { force: true });
    }
  }
  for (const [name, data] of Object.entries(files)) {
    fs.writeFileSync(path.join(outDir, name), data);
  }
}

export function readIfContent(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir)
    .filter((name) => /^[A-Z0-9_]{1,8}\.[A-Z0-9]{0,3}$/.test(name))
    .sort()
    .map((name) => ({ name, data: fs.readFileSync(path.join(dir, name)),
                      attr: fileAttribute(name) }));
}

export const IF_CONTENT_DIR = path.join(ROOT, 'artifacts', 'if');
