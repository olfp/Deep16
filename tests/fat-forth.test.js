// sd-dir through the booted console. The directory walk must print the 8.3
// names and sizes and then return to the prompt. The extension loop used to
// count from 11 to 8, so every entry dumped dictionary memory as characters
// until the console looked hung.
import test from 'node:test';
import assert from 'node:assert/strict';
import { bootConsole, shipped } from './dict-harness.js';

const RESERVED = 32, NUMFATS = 2, FATSZ = 520, TOTSEC = 70000;
const DATA = RESERVED + NUMFATS * FATSZ;

const blank = () => new Uint8Array(512);
const put16 = (b, o, v) => { b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff; };
const put32 = (b, o, v) => {
  b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff;
  b[o + 2] = (v >>> 16) & 0xff; b[o + 3] = (v >>> 24) & 0xff;
};
const putName = (b, o, s) => { for (let i = 0; i < s.length; i++) b[o + i] = s.charCodeAt(i); };

function entry(sector, slot, name, cluster, size) {
  const off = slot * 32;
  putName(sector, off, name);
  sector[off + 11] = 0x20;
  put16(sector, off + 20, (cluster >>> 16) & 0xffff);
  put16(sector, off + 26, cluster & 0xffff);
  put32(sector, off + 28, size);
}

// A minimal FAT32 volume: two root entries, HELLO.TXT in cluster 3 and
// BIG.BIN across clusters 4..6. `serial` and `rows` let a test model a
// different card.
function volume({ serial = 0x12345678, rows } = {}) {
  const sectors = new Map();
  const bs = blank();
  bs[0] = 0xeb; bs[1] = 0x58; bs[2] = 0x90;
  putName(bs, 3, 'MSWIN4.1');
  put16(bs, 11, 512);
  bs[13] = 1;                            // one sector per cluster
  put16(bs, 14, RESERVED);
  bs[16] = NUMFATS;
  put16(bs, 17, 0); put16(bs, 19, 0);
  bs[21] = 0xf8;
  put16(bs, 22, 0); put16(bs, 24, 63); put16(bs, 26, 255);
  put32(bs, 28, 0);
  put32(bs, 32, TOTSEC);
  put32(bs, 36, FATSZ);
  put16(bs, 40, 0); put16(bs, 42, 0);
  put32(bs, 44, 2);                      // root cluster
  put16(bs, 48, 1);                      // FSInfo sector
  put16(bs, 50, 6);
  bs[64] = 0x80; bs[66] = 0x29;
  put32(bs, 67, serial);
  putName(bs, 71, 'NO NAME    ');
  putName(bs, 82, 'FAT32   ');
  bs[510] = 0x55; bs[511] = 0xaa;
  sectors.set(0, bs);

  const info = blank();
  put32(info, 0, 0x41615252);
  put32(info, 0x1e4, 0x61417272);
  put32(info, 0x1e8, 68000);
  put32(info, 0x1ec, 7);
  put16(info, 0x1fe, 0xaa55);
  sectors.set(1, info);

  const fat = blank();
  put32(fat, 0, 0x0ffffff8); put32(fat, 4, 0x0fffffff);
  put32(fat, 8, 0x0fffffff);             // cluster 2: root, end of chain
  put32(fat, 12, 0x0fffffff);            // cluster 3: HELLO.TXT
  put32(fat, 16, 5);                     // cluster 4 -> 5
  put32(fat, 20, 6);                     // cluster 5 -> 6
  put32(fat, 24, 0x0fffffff);            // cluster 6: end
  sectors.set(RESERVED, fat);
  sectors.set(RESERVED + FATSZ, fat);

  const root = blank();
  const list = rows ?? [
    ['HELLO   TXT', 3, 5],
    ['BIG     BIN', 4, 1500],
  ];
  list.forEach(([name, clus, size], slot) => entry(root, slot, name, clus, size));
  sectors.set(DATA, root);
  return sectors;
}

