#!/usr/bin/env node
// scripts/render_tile.mjs - deterministic headless frames from the FiT engine.
//
// The scenes start at the showcase entries, drive 0xF0066 at a fixed number of
// instructions per frame, tick the engine and write PNGs. Graphics come from
// the flash asset blob, not a video ROM.
//
// Usage:
//   npm run render:tile                         # menu, 1 frame
//   npm run render:tile -- --scene=flappy --frames=6
//   npm run render:tile -- --scene=console --frames=1
//   npm run render:tile -- --scale=2 --out=artifacts/tile
import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { encodePng, writePng } from './lib_png.mjs';
import { flappyArtPack, pacmanArtPack, froggerArtPack } from './make_tile_font.mjs';
import { froggerSpritePack } from './make_frogger_sprites.mjs';
import { birdSpriteWords } from './make_bird_sprite.mjs';
import { makeIncludeResolver } from './asm_source.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SHOWCASE_BASE = 0x4A00;
const G_START_MODE = 0x4D5;
const RET_PC = 0x0777;
const DEFAULT_STEPS = 0x1000;

let mods = null;

function loadModules() {
  if (mods) return mods;
  globalThis.window = globalThis.window || {};
  const files = [
    'js/deep16_assembler.js',
    'js/deep16_linker.js',
    'js/deep16_simulator.js',
    'js/deep16_flash_assets.js',
    'js/deep16_gfx_loader.js',
    'js/deep16_tile_engine.js',
    'js/deep16_d16d_image.js',
  ];
  for (const f of files) {
    const file = path.join(ROOT, f);
    vm.runInThisContext(fs.readFileSync(file, 'utf8'), { filename: f });
  }
  mods = {
    Assembler: vm.runInThisContext('Deep16Assembler'),
    Simulator: vm.runInThisContext('Deep16Simulator'),
    Engine: vm.runInThisContext('Deep16TileEngine'),
    Assets: vm.runInThisContext('Deep16FlashAssets'),
    Loader: vm.runInThisContext('Deep16GfxLoader'),
    Builder: vm.runInThisContext('Deep16D16DImage'),
  };
  return mods;
}

function readSources() {
  return {
    kernel: fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'),
    softfloat: fs.readFileSync(path.join(ROOT, 'asm', 'softfloat.asm'), 'utf8'),
    forthFloat: fs.readFileSync(path.join(ROOT, 'asm', 'forth_float.asm'), 'utf8'),
    bdosBlock: fs.readFileSync(path.join(ROOT, 'asm', 'bdos_block.asm'), 'utf8'),
    illBlock: fs.readFileSync(path.join(ROOT, 'asm', 'ill_block.asm'), 'utf8'),
    showcase: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'showcase.asm'), 'utf8'),
    flappy: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'flappy_game.asm'), 'utf8'),
    flappyDefs: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'flappy_defs.asm'), 'utf8'),
    pacmanMap: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_map.asm'), 'utf8'),
    pacmanGame: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'pacman_game.asm'), 'utf8'),
    frogger: fs.readFileSync(path.join(ROOT, 'asm', 'showcase', 'frogger_demo.asm'), 'utf8'),
  };
}

