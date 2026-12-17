// Host-side XMODEM-CRC sender used to move files over the D16 serial stream.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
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
