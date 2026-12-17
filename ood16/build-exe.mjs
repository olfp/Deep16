#!/usr/bin/env node
// Build an ood16 fixture into a resident-shell .EXE: .Mod -> voc -> link-asm
// -> make-exe, with dependency discovery and compiler diagnostics captured.
//
// Usage:
//   node ood16/build-exe.mjs <Fixture.Mod> [--name NAME.EXE] [--out FILE]
// VOC overrides the compiler path (default ~/voc-ood16/install/bin/voc).
//
// The fixture's IMPORT list is resolved against the ood16 runtime modules;
// declaration-only modules (Bios, Bdos, Rt) are compiled with -S for their
// symbols and use their hand-written stubs when linked.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { buildExeFromLinkedAsm } from './make-exe.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

const DECLS = {
  Bios: { file: 'ood16/rt/Bios.Mod', stub: 'ood16/stubs/BiosStub.asm' },
  Bdos: { file: 'ood16/rt/Bdos.Mod', stub: 'ood16/stubs/BdosStub.asm' },
  Rt: { file: 'ood16/stubs/Rt.Mod', stub: 'ood16/stubs/RtStub.asm' },
};
const RUNTIME = {
  HeapCore: { file: 'ood16/rt/HeapCore.Mod', deps: ['Rt'] },
  Gc: { file: 'ood16/rt/Gc.Mod', deps: ['HeapCore', 'Rt'] },
  Heap: { file: 'ood16/rt/Heap.Mod', deps: ['Gc', 'HeapCore', 'Rt'] },
  Strings: { file: 'ood16/rt/Strings.Mod', deps: [] },
  Out: { file: 'ood16/rt/Out.Mod', deps: ['Bios'] },
  Files: { file: 'ood16/rt/Files.Mod', deps: ['Bdos'] },
  Sd: { file: 'ood16/rt/Sd.Mod', deps: ['Bdos'] },
};
// Dependency-first link/compile order.
const RUNTIME_ORDER = ['HeapCore', 'Gc', 'Heap', 'Strings', 'Out', 'Files', 'Sd'];
const DEFAULT_NAMES = {
  Hello: 'HELLO.EXE',
  Control: 'CONTROL.EXE',
  OutTest: 'OUTTEST.EXE',
  ImportOut: 'IMPOUT.EXE',
  StringsOps: 'STRINGS.EXE',
  FilesWrite: 'FILESWRT.EXE',
  SdWorkflow: 'SDWORK.EXE',
  SdCopy: 'SDCOPY.EXE',
  FilesErrors: 'FILERR.EXE',
  TrapNil: 'TRAPNIL.EXE',
  TrapBounds: 'TRAPBND.EXE',
  TrapGuard: 'TRAPGRD.EXE',
  TrapAssert: 'TRAPAST.EXE',
  M2Test: 'M2TEST.EXE',
};

export function moduleDeps(file) {
  const src = fs.readFileSync(file, 'utf8');
  const names = [];
  const re = /^\s*IMPORT\s+([^;]+);/gim;
  let m;
  while ((m = re.exec(src))) {
    for (const part of m[1].split(',')) {
      const name = part.trim().split(/\s+/)[0];
      if (name && name !== 'SYSTEM') names.push(name);
    }
  }
  return names;
}

