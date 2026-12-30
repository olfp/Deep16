#!/usr/bin/env node
// Build the M4 on-device compiler as an active-slot .EXE (CS=0x5000,
// DS=SS=0x6000) using the hosted voc bootstrap compiler.
//
// The resident shell still owns 0x9000 and Ted owns 0x7000, so the compiler
// runs in the free active-slot pair while the target code/data segments stay
// 0xC000/0xD000.  This is the bring-up layout path to the standalone ood16
// image map in OOD16MEM.md.
//
// Usage:
//   node ood16/build-compiler.mjs [--voc PATH] [--out FILE]
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { resolveVoc as resolveCheckVoc } from './check-voc.mjs';
import { buildExeFromLinkedAsm, EXE_RETURN_STUB_WORDS } from './make-exe.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const COMPILER_DIR = path.join(ROOT, 'ood16', 'compiler');
export const DEFAULT_COMPILER_OUT = path.join(ROOT, 'ood16', 'build', 'OOD16C.EXE');
export const COMPILER_LAYOUT = Object.freeze({
  name: 'OOD16C.EXE',
  codeSeg: 0x5000,
  dataSeg: 0x6000,
  dataStart: 0x2000,
  dataNamespace: 0x100000,
});

function findOnPath(name, envPath = process.env.PATH ?? '') {
  for (const dir of String(envPath).split(path.delimiter)) {
    if (!dir) continue;
    const candidate = path.join(dir, name);
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      if (fs.statSync(candidate).isFile()) return candidate;
    } catch { /* try the next directory */ }
  }
  return null;
}

export function resolveCompilerVoc({ voc = null } = {}) {
  if (voc) return path.resolve(voc);
  if (process.env.VOC) return path.resolve(process.env.VOC);
  const onPath = findOnPath('voc');
  if (onPath) return onPath;
  return resolveCheckVoc({ env: process.env, home: os.homedir() });
}

function runChecked(cmd, args, cwd, what) {
  const r = spawnSync(cmd, args, { cwd, encoding: 'utf8' });
  const text = `${r.stdout ?? ''}${r.stderr ?? ''}`;
  if (r.error) throw new Error(`${what}: ${r.error.message}`);
  if (r.status !== 0 || /Module compilation failed|\berror:/.test(text)) {
    throw new Error(`${what} failed:\n${text.trim()}`);
  }
  return text;
}

// Compiler modules compiled with hosted voc before self-hosting.
export const COMPILER_MODULES = [
  { name: 'Tokens', file: 'Tokens.Mod', main: false },
  { name: 'Source', file: 'Source.Mod', main: false },
  { name: 'Ast', file: 'Ast.Mod', main: false },
  { name: 'Symbols', file: 'Symbols.Mod', main: false },
  { name: 'Scanner', file: 'Scanner.Mod', main: false },
  { name: 'Parser', file: 'Parser.Mod', main: false },
  { name: 'Linker', file: 'Linker.Mod', main: false },
  { name: 'Emitter', file: 'Emitter.Mod', main: false },
  { name: 'Ood16Comp', file: 'Ood16Comp.Mod', main: true },
];

export function buildCompiler({ voc = null, out = null, quiet = false } = {}) {
  const compiler = resolveCompilerVoc({ voc });
  if (!fs.existsSync(compiler)) throw new Error(`voc compiler not found: ${compiler}`);
  const outPath = path.resolve(out ?? DEFAULT_COMPILER_OUT);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-compiler-'));
  const runtime = [
    { file: 'ood16/rt/Sd.Mod', main: false },
    { file: 'ood16/rt/Out.Mod', main: false },
  ];
  const decls = [
    { file: 'ood16/rt/Bdos.Mod' },
    { file: 'ood16/rt/Bios.Mod' },
  ];
  const stubs = ['ood16/stubs/BdosStub.asm', 'ood16/stubs/BiosStub.asm'];
  try {
    for (const d of decls) {
      runChecked(compiler, ['-OD', '-S', path.join(ROOT, d.file)], tmp,
                 `compile declaration ${path.basename(d.file)}`);
    }
    for (const r of runtime) {
      runChecked(compiler, ['-OD', path.join(ROOT, r.file)], tmp,
                 `compile runtime ${path.basename(r.file)}`);
    }
    for (const mod of COMPILER_MODULES) {
      const args = ['-OD'];
      if (mod.main) args.push('-m');
      args.push(path.join(COMPILER_DIR, mod.file));
      runChecked(compiler, args, tmp, `compile compiler module ${mod.name}`);
    }

    const inputs = [
      path.join(tmp, 'Ood16Comp.asm'),
      ...COMPILER_MODULES.filter((m) => !m.main).map((m) => path.join(tmp, `${m.name}.asm`)),
      ...runtime.map((r) => path.join(tmp, `${path.basename(r.file, '.Mod')}.asm`)),
      ...stubs.map((s) => path.join(ROOT, s)),
    ];
    const linkedPath = path.join(tmp, 'compiler.asm');
    const linkOut = runChecked(process.execPath,
      [path.join(ROOT, 'ood16', 'link-asm.mjs'), linkedPath,
       '--data', `0x${COMPILER_LAYOUT.dataStart.toString(16)}`,
       '--data-org', `0x${COMPILER_LAYOUT.dataNamespace.toString(16)}`,
       '--halt-stub', String(EXE_RETURN_STUB_WORDS), ...inputs], tmp, 'link compiler');
    if (/not found|error/i.test(linkOut)) throw new Error(`link compiler failed:\n${linkOut.trim()}`);
    const built = buildExeFromLinkedAsm(fs.readFileSync(linkedPath, 'utf8'), COMPILER_LAYOUT);
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, built.bytes);
    if (!quiet) {
      console.log(`${COMPILER_LAYOUT.name}: ${built.bytes.length} bytes, ` +
                  `code 0x${built.codeWords.toString(16)} words at CS=0x${COMPILER_LAYOUT.codeSeg.toString(16)}, ` +
                  `data 0x${built.dataWords.toString(16)} words at DS=0x${COMPILER_LAYOUT.dataSeg.toString(16)}:0x${built.dataBase.toString(16)}`);
      console.log(`  wrote ${path.relative(ROOT, outPath) || outPath}`);
    }
    return { ...built, out: outPath, voc: compiler };
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

function argValue(name, fallback) {
  const i = process.argv.indexOf(name);
  if (i >= 0) return process.argv[i + 1] ?? fallback;
  const hit = process.argv.find((a) => a.startsWith(`${name}=`));
  return hit ? hit.slice(name.length + 1) : fallback;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  try {
    buildCompiler({
      voc: argValue('--voc', null),
      out: argValue('--out', null),
    });
  } catch (err) {
    console.error(err.message);
    process.exit(1);
  }
}
