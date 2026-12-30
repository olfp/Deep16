// M4 bootstrap compiler: hosted voc builds the active-slot compiler, the
// resident shell loads it at CS=0x5000/DS=0x6000, and the parser reads
// IF:HELLO.MOD through the BDOS FAT layer, checks the syntax and fills the
// symbol table.  The test also pins a diagnostic and the missing-file path.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { buildCompiler, resolveCompilerVoc } from '../ood16/build-compiler.mjs';
import { bootConsole, shipped, Deep16Simulator } from './dict-harness.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';
import { assemble, buildMemory } from './helpers.js';

let compilerVoc = null;
try { compilerVoc = resolveCompilerVoc(); } catch { /* skip below */ }

const SOURCE = [
  'MODULE Scan;',
  '(* nested (* comment *) *)',
  'IMPORT Out, Sd;',
  'TYPE Name = RECORD s: ARRAY 16 OF CHAR; x*: INTEGER END;',
  '     Ptr = POINTER TO RECORD next: Ptr; n: INTEGER END;',
  'VAR x: INTEGER; c: CHAR; nm: Name;',
  'PROCEDURE Add(a, b: INTEGER): INTEGER;',
  'VAR t: INTEGER;',
  'BEGIN',
  '  t := a + b;',
  '  RETURN t',
  'END Add;',
  'PROCEDURE Bump(VAR x: INTEGER);',
  'BEGIN',
  '  x := x + 1',
  'END Bump;',
  'BEGIN',
  '  x := 0FFH + 10; c := 0X; c := 41X; c := "A";',
  '  IF x >= 1 THEN',
  '    IF x <= 255 THEN Out.String("hi there") END',
  '  ELSE',
  '    x := 0',
  '  END;',
  '  WHILE x > 0 DO DEC(x) END;',
  '  REPEAT x := x + 1 UNTIL x = 3;',
  '  FOR x := 1 TO 3 DO Out.Ln END;',
  '  LOOP EXIT END;',
  '  Bump(x);',
  '  WHILE x # 0 DO x := x - 1 END',
  'END Scan.',
  '',
].join('\n');

const EXPECTED_RICH = [
  'parse: ok 14',
  'sym 1 0 1:8 Scan',
  'sym 2 0 3:8 Out',
  'sym 2 0 3:13 Sd',
  'sym 3 0 4:6 Name',
  'sym 3 0 5:6 Ptr',
  'sym 4 0 6:5 x',
  'sym 4 0 6:17 c',
  'sym 4 0 6:26 nm',
  'sym 5 0 7:11 Add',
  'sym 6 1 7:15 a',
  'sym 6 1 7:18 b',
  'sym 4 1 8:5 t',
  'sym 5 0 13:11 Bump',
  'sym 6 1 13:20 x',
];

function runCompiler(ifFiles, cap = 400_000_000) {
  const h = bootConsole(shipped, { stayShell: true, ifBytes: buildIfImage({ files: ifFiles }).image });
  const out = h.send('OOD16C', cap, (s) => s.endsWith('shell> '));
  return { h, out: out.replace(/\r\n/g, '\n') };
}

function extractAsm(out) {
  const begin = out.indexOf('; ood16 asm begin');
  assert.ok(begin >= 0, 'emitter printed asm begin marker');
  const end = out.indexOf('; ood16 asm end', begin);
  assert.ok(end >= 0, 'emitter printed asm end marker');
  return `${out.slice(begin, end + '; ood16 asm end'.length)}\n`;
}

function runEmittedAsm(asm) {
  const res = assemble(asm);
  assert.equal(res.success, true, `assembler refused emitted code: ${res.errors?.join('; ')}`);
  const sim = new Deep16Simulator();
  sim.loadProgram(buildMemory(res));
  Object.assign(sim.segmentRegisters, { CS: 0, DS: 0, SS: 0, ES: 0 });
  sim.registers.fill(0);
  sim.registers[13] = 0x1800;
  sim.psw = 0;
  sim.running = true;
  let steps = 0;
  while (sim.running && steps < 200_000) {
    sim.step();
    steps++;
  }
  assert.ok(steps < 200_000, 'emitted program halted');
  return sim;
}

const TARGET_DS = 0xD000 << 4;

function runLinkedExe(h, checks) {
  const out = h.send('HELLO', 60_000_000, (s) => s.endsWith('shell> ')).replace(/\r\n/g, '\n');
  assert.ok(out.endsWith('shell> '), 'linked HELLO.EXE returned to shell');
  for (const [address, expected] of checks) {
    assert.equal(h.sim.memory[TARGET_DS + address], expected,
                 `linked cell 0x${address.toString(16)}`);
  }
}

