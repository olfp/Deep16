// D16D image integration in the IDE: the code-only builder fills the 24K
// window, and the example carries the showcase sources.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { ROOT, readTileText, bdosSource } from './helpers.js';
import { buildSlices, SCREEN_BASE } from '../scripts/make_slices.mjs';

globalThis.window = globalThis.window || {};
globalThis.document = {
  addEventListener() {},
  getElementById() { return null; },
};

for (const f of ['js/deep16_assembler.js', 'js/deep16_linker.js', 'js/deep16_simulator.js',
                 'js/deep16_d16d_image.js', 'js/deep16_ui_core.js']) {
  vm.runInThisContext(fs.readFileSync(path.join(ROOT, f), 'utf8'), { filename: f });
}
const DeepWebUI = vm.runInThisContext('DeepWebUI');
const slices = buildSlices();
const Deep16Simulator = vm.runInThisContext('Deep16Simulator');

const kernel = fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8');
const bootKernel = fs.readFileSync(path.join(ROOT, 'asm', 'boot.asm'), 'utf8');
const ifImage = fs.readFileSync(path.join(ROOT, 'artifacts', 'image', 'if.bin'));
const softfloat = fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8');
const forthFloat = fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8');
const showcase = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'showcase.asm'), 'utf8');
const flappy = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'flappy_game.asm'), 'utf8');
const pacmanMap = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_map.asm'), 'utf8');
const pacmanGame = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_game.asm'), 'utf8');
const frogger = fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'frogger_demo.asm'), 'utf8');

const TILE = 0xF1000;
const TILE_COLS = 82;
const cell = (row, column) => TILE + row * TILE_COLS + column;
const glyph = (ch) => (ch.charCodeAt(0) - 0x20);

function makeUi(tileBuild = 'd16d') {
  const ui = Object.create(DeepWebUI.prototype);
  ui.simulator = new Deep16Simulator();
  ui.simulator.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
  ui.consoleView = 'tiles';
  ui.tileBuild = tileBuild;
  ui.bdosSource = bdosSource();
  ui.biosSource = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
  ui.biosAbiSource = fs.readFileSync(path.join(ROOT, 'asm', 'bios_abi.inc'), 'utf8');
  ui.forthAbiSource = fs.readFileSync(path.join(ROOT, 'asm', 'forth_abi.inc'), 'utf8');
  ui.biosCompatSource = fs.readFileSync(path.join(ROOT, 'asm', 'bios_compat.asm'), 'utf8');
  ui.d16dSources = { softfloat, forthFloat, bdosBlock: bdosSource(),
    illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'), showcase, flappy, pacmanMap, pacmanGame, frogger };
  ui.tileStepsPerTick = 6000;
  ui.tileFrame = 0;
  ui.tileVblank = false;
  ui.tileS2 = false;
  ui.tileClock = null;
  ui.useWasm = false;
  return ui;
}

test('the IDE builder fills the 28K code image and returns the kernel symbols', () => {
  const ui = makeUi();
  const result = ui.buildD16DImage(bootKernel);
  assert.equal(result.success, true, result.errors.join('; '));
  assert.equal(result.image.words.length, 0x7000);
  assert.equal(ui.simulator.memory[0x30000], result.image.bios.words[0]);
  assert.equal(result.symbols.bios_entry, 0, 'the BIOS chapter entry is offset 0');
  assert.equal(result.memoryChanges.length, 0, 'the window was already written');
});

test('the IDE loads the BF slice image at 0x0A0000 and the IF volume at 0x0E0000', async () => {
  const ui = makeUi('d16d');
  ui.sliceAssetsLoaded = false;
  ui.sliceAssetsPromise = null;
  ui.imageBuildId = undefined;
  ui.addTranscriptEntry = () => {};
  ui.patchImageBuildId = () => {};
  const slicesFile = path.join(ROOT, 'artifacts', 'image', 'slices.bin');
  const manifestFile = path.join(ROOT, 'artifacts', 'image', 'slices.manifest.json');
  const ifFile = path.join(ROOT, 'artifacts', 'image', 'if.bin');
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    const file = path.resolve(ROOT, String(url));
    return {
      ok: fs.existsSync(file),
      status: fs.existsSync(file) ? 200 : 404,
      async arrayBuffer() {
        const b = fs.readFileSync(file);
        return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
      },
      async json() { return JSON.parse(fs.readFileSync(file, 'utf8')); },
    };
  };
  try {
    assert.equal(await ui.loadSliceAssets(), true);
  } finally {
    globalThis.fetch = realFetch;
  }
  const flash = ui.simulator.spiFlash.mem;
  const slicesBytes = fs.readFileSync(slicesFile);
  const ifBytes = fs.readFileSync(ifFile);
  assert.deepEqual(Buffer.from(flash.slice(0x0A0000, 0x0A0000 + slicesBytes.length)), slicesBytes,
                   'BF slices sit at the board base 0x0A0000');
  assert.deepEqual(Buffer.from(flash.slice(0x0E0000, 0x0E0000 + ifBytes.length)), ifBytes,
                   'the IF FAT12 volume sits at 0x0E0000');
  const manifest = JSON.parse(fs.readFileSync(manifestFile, 'utf8'));
  assert.equal(ui.imageBuildId, manifest.snapshot.build >>> 0,
               'the snapshot build id reaches the IDE kernel cell');
});