function collectNeeded(fixturePath) {
  const runtime = new Set();
  const decls = new Set();
  const stubs = new Set();
  const visit = (name) => {
    if (DECLS[name]) {
      if (!decls.has(name)) {
        decls.add(name);
        if (DECLS[name].stub) stubs.add(DECLS[name].stub);
      }
      return;
    }
    if (!RUNTIME[name]) {
      throw new Error(`unknown module '${name}' (no ood16 runtime binding)`);
    }
    if (runtime.has(name)) return;
    runtime.add(name);
    for (const dep of RUNTIME[name].deps) visit(dep);
  };
  for (const name of moduleDeps(fixturePath)) visit(name);
  return { runtime, decls, stubs, visit };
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

export function buildModExe(fixturePath, { name = null, out = null, voc = null, quiet = false } = {}) {
  const fixture = path.resolve(fixturePath);
  const base = path.basename(fixture).replace(/\.Mod$/i, '');
  const exeName = name ?? DEFAULT_NAMES[base] ?? `${base.toUpperCase().replace(/[^A-Z0-9_]/g, '_').slice(0, 8)}.EXE`;
  if (!/^[A-Z0-9_]{1,8}\.EXE$/.test(exeName)) {
    throw new Error(`invalid 8.3 .EXE name '${exeName}'`);
  }
  const outPath = path.resolve(out ?? path.join(ROOT, 'ood16', 'exe', exeName));
  const compiler = voc ?? process.env.VOC ?? path.join(os.homedir(), 'voc-ood16', 'install', 'bin', 'voc');
  if (!fs.existsSync(compiler)) throw new Error(`voc compiler not found: ${compiler}`);

  const { runtime, decls, stubs, visit } = collectNeeded(fixture);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-exe-'));
  const compiledDecls = new Set();
  const compiledRuntime = new Set();
  const compilePending = () => {
    for (const nameDecl of [...decls].sort()) {
      if (compiledDecls.has(nameDecl)) continue;
      runChecked(compiler, ['-OD', '-S', path.join(ROOT, DECLS[nameDecl].file)], tmp,
                 `compile declaration ${nameDecl}`);
      compiledDecls.add(nameDecl);
    }
    for (const nameMod of RUNTIME_ORDER) {
      if (!runtime.has(nameMod) || compiledRuntime.has(nameMod)) continue;
      runChecked(compiler, ['-OD', path.join(ROOT, RUNTIME[nameMod].file)], tmp,
                 `compile module ${nameMod}`);
      compiledRuntime.add(nameMod);
    }
  };
  try {
    compilePending();
    runChecked(compiler, ['-OD', '-m', fixture], tmp, `compile ${base}`);

    // Some constructs emit runtime calls without an IMPORT: NEW calls
    // Heap_Alloc and a downcast calls Rt_TypeGuard. Pull in those packages
    // from the generated code so a standalone fixture links like any other.
    const fixtureAsm = fs.readFileSync(path.join(tmp, `${base}.asm`), 'utf8');
    if (/\bHeap_Alloc\b/.test(fixtureAsm)) visit('Heap');
    if (/\bRt_TypeGuard\b/.test(fixtureAsm)) visit('Rt');
    compilePending();

    const asm = [path.join(tmp, `${base}.asm`)];
    for (const nameMod of RUNTIME_ORDER) {
      if (runtime.has(nameMod)) asm.push(path.join(tmp, `${nameMod}.asm`));
    }
    for (const stub of stubs) asm.push(path.join(ROOT, stub));
    const linked = path.join(tmp, 'linked.asm');
    const linkOut = runChecked(process.execPath,
      [path.join(ROOT, 'ood16', 'link-asm.mjs'), linked, ...asm], tmp, 'link');
    if (/not found|error/i.test(linkOut) && !quiet) process.stderr.write(linkOut);
    const built = buildExeFromLinkedAsm(fs.readFileSync(linked, 'utf8'), { name: exeName });
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, built.bytes);
    if (!quiet) {
      console.log(`${exeName}: ${built.bytes.length} bytes, code 0x${built.codeWords.toString(16)} ` +
                  `words, data 0x${built.dataWords.toString(16)} words -> ${path.relative(ROOT, outPath) || outPath}`);
    }
    return { ...built, out: outPath, imports: [...runtime] };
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
  const input = process.argv.slice(2).find((a, i, all) =>
    !a.startsWith('--') && all[i - 1] !== '--name' && all[i - 1] !== '--out');
  if (!input) {
    console.error('usage: node ood16/build-exe.mjs <Fixture.Mod> [--name NAME.EXE] [--out FILE]');
    process.exit(2);
  }
  try {
    buildModExe(input, {
      name: argValue('--name', null),
      out: argValue('--out', null),
      voc: argValue('--voc', null),
    });
  } catch (err) {
    console.error(err.message);
    process.exit(1);
  }
}
