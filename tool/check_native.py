#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Looks into the native libraries of a finished build, before a person gets it.

A build can say "success" and still hold a library that ends the app: the script
"configure" of libsodium asks the computer small questions, takes every answer
that fails for a "no", and goes on. On a full disk all of them fail.

Usage: check_native.py <built app> [--processors arm64,x86_64] [--keep] [--answers <folder>]

The built app is an .app for a phone or a Mac, an .apk, the bundle folder or the
.deb of Linux, or the folder with the .exe. It runs on every system, whatever
the app was built for, and needs nothing but Python.

After a fault in an app of this checkout, what the build hooks have kept is
deleted, so that the next build cannot take it again. --keep leaves it.
"""
import argparse
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# What every build needs, by its short name, and functions that each must offer.
# One is enough to see that it is the right library and not an empty one.
NEEDED = {
    "sodium": ["sodium_init", "sodium_malloc", "sodium_free", "sodium_mprotect_noaccess", "randombytes_buf",
               "crypto_pwhash", "crypto_aead_xchacha20poly1305_ietf_encrypt",
               "crypto_aead_xchacha20poly1305_ietf_decrypt"],
    "sqlcipher": ["sqlite3_open_v2", "sqlite3_prepare_v2", "sqlite3_step", "sqlite3_close_v2"],
    "vodozemac": ["frb_get_rust_content_hash", "frb_pde_ffi_dispatcher_sync"],
    "app_mail_native": ["app_mail_ask", "app_mail_new", "app_mail_give_back"],
    "voice": ["op_open_memory", "op_read_stereo", "ope_encoder_create_pull", "ope_encoder_get_page"],
    "re2_shim": [],
    "flutter": [],
    "app": [],
}
# Other libraries that belong to a build. Anything else is a fault until
# somebody has looked at it and written it down here.
ALSO = {
    "ios": {"objective_c"},
    "macos": {"objective_c"},
    "linux": {"app_player_plugin", "app_web_engine", "app_web_plugin", "file_selector_linux_plugin",
              "flutter_secure_storage_linux_plugin", "pasteboard_plugin", "record_linux_plugin", "url_launcher_linux_plugin"},
    "windows": {"file_selector_windows_plugin", "flutter_secure_storage_windows_plugin", "pasteboard_plugin",
                "record_windows_plugin", "share_plus_plugin", "url_launcher_windows_plugin"},
    "android": {"dartjni", "datastore_shared_counter"},
}
# The same library has other names on other systems.
SHORT = {"vodozemac_bindings_dart": "vodozemac", "flutter_vodozemac": "vodozemac", "flutter_linux_gtk": "flutter",
         "flutter_windows": "flutter", "fluttermacos": "flutter"}

PROCESSORS = {"ios": {"arm64"}, "simulator": {"arm64"}, "macos": {"arm64", "x86_64"},
              "android": {"arm64", "arm", "x86_64"}, "linux": set(), "windows": {"x86_64"}}

# What libsodium must ask of the system, seen in the library itself. Each line
# is a "yes" of configure that decides about safety: without "sysconf" it takes
# a page of memory for 64 KB and ends the app; without the others it goes on in
# silence, with keys that can be read, written to the disk or left behind.
MEMORY = {
    "sysconf": "it does not ask how large a page of memory is, and would end the app",
    "mprotect": "keys in memory are not protected",
    "mlock": "keys in memory can be written to the disk",
    "mmap": "it takes memory for keys from the common heap",
    "raise": "it does not end the app after it was used wrongly",
    "pthread_mutex_lock": "two threads can use it at once",
    "__stack_chk_fail": "it was built without protection of the stack",
}
RANDOM = "it does not take random numbers from the system"
WIPE = "keys may stay in memory after use"
SODIUM = {
    "ios": MEMORY | {"arc4random_buf": RANDOM, "memset_s": WIPE},
    "macos": MEMORY | {"arc4random_buf": RANDOM, "memset_s": WIPE},
    "linux": MEMORY | {"getrandom": RANDOM, "explicit_bzero": WIPE, "madvise": "keys would be in a crash report"},
    # getrandom and explicit_bzero came after our lowest version of Android. It
    # asks the kernel itself, and wipes with a function that no compiler leaves out.
    "android": MEMORY | {"syscall": RANDOM, "madvise": "keys would be in a crash report"},
    "windows": {"VirtualAlloc": MEMORY["mmap"], "VirtualProtect": MEMORY["mprotect"],
                "VirtualLock": MEMORY["mlock"], "GetSystemInfo": MEMORY["sysconf"]},
}
SODIUM["simulator"] = SODIUM["ios"]

# The answers of configure themselves, where its folder is still there. More
# than the library can show, also what only makes it slower.
ANSWERS = {"SYSCONF", "MPROTECT", "MLOCK", "MMAP", "MADVISE", "RAISE", "POSIX_MEMALIGN", "PTHREAD", "GETPID",
           "NANOSLEEP", "CLOCK_GETTIME", "SYS_MMAN_H", "SYS_PARAM_H", "ATOMIC_OPS", "C_VARARRAYS", "INLINE_ASM",
           "WEAK_SYMBOLS"}
ANSWERS_64 = {"TI_MODE"}
ANSWERS_OF = {"darwin": {"ARC4RANDOM", "ARC4RANDOM_BUF", "MEMSET_S"},
              "gnu": {"GETRANDOM", "GETENTROPY", "EXPLICIT_BZERO", "SYS_RANDOM_H", "GETAUXVAL"},
              "android": {"SYS_RANDOM_H", "GETAUXVAL"}}
ANSWERS_FOR = {"aarch64": {"ARMCRYPTO"}, "x86_64": {"AVX2INTRIN_H", "WMMINTRIN_H", "TMMINTRIN_H", "CPUID"}}

# The folder of a package for Android and the processor whose libraries are in it.
ANDROID_FOLDERS = {"arm64-v8a": "arm64", "armeabi-v7a": "arm", "x86_64": "x86_64", "x86": "x86"}
ANDROID_SINCE = 24  # flutter.minSdkVersion
# Ubuntu 24.04, the oldest system that packaging/linux/test_deb.sh installs it on.
LINUX_SINCE = {"GLIBC": (2, 39), "GLIBCXX": (3, 4, 33), "CXXABI": (1, 3, 15)}

APPLE_PATHS = ("/usr/lib/", "/System/Library/", "@rpath/", "@executable_path", "@loader_path")
# In Flutter's own library for the Mac, as Google builds it.
FLUTTER_PATHS = {"/usr/local/lib/."}
C_LIBRARIES = {
    "linux": r"lib(c|m|dl|gcc_s|stdc\+\+|pthread)\.so\.\d+|ld-linux-.*",
    "android": r"lib(c|m|dl|log|android|c\+\+_shared|EGL|GLESv2|jnigraphics)\.so",
    "windows": r"(kernel32|advapi32|bcrypt|bcryptprimitives|ntdll|user32|ws2_32|userenv|crypt32|vcruntime140(_1)?"
               r"|msvcp140|ucrtbase|api-ms-win-.*)\.dll",
}
# SQLite of the system, and what only a debug build of Windows needs.
PLAIN_SQLITE = r"(.*/)?(lib|win)?sqlite3?\.(so|dylib|dll)(\.\d+)*"
DEBUG_NEEDS = r"(vcruntime\d+(_1)?|msvcp\d+(_\d)?|ucrtbase)d\.dll"


class Broken(Exception):
    pass


class Image:
    """One library for one processor."""

    def __init__(self, processor):
        self.processor = processor
        self.system = None
        self.imports, self.exports = set(), set()
        self.needs, self.paths = [], []
        self.since = None
        self.versions = {}
        self.pages = None


def text(data, at):
    return data[at:data.index(b"\0", at)].decode("utf-8", "replace")


def mach_o(data):
    magic, = struct.unpack_from(">I", data)
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count, = struct.unpack_from(">I", data, 4)
        form = ">IIIII" if magic == 0xCAFEBABE else ">IIQQII"
        for i in range(count):
            part = struct.unpack_from(form, data, 8 + i * struct.calcsize(form))
            yield from mach_o(data[part[2]:part[2] + part[3]])
        return
    if struct.unpack_from("<I", data)[0] != 0xFEEDFACF:
        raise Broken("it is no library")
    cpu, = struct.unpack_from("<I", data, 4)
    image = Image({0x0100000C: "arm64", 0x01000007: "x86_64"}.get(cpu, hex(cpu)))
    at = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, size = struct.unpack_from("<II", data, at)
        if command in (0xC, 0x80000018, 0x8000001F, 0x20):
            image.needs.append(text(data, at + struct.unpack_from("<I", data, at + 8)[0]))
        elif command in (0xD, 0x8000001C):
            image.paths.append(text(data, at + struct.unpack_from("<I", data, at + 8)[0]))
        elif command == 0x32:
            system, since = struct.unpack_from("<II", data, at + 8)
            image.system = {1: "macos", 2: "ios", 7: "simulator"}.get(system, str(system))
            image.since = (since >> 16, since >> 8 & 255)
        elif command in (0x24, 0x25):
            since, = struct.unpack_from("<I", data, at + 8)
            image.system = "macos" if command == 0x24 else "ios"
            image.since = (since >> 16, since >> 8 & 255)
        elif command == 2:
            symbols, count, strings, _ = struct.unpack_from("<IIII", data, at + 8)
            for i in range(count):
                name, kind = struct.unpack_from("<IB", data, symbols + i * 16)
                if kind & 0xE0 or not kind & 1:
                    continue
                word = text(data, strings + name).removeprefix("_")
                (image.exports if kind & 0x0E else image.imports).add(word)
        at += size
    yield image


def elf(data):
    wide = data[4] == 2
    machine, = struct.unpack_from("<H", data, 18)
    image = Image({183: "arm64", 40: "arm", 62: "x86_64", 3: "x86", 243: "riscv64"}.get(machine, str(machine)))
    if wide:
        programs, sections = struct.unpack_from("<QQ", data, 32)
        program_size, program_count, section_size, section_count = struct.unpack_from("<HHHH", data, 54)
    else:
        programs, sections = struct.unpack_from("<II", data, 28)
        program_size, program_count, section_size, section_count = struct.unpack_from("<HHHH", data, 42)
    pages = [struct.unpack_from("<Q", data, at + 48)[0] if wide else struct.unpack_from("<I", data, at + 28)[0]
             for at in range(programs, programs + program_size * program_count, program_size)
             if struct.unpack_from("<I", data, at)[0] == 1]
    image.pages = min(pages, default=0)

    def section(i):
        at = sections + i * section_size
        kind, = struct.unpack_from("<I", data, at + 4)
        if wide:
            start, size, link = struct.unpack_from("<QQI", data, at + 24)
        else:
            start, size, link = struct.unpack_from("<III", data, at + 16)
        return kind, start, size, link

    for i in range(section_count):
        kind, start, size, link = section(i)
        strings = section(link)[1] if link else 0
        if kind == 11:
            for at in range(start, start + size, 24 if wide else 16):
                name, = struct.unpack_from("<I", data, at)
                info, home = struct.unpack_from("<BxH", data, at + (4 if wide else 12))
                if name and info >> 4:
                    (image.exports if home else image.imports).add(text(data, strings + name))
        elif kind == 6:
            step, form = (16, "<QQ") if wide else (8, "<II")
            for at in range(start, start + size, step):
                tag, value = struct.unpack_from(form, data, at)
                if tag == 0:
                    break
                if tag == 1:
                    image.needs.append(text(data, strings + value))
                elif tag in (15, 29):
                    image.paths += text(data, strings + value).split(":")
        elif kind == 7 and data[start + 12:start + 19] == b"Android":
            image.system, image.since = "android", (struct.unpack_from("<I", data, start + 20)[0],)
        elif kind == 0x6FFFFFFE:
            at = start
            while True:
                _, count, _, first, following = struct.unpack_from("<HHIII", data, at)
                part = at + first
                for _ in range(count):
                    name, after = struct.unpack_from("<II", data, part + 8)
                    family, _, number = text(data, strings + name).partition("_")
                    if re.fullmatch(r"[\d.]+", number):
                        version = tuple(int(n) for n in number.split("."))
                        image.versions[family] = max(version, image.versions.get(family, ()))
                    part += after
                if not following:
                    break
                at += following
    yield image


def pe(data):
    at, = struct.unpack_from("<I", data, 0x3C)
    if data[at:at + 4] != b"PE\0\0":
        raise Broken("it is no library")
    machine, count = struct.unpack_from("<HH", data, at + 4)
    options, = struct.unpack_from("<H", data, at + 20)
    image = Image({0x8664: "x86_64", 0xAA64: "arm64"}.get(machine, hex(machine)))
    image.system = "windows"
    head = at + 24
    if struct.unpack_from("<H", data, head)[0] != 0x20B:
        raise Broken("it is for 32 bits")
    tables = head + 112
    sections = [struct.unpack_from("<IIII", data, head + options + i * 40 + 8) for i in range(count)]

    def place(address):
        for size, start, raw_size, raw in sections:
            if start <= address < start + max(size, raw_size):
                return address - start + raw
        raise Broken("it is damaged")

    exports, _, imports, _ = struct.unpack_from("<IIII", data, tables)
    if exports:
        here = place(exports)
        total, names = struct.unpack_from("<I4xI", data, here + 24)
        for i in range(total):
            image.exports.add(text(data, place(struct.unpack_from("<I", data, place(names) + i * 4)[0])))
    if imports:
        here = place(imports)
        while True:
            lookup, _, _, name, thunk = struct.unpack_from("<IIIII", data, here)
            if not name:
                break
            image.needs.append(text(data, place(name)).lower())
            entry = place(lookup or thunk)
            while value := struct.unpack_from("<Q", data, entry)[0]:
                if not value >> 63:
                    image.imports.add(text(data, place(value) + 2))
                entry += 8
            here += 20
    yield image


def images(data):
    try:
        if data[:4] == b"\x7fELF":
            return list(elf(data))
        if data[:2] == b"MZ":
            return list(pe(data))
        return list(mach_o(data))
    except (struct.error, ValueError, IndexError) as error:
        raise Broken("it is damaged or cut off") from error


def short(name):
    name = re.sub(r"\.(so|dll|dylib|exe)$", "", Path(name).name)
    name = name.removeprefix("lib").lower()
    return SHORT.get(name, name)


class Build:
    """The libraries of a built app: (where it lies, short name, content)."""

    def __init__(self, path):
        self.faults, self.libraries, self.since, self.app = [], [], None, path
        self.is_debug = False
        if path.suffix == ".apk":
            self.system = "android"
            self._apk(path)
        elif path.suffix == ".ipa":
            with tempfile.TemporaryDirectory() as work:
                zipfile.ZipFile(path).extractall(work)
                self._apple(next(Path(work).glob("Payload/*.app")))
        elif path.suffix == ".deb":
            self.system = "linux"
            with tempfile.TemporaryDirectory() as work:
                subprocess.run(["dpkg-deb", "-x", str(path), work], check=True)
                self._folder(next(Path(work).glob("usr/lib/*/lib")).parent, "*.so")
        # Before the Apple ones: the folder of the .deb may end with ".app" too.
        elif (path / "lib").is_dir():
            self.system = "linux"
            self._folder(path, "*.so")
        elif any(path.glob("*.exe")):
            self.system = "windows"
            self._folder(path, "*.dll")
        elif path.suffix == ".app":
            self._apple(path)
        else:
            raise SystemExit(f"{path} is no built app that this script knows")

    def _look_for_debug(self, names):
        """Only a debug build carries the app as code that is compiled while it runs."""
        self.is_debug = any(str(name).endswith("kernel_blob.bin") for name in names)

    def _add(self, place, data, name=None):
        self.libraries.append((place, name or short(place), data))

    def _apple(self, app):
        phone = (app / "Info.plist").exists()
        inside = app if phone else app / "Contents"
        about = plistlib.loads((inside / "Info.plist").read_bytes())
        since = about.get("MinimumOSVersion" if phone else "LSMinimumSystemVersion")
        if not since:
            self.faults.append("the app does not say which system it needs at least")
        else:
            self.since = tuple(int(n) for n in f"{since}.0".split(".")[:2])
        self._look_for_debug(app.rglob("*.bin"))
        self.system = "ios" if phone else "macos"
        if about.get("DTPlatformName") == "iphonesimulator":
            self.system = "simulator"
        program = (inside if phone else inside / "MacOS") / about["CFBundleExecutable"]
        self._add(program.name, program.read_bytes(), "program")
        # A debug build has its own code in a library beside the program.
        for part in sorted(program.parent.glob("*.dylib")):
            self._add(part.name, part.read_bytes(), "program")
        for part in sorted((inside / "Frameworks").iterdir()):
            library = part / part.stem if part.suffix == ".framework" else part
            if library.exists():
                self._add(part.name, library.read_bytes(), short(part.stem))
            else:
                self.faults.append(f"{part.name}: there is no library in it")

    def _folder(self, folder, pattern):
        self._look_for_debug(folder.rglob("*.bin"))
        lib = folder / "lib" if self.system == "linux" else folder
        for path in sorted(lib.glob(pattern)):
            self._add(path.name, path.read_bytes())
        program = folder / "app" if self.system == "linux" else next(folder.glob("*.exe"))
        self._add(program.name, program.read_bytes(), "program")
        # Windows has the compiled app as a file of data.
        if self.system == "windows":
            self.compiled = (folder / "data/app.so").exists()

    def _apk(self, path):
        with zipfile.ZipFile(path) as package, path.open("rb") as raw:
            self._look_for_debug(package.namelist())
            for entry in package.infolist():
                if not re.fullmatch(r"lib/[^/]+/[^/]+\.so", entry.filename):
                    continue
                self._add(entry.filename.removeprefix("lib/"), package.read(entry))
                if entry.compress_type == zipfile.ZIP_STORED and "64" in entry.filename.split("/")[1]:
                    raw.seek(entry.header_offset + 26)
                    names = sum(struct.unpack("<HH", raw.read(4)))
                    if (entry.header_offset + 30 + names) % 16384:
                        self.faults.append(f"{entry.filename}: does not begin at a page of 16 KB in the package, so "
                                           "newer Android devices cannot load it")


def dotted(version):
    return ".".join(str(n) for n in version)


def check(build, processors=None):
    faults = list(build.faults)
    system = build.system
    apple = system in ("ios", "macos", "simulator")
    wanted = processors or PROCESSORS[system]
    # There are only debug builds for a simulator.
    if build.is_debug and system != "simulator":
        faults.append("it is a debug build")
    found, at_all = {}, set()
    bundled = {place.split("/")[-1].lower() for place, _, _ in build.libraries}
    for place, name, data in build.libraries:
        def fault(sentence, place=place):
            faults.append(f"{place}: {sentence}")
        known = name == "program" or name in NEEDED or name in ALSO.get(
            "ios" if system == "simulator" else system, set())
        if not known:
            fault("nobody expects this library. If it belongs to the app, add it to tool/check_native.py")
        try:
            parts = images(data)
        except Broken as error:
            fault(str(error))
            continue
        for image in parts:
            at_all.add(image.processor)
            found.setdefault(name, set()).add(image.processor)
        if apple and (missing := wanted - {i.processor for i in parts}):
            fault(f"is not built for {', '.join(sorted(missing))}")
        folder = ANDROID_FOLDERS.get(place.split("/")[0]) if system == "android" else None
        for image in parts:
            if folder and image.processor != folder:
                fault(f"is for {image.processor}, but lies where {folder} looks")
            if system == "windows" and image.processor not in wanted:
                fault(f"is for {image.processor}")
            if apple and image.system != system:
                fault(f"is built for {image.system}, not for {system}")
            if image.since and image.since > (build.since if apple else (ANDROID_SINCE,)):
                fault(f"needs version {dotted(image.since)} of the system, the app promises "
                      f"{dotted(build.since if apple else (ANDROID_SINCE,))}")
            if system == "linux" and name == "program" and image.needs[:1] != ["libgcc_s.so.1"]:
                fault("does not load libgcc_s.so.1 first, so an error that a plugin catches would end the app. "
                      "See app/linux/runner/CMakeLists.txt")
            if system == "linux":
                for family, most in LINUX_SINCE.items():
                    if image.versions.get(family, ()) > most:
                        fault(f"needs {family} {dotted(image.versions[family])}, the oldest system we support has "
                              f"{dotted(most)}")
            if system == "android" and image.processor in ("arm64", "x86_64") and image.pages < 16384:
                fault(f"is laid out for pages of {image.pages // 1024} KB, so Android devices with pages of 16 KB "
                      "cannot load it")
            for path in image.paths:
                # Builds for a simulator look into the folder of the build. Nobody gets one.
                if system == "simulator" or name == "flutter" and path in FLUTTER_PATHS:
                    continue
                if not (path.startswith(APPLE_PATHS) if apple else path.startswith("$ORIGIN")):
                    fault(f"looks for libraries in {path}, a place of the computer that built it")
            for need in image.needs:
                if re.fullmatch(PLAIN_SQLITE, need, re.I) and need.split("/")[-1].lower() not in bundled:
                    fault(f"uses {need}, the plain SQLite of the system, which writes everything readable")
                if system == "windows" and re.fullmatch(DEBUG_NEEDS, need, re.I):
                    fault(f"needs {need}: it is a debug library")
                if apple and not need.startswith(APPLE_PATHS) or not apple and "/" in need:
                    fault(f"needs {need}, a place of the computer that built it")
                elif apple and need.startswith("@rpath/") and not need.startswith("@rpath/libswift") \
                        and need.split("/")[1].lower() not in bundled:
                    fault(f"needs {need.removeprefix('@rpath/')}, which is not in the app")
                elif system in C_LIBRARIES and need.lower() not in bundled \
                        and (system == "android" or name in NEEDED and name not in ("flutter", "app")) \
                        and not re.fullmatch(C_LIBRARIES[system], need, re.I):
                    fault(f"needs {need}, which nobody expects")
            for symbol in NEEDED.get(name, []):
                if symbol not in image.exports:
                    fault(f"the function {symbol} is missing for {image.processor}")
            if name == "sodium":
                for symbol, means in SODIUM[system].items():
                    # With checks of the compiler it has another name.
                    if not image.imports & {symbol, f"__{symbol}_chk"}:
                        fault(f"does not use {symbol} for {image.processor}: {means}. It was probably built "
                              "on a full disk")
            # Also one that hides within another library.
            if ("sqlite3_open_v2" in image.exports or b"SQLite format 3\0" in data) and b"cipher_version" not in data:
                fault("is plain SQLite, which writes everything readable. It has to be SQLCipher")
    # A package with several processors has them in folders; on the others the
    # first one found is the one the build is for.
    if not apple:
        wanted = wanted or at_all
        for name in [*NEEDED, "program"]:
            if name == "program" and system == "android" or name == "app" and system == "windows":
                continue
            if missing := wanted - found.get(name, set()):
                if name == "app" and "x86" in at_all and not found.get(name):
                    continue  # a debug build has no compiled app
                faults.append(f"{name} is missing for {', '.join(sorted(missing))}")
        # What is there for one processor is there for all.
        for name, those in found.items():
            if system == "android" and name in NEEDED and at_all - those - {"x86"} - (wanted - those):
                faults.append(f"{name} is missing for {', '.join(sorted(at_all - those - {'x86'}))}")
    else:
        for name in NEEDED:
            if name not in found:
                faults.append(f"{name} is missing")
    return faults


def check_answers(folder):
    """What configure of libsodium found out, in each build that the hook has kept."""
    faults, count = [], 0
    for log in sorted(folder.glob("*/libsodium-stable/config.log")) + sorted(folder.glob("config.log")):
        content = log.read_text(errors="replace")
        host = re.search(r"\$ .*configure .*--host=(\S+)", content)
        if not host:
            faults.append(f"{log}: configure did not finish")
            continue
        host, count = host[1], count + 1
        yes = set(re.findall(r"^#define HAVE_(\w+) 1$", content, re.M))
        wanted = ANSWERS | next((v for k, v in ANSWERS_OF.items() if k in host), set())
        wanted |= next((v for k, v in ANSWERS_FOR.items() if host.startswith(k)), set())
        if "64" in host.split("-")[0]:
            wanted |= ANSWERS_64
        if missing := sorted(wanted - yes):
            faults.append(f"libsodium for {host}: configure says that the system has no {', '.join(missing)}. "
                          "That is wrong; it was probably built on a full disk")
    return faults, count


def forget():
    """Deletes what the build hooks have kept, and where Flutter keeps the result."""
    folders = [ROOT / ".dart_tool/hooks_runner", ROOT / ".dart_tool/flutter_build",
               ROOT / "app/.dart_tool/flutter_build", ROOT / "app/build/native_assets"]
    gone = [folder for folder in folders if folder.exists()]
    for folder in gone:
        shutil.rmtree(folder)
    return gone


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("app", type=Path)
    parser.add_argument("--processors", help="for a build that is meant for fewer than usual")
    parser.add_argument("--keep", action="store_true")
    parser.add_argument("--answers", type=Path, default=ROOT / ".dart_tool/hooks_runner/shared/sodium/build",
                        help="where the hook of libsodium builds")
    args = parser.parse_args()
    if not args.app.exists():
        sys.exit(f"{args.app} does not exist")
    build = Build(args.app.resolve())
    faults = check(build, set(args.processors.split(",")) if args.processors else None)
    more, answers = check_answers(args.answers)
    faults += more
    if faults:
        print(f"This build must not reach anybody ({build.system}):", file=sys.stderr)
        for fault in dict.fromkeys(faults):
            print(f"  {fault}", file=sys.stderr)
        if not args.keep and ROOT in args.app.resolve().parents and forget():
            print("What the build kept was deleted, the next one starts anew. Is there room on the disk?",
                  file=sys.stderr)
        sys.exit(1)
    print(f"{build.system}: {len(build.libraries)} libraries are as they should be"
          + (f", and so are {answers} answers of configure" if answers else ""))


if __name__ == "__main__":
    main()
