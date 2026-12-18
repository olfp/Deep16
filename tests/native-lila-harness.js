// Shared harness for the native LILA tests.
//
// Both tests boot the same segmented D16D image and drive the console the way
// a person at the keyboard does. `native-lila.test.js` types the compiler in
// line by line; `native-lila-slice.test.js` loads it from the config flash,
// the way the device does with `s" lila" need`.
//
// The image carries the FPU: the soft-float library and the Forth float words
// (`f+`, `f.`, `s>f`, ...). The float datatype needs them, so the compiler
// only loads on an FPU board.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { loadBrowserScripts, ROOT, bdosSource, makeIncludeResolver } from './helpers.js';
import { bootConsole, source, symbols } from './dict-harness.js';
const { buildImage } = await import('../scripts/make_image.mjs');

const DS_SEG = 0x1000;

// The fixture program, and the output lua5.4 5.4.8 prints for it.
export const PROGRAM = [
  'x = 3',
  'y = x + 4 * 2',
  'if y > 10 then print(y) else print(0) end',
  'while x < 6 do x = x + 1 end',
  'print(x)',
  'print("a" .. "b")',
  'print("a" .. "b" .. "c")',
  'print("Hello")',
  'print(y > 10)',
  'print(1 ~= 2, 2 <= 2)',
  'print(-y)',
  'print((1 + 2) * 3)',
  'print(70000)',
  'print(100000 * 3)',
  'print(2147483647)',
  'print(-2147483647)',
  'print(65536 + 1)',
  'print(-1 < 0, 100000 > 99999)',
  'if 0 then print("zero") else print("no") end',
  'print(z)',
];

export const EXPECTED = [
  '11',
  '6',
  'ab',
  'abc',
  'Hello',
  'true',
  'true\ttrue',
  '-11',
  '9',
  '70000',
  '300000',
  '2147483647',
  '-2147483647',
  '65537',
  'true\ttrue',
  'zero',
  'nil',
].join('\n');

export function bootNative() {
  const base = bootConsole(source.bytes);
  const sim = base.sim;
  const sym = symbols;
  const ds = (addr) => sim.memory[(0x6000 << 4) + addr];
  const here = () => ds(sym.dp_var);
  const limit = () => ds(sym.dict_limit_var);
  let out = base.out();

  function step(n) {
    for (let i = 0; i < n; i++) {
      if (!sim.running) return false;
      sim.step();
      if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
    }
    return true;
  }

  function pump(n, until) {
    for (let i = 0; i < n && sim.running; i++) {
      sim.step();
      if (sim.uartTx.length) out += String.fromCharCode(...sim.uartTxTake());
      if (until && (i & 63) === 0 && until()) return true;
    }
    return false;
  }

  // The DeepForth prompt is "> " at the start of a line. The LILA prompt
  // "L> " ends in "> " as well, so the newline in front of it is what tells
  // the two apart.
  const atPrompt = (from) => out.slice(from).endsWith('\n> ');

  // The LILA prompt always follows a CR of its own, so it too starts a line.
  const atLilaPrompt = (from) => out.slice(from).endsWith('\nL> ');

  // Type one line. With drainToPrompt the call waits for the DeepForth
  // prompt; without it, for the LILA prompt, because that is where the
  // `lila` word leaves the machine once it has read a source line.
  function type(text, cap, drainToPrompt) {
    const from = out.length;
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    if (drainToPrompt) {
      pump(cap, () => sim.kbdBuffer.length === 0 && atPrompt(from));
      pump(200_000, () => atPrompt(from));
    } else {
      pump(cap, () => sim.kbdBuffer.length === 0 && atLilaPrompt(from));
      pump(200_000, () => atLilaPrompt(from));
    }
    return out.slice(from);
  }

  function line(text, cap = 40_000_000) {
    return type(text, cap, true);
  }

  // What one source line printed: everything after the echo of the line
  // itself and before the prompt that follows it.  `keepCR` leaves the CR
  // bytes in: the console uses them to move the cursor, so the normal path
  // strips them and a string escape test cannot see a CR.
  function lineOutput(text, keepCR = false) {
    const nl = text.indexOf('\n');
    if (nl < 0) return '';
    let body = text.slice(nl + 1);
    if (body.endsWith('L> ')) body = body.slice(0, -3);
    return keepCR ? body : body.replace(/\r/g, '');
  }

  // The session no longer prints a prompt on the device.  The harness turns
  // the prompt on with the profile's test hook, then starts the session; the
  // hook line is typed before the captured output begins.
  function startSession() {
    type('1 l-prompts !', 2_000_000, true);
    return type('lila', 2_000_000, false);
  }

  // Type a source program one line at a time. `lila` compiles and runs
  // every line as soon as it is complete, so the output appears while the
  // lines are typed. The result is the program's own output, without the
  // echo of the lines and without the prompts.  `keepCR` keeps the CR
  // bytes, for the string escape tests.  `lineCap` is the number of
  // cycles that one line may take: a loop of a thousand turns needs more
  // than the usual four million.
  function runProgram(lines, cap = 20_000_000, keepCR = false, lineCap = 4_000_000) {
    const parts = [];
    startSession();
    for (const input of lines) {
      parts.push(lineOutput(type(input, lineCap, false), keepCR));
    }
    type('!quit', cap, true);       // `!quit` ends the session
    const body = parts.join('').replace(/\n$/, '');
    return keepCR ? body : body.replace(/\r/g, '');
  }

  // Type a source program and return everything the console showed, from
  // the `lila` echo on.  An empty line reports -23 for a pending statement
  // and keeps the session; `!quit` then ends it.
  function runSource(src, cap = 20_000_000) {
    type('1 l-prompts !', 2_000_000, true);
    const from = out.length;
    type('lila', 2_000_000, false);
    for (const input of src.split('\n')) {
      if (input !== '') type(input, 3_000_000, false);
    }
    type('', 4_000_000, false);
    type('!quit', cap, true);
    return out.slice(from).replace(/\r/g, '');
  }

  function depth(cap = 4_000_000) {
    const echoed = line('depth . cr', cap);
    const m = echoed.slice(echoed.lastIndexOf('depth . cr') + 'depth . cr'.length)
      .match(/^\s+(-?\d+)/);
    return m ? Number(m[1]) : NaN;
  }

  function boot() {
    return out;
  }

  return {
    sim,
    sym,
    slices: source,
    get out() { return out; },
    boot,
    type,
    line,
    startSession,
    runProgram,
    runSource,
    lineOutput,
    depth,
    here,
    limit,
    pump,
  };
}
