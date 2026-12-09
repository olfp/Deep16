// The on-device LILA compiler, loaded from the config flash the way the
// device loads it.
//
// The board keeps its Forth sources in the upper half of the on-board SPI
// flash as slices (USERFLASH.md). `s" lila" need` finds the compiler in the
// master directory and runs `screen`, which reads the slice chain one slice
// at a time into slice-buf and interprets it line by line. This test drives
// that path on the JS core: the same boot image, the same slice image, the
// same loader words.
//
// It is the device-faithful twin of native-lila.test.js, which types the
// compiler in line by line instead.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootNative, EXPECTED, PROGRAM } from './native-lila-harness.js';
import { buildVolume } from './fat-fixture.js';

const h = bootNative();
h.boot();

const bootHere = h.here();
const load = h.line('s" lila" need', 60_000_000);
const afterLoad = h.here();

const got = h.runProgram(PROGRAM);

test('the compiler is in the config-flash directory', () => {
  const lila = h.slices.manifest.objects.lila;
  assert.ok(lila, 'no lila object in the slice manifest');
  assert.ok(lila.chars > 16_320, 'the source is longer than eight slices');
  assert.ok(lila.count >= 10, `the source needs ${lila.count} slices`);
  // The loader reads the chain one slice at a time and interprets it as it
  // goes, so the chain only has to fit in the flash, not in a text buffer.
  assert.ok(lila.count <= 512, `the source needs ${lila.count} slices`);
});

test('need loads the compiler from the flash', () => {
  assert.match(load, /Loading lila/, load.replace(/\r/g, ''));
  assert.doesNotMatch(load, /too long/, 'the boot loader refused the source');
  assert.ok(afterLoad > bootHere, 'the compiler took no dictionary');
  // The source and bytecode buffers are in the heap and the editor is not
  // booted. The pcall/dot/string batch leaves about 5,800 cells; the boot menu
  // and precompiled heap loader cost about 400 and 700, sd-base takes its 569
  // cells from the base dictionary, and the BF/SD file commands add about
  // 850, so keep a 2,500-cell floor.
  assert.ok(h.limit() - h.here() > 2500,
            `only ${h.limit() - h.here()} cells left after the load`);
});

test('the program compiles and runs with lua5.4 output', () => {
  assert.equal(got, EXPECTED);
  assert.ok(h.sim.running);
});

test('the compiler loaded from the flash has the float profile', () => {
  assert.equal(h.runProgram(['print(1.5)']), '1.5000 ');
  assert.equal(h.runProgram(['print(7 // 2)', 'print(1 / 2)']), '3\n0.5000 ');
});

test('the compiler loaded from the flash has the table profile', () => {
  assert.equal(h.runProgram(['t = {}', 't["x"] = 1', 'print(t["x"])']), '1');
  assert.equal(h.runProgram(['t = {}', 't[1] = 1', 't[2] = 2', 'print(#t)']), '2');
  assert.equal(h.runProgram(['t = {}', 'print(t["x"])']), 'nil');
});

// The prelude is a second flash object, loaded on demand.  The device path
// has to find it in the same directory and compile it in the session.
test('!lib loads the prelude from the flash', { timeout: 300_000 }, () => {
  const lib = h.slices.manifest.objects['lila-lib'];
  assert.ok(lib, 'no lila-lib object in the slice manifest');
  assert.ok(lib.count >= 1);
  const out = h.runProgram([
    '!lib',
    'print(math["abs"](-3), math["pi"], math["floor"](1.8), math["ceil"](1.2))',
    'print(table["concat"]({1,2,3}, ","), string["sub"]("abcdef",2,4))',
    'print(tostring(1.5), tonumber("1.5"))',
    'print(string.upper("aBc"), math.random(5, 5))',
    'print(pcall(function() return 7 end))',
  ], 800_000_000, false, 600_000_000);
  assert.match(out, /Loading lila-lib/);
  assert.match(out, /Loading lila-lib[\r\n]+\./, 'the source path prints progress dots');
  assert.match(out, /library loaded/);
  assert.match(out, /3\t3\.1416 \t1\t2/);
  assert.match(out, /1,2,3\tbcd/);
  assert.match(out, /1\.5000\t1\.5000 /);
  assert.match(out, /ABC\t5/);
  assert.match(out, /true\t7/);
});

test('the compiler loaded from the flash decodes the string escapes', () => {
  assert.equal(h.runProgram(['print("a\\nb")']), 'a\nb');
  assert.equal(h.runProgram(['print("\\x41")']), 'A');
  assert.equal(h.runProgram(['print("\\u{20ac}")']), '\u00e2\u0082\u00ac');
  assert.equal(h.runProgram(['print("\\z   abc")']), 'abc');
  assert.match(h.runSource('print("\\q")'), /LERR -4/);
});

test('a successful run leaves the data stack at depth 0', () => {
  assert.equal(h.depth(), 0);
});

test('lilasd routes !save sd: to the SD hook', () => {
  h.line('s" lilasd" need');
  h.startSession();
  assert.match(h.type('!save sd:x', 4_000_000, false), /save: open failed/);
  h.type('!quit', 4_000_000, true);
});

test('lilasd loads, saves and edits SD files', { timeout: 300_000 }, () => {
  h.line('s" lilasd" need');
  h.sim.sdCard.sectors = buildVolume();
  h.startSession();

  h.type('10 x = 41', 4_000_000, false);
  assert.match(h.type('!save SD:SDT.LIL', 4_000_000, false), /saved SDT\.LIL/);
  h.type('!new', 4_000_000, false);
  assert.doesNotMatch(h.type('!load SD:SDT.LIL', 4_000_000, false), /no such file/);
  h.type('!run', 8_000_000, false);
  assert.match(h.type('print(x)', 4_000_000, false), /41/);

  assert.match(h.type('!copy SD:SDT.LIL SD:SDT2.LIL', 4_000_000, false), /copied/);
  assert.match(h.type('!delete SD:SDT2.LIL', 4_000_000, false), /deleted SDT2\.LIL/);
  assert.match(h.type('!load SD:SDT2.LIL', 4_000_000, false), /no such file/);
  assert.match(h.type('!rename SD:SDT.LIL SD:SDT3.LIL', 4_000_000, false), /renamed/);
  h.type('!load SD:SDT3.LIL', 4_000_000, false);
  h.type('!run', 8_000_000, false);
  assert.match(h.type('print(x)', 4_000_000, false), /41/);

  const sim = h.sim;
  const tileRow = (row, count = 80) => {
    let s = '';
    for (let c = 0; c < count; c++) {
      const w = sim.memory[0xF1000 + row * 82 + c] & 0xFFFF;
      s += (w & 0x8000) ? String.fromCharCode(0x20 + (w & 0x1FF)) : ' ';
    }
    return s;
  };
  const from = h.out.length;
  for (const ch of '!edit SD:SDT3.LIL\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  h.pump(40_000_000, () => tileRow(23, 60).includes('ted SDT3.LIL'));
  assert.match(tileRow(0, 40), /x = 41/);
  sim.kbdBuffer.push(0x11);                       // ^Q
  h.pump(40_000_000, () => h.out.slice(from).endsWith('\nL> '));
  h.type('!run', 8_000_000, false);
  assert.match(h.type('print(x)', 4_000_000, false), /41/);
  h.type('!quit', 4_000_000, true);
});
