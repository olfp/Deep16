// Tiles-only front-end: FiT 640x360 canvas and tile build defines.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { ROOT } from './helpers.js';

class FakeClassList {
  constructor() { this.set = new Set(); }
  add(c) { this.set.add(c); }
  remove(c) { this.set.delete(c); }
  toggle(c, on) {
    const next = on === undefined ? !this.set.has(c) : !!on;
    if (next) this.set.add(c); else this.set.delete(c);
    return next;
  }
  contains(c) { return this.set.has(c); }
}

function fakeEl(id = '') {
  return {
    id, textContent: '', innerHTML: '', style: {}, disabled: false, value: '',
    dataset: {}, className: '', classList: new FakeClassList(),
    children: [], width: 0, height: 0,
    setAttribute() {}, getAttribute() { return null; },
    addEventListener() {}, appendChild(child) { this.children.push(child); },
    focus() {}, querySelector() { return null; },
  };
}

function makeCanvas() {
  const canvas = fakeEl('screen-tile-canvas');
  const image = { data: new Uint8ClampedArray(640 * 360 * 4) };
  const ctx = {
    imageSmoothingEnabled: true,
    putCalls: 0,
    createImageData(w, h) {
      assert.equal(w, 640);
      assert.equal(h, 360);
      return image;
    },
    putImageData(data) {
      assert.equal(data, image);
      this.putCalls++;
    },
  };
  canvas.getContext = () => ctx;
  canvas.ctx = ctx;
  canvas.image = image;
  return canvas;
}

const els = {
  'console-mode-btn': fakeEl('console-mode-btn'),
  'screen-display': fakeEl('screen-display'),
};
const infoFull = fakeEl('info-full');
const infoShort = fakeEl('info-short');
let canvas = null;

globalThis.window = globalThis.window || {};
globalThis.window.addEventListener = () => {};
globalThis.localStorage = {
  store: new Map(),
  getItem(k) { return this.store.has(k) ? this.store.get(k) : null; },
  setItem(k, v) { this.store.set(k, String(v)); },
};
globalThis.document = {
  addEventListener() {},
  getElementById: (id) => els[id] || null,
  querySelector: (sel) => (sel === '.screen-info-full' ? infoFull
                         : sel === '.screen-info-short' ? infoShort : null),
  createElement: (tag) => {
    if (tag === 'canvas') {
      canvas = makeCanvas();
      return canvas;
    }
    return fakeEl(tag);
  },
};

for (const f of ['js/deep16_simulator.js',
                 'js/deep16_flash_assets.js', 'js/deep16_gfx_loader.js',
                 'js/deep16_tile_engine.js', 'js/deep16_ui_screen.js',
                 'js/deep16_ui_core.js']) {
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, f), 'utf8'), { filename: f });
}
const DeepWebUI = vm.runInThisContext('DeepWebUI');
const Deep16Simulator = vm.runInThisContext('Deep16Simulator');
const Deep16ScreenUI = vm.runInThisContext('Deep16ScreenUI');
const Deep16TileEngine = vm.runInThisContext('Deep16TileEngine');

function makeUi() {
  const ui = Object.create(DeepWebUI.prototype);
  ui.simulator = new Deep16Simulator();
  ui.coreName = 'js';
  ui.useWasm = false;
  ui.wasmAvailable = false;
  ui.rtlAvailable = false;
  ui.wasmInitialized = false;
  ui.rtlInitialized = false;
  ui.wasmDirtyStart = null;
  ui.wasmDirtyEnd = null;
  ui.consoleView = 'tiles';
  ui.tileBuild = null;
  ui.tileClock = null;
  ui.tileFrame = 0;
  ui.tileVblank = false;
  ui.tileS2 = false;
  ui.tileStepsPerTick = 6000;
  ui.tileEngine = new Deep16TileEngine();
  ui.simulator.tileEngine = ui.tileEngine;
  ui.transcript = [];
  ui.addTranscriptEntry = (msg, kind) => ui.transcript.push(`[${kind || 'info'}] ${msg}`);
  ui.status = () => {};
  ui.setUploadHint = () => {};
  ui.updateUploadButton = () => {};
  ui.updateTraceButton = () => {};
  ui.updateEchoButton = () => {};
  ui.screenUI = new Deep16ScreenUI(ui);
  return ui;
}

test('front-end is tiles-only with tile build defines', () => {
  const ui = makeUi();
  assert.equal(ui.consoleMode(), 'tiles');
  assert.equal(ui.screenUI.mode, 'tiles');
  assert.deepEqual(ui.assembleDefines(), { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1 });
  assert.ok(els['screen-display'].classList.contains('tile-view'));
  assert.ok(canvas.classList.contains('visible'));
});

