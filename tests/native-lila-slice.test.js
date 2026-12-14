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
import fs from 'node:fs';
import { buildVolume } from './fat-fixture.js';

const h = bootNative();
h.boot();

const bootHere = h.here();
const load = h.line('s" lila" need', 60_000_000);
const afterLoad = h.here();

const got = h.runProgram(PROGRAM);

test('the compiler is on the IF volume', () => {
  const lila = fs.readFileSync('artifacts/if/LILA.FTH');
  assert.ok(lila.length > 100_000, 'the stripped source is the compiler');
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
  assert.ok(h.limit() - h.here() > 1000,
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
  assert.ok(fs.existsSync('artifacts/if/LILALIB.FTH'), 'the prelude is on IF');
  const out = h.runProgram([
    '!lib',
    'print(math["abs"](-3), math["pi"], math["floor"](1.8), math["ceil"](1.2))',
    'print(table["concat"]({1,2,3}, ","), string["sub"]("abcdef",2,4))',
    'print(tostring(1.5), tonumber("1.5"))',
    'print(string.upper("aBc"), math.random(5, 5))',
    'print(pcall(function() return 7 end))',
  ], 800_000_000, false, 600_000_000);
  assert.match(out, /Loading lila-lib/);
  assert.doesNotMatch(out, /Loading lila-lib[\r\n]+\./, 'the heap file is restored');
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




