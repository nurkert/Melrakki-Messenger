#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compares a photograph of the Finder's window of the disk image with the picture that belongs behind the icons.

Usage: check_window.py <window.png>

A Finder that does not find the picture shows an empty white window and says nothing. That happened to many
apps with macOS 26.2. And the names below the icons have to be black, or nobody can read them on the snow.
Runs on a Mac: its own "sips" reads the photograph.
"""
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import draw_window as window  # noqa: E402


class Picture:
    def __init__(self, path):
        with tempfile.TemporaryDirectory() as work:
            plain = Path(work) / "plain.bmp"
            subprocess.run(["sips", "-s", "format", "bmp", str(path), "--out", str(plain)], check=True, capture_output=True)
            self.data = plain.read_bytes()
        self.start, = struct.unpack("<I", self.data[10:14])
        self.width, height = struct.unpack("<ii", self.data[18:26])
        self.height, self.is_upside_down = abs(height), height > 0
        self.bytes = struct.unpack("<H", self.data[28:30])[0] // 8
        self.row = (self.width * self.bytes + 3) // 4 * 4

    def at(self, x, y):
        y = self.height - 1 - y if self.is_upside_down else y
        place = self.start + y * self.row + x * self.bytes
        return tuple(self.data[place:place + 3])[::-1]


def difference(shot, wanted, scale, title):
    """How far the colours are apart on average, from 0 to 255, away from the icons and their names."""
    sum_, count = 0, 0
    for y in range(8, window.HEIGHT - 60, 12):
        for x in range(12, window.WIDTH - 12, 12):
            if any(abs(x - at[0]) < 90 and -80 < y - at[1] < 100 for at in (window.APP, window.APPLICATIONS)):
                continue
            seen = shot.at(int(x * scale), int((y + title) * scale))
            sum_ += sum(abs(a - b) for a, b in zip(seen, wanted.at(x, y))) / 3
            count += 1
    return sum_ / count


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    shot, wanted = Picture(sys.argv[1]), Picture(HERE / window.PICTURES[1])
    scale = shot.width / window.WIDTH
    if abs(scale - round(scale)) > .05:
        sys.exit(f"the window is {shot.width} pixels wide, not {window.WIDTH} points")
    apart, title = min((difference(shot, wanted, scale, title), title) for title in range(20, 61))
    if apart > 35:
        sys.exit(f"the picture is not behind the icons: the colours are {apart:.0f} of 255 apart")
    # The strokes of the names are thin, so the darkest places say in which colour they are written.
    for name, (x, y) in {"app": window.APP, "folder": window.APPLICATIONS}.items():
        dark = min(sum(shot.at(int(a * scale), int((b + title) * scale))) / 3
                   for a in range(x - 50, x + 50) for b in range(y + window.LABEL[0], y + window.LABEL[1] + 6))
        if dark > 70:
            sys.exit(f"the name below the {name} is not written in black, or not there: {dark:.0f}")
    print(f"The picture is there ({apart:.0f} of 255 apart, title of {title} points), and the names are black.")


if __name__ == "__main__":
    main()