test('the tile overlay has a Ctrl key for touch keyboards', () => {
  const ui = makeUi();
  assert.ok(ui.screenUI.ctrlButton, 'the overlay created the Ctrl button');
  assert.equal(ui.screenUI.ctrlButton.textContent, 'Ctrl');
  assert.equal(ui.screenUI.ctrlArmed, false);

  ui.screenUI.toggleCtrl();
  assert.equal(ui.screenUI.ctrlArmed, true, 'the first tap arms Ctrl');
  assert.equal(ui.screenUI.consumeCtrl({ key: 's' }, 's'.charCodeAt(0)), 0x13,
               'Ctrl-S');
  assert.equal(ui.screenUI.ctrlArmed, false, 'the control key is one-shot');

  ui.screenUI.toggleCtrl();
  assert.equal(ui.screenUI.consumeCtrl({ key: 'Q' }, 'Q'.charCodeAt(0)), 0x11,
               'an uppercase Q still maps to Ctrl-Q');
  ui.screenUI.toggleCtrl();
  ui.screenUI.toggleCtrl();             // arm, then disarm
  assert.equal(ui.screenUI.consumeCtrl({ key: 'a' }, 'a'.charCodeAt(0)),
               'a'.charCodeAt(0), 'a released Ctrl passes the letter through');
  ui.screenUI.toggleCtrl();
  assert.equal(ui.screenUI.consumeCtrl({ key: 'ArrowLeft' }, 0x02), 0x02,
               'a non-printable key passes through and disarms Ctrl');
});

test('tile mode with the generic nano console selects the PS/2 input port', () => {
  const ui = makeUi();
  ui.tileBuild = 'nano';
  assert.deepEqual(ui.assembleDefines(), { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1,
                                           CONSOLE_MIRROR: 1, CONSOLE_PS2: 1 });
});

test('tile mode with the D16D example matches the board image defines', () => {
  const ui = makeUi();
  ui.tileBuild = 'd16d';
  assert.deepEqual(ui.assembleDefines(), { CONSOLE_UART: 1, D16NANO: 1, D16SEG: 1,
                                           D16D: 1 });
});

test('the canvas paints the engine buffer', () => {
  const ui = makeUi();
  const engine = ui.tileEngine;

  for (let i = 0; i < 32; i++) engine.write(0xF3000 + 96 * 32 + i, 0x1111);
  engine.write(0xF6091, 0xE0);
  engine.write(0xF1000, 96);

  canvas.ctx.putCalls = 0;
  ui.screenUI.updateScreenDisplay();
  assert.equal(canvas.ctx.putCalls, 1);
  assert.deepEqual(Array.from(canvas.image.data.slice(0, 4)), [255, 0, 0, 255]);
});

test('loadTileAssets fills the engine and the JS memory from flash', () => {
  const ui = makeUi();
  assert.equal(ui.loadTileAssets(), true);
  assert.equal(ui.tileEngine.tileBank[0], 0);
  assert.ok(ui.tileEngine.tileBank.some((w) => w !== 0), 'font/art words loaded');
  assert.equal(ui.tileEngine.palette[1], 0xFF);
  assert.equal(ui.simulator.memory[0xF6080 + 1], 0xFF);
  assert.equal(ui.simulator.spiFlash.mem[0x300000], 0x44);   // 'D'
});

test('the tile clock keeps the erased status until the first status read', () => {
  const ui = makeUi();
  ui.simulator.running = true;
  ui.tickTileFrame();
  assert.equal(ui.simulator.tileStatus, 0xFFFF);
  ui.simulator.tileStatusReads = 1;
  ui.tickTileFrame();
  assert.notEqual(ui.simulator.tileStatus, 0xFFFF);
});

test('the tile clock composes 0xF0066 and ticks the engine', () => {
  const ui = makeUi();
  ui.simulator.running = true;
  ui.simulator.tileStatusReads = 1;
  ui.simulator.enqueueKeyCode(65);
  ui.tileS2 = true;
  const before = ui.tileEngine.frame;
  ui.tickTileFrame();
  assert.equal(ui.tileFrame, 1);
  assert.equal(ui.simulator.tileStatus & 0x2, 0x2, 'frame toggle');
  assert.equal(ui.simulator.tileStatus & 0x8, 0, 'UART ready stays clear');
  assert.equal(ui.simulator.kbdAvailable(), 1, 'the key is in the keyboard FIFO');
  assert.equal(ui.simulator.tileStatus & 0x4, 0x4, 'S2');
  assert.equal(ui.tileEngine.frame, before ^ 1, 'engine frame ticked');
});

test('the tile clock starts and stops without leaking a timer', () => {
  const ui = makeUi();
  ui.startTileClock();
  assert.ok(ui.tileClock, 'clock created');
  ui.stopTileClock();
  assert.equal(ui.tileClock, null);
});

test('tile mode uses the larger instruction budget', () => {
  const ui = makeUi();
  assert.equal(ui.instructionsPerTick(), 6000);
});

test('tile-mode stores skip the text-cell renderer', () => {
  const ui = makeUi();
  let textWrites = 0;
  ui.screenUI.handleScreenMemoryWrite = () => { textWrites++; };
  ui.simulator.checkScreenUpdate(0xF1000, 0x8000);
  assert.equal(textWrites, 0);
  assert.equal(ui.tileEngine.tilemap[0][0], 0x8000);
});