test('M4 compiler builds as an active-slot parser and fills the symbol table',
     { skip: !compilerVoc }, () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-compiler-test-'));
  try {
    const built = buildCompiler({
      voc: compilerVoc, out: path.join(dir, 'OOD16C.EXE'), quiet: true,
    });
    assert.equal(built.entrySeg, 0x5000, 'compiler code segment');
    assert.equal(built.dataSeg, 0x6000, 'compiler data segment');
    assert.equal(built.bytes.readUInt16LE(0), 0xd16e, 'EXE magic');
    assert.equal(built.bytes.readUInt16LE(8), 0x5000, 'EXE entry segment');
    assert.ok(built.codeWords <= 0x10000, 'code fits the 64 K-word code segment');
    assert.equal(built.dataBase, 0x2000, 'compiler data starts above the stack and shell pair');
    assert.ok(built.dataBase + built.dataWords <= 0x10000,
              'compiler statics fit in the 64 K-word data segment');

    const exeFile = { name: 'OOD16C.EXE', data: built.bytes, attr: 0x20 };

    const { out: parsed } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: Buffer.from(SOURCE), attr: 0x20 },
    ]);
    assert.equal(parsed, `OOD16C\n${EXPECTED_RICH.join('\n')}\nshell> `);

    const { out: fixture } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/IfRoundTrip.Mod'), attr: 0x20 },
    ]);
    assert.match(fixture, /^OOD16C\nparse: ok 49\nsym 1 0 1:8 IfRoundTrip\n/);

    // The compiler's own parser/scanner source is larger than the old 8 KiB
    // buffer and exercises forward declarations and no-BEGIN module bodies.
    const { out: selfParser } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/compiler/Parser.Mod'), attr: 0x20 },
    ]);
    assert.match(selfParser, /^OOD16C\nparse: ok 212\nsym 1 0 1:8 Parser\n/);
    const { out: selfScanner } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/compiler/Scanner.Mod'), attr: 0x20 },
    ]);
    assert.match(selfScanner, /^OOD16C\nparse: ok \d+\n/);

    const { out: badName } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: 'MODULE Bad; BEGIN x := 1 END Wrong.\n', attr: 0x20 },
    ]);
    assert.equal(badName, 'OOD16C\nparse: error 7 1:35\nshell> ');

    const { out: badSyntax } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: 'MODULE Bad; BEGIN IF x > 1 x := 2 END END Bad.\n', attr: 0x20 },
    ]);
    assert.equal(badSyntax, 'OOD16C\nparse: error 200 1:28\nshell> ');

    const { out: emptyModule } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: 'MODULE Empty; VAR x: INTEGER; END Empty.\n', attr: 0x20 },
    ]);
    assert.equal(emptyModule,
                 'OOD16C\nparse: ok 2\nsym 1 0 1:8 Empty\nsym 4 0 1:19 x\nshell> ');

    const { out: missing } = runCompiler([exeFile]);
    assert.equal(missing, 'OOD16C\nscan: load failed -2\nshell> ');

    // AST/IR -> emitter: Tiny and Control run from the emitted assembly.
    const { h: tinyH, out: tinyOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/Tiny.Mod'), attr: 0x20 },
    ]);
    assert.match(tinyOut, /\nlink: exe ok\nshell> $/);
    const tinySim = runEmittedAsm(extractAsm(tinyOut));
    assert.equal(tinySim.memory[0x2000], 3, 'Tiny x = 3');
    assert.equal(tinySim.memory[0x2001], 11, 'Tiny y = x + 4 * 2 = 11');
    runLinkedExe(tinyH, [[0x2000, 3], [0x2001, 11]]);

    const { h: controlH, out: controlOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/Control.Mod'), attr: 0x20 },
    ]);
    const controlSim = runEmittedAsm(extractAsm(controlOut));
    assert.equal(controlSim.memory[0x2000], 1, 'Control i = 1 after IF s = 10');
    assert.equal(controlSim.memory[0x2001], 10, 'Control s = 0+0+1+2+3+4 = 10');
    runLinkedExe(controlH, [[0x2000, 1], [0x2001, 10]]);

    // Procedures, loops, DIV/MOD, records, arrays and BOOLEANs.
    for (const [name, cells] of [
      ['Calls', [[0x2000, 6]]],
      ['Locals', [[0x2000, 10]]],
      ['Rec', [[0x2000, 120]]],
      ['VarPar', [[0x2000, 42]]],
      ['Loops', [[0x2000, 6], [0x2001, 3]]],
      ['DivMod', [[0x2000, 17], [0x2001, 5], [0x2002, 65533],
                  [0x2003, 65534], [0x2004, 3], [0x2005, 2]]],
      ['Records', [[0x2000, 3], [0x2001, 4], [0x2002, 7]]],
      ['Arrays', [[0x2000, 0], [0x2001, 1], [0x2002, 4], [0x2003, 9],
                  [0x2004, 16], [0x2005, 5], [0x2006, 29], [0x201b, 9]]],
      ['Sign', [[0x2000, 65531], [0x2001, 3], [0x2002, 1],
                [0x2003, 2], [0x2004, 7], [0x2005, 1]]],
    ]) {
      const { h, out } = runCompiler([
        exeFile,
        { name: 'HELLO.MOD', data: fs.readFileSync(`ood16/fixtures/${name}.Mod`), attr: 0x20 },
      ]);
      const sim = runEmittedAsm(extractAsm(out));
      for (const [address, expected] of cells) {
        assert.equal(sim.memory[address], expected, `${name} cell 0x${address.toString(16)}`);
      }
      runLinkedExe(h, cells);
    }

    // FOR loops with ascending and negative BY steps.
    const forSource = [
      'MODULE ForTest;',
      'VAR i, s: INTEGER;',
      'BEGIN',
      '  s := 0;',
      '  FOR i := 1 TO 5 DO s := s + i END;',
      '  FOR i := 5 TO 1 BY -1 DO s := s + i END',
      'END ForTest.',
      '',
    ].join('\n');
    const { h: forH, out: forOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: Buffer.from(forSource), attr: 0x20 },
    ]);
    const forSim = runEmittedAsm(extractAsm(forOut));
    assert.equal(forSim.memory[0x2000], 0, 'ForTest i after descending loop');
    assert.equal(forSim.memory[0x2001], 30, 'ForTest sum of 1..5 twice');
    runLinkedExe(forH, [[0x2000, 0], [0x2001, 30]]);

    // Pointers: NEW zero-initialised objects, field auto-deref, NIL.
    const { h: pointersH, out: pointersOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/Pointers.Mod'), attr: 0x20 },
    ]);
    const pointersSim = runEmittedAsm(extractAsm(pointersOut));
    const pa = pointersSim.memory[0x2000];
    const pb = pointersSim.memory[0x2001];
    assert.ok(pa !== 0 && pb !== 0 && pa !== pb, 'NEW returns distinct object pointers');
    assert.equal(pointersSim.memory[pa], 3, 'a.x');
    assert.equal(pointersSim.memory[pb], 7, 'b.x');
    assert.equal(pointersSim.memory[0x2002], 0, 'd = NIL');
    assert.equal(pointersSim.memory[0x2003], 110, 'r = 3 + 7 + 100');
    runLinkedExe(pointersH, [[0x2002, 0], [0x2003, 110]]);
    const linkedPa = pointersH.sim.memory[TARGET_DS + 0x2000];
    const linkedPb = pointersH.sim.memory[TARGET_DS + 0x2001];
    assert.equal(pointersH.sim.memory[TARGET_DS + linkedPa], 3, 'linked a.x');
    assert.equal(pointersH.sim.memory[TARGET_DS + linkedPb], 7, 'linked b.x');

    // Explicit deref, INC/DEC and NEW field zeroing.
    const ptrSource = [
      'MODULE PTest;',
      'TYPE Node = POINTER TO RECORD x, y: INTEGER END;',
      'VAR p: Node; r: INTEGER;',
      'BEGIN',
      '  NEW(p);',
      '  p^.x := 7;',
      '  p.x := p.x + 1;',
      '  INC(p.y, 2); DEC(p.y);',
      '  r := p^.x + p.y',
      'END PTest.',
      '',
    ].join('\n');
    const { h: ptrH, out: ptrOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: Buffer.from(ptrSource), attr: 0x20 },
    ]);
    const ptrSim = runEmittedAsm(extractAsm(ptrOut));
    const pp = ptrSim.memory[0x2000];
    assert.equal(ptrSim.memory[pp], 8, 'p^.x');
    assert.equal(ptrSim.memory[pp + 1], 1, 'p.y after INC 2 / DEC 1 from zero');
    assert.equal(ptrSim.memory[0x2001], 9, 'r = 8 + 1');
    runLinkedExe(ptrH, [[0x2001, 9]]);
    const linkedPp = ptrH.sim.memory[TARGET_DS + 0x2000];
    assert.equal(ptrH.sim.memory[TARGET_DS + linkedPp], 8, 'linked p^.x');
    assert.equal(ptrH.sim.memory[TARGET_DS + linkedPp + 1], 1, 'linked p.y');

    // Runtime traps: bounds check, NIL dereference and ASSERT.
    const { out: boundsOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/TrapBounds.Mod'), attr: 0x20 },
    ]);
    assert.match(boundsOut, /\nlink: exe ok\nshell> $/);
    const boundsSim = runEmittedAsm(extractAsm(boundsOut));
    assert.equal(boundsSim.running, false, 'bounds trap halts');
    assert.equal(boundsSim.memory[0x2004], 5, 'index assigned before trap');
    assert.equal(boundsSim.memory[0x2000], 0, 'out-of-range store did not execute');

    const { out: nilOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/TrapNil.Mod'), attr: 0x20 },
    ]);
    assert.match(nilOut, /\nlink: exe ok\nshell> $/);
    const nilSim = runEmittedAsm(extractAsm(nilOut));
    assert.equal(nilSim.running, false, 'NIL trap halts');
    assert.equal(nilSim.memory[0x2001], 0, 'NIL field write did not happen');

    const { out: assertOut } = runCompiler([
      exeFile,
      { name: 'HELLO.MOD', data: fs.readFileSync('ood16/fixtures/TrapAssert.Mod'), attr: 0x20 },
    ]);
    assert.match(assertOut, /\nlink: exe ok\nshell> $/);
    const assertSim = runEmittedAsm(extractAsm(assertOut));
    assert.equal(assertSim.running, false, 'failed ASSERT halts');
    assert.equal(assertSim.memory[0x2000], 1, 'statement after failed ASSERT skipped');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