// Start a scene. menu/flappy start at the showcase entries; console boots the
// nano kernel with its baked script disabled, exactly like the existing tests.
function boot(scene) {
  const { Assembler, Simulator, Engine, Assets, Loader, Builder } = loadModules();
  const src = readSources();
  const image = Builder.build({
    kernel: src.kernel,
    softfloat: src.softfloat,
    forthFloat: src.forthFloat,
    bdosBlock: src.bdosBlock,
    illBlock: src.illBlock,
    // The console scene boots the flat nano kernel, not the menu.
    showcase: src.showcase,
    flappy: src.flappy,
    flappyDefs: src.flappyDefs,
    pacmanMap: src.pacmanMap,
    pacmanGame: src.pacmanGame,
    frogger: src.frogger,
    defines: scene === 'console' ? { D16SEG: 0 } : {},
    packs: { flappy: flappyArtPack(), flappySprites: birdSpriteWords(),
              pacman: pacmanArtPack(), frogger: froggerArtPack(),
              froggerSprites: froggerSpritePack() },
    resolveInclude: makeIncludeResolver(ROOT),
  });
  const symbols = new Assembler().assemble(src.showcase).symbols;

  const sim = new Simulator();
  sim.loadProgram(image.words);
  if (image.bdos) {
    for (let i = 0; i < image.bdos.words.length; i++) {
      if (image.bdos.words[i] !== 0xFFFF) sim.memory[0x40000 + i] = image.bdos.words[i];
    }
  }
  if (image.bios) {
    for (let i = 0; i < image.bios.words.length; i++) {
      if (image.bios.words[i] !== 0xFFFF) sim.memory[0x30000 + i] = image.bios.words[i];
    }
  }
  if (image.sys) {
    for (let i = 0; i < image.sys.words.length; i++) {
      if (image.sys.words[i] !== 0xFFFF) sim.memory[0x30000 + i] = image.sys.words[i];
    }
  }
  sim.d16nano = true;
  const engine = new Engine();
  Loader.load(engine, sim, Assets);
  sim.tileEngine = engine;
  // Erased-memory status: this headless harness has no PS/2 model, so binit's
  // 0xFFFF guard skips the keyboard init exactly as the JS boot tests do.
  // Each rendered frame writes the frame/uart bits it wants, below.
  sim.memory[0xF0066] = 0xFFFF;
  // Game scenes jump straight to a slice without the kernel. They call BIOS
  // getch (f4) for input and the sound calls; install a small stand-in that
  // returns the headless harness's ASCII keys and ignores the rest. The
  // console boot installs the real swi_to_bios vector during forth_start.
  if (scene !== 'console') {
    const fake = new Assembler().assemble(`
      .org 0xE000
      SMV R1, AR0
      LDI 4
      CMP R1, R0
      JNZ fake_ret
      NOP
      MVS R3, ES
      LDI 0x0FFF
      INV R0
      MVS ES, R0
      LDI 0x0060
      MOV R2, R0
      LDS R1, ES, R2
      LDI 1
      AND R1, R0
      JZ fake_empty
      NOP
      LDI 0x0062
      MOV R2, R0
      LDS R1, ES, R2
      LDI 0x00FF
      AND R1, R0
      MOV R0, R1
      SMV AR0, R0
      MVS ES, R3
      RETI
      NOP
    fake_empty:
      LSI R0, -1
      SMV AR0, R0
      MVS ES, R3
    fake_ret:
      RETI
      NOP
    `);
    if (!fake.success) throw new Error('render fake BIOS does not assemble: ' + fake.errors.join('; '));
    for (const c of fake.memoryChanges) sim.memory[c.address] = c.value & 0xFFFF;
    sim.memory[2] = 0xE000;
  }
  sim.cycleCount = 0;

  // Place a loaded slice at its segment, the way BDOS does, then copy the
  // art pack it carries at 0x1000 into the tile bank (the menu does this on
  // the board).
  const place = (block) => {
    if (!block) throw new Error('this scene needs a slice block');
    const base = block.seg << 4;
    for (let i = 0; i <= block.max; i++) sim.memory[base + i] = 0xFFFF;
    for (const [addr, value] of block.words) sim.memory[base + addr] = value;
    if ((sim.memory[base + 0x1000] & 0xFFFF) !== 0x0A57) return;
    const count = sim.memory[base + 0x1001] & 0xFFFF;
    let at = base + 0x1002;
    for (let i = 0; i < count; i++) {
      const index = sim.memory[at++] & 0xFFFF;
      for (let w = 0; w < 32; w++) {
        const v = sim.memory[at++] & 0xFFFF;
        engine.write(0xF3000 + index * 32 + w, v);
        sim.memory[0xF3000 + index * 32 + w] = v;
      }
    }
  };
  if (scene === 'console') {
    sim.memory[image.symbols.boot_ptr] = 0;    // no baked Forth script
    sim.segmentRegisters = { CS: 0xFFFF, DS: 0, SS: 0, ES: 0 };
    sim.registers[15] = 0;
  } else if (scene === 'pacman') {
    place(image.pacman);
    sim.segmentRegisters = { CS: image.pacman.seg, DS: image.pacman.seg, SS: 0, ES: 0 };
    sim.registers[10] = 0x04A0;
    sim.registers[11] = RET_PC;
    sim.registers[15] = 0;
  } else if (scene === 'frogger') {
    place(image.frogger);
    sim.segmentRegisters = { CS: image.frogger.seg, DS: image.frogger.seg, SS: 0, ES: 0 };
    sim.registers[10] = 0x04A0;
    sim.registers[11] = RET_PC;
    sim.registers[15] = 0;
  } else if (scene === 'flappy') {
    place(image.flappy);
    sim.segmentRegisters = { CS: 0x5000, DS: 0x5000, SS: 0, ES: 0 };
    sim.registers[9] = 0;                      // play, not attract
    sim.registers[10] = 0x04A0;
    sim.registers[11] = RET_PC;
    sim.registers[15] = 0;
  } else {
    sim.segmentRegisters = { CS: 0x04A0, DS: 0x04A0, SS: 0, ES: 0 };
    sim.registers[12] = RET_PC;
    sim.registers[15] = symbols.menu_entry;
  }
  sim.running = true;
  return { sim, engine, symbols, image };
}

