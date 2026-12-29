#!/usr/bin/env bash
# scripts/flash_slices.sh - write the config-flash slice image.
#
# The flash layout of the on-board P25Q32U (4 MB):
#   bitstream at 0x000000
#   boot image at 0x080000                (kernel + BIOS, 128 KiB window)
#   slices at 0x0A0000, up to 64          (0x0A0000..0x0DFFFF, writable BF)
#   IF volume at 0x0E0000..0x3FFFFF       (3.125 MiB FAT12, read-only from guest)
#
# Slice 0 is the master directory; scripts/make_dicts.mjs builds the slice
# image, the IF volume and appends the precompiled `boot-dict` snapshot.
#
# Pole and polebench are omitted by default; set SLICES_WITH_POLE=1 for a
# local developer image.
#
# `--external-flash` is what makes openFPGALoader accept a raw .bin and write
# the board's SPI flash through the FPGA's BSCAN bridge; `-f` selects flash
# mode.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

POLE_FLAG=""
if [ "${SLICES_WITH_POLE:-}" = "1" ]; then POLE_FLAG="--with-pole"; fi
node scripts/make_dicts.mjs $POLE_FLAG

openFPGALoader -f --external-flash --file-type bin \
    -o 0x0A0000 artifacts/image/slices.bin

IF_IMAGE="$ROOT/artifacts/image/if.bin"
# A copy of the bytes last written to 0x0E0000. The volume allocates files from
# the start and zero-fills the unused tail, so a rebuild normally changes only
# a prefix. Writing that prefix (rounded up to an erase sector) is far faster
# than the full 3.1 MiB over BSCAN.
IF_COPY="$ROOT/artifacts/image/.if.flashed.bin"
IF_PART="$ROOT/artifacts/image/.if.partial.bin"
SECTOR=4096

if [ "${IF_FULL:-}" != "1" ] && [ -f "$IF_COPY" ] && cmp -s "$IF_IMAGE" "$IF_COPY"; then
  echo "IF volume unchanged since the last write; skipping."
else
  # The tail above the last non-zero byte is erased flash, not file data.
  WRITE_SIZE=$(node -e '
    const fs = require("fs");
    const b = fs.readFileSync(process.argv[1]);
    let n = b.length;
    while (n > 0 && b[n - 1] === 0) n--;
    const sector = Number(process.argv[2]);
    console.log(Math.ceil(n / sector) * sector);
  ' "$IF_IMAGE" "$SECTOR")
  MODE="used prefix"
  if [ "${IF_FULL:-}" != "1" ] && [ -f "$IF_COPY" ] && \
     [ "$(wc -c < "$IF_COPY" | tr -d ' ')" = "$WRITE_SIZE" ]; then
    # Last differing byte (1-based); cmp prints nothing for identical files,
    # which the cmp -s guard above already handled. `|| true` keeps pipefail
    # from treating cmp's "differences found" exit as a script failure.
    LAST=$(cmp -l "$IF_IMAGE" "$IF_COPY" 2>/dev/null | tail -1 | awk '{print $1}' || true)
    if [ -n "$LAST" ]; then
      WRITE_SIZE=$(( (LAST + SECTOR - 1) / SECTOR * SECTOR ))
      MODE="incremental (last change at byte $LAST)"
    fi
  fi
  head -c "$WRITE_SIZE" "$IF_IMAGE" > "$IF_PART"
  openFPGALoader -f --external-flash --file-type bin \
      -o 0x0E0000 "$IF_PART"
  rm -f "$IF_PART"
  cp "$IF_IMAGE" "$IF_COPY"
  echo "IF volume written: $WRITE_SIZE of $(wc -c < "$IF_IMAGE" | tr -d ' ') bytes, $MODE."
fi

echo "slice image written at 0x0A0000, IF volume at 0x0E0000 (bitstream untouched)."
