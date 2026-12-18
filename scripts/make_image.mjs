#!/usr/bin/env node
// scripts/make_image.mjs - build a D16MINI boot image.
//
// The canonical live kernel is asm/forth_nano.asm. The retired standalone
// D16MINI kernel is kept at archive/forth.asm for the legacy image and its
// regression tests; asm/forth.asm is a compatibility link to the canonical
// kernel.
//
// D16MINI.md §6.5. The image is the UART (CONSOLE_UART) kernel laid into the
// 24K-word BSRAM window (0x0000-0x5FFF) and filled with 0xFFFF, so a run off the
// end of memory hits the halt word instead of `LDI 0` forever (§6.1).
// (24K, not 26 - GowinSynthesis' BSRAM granularity; §2 and §4.7.)
//
// The image is a *synthesis* input - Gowin bakes it into the bitstream, so the
// configuration itself is the "flash to RAM" step (§6.2.1). Two files:
//
//   image.hex   $readmemh, 8 words per line - for Verilator
//   image.mi    one word per line - Gowin INIT_FILE (dialect to confirm on EDK)
//
// plus image.manifest.json (range, fill, build id).
//
// Usage:
//   npm run image                     # writes artifacts/image/
//   npm run image -- --out=/tmp/x     # choose the directory
//   npm run image -- --check          # assert only, write nothing
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { writeTileFont } from './make_tile_font.mjs';
import { writeBirdSprite } from './make_bird_sprite.mjs';
import { writePs2Layouts } from './make_ps2map.mjs';
import { buildShowcase, checkShowcase, SHOWCASE_SEG_BASE,
         buildPacman, checkPacman, PACMAN_SEG_BASE } from './make_showcase.mjs';
import { makeIncludeResolver } from './asm_source.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const NANO = !!process.env.D16NANO;
// D16D is the user-flash Flappy showcase: the kernel gains the gfx BIOS call
// and the showcase menu/game block rides in the BIOS segment. The boot path
// now goes straight to Forth; games are started with `run <name>`. The
// packed BSRAM console is built without it (the tile kernel already fills the
// 16-block budget).
export const D16D = !!process.env.D16D;
// Pac-Man is an IF .EXE, not image content: the shell loads it into the shared
// active slot 0x5000 at run time. The 0x4330 gap it used to occupy stays free;
// tests and the renderer may mount the same block there for direct execution.
// The Pac-Man block uses the free gap that only the segmented (tile) map has;
// without D16SEG that gap is still kernel data.  Every D16D image is a tile
// image, so require the segmented map instead of silently corrupting it.
export const D16SEG = !!process.env.D16SEG;
// The FPU build defines FPU_KERNEL so the ILL handler dispatches trapped float
// words to the soft-float library. On D16D the library is part of the dense
// system chapter (SYS_BASE=0x1000, following ill_block.asm) and has no flat
// 0x5800/0x6000 origin. A non-D16D nano image appends it at flat 0x5800 and
// keeps its return stack at 0x5800, so FPU=1 there would collide; require the
// D16D map instead of silently corrupting the stack.
export const FPU = process.env.FPU === '1' || D16D;
// The flat image is the 24K window for the non-FPU build and 28K when the FPU
// library is present. The D16D loader copies the staged BIOS/system chapters
// into CS=0x3000 with the format-2 chapter table.
export const WINDOW = FPU ? 0x7000 : 0x6000;
export const FILL   = 0xFFFF;      // the halt word, everywhere unused (§6.1)
export const IMG_BLOCK_WORDS = 0x4000; // 16 BSRAM blocks: the packed-image budget
export const BIOS_BASE  = process.env.D16NANO ? 0x4A00 : 0x5600;  // must match the kernel's .org
export const STACK_BASE = 0x5800;  // RSTACK_TOP: the dictionary stays below it
export const FLASH_MAGIC  = 0x44313646; // 'D16F', first 32-bit word of the flash header
export const FLASH_FORMAT = 1;         // legacy hardcoded-window header
export const FLASH_FORMAT_CHAPTERS = 2; // chapter-table header
export const FLASH_HDR_WORDS = 64;     // 32-bit words reserved before the image
export const ECHO_FLAG  = 0xF0064; // the kernel's echo cell: outside the window,
                                   // so the board neither backs nor decodes it
                                   // (D16MINI.md §6.4) - it is expected here
// The device/tile profile builds the canonical nano kernel. The default
// D16MINI profile preserves the retired standalone kernel and its image layout.
export const SOURCE_PATH = D16D
  ? path.join(ROOT, 'asm', 'boot.asm')
  : (NANO ? path.join(ROOT, 'asm', 'forth_nano.asm')
          : path.join(ROOT, 'archive', 'forth.asm'));
