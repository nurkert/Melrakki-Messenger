#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Looks into a finished build whether it is the app of one channel and holds nothing of another one.

Usage: check_channel.py <built app> --channel preview

It also looks whether the licences of the libraries inside are there, which they ask for.

The built app is a folder, such as a bundle for Linux or an .app, or an .apk. Files, keys, notices, windows
and links back from a sign-in are all named after the permanent IDs. So a build that holds only its own can
neither read nor change what belongs to the app beside it.
"""
import argparse
import gzip
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_brand import CHANNELS, settings  # noqa: E402

# Used in every app. The others are for parts that do not exist yet.
USED = ("app_id", "data_directory", "keychain_group", "redirect_scheme")
# On Linux the entry in the keyring is named after the app ID, and the browser comes back to a port of this
# computer. So the compiler leaves the other two out there.
USED_ON_LINUX = ("app_id", "data_directory")


def contents(build):
    if build.is_dir():
        for path in sorted(build.rglob("*")):
            if path.is_file() and not path.is_symlink():
                yield str(path.relative_to(build)), path.read_bytes()
    else:
        with zipfile.ZipFile(build) as package:
            for name in package.namelist():
                yield name, package.read(name)


def faults(files, channel, used=USED):
    """What is wrong with a build of [channel] that consists of [files] and needs the IDs [used]."""
    brand, ids = settings(channel)
    missing = {brand["name"], *(ids[key] for key in used)}
    foreign = set()
    for other in CHANNELS:
        if other != channel:
            other_brand, other_ids = settings(other)
            foreign |= {other_brand["name"], *(value for key, value in other_ids.items() if key != "status")}
    found = []
    for name, data in files:
        def holds(text):
            return text.encode() in data or text.encode("utf-16-le") in data
        missing -= {text for text in missing if holds(text)}
        # On Linux this library alone decides under which name the keys lie in the keyring of the system.
        if name.endswith("libflutter_secure_storage_linux_plugin.so") and not holds(ids["app_id"]):
            found.append(f"{name} does not name its entry in the keyring {ids['app_id']}")
        found += [f"{name} holds {text}, which belongs to another channel" for text in sorted(foreign) if holds(text)]
    return found + [f"{text} is nowhere in it" for text in sorted(missing)]


# One name out of each group of libraries that the app is linked with: our own, the database with its
# encryption, the vault, the crates of the Matrix encryption and of mail, and sound.
LICENSED = ("GNU AFFERO GENERAL PUBLIC LICENSE", "SQLCipher", "OpenSSL", "libsodium", "curve25519-dalek", "mail-parser", "aws-lc-sys", "opus", "Unicode CLDR")


def unlicensed(files):
    """Whose licence is missing among the notices that Flutter packs."""
    texts = [gzip.decompress(data).decode("utf-8") for name, data in files if name.endswith("NOTICES.Z")]
    if not texts:
        return ["there are no licences in it (NOTICES.Z)"]
    lines = {line.strip() for text in texts for line in text.splitlines()}
    return [f"the licence of {name} is not in it" for name in LICENSED if name not in lines]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("build", type=Path)
    parser.add_argument("--channel", choices=CHANNELS, required=True)
    args = parser.parse_args()
    if found := faults(contents(args.build), args.channel) + unlicensed(contents(args.build)):
        sys.exit(f"{args.build} is no clean build of the channel {args.channel}:\n  " + "\n  ".join(found))
    print(f"{args.build} is the app of the channel {args.channel} and holds nothing of another one.")


if __name__ == "__main__":
    main()
