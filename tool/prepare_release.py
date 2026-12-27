#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Makes this checkout the one that a release is built from: version, name and IDs follow from the tag.

Usage: prepare_release.py v0.0.1

Versions 0.0.x are early previews, an app of its own beside the real one. All others are the real app,
which refuses while its permanent IDs are provisional. Prints "key=value" lines for the steps after it.
The changed files are never committed: whoever builds from the source of a tag runs this as well.
"""
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import ROOT, settings  # noqa: E402


def release_of(tag):
    """The channel, the version and a number that grows with it, which Android and Apple ask for."""
    match = re.fullmatch(r"v(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})", tag)
    if not match or tag == "v0.0.0":
        sys.exit(f"{tag!r} is not a tag such as v0.0.1")
    major, minor, patch = (int(part) for part in match.groups())
    return "stable" if major or minor else "preview", tag[1:], major * 1_000_000 + minor * 1_000 + patch


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    channel, version, number = release_of(sys.argv[1])
    subprocess.run([sys.executable, str(ROOT / "tool/generate_brand.py"), "--release", "--channel", channel], check=True)
    pubspec = ROOT / "app/pubspec.yaml"
    text, count = re.subn(r"^version: .*$", f"version: {version}+{number}", pubspec.read_text(encoding="utf-8"), flags=re.M)
    if count != 1:
        sys.exit("app/pubspec.yaml has no version, or more than one")
    pubspec.write_text(text, encoding="utf-8")
    brand, ids = settings(channel)
    for key, value in {"channel": channel, "version": version, "name": brand["name"], "package": brand["package"],
                       "app_id": ids["app_id"], "data_directory": ids["data_directory"]}.items():
        print(f"{key}={value}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as failed:
        sys.exit(failed.returncode)