test('the IDE passes its fetched source map as the assembler includeFiles', () => {
  const ui = makeUi('nano');
  ui.biosSource = fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8');
  assert.deepEqual(ui.includeFiles(), {
    'asm/bios.asm': ui.biosSource,
    'asm/bios_abi.inc': ui.biosAbiSource,
    'asm/forth_abi.inc': ui.forthAbiSource,
    'asm/bios_compat.asm': ui.biosCompatSource,
  });
  const result = ui.buildNanoImage(kernel, { bootScript: false });
  assert.equal(result.success, true, result.errors.join('; '));
});

test('the examples loader fetches the BIOS source alongside the nano kernel', async () => {
  const ui = makeUi('nano');
  ui.examples = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'asm', 'examples.json'), 'utf8'),
  ).examples;
  ui.editorElement = { value: '' };
  ui.renderEditorHighlight = () => {};
  ui.status = () => {};
  ui.addTranscriptEntry = () => {};
  ui.switchTab = () => {};
  ui.updateRunButton = () => {};
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    const relative = String(url).replace(/^\.\//, '');
    const file = path.resolve(ROOT, relative);
    return {
      ok: fs.existsSync(file),
      async text() { return fs.readFileSync(file, 'utf8'); },
    };
  };
  try {
    await ui.loadExample('deepforth');
  } finally {
    globalThis.fetch = realFetch;
  }
  assert.equal(ui.includeFiles()['asm/bios.asm'],
               fs.readFileSync(path.join(ROOT, 'asm', 'bios.asm'), 'utf8'));
});

test('the IDE builder scatters the D16SEG copies for the boot image', () => {
  const ui = makeUi();
  const result = ui.buildD16DImage(bootKernel, { bootScript: false });
  assert.equal(result.success, true, result.errors.join('; '));
  assert.equal(result.symbols.boot_start, 0x0100, 'the minimal boot kernel entry');
  assert.equal(result.symbols.h_fdot, undefined, 'the boot image carries no Forth');
  assert.equal(ui.simulator.memory[0x30000],
               result.image.bios.words[0], 'the BIOS copy starts at the chapter entry');
  assert.equal(ui.simulator.memory[0x30000 + result.symbols.SYS_BASE],
               result.image.sys.words[result.symbols.SYS_BASE],
               'the dense system copy starts at SYS_BASE');
});

test('a missing showcase source fails rather than assembling the kernel alone', () => {
  const ui = makeUi();
  ui.d16dSources = null;
  const result = ui.buildD16DImage(bootKernel);
  assert.equal(result.success, false);
  assert.match(result.errors[0], /showcase sources/);
});

test('the examples manifest identifies the D16D build by id', () => {
  const json = JSON.parse(fs.readFileSync(path.join(ROOT, 'asm', 'examples.json'), 'utf8'));
  const ex = json.examples.find((e) => e.id === 'd16d-showcase');
  assert.ok(ex, 'D16D showcase example present');
  assert.equal(ex.filename, 'boot.asm');
  assert.equal(ex.build, 'd16d');
});

