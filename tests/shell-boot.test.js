// The D16D board boots into the resident shell. The Forth REPL is entered
// explicitly with `forth`; `shell` returns to the command loop and unloads
// native shell from the Forth prompt; no shellui source is reloaded.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped } from './dict-harness.js';

test('boot lands in the shell, runs commands, and enters Forth on forth', () => {
  const h = bootConsole(shipped, { stayShell: true });
  const shell = (text, cap = 40_000_000) =>
    h.send(text, cap, (s) => s.endsWith('shell> '));

  assert.match(h.out(), /Deep16 shell/);
  assert.match(h.out(), /IF: default; type help for commands/);
  assert.ok(h.out().endsWith('shell> '), 'boot ends at the shell prompt');

  const help = shell('help');
  for (const command of ['dir', 'copy', 'rename', 'delete', 'run', 'load',
                         'list', 'ted', 'forth', 'shell', 'cls']) {
    assert.match(help, new RegExp(`(^|\\s)${command}(/|\\s|$)`, 'm'), command);
  }

  const dir = shell('dir IF:*.EXE', 60_000_000);
  assert.match(dir, /FORTH\.EXE/);
  assert.match(dir, /TED\.EXE/);
  assert.match(dir, /PACMAN\.EXE/);
  assert.doesNotMatch(dir, /SHELL\.FTH/);

  const notForth = shell('depth . cr');
  assert.match(notForth, /DEPTH\.EXE: not found/);
  assert.doesNotMatch(notForth, / ok/);
  assert.ok(notForth.endsWith('shell> '), 'a Forth word does not leave the shell');

  const entered = h.send('forth', 120_000_000, (s) => s.endsWith('\n> '));
  assert.match(entered, /Hello DeepForth!/);
  assert.ok(entered.endsWith('\n> '), 'forth enters the Forth prompt');
  assert.equal(h.number('1 2 + . cr'), 3);
  assert.equal(h.number('depth . cr'), 0);

  const back = h.send('shell', 120_000_000, (s) => s.endsWith('shell> '));
  assert.match(back, /Deep16 shell/);
  assert.doesNotMatch(back, /Loading shellui/);
  assert.ok(back.endsWith('shell> '), 'shell returns to the command loop');

  const again = h.send('forth', 120_000_000, (s) => s.endsWith('\n> '));
  assert.match(again, /Hello DeepForth!/);
  assert.ok(again.endsWith('\n> '));
  assert.equal(h.number('depth . cr'), 0);
});


test('the shell accepts UART input and mirrors its transcript for hardware smoke', () => {
  const h = bootConsole(shipped, { stayShell: true });
  const push = (text) => {
    for (const ch of text) h.sim.uartRxPush(ch === '\n' ? 13 : ch.charCodeAt(0));
  };
  let from = h.out().length;
  push('\n');                       // first UART byte also enables BIOS mirror bit 6
  assert.ok(h.pump(20_000_000, () => h.out().slice(from).endsWith('shell> ')),
            'a CR sync produces a serial shell prompt');
  from = h.out().length;
  push('help\n');
  assert.ok(h.pump(40_000_000, () => h.out().slice(from).endsWith('shell> ')),
            'a UART command runs and returns to the prompt');
  const out = h.out().slice(from);
  assert.match(out, /^help\r\ncommands: dir copy rename\/ren delete\/del run load list ted forth shell cls/);
  assert.match(out, /shell> $/);
  assert.equal(h.sim.segmentRegisters.DS, 0x9000, 'shell stays in its own segment');
});
