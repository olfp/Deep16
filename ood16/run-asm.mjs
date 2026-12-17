// Assemble a Deep16 .asm produced by OPV16 and run it in the JS core.
// Usage: node ood16/run-asm.mjs [--bdos] [--flash] <file.asm>
//
// --bdos places the CS=0x4000 BDOS chapter at 0x40000, as the loader does, so a
// program that far-calls BDOS has something to call.
//
// --flash adds what the file calls need: the slice image in the simulator's SPI
// flash, and the BIOS block at CS=0x3000 together with the SWI vector that
// BDOS reaches it through. It implies --bdos.
//
// --slice runs the program the way ted runs (the app-slice layout): the full
// kernel at low memory, the program's code at CS=0x0800 and its data at
// DS=0x9000, with DS=SS=0x9000. BDOS reaches the kernel's swi_to_bios at
// 0x01F3, which a flat image starting at 0x0100 would overlap.
//
// --sd installs the FAT32 fixture volume on the simulated SD card.
// --if installs a FAT12 volume (HELLO.TXT) at config-flash 0x0E0000.
// Both imply --slice.
import fs from 'node:fs';
import path from 'node:path';
import { assemble, buildMemory, loadBrowserScripts, placeBdos, ROOT } from '../tests/helpers.js';
import { buildSlices, SCREEN_BASE } from '../scripts/make_slices.mjs';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { layoutWords, PS2_LAYOUT_BASE } from '../scripts/make_ps2map.mjs';
import { buildVolume } from '../tests/fat-fixture.js';

loadBrowserScripts('js/deep16_assembler.js', 'js/deep16_simulator.js');

// DS = 0 because the linked image IS the flat address space: code below 0x2000,
// the linker places module data from 0x2000 up. A non-zero DS would put the
// data segment somewhere the assembled image is not, which stays invisible
// until a data cell has a non-zero initial value (a descriptor, for instance).
const DS = 0x0000;
const SS = 0x2000;
// The stack grows down from here, and the code grows up from 0. A program
// larger than the gap would have its frames overwrite its own instructions -
// 0x0400 was enough until the collector pushed the linked image past it.
const spTop = 0x1800;
// Where the linker puts the first module's statics.
const DATA = 0x2000;

const args = process.argv.slice(2);
const withSd = args.includes('--sd');
const withIf = args.includes('--if');
const withSlice = args.includes('--slice') || withSd || withIf;
const withFlash = args.includes('--flash') || withSlice;
const withBdos = args.includes('--bdos') || withFlash;
const file = args.find((a) => !a.startsWith('--'));

const src = fs.readFileSync(file, 'utf8');
const res = assemble(src);
if (!res.success) {
  console.error('assembler rejected OPV16 output:\n' + res.errors.join('\n'));
  process.exit(1);
}

// link-asm.mjs emits the startup address as ood16_entry; older hand-written
// inputs start at 0. The code is copied to a slice at the same offset, so one
// value serves both layouts.
const entryPc = res.symbols.ood16_entry ?? 0;

const SLICE_SEG = 0x0800;
const SLICE_DS = 0x9000;

// The ood16 trap handler lives at CS=0:0xF000 and is installed as vector 0
// for every run, so a NIL/bounds/guard/assert NIO trap reports and halts.
const trapBlock = assemble(fs.readFileSync(path.join(ROOT, 'ood16', 'stubs', 'TrapStub.asm'), 'utf8'));
if (!trapBlock.success) throw new Error('TrapStub.asm: ' + trapBlock.errors.join('; '));
function installTrapHandler(mem) {
  for (const ch of trapBlock.memoryChanges) mem[ch.address] = ch.value & 0xFFFF;
  mem[0] = 0xF000;
}

let image;
let slices = null;
let segments = { CS: 0, DS, SS, ES: 0 };

