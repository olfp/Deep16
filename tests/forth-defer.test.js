// DEFER / IS / [IS] — the boot start words in forth/start.fth.
//
// A DEFER is a word whose action is an xt the program points elsewhere later.
// Its body is laid out like a VALUE's, one cell behind the code field and
// filled with CREATE + `,`, so >BODY addresses it and TO's store serves IS.
// The tests pin the three things a port depends on: an xt set at run time, an
// xt set while compiling, and [IS] as the compile-only spelling FCP looks for.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped } from './dict-harness.js';

const h = bootConsole(shipped);
const type = (line) => h.type(line);

type('defer d');
type(': plus1 1 + ;');
type(": setmul ['] * is d ;");
type(": neg ['] negate [is] d ;");

test('IS stores an xt at run time', () => {
  assert.match(type("' plus1 is d"), /ok/);
  assert.match(type('5 d .'), /5 d \. 6  ok/);
});

test('IS stores an xt while compiling', () => {
  assert.match(type('setmul'), /ok/);
  // d now holds `*`; setmul is what put it there.
  assert.match(type('6 7 d .'), /6 7 d \. 42  ok/);
});

test('[IS] is the compile-only spelling', () => {
  assert.match(type('neg'), /ok/);
  assert.match(type('9 d .'), /9 d \. -9  ok/);
});

test('IS inside a control structure keeps the compiler stack', () => {
  // IS runs while the definition is being compiled; if the store jumped back
  // to the interpreter instead of returning, the leaked return address would
  // be taken for the IF's control slot and `then` would miscompile.
  assert.match(type(": choose if ['] 1+ is d else ['] 1- is d then ;"), /ok/);
  assert.match(type('1 choose'), /ok/);
  assert.match(type('5 d .'), /5 d \. 6  ok/);
  assert.match(type('0 choose'), /ok/);
  assert.match(type('5 d .'), /5 d \. 4  ok/);
});

test('a defer body is a BODY a program can address', () => {
  assert.match(type("' negate is d"), /ok/);
  assert.match(type("' d >body @ ' negate = ."), /-1  ok/);
});

test('an unset defer stops instead of jumping through zero', () => {
  assert.match(type('defer e'), /ok/);
  assert.match(type('e'), /uncaught exception/);
});
