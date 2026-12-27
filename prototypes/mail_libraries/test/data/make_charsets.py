#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prints charsets.json for bin/compare.dart: each character of each character set of the web
standard, in the bytes that Python gives it."""
import json

NAMES = {
    "ibm866": "cp866", "macintosh": "mac-roman", "x-mac-cyrillic": "mac-cyrillic", "windows-874": "cp874", "koi8-r": "koi8-r",
    "koi8-u": "koi8-u", "gbk": "gbk", "gb18030": "gb18030", "big5": "big5", "euc-jp": "euc-jp", "iso-2022-jp": "iso2022-jp",
    "shift_jis": "cp932", "euc-kr": "cp949", "utf-16le": "utf-16-le", "utf-16be": "utf-16-be", "utf-8": "utf-8", "us-ascii": "ascii",
    **{f"iso-8859-{n}": f"iso8859-{n}" for n in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 14, 15, 16)},
    **{f"windows-{n}": f"cp{n}" for n in range(1250, 1259)}}


def characters(codec):
    for code in range(0x20, 0x10000):
        # Without controls, halves of characters and the private area.
        if 0x7f <= code < 0xa0 or 0xd800 <= code < 0xf900:
            continue
        try:
            data = chr(code).encode(codec)
            if data.decode(codec) == chr(code):
                yield data.hex(), chr(code)
        except UnicodeError:
            pass


print(json.dumps({name: list(characters(codec)) for name, codec in NAMES.items()}))
