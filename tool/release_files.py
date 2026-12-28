#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Looks whether a folder holds exactly the files of a release, and writes their checksums.

Usage: release_files.py <folder> <channel> <version>

The website reads versions, sizes and checksums from the release by the ends of these names.
"""
import hashlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import settings  # noqa: E402

SUMS = "SHA256SUMS"


def names(package, version):
    return [f"{package}_{version}_{end}" for end in
            ("amd64.deb", "arm64.deb", "macos.dmg", "android.apk", "source.tar.gz", "sbom.cdx.json")]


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
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    print("".join(write_sums(Path(sys.argv[1]), names(settings(sys.argv[2])[0]["package"], sys.argv[3]))), end="")
