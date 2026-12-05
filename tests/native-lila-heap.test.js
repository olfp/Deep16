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
  // its end is the -1 of NIL-BLOCK, not the 0 of the first block.  No
  // cell is in use, and the collector has not run yet.
  assert.equal(forth('h-init l-hp @ .'), '0');
  assert.equal(forth('l-hf @ .'), '-1');
  assert.equal(forth('l-hused @ .'), '0');
  assert.equal(forth('l-gcfloor @ .'), '0');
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
  // The collector is off here: with it on, the tables that the loop drops
  // are reclaimed as they are dropped.
  forth('lila-gc off');
  h.startSession();
  h.type('i = 0', 4_000_000, false);
  const out = h.type('while i < 1200 do t = {} i = i + 1 end', 120_000_000, false);
  assert.match(out, /LERR -34/, out.replace(/\r/g, ''));
  h.type('!quit', 4_000_000, true);  // `!quit` ends the session
  forth('lila-gc on');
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
  // The collector is off here: with it on, the strings that the loop drops
  // are reclaimed as they are dropped.
  forth('lila-gc off');
  const chunk = 'c'.repeat(50);
  const out = h.runSource([
    'x = ""',
    'i = 0',
    `while i < 100 do x = x .. "${chunk}" i = i + 1 end`,
  ].join('\n'));
  assert.match(out, /LERR -34/, out.replace(/\r/g, ''));
  forth('lila-gc on');
  assert.ok(h.sim.running);
});

// The collector of the profile.  It is the host's mark and sweep with one
// change: the roots are known exactly, because the collector runs between
// the statements of a line, where the data stack is empty.  The roots are
// the globals of the session and the string literals of the line.
test('the collector gives a block that nothing points at back', () => {
  // A block of a hundred cells: the payload follows the four-cell header.
  assert.equal(forth('h-init 100 1 halloc drop l-hused @ .'), '104');
  assert.equal(forth('gc-collect l-hused @ .'), '0');
  // The block is on the free list now, and the next request takes it.
  assert.equal(forth('l-hf @ h-size@ .'), '100');
  assert.equal(forth('100 1 halloc dup . drop'), '4');
});

test('the collector keeps the table that is still in use', () => {
  // The table and its slots are in the heap, and the global points at the
  // table: the sweep may not take them away.
  assert.equal(h.runProgram(['t = {}', 't["x"] = 1', 'print(t["x"])']), '1');
  const before = Number(forth('l-hused @ .'));
  const after = Number(forth('gc-collect l-hused @ .'));
  // Everything in the heap is still reachable: the table, its key and the
  // literal of the last line.
  assert.equal(after, before);
  assert.ok(after > 0, 'the table should still be there');
  assert.equal(forth('l-tb @ t-count@ .'), '1');
  assert.equal(forth('l-tb @ t-cap@ .'), '8');
});

test('the collector keeps what a table holds', () => {
  // The value of a slot may be a string or another table: the collector
  // has to follow the table into its slots, or the string and the second
  // table are taken away while the first one still points at them.
  assert.equal(h.runProgram([
    't = {}',
    'u = {}',
    'u["k"] = "v"',
    't["u"] = u',
    't["s"] = "text"',
    'print(t["s"])',
  ]), 'text');
  const before = Number(forth('l-hused @ .'));
  assert.equal(Number(forth('gc-collect l-hused @ .')), before);
});

test('the collector reclaims a table that was dropped', () => {
  // The second table replaces the first one in the global, so the first
  // one is garbage: the sweep gives its two blocks back.
  assert.equal(h.runProgram(['t = {}', 't = {}']), '');
  const before = Number(forth('l-hused @ .'));
  const after = Number(forth('gc-collect l-hused @ .'));
  assert.ok(after < before, `the dropped table should be gone: ${before} -> ${after}`);
  assert.ok(after > 0, 'the table that is in use should stay');
});

// The collector has to see the frames of the calls: a function value that
// is only in a local of a frame is still in use.  The frame is built by
// hand here, because the Forth prompt is the only way into the value
// stack: the header of a frame is five cells and the locals follow it,
// three cells each.
test('the collector keeps a function value that is only in a local', () => {
  forth('h-init');
  forth('variable l-blk drop variable l-fn drop');
  forth('10 HT-CODE halloc l-blk !');       // the code block of the frame
  forth('10 HT-CODE halloc l-fn !');        // the code block of the value
  // The frame: the base of the frame, its header and one local.
  forth('0 l-fp ! 9 l-vsp !');
  forth('0 0 l-vstk + !');                  // the place to come back to
  forth('l-blk @ 3 + 1 l-vstk + !');        // the base of the code
  forth('0 2 l-vstk + !');                  // the flag of the code
  forth('-1 3 l-vstk + !');                 // the frame of the caller
  forth('1 4 l-vstk + !');                  // the number of the locals
  forth('0 5 l-vstk + !');                  // the number of the varargs
  // The local: the function value (the block, 0, the tag 6).
  forth('l-fn @ 6 l-vstk + !');
  forth('0 7 l-vstk + !');
  forth('6 8 l-vstk + !');
  assert.equal(forth('l-hused @ .'), '28');
  // The collection keeps both blocks: the one of the frame and the one of
  // the value that the local holds.  A block that was not marked is given
  // back, so the number of the cells in use would drop without it.
  assert.equal(forth('gc-collect l-hused @ .'), '28');
  // The frame is gone: the next session starts with an empty stack.
  forth('-1 l-fp ! 0 l-vsp !');
});

