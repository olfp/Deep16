// Host-side hardware smoke runner: plan, serial sync/command matching, and a
// real PTY-backed CLI run against a fake resident shell.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { ROOT } from './helpers.js';
import {
  DEFAULT_BAUD, SMOKE_TESTS, planSmokeTests, runSmoke, openSerial,
} from '../ood16/hw-smoke.mjs';
import { sttyArgs, createSerialIO } from '../ood16/xmodem.mjs';

function fakeTransport(respond, { clockStep = 10 } = {}) {
  const queue = [];
  const writes = [];
  let clock = 0;
  let input = '';
  const transport = {
    read() {
      return queue.length ? queue.shift() : null;
    },
    write(data) {
      const text = Buffer.from(data).toString('latin1');
      writes.push(text);
      input += text;
      for (;;) {
        const i = input.indexOf('\r');
        if (i < 0) break;
        const line = input.slice(0, i);
        input = input.slice(i + 1);
        const out = respond(line);
        if (out !== null && out !== undefined) queue.push(out);
      }
    },
  };
  return {
    transport, writes,
    now: () => clock,
    sleep(ms) { clock += Math.max(ms, clockStep); },
  };
}

test('the smoke plan covers the core EXEs, trap returns, and optional SD tests', () => {
  const core = planSmokeTests();
  assert.deepEqual(core.map((t) => t.name), [
    'HELLO', 'CONTROL', 'OUTTEST', 'IMPOUT', 'STRINGS', 'FILESWRT', 'FILERR',
    'M2TEST', 'TRAPNIL', 'TRAPBND', 'TRAPGRD', 'TRAPAST',
  ]);
  const all = planSmokeTests({ includeSd: true });
  assert.deepEqual(all.slice(-2).map((t) => t.name), ['SDWORK', 'SDCOPY']);
  assert.ok(SMOKE_TESTS.every((t) => t.expect && t.description));
  assert.deepEqual(planSmokeTests({ only: 'm2test, trapnil' }).map((t) => t.name),
                   ['M2TEST', 'TRAPNIL']);
  assert.throws(() => planSmokeTests({ only: 'NOPE' }), /unknown smoke test/);
});

test('runSmoke syncs on a blank CR, checks each marker and captures the transcript', () => {
  const board = fakeTransport((line) => {
    if (line === '') return '\r\nshell> ';
    const replies = {
      HELLO: 'hello from ood16\r\n',
      CONTROL: '',
      TRAPNIL: 'NIL!\r\n',
    };
    if (!(line in replies)) return `${line}.EXE: not found\r\nshell> `;
    return `${line}\r\n${replies[line]}shell> `;
  });
  const tests = planSmokeTests({ only: 'HELLO,CONTROL,TRAPNIL' });
  const result = runSmoke({
    transport: board.transport,
    tests,
    now: board.now,
    sleep: board.sleep,
    timeoutMs: 1000,
    syncTimeoutMs: 1000,
    pollMs: 10,
  });
  assert.equal(result.ok, true);
  assert.equal(result.results.length, 3);
  assert.ok(result.results.every((r) => r.ok));
  assert.match(result.transcript, /hello from ood16/);
  assert.match(result.transcript, /NIL!/);
  assert.equal(board.writes.filter((w) => w === '\r').length, 1, 'sync CR sent once');
  assert.deepEqual(board.writes.filter((w) => w !== '\r'),
                   ['HELLO\r', 'CONTROL\r', 'TRAPNIL\r']);
});

test('runSmoke fails fast when the prompt returns without the marker', () => {
  const board = fakeTransport((line) => {
    if (line === '') return '\r\nshell> ';
    return `${line}\r\nnot-found\r\nshell> `;
  });
  const result = runSmoke({
    transport: board.transport,
    tests: planSmokeTests({ only: 'HELLO,TRAPNIL' }),
    now: board.now,
    sleep: board.sleep,
    timeoutMs: 1000,
    syncTimeoutMs: 1000,
  });
  assert.equal(result.ok, false);
  assert.equal(result.results.length, 1, 'stops after the first failure by default');
  assert.match(result.results[0].error, /without the expected marker/);
  assert.match(result.results[0].output, /not-found/);
});

test('runSmoke times out and keep-going continues remaining tests', () => {
  const board = fakeTransport((line) => {
    if (line === '') return '\r\nshell> ';
    if (line === 'HELLO') return null;            // never answers
    return `${line}\r\nNIL!\r\nshell> `;
  });
  const result = runSmoke({
    transport: board.transport,
    tests: planSmokeTests({ only: 'HELLO,TRAPNIL' }),
    now: board.now,
    sleep: board.sleep,
    timeoutMs: 100,
    syncTimeoutMs: 100,
    keepGoing: true,
  });
  assert.equal(result.ok, false);
  assert.equal(result.results.length, 2);
  assert.match(result.results[0].error, /timed out/);
  assert.equal(result.results[1].ok, true);
});

test('runSmoke reports a sync timeout with the captured transcript', () => {
  const board = fakeTransport(() => null);
  const result = runSmoke({
    transport: board.transport,
    tests: planSmokeTests({ only: 'HELLO' }),
    now: board.now,
    sleep: board.sleep,
    timeoutMs: 100,
    syncTimeoutMs: 120,
    syncPingMs: 50,
  });
  assert.equal(result.ok, false);
  assert.equal(result.phase, 'sync');
  assert.match(result.error, /no shell prompt/);
  assert.ok(board.writes.length >= 3, 'sync CRs were retried');
});

