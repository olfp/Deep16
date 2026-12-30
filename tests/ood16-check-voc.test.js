// Host voc toolchain check: compiler lookup and byte-for-byte fixture rebuild.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { ROOT } from './helpers.js';
import { checkVoc, resolveVoc } from '../ood16/check-voc.mjs';

test('resolveVoc uses explicit --voc, then VOC, then the two default locations', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-voc-lookup-'));
  try {
    const explicit = path.join(dir, 'explicit-voc');
    const envVoc = path.join(dir, 'env-voc');
    const installVoc = path.join(dir, 'voc-ood16', 'install', 'bin', 'voc');
    const rootVoc = path.join(dir, 'voc-ood16', 'voc');
    fs.writeFileSync(explicit, '');
    fs.writeFileSync(envVoc, '');

    assert.equal(resolveVoc({ voc: explicit, env: { VOC: envVoc }, home: dir }), path.resolve(explicit));
    assert.equal(resolveVoc({ env: { VOC: envVoc }, home: dir }), path.resolve(envVoc));

    fs.mkdirSync(path.dirname(installVoc), { recursive: true });
    fs.writeFileSync(installVoc, '');
    assert.equal(resolveVoc({ env: {}, home: dir }), installVoc);

    fs.rmSync(installVoc);
    fs.writeFileSync(rootVoc, '');
    assert.equal(resolveVoc({ env: {}, home: dir }), rootVoc);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('resolveVoc reports a missing explicit compiler and missing defaults with build hints', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-voc-missing-'));
  try {
    const missing = path.join(dir, 'nope', 'voc');
    assert.throws(() => resolveVoc({ voc: missing, home: dir }), /voc compiler not found/);
    assert.throws(() => resolveVoc({ env: {}, home: dir }), /git clone -b deep16/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('checkVoc rebuilds and compares bytes, and reports the first differing byte', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-check-voc-'));
  try {
    const voc = path.join(dir, 'voc');
    const fixture = path.join(dir, 'Fake.Mod');
    const expected = path.join(dir, 'FAKE.EXE');
    const out = path.join(dir, 'saved', 'FAKE.EXE');
    fs.writeFileSync(voc, '');
    fs.writeFileSync(fixture, 'MODULE Fake; END Fake.\n');
    fs.writeFileSync(expected, Buffer.from([0x01, 0x02, 0x03, 0x04]));

    let seen = null;
    const okBuild = (fixturePath, opts) => {
      seen = { fixturePath, ...opts };
      return { bytes: Buffer.from([0x01, 0x02, 0x03, 0x04]), codeWords: 0x12, dataWords: 0x34 };
    };
    const result = checkVoc({
      voc, fixture, expected, out, build: okBuild, quiet: true,
    });
    assert.equal(seen.fixturePath, path.resolve(fixture));
    assert.equal(seen.voc, path.resolve(voc));
    assert.equal(seen.out, path.resolve(out));
    assert.equal(seen.quiet, true);
    assert.equal(result.bytes, 4);
    assert.equal(result.codeWords, 0x12);
    assert.equal(result.dataWords, 0x34);
    assert.deepEqual(fs.readFileSync(out), Buffer.from([0x01, 0x02, 0x03, 0x04]));

    const badBuild = () => ({
      bytes: Buffer.from([0x01, 0x02, 0x09, 0x04]),
      codeWords: 0x12,
      dataWords: 0x34,
    });
    assert.throws(() => checkVoc({
      voc, fixture, expected, build: badBuild, quiet: true,
    }), /does not match .*FAKE\.EXE[\s\S]*first difference at offset 0x2: expected 0x03, got 0x09/);

    const shortBuild = () => ({ bytes: Buffer.from([0x01, 0x02]) });
    assert.throws(() => checkVoc({
      voc, fixture, expected, build: shortBuild, quiet: true,
    }), /expected 4 bytes, got 2 bytes[\s\S]*offset 0x2: expected 0x03, got <end>/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('check-voc CLI --help and missing compiler exit clearly', () => {
  const help = spawnSync(process.execPath, [path.join(ROOT, 'ood16', 'check-voc.mjs'), '--help'], {
    cwd: ROOT, encoding: 'utf8',
  });
  assert.equal(help.status, 0);
  assert.match(help.stdout, /Rebuilds the fixture with voc/);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-check-voc-cli-'));
  try {
    const missing = path.join(dir, 'missing-voc');
    const res = spawnSync(process.execPath, [
      path.join(ROOT, 'ood16', 'check-voc.mjs'), '--voc', missing,
    ], { cwd: ROOT, encoding: 'utf8' });
    assert.equal(res.status, 1);
    assert.match(res.stderr, /voc compiler not found/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

function defaultCompiler() {
  try {
    return resolveVoc();
  } catch {
    return null;
  }
}
const installedVoc = defaultCompiler();

test('installed voc rebuilds committed M2TEST.EXE byte-for-byte', { skip: !installedVoc }, () => {
  const result = checkVoc({ voc: installedVoc, quiet: true });
  assert.ok(result.bytes > 0);
  assert.equal(result.expected, path.join(ROOT, 'ood16', 'exe', 'M2TEST.EXE'));
});