export const SOURCE_LABEL = D16D ? 'asm/boot.asm' : (NANO ? 'asm/forth_nano.asm' : 'archive/forth.asm');

function loadAssembler() {
  globalThis.window = globalThis.window || {};
  // A top-level `class` lands in the global lexical scope, so a second run would
  // throw "already declared" - reuse it if something (a test) loaded it first.
  try { return vm.runInThisContext('Deep16Assembler'); } catch { /* not yet */ }
  const file = path.join(ROOT, 'js', 'deep16_assembler.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: 'deep16_assembler.js' });
  return vm.runInThisContext('Deep16Assembler');
}

function loadLinker() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16Linker'); } catch { /* not yet */ }
  const file = path.join(ROOT, 'js', 'deep16_linker.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: 'deep16_linker.js' });
  return vm.runInThisContext('Deep16Linker');
}

function loadD16DImage() {
  globalThis.window = globalThis.window || {};
  try { return vm.runInThisContext('Deep16D16DImage'); } catch { /* not yet */ }
  const file = path.join(ROOT, 'js', 'deep16_d16d_image.js');
  vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: 'deep16_d16d_image.js' });
  return vm.runInThisContext('Deep16D16DImage');
}

// Assemble the kernel and lay it into the window. Returns the words plus the
// facts the assertions and the manifest need.
export const DEFINES = { CONSOLE_UART: 1 };
if (NANO) DEFINES.D16NANO = 1;                       // D16nano: software divide
if (D16SEG) DEFINES.D16SEG = 1;                      // segmented data stack (tile build)
if (D16D) DEFINES.D16D = 1;                          // gfx BIOS call + word
if (D16D && D16SEG) DEFINES.D16BOARD = 1;              // Phase 5 DS relocation
if (FPU) DEFINES.FPU_KERNEL = 1;                     // ILL FPU dispatch + library
if (FPU) DEFINES.FPU_WORDS = 1;                      // f+ f- f* ... f@ f!
if (D16D) DEFINES.SYS_RELATIVE = 1;                  // dense system-chapter softfloat
if (process.env.BOOT_DIAG) DEFINES.BOOT_DIAG = 1;     // boot diagnostic build

export const SOFTFLOAT_PATH = path.join(ROOT, 'asm', 'softfloat.asm');
export const FORTH_FLOAT_PATH = path.join(ROOT, 'asm', 'forth_float.asm');
export const BDOS_PATH = path.join(ROOT, 'asm', 'bdos_block.asm');
export const ILL_PATH = path.join(ROOT, 'asm', 'ill_block.asm');

