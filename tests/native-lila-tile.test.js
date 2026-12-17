// The non-mirror tile console path.  The UART-mirror harness leaves ES alone,
// so it cannot see a printer that forgets to restore the heap segment after
// the BIOS `emit`; this boot uses the shipping image and reads the tile map.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  image, symbols, shipped, noUtilImage, noUtilSymbols, SCREEN_BASE, withStartMode,
  Deep16D16DImage, Deep16Simulator,
} from './dict-harness.js';

const TILEMAP = 0xF1000;
const COLS = 82;
const ROWS = 26;

function tileText(sim) {
  let out = '';
  for (let r = 0; r < ROWS; r++) {
    let row = '';
    for (let c = 0; c < COLS; c++) {
      const t = sim.memory[TILEMAP + r * COLS + c] & 0x1ff;
      row += t ? String.fromCharCode(t + 0x20) : ' ';
    }
    out += `${row}\n`;
  }
  return out;
}

test('a Lila string prints on the non-mirror tile console', () => {
  const sim = new Deep16Simulator();
  // The Lila profile starts at the post-boot dictionary, before the Forth
  // utilities load, so boot the no-util kernel (same console, same map).
  Deep16D16DImage.scatterD16SEG(noUtilImage.words, {
    bdos: noUtilImage.bdos, sys: noUtilImage.sys, bios: noUtilImage.bios, memory: sim.memory,
    headerRanges: noUtilImage.headerRanges, dictFree: noUtilImage.dictFree,
  });
  sim.spiFlash.mem.set(withStartMode(shipped, 0), SCREEN_BASE);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;

  const waiting = () => sim.registers[15] >= noUtilSymbols.rl_getstr &&
                        sim.registers[15] < noUtilSymbols.rl_no_space;
  let steps = 0;
  for (let i = 0; i < 80_000_000; i++) {
    sim.step();
    steps++;
    if (steps > 1000 && waiting()) break;
  }
  assert.ok(waiting(), `the image stopped at 0x${sim.registers[15].toString(16)}`);

  const type = (text, cap) => {
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    for (let i = 0; i < cap && sim.running; i++) sim.step();
    assert.ok(sim.running, `the image stopped during ${JSON.stringify(text)}`);
  };

  type('s" lila-dict" load-dict drop', 60_000_000);
  type('lila', 40_000_000);
  assert.match(tileText(sim), /Lila ready\./);
  type('print("Hello Lila!")', 30_000_000);

  assert.match(tileText(sim), /Hello Lila!/,
               'the whole string is on the tile console, not only its first byte');
});
