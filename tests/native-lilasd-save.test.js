// lilasd on a card: save, load, copy, delete, rename and the ted hand-off.
// This runs in its own process: a second boot in the same VM would declare
// the assembler globals twice, and the FAT state of the no-card routing test
// must not leak into the card test.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootNative } from './native-lila-harness.js';
import { buildVolume } from './fat-fixture.js';

const h = bootNative();
h.boot();
h.line('s" lilasd" need');
h.sim.sdCard.sectors = buildVolume();