test('sd-dir lists the 8.3 names and returns to the prompt', () => {
  const h = bootConsole(shipped);
  h.sim.sdCard.sectors = volume();
  h.type('s" sd-card" need');
  assert.equal(h.number('fat-mount . cr'), 0, 'the volume mounts');

  const body = h.type('sd-dir');
  assert.match(body, /HELLO\.TXT 5 \r\nBIG\.BIN 1500 \r\n ok\r\n> $/,
               'two rows, then the prompt');
  assert.ok(body.length < 200, `sd-dir printed ${body.length} bytes`);
});

test('sd-dir auto-inits and mounts, and hides AppleDouble aliases', () => {
  const h = bootConsole(shipped);
  const sectors = volume();
  // macOS leaves a ._AGENT.md AppleDouble file behind; its 8.3 alias is
  // _AGENT~7.MD. The listing must not show the alias.
  const root = sectors.get(DATA);
  putName(root, 2 * 32, '_AGENT~7.MD');
  root[2 * 32 + 11] = 0x20;
  put32(root, 2 * 32 + 28, 0);
  h.sim.sdCard.sectors = sectors;
  h.type('s" sd-card" need');

  const body = h.type('sd-dir');
  assert.match(body, /HELLO\.TXT 5 \r\nBIG\.BIN 1500 \r\n ok\r\n> $/,
               'the first access mounted the card');
  assert.doesNotMatch(body, /_AGENT/, 'the AppleDouble alias is hidden');
});

// sd-auto keeps one record per FAT volume: volume 0 is the removable card,
// volume 1 is the on-board flash. A card swap must be noticed and the mount
// rebuilt before the next access, but volume 1 must never be probed or reset.
test('sd-auto remounts a swapped card and keeps the flash volume fixed', () => {
  const h = bootConsole(shipped);
  h.sim.sdCard.sectors = volume();
  h.type('s" dev" need');
  h.type('s" sd-card" need');
  h.type('s" sd-auto" need');

  assert.match(h.type('sd-dir'), /HELLO\.TXT 5 \r\nBIG\.BIN 1500/);
  assert.equal(h.number('0 vol 2 cells + @ . cr'), 0x5678,
               'the first serial is recorded');
  assert.equal(h.number('1 vol-swappable? . cr'), 0,
               'the flash volume is not swappable');

  // Replace the card with another FAT32 volume: a different serial and files.
  h.sim.sdCard.sectors = volume({
    serial: 0x87654321,
    rows: [
      ['SECOND  TXT', 3, 6],
      ['OTHER   BIN', 4, 900],
    ],
  });
  // Let the quiet period expire so the next access fingerprints the card.
  h.sim.msTimer = () => 100_000;
  h.type('0 vol 6 cells + 0 swap !');

  const body = h.type('dir SD:');
  assert.match(body, /SECOND\.TXT 6 \r\nOTHER\.BIN 900/, 'the new card is listed');
  assert.doesNotMatch(body, /HELLO/, 'the old card is gone');
  assert.equal(h.number('0 vol 2 cells + @ . cr'), 0x4321,
               'the new serial replaced the old one');
  assert.equal(h.number('depth . cr'), 0, 'dir SD: leaves the stack clean');
});

test('sd-auto reports a pulled card and recovers when it returns', () => {
  const h = bootConsole(shipped);
  h.sim.sdCard.sectors = volume();
  h.type('s" dev" need');
  h.type('s" sd-card" need');
  h.type('s" sd-auto" need');
  assert.match(h.type('sd-dir'), /HELLO\.TXT 5/);

  // An empty card has no BPB, so the probe sees the volume disappear.
  h.sim.sdCard.sectors = new Map();
  h.sim.msTimer = () => 100_000;
  h.type('0 vol 6 cells + 0 swap !');
  const gone = h.type('dir SD:');
  assert.match(gone, /SD: card not ready/);
  assert.equal(h.number('depth . cr'), 0);

  // Put a card back; the next access after the quiet period mounts it.
  h.sim.sdCard.sectors = volume({ serial: 0x0BADF00D });
  h.sim.msTimer = () => 200_000;
  h.type('0 vol 6 cells + 0 swap !');
  assert.match(h.type('dir SD:'), /HELLO\.TXT 5 \r\nBIG\.BIN 1500/);
  assert.equal(h.number('depth . cr'), 0);
});
