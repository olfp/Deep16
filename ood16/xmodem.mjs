#!/usr/bin/env node
// Host-side XMODEM-CRC sender for the board's `xmodem` receiver.
//
// The receiver starts in CRC mode ('C'); send 128-byte packets padded with
// 0x1A, each with a 16-bit CRC-16/XMODEM (poly 0x1021, init 0), retry on NAK,
// and finish with EOT. CAN from the receiver aborts.
//
// Usage:
//   node ood16/xmodem.mjs --port /dev/ttyUSB0 file.Mod
//
// The CLI uses stty to put the tty in raw 115200 mode and synchronous reads;
// sendXmodem() is transport-injectable so the protocol is unit-tested.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const SOH = 0x01;
export const EOT = 0x04;
export const ACK = 0x06;
export const NAK = 0x15;
export const CAN = 0x18;
export const C = 0x43;

export function crc16Xmodem(bytes) {
  let crc = 0;
  for (const b of bytes) {
    crc ^= (b & 0xff) << 8;
    for (let i = 0; i < 8; i++) {
      crc = ((crc & 0x8000) ? ((crc << 1) ^ 0x1021) : (crc << 1)) & 0xffff;
    }
  }
  return crc & 0xffff;
}

export function xmodemPacket(block, data, blockSize = 128) {
  if (blockSize !== 128 && blockSize !== 1024) throw new Error('blockSize must be 128 or 1024');
  const body = Buffer.alloc(blockSize, 0x1a);
  Buffer.from(data).copy(body, 0, 0, Math.min(data.length, blockSize));
  const crc = crc16Xmodem(body);
  return Buffer.concat([
    Buffer.from([SOH, block & 0xff, (~block) & 0xff]), body,
    Buffer.from([(crc >> 8) & 0xff, crc & 0xff]),
  ]);
}

// Synchronous transport interface: read() -> byte, write(Buffer).
export function sendXmodem({ data, read, write, blockSize = 128, retries = 10,
                             onProgress = null } = {}) {
  if (typeof read !== 'function' || typeof write !== 'function') {
    throw new Error('sendXmodem needs read() and write(buf) transports');
  }
  const bytes = Buffer.from(data);
  const waitStart = () => {
    for (let i = 0; i < 300; i++) {
      const b = read();
      if (b === C) return C;
      if (b === NAK) return NAK;
      if (b === CAN) return CAN;
      if (b < 0) return b;
    }
    return -1;
  };
  const start = waitStart();
  if (start !== C && start !== NAK) {
    throw new Error(start === CAN ? 'receiver cancelled (CAN)' : 'receiver did not send C/NAK');
  }
  const count = Math.max(1, Math.ceil(bytes.length / blockSize));
  for (let idx = 0; idx < count; idx++) {
    const block = idx + 1;
    const off = idx * blockSize;
    const slice = bytes.subarray(off, off + blockSize);
    let accepted = false;
    for (let attempt = 0; attempt < retries && !accepted; attempt++) {
      write(xmodemPacket(block, slice, blockSize));
      // Wait for ACK within the byte stream; ignore stray bytes.
      for (let n = 0; n < 200; n++) {
        const b = read();
        if (b === ACK) { accepted = true; break; }
        if (b === NAK || b === -1) break;
        if (b === CAN) throw new Error('receiver cancelled (CAN)');
      }
    }
    if (!accepted) throw new Error(`xmodem: block ${block} was not acknowledged`);
    if (onProgress) onProgress({ block, bytes: Math.min(off + blockSize, bytes.length), total: bytes.length });
  }
  write(Buffer.from([EOT]));
  for (let n = 0; n < 200; n++) {
    const b = read();
    if (b === ACK) return { blocks: count, bytes: bytes.length };
    if (b === CAN) throw new Error('receiver cancelled (CAN)');
    if (b < 0) break;
  }
  throw new Error('xmodem: EOT was not acknowledged');
}

// stty spells the device flag differently on GNU/Linux (-F) and macOS (-f).
export function sttyArgs(device, baud = '115200', platform = process.platform) {
  return [platform === 'darwin' ? '-f' : '-F', device, 'raw', '-echo', String(baud)];
}

export function createSerialIO(device, baud = '115200', {
  platform = process.platform, spawnSyncImpl = spawnSync,
} = {}) {
  // Open before running stty: macOS's AppleUSBFTDI driver resets the line
  // speed to 9600 when the last descriptor closes, so a stty that exits
  // before fs.openSync leaves the port at 9600. With our descriptor held
  // open, stty's speed sticks.
  const fd = fs.openSync(device, fs.constants.O_RDWR | fs.constants.O_NOCTTY);
  const stty = spawnSyncImpl('stty', sttyArgs(device, baud, platform), { encoding: 'utf8' });
  if (stty.error) {
    fs.closeSync(fd);
    throw new Error(`stty ${device}: ${stty.error.message}`);
  }
  if (stty.status !== 0) {
    fs.closeSync(fd);
    throw new Error(`stty ${device}: ${stty.stderr || stty.stdout}`);
  }
  return {
    read() {
      const one = Buffer.alloc(1);
      try {
        const n = fs.readSync(fd, one, 0, 1, null);
        return n === 1 ? one[0] : -1;
      } catch (err) {
        if (err.code === 'EAGAIN' || err.code === 'EINTR') return -1;
        throw err;
      }
    },
    write(buf) {
      fs.writeSync(fd, buf);
    },
    close() { fs.closeSync(fd); },
  };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const args = process.argv.slice(2);
  const argValue = (name, fallback) => {
    const i = args.indexOf(name);
    return i >= 0 ? args[i + 1] ?? fallback : fallback;
  };
  const port = argValue('--port', null);
  const baud = argValue('--baud', '115200');
  const file = args.find((a, i, all) =>
    !a.startsWith('--') && all[i - 1] !== '--port' && all[i - 1] !== '--baud');
  if (!port || !file) {
    console.error('usage: node ood16/xmodem.mjs --port /dev/ttyUSB0 [--baud 115200] <file>');
    process.exit(2);
  }
  const io = createSerialIO(port, baud);
  try {
    const data = fs.readFileSync(path.resolve(file));
    const result = sendXmodem({
      data, read: io.read, write: io.write,
      onProgress: (p) => {
        if (p.block % 8 === 0 || p.bytes === p.total) {
          process.stderr.write(`xmodem ${p.block}/${Math.ceil(p.total / 128)} blocks\n`);
        }
      },
    });
    console.log(`sent ${result.bytes} bytes in ${result.blocks} blocks`);
  } finally {
    io.close();
  }
}
