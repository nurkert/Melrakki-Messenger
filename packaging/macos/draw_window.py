#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Draws the picture behind the two icons in the window of the disk image: the scene of brand/banner.svg
without the fox, who looks out of the app icon already, an arrow, and what to do in both languages.

  python3 packaging/macos/draw_window.py          draws it; needs rsvg-convert
  python3 packaging/macos/draw_window.py --check  says whether the pictures are up to date; needs nothing

The letters are those of brand/headers, so no font and no licence of one is involved. The names below the
icons are written by the Finder, in black: where they stand, the snow is light enough for that.
"""
import hashlib
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tool"))
from generate_headers import GLYPHS, PAIRS, PEN  # noqa: E402

# In points. build_dmg.py takes them from here. The window with its title has this size too, so the last
# 28 points or so are never seen: titles differ in height, and too much snow is better than a white line.
WIDTH, HEIGHT = 640, 428
ICON = 128
APP, APPLICATIONS = (168, 236), (472, 236)
# Where the Finder writes a name, below an icon.
LABEL = (ICON // 2 + 4, ICON // 2 + 24)
PICTURES = {1: "background.png", 2: "background@2x.png"}

WORDS = [("Drag the app into Applications", 56, .13, "#f4f7fc"), ("Zieh die App nach Programme", 82, .085, "#dbe6f2")]
GREEN = "#3ddc97"  # the first lane of the logo in the dark
# The part of the scene that is seen: its left and upper edge, and points for each unit.
LEFT, TOP, SCALE = -1190, 118, .41
FOX = '<g transform="translate(752 540)">'
WORDMARK = '<g transform="translate(72 118) scale(0.62)">'


def write(text, y, scale, color):
    x, out, before = 0, [], ""
    for char in text:
        width, left, right, d = GLYPHS[char]
        x += (left if before else 0) + PAIRS.get(before + char, 0)
        if d:
            out.append(f'<path transform="translate({x} 0)" d="{d}"/>')
        if char in "ij":
            out.append(f'<circle cx="{x + width}" cy="58" r="17" fill="{color}" stroke="none"/>')
        x += width + right
        before = char
    x -= right
    return (f'<g transform="translate({WIDTH / 2 - x * scale / 2:.2f} {y - 200 * scale:.2f}) scale({scale})" fill="none" '
            f'stroke="{color}" stroke-width="{PEN}" stroke-linecap="round" stroke-linejoin="round">{"".join(out)}</g>')


def drawing():
    banner = (ROOT / "brand/banner.svg").read_text(encoding="utf-8")
    colours = banner[banner.index("<defs>"):banner.index("</defs>") + len("</defs>")]
    start = banner.index("<rect", banner.index("translate(1222 0)"))
    scene = banner[start:banner.index("<defs>", banner.index('fill="url(#snow)" d='))]
    if FOX in scene or WORDMARK in scene or not (start < banner.index(FOX) < banner.index(WORDMARK)):
        sys.exit("brand/banner.svg is built in another way now: look at drawing() in this script")
    # No star between the letters.
    def is_free(star):
        x, y = (float(star[1]) - LEFT) * SCALE, (float(star[2]) - TOP) * SCALE
        return not (100 < x < WIDTH - 100 and 20 < y < 96)
    scene = re.sub(r'<circle cx="(-?[\d.]+)" cy="(-?[\d.]+)"[^>]*/>', lambda star: star[0] if is_free(star) else "", scene)
    # The snow of the banner ends where the banner does.
    colour = colours.split('id="snow"')[1].split('stop-color="')[2].split('"')[0]
    scene += f'<rect x="{LEFT}" y="1098" width="2000" height="400" fill="{colour}"/>'
    left, right, y = APP[0] + ICON / 2 + 22, APPLICATIONS[0] - ICON / 2 - 22, APP[1]
    arrow = (f'<path d="M{left} {y}H{right}M{right - 17} {y - 17}L{right} {y}L{right - 17} {y + 17}" fill="none" '
             f'stroke="{GREEN}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {HEIGHT}">{colours}'
            f'<g transform="scale({SCALE}) translate({-LEFT} {-TOP})">{scene}</g>{arrow}'
            + "".join(write(*words) for words in WORDS) + "</svg>\n")


def chunks(png):
    """The parts of a PNG, as (kind, data)."""
    at = 8
    while at < len(png):
        size, = struct.unpack(">I", png[at:at + 4])
        yield png[at + 4:at + 8], png[at + 8:at + 8 + size]
        at += 12 + size


def with_note(png, note, scale):
    """The PNG with a note about what it was drawn from, and with its size in points."""
    out = png[:8]
    for kind, data in chunks(png):
        if kind in (b"pHYs", b"tEXt"):
            continue
        extra = [(kind, data)]
        if kind == b"IHDR":
            each = round(72 * scale / .0254)  # pixels for a metre
            extra += [(b"pHYs", struct.pack(">IIB", each, each, 1)), (b"tEXt", b"Source\0" + note.encode())]
        for kind, data in extra:
            out += struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return out


def main():
    svg = drawing()
    note = hashlib.sha256(svg.encode()).hexdigest()
    if sys.argv[1:] == ["--check"]:
        for file in PICTURES.values():
            path = HERE / file
            if not path.exists() or (b"tEXt", b"Source\0" + note.encode()) not in chunks(path.read_bytes()):
                sys.exit(f"packaging/macos/{file} is out of date, run python3 packaging/macos/draw_window.py")
        return
    if sys.argv[1:]:
        sys.exit(__doc__)
    with tempfile.TemporaryDirectory() as work:
        source = Path(work) / "window.svg"
        source.write_text(svg, encoding="utf-8")
        for scale, file in PICTURES.items():
            drawn = subprocess.run(["rsvg-convert", "-w", str(WIDTH * scale), "-h", str(HEIGHT * scale), str(source)],
                                   check=True, capture_output=True).stdout
            (HERE / file).write_bytes(with_note(drawn, note, scale))


if __name__ == "__main__":
    main()
