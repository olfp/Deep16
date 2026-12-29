#!/usr/bin/env node
// Host-side hardware smoke runner for the M2 ood16 .EXE set.
//
// The resident shell accepts UART input as a second console stream and turns
// on BIOS serial mirror bit 6 after the first UART byte. That lets this script
// drive the board over the same USB serial connection used for logs:
//
//   node ood16/hw-smoke.mjs --port /dev/cu.usbserial-XXXX
//   node ood16/hw-smoke.mjs --port /dev/ttyUSB0 --sd --log hw-smoke.log
//
// It sends blank CR lines until it sees `shell> ` (which also enables the
// mirror), then sends each smoke command, waits for its expected marker and
// the return of the shell prompt, and records the full transcript. Per-command
// timeouts and keep-going behaviour make a failed board bring-up leave a
// useful log instead of hanging.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { sttyArgs } from './xmodem.mjs';

export const DEFAULT_BAUD = '115200';
export const DEFAULT_TIMEOUT_SEC = 20;
export const DEFAULT_SYNC_TIMEOUT_SEC = 20;

export const SMOKE_TESTS = [
  { name: 'HELLO', expect: 'hello from ood16',
    description: 'Out.String / Out.Ln over BIOS' },
  { name: 'CONTROL', expect: /^CONTROL\r?\nshell> $/,
    description: 'control flow, silent return to the shell' },
  { name: 'OUTTEST', expect: 'hi 0    42   -7  -32768',
    description: 'Out.Int edge values and string literal' },
  { name: 'IMPOUT', expect: 'Hi',
    description: 'imported Out module' },
  { name: 'STRINGS',
    expect: 'strings len=5 pos=3 extract=3 append=5 insert=7 delete=5 miss=-1 cap=1 ok=1',
    description: 'Strings append/extract/insert/delete/pos/cap' },
  { name: 'FILESWRT',
    expect: 'files create=63 wrote=2048 size=5 bad=0 found=1 deleted=0 gone=-1 goneErr=2 ok=1',
    description: 'BF Files create/write/read/size/find/delete' },
  { name: 'FILERR',
    expect: 'filerr del=-1 delErr=8 size=-1 sizeErr=6 find=-1 findErr=2 write=-1 writeErr=6 ok=1',
    description: 'BF Files error paths' },
  { name: 'M2TEST',
    expect: 'M2TEST str=1 files=1 size=5 gone=-1 ok=1',
    description: 'combined Out + Strings + Files smoke test' },
  { name: 'TRAPNIL', expect: 'NIL!',
    description: 'NIL dereference trap reports and returns to shell' },
  { name: 'TRAPBND', expect: 'BOUND!',
    description: 'fixed-array bounds trap reports and returns to shell' },
  { name: 'TRAPGRD', expect: 'GUARD!',
    description: 'failed downcast trap reports and returns to shell' },
  { name: 'TRAPAST', expect: 'ASSERT!',
    description: 'failed assertion reports and returns to shell' },
  { name: 'SDWORK',
    expect: 'm2 init=0 mount=0 wrote=700 close=0 rename=0 old=-1 oldErr=5 new=0 newSize=700 exists=-1 existsErr=10 read=700 bad=0 deleted=0 gone=-1 goneErr=5 ok=1',
    requiresSd: true, description: 'SD FAT32 create/write/rename/read/delete' },
  { name: 'SDCOPY',
    expect: 'sdcopy mount=0 hello=5 helloSize=5 helloRead=5 big=1500 bigSize=1500 bigRead=1500 bad=0 miss=-1 missErr=5 deleted=0 gone=-1 goneErr=5',
    requiresSd: true, description: 'Sd.Copy 5-byte and 1500-byte files (needs HELLO.TXT + BIG.BIN)' },
];

export function planSmokeTests({ includeSd = false, only = null } = {}) {
  let tests = SMOKE_TESTS.filter((t) => includeSd || !t.requiresSd);
  if (only) {
    const names = (Array.isArray(only) ? only : String(only).split(','))
      .map((n) => n.trim().toUpperCase()).filter(Boolean);
    if (!names.length) throw new Error('--only needs at least one test name');
    const known = new Map(SMOKE_TESTS.map((t) => [t.name, t]));
    tests = names.map((name) => {
      const test = known.get(name);
      if (!test) {
        throw new Error(`unknown smoke test '${name}' (known: ${[...known.keys()].join(', ')})`);
      }
      return test;
    });
  }
  return tests;
}

const sharedSleep = new Int32Array(new SharedArrayBuffer(4));
const defaultSleep = (ms) => { Atomics.wait(sharedSleep, 0, 0, Math.max(1, ms)); };

function matchesExpect(output, expect) {
  if (expect === null || expect === undefined) return true;
  if (expect instanceof RegExp) return expect.test(output);
  return output.includes(String(expect));
}

function chunkText(chunk) {
  if (chunk === null || chunk === undefined) return '';
  if (typeof chunk === 'string') return chunk;
  if (Buffer.isBuffer(chunk)) return chunk.toString('latin1');
  if (chunk instanceof Uint8Array) return Buffer.from(chunk).toString('latin1');
  throw new Error('serial transport read() must return Buffer, Uint8Array, string or null');
}