export function buildImage({ mirror = false } = {}) {
  if (D16D && !D16SEG) {
    throw new Error('the D16D image needs D16SEG=1 (the segmented kernel)');
  }
  if (FPU && !NANO) {
    throw new Error('FPU=1 needs D16NANO=1 (the FPU trap lives in the nano ILL handler)');
  }
  if (FPU && !D16SEG) {
    throw new Error('FPU=1 needs D16SEG=1 (the 0x5800 return stack would collide with the library)');
  }
  const Deep16Assembler = loadAssembler();
  const Deep16Linker = loadLinker();
  const source = fs.readFileSync(SOURCE_PATH, 'utf8');
  const library = FPU ? fs.readFileSync(SOFTFLOAT_PATH, 'utf8') : '';
  // FORTH.EXE carries the Forth float words; the boot image carries only the
  // system chapter's soft-float library for ILL FPU traps.
  const forthFloat = (!D16D && FPU) ? fs.readFileSync(FORTH_FLOAT_PATH, 'utf8') : '';
  const sources = D16D
    ? [source]
    : (FPU ? [source, library, forthFloat] : [source]);
  const bdosBlock = NANO ? fs.readFileSync(BDOS_PATH, 'utf8') : null;
  const biosSource = D16D ? fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8') : null;
  const chapters = [Deep16Linker.flat({ id: 'flat', sources })];
  if (D16D) {
    chapters.push({ id: 'bios', seg: 0x3000, base: 0, relative: true,
                    sources: [biosSource] });
    const sysSources = [fs.readFileSync(ILL_PATH, 'utf8')];
    if (FPU) sysSources.push(library);
    chapters.push({ id: 'sys', seg: 0x3000, base: 0, relative: true,
                    sources: sysSources });
  }
  if (bdosBlock) {
    chapters.push({ id: 'bdos', seg: 0x4000, base: 0, relative: true, sources: [bdosBlock] });
  }
  const imports = {};
  if (D16D) {
    imports.sys = ['bios_div16_call', 'bios_sdiv32', 'ill_pc_save_bios'];
  }
  const defines = mirror ? { ...DEFINES, CONSOLE_MIRROR: 1 } : DEFINES;
  const linked = new Deep16Linker(Deep16Assembler).link({
    chapters,
    defines,
    window: WINDOW,
    fill: FILL,
    flatChapter: 'flat',
    imports,
    resolveInclude: makeIncludeResolver(ROOT),
  });
  const res = linked.flatView.result;
  if (!linked.flatView.success || !res.success) {
    throw new Error(`${SOURCE_LABEL} does not assemble: ` +
                    (linked.flatView.errors.join('; ') || res.errors.join('; ')));
  }

  const words = linked.flatView.words;
  const outOfWindow = new Set(linked.flatView.outOfWindow);
  const bdos = linked.chapters.find((c) => c.id === 'bdos') ?? null;
  const sys = linked.chapters.find((c) => c.id === 'sys') ?? null;
  const bios = linked.chapters.find((c) => c.id === 'bios') ?? null;

  // Phase 5a: the board image carries the built-in headers and high DS cells
  // at the top of DS. The flat sources stay for the loader and old modules.
  const relocated = D16D
    ? { headerRanges: [], headerMap: {}, headerBase: 0, dictLimit: 0 }
    : { headerRanges: [], headerMap: {}, headerBase: 0, dictLimit: 0 };

  const sym = linked.symbols;
  if (FPU && !D16D) {
    // Phase 3d: the literal scanner and probe live in the declared run at the
    // head of the freed BDOS slice, not in the PACMAN gap.
    if (sym.scan_float < 0x3FE9 || sym.scan_float_probe < 0x40B8 ||
        sym.fpu_lit_probe_end > 0x417D) {
      throw new Error('the float scanner is outside its declared run');
    }
  }
  if (FPU && !D16D) {
    // The Forth float words live in the free 0x417D gap. They must stop
    // before the freed 0x4330 gap; non-D16D flat images also keep the flat
    // compatibility BIOS below 0x4A00.
    if (!(sym.fpu_words_base >= 0x417D && sym.fpu_words_end > sym.fpu_words_base)) {
      throw new Error('the float word block has no usable range');
    }
    if (sym.fpu_words_end > PACMAN_SEG_BASE) {
      throw new Error(`the float words end at 0x${sym.fpu_words_end.toString(16)}, ` +
                      `over the pacman gap at 0x${PACMAN_SEG_BASE.toString(16)}`);
    }
    if (!D16D && sym.fpu_words_end > sym.bios_entry) {
      throw new Error(`the float words end at 0x${sym.fpu_words_end.toString(16)}, ` +
                      `over the BIOS at 0x${sym.bios_entry.toString(16)}`);
    }
    if (sym.fpu_dot_end > WINDOW) {
      throw new Error(`f. ends at 0x${sym.fpu_dot_end.toString(16)}, over the window`);
    }
    if (sym.fpu_lit_end > sym.fpu_words_base) {
      throw new Error(`the float literal scanner ends at 0x${sym.fpu_lit_end.toString(16)}, ` +
                      `over the float word run at 0x${sym.fpu_words_base.toString(16)}`);
    }
    if (sym.fpu_lit_parse_end > WINDOW) {
      throw new Error(`the float literal parser ends at 0x${sym.fpu_lit_parse_end.toString(16)}, ` +
                      'over the image window');
    }
    if (sym.fpu_trans_end > PACMAN_SEG_BASE) {
      throw new Error(`fexp/flog end at 0x${sym.fpu_trans_end.toString(16)}, ` +
                      `over the pacman gap at 0x${PACMAN_SEG_BASE.toString(16)}`);
    }
    if (sym.fpu_lit_build_end > sym.f_ten_powers) {
      throw new Error(`the float literal build ends at 0x${sym.fpu_lit_build_end.toString(16)}, ` +
                      `over the power-of-ten table at 0x${sym.f_ten_powers.toString(16)}`);
    }
    if (sym.f_ten_powers < sym.fpu_lit_parse_end) {
      throw new Error(`the power-of-ten table starts at 0x${sym.f_ten_powers.toString(16)}, ` +
                      `over the parser that ends at 0x${sym.fpu_lit_parse_end.toString(16)}`);
    }
    if (sym.f_ten_powers_neg <= sym.f_ten_powers_end) {
      throw new Error('the power-of-ten tables overlap');
    }
    if (sym.f_ten_powers_neg_end > WINDOW) {
      throw new Error(`the negative power-of-ten table ends at 0x${sym.f_ten_powers_neg_end.toString(16)}, ` +
                      'over the image window');
    }
    if (sym.fpu_dot_cells_end > sym.sf_parse) {
      throw new Error(`the f. cells end at 0x${sym.fpu_dot_cells_end.toString(16)}, ` +
                      `over the parser at 0x${sym.sf_parse.toString(16)}`);
    }
    if (sym.fpu_lit_build_end > WINDOW) {
      throw new Error(`the float literal build ends at 0x${sym.fpu_lit_build_end.toString(16)}, ` +
                      'over the image window');
    }
  }
  // The PS/2 decoder and layout tables are BIOS-owned data in the BIOS
  // chapter now; no host overlay is written into the flat image.
  if (D16D) {
    if (!bios || bios.symbols?.ps2_decode === undefined ||
        bios.symbols?.bios_ps2_layout === undefined) {
      throw new Error('the BIOS chapter does not export its PS/2 decoder/layout table');
    }
  }
  const biosWords = D16D
    ? loadD16DImage().chapterWordCount({ words: bios.words })
    : (() => {
        let hi = 0;
        for (const c of res.memoryChanges) {
          if (c.address >= sym.bios_entry && c.address < WINDOW) hi = Math.max(hi, c.address);
        }
        return hi - sym.bios_entry + 1;
      })();

  // The D16D showcase block lives in the BIOS segment 0x04A0, in the free gap
  // above the BIOS and below the stacks. It rides in the same flat image,
  // so the standard flash loader/installer copy and verify it.
  let showcase = null;
  let pacman = null;
  const collisions = [];
  if (D16D) {
    // Only the menu rides in the image now: Flappy and Frogger are type-4
    // slices that BDOS loads into their own segments at run time.
    showcase = buildShowcase();
    checkShowcase(showcase);
    for (const [addr, value] of showcase.words) {
      const pa = SHOWCASE_SEG_BASE + addr;
      if (pa < WINDOW) {
        // A sparse showcase write over a word the kernel actually uses is a
        // silent corruption: the menu runs and the clobbered routine executes
        // menu bytes. Serial-read sat at 0x4E42 that way and xmodem died on
        // the first SOH. Only the FILL gaps are fair game.
        if (words[pa] !== FILL) collisions.push(pa);
        words[pa] = value;
      } else outOfWindow.add(pa);
    }
    // Pac-Man is only a config-flash slice now; keep the assembled block for
    // the slice manifest and build hash, but never write it into the image.
    pacman = buildPacman();
    checkPacman(pacman);
  }

  // Stage the BIOS, system and BDOS chapter payloads in free flat words. The
  // format-2 table uses the same source ranges as Deep16D16DImage.stageChapters.
  let bdosWindows = null;
  let bdosCore = null;
  let biosWindows = [];
  let biosWindow = null;
  let sysWindows = [];
  if (D16D) {
    const staged = loadD16DImage().stageChapters(words, {
      bios: bios ? { words: bios.words } : null,
      bdos: bdos ? { words: bdos.words, outOfWindow: bdos.outOfWindow, symbols: linked.symbols } : null,
      sys,
    });
    bdosWindows = staged.bdosWindows;
    bdosCore = staged.bdosCore;
    biosWindows = staged.biosWindows;
    biosWindow = staged.biosWindow;
    sysWindows = staged.sysWindows;
  }

  const build = crypto.createHash('sha256')
    .update(source)
    .update(library)
    .update(forthFloat)
    .update(biosSource ?? '')
    .update(showcase?.build ?? '')
    .update(pacman?.build ?? '')
    .digest('hex').slice(0, 16);

  // Stamp the DS cell Forth reads with `image-id`. A compiled dictionary
  // snapshot records the same value and the loader rejects a mismatch.
  if (sym.image_build_id !== undefined) {
    const id = parseInt(build.slice(0, 8), 16);
    words[sym.image_build_id] = id & 0xFFFF;
    words[sym.image_build_id + 1] = (id >>> 16) & 0xFFFF;
  }

  return {
    words, outOfWindow: [...outOfWindow].sort((a, b) => a - b), collisions,
    dictFree: D16D ? 0 : sym.dict_free, biosEntry: sym.bios_entry, biosWords,
    biosChapter: !!bios,
    bootImage: D16D,
    bios: bios ? { words: bios.words, outOfWindow: bios.outOfWindow, symbols: bios.symbols ?? {} } : null,
    build,
    headerRanges: relocated.headerRanges, headerMap: relocated.headerMap,
    dictLimit: relocated.dictLimit,
    fpu: FPU, fpuWords: !D16D && FPU, showcase, pacman,
    bdos: bdos ? { words: bdos.words, outOfWindow: bdos.outOfWindow, symbols: bdos.symbols ?? linked.symbols } : null,
    bdosCore,
    sys: sys ? { words: sys.words, outOfWindow: sys.outOfWindow, symbols: sys.symbols ?? {} } : null,
    bdosWindows, biosWindows, biosWindow, sysWindows,
    format: D16D ? FLASH_FORMAT_CHAPTERS : FLASH_FORMAT,
    layouts: null,
  };
}