function scalePixels(rgba, width, height, scale) {
  if (scale === 1) return rgba;
  const out = new Uint8ClampedArray(width * scale * height * scale * 4);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const src = (y * width + x) * 4;
      for (let dy = 0; dy < scale; dy++) {
        for (let dx = 0; dx < scale; dx++) {
          const dst = (((y * scale + dy) * width * scale) + x * scale + dx) * 4;
          out[dst] = rgba[src];
          out[dst + 1] = rgba[src + 1];
          out[dst + 2] = rgba[src + 2];
          out[dst + 3] = rgba[src + 3];
        }
      }
    }
  }
  return out;
}

// Render one scene. Returns copies of the RGBA buffers; the engine's own buffer
// is reused, so callers can keep every frame.
export function renderScene({
  scene = 'menu',
  frames = scene === 'flappy' ? 4 : 1,
  stepsPerFrame = scene === 'frogger' ? 0x10000 : DEFAULT_STEPS,
  keys = [],
  warmup = null,
  setup = null,
} = {}) {
  if (!['console', 'menu', 'flappy', 'pacman', 'frogger'].includes(scene)) throw new Error(`unknown scene: ${scene}`);
  const { sim, engine } = boot(scene);
  if (warmup === null) {
    warmup = scene === 'menu' ? 0x4000
      : scene === 'console' ? 200000
      : scene === 'pacman' ? 300000
      : scene === 'frogger' ? 200000
      : scene === 'flappy' ? 0x10000 : 0;
  }

  if (warmup > 0) {
    for (let i = 0; i < warmup && sim.running; i++) sim.step();
  }

  // Test seam: place game state after the warmup and before the frames.
  if (setup) setup(sim, engine);

  const out = [];
  for (let f = 0; f < frames; f++) {
    if (keys[f]) {
      sim.uartRxPush(keys[f] & 0xFF);
      if (sim.kbdBuffer) sim.kbdBuffer.push(keys[f] & 0xFF);
    }
    // bit 3 means a byte is waiting, so a queued key stays readable until the
    // game consumes it (the hardware does not pulse it for one frame).
    const status = ((f & 1) ? 2 : 0) | ((keys[f] || sim.uartRxAvailable() > 0) ? 8 : 0);
    sim.memory[0xF0066] = status;
    for (let i = 0; i < stepsPerFrame && sim.running; i++) sim.step();
    engine.tick();
    out.push(new Uint8ClampedArray(engine.render()));
  }
  return { scene, width: engine.WIDTH, height: engine.HEIGHT, frames: out, sim, engine };
}

function parseArgs(argv) {
  const opts = {
    scene: 'menu',
    frames: null,
    steps: DEFAULT_STEPS,
    scale: 1,
    out: path.join(ROOT, 'artifacts', 'tile'),
    keys: [],
  };
  for (const arg of argv) {
    if (arg === '--help' || arg === '-h') opts.help = true;
    else if (arg.startsWith('--scene=')) opts.scene = arg.slice(8);
    else if (arg.startsWith('--frames=')) opts.frames = Number(arg.slice(9));
    else if (arg.startsWith('--steps=')) opts.steps = Number(arg.slice(8));
    else if (arg.startsWith('--scale=')) opts.scale = Number(arg.slice(8));
    else if (arg.startsWith('--out=')) opts.out = arg.slice(6);
    else if (arg.startsWith('--key=')) opts.keys.push(Number(arg.slice(6)) & 0xFF);
    else if (arg === '--help') opts.help = true;
  }
  return opts;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    console.log('usage: node scripts/render_tile.mjs [--scene=menu|flappy|pacman|console] [--frames=N] [--steps=N] [--scale=N] [--key=BYTE] [--out=DIR]');
    process.exit(0);
  }
  const frames = opts.frames ?? (opts.scene === 'flappy' ? 4 : 1);
  const result = renderScene({
    scene: opts.scene,
    frames,
    stepsPerFrame: opts.steps,
    keys: opts.keys,
    warmup: opts.scene === 'console' ? 200000 : null,
  });
  fs.mkdirSync(opts.out, { recursive: true });
  for (let f = 0; f < result.frames.length; f++) {
    const rgba = scalePixels(result.frames[f], result.width, result.height, opts.scale);
    const file = path.join(opts.out, `${result.scene}-${f}.png`);
    writePng(file, result.width * opts.scale, result.height * opts.scale, rgba);
    console.log(`wrote ${path.relative(ROOT, file)}`);
  }
  console.log(`scene ${result.scene}: ${result.frames.length} frame(s), ${result.width}x${result.height}`);
}

export { encodePng, writePng, scalePixels, DEFAULT_STEPS, SHOWCASE_BASE };
