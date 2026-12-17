// Host-side XMODEM-CRC sender used to move files over the D16 serial stream.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { ROOT } from './helpers.js';
import {
  ACK, C, CAN, EOT, NAK, SOH, crc16Xmodem, sendXmodem, xmodemPacket,
} from '../ood16/xmodem.mjs';
import { moduleDeps, buildModExe } from '../ood16/build-exe.mjs';

test('xmodem CRC and packet framing', () => {
  assert.equal(crc16Xmodem(Buffer.from('123456789')), 0x31c3);
  const data = Buffer.from('hello');
  const packet = xmodemPacket(3, data);
  assert.equal(packet.length, 133);
  assert.equal(packet[0], SOH);
  assert.equal(packet[1], 3);
  assert.equal(packet[2], (~3) & 0xff);
  assert.equal(packet.subarray(3, 8).toString(), 'hello');
  assert.ok(packet.subarray(8, 131).every((b) => b === 0x1a), 'padded with 0x1A');
  const crc = (packet[131] << 8) | packet[132];
  assert.equal(crc, crc16Xmodem(packet.subarray(3, 131)));
});

test('sendXmodem transfers data, retries NAK and pads the last block', () => {
  const data = Buffer.from(Array.from({ length: 300 }, (_, i) => i & 0xff));
  const queue = [C];
  const received = [];
  let pending = null;
  let naksLeft = 1;
  const read = () => queue.shift() ?? -1;
  const write = (buf) => {
    if (buf.length === 1 && buf[0] === EOT) {
      queue.push(ACK);
      return;
    }
    // Validate the packet and pretend to be the receiver.
    assert.equal(buf[0], SOH);
    const block = buf[1];
    assert.equal(buf[2], (~block) & 0xff);
    const payload = buf.subarray(3, 131);
    const crc = (buf[131] << 8) | buf[132];
    assert.equal(crc, crc16Xmodem(payload));
    if (naksLeft > 0) { naksLeft--; queue.push(NAK); return; }
    pending = { block, payload };
    received[block - 1] = Buffer.from(payload);
    queue.push(ACK);
  };
  const result = sendXmodem({ data, read, write });
  assert.deepEqual(result, { blocks: 3, bytes: 300 });
  const joined = Buffer.concat(received);
  assert.deepEqual(joined.subarray(0, 300), data);
  assert.equal(joined.length, 384);
  assert.ok(joined.subarray(300).every((b) => b === 0x1a));
});

test('sendXmodem aborts on receiver CAN', () => {
  const queue = [CAN];
  assert.throws(() => sendXmodem({
    data: Buffer.from('x'),
    read: () => queue.shift() ?? -1,
    write: () => {},
  }), /cancelled/);
});

test('build-exe discovers fixture imports and surfaces compiler diagnostics', () => {
  const deps = moduleDeps(path.join(ROOT, 'ood16', 'fixtures', 'M2Test.Mod'));
  assert.deepEqual(deps.sort(), ['Files', 'Out', 'Strings']);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-fake-voc-'));
  const fake = path.join(dir, 'voc');
  fs.writeFileSync(fake, '#!/bin/sh\necho "fixture.Mod: error: bad line" >&2\nexit 1\n');
  fs.chmodSync(fake, 0o755);
  try {
    assert.throws(() => buildModExe(path.join(ROOT, 'ood16', 'fixtures', 'M2Test.Mod'), {
      voc: fake, quiet: true,
    }), /fixture\.Mod: error: bad line/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});


const hasPythonPty = spawnSync('python3', ['-c', 'import pty, select'], { encoding: 'utf8' }).status === 0;

test('xmodem CLI sends a file over a real PTY to a fake receiver', { skip: !hasPythonPty }, async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ood16-xmodem-pty-'));
  const received = path.join(dir, 'received.bin');
  const source = path.join(dir, 'source.bin');
  fs.writeFileSync(source, Buffer.from('hello'));
  const pyReceiver = String.raw`
import os, pty, select, sys, time
master, slave = pty.openpty()
print("PTY " + os.ttyname(slave), flush=True)
time.sleep(0.2)
os.write(master, b"C")
buf = b""
received = b""
while True:
    r, _, _ = select.select([master], [], [], 10)
    if not r:
        break
    data = os.read(master, 4096)
    if not data:
        break
    buf += data
    while buf:
        if buf[0] == 0x01:
            if len(buf) < 133:
                break
            pkt = buf[:133]
            buf = buf[133:]
            received += pkt[3:131]
            os.write(master, b"\x06")
        elif buf[0] == 0x04:
            buf = buf[1:]
            os.write(master, b"\x06")
            open(sys.argv[1], "wb").write(received)
            sys.exit(0)
        else:
            buf = buf[1:]
`;
  const child = spawn('python3', ['-u', '-c', pyReceiver, received], {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let stdout = '';
  let stderr = '';
  child.stdout.on('data', (d) => { stdout += d.toString('utf8'); });
  child.stderr.on('data', (d) => { stderr += d.toString('utf8'); });
  try {
    const port = await new Promise((resolve, reject) => {
      const deadline = Date.now() + 5000;
      const poll = () => {
        const m = /^PTY (.+)$/m.exec(stdout);
        if (m) { resolve(m[1].trim()); return; }
        if (child.exitCode !== null && child.exitCode !== 0) {
          reject(new Error(`receiver exited ${child.exitCode}: ${stderr}`));
          return;
        }
        if (Date.now() > deadline) {
          reject(new Error(`receiver did not report a PTY: ${stderr}`));
          return;
        }
        setTimeout(poll, 10);
      };
      poll();
    });
    const res = spawnSync(process.execPath, [
      path.join(ROOT, 'ood16', 'xmodem.mjs'),
      '--port', port,
      source,
    ], { cwd: ROOT, encoding: 'utf8', timeout: 15000 });
    assert.equal(res.status, 0, `stderr: ${res.stderr}`);
    assert.match(res.stdout, /sent 5 bytes in 1 blocks/);
    const deadline = Date.now() + 3000;
    while (!fs.existsSync(received) && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    assert.ok(fs.existsSync(received), `receiver did not write ${received}; stderr: ${stderr}`);
    assert.equal(fs.readFileSync(received).subarray(0, 5).toString(), 'hello');
  } finally {
    child.kill('SIGTERM');
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
