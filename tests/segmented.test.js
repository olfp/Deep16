// The segmented map (`D16SEG`) in the JS core.
//
// The tile/user-flash build no longer runs from the flat 24K image: the loader
// scatters the data and the BIOS into segments (rtl/flash/flash_boot.sv), and
// the kernel runs with CS=0, DS=0x1000, SS=0x2000, BIOS CS=0x3000. Nothing else
// covers that map, so this boots the same scattered memory in the JS core and
// exercises the parts the map can break: the dictionary, the data stack, the
// return stack, the SD driver and source loaded from a card.
//
// The scatter below mirrors the format-2 loader with D16SEG:
//   - the flat kernel image at 0x00000
//   - kernel data at DS=0x1000
//   - the BIOS chapter at CS=0x3000:0 and the dense system chapter at SYS_BASE
// The rest of PSRAM is erased (0xFFFF), like the model and a fresh part.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { assemble, bdosBlockImage, biosBlockImage, loadBrowserScripts, MEM_WORDS, ROOT, placeSys, sysBlockImage, makeIncludeResolver } from './helpers.js';
import { buildSlices, SCREEN_BASE, SLICE_WORDS } from '../scripts/make_slices.mjs';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_linker.js',
                   'js/deep16_d16d_image.js', 'js/deep16_simulator.js');

const WINDOW = 0x7000;
const DS_SEG = 0x1000;
const SS_SEG = 0x2000;
const BIOS_SEG = 0x3000;
// The return stack is a DS window: LD/ST through DS is the only way the kernel
// reaches it, so it cannot be a segment of its own.
const RSTACK_TOP = 0x2ff0;

const kernelSource = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
const kernel = assemble(kernelSource,
                        // D16D matches the board build; `text_attr` is the cell
                        // the catalog's ATTR words write (see the check below).
                        { defines: { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1, D16D: 1,
                                     CONSOLE_MIRROR: 1 } });
// The board image, with the built-in headers and high DS cells relocated the
// same way the loader and the Node builder do it.
const softfloat = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
const forthFloat = fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8');
const bdosBlock = fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8');
const illBlock = fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8');
const relocated = globalThis.Deep16D16DImage.assembleNano({
  kernel: kernelSource, softfloat, forthFloat, bdosBlock, illBlock,
  defines: { D16D: 1, CONSOLE_MIRROR: 1 },
  resolveInclude: makeIncludeResolver(ROOT),
});
const sym = relocated.result.symbols;
const imageWords = relocated.words;
const biosChapter = biosBlockImage(kernel._biosDefines);

function scattered() {
  const mem = new Array(MEM_WORDS).fill(0xffff);
  globalThis.Deep16D16DImage.scatterD16SEG(imageWords, {
    bios: relocated.bios, sys: relocated.sys, memory: mem,
    headerRanges: relocated.headerRanges, dictFree: sym.dict_free,
  });
  placeBdosCore(mem);
  return mem;
}

// The boot image stages only the read-slice core. Patch the dispatch table
// the same way the image builder does, so a call to anything else before
// bd returns the BDOS error result instead of running erased words.
function placeBdosCore(mem) {
  // buildMemory already drops the full chapter at 0x40000; erase it so this
  // harness really starts with only the boot core.
  for (let a = 0x40000; a < 0x50000; a++) mem[a] = 0xffff;
  const b = bdosBlockImage();
  const words = new Array(0x10000).fill(0xffff);
  for (const c of b.memoryChanges) words[c.address] = c.value & 0xffff;
  const table = b.symbols.BDOS_JTABLE;
  const unknown = b.symbols.bdos_unknown;
  const count = b.symbols.BDOS_FN_COUNT ?? 30;
  for (let fn = 0; fn < count; fn++) {
    if (fn !== 0 && fn !== 11) words[table + fn] = unknown;
  }
  for (const [from, to] of [[0x0000, 0x00C5], [0x01EA, 0x0207],
                            [0x0588, 0x05C7], [0x06D2, 0x06D5]]) {
    for (let a = from; a < to; a++) mem[0x40000 + a] = words[a];
  }
}

const slices = buildSlices({ wp: false });
const helloFirst = slices.manifest.objects.hello.first;
const pingFirst = slices.manifest.objects.ping.first;
const utilitiesFirst = slices.manifest.objects.utilities.first;
const lilaFirst = slices.manifest.objects.lila.first;
// Scratch sectors start after the committed image, so editor tests never
// flush over a game, sample or source slice.
const SCRATCH_FIRST = slices.words.length / SLICE_WORDS;
const scratch = (n = 0) => SCRATCH_FIRST + n;
// One word of a game block, addressed by its offset in the loaded segment.
function blockWord(name, off) {
  const man = slices.manifest.objects[name];
  const p = 5 + off;                       // payload: 5 header words, then block
  const n = Math.floor(p / 2040);
  const o = p % 2040;
  return slices.words[(man.first + n) * SLICE_WORDS + 8 + o];
}
const sim = new globalThis.Deep16Simulator();
sim.loadProgram(scattered());
sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
sim.segmentRegisters.CS = 0xffff;   // the boot ROM zeroes DS/SS and enters 0:0x0100
sim.running = true;

let out = '';
function step(n) {
  for (let i = 0; i < n; i++) {
    if (!sim.running) return false;
    sim.step();
    if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
  }
  return true;
}