// The invariants §6.5 names. Throws with a readable message; the CLI and the
// test both call it.
export function checkImage(img) {
  const fail = [];
  if (!img.bootImage && img.dictFree >= STACK_BASE)
    fail.push(`dict_free 0x${img.dictFree.toString(16)} reaches the stacks (0x${STACK_BASE.toString(16)})`);
  if (img.biosChapter) {
    if (img.biosEntry !== 0) {
      fail.push(`BIOS chapter entry at 0x${img.biosEntry.toString(16)}, expected offset 0`);
    }
    if (!(img.biosWords > 0 && img.biosWords <= 0xFFF)) {
      fail.push(`BIOS chapter is ${img.biosWords} words; a format-2 entry holds at most 4095`);
    }
  } else {
    if (img.dictFree > img.biosEntry) fail.push(`dict_free 0x${img.dictFree.toString(16)} runs into the BIOS at 0x${img.biosEntry.toString(16)}`);
    if (img.biosEntry !== BIOS_BASE) fail.push(`BIOS at 0x${img.biosEntry.toString(16)}, expected 0x${BIOS_BASE.toString(16)}`);
    // The FPU library is placed at 0x5800, above STACK_BASE, because the D16D
    // return stack lives at 0x2FF0. Its ceiling is the image window instead.
    const biosLimit = FPU ? WINDOW : STACK_BASE;
    if (img.biosEntry + img.biosWords > biosLimit) {
      fail.push(`BIOS block 0x${img.biosEntry.toString(16)}..0x${(img.biosEntry + img.biosWords - 1).toString(16)} ` +
                `(${img.biosWords} words) overruns ` +
                (FPU ? `the image window at 0x${biosLimit.toString(16)}` : 'the stacks at 0x' + biosLimit.toString(16)));
    }
  }
  // The only word outside the window is the kernel's echo cell, which the board
  // neither backs nor decodes (§6.4) - anything else means the kernel grew a
  // high address the board cannot back.
  const unexpected = img.outOfWindow.filter((a) => a !== ECHO_FLAG);
  if (unexpected.length) fail.push(`words outside the window: ${unexpected.map((a) => '0x' + a.toString(16)).join(', ')}`);
  if (D16D && !img.showcase) fail.push('D16D image has no showcase block');
  if (D16D && img.showcase) checkShowcase(img.showcase);
  const collisions = img.collisions ?? [];
  if (collisions.length) {
    fail.push('component blocks overwrite live kernel words at ' +
              collisions.map((a) => '0x' + a.toString(16)).join(', '));
  }
  if (fail.length) throw new Error('boot image is not valid:\n  - ' + fail.join('\n  - '));
  return true;
}

