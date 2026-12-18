// A board without RAM in the heap segment.
//
// The heap of the native LILA profile lives in the PSRAM of segment 0xB000.
// A board that has no RAM there cannot have tables at all, and the session
// has to say so instead of writing into an address that is not there.
//
// The simulator always has a full megaword of memory, so the RAM of the
// segment is taken away here: the memory is cut short below the segment,
// so every access to it falls outside the memory of the machine.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootNative } from './native-lila-harness.js';

const h = bootNative();
h.boot();
h.line('s" lila" need', 120_000_000);

// The heap segment starts at 0xB0000 words: the physical address of the
// segment 0xB000.
const HEAP_SEG_PHYS = 0xB000 << 4;

test('a board without RAM in the heap segment refuses the session', () => {
  // The simulator has a flat memory array; model absent heap RAM by making
  // the 0xB000 segment ignore stores and read back zero, while the I/O
  // segment above it stays live.
  const real = h.sim.memory;
  assert.equal(real.length, 1048576);
  h.sim.memory = new Proxy(real, {
    get(target, prop) {
      if (typeof prop === 'string') {
        const idx = Number(prop);
        if (Number.isInteger(idx) && idx >= HEAP_SEG_PHYS && idx < 0xF0000) return 0;
      }
      return Reflect.get(target, prop);
    },
    set(target, prop, value) {
      if (typeof prop === 'string') {
        const idx = Number(prop);
        if (Number.isInteger(idx) && idx >= HEAP_SEG_PHYS && idx < 0xF0000) return true;
      }
      return Reflect.set(target, prop, value);
    },
  });

  const out = h.line('lila', 4_000_000);
  assert.match(out, /LERR -35/, out.replace(/\r/g, ''));
  assert.ok(h.sim.running);
});

test('the console still works without the heap', () => {
  const out = h.line('1 2 + .', 4_000_000).replace(/\r/g, '');
  assert.match(out, /3/, out);
  assert.ok(h.sim.running);
});
