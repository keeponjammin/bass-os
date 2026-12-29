#!/usr/bin/env python3
"""Draw the start screen and the digits and letters bassos-splash needs, into
assets/splash.bin.

    mksplash.py assets/boot.ttf assets/splash.bin [PREVIEW.png]

At start this only has to be copied to the screen. The file holds, little-endian:

    "BSPL" u8 version=2, u8 0, u16 width, u16 height
    u16 line height, u16 baseline
    u32 logo bytes, u32 font bytes
    logo   runs of pixels: u8 count-1, u8 r, g, b
    font   ' ' to '~': i8 left, i8 top, u8 width, u8 height, u8 advance, coverage
    big    "0123456789%" the same way, for the charging screen
"""
import struct
import sys

from PIL import Image, ImageDraw, ImageFont

W = H = 720
BG = (0, 0, 0)
WORD = (242, 242, 242)
DIM = (120, 120, 120)
PILL_PX = 26  # as in src/splash.c
BIG_PX = 110
BIG = "0123456789%"  # as in src/splash.c

# The logo: four strings on a base, over the word. Everything is counted in
# units, an eighth of the height of a capital.
UNIT = 8
FONT_PX = 92  # capitals of 64 px
STRINGS = (0.5, 0.75, 1, 1.25)
BASE = 2
BETWEEN = 2
TO_WORD = 5
CAP = 8
MARK = sum(STRINGS) + BASE + BETWEEN * len(STRINGS)  # 13.5 units
TRACK = 10 / 8  # between letters, in units
WORD_GAP = 34 / 8  # between BASS and OS
BOLD = 2 / 8  # the stroke that makes BASS heavier than OS


def word(d, font, x, base, scale, fg, dim):
    """Draws BASS OS from x, on the baseline; returns where it ends."""
    track, stroke = TRACK * UNIT * scale, round(BOLD * UNIT * scale)
    x += stroke
    for c in "BASS":
        d.text((x, base), c, font=font, fill=fg, anchor="ls", stroke_width=stroke, stroke_fill=fg)
        x += d.textlength(c, font=font) + track
    x += WORD_GAP * UNIT * scale - track
    for c in "OS":
        d.text((x, base), c, font=font, fill=dim, anchor="ls")
        x += d.textlength(c, font=font) + track
    return x - track


def mark(d, x0, x1, top, scale, fg):
    """Draws the strings and the base between x0 and x1 (inclusive)."""
    y = top
    for t in STRINGS + (BASE,):
        h = round(t * UNIT * scale)
        d.rectangle((x0, y, x1, y + h - 1), fill=fg)
        y += h + round(BETWEEN * UNIT * scale)


def lockup(font_path, size, scale=1, bg=BG, fg=WORD, dim=DIM, lift=0, with_word=True):
    """The logo centred on a size x size square, `lift` units above the middle."""
    u = UNIT * scale
    im = Image.new("RGB", (size, size), bg)
    d = ImageDraw.Draw(im)
    font = ImageFont.truetype(font_path, FONT_PX * scale)
    probe = Image.new("L", (size * 2, size), 0)
    end = word(ImageDraw.Draw(probe), font, 0, size // 2, scale, 255, 255)
    ink = probe.point(lambda v: 255 if v >= 128 else 0).getbbox()
    width = ink[2] - ink[0]
    x0 = (size - width) // 2
    height = MARK + (TO_WORD + CAP + 2 * BOLD if with_word else 0)
    top = round((size - height * u) / 2 - lift * u)
    mark(d, x0, x0 + width - 1, top, scale, fg)
    if with_word:
        base = top + round((MARK + TO_WORD + BOLD + CAP) * u)
        word(d, font, x0 - ink[0], base, scale, fg, dim)
    return im


def logo(font_path):
    return lockup(font_path, W, lift=1.5)


def runs(im):
    px = im.load()
    out = bytearray()
    prev, n = None, 0
    for y in range(H):
        for x in range(W):
            p = px[x, y]
            if p == prev and n < 256:
                n += 1
                continue
            if prev is not None:
                out += bytes((n - 1,)) + bytes(prev)
            prev, n = p, 1
    out += bytes((n - 1,)) + bytes(prev)
    return bytes(out)


def glyphs(font_path, px, chars):
    f = ImageFont.truetype(font_path, px)
    ascent, descent = f.getmetrics()
    out = bytearray()
    for c in chars:
        advance = round(f.getlength(c)) + 1
        box = f.getbbox(c, anchor="ls")
        if box[2] <= box[0] or box[3] <= box[1]:
            out += struct.pack("<bbBBB", 0, 0, 0, 0, advance)
            continue
        w, h = box[2] - box[0], box[3] - box[1]
        g = Image.new("L", (w, h), 0)
        ImageDraw.Draw(g).text((-box[0], -box[1]), c, font=f, fill=255, anchor="ls")
        out += struct.pack("<bbBBB", box[0], -box[1], w, h, advance) + g.tobytes()
    return bytes(out), ascent + descent, ascent


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    font_path, out_path = sys.argv[1], sys.argv[2]
    im = logo(font_path)
    lg = runs(im)
    ft, line, base = glyphs(font_path, PILL_PX, map(chr, range(0x20, 0x7F)))
    big, _, _ = glyphs(font_path, BIG_PX, BIG)
    with open(out_path, "wb") as o:
        o.write(b"BSPL" + struct.pack("<BBHHHHII", 2, 0, W, H, line, base, len(lg), len(ft)))
        o.write(lg)
        o.write(ft)
        o.write(big)
    if len(sys.argv) == 4:
        im.save(sys.argv[3])
    print(f"{out_path}: logo {len(lg)} bytes, font {len(ft)} bytes, big digits {len(big)} bytes")


if __name__ == "__main__":
    main()