export function imageHex(img, perLine = 8) {
  let out = '';
  for (let i = 0; i < img.words.length; i++) {
    out += img.words[i].toString(16).padStart(4, '0');
    out += ((i + 1) % perLine === 0) ? '\n' : ' ';
  }
  return out.replace(/ +$/, '') + '\n';
}

export function imageMi(img) {
  // One hex word per line. Gowin's INIT_FILE dialect is not verifiable here
  // (no toolchain); this is the shape EDK reads, to confirm on first synthesis.
  let out = '';
  for (let i = 0; i < img.words.length; i++) out += img.words[i].toString(16).padStart(4, '0') + '\n';
  return out;
}

// Range packing (deep16_psram_mem's loader format).
//
// The flat image is 24,576 words of which only ~15.7k are not FILL: the
// dictionary has reserved gaps, the stacks are empty, and the BIOS sits above
// them. Storing only the non-FILL runs in the BSRAM image costs 16 blocks
// instead of 24 (Gowin pads BSRAM depth to 4,096-word slices, so 24,576 rounds
// up to 24 blocks while 15,700 fits in 16). The loader walks the runs and
// writes FILL everywhere else; the verify walks the same runs.
//
//   word 0            range count N
//   words 1..2N       (start, end) pairs, inclusive, ascending
//   words 2N+1..       the contents of each range, concatenated
export function packImage(img) {
  const ranges = [];
  for (let i = 0; i < img.words.length;) {
    if (img.words[i] === FILL) { i++; continue; }
    const start = i;
    while (i < img.words.length && img.words[i] !== FILL) i++;
    ranges.push([start, i - 1]);
  }
  const words = [ranges.length];
  for (const [s, e] of ranges) words.push(s, e);
  for (const [s, e] of ranges) for (let a = s; a <= e; a++) words.push(img.words[a]);
  return { words, ranges };
}

// The inverse, used by the tests: a packed image must expand exactly.
export function expandImage(packed) {
  const count = packed[0];
  const words = new Uint16Array(WINDOW).fill(FILL);
  let src = 1 + 2 * count;
  for (let r = 0; r < count; r++) {
    const start = packed[1 + 2 * r], end = packed[2 + 2 * r];
    for (let a = start; a <= end; a++) words[a] = packed[src++];
  }
  return { words, src };
}