export function openSerial(device, baud = DEFAULT_BAUD, {
  platform = process.platform, spawnSyncImpl = spawnSync,
} = {}) {
  // Open before running stty: macOS's AppleUSBFTDI driver resets the line
  // speed to 9600 when the last descriptor closes, so a stty that exits
  // before fs.openSync leaves the port at 9600. With our descriptor held
  // open, stty's speed sticks.
  const fd = fs.openSync(device, fs.constants.O_RDWR | fs.constants.O_NOCTTY | fs.constants.O_NONBLOCK);
  const stty = spawnSyncImpl('stty', sttyArgs(device, baud, platform), { encoding: 'utf8' });
  if (stty.error) {
    fs.closeSync(fd);
    throw new Error(`stty ${device}: ${stty.error.message}`);
  }
  if (stty.status !== 0) {
    fs.closeSync(fd);
    throw new Error(`stty ${device} failed: ${(stty.stderr || stty.stdout || '').trim()}`);
  }
  return {
    read(maxBytes = 4096) {
      const buf = Buffer.alloc(maxBytes);
      try {
        const n = fs.readSync(fd, buf, 0, maxBytes, null);
        return n > 0 ? buf.subarray(0, n) : null;
      } catch (err) {
        if (err.code === 'EAGAIN' || err.code === 'EWOULDBLOCK' || err.code === 'EINTR') return null;
        throw err;
      }
    },
    write(data) {
      const buf = Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'latin1');
      let off = 0;
      while (off < buf.length) {
        try {
          off += fs.writeSync(fd, buf, off, buf.length - off);
        } catch (err) {
          if (err.code === 'EAGAIN' || err.code === 'EWOULDBLOCK' || err.code === 'EINTR') {
            defaultSleep(1);
            continue;
          }
          throw err;
        }
      }
    },
    close() { fs.closeSync(fd); },
    fd,
  };
}

// Drive a shell session over an injected transport. Tests use a fake
// transport and virtual clock; the CLI uses openSerial().
export function runSmoke({
  transport,
  tests = planSmokeTests(),
  timeoutMs = DEFAULT_TIMEOUT_SEC * 1000,
  syncTimeoutMs = DEFAULT_SYNC_TIMEOUT_SEC * 1000,
  pollMs = 10,
  syncPingMs = 500,
  keepGoing = false,
  now = () => Date.now(),
  sleep = defaultSleep,
  onData = null,
} = {}) {
  if (!transport || typeof transport.read !== 'function' || typeof transport.write !== 'function') {
    throw new Error('runSmoke needs a transport with read() and write(data)');
  }
  let transcript = '';
  let transportError = null;
  const readAvailable = () => {
    if (transportError) return;
    try {
      for (;;) {
        const chunk = transport.read();
        if (chunk === null || chunk === undefined) break;
        const text = chunkText(chunk);
        if (!text) break;
        transcript += text;
        if (onData) onData(text);
      }
    } catch (err) {
      transportError = err;
    }
  };
  const send = (text) => {
    try {
      transport.write(Buffer.from(text, 'latin1'));
    } catch (err) {
      transportError = err;
    }
  };

  // Synchronise with the resident shell. A CR is sent periodically because the
  // first UART byte is also what turns on the shell's serial output mirror on a
  // board that has just booted into the tile-only console.
  let nextPing = now();
  const syncDeadline = now() + syncTimeoutMs;
  let synced = false;
  for (;;) {
    readAvailable();
    if (transportError) break;
    if (transcript.endsWith('shell> ')) { synced = true; break; }
    const t = now();
    if (t >= syncDeadline) break;
    if (t >= nextPing) {
      send('\r');
      nextPing = t + syncPingMs;
    }
    sleep(pollMs);
  }
  if (!synced) {
    const message = transportError
      ? `serial transport failed during sync: ${transportError.message}`
      : `no shell prompt on the serial port within ${Math.round(syncTimeoutMs / 1000)} s`;
    return {
      ok: false, phase: 'sync', error: message, transcript, results: [],
    };
  }

  const results = [];
  for (const test of tests) {
    if (transportError) break;
    const start = transcript.length;
    send(`${test.name}\r`);
    const deadline = now() + timeoutMs;
    let result = null;
    for (;;) {
      readAvailable();
      if (transportError) {
        result = {
          name: test.name, ok: false, output: transcript.slice(start),
          error: `serial transport failed: ${transportError.message}`,
        };
        break;
      }
      const output = transcript.slice(start);
      if (output.endsWith('shell> ')) {
        if (matchesExpect(output, test.expect)) {
          result = { name: test.name, ok: true, output };
        } else {
          result = {
            name: test.name, ok: false, output,
            error: 'shell returned to the prompt without the expected marker',
          };
        }
        break;
      }
      if (now() >= deadline) {
        result = {
          name: test.name, ok: false, output,
          error: `timed out after ${Math.round(timeoutMs / 1000)} s waiting for output + shell prompt`,
        };
        break;
      }
      sleep(pollMs);
    }
    if (!result) {
      result = { name: test.name, ok: false, output: transcript.slice(start),
                 error: 'internal smoke runner error' };
    }
    results.push(result);
    if (!result.ok && !keepGoing) break;
  }
  return {
    ok: !transportError && results.length === tests.length && results.every((r) => r.ok),
    phase: 'done', transcript, results,
  };
}

