#!/usr/bin/env python3
"""Generate assets/chess/chessui-art.bin from tmp/Chess_48x45.

The pack is little-endian 16-bit cells in the order the chessui pack expects:
slots (206), art (206 x 32), cells (208), hourglass (4 x 256), italic (512).
scripts/make_chessui_bin.mjs wraps these words with the header and sound cues.
"""
import json
import pathlib
import struct

ROOT = pathlib.Path(__file__).resolve().parent.parent
BANK = ROOT / 'tmp/Chess_48x45/tilefont_chess_32x30_labels.hex'
MAP = ROOT / 'tmp/Chess_48x45/precomposed_32x30_tilemap.json'
OUT = ROOT / 'assets/chess/chessui-art.bin'

slots = list(range(25, 41)) + list(range(49, 128)) + list(range(132, 227)) + list(range(235, 251))
assert len(slots) == 206
bank = BANK.read_text().split()
words = []
for slot in slots:
    words += [int(x, 16) for x in bank[slot * 32:(slot + 1) * 32]]

manifest = json.loads(MAP.read_text())
name_for = {
    0: 'empty', 1: 'Black_Pawn', 2: 'Black_Knight', 3: 'Black_Bishop',
    4: 'Black_Rook', 5: 'Black_Queen', 6: 'Black_King',
    0x81: 'White_Pawn', 0x82: 'White_Knight', 0x83: 'White_Bishop',
    0x84: 'White_Rook', 0x85: 'White_Queen', 0x86: 'White_King',
}
values = [0, 1, 2, 3, 4, 5, 6, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86]
cells = []
for value in values:
    for tone in ('light', 'dark'):
        rows = manifest['cells'][name_for[value]][tone]
        assert len(rows) == 2 and all(len(row) == 4 for row in rows)
        cells += [x for row in rows for x in row]


# The thinking hourglass: one 32x32 shape in four 90-degree rotations.  Each
# frame is packed the way the tile engine reads a sprite group: 4x4 tiles of
# 8x8 pixels, 16 words per tile, four 4-bit pixels per word.  Pixel index 2
# uses sprite palette entry 2 (see cui-sprite-palette).
def hg_base(r, c):
    if 4 <= r <= 5 and 8 <= c <= 22:
        return True
    if 25 <= r <= 26 and 8 <= c <= 22:
        return True
    if 7 <= r <= 14:
        left = 8 + (r - 7)
        right = 23 - (r - 7)
        return c in (left, left + 1, right - 1, right)
    if 16 <= r <= 23:
        left = 32 - r
        right = 15 + (r - 16)
        return c in (left, left + 1, right - 1, right)
    return False

def hg_rot(r, c, frame):
    if frame == 0:
        return r, c
    if frame == 1:
        return c, 31 - r
    if frame == 2:
        return 31 - r, 31 - c
    return 31 - c, r

hourglass = []
for frame in range(4):
    frame_words = [0] * 256
    for r in range(32):
        for c in range(32):
            if not hg_base(r, c):
                continue
            rr, cc = hg_rot(r, c, frame)
            tile = (rr >> 3) * 4 + (cc >> 3)
            idx = tile * 16 + (rr & 7) * 2 + ((cc & 7) >> 2)
            frame_words[idx] |= 2 << ((cc & 3) * 4)
    hourglass += frame_words

# The console's italic page starts at tile 25.  The chess headers overwrite
# tiles 25..40; keep the first 512 italic glyph words here so CUI-RESTORE-STATE
# can put them back without reading the (slow) tile bank.
italic_path = ROOT / 'rtl' / 'dvi' / 'ttyp0-8x15-italic.hex'
italic_words = []
for raw in italic_path.read_text().splitlines():
    line = raw.strip()
    if not line or line.startswith('/') or line.startswith('#'):
        continue
    italic_words.append(int(line, 16) & 0xFFFF)
assert len(italic_words) >= 512
italic_words = italic_words[:512]

pack = slots + words + cells + hourglass + italic_words
assert len(pack) == 206 + 206 * 32 + 208 + 4 * 256 + 512
OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_bytes(struct.pack(f'<{len(pack)}H', *[v & 0xFFFF for v in pack]))
print(f'{OUT}: {len(pack)} words, {len(words)} art words, {len(cells)} cell slots')
