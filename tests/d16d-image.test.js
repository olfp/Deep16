// Browser D16D image builder vs scripts/make_image.mjs. The browser version is
// code only; graphics are the flash blob, not part of this image. Flappy,
// Frogger and Pac-Man are flash slices, so the image carries only the menu.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { ROOT, makeIncludeResolver } from './helpers.js';
import { flappyArtPack, pacmanArtPack, froggerArtPack } from '../scripts/make_tile_font.mjs';
import { layoutWords } from '../scripts/make_ps2map.mjs';

process.env.D16NANO = '1';
process.env.D16D = '1';
process.env.D16SEG = '1';
const { buildImage, flashImage, crc16FlashHeader, FLASH_FORMAT, FLASH_FORMAT_CHAPTERS } =
  await import('../scripts/make_image.mjs');

for (const f of ['js/deep16_assembler.js', 'js/deep16_linker.js', 'js/deep16_d16d_image.js']) {
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, f), 'utf8'), { filename: f });
}
const Deep16D16DImage = vm.runInThisContext('Deep16D16DImage');

const kernel = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
const softfloat = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
const forthFloat = fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8');
const bdosBlock = fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8');
const illBlock = fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8');
const showcase = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'showcase.asm'), 'utf8');
const flappy = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'flappy_game.asm'), 'utf8');
const flappyDefs = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'flappy_defs.asm'), 'utf8');
const pacmanMap = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_map.asm'), 'utf8');
const pacmanGame = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_game.asm'), 'utf8');
const frogger = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'frogger_demo.asm'), 'utf8');

const packs = { flappy: flappyArtPack(), pacman: pacmanArtPack(), frogger: froggerArtPack() };
const sources = { kernel, softfloat, forthFloat, bdosBlock, illBlock, showcase, flappy, flappyDefs,
                  pacmanMap, pacmanGame, frogger, packs,
                  resolveInclude: makeIncludeResolver(ROOT) };

test('browser builder matches the Node D16D image word for word', () => {
  const node = buildImage();
  const browser = Deep16D16DImage.build(sources);
  // `image_build_id` is a build stamp: make_image patches it into the DS cell,
  // the browser builder has no source hash to patch. Everything else must match.
  const idCell = Deep16D16DImage.assembleNano({
    kernel, softfloat, forthFloat, bdosBlock, illBlock, defines: { D16D: 1 },
    resolveInclude: makeIncludeResolver(ROOT),
  }).result.symbols.image_build_id;
  const a = Array.from(browser.words);
  const b = Array.from(node.words);
  for (const [i, cell] of [[idCell, 'lo'], [idCell + 1, 'hi']]) {
    assert.equal(b[i], node.words[i], `node carries the ${cell} build id`);
    a[i] = b[i] = 0;
  }
  assert.deepEqual(a, b);
  assert.deepEqual(browser.outOfWindow, node.outOfWindow);
  assert.deepEqual(Array.from(browser.bdos.words), Array.from(node.bdos.words),
                   'BDOS chapter matches');
  assert.deepEqual(Array.from(browser.sys.words), Array.from(node.sys.words),
                   'system chapter matches');
  assert.deepEqual(Array.from(browser.bios.words), Array.from(node.bios.words),
                   'BIOS chapter matches');
  assert.equal(browser.dictFree, node.dictFree);
  assert.equal(browser.biosEntry, node.biosEntry);
  assert.deepEqual(
    [...browser.showcase.words].sort((a, b) => a[0] - b[0]),
    [...node.showcase.words].sort((a, b) => a[0] - b[0]), 'menu block matches');
  assert.deepEqual(browser.pacman.words, node.pacman.words, 'pacman block matches');
  assert.equal(browser.fpu, true, 'the browser build carries the FPU library');
  assert.equal(node.fpu, true, 'the Node build carries the FPU library');
  assert.equal(browser.fpuWords, true, 'the browser build carries the Forth words');
  assert.equal(node.fpuWords, true, 'the Node build carries the Forth words');
  // BIOS and system chapters are staged into free flat source runs and copied
  // to CS=0x3000 by the format-2 chapter table.
  assert.equal(node.words[node.biosWindow.src], node.bios.words[0], 'BIOS staged at its chapter offset');
  assert.equal(browser.sys.words[0x1000], node.sys.words[0x1000], 'system chapter entry matches');
  assert.equal(browser.symbols.h_fdot, 0x417D, 'the Forth header block starts at 0x417D');
  assert.equal(browser.symbols.h_fexp, 0x42ED, 'fexp/flog headers end the 0x417D block');
  assert.equal(browser.words[browser.symbols.forth_wl], browser.headerMap.h_shellcmd,
               'forth_wl names the newest built-in header (shell-cmd)');
  assert.notEqual(node.words[0x417D], 0xFFFF, 'the Forth float headers are in the image');
  assert.equal(node.words[node.sysWindows[0].src], node.sys.words[node.sysWindows[0].base], 'system staged');
  assert.equal(node.words[0x00B5], node.bdosCore.words[0xB5], 'the core tail is staged');
  assert.notEqual(node.words[0x3FE9], 0xffff, 'the literal scanner is in the image');
  assert.equal(browser.symbols.scan_float, 0x3FE9, 'the literal scanner starts at 0x3FE9');
  assert.deepEqual(node.collisions, [], 'staging only uses free flat words');
});

