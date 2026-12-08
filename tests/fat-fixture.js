// A sparse FAT32 volume for the SD-card tests.
//
// Only the boot sector, FSInfo, the used FAT sectors, the root directory and
// the file clusters are populated. The geometry is a real FAT32 layout
// (reserved sectors, two FATs, a data region). `HELLO.TXT` is one cluster,
// `BIG.BIN` spans three.
export const RESERVED = 32, NUMFATS = 2, FATSZ = 520, TOTSEC = 70000;
export const FAT1 = RESERVED, FAT2 = RESERVED + FATSZ;
export const DATA = RESERVED + NUMFATS * FATSZ;

const blank = () => new Uint8Array(512);
const put16 = (b, o, v) => { b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff; };
const put32 = (b, o, v) => {
  b[o] = v & 0xff; b[o + 1] = (v >>> 8) & 0xff;
  b[o + 2] = (v >>> 16) & 0xff; b[o + 3] = (v >>> 24) & 0xff;
};
const putName = (b, o, s) => { for (let i = 0; i < s.length; i++) b[o + i] = s.charCodeAt(i); };

export const BIG = new Uint8Array(1500);
for (let i = 0; i < BIG.length; i++) BIG[i] = 0x41 + (i % 26);

function bootSector() {
  const b = blank();
  b[0] = 0xeb; b[1] = 0x58; b[2] = 0x90;
  putName(b, 3, 'MSWIN4.1');
  put16(b, 11, 512);            // bytes per sector
  b[13] = 1;                    // sectors per cluster
  put16(b, 14, RESERVED);
  b[16] = NUMFATS;
  put16(b, 17, 0); put16(b, 19, 0);
  b[21] = 0xf8;
  put16(b, 22, 0); put16(b, 24, 63); put16(b, 26, 255);
  put32(b, 28, 0);
  put32(b, 32, TOTSEC);
  put32(b, 36, FATSZ);
  put16(b, 40, 0); put16(b, 42, 0);
  put32(b, 44, 2);              // root cluster
  put16(b, 48, 1);              // FSInfo sector
  put16(b, 50, 6);              // backup boot sector
  b[64] = 0x80; b[66] = 0x29;
  put32(b, 67, 0x12345678);
  putName(b, 71, 'NO NAME    ');
  putName(b, 82, 'FAT32   ');
  b[510] = 0x55; b[511] = 0xaa;
  return b;
}

function fsInfo() {
  const b = blank();
  put32(b, 0, 0x41615252);
  put32(b, 0x1e4, 0x61417272);
  put32(b, 0x1e8, 68000);
  put32(b, 0x1ec, 7);
  put16(b, 0x1fe, 0xaa55);
  return b;
}

function dirEntry(b, off, name, clus, size) {
  putName(b, off, name);
  b[off + 11] = 0x20;
  put16(b, off + 20, (clus >>> 16) & 0xffff);
  put16(b, off + 26, clus & 0xffff);
  put32(b, off + 28, size);
}

// partStart shifts the whole volume, and an MBR at LBA 0 points at it.
export function buildVolume({ partStart = 0, extraRoot = 0 } = {}) {
  const sectors = new Map();
  const at = (lba) => partStart + lba;
  const fat = blank();
  const setFat = (c, v) => put32(fat, c * 4, v);
  setFat(0, 0x0ffffff8); setFat(1, 0x0fffffff);
  setFat(2, 0x0fffffff); setFat(3, 0x0fffffff);
  setFat(4, 5); setFat(5, 6); setFat(6, 0x0fffffff);

  if (partStart) {
    const mbr = blank();
    mbr[446 + 4] = 0x0c;                    // type: FAT32 LBA
    put32(mbr, 446 + 8, partStart);
    put32(mbr, 446 + 12, TOTSEC);
    mbr[510] = 0x55; mbr[511] = 0xaa;
    sectors.set(0, mbr);
  }
  sectors.set(at(0), bootSector());
  sectors.set(at(1), fsInfo());
  sectors.set(at(FAT1), fat);
  sectors.set(at(FAT2), fat);
  const root = blank();
  let slot = 0;
  dirEntry(root, slot * 32, 'HELLO   TXT', 3, 5); slot++;
  dirEntry(root, slot * 32, 'BIG     BIN', 4, 1500); slot++;
  for (let i = 0; i < extraRoot; i++, slot++) {
    const name = `F${String(i).padStart(2, '0')}     DAT`;
    dirEntry(root, slot * 32, name, 0, 0);
  }
  if (slot < 16) root[slot * 32] = 0;
  sectors.set(at(DATA), root);
  const hello = blank(); putName(hello, 0, 'HELLO');
  sectors.set(at(DATA + 1), hello);
  for (let s = 0; s < 3; s++) {
    const b = blank();
    b.set(BIG.subarray(s * 512, Math.min(BIG.length, (s + 1) * 512)));
    sectors.set(at(DATA + 2 + s), b);
  }
  return sectors;
}
