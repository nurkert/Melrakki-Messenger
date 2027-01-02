#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Takes the files of a release, and nothing else, and writes their checksums.

Usage: release_files.py <folder> <channel> <version> [<folder with all packages>]

With the last one, the packages that belong to the release are moved from there. docs/releases/systems.yaml says for
which systems a release has files. The website reads versions, sizes and checksums by the ends of these names.
"""
import hashlib
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import PREVIEW_NOTES, ROOT, settings  # noqa: E402

SUMS = "SHA256SUMS"
ENDS = {"linux": ("amd64.deb", "arm64.deb"), "macos": ("macos.dmg",), "android": ("android.apk",)}


def systems_of(channel, version, text=None):
    """The systems for which this release has files."""
    if text is None:
        text = (ROOT / "docs/releases/systems.yaml").read_text(encoding="utf-8")
    name = f"{PREVIEW_NOTES if channel == 'preview' else ''}{version}"
    found = re.findall(rf"^{re.escape(name)}: (.+)$", text, re.M)
    if len(found) != 1:
        sys.exit(f"docs/releases/systems.yaml needs one line for {name}")
    systems = found[0].split()
    if not systems or len(set(systems)) != len(systems) or set(systems) - set(ENDS):
        sys.exit(f"{name} has other systems than {', '.join(ENDS)}")
    if channel == "stable" and "android" in systems:
        # Its data goes when it is removed, and nothing signed with another key can be installed over it.
        sys.exit("the real app has no .apk yet: each build still makes its own key, so nobody could ever update it. "
                 'See "Before the first .apk" in docs/RELEASE.md')
    return systems


def packages(package, version, systems):
    return [f"{package}_{version}_{end}" for system in systems for end in ENDS[system]]


def names(package, version, systems):
    return [*packages(package, version, systems), *(f"{package}_{version}_{end}" for end in ("source.tar.gz", "sbom.cdx.json"))]


def write_sums(folder, wanted):
    there = {path.name for path in folder.iterdir()} - {SUMS}
    if there != set(wanted):
        sys.exit(f"missing: {sorted(set(wanted) - there)}, not expected: {sorted(there - set(wanted))}")
    lines = []
    for name in sorted(wanted):
        if not (folder / name).stat().st_size:
            sys.exit(f"{name} is empty")
        with (folder / name).open("rb") as file:
            lines.append(f"{hashlib.file_digest(file, 'sha256').hexdigest()}  {name}\n")
    (folder / SUMS).write_text("".join(lines), encoding="utf-8")
    return lines


if __name__ == "__main__":
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    folder, channel, version = Path(sys.argv[1]), *sys.argv[2:4]
    package, systems = settings(channel)[0]["package"], systems_of(channel, version)
    for name in packages(package, version, systems) if len(sys.argv) == 5 else ():
        if not (Path(sys.argv[4]) / name).is_file():
            sys.exit(f"{name} was not built")
        shutil.move(Path(sys.argv[4]) / name, folder / name)
    print("".join(write_sums(folder, names(package, version, systems))), end="")
