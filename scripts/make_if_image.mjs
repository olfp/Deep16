#!/usr/bin/env node
// scripts/make_if_image.mjs - build the internal FAT12 volume for `if:`.
//
// Geometry is fixed by the final flash layout:
//   3.125 MiB = 6,400 sectors, 512-byte sectors, 1 KiB clusters,
//   one reserved sector, two FATs, 128 root entries (8 sectors), FAT12.
//
// The BDOS mounts this volume with the same constants; there is no formatter
// in the BDOS. Files are 8.3 names; paths and subdirectories are not supported.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { IF_CONTENT_DIR, readIfContent } from './make_if_content.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const IF_SECTOR = 512;
export const IF_TOTAL_SECTORS = 6400;      // 3.125 MiB
export const IF_CLUSTER_SECTORS = 2;       // 1 KiB
export const IF_RESERVED = 1;
export const IF_FATS = 2;
export const IF_FATSZ = 10;
export const IF_ROOT_ENTRIES = 128;
export const IF_ROOT_SECTORS = (IF_ROOT_ENTRIES * 32) / IF_SECTOR; // 8
export const IF_ROOT_LBA = IF_RESERVED + IF_FATS * IF_FATSZ;      // 21
export const IF_DATA_LBA = IF_ROOT_LBA + IF_ROOT_SECTORS;         // 29
export const IF_MAX_CLUSTER =
  Math.floor(((IF_TOTAL_SECTORS - IF_DATA_LBA) / IF_CLUSTER_SECTORS)) + 1;

function norm83(name) {
  const up = name.toUpperCase();
  const dot = up.lastIndexOf('.');
  const base = (dot < 0 ? up : up.slice(0, dot)).replace(/[^A-Z0-9_]/g, '_').slice(0, 8);
  const ext = (dot < 0 ? '' : up.slice(dot + 1)).replace(/[^A-Z0-9_]/g, '').slice(0, 3);
  return { base: base.padEnd(8, ' '), ext: ext.padEnd(3, ' ') };
}

function dirEntry(name, attr, cluster, size) {
  const e = Buffer.alloc(32);
  const { base, ext } = norm83(name);
  e.write(base, 0, 8, 'latin1');
  e.write(ext, 8, 3, 'latin1');
  e[11] = attr;
  e.writeUInt16LE(cluster & 0xffff, 26);
  e.writeUInt32LE(size >>> 0, 28);
  return e;
}

export function buildIfImage({ files = [] } = {}) {
  const image = Buffer.alloc(IF_TOTAL_SECTORS * IF_SECTOR, 0);
  const fat = Buffer.alloc(IF_FATSZ * IF_SECTOR, 0);
  const root = Buffer.alloc(IF_ROOT_SECTORS * IF_SECTOR, 0);
  let nextCluster = 2;
  let rootIndex = 0;

  const setFat = (cluster, value) => {
    const off = cluster + (cluster >> 1);
    if (cluster & 1) {
      fat[off] = (fat[off] & 0x0f) | ((value & 0x0f) << 4);
      fat[off + 1] = (value >> 4) & 0xff;
    } else {
      fat[off] = value & 0xff;
      fat[off + 1] = (fat[off + 1] & 0xf0) | ((value >> 8) & 0x0f);
    }
  };
  setFat(0, 0xff8);
  setFat(1, 0xfff);

  for (const file of files) {
    const data = Buffer.isBuffer(file.data) ? file.data : Buffer.from(file.data ?? '', 'latin1');
    const clusters = Math.max(1, Math.ceil(data.length / (IF_CLUSTER_SECTORS * IF_SECTOR)));
    const first = nextCluster;
    for (let i = 0; i < clusters; i++) {
      const c = nextCluster++;
      setFat(c, i === clusters - 1 ? 0xfff : c + 1);
      const at = (IF_DATA_LBA + (c - 2) * IF_CLUSTER_SECTORS) * IF_SECTOR;
      data.copy(image, at, i * IF_CLUSTER_SECTORS * IF_SECTOR,
                Math.min(data.length, (i + 1) * IF_CLUSTER_SECTORS * IF_SECTOR));
    }
    if (rootIndex >= IF_ROOT_ENTRIES) throw new Error('IF root directory is full');
    dirEntry(file.name, file.attr ?? 0x20, first, data.length)
      .copy(root, rootIndex++ * 32);
  }

  // Boot sector.
  const b = image.subarray(0, IF_SECTOR);
  b[0] = 0xEB; b[1] = 0x3C; b[2] = 0x90;
  b.write('D16IF   ', 3, 8, 'latin1');
  b.writeUInt16LE(IF_SECTOR, 11);
  b[13] = IF_CLUSTER_SECTORS;
  b.writeUInt16LE(IF_RESERVED, 14);
  b[16] = IF_FATS;
  b.writeUInt16LE(IF_ROOT_ENTRIES, 17);
  b.writeUInt16LE(IF_TOTAL_SECTORS, 19);
  b[21] = 0xF8;
  b.writeUInt16LE(IF_FATSZ, 22);
  b.writeUInt16LE(32, 24);
  b.writeUInt16LE(64, 26);
  b.writeUInt16LE(0, 28);
  b.writeUInt16LE(IF_TOTAL_SECTORS, 32);
  b.writeUInt16LE(0, 34);
  b[36] = 0x80;                    // drive
  b[38] = 0x29;                    // extended boot signature
  b.writeUInt32LE(0x44313649, 39); // volume serial "D16I"
  b.write('D16 IF     ', 43, 11, 'latin1');
  b.write('FAT12   ', 54, 8, 'latin1');
  b[510] = 0x55; b[511] = 0xaa;

  for (let i = 0; i < IF_FATS; i++) {
    fat.copy(image, (IF_RESERVED + i * IF_FATSZ) * IF_SECTOR);
  }
  root.copy(image, IF_ROOT_LBA * IF_SECTOR);
  return { image, files: rootIndex, clusters: nextCluster - 2 };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const out = path.join(ROOT, 'artifacts', 'image', 'if.bin');
  // `build:slices` writes the content files; without them a bare volume is
  // still usable for the geometry tests.
  const content = readIfContent(IF_CONTENT_DIR);
  const files = content.length ? content :
    [{ name: 'README.TXT', data: 'Internal FAT12 volume for if:.\n' }];
  const built = buildIfImage({ files });
  const { image } = built;
  const { files: fileCount, clusters } = built;
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, image);
  console.log(`  ${path.relative(ROOT, out)}  ${image.length} bytes`);
  console.log(`  FAT12: ${clusters} data clusters, ${fileCount} root file(s), ` +
              `data LBA ${IF_DATA_LBA}, max cluster ${IF_MAX_CLUSTER}`);
}