test('the example loader fetches the DeepForth kernel without the retired fitdemo', async () => {
  const ui = makeUi('nano');
  ui.examples = JSON.parse(
    fs.readFileSync(path.join(ROOT, 'asm', 'examples.json'), 'utf8'),
  ).examples;
  ui.editorElement = { value: '' };
  ui.renderEditorHighlight = () => {};
  ui.status = () => {};
  ui.addTranscriptEntry = () => {};
  ui.switchTab = () => {};
  ui.updateRunButton = () => {};

  // Exercise the same fetch -> editor -> build path as the browser. A unit
  // test that starts from a local kernel string can pass even when the
  // example manifest points at a different, older source.
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    const relative = String(url).replace(/^\.\//, '');
    const file = path.resolve(ROOT, relative);
    assert.ok(file.startsWith(`${ROOT}${path.sep}`), `unexpected fetch path: ${url}`);
    return {
      ok: fs.existsSync(file),
      async text() { return fs.readFileSync(file, 'utf8'); },
    };
  };
  try {
    await ui.loadExample('deepforth');
  } finally {
    globalThis.fetch = realFetch;
  }

  assert.equal(ui.tileBuild, 'nano');
  assert.match(ui.editorElement.value, /^forth_start:/m,
               'the loaded editor source contains the kernel entry');
  assert.doesNotMatch(ui.editorElement.value, /^h_fitdemo:/m,
               'the retired fitdemo built-in is gone');

  const result = ui.buildNanoImage(ui.editorElement.value);
  assert.equal(result.success, true, result.errors.join('; '));
  assert.equal(result.symbols.h_fitdemo, undefined);
});

test('the generic nano example boots to a PS/2 prompt and evaluates input', () => {
  const ui = makeUi('nano');
  const result = ui.buildNanoImage(kernel, { bootScript: false });
  assert.equal(result.success, true, result.errors.join('; '));
  assert.equal(result.symbols.CONSOLE_STATUS, 0x60, 'input comes from the PS/2 status port');
  assert.equal(result.symbols.CONSOLE_DATA, 0x62, 'input comes from the PS/2 data port');

  const sim = ui.simulator;
  sim.d16nano = true;
  sim.running = true;

  let steps = 0;
  while (sim.running && steps < 20_000_000 &&
         (!readTileText(sim.memory, 0, 0).startsWith('Hello DeepForth!') ||
          readTileText(sim.memory, 1, 0) !== '> ')) {
    sim.step();
    steps++;
  }
  assert.ok(readTileText(sim.memory, 0, 0).startsWith('Hello DeepForth!'), 'the banner reached the tile map');
  assert.equal(readTileText(sim.memory, 1, 0), '> ', 'the interactive prompt is visible');

  for (const ch of '2 2 + .') sim.kbdBuffer.push(ch.charCodeAt(0));
  sim.kbdBuffer.push(10);

  steps = 0;
  while (sim.running && steps < 2_000_000 && !readTileText(sim.memory, 1, 0).includes(' 4 ')) {
    sim.step();
    steps++;
  }
  assert.match(readTileText(sim.memory, 1, 0), /^> 2 2 \+ \. 4(?:\s|$)/,
               'the PS/2 line was interpreted');
  assert.equal(sim.uartRx.length, 0, 'the serial RX FIFO stayed unused');
});

test('the D16D example boots the minimal kernel into the native shell', () => {
  const ui = makeUi('d16d');
  const result = ui.buildD16DImage(bootKernel, { bootScript: false });
  assert.equal(result.success, true, result.errors.join('; '));

  const sim = ui.simulator;
  sim.spiFlash.mem.set(ifImage, 0x0E0000);
  sim.d16nano = true;
  sim.running = true;

  // The first display-status read must still see the erased 0xFFFF value. It
  // tells the D16D BIOS that there is no PS/2 receiver to initialise; only
  // later ticks publish the live 60 Hz status.
  ui.tickTileFrame();
  assert.equal(sim.tileStatus, 0xFFFF);

  const tileText = () => {
    let out = '';
    for (let r = 0; r < 26; r++) out += readTileText(sim.memory, r, 0, 82).replace(/\s+$/, '') + '\n';
    return out;
  };
  const waitTile = (pred, cap) => {
    for (let steps = 0; steps < cap && sim.running; steps++) {
      sim.step();
      if (steps % 1000 === 0) ui.tickTileFrame();
      if (steps % 4096 === 0 && pred(tileText())) return true;
    }
    return pred(tileText());
  };
  assert.ok(waitTile((t) => t.includes('shell>'), 80_000_000),
            `the shell prompt was not drawn: ${tileText().slice(-300)}`);
  assert.match(tileText(), /Deep16 shell/);
  assert.match(tileText(), /shell>/);
});
