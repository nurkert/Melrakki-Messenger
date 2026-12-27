#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Looks at every crate that our own Rust libraries are built from.

Fails if a locked version was published less than 14 days ago or was taken back,
if its licence does not fit the AGPL-3.0, if it does not come from crates.io, or
if one of our own Cargo.toml files asks for anything but one exact version. Known
weaknesses are looked up by osv-scanner beside it. Needs the network.
"""
import datetime
import json
import pathlib
import re
import sys
import time
import tomllib
import urllib.request

DAYS = 14
ALLOWED = {}  # "crate 1.2.3": "advisory or reason"
# Each can be used in a program under the AGPL-3.0-or-later.
LICENCES = {"MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib", "Unicode-3.0", "Unlicense", "0BSD",
            "CC0-1.0", "BSL-1.0", "MPL-2.0"}

ROOT = pathlib.Path(__file__).resolve().parent.parent
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"


def fits(licence):
    """Of "A OR B" one is enough, of "A AND B" both have to fit."""
    words = licence.replace("/", " OR ").replace("(", " ( ").replace(")", " ) ").split()
    terms = " ".join({"OR": "or", "AND": "and", "(": "(", ")": ")"}.get(word, str(word in LICENCES)) for word in words)
    return bool(words) and re.fullmatch(r"(True|False|or|and|[() ])+", terms) is not None and eval(terms)


def published(name, version):
    request = urllib.request.Request(f"https://crates.io/api/v1/crates/{name}/{version}",
                                     headers={"User-Agent": "dependency-age-check"})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)["version"]


def loose(manifest):
    """The dependencies of ours that are not held at one version."""
    data = tomllib.loads(manifest.read_text(encoding="utf-8"))
    for kind in ("dependencies", "dev-dependencies", "build-dependencies"):
        for name, wanted in data.get(kind, {}).items():
            version = wanted if isinstance(wanted, str) else wanted.get("version", "")
            if not re.fullmatch(r"=\d+\.\d+\.\d+\S*", version):
                yield f"{manifest.relative_to(ROOT)}: {name} is not held at one version"


def main():
    problems, count = [], 0
    limit = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=DAYS)
    locks = sorted((ROOT / "packages").glob("*/native/Cargo.lock"))
    if not locks:
        sys.exit("no Cargo.lock found")
    for lock in locks:
        problems += loose(lock.with_name("Cargo.toml"))
        for crate in tomllib.loads(lock.read_text(encoding="utf-8"))["package"]:
            label = f"{crate['name']} {crate['version']}"
            if "source" not in crate:
                continue  # Our own.
            count += 1
            if crate["source"] != REGISTRY or "checksum" not in crate:
                problems.append(f"{label} does not come from crates.io")
                continue
            facts = published(crate["name"], crate["version"])
            time.sleep(0.2)  # crates.io asks for at most a few questions a second.
            date = datetime.datetime.fromisoformat(facts["created_at"].replace("Z", "+00:00"))
            if date > limit and label not in ALLOWED:
                problems.append(f"{label} is younger than {DAYS} days")
            if facts["yanked"]:
                problems.append(f"{label} was taken back")
            if not fits(facts["license"] or ""):
                problems.append(f"{label} has the licence {facts['license']}")
    print(*problems, sep="\n", end="\n" if problems else "")
    print(f"{count} crates checked.")
    sys.exit(bool(problems))


if __name__ == "__main__":
    main()