// The other half: a function value that nothing points at is garbage, and
// the sweep gives its block back.
test('the collector reclaims a function value that was dropped', () => {
  // The permanent blocks are the global names, the type-name strings and
  // the global values.  A collection keeps them, so compare with that floor.
  const base = Number(forth('h-init l-sym-init l-tnames-init l-vars-init l-buffers-init l-hused @ .'));
  assert.equal(h.runProgram(['f = function() return 1 end', 'f = nil']), '');
  const before = Number(forth('l-hused @ .'));
  assert.ok(before > base, 'the block of the function should be there');
  assert.equal(Number(forth('gc-collect l-hused @ .')), base);
});

test('the collector keeps every free block', () => {
  // Three blocks in the heap, the one in the middle kept alive by a global:
  // the sweep puts the two dead blocks on the free list again, and both of
  // them have to be there - a list that holds only the last one would lose
  // the room of the first one for good.
  forth('h-init');
  forth('variable pa drop variable pb drop variable pc drop');
  forth('10 1 halloc pa !');                       // dead
  forth('5 h-str pb !');                            // alive: a string in a global
  forth('10 1 halloc pc !');                       // dead
  assert.equal(forth('l-hp @ .'), '38');
  forth('l-vars-init');
  forth('pb @ 1+ 5 3 0 v-store');                  // the string is global 0
  const bump = forth('l-hp @ .');
  forth('gc-collect');
  // The free list is the two dead blocks, in address order.
  assert.equal(forth('l-hf @ .'), '0');
  assert.equal(forth('l-hf @ h-free-next@ .'), '24');
  // And both of them can be taken again, without moving the bump pointer.
  assert.equal(forth('10 1 halloc dup . drop'), '4');
  assert.equal(forth('10 1 halloc dup . drop'), '28');
  assert.equal(forth('l-hp @ .'), bump);
  forth('h-init');
});

test('the collector merges the free blocks that follow each other', () => {
  // Two dead blocks that follow each other are one block of twice the
  // size: the room has to stay in one piece, or the strings that grow in a
  // loop never fit again.
  forth('h-init');
  forth('10 1 halloc drop');
  forth('10 1 halloc drop');
  forth('gc-collect');
  assert.equal(forth('l-hf @ h-size@ .'), '24');
  assert.equal(forth('l-hf @ h-free-next@ .'), '-1');
  assert.equal(forth('l-hused @ .'), '0');
  forth('h-init');
});

test('the flag turns the collector off', () => {
  assert.equal(forth('lila-gc off l-gc? @ .'), '0');
  assert.equal(forth('lila-gc on l-gc? @ .'), '-1');
  // The flag is what the runtime looks at: the collection point of the
  // bytecode does nothing when the flag is off.  The heap is filled to
  // the threshold by hand, because the flag has to be seen at the
  // collection point and not at the sweep.
  forth('h-init 100 1 halloc drop');
  forth('49152 l-hused ! 0 l-gcfloor !');
  forth('lila-gc off op-collect');
  assert.equal(forth('l-hused @ 49152 - .'), '0');       // no collection
  forth('lila-gc on op-collect');
  assert.equal(forth('l-hused @ 49152 - .'), '-104');    // the block was swept
  forth('h-init');
});

test('the collector runs between the statements of a line', () => {
  // Every concatenation allocates a new block and drops the old one.  The
  // loop leaves more than half the segment behind, so without the
  // collector the heap fills up; with it, the strings that are dropped
  // are reclaimed as they are dropped.
  const chunk = 'c'.repeat(70);
  const out = h.runSource([
    'x = ""',
    'i = 0',
    `while i < 50 do x = x .. "${chunk}" i = i + 1 end`,
    'print(#x)',
  ].join('\n'), 60_000_000);
  assert.doesNotMatch(out, /LERR/, out.replace(/\r/g, ''));
  assert.match(out, /\n3500/, out.replace(/\r/g, ''));
  // The heap holds the string that is in use and the literals of the line,
  // not the fifty strings that were dropped.
  assert.ok(Number(forth('l-hused @ .')) < 13_000);
  assert.ok(h.sim.running);
});

test('the bytecode of a line cannot run past the buffer', () => {
  // The check is a safety net: the 255-token cap keeps the bytecode of a
  // line inside the buffer today (three cells per token at the most and
  // one per statement: 1,020 cells), but the buffer is checked anyway,
  // because a bytecode that runs past it would write over the symbol
  // table.
  forth(": bc1 1024 l-cp ! 0 ['] code, catch . drop ;");
  assert.equal(forth('bc1'), '-37');
  // A jump reserves a cell for its target, and that cell has to be in
  // the buffer as well.
  forth(": bc2 1023 l-cp ! 0 ['] code, catch drop 1023 l-cp ! ['] l-jz catch . ;");
  assert.equal(forth('bc2'), '-37');  forth('0 l-cp !');
  assert.equal(h.depth(), 0);
});
