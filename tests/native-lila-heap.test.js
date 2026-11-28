// The heap of the native LILA profile.
//
// The tables of the profile live in the PSRAM of segment 0xB000, and the
// heap that hands that space out grows with them: a table takes a block for
// itself and a block for its slots, and it takes bigger blocks as it fills
// up.  The heap words are the profile's own words, so the console is the
// only way in: this file drives the same segmented D16D image as
// native-lila.test.js, loads the compiler from the config flash the way the
// device does, and then looks at the heap from the Forth prompt.
//
// native-lila-noram.test.js is the other half: a board without RAM in the
// heap segment cannot have tables at all.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootNative } from './native-lila-harness.js';

const h = bootNative();
h.boot();
const load = h.line('s" lila" need', 120_000_000);

// One Forth line at the DeepForth prompt: what it printed, without the echo
// of the line, without the status and without the prompt.
function forth(src, cap = 20_000_000) {
  const out = h.line(src, cap).replace(/\r/g, '');
  const body = out.startsWith(src) ? out.slice(src.length) : out.slice(out.indexOf('\n') + 1);
  return body.replace(/\s*ok\n> $/, '').trim();
}

test('the compiler loads from the flash', () => {
  assert.match(load, /Loading lila/, load.replace(/\r/g, ''));
  assert.ok(h.here() > 0);
});

test('the heap starts empty', () => {
  // The bump pointer is the first free header, and the free list is empty:
  // its end is the -1 of NIL-BLOCK, not the 0 of the first block.
  assert.equal(forth('h-init l-hp @ .'), '0');
  assert.equal(forth('l-hf @ .'), '-1');
  assert.equal(forth('l-ho @ .'), '-1');
});

test('a table grows with its content', () => {
  const prog = ['t = {}'];
  for (let i = 1; i <= 20; i++) prog.push(`t[${i}] = ${i}`);
  prog.push('print(#t)', 'print(t[1])', 'print(t[20])', 'print(t[7])');
  assert.equal(h.runProgram(prog), '20\n1\n20\n7');
});

test('the table grows at 75 %', () => {
  // The capacity starts at eight slots and doubles when three quarters of
  // them are taken: the seventh entry grows the table to sixteen slots, the
  // thirteenth to thirty-two.
  const inserts = (n) => {
    const prog = ['t = {}'];
    for (let i = 1; i <= n; i++) prog.push(`t[${i}] = ${i}`);
    h.runProgram(prog);
    return Number(forth('l-tb @ t-cap@ .'));
  };
  assert.equal(inserts(5), 8);
  assert.equal(inserts(6), 8);
  assert.equal(inserts(7), 16);
  assert.equal(inserts(12), 16);
  assert.equal(inserts(13), 32);
});

test('a session holds many tables', () => {
  // The heap has room for hundreds of tables; the symbol table of a session
  // is what limits the number of *named* ones.
  const many = [];
  for (const name of 'abcdefghijkl') many.push(`${name} = {}`);
  many.push('a["x"] = 1', 'l["y"] = 2', 'print(a["x"] + l["y"])');
  assert.equal(h.runProgram(many), '3');
});

test('the heap hands a block out and takes it back', () => {
  // A block of a hundred cells: the payload follows the four-cell header.
  assert.equal(forth('h-init 100 1 halloc dup . drop'), '4');
  assert.equal(forth('100 1 halloc dup . drop'), '108');
  assert.equal(forth('100 1 halloc 4 - h-size@ .'), '100');
  assert.equal(forth('100 1 halloc 4 - h-type@ .'), '1');
  // A block that is given back goes onto the free list, and the next
  // request takes it again.
  assert.equal(forth('h-init 100 1 halloc hfree l-hf @ .'), '0');
  assert.equal(forth('l-hf @ h-size@ .'), '100');
  assert.equal(forth('100 1 halloc dup . drop'), '4');
});

test('a block that is too big is split', () => {
  assert.equal(forth('h-init 20 1 halloc hfree 4 1 halloc dup . drop'), '4');
  // The rest of the block stays on the free list: twenty cells less the
  // four taken and the four of the new header.
  assert.equal(forth('l-hf @ h-size@ .'), '12');
  assert.equal(forth('l-hf @ h-free-next@ .'), '-1');
  // The remainder is the tail of the old block.
  assert.equal(forth('l-hf @ 4 + .'), '12');
});

test('a float in a table still works', () => {
  // The FPU's far-return stub points ES at the kernel itself, so a float
  // does not care which segment the heap left ES pointing at.
  assert.equal(h.runProgram(['t = {}', 't["x"] = 1.5', 'print(t["x"])']), '1.5000 ');
  assert.equal(h.runProgram(['t = {}', 't["x"] = 1.5', 'print(t["x"] * 2)']), '3.0000 ');
});