// Type a line and run until the prompt comes back, or the cap runs out.
function line(text, cap = 40_000_000) {
  const from = out.length;
  for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  for (let i = 0; i < cap; i++) {
    step(1);
    if (!sim.running) break;
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  return out.slice(from);
}

// The number a `... . cr` line printed, after the echoed input.
function number(echoed, text) {
  const rest = echoed.slice(echoed.lastIndexOf(text) + text.length);
  const m = rest.match(/^\s+(-?\d+)\s+\r?\n/);
  assert.ok(m, `no number after ${JSON.stringify(text)} in ${JSON.stringify(echoed)}`);
  return Number(m[1]);
}

let bannerHere = null;
const boot = (() => {
  // The boot compiles the SD driver and the whole catalog from flash with the
  // Forth interpreter (find is a linear scan, so the cost grows with the
  // dictionary): 22M steps today, and the cap leaves headroom for a few more
  // catalog slices. Record `here` at the banner, before the Forth utilities
  // load, so the free count can be checked against the here it printed.
  for (let i = 0; i < 60_000_000 && !out.endsWith('shell> ') && !out.endsWith('\n> '); i++) {
    step(1);
    if (bannerHere === null && out.includes(' free')) {
      bannerHere = sim.memory[(DS_SEG << 4) + sym.dp_var];
    }
  }
  // The board boots into the resident shell; enter the Forth REPL once for
  // the Forth-level tests that follow.
  if (out.endsWith('shell> ')) {
    for (const ch of 'forth\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    for (let i = 0; i < 120_000_000 && !out.endsWith('\n> '); i++) {
      step(1);
      if (bannerHere === null && out.includes(' free')) {
        bannerHere = sim.memory[(DS_SEG << 4) + sym.dp_var];
      }
    }
  }
  return out;
})();
// The kernel's cells live in DS=0x1000, not in the flat copy the assembler wrote
// at 0x0000-0x5FFF, so every symbol read has to go through the segment.
const ds = (addr) => sim.memory[(DS_SEG << 4) + addr];
const here = () => ds(sym.dp_var);
const limit = () => ds(sym.dict_limit_var);

test('the scattered image boots into the segmented map', () => {
  assert.match(boot, /Hello DeepForth!/);
  assert.equal(sim.segmentRegisters.DS, DS_SEG, 'DS');
  assert.equal(sim.segmentRegisters.SS, SS_SEG, 'SS');
  assert.equal(ds(sym.rp0_base), RSTACK_TOP, 'return stack top');
  assert.equal(ds(sym.rp_ptr), RSTACK_TOP, 'return stack pointer');
  assert.equal(ds(sym.sp_top), 0xf000, 'data stack top');
  assert.equal(ds(sym.dict_base_var), sym.dict_free, 'dictionary base is dict_free');
});

test('the dictionary is the PSRAM segment and reports its free count', () => {
  assert.ok(bannerHere !== null, 'the banner printed the free count');
  assert.ok(boot.includes(`${limit() - bannerHere} free`),
            'the summary prints free = limit - here at the banner');
  assert.ok(here() >= sym.dict_free && here() < limit(), 'here is inside the dictionary range');
});

test('boot hides every sprite', () => {
  // A reset does not reset the sprite engine, so the boot path clears all 64
  // OAM descriptors. Without it a game sprite (the Frogger frog) survives a
  // reset above the console.
  for (let i = 0; i < 128; i++) {
    assert.equal(sim.memory[0xf6000 + i] & 0xffff, 0, `OAM word ${i}`);
  }
});

test('sprites-off clears every OAM descriptor', () => {
  for (let i = 0; i < 128; i++) sim.memory[0xf6000 + i] = 0xbeef;
  const t = line('sprites-off');
  assert.match(t, / ok/);
  for (let i = 0; i < 128; i++) assert.equal(sim.memory[0xf6000 + i], 0, `OAM word ${i}`);
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES is the I/O segment again');
});

test('reset-gfx restores the console scene after a game dirties it', () => {
  const DEFAULT = [0x00, 0xff, 0xe0, 0x1c, 0x03, 0xfc, 0x1f, 0xe3,
                   0x92, 0xb6, 0x6d, 0xdb, 0xe9, 0xd3, 0xfe, 0xff];
  for (let i = 0; i < 128; i++) sim.memory[0xf6000 + i] = 0xbeef;
  for (let i = 0; i < 0x200; i++) sim.memory[0xf6080 + i] = 0x55;
  for (let i = 0; i < 2132; i++) sim.memory[0xf1000 + i] = 0x1234;
  sim.memory[0xf2002] = 5;
  sim.memory[0xf2004] = 8;
  sim.memory[0xf2006] = 15;
  sim.memory[0xf2008] = 3;
  sim.memory[0xf200a] = 0x0f00;
  sim.memory[0xf200c] = 0x0100;
  sim.memory[0xf200e] = 40;
  sim.memory[0x30000 + sym.bios_text_attr] = 0xdc00;

  const t = line('reset-gfx');
  assert.match(t, / ok/);

  for (let i = 0; i < 128; i++) assert.equal(sim.memory[0xf6000 + i], 0, `OAM word ${i}`);
  for (let set = 0; set < 8; set++) {
    for (let bank = 0; bank < 4; bank++) {
      for (let e = 0; e < 16; e++) {
        const want = bank === 3 ? 0 : DEFAULT[e];
        assert.equal(sim.memory[0xf6080 + set * 64 + bank * 16 + e], want,
                     `palette set ${set} bank ${bank} entry ${e}`);
      }
    }
  }
  // reset-gfx restores the graphics scene without clearing the tilemap: the
  // sentinel cells beyond the command line must still be intact.
  for (let r = 20; r < 26; r++) for (let c = 0; c < 82; c++) {
    assert.equal(sim.memory[0xf1000 + r * 82 + c], 0x1234, `tilemap ${r},${c} preserved`);
  }
  assert.equal(sim.memory[0xf2002], 0, 'control 1 row offset');
  assert.equal(sim.memory[0xf2004], 0, 'control 2 scroll_x');
  assert.equal(sim.memory[0xf2006], 0, 'control 3 scroll_y');
  assert.equal(sim.memory[0xf2008], 0, 'control 4 write/display page');
  assert.equal(sim.memory[0xf200a], 0, 'control 5 scene');
  assert.equal(sim.memory[0xf200c], 0, 'control 6 per-row scroll/window');
  assert.equal(sim.memory[0xf200e], 0, 'control 7 raster line');
  assert.equal(sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF, 0x8000, 'console text attribute reset');
  assert.ok(sim.running);
});

test('cls clears both tilemap banks and homes the console', () => {
  for (let i = 0; i < 2132; i++) sim.memory[0xf1000 + i] = 0x1234;
  sim.memory[0xf2000] = 0xbeef;
  sim.memory[0xf2002] = 7;
  sim.memory[0xf2008] = 1;
  const t = line('cls');
  assert.match(t, / ok/);
  // cls returns, then the interpreter prints " ok" on the cleared map; rows
  // below that (the rest of the fresh screen) must all be zero.
  for (let r = 2; r < 26; r++) for (let c = 0; c < 82; c++) {
    assert.equal(sim.memory[0xf1000 + r * 82 + c], 0, `tilemap ${r},${c} cleared`);
  }
  assert.equal(sim.memory[0xf2000] & 1, 1, 'control 0: cursor enabled after cls');
  assert.notEqual(sim.memory[0xf2000], 0xbeef, 'control 0 rewritten by cls');
  assert.equal(sim.memory[0xf2002], 0, 'control 1 row offset cleared');
  assert.equal(sim.memory[0xf2008], 0, 'control 4 write/display page 0');
  assert.ok(sim.running);
});

test('reset-audio silences the BIOS sound state, I2S, audio IRQ and sample window', () => {
  // Dirty every audio source: an active effect, a streaming state, I2S
  // enabled with FIFO data/IRQ, an enabled audio IRQ source and a running
  // sample-player window.
  sim.memory[0x30000 + sym.sfx_frames] = 40;
  sim.memory[0x30000 + sym.sfx_filt] = 0x1234;
  sim.memory[0x30000 + sym.sfx_stream] = 1;
  sim.memory[0x30000 + sym.sfx_lfsr] = 0xABCD;
  sim.memory[0x30000 + sym.sfx_env] = 0x2000;
  sim.memory[0x30000 + sym.sfx_phase] = 9;
  for (let i = 0; i < 5; i++) sim.memory[0xE0000 + i] = 0x100 + i;
  sim.i2sWrite(0, 0x1234);
  sim.i2sWrite(0, 0x5678);
  sim.i2sWrite(2, 9);                 // enable + FIFO-low IRQ
  sim.sicEnable |= 4;
  sim.sicPending |= 4;

  const t = line('reset-audio');
  assert.match(t, / ok/);
  for (const name of ['sfx_frames', 'sfx_filt', 'sfx_stream', 'sfx_lfsr', 'sfx_env', 'sfx_phase']) {
    assert.equal(sim.memory[0x30000 + sym[name]], 0, `${name} cleared`);
  }
  for (let i = 0; i < 5; i++) assert.equal(sim.memory[0xE0000 + i], 0, `sound window ${i} cleared`);
  assert.equal(sim.i2s.enable, false, 'I2S disabled');
  assert.equal(sim.i2s.irqEnable, false, 'FIFO-low IRQ disabled');
  assert.equal(sim.i2s.loop, false, 'loop cleared');
  assert.equal(sim.i2s.count, 0, 'FIFO reset');
  assert.equal(sim.i2s.underrun, false, 'underrun cleared');
  assert.equal(sim.sicEnable & 4, 0, 'SIC audio source disabled');
  assert.equal(sim.sicPending & 4, 0, 'SIC audio pending cleared');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES is the I/O segment again');
  assert.ok(sim.running);
});

test('the config flash identifies and the directory is readable', () => {
  // The boot loader brings up start and base from the config flash; the
  // directory still lists every object, including the on-demand utilities.
  assert.match(boot, /> /);
  const id = line('cf-id');
  assert.match(id, /85 60 16/);
  const d = line('dir');
  assert.match(d, /hello/);
  assert.match(d, /base/);
  assert.match(d, /graphics/);
  assert.match(d, /sd-expansion/);
  assert.match(d, /utilities/);
  assert.match(d, /\/TXT/);
  assert.match(d, /\/BIN/);
  assert.match(d, /\/SYS/);
});

test('load reads a source slice by name', () => {
  const t = line('load hello');
  assert.match(t, /Loading hello/);
  assert.match(line('hello'), /hello from the user flash/);
  assert.ok(sim.running);
});

test('the assembly block reader streams a whole slice', () => {
  // cf-burst is the kernel primitive behind cf-read-burst; it reads 4 KB
  // through the SPI master. Compare the header and first payload word with
  // the flash model. The hello source starts at helloFirst.
  const off = SCREEN_BASE + helloFirst * 4096;
  const header = sim.spiFlash.mem[off] | (sim.spiFlash.mem[off + 1] << 8);
  const payload = sim.spiFlash.mem[off + 16] | (sim.spiFlash.mem[off + 17] << 8);
  const t1 = `${helloFirst} 0xA0 + slice-buf cf-burst slice-buf @ . cr`;
  assert.equal(number(line(t1), t1), header);
  const t2 = 'slice-buf 8 cells + @ . cr';
  assert.equal(number(line(t2), t2), payload);
  assert.ok(sim.running);
});

test('screen loads the hello slice', () => {
  assert.match(line(`${helloFirst} screen`), / ok/);
  assert.match(line('hello'), /hello from the user flash/);
  assert.ok(sim.running);
});

test('a failed load stops the chain and leaves the console alive', () => {
  // A source slice with a bad word in the middle: the first line must run,
  // the error must stop the load, and the line after the error must not run
  // at all.  The console must stay usable: an error in an evaluated text
  // used to leave the evaluation depth standing, and the next line then
  // resumed the abandoned thread of the load, so the rest of the source ran
  // after the error.
  const s = scratch(7);
  line(`${s} 0x0C slice-create`);
  // The payload starts at cell 8 of the slice: 123 . cr, then the bad word,
  // then 456 . cr, with a line feed after each line.
  line('s" 123 . cr" slice-buf 8 cells + swap move');
  line('s" nosuchword" slice-buf 17 cells + swap move');
  line('s" 456 . cr" slice-buf 28 cells + swap move');
  line('10 slice-buf 16 cells + c!');
  line('10 slice-buf 27 cells + c!');
  line('slice-flush');
  const loaded = line(`${s} screen`);
  assert.match(loaded, /123/, 'the line before the error ran');
  assert.match(loaded, /undefined word/, 'the error is reported');
  assert.doesNotMatch(loaded, /456/, 'the line after the error did not run');
  const after = line('7 8 + . cr');
  assert.match(after, /15/, 'the console still works');
  assert.doesNotMatch(after, /456/, 'the abandoned load did not resume');
  assert.ok(sim.running);
});

test('a slice payload can be printed from flash to the terminal', () => {
  // `slice` reads the 4 KB sector into slice-buf; the payload starts at cell 8.
  // The manifest length, not 2040: the latter would print the LF padding too.
  const echoed = line(`${helloFirst} slice 8 cells + ${slices.manifest.objects.hello.chars} type`);
  assert.match(echoed, /hello from the user flash/);
  assert.ok(sim.running);
});

test('a slice created and flushed reads back and enters the directory', () => {
  // A scratch sector past the image: a flushed slice overwrites its whole
  // sector. Type 0x0C is a block screen.
  const s = scratch();
  const typeCmd = `${s} slice slice-type . cr`;
  line(`${s} 0x0C slice-create`);
  line('s" test" slice-name!');
  line('slice-flush');
  assert.equal(number(line(typeCmd), typeCmd), 0x0C);
  line(`${s} dir-add`);
  assert.match(line('dir'), /test/);
  assert.equal(number(line('s" test" find . cr'), 's" test" find . cr'), s);
  assert.ok(sim.running);
});

// Type a command line, then queue raw keys for a word that reads `key` (the
// slice editor). The command's CR goes first, so the keys stay in the FIFO
// until the editor starts.
function lineWithKeys(text, keys, cap = 60_000_000) {
  const from = out.length;
  for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  for (const k of keys) sim.kbdBuffer.push(k);
  for (let i = 0; i < cap; i++) {
    step(1);
    if (!sim.running) break;
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  return out.slice(from);
}

test('utilities is loaded on demand', () => {
  const loaded = line('s" utilities" need', 120_000_000);
  assert.match(loaded, /Loading utilities/);
  assert.match(line("' type-slice . cr"), /\d+/);
  assert.match(line("' list . cr"), /\d+/);
});

test('type-slice prints the printable payload and trims the LF padding', () => {
  const echoed = line(`${helloFirst} type-slice`);
  assert.match(echoed, /hello from the user flash/);
  assert.ok(sim.running);
});

test('list finds a slice by name and prints it', () => {
  const shown = line('list hello');
  assert.match(shown, /hello from the user flash/);
  assert.equal(number(line('depth . cr'), 'depth . cr'), 0, 'list leaves the stack clean');
});

test('slice 223 is valid for the slice tools', () => {
  // fcreate allocates downward from 224, so its first slice is 223.
  line('223 3 slice-create');
  line('s" foo223" slice-name!');
  line('s" hello223" slice-buf 8 cells + swap move');
  line('slice-flush');
  line('223 dir-add');

  const listed = line('list foo223');
  assert.match(listed, /hello223/);
  assert.doesNotMatch(listed, /0\.\.223/);

  line('223 dir-remove');
  line('223 slice drop');
  line('slice-buf 0xFFFF swap !');
  line('slice-flush');
});

test('type-slice pages 23 lines and waits for a key', () => {
  const from = out.length;
  for (const ch of `${lilaFirst} type-slice\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  const pages = () => (out.slice(from).match(/-- more --/g) || []).length;
  for (let i = 0; i < 30_000_000 && pages() === 0; i++) step(1);
  assert.equal(pages(), 1, 'the first page stops with -- more --');
  let seen = pages();
  for (let p = 0; p < 40 && !out.endsWith('> '); p++) {
    sim.kbdBuffer.push(0x20);
    for (let i = 0; i < 20_000_000; i++) {
      step(1);
      if (out.endsWith('> ') || pages() > seen) break;
    }
    seen = pages();
  }
  assert.ok(out.endsWith('> '), 'the interpreter is back after the pages');
  assert.ok(seen > 1, 'at least one more page was shown');
  sim.kbdBuffer.length = 0;                  // no page keys may leak into later tests
  assert.equal(number(line('depth . cr'), 'depth . cr'), 0, 'type-slice leaves the stack clean');
});

test('a directory entry can be removed', () => {
  line(`${scratch()} dir-remove`);
  assert.doesNotMatch(line('dir'), /\btest\b/);
  assert.equal(number(line('s" test" find . cr'), 's" test" find . cr'), -1);
  assert.ok(sim.running);
});

test('the I2S words load from graphics', () => {
  line('s" graphics" need');
  assert.match(line('sound'), /I2S level/);
  line('beep');
  assert.ok(sim.running);
  line('sfx-off');
  assert.ok(sim.running);
});

test('getstr is a pump: Return completes the line the REPL is polling for', () => {
  // The BIOS drains the FIFO and returns; the REPL polls it with the caller's
  // PSW restored, so the timer and raster IRQs are serviced while it waits.
  // A line typed without Return must sit in TIB and not run.
  const from = out.length;
  for (const ch of '1 2') sim.kbdBuffer.push(ch.charCodeAt(0));
  for (let i = 0; i < 2_000_000; i++) step(1);
  assert.equal(ds(sym.tib_kbd) & 0xff, 0x31, 'first character');
  assert.equal(ds(sym.tib_kbd + 1) & 0xff, 0x20, 'space');
  assert.equal(ds(sym.tib_kbd + 2) & 0xff, 0x32, 'second character');
  assert.equal(out.slice(from).includes(' ok'), false, 'nothing ran before Return');
  const done = out.length;
  sim.kbdBuffer.push(13);
  for (let i = 0; i < 5_000_000; i++) step(1);
  assert.match(out.slice(done), / ok/, 'Return completed the line');
  line('drop drop');
  assert.ok(sim.running);
});

test('the catalog\'s ATTR cell is the BIOS-owned bios_text_attr', () => {
  // The catalog is Forth source and cannot see assembler symbols, so the cell
  // offset is a literal there. Pin it to the BIOS chapter's fixed ABI cell.
  const src = fs.readFileSync(path.join(ROOT, 'screens', 'flash', 'essentials.fth'), 'utf8');
  const m = src.match(/0x([0-9A-Fa-f]+) constant bios-text-attr/);
  assert.ok(m, 'essentials defines bios-text-attr');
  assert.equal(parseInt(m[1], 16), sym.bios_text_attr, 'catalog constant matches the BIOS symbol');
  assert.equal(sym.bios_entry, 0, 'BIOS chapter entry is offset 0');
  assert.equal(sym.bios_text_attr, 0x30, 'fixed BIOS ABI cell offset');
});

test('the palette words write the three banks and the console pair', () => {
  line('0x1C 0xFC 3 pal!');
  assert.equal(sim.memory[0xF6086], 0x1C, 'text pair 3 paper (entry 6)');
  assert.equal(sim.memory[0xF6087], 0xFC, 'text pair 3 ink (entry 7)');
  line('0x03 0xFF 0 art-pal!');
  assert.equal(sim.memory[0xF6090], 0x03, 'art pair 0 paper');
  assert.equal(sim.memory[0xF6091], 0xFF, 'art pair 0 ink');
  line('0xE0 0x1C 5 sprite-pal!');
  assert.equal(sim.memory[0xF60AA], 0xE0, 'sprite pair 5 paper (entry 10)');
  assert.equal(sim.memory[0xF60AB], 0x1C, 'sprite pair 5 ink (entry 11)');
  line('5 attr');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0xD000, 'ATTR composes 0x8000 | pair << 12');
  assert.equal(number(line('attr@ . cr'), 'attr@ . cr'), 5);

  // STYLE preserves the pair; ATTR preserves the style; ATTR! sets both.
  line('4 style');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0xD800, 'STYLE adds underline bit 2');
  assert.equal(number(line('style@ . cr'), 'style@ . cr'), 4);
  line('2 style');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0xD400, 'STYLE replaces underline with bold bit 1');
  line('5 6 attr!');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0xDC00, 'ATTR! sets pair 5 and both style bits');
  assert.equal(number(line('attr@ . cr'), 'attr@ . cr'), 5);
  assert.equal(number(line('style@ . cr'), 'style@ . cr'), 6);
  line('0 attr');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0x8C00, 'ATTR keeps the style bits');
  line('0 style');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0x8000, 'STYLE 0 clears the style bits');
  line('1 style');
  assert.equal((sim.memory[0x30000 + sym.bios_text_attr] & 0xFFFF), 0x8200, 'STYLE adds the italic page bit 0');
  assert.equal(number(line('style@ . cr'), 'style@ . cr'), 1);
  line('0 style');
  assert.ok(sim.running);
});

test('the block protect is settable and clearable', () => {
  assert.equal(number(line('cf-status 0x38 and . cr'), 'cf-status 0x38 and . cr'), 0);
  line('cf-protect');
  assert.equal(number(line('cf-status 0x38 and . cr'), 'cf-status 0x38 and . cr'), 0x38);
  line('cf-unprotect');
  assert.equal(number(line('cf-status 0x38 and . cr'), 'cf-status 0x38 and . cr'), 0);
});

test('a packed screen unpacks with p-screen', () => {
  const s = scratch(6);
  line(`${s} 8 slice-create`);
  line('s" pair" slice-name!');
  line('slice-flush');
  assert.match(line(`${s} 0 p-screen`), / ok/);
  assert.match(line(`${s} 1 p-screen`), / ok/);
  assert.ok(sim.running);
});

test('arithmetic still works in the new segments', () => {
  const t = line('1 2 + . cr');
  assert.equal(number(t, '1 2 + . cr'), 3);
});

test('deep recursion does not walk into the dictionary', () => {
  // The return stack used to start at 0x5FF0 with the dictionary growing up
  // from 0x5800: ~300 calls of headroom, so this line overwrote the word it was
  // running and froze the machine.
  line(': deep ( n -- ) dup 0= if drop exit then dup 1- recurse ;');
  const t = line('1000 deep depth . cr');
  assert.equal(number(t, '1000 deep depth . cr'), 1000);
  assert.ok(sim.running, 'the machine is still running after 1000 nested calls');
  line(': clear-stack ( -- ) depth 0 ?do drop loop ;');
  line('clear-stack');
});

test('the dictionary is intact after the recursion test', () => {
  const t = line(': sq ( n -- n2 ) dup * ;');
  assert.match(t, / ok/);
  assert.equal(number(line('7 sq . cr'), '7 sq . cr'), 49);
});

test('catch and throw still unwind the return stack', () => {
  line(': boom ( -- ) 42 throw ;');
  const t = line("' boom catch . cr");
  assert.equal(number(t, "' boom catch . cr"), 42);
  assert.ok(sim.running);
});

test('the 64K data stack holds thousands of cells', () => {
  // The data stack grows down from sp_top (0xF000 on the board, below the
  // relocated headers at 0xFB80) and the dictionary up from dict_free. After
  // the catalog, the utilities/dev/expansion modules and the graphics module
  // the gap here is measured from here(), which is why the count is derived
  // and not a constant. The boot loader no longer keeps source text in the
  // dictionary: it reads one slice into slice-buf and interprets it line by
  // line, so the old text-buf is gone (see lila/LILANATIVE.md). The packed
  // screen test above has taken its own 2,040-cell buffer by now.
  //
  // Push all but 400 cells: the stack must not reach the words this test
  // defines a moment later, or the loop body overwrites itself (that is how
  // the old fixed 10,000 died once text-buf grew).
  const gap = ds(sym.sp_top) - here();
  const n = gap - 400;
  assert.ok(n >= 8000, `only ${gap} cells between the dictionary and the stack`);
  line(': push-n ( n -- ) 0 ?do i loop ;');
  line(': drop-n ( n -- ) 0 ?do drop loop ;');
  assert.equal(number(line(`${n} push-n depth . cr`), `${n} push-n depth . cr`), n);
  assert.equal(number(line(`${n} drop-n depth . cr`), `${n} drop-n depth . cr`), 0);
  assert.ok(sim.running);
});

test('the μ-law sample runs from the sound window on the FIFO IRQ', () => {
  line('s" audio" need');
  line(`${pingFirst} slice drop`);
  assert.equal(number(line('0 sample-value . cr'), '0 sample-value . cr'), 0, 'μ-law silence');
  assert.notEqual(number(line('1 sample-value . cr'), '1 sample-value . cr'), 0, 'second sample is audible');

  // `sample-start` only loads the window and enables the FIFO-low IRQ; it must
  // not consume a burst itself.
  assert.match(line(`${pingFirst} sample-slice`), / ok/);
  const win = 0xE0000;                  // segment 0xE000
  assert.equal(sim.memory[win] & 0xffff, 1, 'run flag set');
  const firstPos = sim.memory[win + 2] & 0xffff;
  assert.ok(firstPos === 0 || firstPos === 32, `sample-start queued ${firstPos} samples`);
  assert.equal(sim.memory[win + 3] & 0xffff, 4080, 'the whole slice is queued');
  assert.equal(sim.memory[win + 0x08] & 0xffff, 0x8284, 'μ-law table copied');
  assert.equal(sim.memory[win + 0x100] & 0xffff,
               slices.words[pingFirst * SLICE_WORDS + 8], 'payload copied');
  assert.equal(sim.i2s.enable, true, 'enable');
  assert.equal(sim.i2s.irqEnable, true, 'FIFO-low IRQ enabled');
  assert.equal(sim.sicEnable & 4, 4, 'SIC audio bit enabled');

  // Take the audio vector directly: one burst is 32 source samples, and the
  // handler W1Cs the level only after the level has fallen.
  sim.i2s.count = 0; sim.i2s.rd = 0; sim.i2s.wr = 0;
  sim.memory[win + 2] = 0;
  sim.sicPending = 4;
  line('1 drop');                    // the interpreter runs with I=1
  for (let i = 0; i < 200000 && sim.running && (sim.sicPending & 4); i++) step(1);
  assert.equal(sim.sicPending & 4, 0, 'audio bit cleared');
  assert.equal(sim.memory[win] & 0xffff, 1, 'still running');
  assert.equal(sim.memory[win + 2] & 0xffff, 32, 'one burst queued');
  assert.equal(sim.i2s.enable, true, 'still enabled');
  const last = number(line('31 sample-value . cr'), '31 sample-value . cr');
  assert.equal(sim.i2s.fifo[63] & 0xffff, last & 0xffff, 'last FIFO word is the second copy of sample 31');

  // Reaching the end stops the voice instead of re-filling.
  sim.memory[win + 3] = 33;
  sim.i2s.count = 0; sim.i2s.rd = 0; sim.i2s.wr = 0;
  sim.sicPending = 4;
  line('1 drop');
  for (let i = 0; i < 200000 && sim.running && (sim.sicPending & 4); i++) step(1);
  assert.equal(sim.sicPending & 4, 0, 'end clears the audio bit');
  assert.equal(sim.memory[win] & 0xffff, 0, 'end clears the run flag');
  assert.equal(sim.memory[win + 2] & 0xffff, 33, 'end position reached');
  assert.equal(sim.i2s.enable, false, 'end disables the I2S');

  line('sample-stop');
  assert.equal(sim.memory[win] & 0xffff, 0, 'run flag cleared');
  assert.equal(sim.i2s.enable, false, 'disabled');
  assert.equal(sim.i2s.count, 0, 'FIFO reset');
  assert.equal(sim.sicEnable & 4, 0, 'SIC audio bit cleared');
});

// ---- SD card --------------------------------------------------------------
// The card is on SPI CS0 (0xF0080) and the simulator models it byte by byte
// (SdCard in js/deep16_simulator.js), so these run the driver's own command
// framing, token waiting and busy polling against a card that answers.

test('the SD driver identifies the card', () => {
  line('s" utilities" need');  // type-slice/list, the tools' catalog helpers
  line('s" dev" need');        // the device tools and SD hook cells
  line('s" sd-expansion" need');
  const t = line('sd');
  assert.match(t, /SD card ready/);
  assert.equal(number(line('sd-init . cr'), 'sd-init . cr'), 0);
});

test('a sector written comes back', () => {
  line('65 sd-buf c! 5 sd-buf 1+ c!');
  assert.equal(number(line('3 sd-write . cr'), '3 sd-write . cr'), 0);
  line('0 sd-buf c! 0 sd-buf 1+ c!');
  assert.equal(number(line('3 sd-read . cr'), '3 sd-read . cr'), 0);
  assert.equal(number(line('sd-buf c@ . cr'), 'sd-buf c@ . cr'), 65);
  assert.equal(number(line('sd-buf 1+ c@ . cr'), 'sd-buf 1+ c@ . cr'), 5);
});

test('block reads on a miss and save-block writes the buffer back', () => {
  const first = line('9 block drop sd-buf c@ . cr');
  assert.equal(number(first, '9 block drop sd-buf c@ . cr'), 0, 'sector 9 starts blank');
  line('65 sd-buf c!');
  assert.equal(number(line('save-block . cr'), 'save-block . cr'), 0);
  line('-1 blk ! 0 sd-buf c!');
  const again = line('9 block drop sd-buf c@ . cr');
  assert.equal(number(again, '9 block drop sd-buf c@ . cr'), 65, 'reads it back');
  assert.ok(sim.running);
});

test('a card that never answers is reported, not hung on', () => {
  sim.sdCard = null;                       // nothing drives MISO
  // The driver retries CMD0 three times with a full response timeout, so the
  // give-up path is a few million instructions; give the line room.
  assert.match(line('sd', 60_000_000), /SD init error 1/);
  assert.ok(sim.running);
  sim.sdCard = new globalThis.SdCard();
  assert.equal(number(line('sd-init . cr'), 'sd-init . cr'), 0, 'recovers');
});

test('a seven-sector source file loads from the card and runs', () => {
  line('s\" sd-inc\" need');   // include lives in the on-demand module

  // The starfield used to be baked into the boot script. It lives on the card
  // now (screens/starfield.fth): seven sectors, one `include`, and `demo` runs.
  const text = fs.readFileSync(path.join(ROOT, 'screens', 'starfield.fth'));
  const sectors = Math.ceil(text.length / 512);
  for (let k = 0; k < sectors; k++) {
    const sec = sim.sdCard.sector(20 + k);
    for (let i = 0; i < 512; i++) sec[i] = 10;                     // LF padding
    for (let i = 0; i < 512; i++) {
      const at = k * 512 + i;
      if (at < text.length) sec[i] = text[at];
    }
  }
  assert.match(line(`20 ${sectors} include`), / ok/);
  // The xt is an address and prints signed: the boot script's 2 KB screen
  // buffer pushes the card-loaded definitions past 0x7FFF.
  assert.match(line("' demo . cr"), /' demo \. cr -?\d+ /, 'demo was not defined');

  out = '';
  for (const ch of 'demo\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  for (let i = 0; i < 3_000_000 && sim.running; i++) step(1);
  assert.ok(out.includes('\x1b[?1049h'), 'no alternate screen');
  assert.ok(!out.includes('\x1b[?1049l'), 'stopped before the key');
  const moves = [...out.matchAll(/\x1b\[(\d+);(\d+)H/g)];
  assert.ok(moves.length > 100, `only ${moves.length} cursor moves`);
  for (const m of moves) {
    assert.ok(+m[1] >= 1 && +m[1] <= 24, `row ${m[1]} off screen`);
    assert.ok(+m[2] >= 1 && +m[2] <= 79, `column ${m[2]} off screen (80 wraps)`);
  }
  assert.equal((out.match(/\r\n/g) || []).length, 0, 'the canvas hard-wrapped');

  sim.kbdBuffer.push(32);
  for (let i = 0; i < 3_000_000 && sim.running; i++) step(1);
  assert.ok(out.includes('\x1b[?1049l'), 'did not leave the alternate screen');
  assert.match(out.slice(-40), /\r\n ok\r\n> $/);
});

test('device prefixes route the slice tools to BF and SD', () => {
  // sd-expansion is already loaded by the earlier SD tests; the card is
  // blank, so the SD branch reports that the FAT volume is not mounted.
  const clean = (where) => assert.equal(
    number(line('depth . cr'), 'depth . cr'), 0, `clean after ${where}`);
  const bf = line('dir BF:');
  assert.match(bf, /base/);
  clean('dir BF:');
  const sd = line('dir SD:');
  assert.match(sd, /SD:/);
  clean('dir SD:');
  const ld = line('load sd:nope.fth');
  assert.match(ld, /SD:/);
  clean('load sd:nope.fth');
});

test('dir BF: filters names and shows the start slice', () => {
  const clean = (where) => assert.equal(
    number(line('depth . cr'), 'depth . cr'), 0, `clean after ${where}`);
  const pacFirst = slices.manifest.objects.pacman.first;
  const lilaFirst = slices.manifest.objects.lila.first;

  assert.match(line('dir BF:'),
               new RegExp(`pacman/BIN\\s+${pacFirst}\\b`));
  assert.match(line('dir BF:'),
               new RegExp(`lila/TXT\\s+${lilaFirst}\\b`));

  const pac = line('dir BF:pac*');
  assert.match(pac, new RegExp(`pacman/BIN\\s+${pacFirst}\\b`));
  assert.doesNotMatch(pac, /lila/);

  assert.match(line('dir BF:lila'),
               new RegExp(`lila/TXT\\s+${lilaFirst}\\b`));
  assert.doesNotMatch(line('dir BF:zzz*'), /\/TXT/);
  assert.match(line('dir BF:pa*c'), /dir: bad wildcard/);

  assert.match(line('dir BF:*.BIN'), /pacman\/BIN/);
  assert.match(line('dir BF:*/TXT'), /lila\/TXT/,
               'the separator before the type is arbitrary');
  assert.match(line('dir BF:*.txt'), /lila\/TXT/,
               'the type match is case-insensitive');
  assert.doesNotMatch(line('dir BF:*.ZZZ'), /\/TXT/);
  assert.match(line('dir BF:*TXT'), /dir: bad wildcard/);
  assert.match(line('dir BF:**TXT'), /dir: bad wildcard/);
  clean('dir BF:lila');
});

test('the timer SIC takes vector 1 and the handler counts ticks', () => {
  // irq-on enables the timer bit. The step loop polls the level at instruction
  // boundaries, exactly like the core's ID-stage entry, so the pending source
  // is taken as soon as the enable write retires.
  line('irq-off');
  line('0 sic-scratch es!');
  assert.equal(number(line('ticks . cr'), 'ticks . cr'), 0);

  sim.raiseIRQ(1);
  line('irq-on');
  assert.equal(number(line('ticks . cr'), 'ticks . cr'), 1, 'one tick was handled');
  assert.equal(sim.sicPending & 2, 0, 'the timer bit was cleared');
  assert.equal(number(line('irq? . cr'), 'irq? . cr'), 0, 'no source left pending');

  line('irq-off');
  assert.equal(sim.sicEnable, 0, 'irq-off clears ENABLE');
});

test('W1C clears only the bits written', () => {
  sim.raiseIRQ(0);
  sim.raiseIRQ(1);
  sim.raiseIRQ(2);
  line('2 irq-clear');
  assert.equal(sim.sicPending, 0b101, 'keyboard and audio stay pending');
  line('5 irq-clear');
  assert.equal(sim.sicPending, 0);
  assert.ok(sim.running);
});

test('the raster band multiplexes sprite descriptor 0 at A and restores it at B', () => {
  // The handler cannot read control 7 back (the tile window is write-only), so
  // it keeps the armed line in split-cur. Drive the two visits directly and
  // check the scene write and the re-arm each time.
  line('split-off');
  line('20 0xCC es! 16 15 60 split!');
  const splitCur = () => sim.memory[0xF00C6];
  const scene = () => sim.memory[0xF200A];      // control 5 (base scene)
  const oam1 = () => sim.memory[0xF6001];       // descriptor 0, word 1
  const compare = () => sim.memory[0xF200E];    // control 7
  assert.equal(splitCur(), 15, 'armed at lineA');
  assert.equal(sim.sicEnable & 8, 8, 'raster source enabled');

  sim.raiseIRQ(3);                       // the compare at lineA
  line('1 drop');                        // the interpreter runs with I=1
  assert.equal(oam1(), 0x0800 | 16, 'lower sprite below the split');
  assert.equal(compare(), 60, 're-armed at lineB');
  assert.equal(splitCur(), 60, 'software copy follows');

  sim.raiseIRQ(3);                       // the compare at lineB
  line('1 drop');
  assert.equal(oam1(), 0x0800 | 20, 'upper sprite restored');
  assert.equal(compare(), 15, 're-armed at lineA');
  assert.equal(splitCur(), 15, 'software copy follows');

  line('split-off');
  assert.equal(splitCur(), 0, 'split-off clears the armed line');
});

test('the raster SIC source increments RASTER and outranks the timer', () => {
  line('irq-off');
  line('0 sic-scratch es!');
  line('0 sic-raster es!');
  line('100 raster-line!');
  assert.equal(number(line('raster-ticks . cr'), 'raster-ticks . cr'), 0);

  sim.raiseIRQ(3);
  line('raster-on');
  assert.equal(number(line('raster-ticks . cr'), 'raster-ticks . cr'), 1, 'one raster handled');
  assert.equal(sim.sicPending & 8, 0, 'the raster bit was cleared');
  assert.equal(number(line('irq? . cr'), 'irq? . cr'), 0, 'no source left pending');

  // Both sources enabled and pending: the handler services raster first and
  // leaves the timer bit set; the level re-enters for the timer.
  sim.raiseIRQ(1);
  sim.raiseIRQ(3);
  line('10 sic-enable es!');
  assert.equal(number(line('raster-ticks . cr'), 'raster-ticks . cr'), 2);
  assert.equal(number(line('ticks . cr'), 'ticks . cr'), 1);
  assert.equal(sim.sicPending, 0, 'both bits cleared');
  line('irq-off');
  assert.equal(sim.sicEnable, 0);
});

test('the keyboard IRQ drains the hardware FIFO into the BIOS ring', () => {
  line('irq-off');
  sim.sicPending = 0;
  sim.kbdBuffer.length = 0;
  for (const k of [0x41, 0x42, 0x43, 0x0d]) sim.kbdBuffer.push(k);
  // The console now reads the same keyboard FIFO, so do not type a command
  // here: enter the handler directly and let it drain the four queued keys.
  sim.sicEnable = 1;
  sim.sicPending = 1;
  sim.handleHardwareInterrupt(1);
  for (let i = 0; i < 5000 && sim.running; i++) step(1);
  // The ring is the DS copy of image window 0x52C0; the IRQ vector runs at CS=0
  // and BIOS function 12 runs with DS=0x1000, so both use this copy.
  const bio = (a) => sim.memory[(DS_SEG << 4) + a];
  assert.equal(bio(sym.kbd_head), 0, 'head back at 0');
  assert.equal(bio(sym.kbd_tail), 4, 'four keys queued');
  assert.deepEqual([0, 1, 2, 3].map((i) => bio(sym.kbd_ring + i)),
                   [0x41, 0x42, 0x43, 0x0d], 'ring preserves the key order');
  assert.equal(sim.sicPending & 1, 0, 'keyboard bit cleared');
  assert.equal(sim.kbdBuffer.length, 0, 'hardware FIFO drained');
  line('irq-off');
});

// ---- the flash game loader ---------------------------------------------
// The loader is in games.fth and is loaded on demand.
test('need games loads the flash game loader', () => {
  assert.match(line('s" games" need'), / ok/);
  assert.ok(sim.running);
});

// Phase 2: the Pac-Man block is no longer baked into the image. `game-load`
// finds the type-4 slice, copies its chain into the load segment (0x2000) and
// returns the segment; `slice-run` then far-calls it.
test('game-load copies the pacman binary slice into its segment', () => {
  const man = slices.manifest.objects.pacman;
  const base = man.first * SLICE_WORDS;
  const seg = slices.words[base + 12];
  assert.equal(slices.words[base + 8], 0xd16b, 'slice magic');
  assert.equal(slices.words[base + 9], 1, 'slice version');
  assert.equal(seg, 0x5000, 'load segment');
  const count = slices.words[base + 11];
  assert.equal(count, man.words);

  // Make the test independent of any earlier copy.
  for (let a = 0; a < count; a++) sim.memory[(seg << 4) + a] = 0xdead;
  const before = here();
  line('s" pacman" game-load drop');
  // The block may span slices: payload word i sits at cell 8 of slice
  // i / 2040, offset i % 2040. The block word a is payload word 5 + a.
  const payload = (i) => {
    const n = Math.floor(i / 2040);
    return slices.words[(man.first + n) * SLICE_WORDS + 8 + (i % 2040)];
  };
  for (const a of [0, 1, 0x100, 0x600, 0x1000, count - 1]) {
    assert.equal(sim.memory[(seg << 4) + a], payload(5 + a),
                 `block word 0x${a.toString(16)}`);
  }
  assert.equal(here(), before, 'the dictionary is untouched');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES is the I/O segment again');
});

test('call-far enters a segment and returns to the interpreter', () => {
  // The stub clobbers SP as well as doing `JML R10`, the far return pair that
  // call-far leaves in R10/R11. A game may use R13/SP as scratch, so the
  // kernel must restore its own stack pointer and carry on with the next word.
  const seg = 0x6000;
  const stub = assemble('.org 0\n  LSI R3, 0\n  MOV SP, R3\n  JML R10\n  NOP\n');
  assert.equal(stub.success, true, stub.errors?.join('; '));
  for (let a = 0; a < 32; a++) sim.memory[(seg << 4) + a] = 0;
  for (const c of stub.memoryChanges) sim.memory[(seg << 4) + c.address] = c.value & 0xffff;
  const t = line('0x6000 call-far depth . cr');
  assert.equal(number(t, '0x6000 call-far depth . cr'), 0);
  assert.equal(sim.segmentRegisters.DS, DS_SEG, 'DS');
  assert.equal(sim.segmentRegisters.SS, SS_SEG, 'SS');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES');
  assert.ok(sim.running);
});

test('run starts pacman from flash and returns to the prompt', () => {
  // The far call leaves the kernel's thread and Pac-Man takes over segment
  // 0x2000 with its own DS. It waits for the frame toggle in the status word,
  // and `q` far-returns to the loader. The status bit 3 marks a queued key.
  const SEG = 0x5000;
  const state = (a) => sim.memory[(SEG << 4) + a];
  const from = out.length;
  for (const ch of 'run pacman\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  let frame = 0, at = -1, sent = 0;
  for (let i = 0; i < 40_000_000; i++) {
    step(1);
    if (at < 0 && sim.segmentRegisters.CS === SEG) at = i;
    if (at >= 0 && (i - at) % 0x400 === 0) {
      frame++;
      // `d` walks Pac-Man right down the open row; the far call must run the
      // block with a pristine PSW (the kernel's ER=8 would make its R8 loads
      // read ES instead of DS and no direction would ever apply).
      if (frame === 340 && !sent) { sim.kbdBuffer.push(0x64); sent = 1; }
      if (frame === 420 && sent === 1) { sim.kbdBuffer.push(0x71); sent = 2; }  // q
      sim.memory[0xF0066] = ((frame & 1) ? 2 : 0) | (sim.uartRxAvailable() ? 8 : 0);
    }
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  assert.match(out.slice(from), /\r\n> /, 'the interpreter is back');
  // The game drew the maze, then its exit called reset-gfx and cls, which
  // cleared both tilemap banks and restored the console palette/controls. The
  // shell's reply paints only the first few rows above the prompt.
  let tiles = 0;
  for (let r = 0; r < 26; r++) for (let c = 0; c < 82; c++) {
    const cell = sim.memory[0xF1000 + r * 82 + c] & 0xfff;
    if (cell !== 0) tiles++;
    if (r >= 2) assert.equal(cell, 0, `tilemap row ${r}, col ${c} was not cleared`);
  }
  assert.ok(tiles > 0 && tiles < 16, `only the reply is on the map (${tiles} cells)`);
  assert.ok(state(0x1905) < 250, 'the maze was drawn and dots were eaten');
  assert.ok(state(0x1900) > 17, `Pac-Man moved right (column ${state(0x9a0)})`);
  assert.equal(sim.segmentRegisters.DS, DS_SEG, 'DS back to the kernel');
  assert.equal(sim.segmentRegisters.SS, SS_SEG, 'SS back to the kernel');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES back to the I/O segment');
  // The game itself copied its tile pack into the tile bank on entry.
  assert.equal(blockWord('pacman', 0x1000), 0x0a57, 'the slice carries a pack');
  assert.equal(sim.memory[0xf3000 + 49 * 32 + 1], blockWord('pacman', 0x1004),
               'Pac-Man copied its own art');
  assert.ok(sim.running);
});

test('run flappy starts in play mode and returns to the prompt', () => {
  // Flappy reads R9 as the start mode: 0 = play, 1 = attract. The old menu
  // passed 0; `run` must too, or the bird starts on autopilot.
  const SEG = 0x5000;
  const state = (a) => sim.memory[(SEG << 4) + a];
  const from = out.length;
  for (const ch of 'run flappy\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  let frame = 0, at = -1, sent = 0, mode = null;
  for (let i = 0; i < 40_000_000; i++) {
    step(1);
    if (at < 0 && sim.segmentRegisters.CS === SEG) at = i;
    if (at >= 0 && (i - at) % 0x400 === 0) {
      frame++;
      if (frame === 40 && !sent) { mode = state(0x04d6); sim.kbdBuffer.push(0x71); sent = 1; }  // q
      sim.memory[0xF0066] = ((frame & 1) ? 2 : 0) | (sim.uartRxAvailable() ? 8 : 0);
    }
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  assert.equal(mode, 1, 'the slice runs in play mode, not attract');
  assert.equal(state(0x1000), 0x0a57, 'the art pack is in the slice segment');
  assert.equal(sim.memory[0xf3000 + 96 * 32 + 1], blockWord('flappy', 0x1004),
               'Flappy copied its own art');
  assert.match(out.slice(from), /\r\n> /, 'the interpreter is back');
  assert.equal(sim.segmentRegisters.DS, DS_SEG, 'DS back to the kernel');
  assert.equal(sim.segmentRegisters.SS, SS_SEG, 'SS back to the kernel');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES back to the I/O segment');
  assert.ok(sim.running);
});

test('run ted loads the app slice, draws, and returns to the prompt', () => {
  // ted is the assembler text editor: a type-4 app slice with DS=SS=0x9000.
  // The far call must load both linked slices, keep the app clear of the
  // kernel, and restore the kernel's segments on the way back.
  const from = out.length;
  for (const ch of 'run ted\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  let entered = false;
  for (let i = 0; i < 20_000_000; i++) {
    step(1);
    if (sim.segmentRegisters.CS === 0x7000) { entered = true; break; }
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  assert.ok(entered, 'ted took over CS=0x7000');

  sim.kbdBuffer.push(0x0F);             // ^O: open a slice
  for (const ch of 'hello\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  const row = (r, n) => {
    let s = '';
    for (let c = 0; c < n; c++) {
      const w = sim.memory[0xF1000 + r * 82 + c] & 0xffff;
      s += (w & 0x8000) ? String.fromCharCode(0x20 + (w & 0x1ff)) : ' ';
    }
    return s;
  };
  // The app temporarily returns to CS=0 while a BDOS call runs through the
  // kernel trampoline, so wait for the status line, not for CS to stay put.
  let ready = false;
  for (let i = 0; i < 20_000_000; i++) {
    step(1);
    if (row(23, 40).includes('ted hello')) { ready = true; break; }
  }
  assert.ok(ready, `ted shows the slice name on line 24 (CS=0x${sim.segmentRegisters.CS.toString(16)}, `
                   + `PC=0x${sim.registers[15].toString(16)}, row=${JSON.stringify(row(23, 40))})`);
  assert.match(row(0, 30), /^\\ screens\/flash\/hello\.fth/,
               'the text area starts with the file');

  sim.kbdBuffer.push(0x11);             // ^Q
  for (let i = 0; i < 10_000_000; i++) {
    step(1);
    if (out.indexOf('\r\n> ', from) >= 0) break;
  }
  assert.match(out.slice(from), /\r\n> /, 'the interpreter is back');
  assert.equal(sim.segmentRegisters.DS, DS_SEG, 'DS back to the kernel');
  assert.equal(sim.segmentRegisters.SS, SS_SEG, 'SS back to the kernel');
  assert.equal(sim.segmentRegisters.ES, 0xf000, 'ES back to the I/O segment');
  assert.ok(sim.running);
});

test('the BIOS chapter has no overlapping writes', () => {
  assert.deepEqual(biosChapter.overlap ?? [], [], 'no BIOS word is emitted twice');
  assert.equal(sym.bios_entry, 0, 'BIOS chapter entry');
  assert.equal(sym.ill_trampoline, 0x4D24, 'flat ILL trampoline slot');
  assert.ok(sym.bios_f27 < 0x1000, 'the BIOS chapter is dense below 4K words');
  assert.equal(sym.bios_f26, biosChapter.symbols.bios_f26, 'reset-audio follows reset-gfx in the BIOS chapter');
  assert.equal(sym.bios_f27, biosChapter.symbols.bios_f27, 'cls follows reset-audio in the BIOS chapter');
  assert.ok(sym.bios_f26 > sym.bios_f25, 'f26 is the reset-audio entry');
  assert.ok(sym.bios_f27 > sym.bios_f26, 'f27 is the cls entry');
});

test('the ILL handler runs from the BIOS copy and divtest passes', () => {
  // The D16D trap vector points at a trampoline that enters the BIOS copy of
  // the handler (CS=0x3000, offset 0x600); its DIV/DIV32 traps call the BIOS
  // division copies, not the kernel routines.
  assert.equal(kernel.symbols.ill_handler, undefined, 'the flat ILL handler is gone under D16D');
  assert.equal(sym.ill_handler, sym.SYS_ILL_HANDLER, 'the handler is at the system chapter entry');
  assert.equal(sysBlockImage(kernel._biosDefines).symbols.ill_handler, 0x1060,
               'system chapter handler offset');
  assert.equal(sym.ill_trampoline, 0x4D24, 'trampoline in the flat image');
  assert.ok(sym.bios_div16_call > 0 && sym.bios_div16_call < 0x1000, 'BIOS div16 copy');
  assert.match(line('divtest'), /divtest ok/, 'the relocated ILL DIV trap agrees with the software divide');
});

test('the PS/2 setup is a non-blocking BIOS state machine', () => {
  // Phase B moved the sender out of a flash slice and this change moved the
  // multi-second reset/enable waits into the BIOS. Function 8 only arms the
  // sequence; function 24 performs one bounded step, and the kernel polls it
  // before the banner and the boot script. The console poll points keep
  // advancing a late sequence afterwards.
  assert.equal(sym.BIOS_FN_COUNT, 28, '0..5 console + 6 gfx + 7 sender + 8 start + 9/10 SFX + 11 pump + 12 kbd + 13 UART ready + 14 I2S + 15 SIC + 16 constat + 17..19 state + 20..22 SPI + 23 SIC alias + 24 PS/2 step + 25 reset-gfx + 26 reset-audio + 27 cls');
  assert.ok(sym.bios_f7 >= sym.bios_entry && sym.bios_f7 < 0x1000, 'f7 inside the BIOS');
  assert.ok(sym.bios_f8 >= sym.bios_entry && sym.bios_f8 < 0x1000, 'f8 inside the BIOS');
  assert.ok(sym.bios_f24 > sym.bios_f23 && sym.bios_f24 < 0x1000,
            `f24 inside the dense BIOS at 0x${sym.bios_f24.toString(16)}`);

  // The state cells sit in the single BIOS data block.
  assert.ok(sym.ps2_st_state >= 0x30 && sym.ps2_st_state < sym.bios_f0,
            `state cells at 0x${sym.ps2_st_state.toString(16)}`);
  assert.equal(sym.ps2_st_deadline, sym.ps2_st_state + 1, 'deadline cell follows state');
  assert.equal(sym.ps2_st_count, sym.ps2_st_state + 2, 'count cell follows deadline');
  assert.equal(sym.ps2_st_toggle, sym.ps2_st_state + 3, 'toggle cell follows count');
  assert.ok(sym.ps2_pump >= sym.ps2_start && sym.ps2_pump < sym.bios_f24, 'pump before f24');
  assert.ok(sym.bios_f16 >= sym.bios_entry && sym.bios_f16 < 0x1000, 'f16 inside the BIOS chapter');

  // The old flat and BDOS copies are gone: one implementation, in the BIOS.
  assert.equal(sym.ps2_init, undefined, 'ps2_init is no longer BIOS code');
  assert.equal(sym.bdos_ps2_init, undefined, 'BDOS no longer owns the init');
  assert.equal(sym.bps2_done, undefined, 'the BDOS sender guard is gone');
  const src = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
  const bios = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
  assert.doesNotMatch(src + bios, /\bbps2_/, 'no flat/BDOS PS/2 implementation is left');
  assert.doesNotMatch(src, /bios_entry:/, 'the BIOS source lives in bios.asm');
  assert.match(src, /\.include "asm\/bios_compat\.asm"/, 'non-D16D compatibility includes the flat BIOS');

  // Function 8 arms it; the four console poll points advance it under D16D,
  // while the simulator/IDE mirror build leaves the machine idle.
  assert.match(bios, /bios_f8:[\s\S]*?LDI ps2_start/,
               'f8 starts the BIOS state machine');
  assert.match(bios, /bios_f16:[\s\S]*?LDI ps2_pump/,
               'constat pumps the state machine');
  const pumps = bios.match(/LDI ps2_pump/g) ?? [];
  assert.ok(pumps.length >= 5,
    `getch/getstr/constat/kbd-read and f24 advance the sequence (${pumps.length} call sites)`);
  assert.match(bios, /bios_f24:[\s\S]*?LDI ps2_pump/,
               'f24 steps the state machine');
  assert.ok(src.indexOf('LDI ps2_wait_boot') > 0 &&
            src.indexOf('LDI ps2_wait_boot') < src.indexOf('hello_msg'),
            'the kernel waits for the setup before the banner');
  const f1 = bios.slice(bios.indexOf('bios_f1:'), bios.indexOf('bios_uart_ready:'));
  assert.match(f1, /LDI ps2_start/,
               'binit arms the sequence without waiting');

  // `ps2` calls BIOS function 8 and no longer goes through BDOS function 9.
  const word = src.slice(src.indexOf('word_ps2_init:'), src.indexOf('word_ps2_init:') + 400);
  assert.match(word, /LDI 8\b/, 'the ps2 word calls BIOS function 8');
  assert.match(word, /\bSWI\b/, 'the ps2 word enters the BIOS by SWI');
  assert.doesNotMatch(word, /LDI 9\b/, 'the ps2 word no longer calls BDOS function 9');

  // The early boot no longer needs the keyboard init after `bd`: binit starts
  // it and the console polls finish it while the prompt is already alive.
  const essentials = fs.readFileSync(path.join(ROOT, 'screens', 'flash', 'essentials.fth'), 'utf8');
  assert.doesNotMatch(essentials, /: boot-finish \( -- \)[^\n]*\bps2\b/,
                      'boot-finish no longer runs the keyboard init');
  assert.ok(sym.dict_free <= 0x434f, `the kernel dictionary did not grow past 0x434F (${sym.dict_free.toString(16)})`);
});

test('the I2S and SIC register calls live in the BIOS tail', () => {
  // The register handlers share the free run after f16. Keep them inside the
  // copied BIOS block and below the image window.
  assert.ok(sym.bios_f14 >= sym.bios_entry && sym.bios_f14 < 0x1000,
            `I2S at 0x${sym.bios_f14.toString(16)}`);
  assert.ok(sym.bios_f15 > sym.bios_f14 && sym.bios_f15 < 0x1000,
            `SIC at 0x${sym.bios_f15.toString(16)}`);
  assert.ok(sym.bios_f23 > sym.bios_f15 && sym.bios_f23 < 0x1000,
            `SIC alias at 0x${sym.bios_f23.toString(16)}`);
  assert.equal(sym.BIOS_FN_COUNT, 28, 'f25 is reset-gfx, f26 is reset-audio and f27 is cls');
});

// ---- the 2-second background sample -------------------------------------
// These run last: they exercise the audio IRQ and deliberately abort a
// transfer, so they must not leave state for another test to inherit.
test('the 2-second swoosh loads every linked μ-law slice', () => {
  const man = slices.manifest.objects.swoosh;
  assert.ok(man, 'the directory lists swoosh');
  assert.ok(man.count > 1, 'the swoosh spans several slices');
  assert.ok(Math.abs(man.samples / 11100 - 2.01) < 0.05, 'about two seconds');

  const win = 0xE0000;
  assert.match(line(`${man.first} sample-slice`), / ok/);
  assert.equal(sim.memory[win] & 0xffff, 1, 'run flag set');
  assert.equal(sim.memory[win + 3] & 0xffff, man.count * 4080, 'all slices queued');
  assert.equal(sim.memory[win + 0x100] & 0xffff,
               slices.words[man.first * SLICE_WORDS + 8], 'first slice copied');
  assert.equal(sim.memory[win + 0x100 + 2040] & 0xffff,
               slices.words[(man.first + 1) * SLICE_WORDS + 8], 'second slice copied');
  line('sample-stop');
  assert.equal(sim.memory[win] & 0xffff, 0, 'run flag cleared');
  assert.equal(sim.sicEnable & 4, 0, 'SIC audio bit cleared');
});