// The one invariant packing must never break: the loader's 16 blocks hold it,
// and expanding it gives back the flat image exactly.
export function checkPacked(img, packed) {
  const fail = [];
  if (packed.words.length > IMG_BLOCK_WORDS)
    fail.push(`packed image is ${packed.words.length} words, over the ${IMG_BLOCK_WORDS}-word (16-block) budget`);
  // The count lives in one word; the loader reads it into a 5-bit register.
  if (packed.ranges.length > 31) fail.push(`${packed.ranges.length} ranges do not fit the header counter`);
  const back = expandImage(packed.words).words;
  for (let a = 0; a < WINDOW; a++) {
    if (back[a] !== img.words[a]) {
      fail.push(`range expansion differs at 0x${a.toString(16)}: 0x${back[a].toString(16)} vs 0x${img.words[a].toString(16)}`);
      break;
    }
  }
  if (fail.length) throw new Error('packed boot image is not valid:\n  - ' + fail.join('\n  - '));
  return true;
}


// CRC-16/CCITT-FALSE over the flat image, low byte then high byte of each
// 16-bit word, MSB first inside each byte. The RTL loader uses exactly this.
export function crc16Bytes(bytes) {
  let crc = 0xFFFF;
  for (const b of bytes) {
    crc ^= (b & 0xFF) << 8;
    for (let i = 0; i < 8; i++) {
      crc = ((crc & 0x8000) ? ((crc << 1) ^ 0x1021) : (crc << 1)) & 0xFFFF;
    }
  }
  return crc & 0xFFFF;
}

export function crc16(words) {
  const bytes = [];
  for (const w of words) bytes.push(w & 0xFF, (w >> 8) & 0xFF);
  return crc16Bytes(bytes);
}

// Format-2 chapter table. Each entry names one destination:
//   word 0: seg[15:0], id[23:16]
//   word 1: base[15:0], srcPairStart[31:16]
//   word 2: wordCount[15:0], flags[31:16]  (bit 0 = source starts on the high half)
// The flat image itself is copied by the canonical payload pass, so it is not
// a table entry. The DS mirror and the system copy repeat source ranges on
// purpose.
export function chapterTable(img) {
  const entries = [];
  if (img.dictFree && img.dictFree > 0x3000) {
    entries.push({ id: 1, seg: 0x1000, base: 0x3000, src: 0x3000, count: img.dictFree - 0x3000 });
  }
  if (img.biosWindow) {
    entries.push({ id: 2, seg: 0x3000, base: 0x0000,
                   src: img.biosWindow.src, count: img.biosWindow.count });
  }
  for (const win of img.sysWindows ?? []) {
    entries.push({ id: 6, seg: 0x3000, base: win.base,
                   src: win.src, count: win.count });
  }
  for (const win of img.bdosWindows ?? []) {
    entries.push({ id: 3, seg: 0x4000, base: win.dst, src: win.src, count: win.len });
  }
  for (const r of img.headerRanges ?? []) {
    entries.push({ id: 4, seg: 0x1000, base: r.dst, src: r.src, count: r.len });
  }
  entries.push({ id: 5, seg: 0x1000, base: 0xFFC0, src: 0x4D20, count: 2 });
  entries.push({ id: 5, seg: 0x1000, base: 0xF000, src: 0x52C0, count: 0x86 });
  return entries.map((e) => ({
    ...e,
    srcPairStart: e.src >> 1,
    flags: e.src & 1,
  }));
}

export function crc16FlashHeader(words) {
  const bytes = [];
  for (let i = 0; i < FLASH_HDR_WORDS; i++) {
    const w = (i === 6 ? 0 : words[i]) >>> 0;
    bytes.push(w & 0xFF, (w >>> 8) & 0xFF, (w >>> 16) & 0xFF, (w >>> 24) & 0xFF);
  }
  return crc16Bytes(bytes);
}

