// The on-device LILA compiler in lila/native/lila-native.fth, typed into the
// console.
//
// This boots the same segmented D16D image as segmented.test.js, types the
// compiler in through the console, and runs a Lua-subset program on the
// machine. The expected output is a fixture captured from lua5.4, so the test
// does not need a host Lua. It also asserts that a successful run leaves the
// data stack at depth 0: every compile-time and run-time value has been
// consumed.
//
// native-lila-slice.test.js loads the same compiler from the config flash.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { ROOT } from './helpers.js';
import { bootNative, EXPECTED, PROGRAM } from './native-lila-harness.js';

const h = bootNative();
h.boot();

// Type the compiler source in one line at a time and remember anything the
// outer interpreter rejected.
const compiler = fs.readFileSync(path.join(ROOT, 'lila', 'native', 'lila-native.fth'), 'utf8')
  .split('\n');
const loadFails = [];
let loaded = '';
for (const src of compiler) {
  const echoed = h.type(src, 8_000_000, true);
  loaded += echoed;
  if (/undefined word|stack underflow|(^|\n)\s*Err\b|redefined/i.test(echoed) &&
      !/^: \S+ \(/.test(src)) {
    loadFails.push({ src, echoed: echoed.replace(/\r/g, '').trim().slice(0, 160) });
  }
}

// `lila` is a session: every line is compiled and run as soon as it is
// complete, and the state carries from one line to the next.
const got = h.runProgram(PROGRAM);

test('the segmented image boots', () => {
  assert.equal(h.sim.segmentRegisters.DS, 0x1000, 'DS');
  assert.match(h.out.slice(0, 200), /Hello DeepForth!/);
});

test('the compiler loads without an interpreter error', () => {
  assert.deepEqual(loadFails, []);
  assert.match(loaded, /> /);
});

test('the program compiles and runs with lua5.4 output', () => {
  assert.equal(got, EXPECTED);
  assert.ok(h.sim.running);
});

test('a successful run leaves the data stack at depth 0', () => {
  assert.equal(h.depth(), 0);
});

// The device reported only the first letter of a multi-byte string.  The
// string is the whole block, and the length is the block's first cell, so
// the regression is one line.
test('a multi-character string prints whole', () => {
  assert.equal(h.runProgram(['print("Hello")']), 'Hello');
  assert.equal(h.runProgram(['s = "Hello" print(s)']), 'Hello');
});

// An empty line is not a quit: a pending statement is -23 and the session
// stays open; `!quit` is the way out.
test('an empty line does not end the session', () => {
  assert.equal(h.runProgram(['', 'print(1)']), '1');
  assert.equal(h.runProgram(['x = 1', '', 'print(x)']), '1');
});

// After `!quit` the profile is still in the dictionary and `lila` starts a
// new session without another `need`.
test('a session can be started again after !quit', () => {
  assert.equal(h.runProgram(['print(1)']), '1');
  assert.equal(h.runProgram(['print(2)']), '2');
});

// The minimal library: log and substr.
test('log computes the natural logarithm', () => {
  assert.equal(h.runProgram(['print(log(1))']), '0.0000 ');
  assert.equal(h.runProgram(['print(log(2.0))']), '0.6931 ');
  assert.equal(h.runProgram(['print(log(1.0))']), '0.0000 ');
});

test('substr takes a range with Lua indices', () => {
  assert.equal(h.runProgram(['print(substr("abcdef", 2, 4))']), 'bcd');
  assert.equal(h.runProgram(['print(substr("abcdef", 2))']), 'bcdef');
  assert.equal(h.runProgram(['print(substr("abcdef", -3))']), 'def');
  assert.equal(h.runProgram(['print(substr("abcdef", 0, 99))']), 'abcdef');
  assert.equal(h.runProgram(['print(substr("abcdef", -99, 2))']), 'ab');
  assert.equal(h.runProgram(['print(substr("abcdef", 4, 2))']), '');
  assert.equal(h.runProgram(['print(substr("", 1))']), '');
});

test('log and substr reject the wrong types', () => {
  assert.match(h.runSource('print(log("a"))'), /LERR -26/);
  assert.match(h.runSource('print(substr(1, 1))'), /LERR -26/);
});

// The base library: type, tostring, tonumber, assert, error, floor.
test('type and tostring describe the value', () => {
  assert.equal(h.runProgram([
    'print(type(nil), type(1), type(1.5), type(true), type("s"), type({}), type(type))',
  ]), 'nil\tnumber\tnumber\tboolean\tstring\ttable\tfunction');
  assert.equal(h.runProgram([
    'print(tostring(42), tostring(-7), tostring(true), tostring(false), tostring(nil))',
  ]), '42\t-7\ttrue\tfalse\tnil');
});

test('tonumber parses a decimal integer and rejects the rest', () => {
  assert.equal(h.runProgram([
    'print(tonumber("123"), tonumber("-45"), tonumber("12x"), tonumber("1.5"), tonumber("99999999999"), tonumber(7))',
  ]), '123\t-45\tnil\tnil\tnil\t7');
});

test('assert, error and floor', () => {
  assert.equal(h.runProgram(['assert(true) print(1)']), '1');
  assert.match(h.runSource('assert(false)'), /assertion failed[\s\S]*LERR -61/);
  assert.match(h.runSource('assert(false, "no")'), /no[\s\S]*LERR -61/);
  assert.match(h.runSource('error("boom")'), /boom[\s\S]*LERR -61/);
  assert.equal(h.runProgram(['print(floor(1.8), floor(-1.2), floor(3))']), '1\t-2\t3');
});

test('nil compares with itself, and equality with nil is false', () => {
  assert.equal(h.runProgram([
    'print(nil == nil, nil ~= nil, nil == 1, 1 == nil, nil ~= 1)',
  ]), 'true\tfalse\tfalse\tfalse\ttrue');
  assert.match(h.runSource('print(nil < nil)'), /LERR -26/);
});

test('dot notation reads and writes table fields', () => {
  assert.equal(h.runProgram(['t = {x = 1} print(t.x)']), '1');
  assert.equal(h.runProgram(['t = {} t.x = 2 print(t.x)']), '2');
  assert.equal(h.runProgram(['t = {a = {b = 3}} t.a.b = 4 print(t.a.b)']), '4');
  assert.equal(h.runProgram([
    't = {f = function(x) return x + 1 end} print(t.f(2))',
  ]), '3');
});

test('pcall catches errors and returns the code', () => {
  assert.equal(h.runProgram(['print(pcall(function() return 42 end))']), 'true\t42');
  assert.equal(h.runProgram(['print(pcall(function() return 1, 2 end))']), 'true\t1\t2');
  assert.equal(h.runProgram(['print(pcall(function() error("x") end))']), 'false\t-61');
  assert.equal(h.runProgram(['print(pcall(tonumber, "12"))']), 'true\t12');
  assert.equal(h.runProgram(['print(pcall(nil))']), 'false\t-41');
  assert.equal(h.runProgram(['pcall(function() error("x") end) print(1)']), '1');
  assert.equal(h.runProgram([
    'print(pcall(function() return pcall(function() error("x") end) end))',
  ]), 'true\tfalse\t-61');
});

// The optional prelude.  It is loaded on demand with !lib because compiling
// it at every session start costs more than the profile load.
test('!lib loads the math and table prelude', { timeout: 300_000 }, () => {
  const out = h.runProgram([
    '!lib',
    'print(math["abs"](-3), math["pi"], math["floor"](1.8), math["ceil"](1.2))',
    'print(table["concat"]({1,2,3}, ","), string["sub"]("abcdef",2,4), math.abs(-3))',
    't = {} table["insert"](t, 5) table["insert"](t, 1) print(table["concat"](t, "-"), #t)',
    'print(sqrt(4), exp(0), abs(-3), min(3,1,2), max(3,1,2))',
    'print(string.upper("aBc"), string.lower("aBc"), string.rep("ab", 2, "-"), string.reverse("abc"))',
    'print(string.byte("ABC", 2), string.char(65, 66))',
    'math.random(1, 10)',
    'print(type(math.random()), math.random(5, 5))',
  ], 800_000_000, false, 600_000_000);
  assert.match(out, /Loading lila-lib/);
  assert.match(out, /Loading lila-lib[\r\n]+\./, 'the source path prints progress dots');
  assert.match(out, /library loaded/);
  assert.match(out, /3\t3\.1416 \t1\t2/);
  assert.match(out, /1,2,3\tbcd\t3/);
  assert.match(out, /5-1\t2/);
  assert.match(out, /2\.0000 \t1\.0000 \t3\t1\t3/);
  assert.match(out, /ABC\tabc\tab-ab\tcba/);
  assert.match(out, /66\tAB/);
  assert.match(out, /number\t5/);
});

// Float conversion lives in the prelude so the base stays inside its
// dictionary budget.  The formatter follows print's four decimals and uses
// scientific notation outside the fixed-point range.
test('!lib adds float tostring and tonumber', { timeout: 300_000 }, () => {
  const out = h.runProgram([
    '!lib',
    'print(tostring(1.5), tostring(-2.25), tostring(2.0), tostring(0.0015))',
    'print(tostring(1000.0), tostring(1e6), tostring(0.00005))',
    'print(tonumber("1.5"), tonumber("-2.25"), tonumber("1e3"), tonumber("1.5x"))',
    'print(tonumber("1e-3"), tonumber(".5"), tonumber("1."))',
    'print(tonumber("12"), type(tonumber("1.5")), tonumber("99999999999"))',
  ], 800_000_000, false, 600_000_000);
  assert.match(out, /library loaded/);
  assert.match(out, /1\.5000\t-2\.2500\t2\.0000\t0\.0015/);
  assert.match(out, /1000\.0000\t1\.0000e6\t5\.0000e-5/);
  assert.match(out, /1\.5000 \t-2\.2500 \t1000\.0000 \tnil/);
  assert.match(out, /0\.0010 \t0\.5000 \t1\.0000 /);
  assert.match(out, /12\tnumber\tnil/);
});

// Far memory and the Forth FFI.
test('peek and poke reach the heap through a far address', () => {
  assert.equal(h.runProgram(['s = "ABC" a = ptr(s) print(peek(a))']), '65');
  assert.equal(h.runProgram(['s = "ABC" a = ptr(s) poke(a, 66) print(peek(a))']), '66');
  assert.equal(h.runProgram(['print(peek("a"))']), 'LERR -26 ');
  assert.equal(h.runProgram(['print(ptr(1))']), 'LERR -26 ');
  assert.equal(h.runProgram(['print(far(70000, 0))']), 'LERR -58 ');
});

test('forth calls a Forth word and returns its stack effect', () => {
  assert.equal(h.runProgram(['print(forth("dup", 7))']), '7\t7');
  assert.equal(h.runProgram(['print(forth("+", 2, 3))']), '5');
  assert.equal(h.runProgram(['a, b = forth("dup", 7) print(a, b)']), '7\t7');
  assert.equal(h.runProgram(['print(forth("depth"))']), '0');
  assert.equal(h.runProgram(['print(forth("+", -1, 1))']), '0');
});

test('forth rejects a bad argument and reports a Forth throw', () => {
  assert.match(h.runSource('print(forth("+", 2.5, 1))'), /LERR -26/);
  assert.match(h.runSource('print(forth("+", 70000, 1))'), /LERR -26/);
  const out = h.runSource('forth("abort")\nprint(flasterr())');
  assert.match(out, /LERR -60/);
  assert.match(out, /-1/);
});

// The float profile. The kernel's f. prints four decimals and a trailing
// space, not Lua's %.14g, so these expectations are the kernel's, not Lua's.
const floats = [
  ['a float literal', 'print(1.5)', '1.5000 '],
  ['a two-digit literal', 'print(12.5)', '12.5000 '],
  ['a fraction', 'print(0.25)', '0.2500 '],
  ['an exponent', 'print(1.5e3)', '1500.0000 '],
  ['an exponent without a point', 'print(1e3)', '1000.0000 '],
  ['a negative exponent', 'print(1.5e-3)', '0.0015 '],
  ['division always yields a float', 'print(1 / 2)', '0.5000 '],
  ['an integer division', 'print(3 / 2)', '1.5000 '],
  ['the power is a float', 'print(2 ^ 10)', '1024.0000 '],
  ['a fractional power', 'print(2 ^ 0.5)', '1.4142 '],
  ['a mixed sum', 'print(1.5 + 2)', '3.5000 '],
  ['a mixed difference', 'print(1.5 - 2)', '-0.5000 '],
  ['a mixed product', 'print(1.5 * 2)', '3.0000 '],
  ['the quotient of two integers is an integer', 'print(7 // 2)', '3'],
  ['the quotient of a float is a float', 'print(7.5 // 2)', '3.0000 '],
  ['the remainder of two integers is an integer', 'print(7 % 3)', '1'],
  ['the remainder of a float is a float', 'print(7.5 % 2)', '1.5000 '],
  ['the unary minus binds looser than the power', 'print(-2 ^ 2)', '-4.0000 '],
  ['a negated float', 'print(-1.5)', '-1.5000 '],
  ['an int and a float compare', 'print(1 < 1.5)', 'true'],
  ['an int equals a float', 'print(2 == 2.0)', 'true'],
  ['a float above an int', 'print(1.5 > 1)', 'true'],
];

test('the float profile works', () => {
  for (const [name, src, expected] of floats) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

test('a float keeps its value from one line to the next', () => {
  assert.equal(h.runProgram(['y = 1.5', 'print(y)']), '1.5000 ');
  assert.equal(h.runProgram(['y = 1.5', 'z = y + 2.5', 'print(z)']), '4.0000 ');
  assert.equal(h.runProgram(['y = 1.5', 'print(y * 4)']), '6.0000 ');
});

test('a float works inside a block', () => {
  assert.equal(h.runProgram(['if 1.5 < 2 then print("yes") else print("no") end']), 'yes');
  assert.equal(h.runProgram(['y = 1.5', 'while y < 10 do y = y + 1 end', 'print(y)']),
               '10.5000 ');
});

test('a float run leaves the data stack at depth 0', () => {
  h.runProgram(['print(1.5 + 2)', 'y = 1.5', 'print(y * 4)']);
  assert.equal(h.depth(), 0);
});

// The string escapes.  The native profile decodes the same set as the
// archived host prototype in archive/lila-host/compiler.fs: the simple
// escapes, the identity escapes,
// \ddd, \xXX, \z and \u{...}.  The console is a byte pipe, so the expected
// values are bytes and a UTF-8 escape is compared as its bytes.
const escapes = [
  ['\\a is a bell', 'print("a\\ab")', 'a\u0007b'],
  ['\\b is a backspace', 'print("a\\bb")', 'a\u0008b'],
  ['\\f is a form feed', 'print("a\\fb")', 'a\u000cb'],
  ['\\n is a line feed', 'print("a\\nb")', 'a\nb'],
  ['\\t is a tab', 'print("a\\tb")', 'a\tb'],
  ['\\v is a vertical tab', 'print("a\\vb")', 'a\u000bb'],
  ['\\\\ is a backslash', 'print("a\\\\b")', 'a\\b'],
  ['\\" is a double quote', 'print("a\\"b")', 'a"b'],
  ["\\' is a single quote", 'print("a\\\'b")', "a'b"],
  ['\\ddd is decimal', 'print("\\065")', 'A'],
  ['\\ddd counts in decimal, not octal', 'print("\\101")', 'e'],
  ['\\ddd takes one digit too', 'print("\\9")', '\t'],
  ['\\ddd takes at most three digits', 'print("\\1234")', '{4'],
  ['\\xXX is hexadecimal', 'print("\\x41")', 'A'],
  ['\\xXX takes two digits', 'print("\\x4a")', 'J'],
  ['\\z skips the spaces after it', 'print("\\z   abc")', 'abc'],
  ['\\z skips a tab too', 'print("a\\z  \\tb")', 'a\tb'],
  ['\\u{...} in ASCII', 'print("\\u{41}")', 'A'],
];

test('the string escapes work', () => {
  for (const [name, src, expected] of escapes) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

test('a string with escapes leaves the data stack at depth 0', () => {
  h.runProgram(['print("\\065")', 'print("\\x41")', 'print("\\u{20ac}")',
                'print("\\z   abc")', 'x = "a\\nb"']);
  assert.equal(h.depth(), 0);
});

test('a CR escape prints a CR byte', () => {
  // The console uses the CR to move the cursor, so only the raw output
  // path can show one.  A line ends with a CR of its own, so the raw
  // output has two: the one from the escape and the one that ends the
  // line.
  assert.equal(h.runProgram(['print("a\\rb")'], 20_000_000, true), 'a\rb\r');
});

// A code point above 0x7F is two or three UTF-8 bytes, and the console
// carries bytes, so these are compared as hex.
const utf8 = [
  ['\\u{e9} is two bytes', 'print("\\u{e9}")', 'c3 a9'],
  ['\\u{20ac} is three bytes', 'print("\\u{20ac}")', 'e2 82 ac'],
  ['\\u{800} is three bytes', 'print("\\u{800}")', 'e0 a0 80'],
  ['\\u{ffff} is three bytes', 'print("\\u{ffff}")', 'ef bf bf'],
];

test('a \\u escape is UTF-8', () => {
  for (const [name, src, expected] of utf8) {
    const got = h.runProgram([src]);
    const bytes = [...got].map((c) => c.charCodeAt(0).toString(16).padStart(2, '0')).join(' ');
    assert.equal(bytes, expected, name);
  }
});

// An escape outside the profile is rejected with -4.  A backslash that
// swallows the closing quote leaves the string unterminated, which is -5,
// the same diagnosis the archived host prototype gave.
const badEscapes = [
  ['an unknown letter', 'print("\\q")', -4],
  ['a \\x with one digit', 'print("\\x4")', -4],
  ['a \\x with a bad digit', 'print("\\xzz")', -4],
  ['a decimal over 255', 'print("\\300")', -4],
  ['a \\u without the brace', 'print("\\u{41")', -4],
  ['an empty \\u', 'print("\\u{}")', -4],
  ['a \\u with a bad digit', 'print("\\u{41g}")', -4],
  ['a code point over 0xFFFF', 'print("\\u{10000}")', -4],
  ['a backslash before the line feed', 'print("a\\', -4],
  ['a backslash that swallows the quote', 'print("a\\")', -5],
];

test('an invalid escape is rejected with a code', () => {
  for (const [name, src, code] of badEscapes) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${name}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), code, name);
  }
});

// The tables.  The native profile has the same table semantics as the
// archived host prototype in archive/lila-host/compiler.fs: a table is a
// block of slots, a key that is
// not there reads as nil, a nil value deletes the key, and # is the border of
// a table or the length of a string.  A table prints as <table>, not as the
// archived host prototype's address.
const tables = [
  ['an empty table', ['t = {}', 'print(t["x"])'], 'nil'],
  ['a string key', ['t = {}', 't["x"] = 1', 'print(t["x"])'], '1'],
  ['a number key', ['t = {}', 't[1] = 10', 't[2] = 20', 'print(t[1] + t[2])'], '30'],
  ['a key that is an expression', ['t = {}', 'k = "a" .. "b"', 't[k] = 5', 'print(t["ab"])'], '5'],
  ['a table in a table', ['a = {}', 'a["x"] = 1', 'b = {}', 'b["a"] = a', 'print(b["a"]["x"])'], '1'],
  ['a table in a global', ['t = {}', 't["x"] = 3', 'u = t', 'print(u["x"])'], '3'],
  ['a nil value deletes the key', ['t = {}', 't["x"] = 1', 't["x"] = nil', 'print(t["x"])'], 'nil'],
  ['the border', ['t = {}', 't[1] = 1', 't[2] = 2', 't[3] = 3', 'print(#t)'], '3'],
  ['the border stops at the first hole',
   ['t = {}', 't[1] = 1', 't[2] = 2', 't[3] = 3', 't[2] = nil', 'print(#t)'], '1'],
  ['the border of a table with string keys', ['t = {}', 't["x"] = 1', 'print(#t)'], '0'],
  ['the length of a string', ['print(#"hello")'], '5'],
  ['a table prints as <table>', ['t = {}', 'print(t)'], '<table>'],
  ['a table inside a block', ['t = {}', 'if 1 then t["x"] = 5 end', 'print(t["x"])'], '5'],
  ['a table in a loop',
   ['t = {}', 'i = 1', 'while i < 4 do t[i] = i * 2 i = i + 1 end', 'print(t[3])'], '6'],
  ['a float in a table', ['t = {}', 't["x"] = 1.5', 'print(t["x"])'], '1.5000 '],
];

test('the table profile works', () => {
  for (const [name, prog, expected] of tables) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('a table run leaves the data stack at depth 0', () => {
  h.runProgram(['t = {}', 't["x"] = 1', 'print(t["x"])']);
  assert.equal(h.depth(), 0);
});

// The table errors.  The codes are the native ones; the archived host
// prototype gave
// the same diagnoses in words.
const tableErrors = [
  ['a field without a comma', 't = {1 2}', -27],
  ['a bracketed key in a constructor', 't = {[1] = 2}', -9],
  ['a missing bracket', 't = {}\nt["x" = 1', -28],
  ['a number is not a table', 't = 5\nt["x"] = 1', -29],
  ['a nil key', 't = {}\nt[nil] = 1', -30],
  ['the length of a number', 'print(#5)', -33],
];

test('a table error is rejected with a code', () => {
  for (const [name, src, code] of tableErrors) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${name}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), code, name);
  }
});

test('a table holds more than eight entries', () => {
  // The table grows with its content: twenty entries live in a table that
  // started with room for eight.
  const prog = ['t = {}'];
  for (let i = 1; i <= 20; i++) prog.push(`t[${i}] = ${i}`);
  prog.push('print(#t)', 'print(t[1])', 'print(t[20])');
  assert.equal(h.runProgram(prog), '20\n1\n20');
});

test('a session holds more than eight tables', () => {
  // The heap has room for hundreds of tables; the symbol table of a session
  // is what limits the number of named ones.
  const many = [];
  for (const name of 'abcdefghijkl') many.push(`${name} = {}`);
  many.push('a["x"] = 1', 'l["y"] = 2', 'print(a["x"] + l["y"])');
  assert.equal(h.runProgram(many), '3');
});

// The boolean literals.  `true` and `false` are values now, not names: a
// name that is not in the symbol table reads as nil.
const booleans = [
  ['the literal true', 'print(true)', 'true'],
  ['the literal false', 'print(false)', 'false'],
  ['a boolean in a global', 'x = true print(x)', 'true'],
  ['false in a global', 'x = false print(x)', 'false'],
  ['a boolean is true in a condition', 'if true then print("yes") else print("no") end', 'yes'],
  ['false is false in a condition', 'if false then print("yes") else print("no") end', 'no'],
  ['two booleans are equal', 'print(true == true)', 'true'],
  ['two booleans are not equal', 'print(true == false)', 'false'],
  ['the not-equal test', 'print(true ~= false)', 'true'],
  ['a boolean as a table key', 't = {} t[true] = 1 print(t[true])', '1'],
];

test('the boolean literals work', () => {
  for (const [name, src, expected] of booleans) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// A semicolon separates the statements of a line.  It is optional: the
// statements of a line may follow each other without one.
const separators = [
  ['two statements', 'print(1); print(2)', '1\n2'],
  ['three statements', 'x = 1; y = 2; print(x + y)', '3'],
  ['a semicolon at the end', 'print(1);', '1'],
  ['an empty statement', 'print(1);; print(2)', '1\n2'],
  ['a semicolon in a block', 'if 1 then print("a"); print("b") end', 'a\nb'],
  ['a semicolon in a loop', 'i = 0 while i < 2 do i = i + 1; end print(i)', '2'],
];

test('a semicolon separates the statements', () => {
  for (const [name, src, expected] of separators) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// The elseif chain: the first arm whose test is true runs, and the arms
// after it do not.
const chains = [
  ['the first arm', 'if true then print("a") elseif true then print("b") end', 'a'],
  ['the second arm', 'if false then print("a") elseif true then print("b") end', 'b'],
  ['the third arm',
   'if false then print("a") elseif false then print("b") elseif true then print("c") end', 'c'],
  ['the else arm', 'if false then print("a") elseif false then print("b") else print("c") end', 'c'],
  ['no arm at all', 'if false then print("a") elseif false then print("b") end', ''],
  ['a chain in an else block',
   'if false then print("a") else if false then print("b") elseif true then print("c") end end', 'c'],
  ['a chain in a loop',
   'i = 0 while i < 3 do if i == 1 then print("one") elseif i == 2 then print("two") end i = i + 1 end',
   'one\ntwo'],
];

test('an elseif chain runs the first arm that is true', () => {
  for (const [name, src, expected] of chains) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// The strings compare by their bytes, as in Lua: the order is the order of
// the bytes, and a prefix is the smaller string.
const stringOrder = [
  ['equal strings', 'print("a" == "a")', 'true'],
  ['different strings', 'print("a" == "b")', 'false'],
  ['the not-equal test', 'print("a" ~= "b")', 'true'],
  ['the smaller string', 'print("a" < "b")', 'true'],
  ['the greater string', 'print("b" < "a")', 'false'],
  ['the smaller or equal', 'print("a" <= "a")', 'true'],
  ['the greater or equal', 'print("b" >= "a")', 'true'],
  ['the greater string', 'print("b" > "a")', 'true'],
  ['a prefix is the smaller one', 'print("ab" < "abc")', 'true'],
  ['the longer one is the greater one', 'print("abc" > "ab")', 'true'],
  ['the bytes decide', 'print("abc" < "abd")', 'true'],
  ['the empty string is the smallest', 'print("" < "a")', 'true'],
];

test('two strings compare by their bytes', () => {
  for (const [name, src, expected] of stringOrder) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// The length() call is the same as the # operator: the length of a string
// and the border of a table.
const lengths = [
  ['a string', 'print(length("hello"))', '5'],
  ['an empty string', 'print(length(""))', '0'],
  ['a table', 't = {} t[1] = 1 t[2] = 2 print(length(t))', '2'],
  ['the border of a table', 't = {} t[1] = 1 t[3] = 3 print(length(t))', '1'],
  ['a length of an expression', 'print(length("a" .. "bc"))', '3'],
];

test('length() gives the length of a string and the border of a table', () => {
  for (const [name, src, expected] of lengths) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// The logical operators.  Lua's truthiness: only nil and false are falsy,
// so 0 and the empty string are true.  The `and` and the `or` keep the
// value of the operand they choose, and the operand they do not need is
// never run.
const logic = [
  ['and of two true values', 'print(1 and 2)', '2'],
  ['and with a false on the left', 'print(false and 2)', 'false'],
  ['and with a nil on the left', 'print(nil and 2)', 'nil'],
  ['and keeps the value of the right', 'print(2 and "a")', 'a'],
  ['or with a true on the left', 'print(true or 2)', 'true'],
  ['or with a false on the left', 'print(false or 2)', '2'],
  ['or with a nil on the left', 'print(nil or 2)', '2'],
  ['or keeps the value of the left', 'print("a" or 2)', 'a'],
  ['zero is true', 'print(0 and 1)', '1'],
  ['the empty string is true', 'print("" and 1)', '1'],
  ['not of nil', 'print(not nil)', 'true'],
  ['not of false', 'print(not false)', 'true'],
  ['not of zero', 'print(not 0)', 'false'],
  ['not of a number', 'print(not 1)', 'false'],
  ['not of a string', 'print(not "a")', 'false'],
  ['not of a table', 't = {} print(not t)', 'false'],
  ['the and is left-associative', 'print(1 and 2 and 3)', '3'],
  ['the or is left-associative', 'print(1 or 2 or 3)', '1'],
  ['and binds tighter than or', 'print(false or true and false)', 'false'],
  ['or binds looser than and', 'print(true or false and false)', 'true'],
  ['not binds tighter than and', 'print(not false and true)', 'true'],
  ['not binds tighter than the comparison', 'print(not 1 == true)', 'false'],
];

test('the logical operators work', () => {
  for (const [name, src, expected] of logic) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

test('the short-circuit does not run the operand it does not need', () => {
  // A division by zero in the operand that is not needed is never run,
  // so the line does not fail.
  assert.equal(h.runProgram(['print(false and 1 / 0)']), 'false');
  assert.equal(h.runProgram(['print(true or 1 / 0)']), 'true');
  assert.equal(h.runProgram(['print(nil and 1 / 0)']), 'nil');
});

test('a logical run leaves the data stack at depth 0', () => {
  h.runProgram(['print(1 and 2)', 'print(1 or 2)', 'print(not 1)']);
  assert.equal(h.depth(), 0);
});

// The bitwise operators.  They work on the 32-bit integers of the device:
// the shift count is taken modulo 32 and the result wraps around the 32
// bits, so the answers differ from a lua5.4 with 64-bit integers.
const bitwise = [
  ['the bitwise and', 'print(5 & 3)', '1'],
  ['the bitwise or', 'print(5 | 3)', '7'],
  ['the bitwise xor', 'print(5 ~ 3)', '6'],
  ['the bitwise complement', 'print(~5)', '-6'],
  ['the complement of zero', 'print(~0)', '-1'],
  ['the complement of minus one', 'print(~-1)', '0'],
  ['the left shift', 'print(1 << 4)', '16'],
  ['the right shift', 'print(256 >> 4)', '16'],
  ['the shift of sixteen', 'print(1 << 16)', '65536'],
  ['the shift wraps around the 32 bits', 'print(1 << 31)', '-2147483648'],
  ['the shift count is modulo 32', 'print(1 << 33)', '2'],
  ['a negative shift count is modulo 32', 'print(1 << -1)', '-2147483648'],
  ['the right shift fills with zeros', 'print(-1 >> 1)', '2147483647'],
  ['the right shift of thirty-one', 'print(-1 >> 31)', '1'],
  ['the shift of a negative number', 'print(-1 << 1)', '-2'],
  ['the and of three', 'print(6 & 3 & 1)', '0'],
  ['the or of three', 'print(1 | 2 | 4)', '7'],
  ['the xor of three', 'print(1 ~ 2 ~ 3)', '0'],
  ['the and binds tighter than the xor', 'print(7 & 3 ~ 1)', '2'],
  ['the xor binds tighter than the or', 'print(1 ~ 2 | 4)', '7'],
  ['the shift binds tighter than the and', 'print(1 << 2 & 3)', '0'],
  ['the comparison is looser than the shift', 'print(1 << 2 == 4)', 'true'],
];

test('the bitwise operators work', () => {
  for (const [name, src, expected] of bitwise) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

test('a bitwise run leaves the data stack at depth 0', () => {
  h.runProgram(['print(5 & 3)', 'print(~5)', 'print(1 << 4)']);
  assert.equal(h.depth(), 0);
});

// The loops.  The `break` leaves the innermost loop, and the `repeat`
// runs its body at least once.
const loops = [
  ['the break leaves a while loop',
   'i = 0 while i < 10 do i = i + 1 if i == 3 then break end end print(i)', '3'],
  ['the break leaves a repeat loop',
   'i = 0 repeat i = i + 1 if i == 2 then break end until i >= 9 print(i)', '2'],
  ['the break in a nested if',
   'i = 0 while i < 10 do if i == 2 then break end i = i + 1 end print(i)', '2'],
  ['the break leaves the innermost loop',
   'i = 0 while i < 3 do j = 0 while j < 3 do j = j + 1 if j == 2 then break end end '
   + 'i = i + 1 end print(i)', '3'],
  ['the repeat runs its body once', 'i = 0 repeat i = i + 1 until true print(i)', '1'],
  ['the repeat runs until the condition is true',
   'i = 0 repeat i = i + 1 until i >= 3 print(i)', '3'],
  ['the repeat without a body', 'repeat until true print("x")', 'x'],
  ['a loop in a repeat',
   'i = 0 repeat i = i + 1 if i == 2 then break end until i >= 9 print(i)', '2'],
];

test('the loops work', () => {
  for (const [name, src, expected] of loops) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

test('a loop run leaves the data stack at depth 0', () => {
  h.runProgram(['i = 0 while i < 3 do i = i + 1 end',
                'i = 0 repeat i = i + 1 until i >= 3']);
  assert.equal(h.depth(), 0);
});

// The precedence of Lua 5.4: or, and, the comparisons, the bitwise
// operators, the shifts, the concatenation, the sums, the products, the
// unary operators and the power.
const precedence = [
  ['the product before the sum', 'print(1 + 2 * 3)', '7'],
  ['the sum is left-associative', 'print(10 - 3 - 2)', '5'],
  ['the quotient is left-associative', 'print(100 / 5 / 2)', '10.0000 '],
  ['the power is right-associative', 'print(2 ^ 3 ^ 2)', '512.0000 '],
  ['the power binds tighter than the unary minus', 'print(-2 ^ 2)', '-4.0000 '],
  ['the comparison is looser than the sum', 'print(1 + 1 == 2)', 'true'],
  ['the sum is looser than the comparison', 'print(1 == 2 + 1)', 'false'],
];

test('the precedence is the one of Lua', () => {
  for (const [name, src, expected] of precedence) {
    assert.equal(h.runProgram([src]), expected, name);
  }
});

// The errors of the new features.
const newErrors = [
  ['a string and a number', 'print("a" == 1)', -26],
  ['a number and a string', 'print(1 < "a")', -26],
  ['two booleans in order', 'print(true < false)', -26],
  ['a boolean as the target of an assignment', 'true = 1', -21],
  ['the length of a number', 'print(length(1))', -33],
  ['a float in a bitwise operator', 'print(1.5 & 1)', -26],
  ['a float in a bitwise or', 'print(1 | 1.5)', -26],
  ['a float in a bitwise xor', 'print(1 ~ 1.5)', -26],
  ['a float in a bitwise complement', 'print(~1.5)', -26],
  ['a float in a shift', 'print(1 << 1.5)', -26],
  ['a break outside a loop', 'break', -43],
  ['a break in a block', 'do break end', -43],
  ['and as a name', 'and = 1', -54],
  ['or as a name', 'or = 1', -54],
  ['not as a name', 'not = 1', -54],
  ['repeat as a name', 'repeat = 1', -54],
  ['until as a name', 'until = 1', -54],
  ['break as a name', 'break = 1', -54],
  ['a local outside a function', 'local x = 1', -44],
  ['a return outside a function', 'return 1', -42],
  ['a call of a number', 'x = 5 x(1)', -41],
  ['a call of a string', 'x = "a" x(1)', -41],
  ['a float bound of a for', 'for i = 1, 3.5 do print(i) end', -51],
  ['a float step of a for', 'for i = 1, 3, 1.5 do print(i) end', -51],
  ['a step of zero', 'for i = 1, 3, 0 do print(i) end', -52],
  ['a for without an equals or an in', 'for i 1, 3 do print(i) end', -56],
  ['a generic for without an in', 'for i, v t do end', -56],
  ['a for without a comma', 'for i = 1 3 do print(i) end', -39],
  ['a for without a do', 'for i = 1, 3 print(i) end', -16],
  ['for as a name', 'for = 1', -54],
  ['more than four captured names',
   'function f() local a=1 local b=2 local c=3 local d=4 local e=5 return function() return a+b+c+d+e end end',
   -45],
];

test('a new feature outside the profile is rejected with a code', () => {
  for (const [name, src, code] of newErrors) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${name}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), code, name);
  }
});

test('the new features leave the data stack at depth 0', () => {
  h.runProgram(['x = true print(x)', 'print("a" < "b")', 'print(length("abc"))',
                'print(1); print(2)',
                'if false then print("a") elseif true then print("b") end']);
  assert.equal(h.depth(), 0);
});

// Syntax outside the profile must be rejected with a code, not reinterpreted.
const rejected = [
  ['newline in string', 'print("a\nb")', -3],
  ['literal out of range', 'print(2147483648)', -22],
  ['literal far out of range', 'print(99999999999)', -22],
  ['leading point', 'print(.5)', -9],
  ['trailing point', 'print(1.)', -20],
  ['malformed exponent', 'print(1.5e)', -20],
  ['division by zero', 'print(1 / 0)', -24],
  ['quotient out of range', 'print(100000 // 1)', -25],
  ['string in an arithmetic operator', 'print("a" + 1)', -26],
];

test('syntax outside the profile is rejected with a code', () => {
  for (const [name, src, code] of rejected) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${name}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), code, name);
  }
});

// A line that ends in the middle of a statement is not an error. The
// session asks for another line and tries the whole pending source again;
// an empty line gives up on it and reports -23.
const unfinished = [
  ['missing end', 'if 1 then print(1)'],
  ['unterminated while', 'while 1 do print(1)'],
  ['unbalanced paren', 'print((1 + 2)'],
  ['missing value', 'x ='],
  ['unterminated for', 'for i = 1, 3 do print(i)'],
];

test('a source that ends mid-statement asks for another line', () => {
  for (const [name, src] of unfinished) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${name}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), -23, name);
  }
});

test('the state carries from one line to the next', () => {
  assert.equal(h.runProgram(['x = 3', 'print(x)']), '3');
  assert.equal(h.runProgram(['x = 3', 'y = x + 1', 'print(y)']), '4');
  assert.equal(h.runProgram(['s = "a" .. "b"', 'print(s)']), 'ab');
  // The string arenas live as long as the session does, so a later line
  // cannot overwrite the string an earlier one left behind.
  assert.equal(h.runProgram(['s = "hello"', 't = "world"', 'print(s)']), 'hello');
  assert.equal(h.runProgram(['s = "a" .. "b"', 't = "c" .. "d"', 'print(s)']), 'ab');
});

test('a block can be spread over several lines', () => {
  assert.equal(h.runProgram(['if 1 then', 'print("yes")', 'end']), 'yes');
  assert.equal(h.runProgram(['if 1 == 2 then', 'print("yes")', 'else',
                             'print("no")', 'end']), 'no');
  assert.equal(h.runProgram(['i = 0', 'while i < 3 do', 'i = i + 1', 'end',
                             'print(i)']), '3');
});

test('a rejected line does not poison the next one', () => {
  const out = h.runProgram(['print(1 / 0)', 'print(5)']);
  assert.match(out, /LERR -24/, out);
  assert.ok(out.endsWith('5'), out);
});

test('a comment-only or empty source compiles to a halt', () => {
  for (const [name, src] of [['comment only', '-- nothing'], ['empty source', '']]) {
    const text = h.runSource(src);
    assert.doesNotMatch(text, /LERR/, name);
    assert.match(text, /ok\n/, name);
  }
});

// The values of the VM live in the profile's own stack, not on the Forth
// data stack.  A right-nested expression keeps every value alive until the
// operators run, so it is the one that pushes the most of them.  The line
// has to fit in the console's buffer, which holds 128 characters.
const deep = 20;
const deepSrc = `print(${'1+('.repeat(deep)}1${')'.repeat(deep)})`;

test('a deep expression works', () => {
  assert.equal(h.runProgram([deepSrc]), String(deep + 1));
});

test('a deep expression leaves the data stack at depth 0', () => {
  h.runProgram([deepSrc]);
  assert.equal(h.depth(), 0);
});

// The same for a chain of concatenations: the strings pile up on the
// value stack before the concatenations run.
const parts = 20;
const concatSrc = `print(${Array.from({ length: parts }, () => '"a"').join('..')})`;

test('a long concatenation works', () => {
  assert.equal(h.runProgram([concatSrc]), 'a'.repeat(parts));
});

test('a long concatenation leaves the data stack at depth 0', () => {
  h.runProgram([concatSrc]);
  assert.equal(h.depth(), 0);
});

// The functions of B3.  A function is a value: it can be stored, passed and
// returned.  The name of a function statement is a global, as in Lua, and
// the parameters are the first locals of the call.
const functions = [
  ['a function that returns a value', ['function f() return 1 end', 'print(f())'], '1'],
  ['a function that returns nothing', ['function f() end', 'print(f())'], ''],
  ['a function that returns a string', ['function f() return "a" end', 'print(f())'], 'a'],
  ['a function of two arguments',
   ['function f(a, b) return a + b end', 'print(f(1, 2))'], '3'],
  ['recursion', ['function fact(n) if n <= 1 then return 1 end return n * fact(n-1) end',
                 'print(fact(5))'], '120'],
  ['a function value in a table', ['t = {}', 'function g() return 42 end', 't[1] = g',
                                   'print(t[1]())'], '42'],
  ['a function as an argument', ['function g() return 42 end', 'function h(x) return x() end',
                                 'print(h(g))'], '42'],
  ['the same function is the same value', ['function g() end', 'print(g == g)'], 'true'],
  ['two functions are not the same value', ['function g() end', 'function h() end',
                                           'print(g == h)'], 'false'],
  ['an anonymous function', ['f = function(x) return x + 1 end', 'print(f(2))'], '3'],
  ['a local function', ['function f() local function g() return 3 end return g() end',
                        'print(f())'], '3'],
  ['a function that returns a function',
   ['function f() return function() return 7 end end', 'g = f()', 'print(g())'], '7'],
  ['a global is visible in a function', ['x = 5', 'function f() return x end',
                                         'print(f())'], '5'],
  ['a function writes a global', ['function f() x = 7 end', 'f()', 'print(x)'], '7'],
  ['a local shadows a global', ['x = 5', 'function f() local x = 10 return x end',
                                'print(f())', 'print(x)'], '10\n5'],
  ['a local in a block dies with the block',
   ['function f() do local y = 2 end return y end', 'print(f())'], 'nil'],
  ['a local shadows an outer local',
   ['function f() local x = 1 do local x = 2 print(x) end return x end',
    'print(f())'], '2\n1'],
  ['local x = x + 1 reads the outer x',
   ['x = 5', 'function f() local x = x + 1 return x end', 'print(f())'], '6'],
  ['an assigned parameter', ['function f(x) x = x + 1 return x end', 'print(f(2))'], '3'],
  ['a call with too few arguments', ['function f(a, b) return a end', 'print(f(1))'], '1'],
  ['a call with too many arguments', ['function f(a) return a end', 'print(f(1, 2, 3))'], '1'],
  ['a missing argument is nil', ['function f(a, b) return b end', 'print(f(1))'], 'nil'],
  ['the condition of a repeat sees a local of the body',
   ['function f()', '  local n = 0', '  repeat', '    local x = n', '    n = n + 1',
    '  until x >= 2', '  return n', 'end', 'print(f())'], '3'],
];

test('the functions work', () => {
  for (const [name, prog, expected] of functions) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the functions leave the data stack at depth 0', () => {
  for (const [name, prog] of functions) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// A nested function sees the locals of the function that holds it: the
// value is copied into the environment of the closure when it is made.
test('a nested function sees the locals of its host', () => {
  assert.equal(h.runProgram([
    'function outer() local v = 5 function inner() return v end return inner() end',
    'print(outer())',
  ]), '5');
});

// The environment belongs to the closure, so a write from the inner
// function is seen by the next call and the outer binding is left alone.
test('a closure keeps its own copy of the captured local', () => {
  assert.equal(h.runProgram([
    'function make() local n = 0 return function() n = n + 1 return n end end',
    'a = make() b = make()',
    'print(a(), a(), b())',
  ]), '1\t2\t1');
});

// A function body that does not fit in the line buffer is -37.  The
// bytecode of a line has a room of a thousand cells, and the body of a
// function is compiled into the tail of that room.  The console cannot
// ask for such a body: the tokenizer caps a source at 256 tokens, and a
// token takes at most three cells, so the bytecode of a line stays
// inside the buffer.  The room of the buffer is a variable, and the test
// makes it small enough for a body to run out of it.
test('a function body that does not fit is -37', () => {
  h.line('12 l-cblimit !', 4_000_000);
  const text = h.runSource('function f() x=1 x=1 x=1 end');
  const m = text.match(/LERR (-?\d+)/);
  assert.ok(m, `no LERR in ${JSON.stringify(text.slice(0, 200))}`);
  assert.equal(Number(m[1]), -37);
  h.line('1024 l-cblimit !', 4_000_000);
});

test('a body that fits is compiled', () => {
  h.line('64 l-cblimit !', 4_000_000);
  const text = h.runSource('function f() x=1 x=1 end print(f)');
  assert.doesNotMatch(text, /LERR/, text.slice(0, 200));
  h.line('1024 l-cblimit !', 4_000_000);
});

// The collector runs between the statements of a line, so it runs inside a
// function too.  It waits until three quarters of the segment are in use,
// which a program cannot reach on its own in a test: the two numbers that
// say when it runs are variables, and the test lowers them.  The function
// value that is only in a local has to survive the collection.
test('the collector runs inside a function and keeps the local', () => {
  h.line('100 l-gcthresh ! 1 l-gcgrow !', 4_000_000);
  const prog = [
    's = "a string that keeps the heap busy"',
    'u = "another string"',
    'function f() local g = function() return 1 end local t = s .. u return g() end',
    'print(f())',
  ];
  assert.equal(h.runProgram(prog), '1');
  assert.equal(h.depth(), 0);
  h.line('49152 l-gcthresh ! 16384 l-gcgrow !', 4_000_000);
});

// The numeric for loop.  The two forms, the step, the break, the empty
// body, the loops inside the functions and the loops inside the other
// loops.
const fors = [
  ['the plain form', ['for i = 1, 3 do print(i) end'], '1\n2\n3'],
  ['the step', ['for i = 1, 5, 2 do print(i) end'], '1\n3\n5'],
  ['a negative step', ['for i = 3, 1, -1 do print(i) end'], '3\n2\n1'],
  ['the sum of the loop', ['s = 0 for i = 1, 10 do s = s + i end print(s)'], '55'],
  ['a break leaves the loop', ['for i = 1, 10 do if i == 3 then break end print(i) end'], '1\n2'],
  ['an empty body', ['for i = 1, 3 do end print("ok")'], 'ok'],
  ['the loop variable is a local', ['i = 99 for i = 1, 3 do print(i) end print(i)'], '1\n2\n3\n99'],
  ['the name is gone after the loop', ['for i = 1, 3 do end print(i)'], 'nil'],
  ['the loop in a function', ['function f() for i = 1, 3 do print(i) end end f()'], '1\n2\n3'],
  ['the loop in a function with locals',
   ['function f() local x = 9 for i = 1, 2 do print(i + x) end end f()'], '10\n11'],
  ['nested loops', ['for i = 1, 2 do for j = 1, 2 do print(i * 10 + j) end end'], '11\n12\n21\n22'],
  ['an empty range', ['for i = 1, 0 do print(i) end print("none")'], 'none'],
  ['the bounds may be names', ['a = 1 b = 3 for i = a, b do print(i) end'], '1\n2\n3'],
  ['the step may be a name', ['s = 2 for i = 1, 5, s do print(i) end'], '1\n3\n5'],
  ['the bound may be a call', ['function f() return 2 end for i = 1, f() do print(i) end'], '1\n2'],
  ['two loops in a row', ['for i = 1, 2 do print(i) end for j = 5, 6 do print(j) end'], '1\n2\n5\n6'],
  ['a repeat inside the loop',
   ['function f() for i = 1, 2 do local n = 0 repeat n = n + 1 until n >= 2 print(i * 10 + n) end end f()'],
   '12\n22'],
  ['a loop inside a repeat',
   ['function f() local n = 0 repeat n = n + 1 for i = 1, 2 do print(i) end until n >= 2 end f()'],
   '1\n2\n1\n2'],
  ['a repeat inside a repeat',
   ['function f() local n = 0 repeat n = n + 1 local m = 0 repeat m = m + 1 print(m) until m >= 2 until n >= 2 end f()'],
   '1\n2\n1\n2'],
  ['a while inside a repeat',
   ['function f() local n = 0 repeat n = n + 1 local m = 0 while m < 2 do m = m + 1 print(m) end until n >= 2 end f()'],
   '1\n2\n1\n2'],
  ['a repeat inside a while',
   ['function f() local m = 0 while m < 2 do m = m + 1 local n = 0 repeat n = n + 1 print(n) until n >= 2 end end f()'],
   '1\n2\n1\n2'],
];

test('the numeric for works', () => {
  for (const [name, prog, expected] of fors) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the numeric for leaves the data stack at depth 0', () => {
  for (const [name, prog] of fors) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The control variable is the counter of the loop: the body may change it,
// and the change counts for the next iteration.  This is what the host
// prototype does, and it is not what lua5.4 does: Lua keeps a counter of
// its own and copies the value into the variable, so a change of the
// variable does not move the loop.  The device follows the host.
test('the body may change the control variable', () => {
  assert.equal(h.runProgram([
    'for i = 1, 10 do if i == 3 then i = 8 end print(i) end',
  ]), '1\n2\n8\n9\n10');
});

// A thousand turns of the loop.  The collector runs after every statement
// of the body, so the line needs more cycles than the usual four million.
test('the numeric for counts a thousand turns', () => {
  assert.equal(h.runProgram(
    ['n = 0 for i = 1, 1000 do n = n + 1 end print(n)'],
    40_000_000, false, 40_000_000), '1000');
});
// The multiple values and the varargs of B5.  The expectations are the
// output of lua5.4 5.4.8 for the same form, except where the comment says
// otherwise (the `local a, b = ...` gap).
const values = [
  ['two values', ['function p() return 1, 2 end a, b = p() print(a, b)'], '1\t2'],
  ['one value of a call', ['function p() return 1, 2 end c = p() print(c)'], '1'],
  ['a swap', ['x = 1 y = 2 x, y = y, x print(x, y)'], '2\t1'],
  ['two calls, one target each', ['function p() return 1, 2 end a, b, c = p(), p() print(a, b, c)'],
   '1\t1\t2'],
  ['a group and a plain value', ['x = 1 function p() return 7, 8 end x, y = p() print(x, y)'], '7\t8'],
  ['a target with no value', ['function p() return 1, 2 end a, b, c = p() print(a, b, c)'],
   '1\t2\tnil'],
  ['the extra values are dropped', ['function p() return 1, 2 end a, b = p() print(a)'], '1'],
  ['four targets, three values',
   ['function p() return 1, 2, 3 end a, b, c, d = p() print(a, b, c, d)'], '1\t2\t3\tnil'],
  ['a call in a return', ['function p() return 1, 2 end function q() return p() end a, b = q() print(a, b)'],
   '1\t2'],
  ['a call in print', ['function p() return 1, 2 end print(p())'], '1\t2'],
  ['a group among the printed values',
   ['function p() return 2, 3 end print(1, p())'], '1\t2\t3'],
  ['two groups in print', ['function p() return 1, 2 end print(p(), p())'], '1\t1\t2'],
  ['a call with no results in print', ['function f() end print(f())'], ''],
  ['two values before no results', ['function f() end print(1, f())'], '1'],
  ['print with no arguments', ['print()'], ''],
  ['a call with no results', ['function f() end a = f() print(a)'], 'nil'],
  ['two targets from no results', ['function f() end a, b = f() print(a, b)'], 'nil\tnil'],
  ['an indexed target', ['t = {} t[1], t[2] = 10, 20 print(t[1], t[2])'], '10\t20'],
  ['two indexed targets, one value', ['t = {} t[1], t[2] = 1 print(t[1], t[2])'], '1\tnil'],
  ['the old key is used', ['t = {} i = 1 i, t[i] = 2, 3 print(i, t[1])'], '2\t3'],
  ['an indexed target and a name',
   ['t = {} x = 0 t[1], x = 10, 20 print(t[1], x)'], '10\t20'],
  ['a name and an indexed target',
   ['t = {} x = 0 x, t[1] = 20, 10 print(x, t[1])'], '20\t10'],
  ['two tables', ['t = {} u = {} t[1], u[2] = 1, 2 print(t[1], u[2])'], '1\t2'],
  ['locals swap', ['function f() local a = 1 local b = 2 a, b = b, a print(a, b) end f()'], '2\t1'],
  ['a local target', ['function f() local a = 0 t = {} a, t[1] = 5, 6 print(a, t[1]) end f()'],
   '5\t6'],
  ['the varargs', ['function v(...) print(...) end v(1, 2, 3)'], '1\t2\t3'],
  ['the count of the varargs', ['function v(...) print(select("#", ...)) end v(1, 2, 3)'], '3'],
  ['no varargs', ['function v(...) print(select("#", ...)) end v()'], '0'],
  ['a selection', ['function v(...) print(select(2, ...)) end v(1, 2, 3)'], '2\t3'],
  ['a negative selection', ['function v(...) print(select(-1, ...)) end v(1, 2, 3)'], '3'],
  ['the whole selection', ['function v(...) print(select(1, ...)) end v(4, 5, 6)'], '4\t5\t6'],
  ['a selection past the end', ['function v(...) print(select(4, ...)) end v(1, 2, 3)'], ''],
  ['a selection far past the end', ['function v(...) print(select(9, ...)) end v(1, 2, 3)'], ''],
  ['a selection past the end is nil',
   ['function v(...) a = select(9, ...) print(a) end v(1, 2, 3)'], 'nil'],
  ['the first vararg in a single-value context',
   ['function v(...) local a = ... print(a) end v(1, 2, 3)'], '1'],
  ['the varargs returned', ['function v(...) return ... end print(v(1, 2))'], '1\t2'],
  ['the varargs returned to targets',
   ['function v(...) return ... end a, b, c = v(1, 2, 3) print(a, b, c)'], '1\t2\t3'],
  ['the varargs returned to two targets',
   ['function v(...) return ... end a, b = v(1, 2, 3) print(a, b)'], '1\t2'],
  ['a value and the varargs',
   ['function v(...) return 1, ... end a, b, c = v(7, 8) print(a, b, c)'], '1\t7\t8'],
  ['the varargs passed on',
   ['function v(...) function w(a, b) print(a, b) end w(...) end v(7, 8)'], '7\t8'],
  ['a value and the varargs passed on',
   ['function v(...) function w(a, b) print(a, b) end w(1, ...) end v(7, 8)'], '1\t7'],
  ['the varargs passed on twice',
   ['function v(...) function w(a, b) print(a, b) end w(..., ...) end v(7, 8)'], '7\t7'],
  ['the varargs in the middle', ['function v(...) print(1, ..., 9) end v(2, 3)'], '1\t2\t9'],
  ['the varargs of a nested function',
   ['function v(...) function w(...) print(select("#", ...)) end w(1, 2, 3) end v(9)'], '3'],
  ['a select as a statement', ['function v(...) select(2, ...) end v(1, 2)'], ''],
  ['a local list takes the values in order',
   ['function f() local a, b = 1, 2 print(a, b) end f()'], '1\t2'],
  ['a local list takes a group',
   ['function p() return 4, 5 end function f() local a, b = p() print(a, b) end f()'], '4\t5'],
  ['a local list pads with nil',
   ['function f() local a, b = 1 return b end print(f())'], 'nil'],
];

test('the multiple values and the varargs work', () => {
  for (const [name, prog, expected] of values) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the multiple values leave the data stack at depth 0', () => {
  for (const [name, prog] of values) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The errors of the group and the varargs.
const valueErrors = [
  ['... outside a vararg function', ['print(...)'], 'LERR -47 '],
  ['... in a plain function', ['function f() return ... end f()'], 'LERR -47 '],
  ['select in a plain function', ['function f() return select("#", ...) end f()'], 'LERR -47 '],
  ['a select of zero', ['function v(...) print(select(0, ...)) end v(1, 2, 3)'], 'LERR -48 '],
  ['a negative select past the end',
   ['function v(...) print(select(-4, ...)) end v(1, 2, 3)'], 'LERR -48 '],
];

test('the varargs fail where they should', () => {
  for (const [name, prog, expected] of valueErrors) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the varargs errors leave the data stack at depth 0', () => {
  for (const [name, prog] of valueErrors) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The globals of a session: the name table holds 128 names, not 16.  A
// session is reset by `lila`, so each run below starts from an empty table.
test('the globals go past sixteen', () => {
  const lines = [];
  for (let i = 1; i <= 64; i++) lines.push(`g${i} = ${i}`);
  lines.push('print(g1, g16, g17, g64)');
  assert.equal(h.runProgram(lines), '1\t16\t17\t64');
});

// The global names live in a raw heap block now; the collector has to root
// it, and a new session has to rebuild it.
test('the global names live in the heap and survive a collection', () => {
  h.line('100 l-gcthresh ! 1 l-gcgrow !', 4_000_000);
  const lines = [];
  for (let i = 1; i <= 40; i++) lines.push(`gname_${i} = ${i}`);
  lines.push('print(gname_1, gname_40)');
  assert.equal(h.runProgram(lines), '1\t40');
  // A new session re-allocates the block and re-adds the native names.
  assert.equal(h.runProgram(['g = 7 print(g)']), '7');
  h.line('49152 l-gcthresh ! 16384 l-gcgrow !', 4_000_000);
});

test('the globals stop at the limit', () => {
  // The twenty-one base natives take twenty-one of the 128 names, so a
  // program has 107 before the optional prelude adds its own names.
  const lines = [];
  for (let i = 1; i <= 107; i++) lines.push(`h${i} = ${i}`);
  lines.push('print(h1, h107)');
  assert.equal(h.runProgram(lines), '1\t107');
  const over = [];
  for (let i = 1; i <= 108; i++) over.push(`h${i} = ${i}`);
  assert.equal(h.runProgram(over), 'LERR -6 ');
});

// The nested assignment: t[x][y] = z, and deeper.  The intermediate places
// are read before the store, so the keys are the values they had before.
const nested = [
  ['two levels', ['t = {} t[1] = {} t[1][2] = 5 print(t[1][2])'], '5'],
  ['three levels',
   ['t = {} t[1] = {} t[1][2] = {} t[1][2][3] = 7 print(t[1][2][3])'], '7'],
  ['string keys', ['t = {} t["a"] = {} t["a"]["b"] = 9 print(t["a"]["b"])'], '9'],
  ['the key is the old value',
   ['i = 1 t = {} t[i] = {} t[i][i] = 8 print(t[1][1], i)'], '8\t1'],
  ['a mixed target list',
   ['t = {} t[1] = {} t[1][2], x = 4, 5 print(t[1][2], x)'], '4\t5'],
  ['two nested targets',
   ['t = {} u = {} t[1] = {} u[1] = {} t[1][2], u[1][2] = 3, 4 print(t[1][2], u[1][2])'],
   '3\t4'],
  ['a group as the value',
   ['function p() return 5, 6 end t = {} t[1] = {} t[1][2], x = p() print(t[1][2], x)'],
   '5\t6'],
  ['a missing intermediate table', ['t = {} t[1][2] = 5 print(t[1][2])'], 'LERR -29 '],
  ['nil deletes the key',
   ['t = {} t[1] = {} t[1][2] = 3 t[1][2] = nil print(t[1][2])'], 'nil'],
  ['the element is called',
   ['function f(x) return x + 1 end t = {} t[1] = {} t[1][2] = f print(t[1][2](4))'],
   '5'],
];

test('the nested assignment works', () => {
  for (const [name, prog, expected] of nested) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the nested assignment leaves the data stack at depth 0', () => {
  for (const [name, prog] of nested) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The generic for and the iterators of B6.
const iteration = [
  ['pairs over three entries',
   ['t = {} t["a"] = 1 t["b"] = 2 t["c"] = 3',
    'for k, v in pairs(t) do print(k, v) end'], 'a\t1\nb\t2\nc\t3'],
  ['ipairs over an array',
   ['t = {} t[1] = "x" t[2] = "y" t[3] = "z"',
    'for i, v in ipairs(t) do print(i, v) end'], '1\tx\n2\ty\n3\tz'],
  ['ipairs stops at a hole',
   ['t = {} t[1] = "x" t[2] = "y" t[4] = "w"',
    'for i, v in ipairs(t) do print(i, v) end'], '1\tx\n2\ty'],
  ['an empty table',
   ['t = {}', 'for k, v in pairs(t) do print(k, v) end', 'print("done")'], 'done'],
  ['one loop variable',
   ['t = {} t["a"] = 1 t["b"] = 2', 'for k in pairs(t) do print(k) end'], 'a\nb'],
  ['break inside the loop',
   ['t = {} t[1] = 1 t[2] = 2 t[3] = 3',
    'for i, v in ipairs(t) do if i == 2 then break end print(i) end'], '1'],
  ['nested loops',
   ['t = {} t[1] = 1 t[2] = 2 u = {} u[1] = 10 u[2] = 20',
    'for i, a in ipairs(t) do for j, b in ipairs(u) do print(i * j) end end'],
   '1\n2\n2\n4'],
  ['pairs as a value',
   ['t = {} t["x"] = 7', 'f = pairs', 'for k, v in f(t) do print(k, v) end'], 'x\t7'],
  ['next directly',
   ['t = {} t["a"] = 5', 'k, v = next(t, nil) print(k, v)',
    'k2, v2 = next(t, k) print(k2, v2)'], 'a\t5\nnil\tnil'],
  ['the loop variables are locals',
   ['i = 99 t = {} t[1] = 1', 'for i, v in ipairs(t) do print(i) end', 'print(i)'],
   '1\n99'],
  ['the names are gone after the loop',
   ['t = {} t[1] = 1', 'for i, v in ipairs(t) do end', 'print(i, v)'], 'nil\tnil'],
];

test('the generic for iterates', () => {
  for (const [name, prog, expected] of iteration) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the generic for leaves the data stack at depth 0', () => {
  for (const [name, prog] of iteration) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

const iterationErrors = [
  ['next on a value that is not a table', ['k, v = next(5, nil)'], 'LERR -49 '],
  ['next with a key that is not in the table',
   ['t = {} t["a"] = 5', 'k, v = next(t, "zz")'], 'LERR -50 '],
  ['a generic for without an in', ['for i, v t do end'], 'LERR -56 '],
];

test('the generic for fails where it should', () => {
  for (const [name, prog, expected] of iterationErrors) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the generic for errors leave the data stack at depth 0', () => {
  for (const [name, prog] of iterationErrors) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The table constructors of B7.
const constructors = [
  ['the empty constructor', ['t = {} print(#t)'], '0'],
  ['the array part', ['t = {10, 20, 30} print(t[1], t[2], t[3], #t)'], '10\t20\t30\t3'],
  ['the record part', ['t = {x = 1, y = 2} print(t["x"], t["y"])'], '1\t2'],
  ['a mixed constructor', ['t = {1, 2, x = 3, 4} print(t[1], t[2], t[3], t["x"])'], '1\t2\t4\t3'],
  ['a trailing comma', ['t = {1, 2,} print(t[1], t[2], #t)'], '1\t2\t2'],
  ['a nested constructor', ['t = {{1}, {2, 3}} print(t[1][1], t[2][2])'], '1\t3'],
  ['string values', ['t = {"a", "b"} print(t[1], t[2])'], 'a\tb'],
  ['a call as the last value',
   ['function p() return 7, 8 end t = {1, p()} print(t[1], t[2], t[3], #t)'],
   '1\t7\t8\t3'],
  ['a call as the only value',
   ['function p() return 7, 8 end t = {p()} print(t[1], t[2], #t)'], '7\t8\t2'],
  ['a call with no values at the end',
   ['function p() end t = {1, p()} print(t[1], t[2], #t)'], '1\tnil\t1'],
  ['the last field of a record is a call',
   ['function p() return 7 end t = {x = p()} print(t["x"])'], '7'],
  ['a constructor in a function',
   ['function f() local t = {1, 2} return t[2] end print(f())'], '2'],
];

test('the table constructors work', () => {
  for (const [name, prog, expected] of constructors) {
    assert.equal(h.runProgram(prog), expected, name);
  }
});

test('the table constructors leave the data stack at depth 0', () => {
  for (const [name, prog] of constructors) {
    h.runProgram(prog);
    assert.equal(h.depth(), 0, name);
  }
});

// The pending source of a statement: a function body of sixty statements is
// 699 characters and 300 tokens, which the old 700-character and 256-token
// limits refused.  The caps are now 1,800 characters and 512 tokens.
test('a long function body compiles', () => {
  const lines = ['function f()', 'local n = 0'];
  for (let i = 0; i < 60; i++) lines.push(`n = n + ${i}`);
  lines.push('return n', 'end', 'print(f())');
  assert.equal(h.runProgram(lines, 60_000_000, false, 40_000_000), '1770');
});

test('the long function leaves the data stack at depth 0', () => {
  const lines = ['function f()', 'local n = 0'];
  for (let i = 0; i < 60; i++) lines.push(`n = n + ${i}`);
  lines.push('return n', 'end', 'f()');
  h.runProgram(lines, 60_000_000, false, 40_000_000);
  assert.equal(h.depth(), 0);
});

// The environment of the session: the ! commands and the numbered lines of
// the program buffer.  Typed LILA still runs at once.
const env = (lines, ...rest) => h.runProgram(lines, 40_000_000, false, 20_000_000, ...rest);

test('the help and the directory answer', () => {
  assert.match(env(['!help']), /!run/);
  assert.match(env(['!help']), /a line with a number/);
  assert.match(env(['!dir']), /hello/);
});

test('a numbered line goes to the buffer, not to the compiler', () => {
  assert.equal(env(['10 x = 1', '20 x = x + 2', '!list']),
               '   10  x = 1\n   20  x = x + 2');
});

test('the buffer runs and its numbers sort', () => {
  assert.equal(env(['10 x = 1', '20 x = x + 10', '15 x = x * 2', '!list']),
               '   10  x = 1\n   15  x = x * 2\n   20  x = x + 10');
  assert.equal(env(['10 x = 1', '20 x = x + 10', '15 x = x * 2', '!run', 'print(x)']),
               '12');
});

test('a number replaces a line and a bare number deletes one', () => {
  assert.equal(env(['10 x = 1', '10 x = 5', '!run', 'print(x)']), '5');
  assert.equal(env(['10 x = 1', '20 y = 2', '15 z = 3', '20', '!list']),
               '   10  x = 1\n   15  z = 3');
});

test('!new empties the buffer', () => {
  assert.equal(env(['10 x = 1', '!new', '!list', 'print("empty")']), 'empty');
});

test('a program reports the line of its error', () => {
  assert.equal(env(['10 x = ', '!run']), '10 : LERR -23 ');
  assert.equal(env(['10 x = 1', '20 y = )', '!run']), '20 : LERR -9 ');
});

test('a missing slice and an unknown command are named', () => {
  assert.equal(env(['!run nope']), 'no such slice: nope');
  assert.equal(env(['!zzz']), '? zzz');
});

test('a text slice is listed and run', () => {
  assert.match(env(['!list hello']), /^   10  \\ screens\/flash\/hello\.fth/);
  assert.equal(env(['!run hello']), '10 : LERR -13 ');
});

test('plain LILA still runs at once', () => {
  assert.equal(env(['x = 3', 'print(x)', '10 y = 4', 'print(y)']), '3\nnil');
});

test('the environment leaves the data stack at depth 0', () => {
  env(['!help', '!dir', '10 x = 1', '!list', '!run', '!new', '!run nope', '!zzz']);
  assert.equal(h.depth(), 0);
});

// Saving, loading, renaming and renumbering the program buffer.
const after = (text, marker) => {
  const at = text.indexOf(marker);
  return at < 0 ? text : text.slice(at + marker.length);
};

test('!save writes a slice and !list reads it back', () => {
  const out = env(['10 x = 1', '20 x = x + 2', '!save t1', '!new', '!list t1']);
  // The intermediate !new prompt/echo is part of the captured console text.
  const body = after(out, 'saved t1\n').replace(/^L> [^\n]*\n/, '');
  assert.equal(body, '   10  x = 1\n   20  x = x + 2');
});

test('!load brings a saved program back and !run runs it', () => {
  const out = env(['10 x = 4', '!save t2', '!new', '!load t2', '!run', 'print(x)']);
  assert.match(out, /saved t2/);
  assert.equal(out.slice(-1), '4');
});

test('!save with no name writes back to the named slice', () => {
  const out = env(['10 x = 7', '!save t3', '10 x = 9', '!save', '!new', '!load t3',
                   '!run', 'print(x)']);
  assert.equal(out.slice(-1), '9');
});

test('!rename changes the name of a slice', () => {
  const out = env(['10 x = 1', '!save t4', '!rename t4 t5', '!list t5']);
  assert.match(out, /renamed/);
  assert.equal(after(out, 'renamed\n'), '   10  x = 1');
  const gone = env(['10 x = 1', '!save t6', '!rename t6 t7', '!list t6']);
  assert.equal(gone.slice(-17), 'no such slice: t6');
});

test('!renumber steps the lines by ten', () => {
  assert.equal(env(['10 a = 1', '20 b = 2', '15 c = 3', '!renumber', '!list']),
               'renumbered\n   10  a = 1\n   20  c = 3\n   30  b = 2');
});

test('!load and !save accept an explicit BF: prefix', () => {
  const out = env(['10 x = 5', '!save BF:t10', '!new', '!load BF:t10', '!run', 'print(x)']);
  assert.match(out, /saved t10/);
  assert.equal(out.slice(-1), '5');
});

test('!edit refuses SD: until lilasd is loaded', () => {
  assert.match(env(['!edit SD:hello']), /SD: needs lilasd/);
  assert.match(env(['!load SD:hello']), /SD: needs lilasd/);
  assert.match(env(['!save SD:hello']), /SD: needs lilasd/);
});

test('the save commands report a bad name', () => {
  assert.equal(env(['10 x = 1', '!save']), '? a name: !save name');
  assert.equal(env(['!load nope']), 'no such slice: nope');
  assert.equal(env(['!rename nope x']), 'no such slice: nope');
  assert.equal(env(['!rename hello abcdefghijklm']),
               '? a slice name is at most 12 characters');
  assert.equal(env(['10 x = 1', '!save abcdefghijklm']),
               '? a slice name is at most 12 characters');
});

test('the save commands leave the data stack at depth 0', () => {
  env(['10 x = 1', '!save t8', '!rename t8 t9', '!renumber', '!load t9', '!run', '!new']);
  assert.equal(h.depth(), 0);
});

test('!edit launches ted on the BF program and returns', { timeout: 120_000 }, () => {
  const sim = h.sim;
  const tileRow = (row, count = 80) => {
    let s = '';
    for (let c = 0; c < count; c++) {
      const w = sim.memory[0xF1000 + row * 82 + c] & 0xFFFF;
      s += (w & 0x8000) ? String.fromCharCode(0x20 + (w & 0x1FF)) : ' ';
    }
    return s;
  };
  h.startSession();
  const from = h.out.length;
  for (const ch of '!edit hello\n') sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  h.pump(40_000_000, () => tileRow(23, 60).includes('ted hello'));
  assert.match(tileRow(0, 40), /hello\.fth/);
  sim.kbdBuffer.push(0x11);                       // ^Q
  h.pump(40_000_000, () => h.out.slice(from).endsWith('\nL> '));
  assert.ok(h.sim.running);
  h.type('!quit', 20_000_000, true);
});

test('!delete frees a BF file and removes its entry', { timeout: 120_000 }, () => {
  h.line('s" lilasd" need');
  const out = env(['10 x = 1', '!save tdel', '!delete tdel', '!load tdel']);
  assert.match(out, /deleted tdel/);
  assert.match(out, /no such slice: tdel/);
  assert.equal(h.depth(), 0);
});
