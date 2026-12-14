#!/usr/bin/env bash
# scripts/flash_gowin_image.sh - fast firmware/slice update (no bitstream).
#
# Writes the D16D boot image at 0x080000, the source slices at 0x0A0000 and
# the IF volume at 0x0E0000. The FPGA bitstream at 0 stays untouched.
#
# Use this after kernel/BIOS/Forth/sample changes. Use `npm run flash:slices`
# when only the slice sources changed, and `npm run flash:tile` only when the
# RTL/bitstream changed.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

D16NANO=1 D16D=1 D16SEG=1 node "$ROOT/scripts/make_image.mjs" >/dev/null

openFPGALoader -f --external-flash --file-type bin \
    -o 0x080000 "$ROOT/artifacts/image/image.flash.bin"

bash "$ROOT/scripts/flash_slices.sh"

echo
echo "boot image + slices + IF volume written (bitstream untouched)."
echo "power-cycle the board: it boots into the D16D menu (Flappy / Forth / autorun)."
