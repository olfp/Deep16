// M4 bootstrap compiler: hosted voc builds the active-slot compiler, the
// resident shell loads it at CS=0x5000/DS=0x6000, and the scanner reads
// IF:HELLO.MOD through the BDOS FAT layer and prints its token stream.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { buildCompiler, resolveCompilerVoc } from '../ood16/build-compiler.mjs';
import { bootConsole, shipped } from './dict-harness.js';
import { buildIfImage } from '../scripts/make_if_image.mjs';

let compilerVoc = null;
try { compilerVoc = resolveCompilerVoc(); } catch { /* skip below */ }

const SOURCE = [
  'MODULE Scan; (* outer (* nested *) comment *)',
  'IMPORT Out;',
  'VAR x: INTEGER; c: CHAR;',
  'BEGIN',
  '  x := 0FFH + 10; c := 0X; c := 41X; c := "A";',
  '  IF x >= 1 THEN',
  '    IF x <= 255 THEN Out.String("hi there") END',
  '  END;',
  '  Out.Ln',
  'END Scan.',
  '',
].join('\n');

const EXPECTED_TOKENS = [
  '5 1:1 MODULE',
  '1 1:8 Scan',
  '7 1:12 ;',
  '5 2:1 IMPORT',
  '1 2:8 Out',
  '7 2:11 ;',
  '5 3:1 VAR',
  '1 3:5 x',
  '7 3:6 :',
  '1 3:8 INTEGER',
  '7 3:15 ;',
  '1 3:17 c',
  '7 3:18 :',
  '1 3:20 CHAR',
  '7 3:24 ;',
  '5 4:1 BEGIN',
  '1 5:3 x',
  '6 5:5 :=',
  '2 5:8 0FFH',
  '6 5:13 +',
  '2 5:15 10',
  '7 5:17 ;',
  '1 5:19 c',
  '6 5:21 :=',
  '4 5:24 0X',
  '7 5:26 ;',
  '1 5:28 c',
  '6 5:30 :=',
  '4 5:33 41X',
  '7 5:36 ;',
  '1 5:38 c',
  '6 5:40 :=',
  '3 5:43 "A"',
  '7 5:46 ;',
  '5 6:3 IF',
  '1 6:6 x',
  '6 6:8 >=',
  '2 6:11 1',
  '5 6:13 THEN',
  '5 7:5 IF',
  '1 7:8 x',
  '6 7:10 <=',
  '2 7:13 255',
  '5 7:17 THEN',
  '1 7:22 Out',
  '7 7:25 .',
  '1 7:26 String',
  '7 7:32 (',
  '3 7:33 "hi there"',
  '7 7:43 )',
  '5 7:45 END',
  '5 8:3 END',
  '7 8:6 ;',
  '1 9:3 Out',
  '7 9:6 .',
  '1 9:7 Ln',
  '5 10:1 END',
  '1 10:5 Scan',
  '7 10:9 .',
  '0 11:1',
];

function runCompiler(ifFiles, cap = 80_000_000) {
  const h = bootConsole(shipped, { stayShell: true, ifBytes: buildIfImage({ files: ifFiles }).image });
  const out = h.send('OOD16C', cap, (s) => s.endsWith('shell> '));
  return { h, out: out.replace(/\r\n/g, '\n') };
}

test('M4 compiler builds as an active-slot scanner and tokenizes IF:HELLO.MOD',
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
    assert.ok(built.codeWords < built.dataBase,
              'code stays below the compiler data base');

    const { out: tokens } = runCompiler([
      { name: 'OOD16C.EXE', data: built.bytes, attr: 0x20 },
      { name: 'HELLO.MOD', data: Buffer.from(SOURCE), attr: 0x20 },
    ]);
    assert.equal(tokens, `OOD16C\n${EXPECTED_TOKENS.join('\n')}\nshell> `);

    const { out: missing } = runCompiler([
      { name: 'OOD16C.EXE', data: built.bytes, attr: 0x20 },
    ]);
    assert.equal(missing, `OOD16C\nscan: load failed -2\nshell> `);
    assert.ok(missing.endsWith('shell> '), 'compiler returns to the shell');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
