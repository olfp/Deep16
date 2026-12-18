// The non-mirror tile console path.  The UART-mirror harness leaves ES alone,
// so it cannot see a printer that forgets to restore the heap segment after
// the BIOS `emit`; this boot uses the shipping image and reads the tile map.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  image, symbols, shipped, ifImage, SCREEN_BASE, withStartMode,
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
  // utilities load, so boot with the no-util profile (same console/map).
  Deep16D16DImage.scatterD16SEG(image.words, {
    bdos: image.bdos, sys: image.sys, bios: image.bios, memory: sim.memory,
    headerRanges: image.headerRanges, dictFree: image.dictFree,
  });
  sim.spiFlash.mem.set(withStartMode(shipped, 0), SCREEN_BASE);
  if (ifImage) sim.spiFlash.mem.set(ifImage, 0x0E0000);
  sim.d16nano = true;
  sim.segmentRegisters.CS = 0xffff;
  sim.running = true;

  const waitFor = (pred, cap) => {
    for (let i = 0; i < cap && sim.running; i++) {
      sim.step();
      if (i % 4096 === 0 && pred()) return true;
    }
    return pred();
  };
  assert.ok(waitFor(() => tileText(sim).includes('shell> '), 80_000_000),
            `the shell did not boot: ${tileText(sim).slice(-300)}`);

  const type = (text, cap, until) => {
    for (const ch of `${text}\n`) sim.kbdBuffer.push(ch === '\n' ? 13 : ch.charCodeAt(0));
    if (until) return waitFor(until, cap);
    for (let i = 0; i < cap && sim.running; i++) sim.step();
    assert.ok(sim.running, `the image stopped during ${JSON.stringify(text)}`);
    return true;
  };

  assert.ok(type('forth', 120_000_000, () => tileText(sim).includes('Hello DeepForth!')),
            `forth did not start: ${tileText(sim).slice(-300)}`);
  assert.ok(type('s" lila-dict" load-dict drop', 60_000_000,
                 () => tileText(sim).includes('> ')));
  assert.ok(type('lila', 40_000_000, () => tileText(sim).includes('Lila ready.')),
            `lila did not start: ${tileText(sim).slice(-300)}`);
  assert.match(tileText(sim), /Lila ready\./);
  assert.ok(type('print("Hello Lila!")', 30_000_000, () => tileText(sim).includes('Hello Lila!')),
            `the string did not print: ${tileText(sim).slice(-300)}`);
  assert.match(tileText(sim), /Hello Lila!/,
               'the whole string is on the tile console, not only its first byte');
});