test('the showcase does not overwrite any live kernel word', () => {
  const node = buildImage();
  // The menu is laid sparsely over 0x4D34..0x547F. A write over a real kernel
  // word silently replaces it: serial-read used to sit at 0x4E42, under the
  // menu, and xmodem died on the first SOH. The build reports every such hit.
  assert.deepEqual(node.collisions, [], 'no showcase word lands on kernel code');
  assert.equal(node.words[0x4400], 0x89a0, 'serial-read is intact at its new home');
  assert.equal(node.words[0x444e], 0x4400, 'its header points at it');
});

test('the slice blocks are built with their load segments', () => {
  const browser = Deep16D16DImage.build(sources);
  assert.equal(browser.flappy.seg, 0x5000);
  assert.equal(browser.frogger.seg, 0x5000);
  assert.equal(browser.pacman.seg, 0x5000);
  assert.equal(browser.flappy.words[0][0], 0, 'flappy starts at its entry');
  assert.equal(browser.frogger.words[0][0], 0, 'frogger starts at its entry');
  assert.ok(browser.flappy.codeMax < 0x1000, 'flappy code ends below the pack');
  assert.ok(browser.frogger.codeMax < 0x1000, 'frogger code ends below the pack');
  assert.ok(browser.frogger.max > 0x1000, 'the frogger pack rides at 0x1000');
});

test('the image is code plus the showcase, not graphics', () => {
  const browser = Deep16D16DImage.build(sources);
  assert.equal(browser.words.length, 0x7000);
  assert.equal(browser.outOfWindow.includes(0xF0064), true, 'echo cell is outside the window');
  for (let a = 0xF3000; a <= 0xF3000 + 32; a++) {
    assert.equal(browser.words[a], undefined);
  }
});

test('the BIOS scatter carries the FPU library to segment 0x3000', () => {
  const image = Deep16D16DImage.build(sources);
  const memory = [];
  Deep16D16DImage.scatterD16SEG(image.words, { bdos: image.bdos, sys: image.sys, bios: image.bios, memory, headerRanges: image.headerRanges, dictFree: image.dictFree });
  assert.notEqual(image.bdos.words[0], 0xFFFF, 'the BDOS entry is in the chapter');
  assert.equal(memory[0x40000 + 0], image.bdos.words[0],
               'the scatter placed the BDOS chapter at 0x40000');
  const bsym = image.bios.symbols;
  const ssym = image.sys.symbols;
  assert.equal(memory[0x30000], image.bios.words[0], 'BIOS entry at CS:0');
  assert.equal(memory[0x30000 + bsym.bios_text_attr], 0x8000, 'BIOS-owned text attribute cell');
  assert.equal(memory[0x30000 + ssym.f_unpack], image.sys.words[ssym.f_unpack], 'f_unpack at system base');
  assert.equal(memory[0x30000 + ssym.fexp32], image.sys.words[ssym.fexp32], 'fexp32 in system copy');
  assert.equal(memory[0x30000 + ssym.ill_handler], image.sys.words[ssym.ill_handler], 'ILL handler');
  assert.equal(memory[0x30000 + bsym.bios_div16_call], image.bios.words[bsym.bios_div16_call],
               'BIOS division copy');
});

test('a broken kernel reports the assembler error', () => {
  assert.throws(() => Deep16D16DImage.build({ ...sources, kernel: 'NOT A WORD' }),
                /kernel does not assemble/);
});

test('the browser image builder forwards a browser include map', () => {
  const image = Deep16D16DImage.assembleNano({
    kernel: '.org 0\n.include "asm/tiny.asm"\n',
    includeFiles: { 'asm/tiny.asm': '  .word 0xBEEF\n' },
  });
  assert.equal(image.result.success, true, image.result.errors.join('; '));
  assert.equal(image.words[0], 0xBEEF);
});

