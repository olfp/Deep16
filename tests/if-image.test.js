// The host-side FAT12 image for `if:`. These checks pin the geometry the BDOS
// mount constants must match and prove a file's clusters and root entry.
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildIfImage, IF_SECTOR, IF_TOTAL_SECTORS, IF_FATSZ, IF_ROOT_ENTRIES,
  IF_ROOT_LBA, IF_DATA_LBA, IF_CLUSTER_SECTORS,
} from '../scripts/make_if_image.mjs';

const { image } = buildIfImage({
  files: [
    { name: 'HELLO.TXT', data: 'hello if\n' },
    { name: 'DATA.BIN', data: Buffer.from([1, 2, 3, 4]) },
  ],
});

test('the IF image has the fixed FAT12 geometry', () => {
  assert.equal(image.length, IF_TOTAL_SECTORS * IF_SECTOR);
  assert.equal(image.readUInt16LE(11), IF_SECTOR);
  assert.equal(image[13], IF_CLUSTER_SECTORS);
  assert.equal(image.readUInt16LE(14), 1);
  assert.equal(image[16], 2);
  assert.equal(image.readUInt16LE(17), IF_ROOT_ENTRIES);
  assert.equal(image.readUInt16LE(19), IF_TOTAL_SECTORS);
  assert.equal(image.readUInt16LE(22), IF_FATSZ);
  assert.equal(image[510], 0x55);
  assert.equal(image[511], 0xaa);
});

test('the root directory lists 8.3 names and the FAT12 chain reads the file', () => {
  const root = IF_ROOT_LBA * IF_SECTOR;
  const names = [];
  for (let i = 0; i < IF_ROOT_ENTRIES; i++) {
    const e = root + i * 32;
    if (image[e] === 0) break;
    names.push(image.subarray(e, e + 11).toString('latin1'));
  }
  assert.deepEqual(names, ['HELLO   TXT', 'DATA    BIN']);
  const hello = root;
  const cluster = image.readUInt16LE(hello + 26);
  const size = image.readUInt32LE(hello + 28);
  assert.equal(cluster, 2);
  assert.equal(size, 9);
  const dataAt = (IF_DATA_LBA + (cluster - 2) * IF_CLUSTER_SECTORS) * IF_SECTOR;
  assert.equal(image.subarray(dataAt, dataAt + size).toString('latin1'), 'hello if\n');
  const fat = 1 * IF_SECTOR;
  const off = cluster + (cluster >> 1);
  assert.equal((image[fat + off] | (image[fat + off + 1] << 8)) & 0x0fff, 0xfff);
});
