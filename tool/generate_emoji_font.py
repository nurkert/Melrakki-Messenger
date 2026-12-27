#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes tool/fonts/Emoji.ttf, the emoji in the pictures of docs/screenshots.

The whole font has 10 MB, and Macs cannot read the copy that comes with Flutter.
So this takes the pictures of the emoji below from the Noto Emoji project (its
pictures are under the Apache License 2.0) and puts them into a small font.

A new emoji: add it to EMOJI, run this once (it needs the network), and commit
the font. Standard library only."""
import struct
import subprocess
import sys
from pathlib import Path

FONT = Path(__file__).resolve().parent / "fonts" / "Emoji.ttf"
SOURCE = ("https://raw.githubusercontent.com/googlefonts/noto-emoji/"
          "3f09871afd5de7289104b2feb6192f5c196af32a/2D/png/128/emoji_u{}.png")
# Single characters only: no skin colours, flags or families.
EMOJI = (
    "❤👍😂😮😢🙏🎉🙌👏🔥😍🥰😊😄😅🤣😉😎🤔😴🥳😋🤗👋✌👌💪"
    "💚💙💛🧡💜✨⭐🌟☀🌙⛅❄☃🌧🌈🌲🌱🌻🌷🍀🍂🏔🏡⛺🔑🎒🧦🧣🧤🛷⛷🏂🚲🚆🚗✈"
    "🧀🥔🍞🍕🍝🥗🍲🍫🍪🎂☕🍵🍷🍓🍎🎲🎵🎶🎸📷📚📖💡📌🔧🎁🎈✅❌⏰📅💬"
    "🐶🐱🦊🐢🐻🎅🦉")
SIDE = 128       # of a picture
PPEM = 109       # at this size a picture has its own size, as in the font of Noto
UNITS = 2048
WIDTH = 2550
BELOW = 20       # so many pixels are under the line of the letters


def fetch(char):
    done = subprocess.run(["curl", "-sSfL", SOURCE.format(f"{ord(char):04x}")], capture_output=True)
    if done.returncode or done.stdout[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit(f"no picture of {char} (U+{ord(char):04X}): {done.stderr.decode().strip()}")
    return done.stdout


def cmap(codes):
    groups = b"".join(struct.pack(">III", code, code, glyph) for code, glyph in codes)
    table = struct.pack(">HHIII", 12, 0, 16 + len(groups), 0, len(codes)) + groups
    return struct.pack(">HHHHI", 0, 1, 3, 10, 12) + table


def name():
    texts = {0: "Pictures from Noto Emoji, Copyright Google Inc., Apache License 2.0", 1: "Gallery Emoji",
             2: "Regular", 3: "Gallery Emoji", 4: "Gallery Emoji", 5: "Version 1.0", 6: "GalleryEmoji"}
    rows, data = b"", b""
    for key, text in texts.items():
        value = text.encode("utf-16-be")
        rows += struct.pack(">6H", 3, 1, 0x409, key, len(value), len(data))
        data += value
    return struct.pack(">HHH", 0, len(texts), 6 + len(rows)) + rows + data


def sbix(pictures, count):
    offsets, data = [], b""
    start = 4 + 4 * (count + 1)
    for glyph in range(count):
        offsets.append(start + len(data))
        if picture := pictures.get(glyph):
            data += struct.pack(">hh4s", 0, 0, b"png ") + picture
            data += b"\0" * (-len(data) % 4)
    offsets.append(start + len(data))
    strike = struct.pack(">HH", PPEM, 72) + struct.pack(f">{len(offsets)}I", *offsets) + data
    return struct.pack(">HHII", 1, 1, 1, 12) + strike


def checksum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(f">{len(data) // 4}I", data)) & 0xFFFFFFFF


def build(pictures):
    """[pictures] by their character. Glyph 0 is the one for what is missing."""
    chars = sorted(pictures)
    count = len(chars) + 2
    blank = count - 1  # for U+FE0F, which asks for the coloured form
    codes = sorted([(ord(char), glyph) for glyph, char in enumerate(chars, 1)] + [(0xFE0F, blank)])
    up, down = round((SIDE - BELOW) * UNITS / PPEM), round(BELOW * UNITS / PPEM)
    left = round((WIDTH - SIDE * UNITS / PPEM) / 2)
    # An outline without a surface, as large as the picture: it says where the picture stands.
    outline = struct.pack(">hhhhh", 1, left, -down, WIDTH - left, up) + struct.pack(">HH", 1, 0) \
        + bytes([0x01, 0x01]) + struct.pack(">hh", left, WIDTH - 2 * left) + struct.pack(">hh", -down, up + down)
    outline += b"\0" * (-len(outline) % 4)
    glyf, loca = b"", [0]
    for glyph in range(count):
        if 0 < glyph < blank:
            glyf += outline
        loca.append(len(glyf))
    widths = [WIDTH] * (count - 1) + [0]
    tables = {
        b"OS/2": struct.pack(">HhHHH", 4, WIDTH, 400, 5, 0) + struct.pack(">10h", *[0] * 10) + struct.pack(">h", 0)
        + bytes(10) + struct.pack(">4I", 0, 0x02000000, 0, 0) + b"NONE"
        + struct.pack(">HHH", 0x40, 0x2600, 0xFFFF) + struct.pack(">hhhHH", up, -down, 0, up, down)
        + struct.pack(">II", 1, 0) + struct.pack(">hhHHH", 0, 0, 0, 32, 1),
        b"cmap": cmap(codes),
        b"glyf": glyf,
        b"head": struct.pack(">IIIIHHqqhhhhHHhhh", 0x10000, 0x10000, 0, 0x5F0F3CF5, 3, UNITS, 0, 0,
                             left, -down, WIDTH - left, up, 0, 8, 2, 1, 0),
        b"hhea": struct.pack(">IhhhHhhhhhhhhhhhH", 0x10000, up, -down, 0, WIDTH, 0, 0, WIDTH, 1, 0, 0, 0, 0, 0, 0, 0, count),
        b"hmtx": b"".join(struct.pack(">Hh", width, left if width else 0) for width in widths),
        b"loca": struct.pack(f">{count + 1}I", *loca),
        b"maxp": struct.pack(">IH13H", 0x10000, count, 2, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0),
        b"name": name(),
        b"post": struct.pack(">IIhhIIIII", 0x30000, 0, 0, 0, 0, 0, 0, 0, 0),
        b"sbix": sbix({glyph: pictures[char] for glyph, char in enumerate(chars, 1)}, count),
    }
    power = len(tables).bit_length() - 1
    head = struct.pack(">IHHHH", 0x10000, len(tables), 16 << power, power, 16 * len(tables) - (16 << power))
    at = len(head) + 16 * len(tables)
    body, spots = b"", {}
    for tag, data in tables.items():
        spots[tag] = at + len(body)
        head += struct.pack(">4sIII", tag, checksum(data), at + len(body), len(data))
        body += data + b"\0" * (-len(data) % 4)
    font = bytearray(head + body)
    struct.pack_into(">I", font, spots[b"head"] + 8, (0xB1B0AFBA - checksum(bytes(font))) & 0xFFFFFFFF)
    return bytes(font)


if __name__ == "__main__":
    if doubled := {char for char in EMOJI if EMOJI.count(char) > 1}:
        sys.exit(f"twice in the list: {''.join(doubled)}")
    FONT.write_bytes(build({char: fetch(char) for char in EMOJI}))
    print(f"{FONT.name}: {len(EMOJI)} emoji, {FONT.stat().st_size // 1024} KB")
