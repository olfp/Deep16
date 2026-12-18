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
  assert.ok(back.endsWith('shell> '), 'shell returns to the suspended shell');
  assert.doesNotMatch(back, /Loading shellui/);
  assert.match(h.send('help', 40_000_000, (s) => s.endsWith('shell> ')), /commands:/);

  const again = h.send('forth', 120_000_000, (s) => s.endsWith('\n> '));
  assert.match(again, /Hello DeepForth!/);
  assert.ok(again.endsWith('\n> '));
  assert.equal(h.number('depth . cr'), 0);
});

test('the shell boots and runs commands without Forth or an IF volume', () => {
  const h = bootConsole(shipped, { stayShell: true, ifBytes: null });
  assert.match(h.out(), /Deep16 shell/);
  assert.ok(h.out().endsWith('shell> '), 'boot ends at the shell prompt without IF');
  const help = h.shell('help', 40_000_000);
  assert.match(help, /commands: dir copy/);
  const bf = h.shell('dir BF:', 60_000_000);
  assert.match(bf, /start\/TXT/);
  assert.match(bf, /shbin\/BIN/);
  const forth = h.shell('forth', 60_000_000);
  assert.match(forth, /bad executable|not found/i);
  assert.ok(forth.endsWith('shell> '), 'missing FORTH.EXE leaves the shell prompt');
});

test('Forth reads and writes the shared system cells with sys@/sys!', () => {
  const h = bootConsole(shipped);
  assert.equal(h.sysDs(0xFFC0), 0xD16C, 'system spi_caps cell');
  assert.equal(h.number('0xFFC0 sys@ u.'), 0xD16C, 'sys@ reads system DS');
  h.type('0x1234 0xFA20 sys!');
  assert.equal(h.sysDs(0xFA20), 0x1234, 'sys! writes system DS');
  assert.notEqual(h.ds(0xFA20), 0x1234, 'the private Forth DS cell is untouched');
  h.type('0 0xFA20 sys!');
  assert.equal(h.sysDs(0xFA20), 0, 'shared bridge cell restored');
  h.type('1 layout!');
  assert.equal(h.sysDs(0xFFC1), 1, 'layout! writes the system PS/2 layout cell');
  h.type('0 layout!');
  assert.equal(h.sysDs(0xFFC1), 0, 'layout restored');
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
