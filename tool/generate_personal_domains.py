#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes the list of providers of personal mail, whose users have nothing to do with each other.

The list is that of the project freemail and is fetched only here, never by the app. Needs the network.
With --check, only compares.
"""
import hashlib
import re
import sys
import urllib.request
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent.parent / "packages/app_mail"
TARGET = PACKAGE / "lib/src/talks/personal_domains.g.dart"
LICENSE = PACKAGE / "LICENSE"  # Flutter puts it among the notices of the app.
# The newest state, of 3 July 2020, under the ISC licence. Path: SHA-256.
SOURCE = "https://raw.githubusercontent.com/willwhite/freemail/5d69d4e6f03564c9083e3b669228479ba7d520f6"
LIST = ("data/free.txt", "9e535d40c69477d353e755a62846ebefdc6c3b662871847535320e6fd28cb84a")
TERMS = ("LICENSE", "37652a2d240c0d1147458ac73e2ccdda74c9d2d6b375a6de8319467e3cbe6850")
# Missing there: newer providers, some in Europe, and those that hide an address.
OURS = """
    addy.io aleeas.com anonaddy.com anonaddy.me aol.de appleid.com bbox.fr bluewin.ch blueyonder.co.uk
    bredband.net btinternet.com club-internet.fr cock.li daum.net disroot.org docomo.ne.jp duck.com email.de
    ewetel.de ezweb.ne.jp fastweb.it gmx.ch gmx.eu hey.com hispeed.ch hotmail.at ik.me infomaniak.com
    kabelbw.de kabelmail.de live.ch magenta.de mail.de mailbox.org mailfence.com movistar.es mozmail.com
    netcologne.de neuf.fr ntlworld.com numericable.fr o2mail.de online.no passinbox.com passmail.net pm.me
    posteo.at posteo.ch posteo.de posteo.eu posteo.net posteo.org proton.me protonmail.ch proximus.be
    riseup.net sfr.fr shaw.ca simplelogin.co simplelogin.com skiff.com skynet.be slmail.me softbank.ne.jp
    startmail.com sunrise.ch sympatico.ca talktalk.net telefonica.net telenet.be telia.com telia.se
    telus.net tim.it tuta.com tuta.io tutamail.com tutanota.com tutanota.de unitybox.de unitymedia.de
    virginmedia.com vodafone.de vodafone.it vodafonemail.de yandex.by yandex.kz zohomail.com zohomail.eu
""".split()


def fetch(path, checksum):
    with urllib.request.urlopen(f"{SOURCE}/{path}", timeout=60) as answer:
        data = answer.read()
    if hashlib.sha256(data).hexdigest() != checksum:
        sys.exit(f"{path} has another checksum")
    return data.decode()


def render():
    # A few lines of it are none, such as "404: not found".
    domains = {d for d in fetch(*LIST).splitlines() + OURS if re.fullmatch(r"[a-z0-9-]+(\.[a-z0-9-]+)+", d)}
    code = f"""// SPDX-License-Identifier: AGPL-3.0-or-later
// Written by tool/generate_personal_domains.py. The list is that of the project
// freemail (ISC licence, see LICENSE in this package) with a few of our own.

/// Domains whose addresses belong to people who have nothing to do with each
/// other. One in each line.
const personalDomainLines = '''
{chr(10).join(sorted(domains))}
''';
"""
    return {TARGET: code, LICENSE: "freemail\n\n" + fetch(*TERMS).strip() + "\n"}


def main():
    changed = [p for p, text in render().items() if not p.exists() or p.read_text(encoding="utf-8") != text]
    if "--check" in sys.argv:
        for path in changed:
            print(f"{path.name} is not up to date")
        return 1 if changed else 0
    for path, text in render().items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
