#!/usr/bin/env node
// Check that the host voc compiler can rebuild a known ood16 fixture
// byte-for-byte. This catches a missing compiler, a stale branch, or a host
// portability regression before trusting new .EXE builds.
//
// Usage:
//   node ood16/check-voc.mjs [--voc PATH] [--fixture FILE --exe FILE] [--out FILE]
//
// Compiler lookup order: --voc, VOC, ~/voc-ood16/install/bin/voc,
// ~/voc-ood16/voc. The default comparison rebuilds ood16/fixtures/M2Test.Mod
// and compares it with the committed ood16/exe/M2TEST.EXE.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildModExe } from './build-exe.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DEFAULT_FIXTURE = path.join(ROOT, 'ood16', 'fixtures', 'M2Test.Mod');
const DEFAULT_EXE = path.join(ROOT, 'ood16', 'exe', 'M2TEST.EXE');

const USAGE = `usage: node ood16/check-voc.mjs [--voc PATH] [--fixture FILE --exe FILE] [--out FILE]

Rebuilds the fixture with voc and compares the .EXE byte-for-byte with the
expected committed binary. Options:
  --voc PATH       voc compiler path (default: VOC env, then ~/voc-ood16/install/bin/voc,
                   then ~/voc-ood16/voc)
  --fixture FILE   source .Mod to build (default: ood16/fixtures/M2Test.Mod)
  --exe FILE       expected .EXE to compare against (default: ood16/exe/M2TEST.EXE)
  --out FILE       also keep the rebuilt .EXE at FILE for inspection
  -h, --help       show this help`;

function display(file) {
  const rel = path.relative(ROOT, file);
  return rel && !rel.startsWith('..') && !path.isAbsolute(rel) ? rel : file;
}

export function resolveVoc({ voc = null, env = process.env, home = os.homedir() } = {}) {
  const explicit = voc || env.VOC;
  if (explicit) {
    const compiler = path.resolve(explicit);
    if (!fs.existsSync(compiler)) {
      throw new Error(`voc compiler not found: ${compiler} (from ${voc ? '--voc' : 'VOC'})`);
    }
    return compiler;
  }
  const candidates = [
    path.join(home, 'voc-ood16', 'install', 'bin', 'voc'),
    path.join(home, 'voc-ood16', 'voc'),
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) return candidate;
  }
  throw new Error(
    `voc compiler not found. Looked in:\n` +
    candidates.map((c) => `  ${c}`).join('\n') + `\n` +
    `Build the deep16 fork on this host, for example:\n` +
    `  git clone -b deep16 https://github.com/olfp/compiler.git ~/voc-ood16\n` +
    `  cd ~/voc-ood16 && make compiler\n` +
    `Then pass --voc <path> or set VOC=<path>. See ood16/HARDWARE-RUNBOOK.md.`
  );
}

function compareBytes(expected, actual, { expectedPath, actualLabel, outPath }) {
  if (expected.equals(actual)) return;
  const common = Math.min(expected.length, actual.length);
  let first = 0;
  while (first < common && expected[first] === actual[first]) first++;
  const exp = first < expected.length ? `0x${expected[first].toString(16).padStart(2, '0')}` : '<end>';
  const got = first < actual.length ? `0x${actual[first].toString(16).padStart(2, '0')}` : '<end>';
  const saved = outPath ? `\n  rebuilt binary saved at ${outPath}` : '';
  throw new Error(
    `${actualLabel} does not match ${display(expectedPath)}\n` +
    `  expected ${expected.length} bytes, got ${actual.length} bytes\n` +
    `  first difference at offset 0x${first.toString(16)}: expected ${exp}, got ${got}` +
    saved + `\n` +
    `  Use --out <file> to save the rebuilt binary if it was not kept.`
  );
}

export function checkVoc({
  voc = null,
  fixture = DEFAULT_FIXTURE,
  expected = DEFAULT_EXE,
  out = null,
  env = process.env,
  home = os.homedir(),
  build = buildModExe,
  quiet = false,
} = {}) {
  const compiler = resolveVoc({ voc, env, home });
  const fixturePath = path.resolve(fixture);
  const expectedPath = path.resolve(expected);
  const outPath = out ? path.resolve(out) : null;
  if (!fs.existsSync(fixturePath)) throw new Error(`fixture not found: ${fixturePath}`);
  if (!fs.existsSync(expectedPath)) throw new Error(`expected .EXE not found: ${expectedPath}`);

  let tmpDir = null;
  let workOut;
  if (outPath) {
    workOut = outPath;
  } else {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-check-voc-'));
    workOut = path.join(tmpDir, 'CHECK.EXE');
  }
  try {
    const built = build(fixturePath, { out: workOut, voc: compiler, quiet: true });
    const actual = fs.existsSync(workOut)
      ? fs.readFileSync(workOut)
      : Buffer.from(built.bytes ?? []);
    if (outPath && !fs.existsSync(workOut)) {
      fs.mkdirSync(path.dirname(outPath), { recursive: true });
      fs.writeFileSync(outPath, actual);
    }
    const expectedBytes = fs.readFileSync(expectedPath);
    compareBytes(expectedBytes, actual, {
      expectedPath,
      actualLabel: `rebuilt ${display(fixturePath)}`,
      outPath,
    });
    if (!quiet) {
      const code = built.codeWords != null ? `, code 0x${built.codeWords.toString(16)} words` : '';
      const data = built.dataWords != null ? `, data 0x${built.dataWords.toString(16)} words` : '';
      console.log(`voc: ${compiler}`);
      console.log(`built: ${actual.length} bytes${code}${data}`);
      console.log(`PASS: ${display(fixturePath)} matches ${display(expectedPath)} byte-for-byte`);
      if (outPath) console.log(`saved: ${display(outPath)}`);
    }
    return {
      voc: compiler,
      fixture: fixturePath,
      expected: expectedPath,
      out: outPath,
      bytes: actual.length,
      codeWords: built.codeWords,
      dataWords: built.dataWords,
    };
  } finally {
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function parseArgs(args) {
  const opts = {};
  const valueFlags = new Set(['--voc', '--fixture', '--exe', '--out']);
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '-h' || arg === '--help') return { help: true };
    if (valueFlags.has(arg)) {
      const value = args[++i];
      if (value === undefined) throw new Error(`${arg} needs a value\n\n${USAGE}`);
      opts[arg.slice(2)] = value;
      continue;
    }
    const eq = valueFlags.has(arg.split('=')[0]) ? arg.indexOf('=') : -1;
    if (eq > 0) {
      opts[arg.slice(2, eq)] = arg.slice(eq + 1);
      continue;
    }
    throw new Error(`unknown argument '${arg}'\n\n${USAGE}`);
  }
  if (opts.fixture && !opts.exe) {
    throw new Error(`--fixture also needs --exe (the expected .EXE to compare against)\n\n${USAGE}`);
  }
  return opts;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  try {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help) {
      console.log(USAGE);
      process.exit(0);
    }
    checkVoc({
      voc: opts.voc ?? null,
      fixture: opts.fixture ? path.resolve(opts.fixture) : DEFAULT_FIXTURE,
      expected: opts.exe ? path.resolve(opts.exe) : DEFAULT_EXE,
      out: opts.out ?? null,
    });
  } catch (err) {
    console.error(err.message);
    process.exit(1);
  }
}