test('the FPU finds the kernel cell whatever ES the heap left', () => {
  // The f2i far-return stub reads the saved return PC from ES:0x2F36 - the
  // kernel's cell - but the heap points ES at segment 0xB000 while it copies
  // a slot array, and at the I/O window after every access.  The stub
  // therefore points ES at segment 0 itself, like the i2f stub always did.
  // One Forth line: the REPL puts ES back at the start of every line.
  // `variable` leaves its address on the stack, so the drop balances it.
  assert.equal(forth('variable fy drop'), '');
  assert.equal(forth('0xB000 seg-base! 0 16320 fy f! fy f@ f>s .'), '1');
  assert.equal(h.depth(), 0, 'the data stack is back at depth 0');
  assert.ok(h.sim.running, 'the machine is still alive');
});

test('a heap program leaves the data stack at depth 0', () => {
  assert.equal(h.runProgram(['t = {}', 't["x"] = 1', 'print(t["x"])']), '1');
  assert.equal(h.depth(), 0);
});

test('the console still works after the heap has been used', () => {
  assert.equal(forth('1 2 + .'), '3');
  assert.ok(h.sim.running);
});

test('the heap is full: the allocator throws -34', () => {
  // A thousand cells at a time fills the 65,536 cells of the segment.
  assert.equal(forth(': fillit 1000 0 ?do 1000 1 halloc drop loop ;'), '');
  assert.equal(forth(": tryit ['] fillit catch . ;"), '');
  assert.equal(forth('tryit'), '-34');
  assert.equal(forth('depth .'), '0');
});

test('the heap is full in a session: the compiler reports -34', () => {
  // The tables of a session live in the heap, and a session that asks for
  // more than the segment holds is told so instead of running out of room.
  h.type('lila', 2_000_000, false);
  h.type('i = 0', 4_000_000, false);
  const out = h.type('while i < 1200 do t = {} i = i + 1 end', 120_000_000, false);
  assert.match(out, /LERR -34/, out.replace(/\r/g, ''));
  h.type('', 4_000_000, true);       // the blank line ends the session
  // The machine is still alive.
  assert.equal(forth('1 2 + .'), '3');
  assert.ok(h.sim.running);
});

// The strings of the profile live in the heap as well.  They used to live in
// two fixed arenas: five hundred cells for the literals of a session and two
// hundred for the concatenations.  A session that used more than that was
// told -7 or -11; now the strings take their room from the heap and the
// only limit is the segment itself.
test('a session holds more literals than the old arena', () => {
  // Ten lines of a hundred bytes each: a thousand bytes of strings, twice
  // what the old arena could hold.
  const line = 'x = "' + 'a'.repeat(100) + '"';
  const prog = [];
  for (let i = 0; i < 10; i++) prog.push(line);
  prog.push('print(#x)');
  assert.equal(h.runProgram(prog), '100');
  assert.equal(h.depth(), 0);
});

test('a session holds more concatenations than the old arena', () => {
  // The old concatenation arena held two hundred bytes.  This one grows to a
  // thousand.
  const prog = ['x = ""'];
  for (let i = 0; i < 10; i++) prog.push('x = x .. "' + 'b'.repeat(100) + '"');
  prog.push('print(#x)');
  assert.equal(h.runProgram(prog), '1000');
  assert.equal(h.depth(), 0);
});

test('the keys of a table live in the heap', () => {
  // Twenty string keys: the table grows and the keys are compared by their
  // bytes, which are in the heap.
  const prog = ['t = {}'];
  for (let i = 0; i < 20; i++) prog.push(`t["key${i}"] = ${i}`);
  prog.push('print(t["key0"] + t["key19"])');
  assert.equal(h.runProgram(prog), '19');
  assert.equal(h.depth(), 0);
});

test('a concatenation of something else is refused', () => {
  // The host raises "cannot concatenate these values".  The native profile
  // used to concatenate whatever the two operands pointed at; it says -36
  // now.
  const bad = ['print(1 .. 2)', 'print("a" .. 1)', 'print(1 .. "a")', 'print({} .. "a")'];
  for (const src of bad) {
    const text = h.runSource(src);
    const m = text.match(/LERR (-?\d+)/);
    assert.ok(m, `${src}: no LERR in ${JSON.stringify(text)}`);
    assert.equal(Number(m[1]), -36, src);
  }
});

test('the heap is full: a string reports -34', () => {
  // Every concatenation allocates a new block, so a string that grows in a
  // loop fills the segment.  The old arenas were too small to get here.
  const chunk = 'c'.repeat(50);
  const out = h.runSource([
    'x = ""',
    'i = 0',
    `while i < 100 do x = x .. "${chunk}" i = i + 1 end`,
  ].join('\n'));
  assert.match(out, /LERR -34/, out.replace(/\r/g, ''));
  assert.ok(h.sim.running);
});
