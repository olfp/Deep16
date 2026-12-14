#!/usr/bin/env bash
# scripts/flash_gowin_tile_flash.sh - persistent tile build via openFPGALoader.
#
# One command writes the whole config flash:
#   -f <tile .fs>             FPGA configuration at 0
#   -o 0x080000 <boot .bin>   the D16D kernel + showcase boot image
#   -o 0x0A0000 <slices.bin>  the source slices (writable BF region, 64 max)
#   -o 0x0E0000 <if.bin>      the IF FAT12 volume (3.125 MiB)
#
# The boot image sits at 1 MB, inside the 2 MB block protect, so a slice
# writer cannot corrupt it. All three survive a power cycle. This is the
# tested route on the Tang Nano 9K; the on-die 608 Kbit user flash is no
# longer used by the tile build.
#
# The .fs and the image.flash.bin must come from the same D16D build:
#   npm run synth:tile
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
FS="$ROOT/fpga/gowin/impl/pnr/deep16_board_tile_flash.fs"
USER="$ROOT/artifacts/image/image.flash.bin"
STAMP="$ROOT/fpga/gowin/impl/pnr/deep16_board_tile_flash.assets.sha256"

# The bitstream embeds the tile/sprite/palette ROMs with $readmemh. Flashing a
# fresher boot image next to an older bitstream shows the new menu over an old
# tile bank, which can look like a black screen. Build the stamp only after a
# successful synthesis and refuse to flash if the assets have moved since.
if [ ! -f "$STAMP" ]; then
  echo "ERROR: no tile synthesis asset stamp; run npm run synth:tile first." >&2
  exit 1
fi
if ! (cd "$ROOT/artifacts/image" && shasum -a 256 -c "$STAMP" >/dev/null 2>&1); then
  echo "ERROR: graphics assets changed since the last tile synthesis." >&2
  echo "Run npm run synth:tile, then npm run flash:tile." >&2
  exit 1
fi

# Regenerate the D16D user image so a prior standard make_image cannot leave a
# mismatched kernel next to the tile configuration.
D16NANO=1 D16D=1 D16SEG=1 node "$ROOT/scripts/make_image.mjs" >/dev/null
openFPGALoader -f "$FS"
openFPGALoader -f --external-flash --file-type bin -o 0x080000 "$USER"

# The slices go last: the bitstream/boot writes must not disturb them.
bash "$ROOT/scripts/flash_slices.sh"

echo
echo "configuration + boot image (1 MB) + slices + IF volume written."
echo "power-cycle the board: it boots into the D16D menu (Flappy / Forth / autorun)."
