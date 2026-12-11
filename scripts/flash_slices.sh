#!/usr/bin/env bash
# scripts/flash_slices.sh - write the config-flash slice image.
#
# The slices live in the upper, writable half of the on-board P25Q32U:
#   slice n at 0x0A0000 + n * 0x1000     (sector 0xA0 + n)
# Slice 0 is the master directory; scripts/make_dicts.mjs builds the source
# image and appends the precompiled `boot-dict` snapshot. The lower half
# (bitstream + boot image at 0x080000) is untouched.
#
# Pole and polebench are omitted by default; set SLICES_WITH_POLE=1 for a
# local developer image.
#
# `--external-flash` is what makes openFPGALoader accept a raw .bin and write
# the board's SPI flash through the FPGA's BSCAN bridge; `-f` selects flash
# mode.
set -euo pipefail
cd "$(dirname "$0")/.."

POLE_FLAG=""
if [ "${SLICES_WITH_POLE:-}" = "1" ]; then POLE_FLAG="--with-pole"; fi
node scripts/make_dicts.mjs $POLE_FLAG

openFPGALoader -f --external-flash --file-type bin \
    -o 0x0A0000 artifacts/image/slices.bin

echo "slice image written at 0x0A0000 (bitstream untouched)."
