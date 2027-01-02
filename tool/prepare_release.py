#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Makes this checkout the one that a release is built from: version, name and IDs follow from the tag.

Usage: prepare_release.py v0.0.1
       prepare_release.py --newest     prints the tag of the newest release that has notes and can be built

A tag v<version> is the real app, whatever its number, and refuses while the permanent IDs are provisional.
A tag preview-v<version> is an early preview, an app of its own beside the real one. Prints "key=value"
lines for the steps after it.
The changed files are never committed: whoever builds from the source of a tag runs this as well.
"""
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import PREVIEW_NOTES, ROOT, settings  # noqa: E402
from release_files import systems_of  # noqa: E402


def release_of(tag):
    """The channel, the version and a number that grows with it, which Android and Apple ask for."""
    match = re.fullmatch(r"(preview-)?v(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})", tag)
    if not match or tag.endswith("v0.0.0"):
        sys.exit(f"{tag!r} is not a tag such as v0.0.1 or preview-v0.0.1")
    major, minor, patch = (int(part) for part in match.groups()[1:])
    return "preview" if match[1] else "stable", f"{major}.{minor}.{patch}", major * 1_000_000 + minor * 1_000 + patch


def newest(names, is_final):
    """The tag that a pull request tries: the real app, or a preview as long as its permanent IDs are provisional."""
    tags = [f"{PREVIEW_NOTES}v{name.removeprefix(PREVIEW_NOTES)}" if name.startswith(PREVIEW_NOTES) else f"v{name}" for name in names]
    possible = [tag for tag in tags if (release_of(tag)[0] == "stable") == is_final]
    if not possible:
        sys.exit("docs/releases has no notes of a release that can be built now")
    return max(possible, key=lambda tag: release_of(tag)[2])


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if sys.argv[1] == "--newest":
        names = [path.stem for path in (ROOT / "docs/releases").glob("*.md")]
        return print(newest(names, settings("stable")[1]["status"] == "final"))
    channel, version, number = release_of(sys.argv[1])
    # Before anything is written.
    systems = systems_of(channel, version)
    pubspec = ROOT / "app/pubspec.yaml"
    before = pubspec.read_text(encoding="utf-8")
    after, count = re.subn(r"^version: .*$", f"version: {version}+{number}", before, flags=re.M)
    if count != 1:
        sys.exit("app/pubspec.yaml has no version, or more than one")
    # First, because the app may be told its version by the generated files.
    pubspec.write_text(after, encoding="utf-8")
    done = subprocess.run([sys.executable, str(ROOT / "tool/generate_brand.py"), "--release", "--channel", channel])
    if done.returncode:
        pubspec.write_text(before, encoding="utf-8")
        sys.exit(done.returncode)
    brand, ids = settings(channel)
    for key, value in {"channel": channel, "version": version, "name": brand["name"], "package": brand["package"],
                       "app_id": ids["app_id"], "data_directory": ids["data_directory"],
                       "notes": f"docs/releases/{PREVIEW_NOTES if channel == 'preview' else ''}{version}.md",
                       "systems": " ".join(systems)}.items():
        print(f"{key}={value}")


if __name__ == "__main__":
    main()
