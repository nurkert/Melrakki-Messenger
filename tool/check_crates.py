#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Looks at every crate that our own Rust libraries are built from.

Fails if a locked version was published less than 14 days ago or was taken back,
if its licence does not fit the AGPL-3.0, if it does not come from crates.io, or
if one of our own Cargo.toml files asks for anything but one exact version. Known
weaknesses are looked up by osv-scanner beside it. Needs the network.

The licences go into the LICENSE of each package, from where the app shows them.
Fails if that is not what the crates say; --write puts it right.
"""
import datetime
import hashlib
import io
import json
import pathlib
import re
import sys
import tarfile
import time
import tomllib
import urllib.error
import urllib.request

DAYS = 14
ALLOWED = {}  # "crate 1.2.3": "advisory or reason"
# Each can be used in a program under the AGPL-3.0-or-later.
LICENCES = {"MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib", "Unicode-3.0", "Unlicense", "0BSD",
            "CC0-1.0", "BSL-1.0", "MPL-2.0"}

ROOT = pathlib.Path(__file__).resolve().parent.parent
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"


def fits(licence):
    """Of "A OR B" one is enough, of "A AND B" both have to fit. "A WITH B" is a licence of its own."""
    licence = re.sub(r"(\S+) WITH (\S+)", r"\1-WITH-\2", licence)
    words = licence.replace("/", " OR ").replace("(", " ( ").replace(")", " ) ").split()
    terms = " ".join({"OR": "or", "AND": "and", "(": "(", ")": ")"}.get(word, str(word in LICENCES)) for word in words)
    return bool(words) and re.fullmatch(r"(True|False|or|and|[() ])+", terms) is not None and eval(terms)


def published(name, version):
    request = urllib.request.Request(f"https://crates.io/api/v1/crates/{name}/{version}",
                                     headers={"User-Agent": "dependency-age-check"})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)["version"]


def licence_of(crate):
    """The texts in the archive of a crate. Where MIT can be chosen, it is."""
    label = f"{crate['name']}-{crate['version']}"
    url = f"https://static.crates.io/crates/{crate['name']}/{label}.crate"
    with urllib.request.urlopen(url, timeout=60) as answer:
        archive = answer.read()
    if hashlib.sha256(archive).hexdigest() != crate["checksum"]:
        sys.exit(f"{label}: the archive has another checksum")
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        texts = {member.name.partition("/")[2]: tar.extractfile(member).read().decode("utf-8") for member in tar
                 if member.isfile() and re.fullmatch(r"[^/]+/(LICEN[CS]E|COPYING|COPYRIGHT|NOTICE)[^/]*", member.name, re.I)
                 or re.fullmatch(r"[^/]+/LICENSES/[^/]+\.txt", member.name)}
        texts = texts or licence_beside(tar, label)
    if any("MIT" in name.upper() for name in texts):
        texts = {name: text for name, text in texts.items() if "APACHE" not in name.upper()}
    return ["\n".join(line.rstrip() for line in text.strip().splitlines()) for _, text in sorted(texts.items())]


def licence_beside(tar, label):
    """For a crate whose archive has no text of its licence. That is in its repository, and the archive, whose
    checksum is right, says in which commit."""
    files = {member.name.partition("/")[2]: member for member in tar if member.isfile()}
    # r-efi has the terms among its authors.
    if "AUTHORS" in files and "-MIT:" in (text := tar.extractfile(files["AUTHORS"]).read().decode("utf-8")):
        return {"AUTHORS": text}
    commit = json.load(tar.extractfile(files[".cargo_vcs_info.json"]))["git"]["sha1"]
    manifest = tomllib.loads(tar.extractfile(files["Cargo.toml"]).read().decode("utf-8"))
    place = re.fullmatch(r"https://github\.com/([\w.-]+/[\w.-]+?)(?:\.git)?/?", manifest["package"]["repository"])
    if not place or not re.fullmatch(r"[0-9a-f]{40}", commit):
        return {}
    for name in ("LICENSE-MIT", "license-mit", "LICENSE"):
        try:
            url = f"https://raw.githubusercontent.com/{place[1]}/{commit}/{name}"
            with urllib.request.urlopen(url, timeout=60) as answer:
                return {name: answer.read().decode("utf-8")}
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
    print(f"{label}: no licence found in its repository")
    return {}


def licences(crates):
    """As Flutter wants it: names, an empty line, the text, and a line of dashes."""
    named = {}
    for crate in crates:
        texts = licence_of(crate)
        if not texts:
            sys.exit(f"{crate['name']} has no text of its licence")
        for text in texts:
            named.setdefault(text, []).append(crate["name"])
    return f"\n{'-' * 80}\n".join("\n".join(names) + f"\n\n{text}\n" for text, names in named.items())


def loose(data):
    """What a Cargo.toml of ours asks for in another way than one exact version from crates.io."""
    for kind in ("patch", "replace", "workspace"):
        if kind in data:
            yield f"[{kind}] can bring in other crates than those that are looked at here"
    for table in [data, *data.get("target", {}).values()]:
        for kind in ("dependencies", "dev-dependencies", "build-dependencies"):
            for name, wanted in table.get(kind, {}).items():
                wanted = {"version": wanted} if isinstance(wanted, str) else wanted
                if not re.fullmatch(r"=\d+\.\d+\.\d+\S*", wanted.get("version", "")):
                    yield f"{name} is not held at one version"
                if wanted.keys() & {"path", "git", "registry", "registry-index"}:
                    yield f"{name} does not come from crates.io"


def main():
    problems, count = [], 0
    limit = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=DAYS)
    locks = sorted((ROOT / "packages").glob("*/native/Cargo.lock"))
    if not locks:
        sys.exit("no Cargo.lock found")
    rust = re.search(r"^VERSION=(\S+)$", (ROOT / "tool/use_rust.sh").read_text(), re.M)[1]
    for lock in locks:
        manifest = tomllib.loads(lock.with_name("Cargo.toml").read_text(encoding="utf-8"))
        problems += [f"{lock.parent.relative_to(ROOT)}/Cargo.toml: {problem}" for problem in loose(manifest)]
        if f'"{rust}"' not in lock.with_name("rust-toolchain.toml").read_text():
            problems.append(f"{lock.parent.relative_to(ROOT)} uses another Rust than tool/use_rust.sh")
        crates = [one for one in tomllib.loads(lock.read_text(encoding="utf-8"))["package"]
                  if (one["name"], "source" in one) != (manifest["package"]["name"], False)]
        elsewhere = [one for one in crates if one.get("source") != REGISTRY or "checksum" not in one]
        if elsewhere:
            problems += [f"{one['name']} {one['version']} does not come from crates.io" for one in elsewhere]
            continue
        shown = lock.parent.parent / "LICENSE"
        texts = licences(crates)
        if "--write" in sys.argv:
            shown.write_text(texts, encoding="utf-8")
        elif not shown.exists() or shown.read_text(encoding="utf-8") != texts:
            problems.append(f"{shown.relative_to(ROOT)} is not what the crates say: run this with --write")
        for crate in crates:
            label = f"{crate['name']} {crate['version']}"
            count += 1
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
