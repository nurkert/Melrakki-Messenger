#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Breaks a good build in memory, once for each rule of check_native.py, and
sees that it is noticed. Nothing on the disk changes.

Usage: test_check_native.py <built app>, after check_native.py has passed it.
"""
import struct
import sys
import tempfile
from pathlib import Path

import check_native
from check_native import Build, check, check_answers

GOOD = "configure\n  $ ./configure --host=aarch64-apple-darwin23\n" + "".join(
    f"#define HAVE_{name} 1\n" for name in sorted(
        check_native.ANSWERS | check_native.ANSWERS_64 | check_native.ANSWERS_OF["darwin"]
        | check_native.ANSWERS_FOR["aarch64"]))


def main():
    build = Build(Path(sys.argv[1]).resolve())
    system, good = build.system, build.libraries
    apple = system in ("ios", "macos", "simulator")
    processors = set() if system != "macos" else {i.processor for i in check_native.images(good[0][2])}
    assert check(build, processors or None) == [], "the build has to be good"
    noticed = 0

    def broken(what, library, change, expected):
        """[change] gets the content of a library and gives another, or None for none."""
        nonlocal noticed
        build.libraries = []
        for place, name, data in good:
            data = change(data) if name == library else data
            if data is not None:
                build.libraries.append((place, name, data))
        assert [d for _, _, d in build.libraries] != [d for _, _, d in good], f"{what}: nothing was changed"
        faults = check(build, processors or None)
        assert any(expected in fault for fault in faults), f"{what} was not noticed: {faults}"
        noticed += 1

    def without(symbol, kind, expected):
        """As if libsodium did not have [symbol]. Not by its bytes: linkers let
        "sodium_mlock" and "mlock" share them."""
        real = check_native.images

        def changed(data):
            for image in (found := real(data)):
                if "sodium_malloc" in image.exports:
                    getattr(image, kind).difference_update({symbol, f"__{symbol}_chk"})
            return found
        check_native.images = changed
        broken(f"libsodium without {symbol}", "sodium", lambda data: data + b"\0", expected)
        check_native.images = real

    for symbol, means in check_native.SODIUM[system].items():
        without(symbol, "imports", means)
    without("sodium_malloc", "exports", "sodium_malloc is missing")
    broken("plain SQLite", "sqlcipher", lambda data: data.replace(b"cipher_version", b"cipher_versiom"), "plain SQLite")
    broken("a library that is missing", "vodozemac", lambda data: None, "vodozemac is missing")
    broken("half a library", "app_mail_native", lambda data: data[:len(data) // 2], "damaged")
    broken("an empty library", "voice", lambda data: b"", "damaged")
    if system in ("linux", "android"):
        broken("another library", "sodium", lambda data: data.replace(b"\0libc.so", b"\0libx.so"), "nobody expects")
    if system in ("ios", "macos"):
        broken("a path of the computer", "sodium", lambda data: data.replace(b"@rpath/", b"/home//"), "a place of the")
    if system == "linux":
        broken("another order of libraries", "program", lambda data: data.replace(b"\0libgcc_s.so.1", b"\0libgcc_x.so.1"), "libgcc_s.so.1 first")
        broken("a path of the computer", "voice", lambda data: data.replace(b"$ORIGIN", b"/build/"), "a place of the")
    if system == "android":
        real = check_native.elf

        def small(data):
            for image in real(data):
                image.pages = 4096
                yield image
        check_native.elf = small
        broken("pages of 4 KB", "sodium", lambda data: data + b"\0", "pages of 4 KB")
        check_native.elf = real

    def other_processor(data):
        """The same library, said to be for another processor."""
        data = bytearray(data)
        if data[:4] == b"\x7fELF":
            data[18] = 243
        elif data[:2] == b"MZ":
            struct.pack_into("<H", data, struct.unpack_from("<I", data, 0x3C)[0] + 4, 0xAA64)
        elif data[0] == 0xCA:
            struct.pack_into(">I", data, 8, 7)
            struct.pack_into("<I", data, struct.unpack_from(">I", data, 16)[0] + 4, 7)
        else:
            struct.pack_into("<I", data, 4, 0x01000007)
        return bytes(data)
    broken("a library for another processor", "voice", other_processor,
           {"android": "looks", "windows": "is for arm64", "linux": "missing for"}.get(system, "is not built for"))
    broken("SQLite within another library", "app_mail_native", lambda data: data + b"SQLite format 3\0", "plain SQLite")
    real = check_native.images

    def with_system_sqlite(data):
        for image in (found := real(data)):
            image.needs.append({"windows": "winsqlite3.dll"}.get(system, "/usr/lib/libsqlite3.dylib" if apple else
                                                                 "libsqlite3.so.0"))
        return found
    check_native.images = with_system_sqlite
    broken("the SQLite of the system", "voice", lambda data: data + b"\0", "the plain SQLite of the system")
    check_native.images = real
    if system != "simulator":
        build.libraries, build.is_debug = good, True
        assert "it is a debug build" in check(build, processors or None), "a debug build"
        build.is_debug = False

    build.libraries = [*good, ("libstranger.so", "stranger", good[0][2])]
    assert any("nobody expects this" in fault for fault in check(build, processors or None)), "a stranger"
    build.libraries = good
    if apple:
        build.since = (1, 0)
        assert any("the app promises 1.0" in fault for fault in check(build, processors or None)), "the lowest system"
    assert any("not built for riscv64" in fault or "missing for riscv64" in fault
               for fault in check(build, {"riscv64"})), "the processor"

    with tempfile.TemporaryDirectory() as work:
        log = Path(work) / "config.log"
        log.write_text(GOOD)
        assert check_answers(Path(work)) == ([], 1), "good answers"
        for answer in ("SYSCONF", "MLOCK", "MEMSET_S", "ARMCRYPTO", "TI_MODE"):
            log.write_text(GOOD.replace(f"#define HAVE_{answer} 1\n", ""))
            assert answer in "".join(check_answers(Path(work))[0]), answer
        log.write_text("")
        assert check_answers(Path(work))[0], "no answers at all"
    print(f"{system}: {noticed + 10 if apple else noticed + 9} broken builds were noticed")


if __name__ == "__main__":
    main()