function argValue(args, name, fallback = null) {
  for (let i = 0; i < args.length; i++) {
    if (args[i] === name) return args[i + 1] ?? fallback;
    if (args[i].startsWith(`${name}=`)) return args[i].slice(name.length + 1);
  }
  return fallback;
}

function usage() {
  return `usage: node ood16/hw-smoke.mjs --port <device> [options]

Options:
  --port <device>       serial port (/dev/cu.usbserial-* on macOS, /dev/ttyUSB* on Linux)
  --baud <rate>         baud rate (default ${DEFAULT_BAUD})
  --timeout <seconds>   per-command timeout (default ${DEFAULT_TIMEOUT_SEC})
  --sync-timeout <sec>  prompt sync timeout (default ${DEFAULT_SYNC_TIMEOUT_SEC})
  --sd                  also run SDWORK and SDCOPY (requires a mounted FAT32 card)
  --only <a,b>          run only these test names
  --keep-going          continue after a failed test
  --log <file>          write the raw serial transcript
  --list                list tests and exit
  --help                show this help
`;
}

async function main() {
  const args = process.argv.slice(2);
  if (args.includes('--help') || args.includes('-h')) {
    process.stdout.write(usage());
    return 0;
  }
  const includeSd = args.includes('--sd') || args.includes('--all');
  const only = argValue(args, '--only', null);
  let tests;
  try {
    tests = planSmokeTests({ includeSd, only });
  } catch (err) {
    console.error(err.message);
    return 2;
  }
  if (args.includes('--list')) {
    for (const t of SMOKE_TESTS) {
      const marker = t.expect instanceof RegExp ? t.expect.source : t.expect;
      console.log(`${t.name.padEnd(8)} ${t.requiresSd ? 'SD ' : '   '} ${t.description}`);
      console.log(`         expect: ${marker}`);
    }
    return 0;
  }
  const port = argValue(args, '--port', null);
  if (!port) {
    console.error(usage());
    return 2;
  }
  const baud = argValue(args, '--baud', DEFAULT_BAUD);
  const timeoutSec = Number(argValue(args, '--timeout', String(DEFAULT_TIMEOUT_SEC)));
  const syncTimeoutSec = Number(argValue(args, '--sync-timeout', String(DEFAULT_SYNC_TIMEOUT_SEC)));
  if (!Number.isFinite(timeoutSec) || timeoutSec <= 0 ||
      !Number.isFinite(syncTimeoutSec) || syncTimeoutSec <= 0) {
    console.error('timeouts must be positive numbers of seconds');
    return 2;
  }
  const logPath = argValue(args, '--log', null);
  const keepGoing = args.includes('--keep-going');

  let transport;
  try {
    transport = openSerial(port, baud);
  } catch (err) {
    console.error(`hw-smoke: ${err.message}`);
    return 2;
  }
  console.error(`hw-smoke: ${port} @ ${baud}, ${tests.length} test(s), ` +
                `sync ${syncTimeoutSec}s, per-command ${timeoutSec}s`);
  let result;
  try {
    result = runSmoke({
      transport,
      tests,
      timeoutMs: timeoutSec * 1000,
      syncTimeoutMs: syncTimeoutSec * 1000,
      keepGoing,
      onData: (text) => process.stdout.write(text),
    });
  } finally {
    transport.close();
  }

  if (logPath) {
    fs.mkdirSync(path.dirname(path.resolve(logPath)), { recursive: true });
    fs.writeFileSync(logPath, result.transcript);
  }
  if (!result.ok && result.phase === 'sync') {
    console.error(`SYNC FAIL ${result.error}`);
    if (logPath) console.error(`log: ${logPath}`);
    return 37;
  }
  for (const r of result.results) {
    if (r.ok) {
      console.error(`PASS ${r.name}`);
    } else {
      console.error(`FAIL ${r.name}: ${r.error}`);
      const tail = r.output.length > 500 ? `...${r.output.slice(-500)}` : r.output;
      if (tail) console.error(`  ${JSON.stringify(tail)}`);
    }
  }
  if (result.ok) {
    console.error(`hw-smoke: ${result.results.length}/${tests.length} passed`);
    if (logPath) console.error(`log: ${logPath}`);
    return 0;
  }
  const ran = result.results.length;
  const passed = result.results.filter((r) => r.ok).length;
  console.error(`hw-smoke: ${passed}/${tests.length} passed (${ran} run)`);
  if (logPath) console.error(`log: ${logPath}`);
  return 1;
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  main().then((code) => { process.exitCode = code; }).catch((err) => {
    console.error(`hw-smoke: ${err.message}`);
    process.exitCode = 1;
  });
}
