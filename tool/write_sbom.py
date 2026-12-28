#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Lists what a release is made of, as an SBOM in the format CycloneDX 1.6 (JSON).

Usage: write_sbom.py <output file> [--channel preview]

Run after "flutter pub get". It holds the Dart packages that the app uses, without those only for tests, all
crates in the lists of the Rust libraries, the sources of the sound libraries, the libraries for the database
and the vault that come inside Dart packages, and Flutter. Versions and
checksums are those that the builds are held to. Not in it: what the build tools of Android bring themselves,
and libraries of the systems, which the Linux package names as its dependencies.
"""
import argparse
import datetime
import json
import re
import subprocess
import sys
import tomllib
from pathlib import Path
from urllib.parse import quote, unquote, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import CHANNELS, ROOT, settings  # noqa: E402


def component(kind, name, version, checksum=None, **more):
    found = {"type": "library", "name": name, "version": version, "purl": f"pkg:{kind}/{quote(name)}@{quote(version)}", **more}
    if checksum:
        found["hashes"] = [{"alg": "SHA-256", "content": checksum}]
    return found


def dart_packages(listed, lock):
    """All that the app uses. [listed] is the answer of "dart pub deps --json", [lock] the text of pubspec.lock."""
    checksums = dict(re.findall(r'^  (\w+):\n(?:    .*\n)*?      sha256: "?([0-9a-f]{64})', lock, re.M))
    known = {package["name"]: package for package in listed["packages"]}
    seen, open_ = {"app"}, ["app"]
    while open_:
        package = known[open_.pop()]
        for name in package["directDependencies"] if package["source"] == "root" else package["dependencies"]:
            if name not in seen:
                seen.add(name)
                open_.append(name)
    for name in sorted(seen):
        package = known[name]
        if package["source"] == "hosted":
            if name not in checksums:
                sys.exit(f"pubspec.lock has no checksum of {name}")
            yield component("pub", name, package["version"], checksums[name])
        elif package["source"] == "path":
            yield component("pub", name, package["version"], description="Changed copy, see third_party/README.md")


def crates(lock):
    for package in tomllib.loads(lock)["package"]:
        if "source" in package:  # the others are our own
            yield component("cargo", package["name"], package["version"], package.get("checksum"))


def sound_libraries(hook):
    names = dict(re.findall(r"const (\w+) = '([^']+)';", hook))
    for folder, checksum in re.findall(r"folder: (\w+),\s*addresses: \[.*?\],\s*checksum:\s*'([0-9a-f]{64})'", hook, re.S):
        library, _, version = re.sub(r"\$(\w+)", lambda m: names[m[1]], names[folder]).partition("-")
        yield component("generic", library, version, checksum, description="The checksum is of the unpacked .tar")


# What package:sqlite3 brings as finished libraries. It does not say their versions; they were read in the files
# with "strings". On Apple systems SQLCipher uses the encryption of the system instead of OpenSSL.
SQLITE3 = "3.9.3"
IN_SQLITE3 = (("sqlcipher", "4.21.0", "Inside package:sqlite3"),
              ("openssl", "4.1.1", "Inside SQLCipher, on Linux and Android"))


def bundled(dart, sodium_constants):
    """The libraries inside Dart packages, which nobody would find by the names of those."""
    has = {part["name"]: part["version"] for part in dart}
    if has.get("sqlite3") != SQLITE3:
        sys.exit(f"sqlite3 is {has.get('sqlite3')} now: look which SQLCipher and OpenSSL it brings and change IN_SQLITE3")
    for name, version, text in IN_SQLITE3:
        yield component("generic", name, version, description=text)
    if not (found := re.search(r"ffi: '([\d.]+)'", sodium_constants)):
        sys.exit("package:sodium writes its version of libsodium down in another way now: look at bundled()")
    yield component("generic", "libsodium", found[1], description="Built from the sources inside package:sodium")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output", type=Path)
    parser.add_argument("--channel", choices=CHANNELS, default="stable")
    args = parser.parse_args()
    brand, _ = settings(args.channel)

    def said(*command):
        return subprocess.run(command, cwd=ROOT / "app", check=True, capture_output=True, text=True).stdout.strip()

    listed = json.loads(said("dart", "pub", "deps", "--json"))
    parts = list(dart_packages(listed, (ROOT / "pubspec.lock").read_text(encoding="utf-8")))
    config = json.loads((ROOT / ".dart_tool/package_config.json").read_text(encoding="utf-8"))
    roots = {p["name"]: Path(unquote(urlparse(p["rootUri"]).path)) for p in config["packages"]}
    parts += bundled(parts, (roots["sodium"] / "lib/src/hooks/constants.dart").read_text(encoding="utf-8"))
    locks = [roots["flutter_vodozemac"] / "rust/Cargo.lock", *sorted(ROOT.glob("packages/*/native/Cargo.lock"))]
    for lock in locks:
        parts += crates(lock.read_text(encoding="utf-8"))
    sounds = list(sound_libraries((ROOT / "packages/app_player/hook/build.dart").read_text(encoding="utf-8")))
    if not sounds:
        sys.exit("the sound libraries are written down in another way now: look at sound_libraries()")
    parts += sounds
    action = (ROOT / ".github/actions/flutter/action.yml").read_text(encoding="utf-8")
    parts.append(component("github/flutter", "flutter", re.search(r"--branch (\S+)", action)[1],
                           description=f"Commit {re.search(r'FLUTTER_COMMIT: (\w{40})', action)[1]}"))
    version = re.search(r"^version: ([^+\s]+)", (ROOT / "app/pubspec.yaml").read_text(), re.M)[1]
    time = datetime.datetime.fromtimestamp(int(said("git", "log", "-1", "--format=%ct")), datetime.timezone.utc)
    unique = {part["purl"]: part for part in parts}
    args.output.write_text(json.dumps({
        "bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
        "metadata": {"timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ"), "component": {
            "type": "application", "name": brand["name"], "version": version,
            "licenses": [{"license": {"id": "AGPL-3.0-or-later"}}],
            "externalReferences": [{"type": "vcs", "url": brand["repository"], "comment": said("git", "rev-parse", "HEAD")}]}},
        "components": [unique[purl] for purl in sorted(unique)]}, indent=1) + "\n", encoding="utf-8")
    print(f"{len(unique)} parts in {args.output}")


if __name__ == "__main__":
    main()
