// The boot menu: one line, 0/Forth default, the Asm DICT path and the games
// menu. The menu is also available as `boot-menu` at the prompt, which is how
// this test drives it (the console harness has no PS/2 key before boot).
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped, manifest, symbols } from './dict-harness.js';

const h = bootConsole(shipped, { noUtil: true });
const bootOut = h.out();
const asmDelta = manifest.snapshot.deltas.find((d) => d.name === 'asm-dict');

function openMenu() {
  h.sim.tileStatus = 2;                 // make the 0xF0066 frame wait active
  const from = h.out().length;
  for (const ch of 'boot-menu\n') h.sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
  assert.ok(h.pump(5_000_000, () => h.out().slice(from).includes('0: Forth;')),
            'the boot menu line appears');
  return from;
}

test('the boot prints the one-line menu', () => {
  assert.match(bootOut, /0: Forth; 1: Forth\+Asm; 2: Lila; 3: Games\./);
  assert.match(bootOut, /Starting Forth\r\n/, 'the default choice is announced');
  assert.match(bootOut, /Deep16 /);
});

test('menu 1 loads the Asm DICT chain and returns to the prompt', () => {
  let from = openMenu();
  h.sim.kbdBuffer.push(0x31);           // 1
  assert.ok(h.pump(10_000_000, () =>
    h.out().slice(from).includes('Starting Forth+Asm') &&
    h.out().slice(from).endsWith('\r\n> ')),
            'the choice is announced and the menu returns');
  // The after-menu helper is outside boot-menu; the prompt test calls it too.
  h.type('u');
  h.type('be');
  assert.match(h.out().slice(from), /Starting Forth\+Asm\r\n/, 'the choice is announced');
  assert.equal(h.ds(symbols.dp_var), asmDelta.end, 'here is the asm delta end');
  assert.equal(h.number('code-base .'), -32768, 'the assembler is loaded');
});

test('menu 3 lists the games, and 0 returns to the menu and forgets them', () => {
  const before = h.ds(symbols.dp_var);
  let from = openMenu();
  h.sim.kbdBuffer.push(0x33);           // 3
  assert.ok(h.pump(20_000_000, () => h.out().slice(from).includes('Games:')),
            'the games menu appears');
  assert.match(h.out().slice(from), /Starting Games\r\n/, 'the choice is announced');
  assert.ok(h.pump(2_000_000, () => h.out().slice(from).includes('3  pacman')),
            'the alphabetical list is complete');
  const list = h.out().slice(from);
  assert.ok(list.indexOf('1  flappy') < list.indexOf('2  frogger'), 'alphabetical order');
  assert.ok(list.indexOf('2  frogger') < list.indexOf('3  pacman'), 'alphabetical order');
  h.sim.kbdBuffer.push(0x30);           // 0: back to the boot menu
  assert.ok(h.pump(10_000_000, () =>
    (h.out().slice(from).match(/0: Forth;/g) || []).length >= 2),
    '0 returns to the boot menu');
  h.sim.kbdBuffer.push(0x30);           // 0: Forth
  assert.ok(h.pump(10_000_000, () => h.out().slice(from).endsWith('\r\n> ')),
            'the boot menu returns to the prompt');
  assert.match(h.out().slice(from), /Starting Forth\r\n/, 'the second choice is announced');
  assert.equal(h.ds(symbols.dp_var), before,
               'the games and question words are forgotten');
});