test('missing showcase sources are rejected', () => {
  assert.throws(() => Deep16D16DImage.build({ kernel }), /showcase source/);
});

test('the board loader stages both chapters in free flat words', () => {
  const image = Deep16D16DImage.build(sources);
  assert.equal(image.bdosWindows.length, 4, 'four BDOS core windows');
  for (const win of image.bdosWindows) {
    for (let i = 0; i < win.len; i++) {
      assert.equal(image.words[win.src + i], image.bdosCore.words[win.dst + i],
                   `BDOS window 0x${win.src.toString(16)} + ${i}`);
    }
  }
  assert.equal(image.biosWindows.length, 1, 'one BIOS chapter source window');
  assert.equal(image.biosWindows[0].count, image.biosWords, 'BIOS window count');
  for (let i = 0; i < image.biosWindows[0].count; i++) {
    assert.equal(image.words[image.biosWindows[0].src + i], image.bios.words[i], `BIOS stage ${i}`);
  }
  for (const win of image.sysWindows) {
    for (let i = 0; i < win.count; i++) {
      assert.equal(image.words[win.src + i], image.sys.words[win.base + i],
                   `system stage 0x${(win.base + i).toString(16)}`);
    }
  }
  assert.deepEqual(image.collisions, [], 'staging claims only free flat words');
});


test('the D16D flash header uses the format-2 chapter table', () => {
  const image = buildImage();
  const flash = flashImage(image);
  assert.equal(flash.words[1], FLASH_FORMAT_CHAPTERS, 'format 2');
  assert.equal(flash.words[2], flash.words.length, 'word 2 is the total 32-bit words');
  assert.equal(flash.words[5], 18, 'DS, BIOS, six system, four BDOS, four header and two data entries');
  assert.equal(flash.words[6], crc16FlashHeader(flash.words), 'header CRC');
  // First entry: the DS mirror at seg 0x1000, base/src pair 0x3000/0x1800.
  assert.equal(flash.words[8] & 0xFFFF, 0x1000);
  assert.equal(flash.words[8] >>> 16, 1);
  assert.equal(flash.words[9] & 0xFFFF, 0x3000);
  assert.equal(flash.words[9] >>> 16, 0x1800);
  assert.equal(flash.words[10] & 0xFFFF, image.dictFree - 0x3000);
  assert.equal(flash.words[10] >>> 16, 0);
  // The second entry is the BIOS chapter at CS=0x3000, base 0.
  assert.equal(flash.words[11] & 0xFFFF, 0x3000);
  assert.equal(flash.words[11] >>> 16, 2);
  assert.equal(flash.words[12] & 0xFFFF, 0x0000);
  assert.equal(flash.words[13] & 0xFFFF, image.biosWords);
  // The BDOS windows follow the DS, BIOS and system entries.
  const bdosAt = 8 + (2 + image.sysWindows.length) * 3;
  assert.equal(flash.words[bdosAt] & 0xFFFF, 0x4000);
  assert.equal(flash.words[bdosAt + 1] & 0xFFFF, 0x0000);
  assert.equal(flash.words[bdosAt + 2] & 0xFFFF, 0xC5);
  const legacy = flashImage(image, { format: FLASH_FORMAT });
  assert.equal(legacy.words[1], FLASH_FORMAT, 'format 1 still available');
  assert.equal(legacy.words[2], image.words.length);
  assert.equal(legacy.words[6], 0);
});

test('the format-2 table scatters the same chapters as the direct overlay', () => {
  const image = Deep16D16DImage.build(sources);
  const direct = [];
  const table = [];
  Deep16D16DImage.scatterD16SEG(image.words, { bdos: image.bdosCore, sys: image.sys, bios: image.bios, memory: direct, headerRanges: image.headerRanges, dictFree: image.dictFree });
  Deep16D16DImage.scatterD16SEG(image.words, { table: image.chapterTable, memory: table });
  for (const address of [0x13000, 0x30000, 0x30000 + image.bios.symbols.bios_f25,
                         0x30000 + image.bios.symbols.bios_f26,
                         0x30000 + image.bios.symbols.bios_f27,
                         0x30000 + image.sys.symbols.i2f, 0x30000 + image.sys.symbols.fexp32,
                         0x40000, 0x400B5, 0x401EA, 0x40588, 0x406D2]) {
    assert.equal(table[address], direct[address], `address 0x${address.toString(16)}`);
  }
});