if (withSlice) {
  // The ted boot: kernel flat image at low memory, its DS mirror, the BIOS
  // block at CS=0x3000, the SWI vector, the BDOS chapter and the slice image.
  const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'), {
    defines: { CONSOLE_UART: 1, CONSOLE_MIRROR: 1, D16NANO: 1, D16SEG: 1, D16D: 1 },
  });
  if (!kernel.success) throw new Error('forth_nano.asm: ' + kernel.errors.join('; '));
  image = buildMemory(kernel);
  const sym = kernel.symbols;
  const tables = layoutWords();
  for (let i = 0; i < tables.length; i++) image[PS2_LAYOUT_BASE + i] = tables[i];
  for (let w = 0x3000; w <= 0x57dc; w++) image[(0x1000 << 4) + w] = image[w];
  for (let w = 0x4a00; w <= 0x6fff; w++) image[(0x3000 << 4) + (w - 0x4a00)] = image[w];
  image[(0x1000 << 4) + sym.ps2_layout] = 0;
  image[2] = sym.swi_to_bios;
  placeBdos(image);

  // Our program: code below 0x2000 into the slice segment, data (>= 0x2000) into
  // the data segment. The linker's DS offsets are 0x2000-based, so with
  // DS=0x9000 they land at 0x9000:0x2000 and every LWI <module>_D+off still
  // addresses the right cell.
  for (const c of res.memoryChanges) {
    const a = c.address;
    if (a < 0x2000) image[(SLICE_SEG << 4) + a] = c.value & 0xFFFF;
    else image[(SLICE_DS << 4) + a] = c.value & 0xFFFF;
  }
  // Only the boot layer (start/bdos/base) is needed for the BF directory and
  // BDOS slice calls; the content cut lives on IF at 0x0E0000 and the BF
  // image must stay below it.
  slices = buildSlices({ content: false, startMode: 0 });
  segments = { CS: SLICE_SEG, DS: SLICE_DS, SS: SLICE_DS, ES: 0 };
} else {
  image = buildMemory(res);
  if (withBdos) placeBdos(image);
  if (withFlash) {
    const kernel = assemble(fs.readFileSync(path.join(ROOT, 'asm', 'forth_nano.asm'), 'utf8'), {
      defines: { CONSOLE_UART: 1, CONSOLE_MIRROR: 1, D16NANO: 1, D16SEG: 1, D16D: 1 },
    });
    if (!kernel.success) throw new Error('forth_nano.asm: ' + kernel.errors.join('; '));
    const kmem = buildMemory(kernel);
    for (let w = 0x4a00; w <= 0x6fff; w++) image[(0x3000 << 4) + (w - 0x4a00)] = kmem[w];
    image[2] = kernel.symbols.swi_to_bios;
    slices = buildSlices({ content: false, startMode: 0 });
  }
}
installTrapHandler(image);

const sim = new globalThis.Deep16Simulator();
sim.loadProgram(image);
if (slices) sim.spiFlash.mem.set(slices.bytes, SCREEN_BASE);
if (withSd) sim.sdCard.sectors = buildVolume();
if (withIf) {
  // The internal FAT12 superfloppy sits at config-flash 0x0E0000.
  const { image: ifImage } = buildIfImage({
    files: [{ name: 'HELLO.TXT', data: 'hello if\n' }],
  });
  sim.spiFlash.mem.set(ifImage, 0x0E0000);
}
Object.assign(sim.segmentRegisters, segments);
sim.registers.fill(0);
sim.registers[13] = spTop;
sim.registers[15] = entryPc;
sim.psw = 0;
sim.running = true;

let steps = 0;
const maxSteps = (withSd || withIf) ? 40_000_000 : withFlash ? 8_000_000 : 2_000_000;
while (sim.running && steps < maxSteps) { sim.step(); steps++; }

const base = ((withSlice ? SLICE_DS : DS) << 4) + DATA;
const cells = [];
for (let i = 0; i < 32; i++) cells.push(sim.memory[base + i]);
console.log(`steps=${steps} halted=${!sim.running} words=${res.memoryChanges.length}`);
console.log('data[0..31] =', cells.join(' '));
console.log('sp=0x' + (sim.registers[13] & 0xFFFF).toString(16));

// Anything the program sent to the UART, read back the way the host does.
const uart = sim.uartTxTake ? sim.uartTxTake() : [];
if (uart.length) {
  const shown = uart.map((b) => (b >= 32 && b < 127 ? String.fromCharCode(b)
    : '\\x' + b.toString(16).padStart(2, '0'))).join('');
  console.log('uart =', shown);
}
