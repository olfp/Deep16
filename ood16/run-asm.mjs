// Assemble a Deep16 .asm produced by OPV16 and run it in the JS core.
// Usage: node ood16/run-asm.mjs [--bdos] <file.asm>
//
// --bdos places the CS=0x4000 BDOS chapter at 0x40000, as the loader does, so a
// program that far-calls BDOS has something to call.
import fs from 'node:fs';
import { assemble, buildMemory, loadBrowserScripts, placeBdos } from '../tests/helpers.js';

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
const withBdos = args.includes('--bdos');
const file = args.find((a) => !a.startsWith('--'));

const src = fs.readFileSync(file, 'utf8');
const res = assemble(src);
if (!res.success) {
  console.error('assembler rejected OPV16 output:\n' + res.errors.join('\n'));
  process.exit(1);
}

const image = buildMemory(res);
if (withBdos) placeBdos(image);

const sim = new globalThis.Deep16Simulator();
sim.loadProgram(image);
Object.assign(sim.segmentRegisters, { CS: 0, DS, SS, ES: 0 });
sim.registers.fill(0);
sim.registers[13] = spTop;
sim.psw = 0;
sim.running = true;

let steps = 0;
while (sim.running && steps < 100000) { sim.step(); steps++; }

const base = (DS << 4) + DATA;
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
