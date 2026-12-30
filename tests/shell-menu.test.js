// The resident shell's `menu` command is the thin TP3-style workbench around
// TED.EXE. It holds work/main names and the volume, launches Ted through the
// existing startup block, runs shell commands from the same resident segment,
// and returns to the menu after Ted or a compiled EXE finishes.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { bootConsole, shipped } from './dict-harness.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { readIfContent, fileAttribute } from '../scripts/make_if_content.mjs';

function customIf(extra = []) {
  const files = readIfContent('artifacts/if');
  for (const [name, data] of extra) {
    files.push({ name, data, attr: fileAttribute(name) });
  }
  return buildIfImage({ files }).image;
}

function key(sim, text) {
  for (const ch of String(text)) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
}

function uart(sim, text) {
  for (const ch of String(text)) sim.uartRxPush(ch === '\n' ? 13 : ch.charCodeAt(0));
}

function waitText(h, predicate, cap = 40_000_000) {
  const from = h.out().length;
  const ok = h.pump(cap, () => predicate(h.out().slice(from)));
  assert.ok(ok, `timed out waiting for menu output; tail: ${JSON.stringify(h.out().slice(-240))}`);
  return h.out().slice(from);
}

function tileRow(sim, row, count = 80) {
  let out = '';
  for (let c = 0; c < count; c++) {
    const w = sim.memory[0xF1000 + row * 82 + c] & 0xFFFF;
    out += (w & 0x8000) ? String.fromCharCode(0x20 + (w & 0x1FF)) : ' ';
  }
  return out;
}

test('menu shows the TP3 screen, edits names/volume and returns to the shell', () => {
  const h = bootConsole(shipped, { stayShell: true });
  const sim = h.sim;

  const shown = h.send('menu', 20_000_000, (s) => s.endsWith('menu> '));
  assert.match(shown, /Oberon-2 workbench \(TP3 menu\)/);
  assert.match(shown, /Work file: IF:HELLO\.MOD/);
  assert.match(shown, /Main file: IF:HELLO\.MOD/);
  assert.match(shown, /Volume:    IF/);
  assert.match(shown, /E edit\s+C compile\s+R run\s+S save\s+O options/);
  assert.match(shown, /W work\s+M main\s+D dir\s+L list\s+Q quit/);
  assert.ok(shown.endsWith('menu> '), 'menu prompt is shown');

  // A bare work name gets the current volume prefix and .MOD explicitly.
  uart(sim, 'w');
  waitText(h, (s) => s.includes('Work file: ') && s.endsWith('Work file: '));
  uart(sim, 'readme\n');
  waitText(h, (s) => s.includes('Work file: IF:README.MOD') && s.includes('menu> '));

  // Main names normalize a lowercase prefixed name; the EXE name is derived.
  key(sim, 'm');
  waitText(h, (s) => s.endsWith('Main file: '));
  key(sim, 'sd:hello\n');
  waitText(h, (s) => s.includes('Main file: SD:HELLO.MOD') && s.includes('menu> '));

  // Directory uses the selected volume (SD is not mounted in this boot).
  key(sim, 'o');
  waitText(h, (s) => s.includes('Volume:    SD') && s.includes('menu> '));
  key(sim, 'd');
  waitText(h, (s) => s.includes('SD: card not ready') && s.includes('menu> '));

  key(sim, 's');
  waitText(h, (s) => s.includes('options: volume SD') && s.includes('menu> '));

  key(sim, 'q');
  waitText(h, (s) => s.endsWith('shell> '), 10_000_000);
});

test('menu edits with Ted, lists, runs the derived EXE, and hands compile to host', () => {
  const ifBytes = customIf([
    ['HELLO.MOD', Buffer.from('MODULE Hello;\nBEGIN\nEND Hello.\n')],
    ['HELLO2.EXE', fs.readFileSync('artifacts/if/HELLO.EXE')],
  ]);
  const h = bootConsole(shipped, { stayShell: true, ifBytes });
  const sim = h.sim;

  h.send('menu', 20_000_000, (s) => s.endsWith('menu> '));

  // L lists the main source, then restores the workbench.
  key(sim, 'l');
  const listed = waitText(h, (s) => s.includes('MODULE Hello;') && s.includes('menu> '));
  assert.match(listed, /BEGIN\r\nEND Hello\.\r\n/);

  // E launches TED.EXE through the startup block with the work file.
  key(sim, 'e');
  waitText(h, (s) => s.includes('menu> ') || sim.segmentRegisters.CS === 0x7000, 20_000_000);
  assert.equal(sim.segmentRegisters.CS, 0x7000, 'Ted runs in the special slot');
  assert.ok(h.pump(40_000_000, () => tileRow(sim, 23, 60).includes('ted HELLO.MOD')),
            'Ted loaded the work file');
  assert.match(tileRow(sim, 0, 30), /^MODULE Hello;/);
  sim.kbdBuffer.push(0x11);                       // ^Q (clean buffer)
  const back = waitText(h, (s) => s.includes('menu> ') && s.includes('Work file: IF:HELLO.MOD'),
                        60_000_000);
  assert.match(back, /Oberon-2 workbench/, 'menu is redrawn after Ted returns');

  // R runs the derived HELLO2.EXE and returns to the menu.
  key(sim, 'r');
  const ran = waitText(h, (s) => s.includes('hello from ood16') && s.includes('menu> '),
                       60_000_000);
  assert.match(ran, /hello from ood16/);

  // C prints the host compile handoff and leaves the shell prompt for it.
  key(sim, 'c');
  const handoff = waitText(h, (s) => s.endsWith('shell> '), 20_000_000);
  assert.match(handoff, /compile: IF:HELLO\.MOD/);
  assert.match(handoff, /host: node ood16\/board-build\.mjs --source IF:HELLO\.MOD --run/);
});