// The user-flash image: a 64-word header, then the flat 16-bit image packed
// two words per 32-bit flash word. Format 1 keeps the legacy hardcoded-window
// header; format 2 adds the chapter table in header words 8.., word 5 = entry
// count, word 6 = header CRC (computed with word 6 read as zero), and word 2 =
// total 32-bit flash words. The payload CRC is unchanged.
export function flashImage(img, { format = img.format ?? FLASH_FORMAT } = {}) {
  const crc = crc16(img.words);
  const words = new Uint32Array(FLASH_HDR_WORDS + img.words.length / 2);
  words[0] = FLASH_MAGIC;
  words[1] = format;
  words[3] = crc;
  words[4] = parseInt(img.build.slice(0, 8), 16) >>> 0;
  if (format === FLASH_FORMAT_CHAPTERS) {
    const table = chapterTable(img);
    if (8 + table.length * 3 > FLASH_HDR_WORDS) throw new Error('chapter table does not fit the flash header');
    words[2] = words.length;
    words[5] = table.length;
    for (let i = 0; i < table.length; i++) {
      const e = table[i], o = 8 + i * 3;
      words[o] = ((e.id & 0xFF) << 16) | (e.seg & 0xFFFF);
      words[o + 1] = ((e.srcPairStart & 0xFFFF) << 16) | (e.base & 0xFFFF);
      words[o + 2] = ((e.flags & 0xFFFF) << 16) | (e.count & 0xFFFF);
    }
    words[6] = crc16FlashHeader(words);
  } else {
    words[2] = img.words.length;
    words[5] = 0; words[6] = 0; words[7] = 0;
  }
  for (let i = 0; i < img.words.length; i += 2) {
    words[FLASH_HDR_WORDS + i / 2] = (img.words[i] | (img.words[i + 1] << 16)) >>> 0;
  }
  return { words, crc };
}

// The installer ROM is sized at build time: 64 header words plus the 0x7000-word
// image packed two words per entry. Shorter images are padded with the erased
// value, so the on-die flash beyond the programmed words stays FILL.
export const INSTALLER_WORDS = 14400;

export function installerFlash(img) {
  const flash = flashImage(img);
  const out = new Uint32Array(INSTALLER_WORDS).fill(0xFFFFFFFF);
  for (let i = 0; i < Math.min(out.length, flash.words.length); i++) out[i] = flash.words[i];
  return out;
}

export function flashHex(flash) {
  const words = Array.isArray(flash) || flash instanceof Uint32Array ? flash : flash.words;
  return Array.from(words).map((w) => w.toString(16).padStart(8, '0')).join('\n') + '\n';
}

export function manifest(img) {
  const pack = D16D ? null : packImage({ words: img.words });
  return JSON.stringify({
    project: 'D16MINI',
    source: SOURCE_LABEL,
    defines: DEFINES,
    base: '0x00000',
    window: `0x${(WINDOW - 1).toString(16)}`,
    words: WINDOW,
    fill: '0xFFFF',
    dict_free: `0x${img.dictFree.toString(16)}`,
    bios_entry: `0x${img.biosEntry.toString(16)}`,
    bios_words: img.biosWords,
    stack_base: `0x${STACK_BASE.toString(16)}`,
    fpu: img.fpu,
    fpu_words: img.fpuWords,
    ps2_layouts: img.layouts,
    build: img.build,
    pack: pack ? {
      format: 'count, (start,end) pairs, payload ranges',
      words: pack.words.length,
      blocks: Math.ceil(pack.words.length / 1024),
      ranges: pack.ranges.length,
    } : null,
    flash: {
      format: (img.format === FLASH_FORMAT_CHAPTERS
        ? 'format 2: 64-word header with chapter table, then flat image'
        : 'format 1: 64-word header, then flat image') +
        ', two 16-bit words per 32-bit word',
      format_id: img.format,
      image_words: img.words.length,
      words: flashImage(img).words.length,
      installer_words: INSTALLER_WORDS,
      header_words: FLASH_HDR_WORDS,
      crc16: `0x${flashImage(img).crc.toString(16).padStart(4, '0')}`,
    },
    showcase: img.showcase ? {
      source: 'asm/showcase/showcase.asm + asm/showcase/flappy_game.asm',
      base: `0x${SHOWCASE_SEG_BASE.toString(16)}`,
      min: `0x${img.showcase.min.toString(16)}`,
      max: `0x${img.showcase.max.toString(16)}`,
      build: img.showcase.build,
    } : null,
    frogger: img.frogger ? {
      source: 'asm/showcase/frogger_demo.asm',
      base: `0x${FROGGER_SEG_BASE.toString(16)}`,
      segment: '0x0435',
      min: `0x${img.frogger.min.toString(16)}`,
      max: `0x${img.frogger.max.toString(16)}`,
      build: img.frogger.build,
    } : null,
    pacman: img.pacman ? {
      source: 'asm/showcase/pacman_map.asm + asm/showcase/pacman_game.asm',
      base: `0x${PACMAN_SEG_BASE.toString(16)}`,
      segment: '0x0433',
      min: `0x${img.pacman.min.toString(16)}`,
      max: `0x${img.pacman.max.toString(16)}`,
      code_end: `0x${img.pacman.codeEnd.toString(16)}`,
      build: img.pacman.build,
    } : null,
  }, null, 2) + '\n';
}