test('openSerial and xmodem use -F on Linux and -f on macOS', () => {
  assert.deepEqual(sttyArgs('/dev/ttyUSB0', '115200', 'linux'),
                   ['-F', '/dev/ttyUSB0', 'raw', '-echo', '115200']);
  assert.deepEqual(sttyArgs('/dev/cu.usbserial-1', '115200', 'darwin'),
                   ['-f', '/dev/cu.usbserial-1', 'raw', '-echo', '115200']);
  const calls = [];
  const fakeSpawn = (cmd, args) => {
    calls.push([cmd, ...args]);
    return { status: 0, stdout: '', stderr: '' };
  };
  assert.throws(() => openSerial('/dev/does-not-exist-hw-smoke', '115200', {
    platform: 'darwin', spawnSyncImpl: fakeSpawn,
  }), /ENOENT/);
  // The descriptor is opened before stty runs so the baud survives on macOS
  // FTDI ports; a stty failure still closes it and reports stty's error.
  const serial = openSerial('/dev/null', '115200', {
    platform: 'darwin', spawnSyncImpl: fakeSpawn,
  });
  serial.close();
  assert.ok(calls.some((c) => c[0] === 'stty' && c[1] === '-f'));
  assert.throws(() => openSerial('/dev/null', '115200', {
    platform: 'darwin',
    spawnSyncImpl: () => ({ status: 1, stdout: '', stderr: 'no device' }),
  }), /no device/);
  // createSerialIO shares the platform-aware argv helper and reports stty errors.
  assert.throws(() => createSerialIO('/dev/null', '115200', {
    platform: 'darwin',
    spawnSyncImpl: () => ({ status: 1, stdout: '', stderr: 'no device' }),
  }), /no device/);
});

const hasPython = spawnSync('python3', ['-c', 'import pty, select'], { encoding: 'utf8' }).status === 0;

function startPtyPeer(script, args = []) {
  const child = spawn('python3', ['-u', '-c', script, ...args], {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let stdout = '';
  let stderr = '';
  child.stdout.on('data', (d) => { stdout += d.toString('utf8'); });
  child.stderr.on('data', (d) => { stderr += d.toString('utf8'); });
  return new Promise((resolve, reject) => {
    const deadline = Date.now() + 5000;
    const poll = () => {
      const m = /^PTY (.+)$/m.exec(stdout);
      if (m) { resolve({ child, port: m[1].trim(), output: () => stdout, errors: () => stderr }); return; }
      if (child.exitCode !== null && child.exitCode !== 0) {
        reject(new Error(`PTY peer exited ${child.exitCode}: ${stderr}`));
        return;
      }
      if (Date.now() > deadline) {
        child.kill('SIGTERM');
        reject(new Error(`PTY peer did not report a port: ${stderr}`));
        return;
      }
      setTimeout(poll, 10);
    };
    poll();
  });
}

test('hw-smoke CLI drives a shell over a real PTY and writes the transcript log',
     { skip: !hasPython }, async () => {
  const pyBoard = String.raw`
import os, pty, select, sys
master, slave = pty.openpty()
print("PTY " + os.ttyname(slave), flush=True)
buf = b""
while True:
    r, _, _ = select.select([master], [], [], 0.2)
    if not r:
        continue
    data = os.read(master, 1024)
    if not data:
        break
    buf += data
    while True:
        idxs = [i for i in (buf.find(b"\r"), buf.find(b"\n")) if i >= 0]
        if not idxs:
            break
        i = min(idxs)
        line = buf[:i]
        buf = buf[i+1:]
        cmd = line.decode("latin1").strip()
        if cmd == "":
            out = "\r\nshell> "
        elif cmd == "HELLO":
            out = "HELLO\r\nhello from ood16\r\nshell> "
        elif cmd == "TRAPNIL":
            out = "TRAPNIL\r\nNIL!\r\nshell> "
        else:
            out = cmd + "\r\n" + cmd + ".EXE: not found\r\nshell> "
        os.write(master, out.encode("latin1"))
`;
  const peer = await startPtyPeer(pyBoard);
  const log = path.join(os.tmpdir(), `hw-smoke-test-${process.pid}.log`);
  try {
    const res = spawnSync(process.execPath, [
      path.join(ROOT, 'ood16', 'hw-smoke.mjs'),
      '--port', peer.port,
      '--only', 'HELLO,TRAPNIL',
      '--timeout', '5',
      '--sync-timeout', '5',
      '--log', log,
    ], { cwd: ROOT, encoding: 'utf8', timeout: 15000 });
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    assert.match(res.stderr, /PASS HELLO/);
    assert.match(res.stderr, /PASS TRAPNIL/);
    assert.match(res.stdout, /hello from ood16/);
    const transcript = fs.readFileSync(log, 'latin1');
    assert.match(transcript, /HELLO\r?\nhello from ood16\r?\nshell> /);
    assert.match(transcript, /TRAPNIL\r?\nNIL!\r?\nshell> /);
  } finally {
    peer.child.kill('SIGTERM');
    fs.rmSync(log, { force: true });
  }
});