// --------------------------------------------------------------------------
function argValue(name, fallback) {
  const hit = process.argv.find((a) => a === name || a.startsWith(`${name}=`));
  if (!hit) return fallback;
  if (hit === name) return true;
  return hit.slice(name.length + 1);
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const img = buildImage();
  checkImage(img);
  const outDir = path.resolve(ROOT, String(argValue('--out', 'artifacts/image')));
  const check = argValue('--check', false);
  // The packed 16-block BSRAM image exists only for the packed console. The
  // D16D user-flash build does not load it (the kernel with the gfx additions is
  // over the 16-block budget); its state is the flat 28K flash image.
  const kernel = { words: new Uint16Array(img.words.length).fill(FILL) };
  kernel.words.set(img.words);
  if (!check) {
    fs.mkdirSync(outDir, { recursive: true });
    fs.writeFileSync(path.join(outDir, 'image.hex'), imageHex(kernel));
    fs.writeFileSync(path.join(outDir, 'image.mi'), imageMi(kernel));
    if (!D16D) {
      const packed = packImage(kernel);
      checkPacked(kernel, packed);
      fs.writeFileSync(path.join(outDir, 'image-packed.hex'),
                       imageHex({ words: packed.words }));
    } else {
      // The D16D image is user-flash only; do not leave a stale packed image
      // from an earlier build where the flash bitstream might find it.
      try { fs.unlinkSync(path.join(outDir, 'image-packed.hex')); } catch { /* none */ }
    }
    fs.writeFileSync(path.join(outDir, 'image.manifest.json'), manifest(img));
    // The DVI text renderer reads its font with $readmemh too; keep it beside
    // the image so the Gowin include path and the board sims both find it.
    fs.copyFileSync(path.join(ROOT, 'rtl', 'dvi', 'font8x15.hex'),
                    path.join(outDir, 'font8x15.hex'));
    // The tile engine's 32-word 4bpp bank and its palette, generated from the
    // same 8x15 font so the text console and the tile console cannot drift.
    writeTileFont(outDir);   // ttyp0 8x15 regular + italic pages
    writeBirdSprite(outDir);
    // PS/2 Set-2 -> ASCII map: a BSRAM pROM read by rtl/ps2_rx.sv.
    writePs2Layouts(outDir);
    // The same words serve the on-die installer fallback and the config-flash
    // boot image at 0x080000.
    const installerWords = installerFlash(img);
    fs.writeFileSync(path.join(outDir, 'image.flash.hex'), flashHex(installerWords));
    // Full 76 KB boot image for config-flash 0x080000 (and the installer's
    // User Flash Initialization): the installer's 14,400 words at 0, 0xFF
    // beyond, little-endian.
    const BOOT_BYTES = 0x13000;   // 608 Kbit
    const bootImage = Buffer.alloc(BOOT_BYTES, 0xFF);
    for (let i = 0; i < installerWords.length && i * 4 + 4 <= BOOT_BYTES; i++)
      bootImage.writeUInt32LE(installerWords[i] >>> 0, i * 4);
    fs.writeFileSync(path.join(outDir, 'image.flash.bin'), bootImage);
  }
  const kb = (img.words.length * 2 / 1024).toFixed(0);
  console.log(`boot image: ${img.words.length} words (${kb} KiB), fill 0xFFFF, build ${img.build}`);
  console.log(`  dict_free 0x${img.dictFree.toString(16)}  BIOS 0x${img.biosEntry.toString(16)} (${img.biosWords} words)  stacks 0x${STACK_BASE.toString(16)}`);
  console.log(`  outside the window (dropped: the board does not back it): ${img.outOfWindow.map((a) => '0x' + a.toString(16)).join(', ') || 'none'}`);
  if (D16D) {
    console.log('  packed: not built (D16D user-flash image; the gfx kernel is over 16 blocks)');
  } else {
    const pack = packImage(kernel);
    console.log(`  packed: ${pack.ranges.length} ranges, ${pack.words.length} words ` +
                `(${Math.ceil(pack.words.length / 1024)} BSRAM blocks of ${IMG_BLOCK_WORDS / 1024})`);
  }
  const flash = flashImage(img);
  console.log(`  boot image: ${flash.words.length} x 32-bit words, installer ${INSTALLER_WORDS}, CRC16 0x${flash.crc.toString(16).padStart(4, '0')}`);
  console.log(`  config-flash boot file: image.flash.bin (0x13000 = 608 Kbit, 0xFF padded)`);
  if (!check) {
    const files = D16D
      ? 'image.hex, image.mi, image.flash.hex, image.flash.bin, image.manifest.json'
      : 'image.hex, image-packed.hex, image.mi, image.flash.hex, image.flash.bin, image.manifest.json';
    console.log(`  wrote ${path.relative(ROOT, outDir)}/${files}`);
  }
  else console.log('  --check: nothing written');
}
