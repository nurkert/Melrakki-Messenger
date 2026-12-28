#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Packs a finished .app into a disk image with a designed window. Runs on a Mac, without a screen or the Finder.

Usage: build_dmg.py <app.app> <output folder> [--channel preview] [--version 0.0.1]

How a window of the Finder looks is kept in the file .DS_Store of its folder. Usually the Finder is made to
write it, which opens windows and needs somebody signed in. Here it is written directly: see ds_store().
The app has to be signed already, also if only "ad hoc". Nothing is signed here.
"""
import argparse
import ctypes
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tool"))
sys.path.insert(0, str(HERE))
import draw_window as window  # noqa: E402
from check_channel import contents, faults, unlicensed  # noqa: E402
from generate_brand import CHANNELS, settings  # noqa: E402

BACKGROUND = ".background.tiff"
PLACE = (200, 140)  # of the window on the screen


def run(*command, **options):
    done = subprocess.run([str(part) for part in command], capture_output=True, **options)
    if done.returncode:
        sys.exit(f"{command[0]} failed: {(done.stderr or done.stdout).decode(errors='replace')}")
    return done.stdout


def app_version():
    return re.search(r"^version: ([^+\s]+)", (ROOT / "app/pubspec.yaml").read_text(), re.M)[1]


def record(name, code, kind, data):
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind + data


def ds_store(records):
    """The file for [records] of (name, code, type, content), of which "." is the folder itself.

    The format is not documented by Apple; it was described by Mark Mentovai and Wim Lewis, and it has been
    the same since 2002. It is a small disk of its own: a list of blocks, one of which is the root of a
    tree. Few records need one leaf only.
    """
    packed = []
    for name, code, kind, content in sorted(records, key=lambda r: (r[0].lower(), r[1])):
        if kind == b"blob":
            content = struct.pack(">I", len(content)) + content
        packed.append(record(name, code, kind, content))
    leaf = struct.pack(">II", 0, len(packed)) + b"".join(packed)
    if len(leaf) > 4096:
        sys.exit("the description of the window is too long for one block")
    # Block 0 is this list, 1 the head of the tree, 2 the leaf. The lowest bits hold the size as a power of two.
    places = [2048 | 11, 32 | 5, 4096 | 12]
    head = struct.pack(">IIIII", 2, 0, len(packed), 1, 4096)
    blocks = struct.pack(">II", len(places), 0) + struct.pack(">256I", *places, *[0] * (256 - len(places)))
    blocks += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    for power in range(32):  # what is free, up to two gigabytes
        is_free = 6 <= power <= 10 or 13 <= power <= 30
        blocks += struct.pack(">II", 1, 1 << power) if is_free else struct.pack(">I", 0)
    disk = bytearray(8192)
    disk[0:32] = b"Bud1" + struct.pack(">III", 2048, 2048, 2048) + bytes.fromhex("0000100c000000870000200b00000000")
    disk[32:32 + len(head)] = head
    disk[2048:2048 + len(blocks)] = blocks
    disk[4096:4096 + len(leaf)] = leaf
    return struct.pack(">I", 1) + bytes(disk)


def alias(path):
    """A reference to a file as the Finder keeps it, made by the system itself.

    There is a newer form, the bookmark. The Finder of macOS 26.2 shows no picture if it finds one of those
    beside the alias, so there is none.
    """
    system = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    handle, is_folder = ctypes.c_void_p(), ctypes.c_ubyte()
    system.FSNewAliasFromPath.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint32,
                                          ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_ubyte)]
    if code := system.FSNewAliasFromPath(None, os.fsencode(path), 0, ctypes.byref(handle), ctypes.byref(is_folder)):
        sys.exit(f"the system made no alias of {path}: {code}")
    system.GetAliasSize.argtypes = [ctypes.c_void_p]
    system.GetAliasSize.restype = ctypes.c_long
    # A handle is a pointer to a pointer.
    return without_image(ctypes.string_at(ctypes.cast(handle, ctypes.POINTER(ctypes.c_void_p))[0],
                                          system.GetAliasSize(handle)))


def without_image(data):
    """The alias without the place of the disk image on the computer that built it, which is part 20."""
    kept, at = data[:150], 150
    while at < len(data):
        part, size = struct.unpack(">hH", data[at:at + 4])
        end = at + 4 + size + size % 2
        if part != 20:
            kept += data[at:end]
        if part == -1:
            break
        at = end
    return kept[:4] + struct.pack(">H", len(kept)) + kept[6:]


def look(picture, app_name):
    """How the Finder shows the disk: no bars, large icons in their places, the picture behind them."""
    frame = f"{{{{{PLACE[0]}, {PLACE[1]}}}, {{{window.WIDTH}, {window.HEIGHT}}}}}"
    browser = {"ContainerShowSidebar": False, "ShowPathbar": False, "ShowSidebar": False, "ShowStatusBar": False,
               "ShowTabView": False, "ShowToolbar": False, "SidebarWidth": 0, "WindowBounds": frame}
    icons = {"viewOptionsVersion": 1, "arrangeBy": "none", "backgroundType": 2, "backgroundImageAlias": picture,
             "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
             "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "iconSize": float(window.ICON),
             "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False, "textSize": 13.0,
             "scrollPositionX": 0.0, "scrollPositionY": 0.0}

    def place(point):
        return struct.pack(">IIII", *point, 0xFFFFFFFF, 0xFFFF0000)

    # Somebody who shows hidden files sees them outside the window, not on top of the picture.
    hidden = {name: (100 + 140 * i, window.HEIGHT + 200) for i, name in
              enumerate((BACKGROUND, ".DS_Store", ".VolumeIcon.icns", ".fseventsd", ".Trashes"))}
    return [(".", b"bwsp", b"blob", plistlib.dumps(browser, fmt=plistlib.FMT_BINARY)),
            (".", b"icvp", b"blob", plistlib.dumps(icons, fmt=plistlib.FMT_BINARY)),
            (".", b"icvl", b"type", b"icnv"), (".", b"vSrn", b"long", struct.pack(">I", 1)),
            (app_name, b"Iloc", b"blob", place(window.APP)),
            ("Applications", b"Iloc", b"blob", place(window.APPLICATIONS)),
            *((name, b"Iloc", b"blob", place(point)) for name, point in hidden.items())]


def is_hardened(about):
    """Whether the answer of "codesign -dv" names the hardened runtime."""
    return re.search(r"^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*\bruntime\b", about, re.M) is not None


def is_program(path):
    with path.open("rb") as file:
        return file.read(4) in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\xcf\xfa\xed\xfe")


def check_rights(app):
    """What the signature asks the system for has to be what stands in the repository, no more."""
    wanted = plistlib.loads((ROOT / "app/macos/Runner/Release.entitlements").read_bytes())
    given = run("codesign", "-d", "--entitlements", "-", "--xml", app)
    given = plistlib.loads(given.rstrip(b"\0")) if given else {}
    if given != wanted:
        sys.exit(f"the app has other rights than Release.entitlements: {sorted(set(given.items()) ^ set(wanted.items()))}")
    about = subprocess.run(["codesign", "-dv", str(app)], capture_output=True, text=True).stderr
    if not is_hardened(about):
        sys.exit("the app is signed without the hardened runtime: other programs could load code into it")
    # Rights count only on programs, so a library or a helper that asks for one is a mistake or worse.
    for path in sorted((app / "Contents").rglob("*")):
        if path.is_file() and not path.is_symlink() and path != app / "Contents/MacOS/app" and is_program(path):
            if run("codesign", "-d", "--entitlements", "-", "--xml", path).strip(b"\0"):
                sys.exit(f"{path.relative_to(app)} has rights of its own")


def detach(device):
    for _ in range(10):  # Spotlight or a scanner for viruses may still read in it.
        if subprocess.run(["hdiutil", "detach", device], capture_output=True).returncode == 0:
            return
        time.sleep(2)
    run("hdiutil", "detach", "-force", device)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("app", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--channel", choices=CHANNELS, default="stable")
    parser.add_argument("--version", default=app_version())
    args = parser.parse_args()
    if found := faults(contents(args.app), args.channel) + unlicensed(contents(args.app)):
        sys.exit("\n".join(found))
    run("codesign", "--verify", "--deep", "--strict", args.app)
    check_rights(args.app)
    brand, _ = settings(args.channel)
    name = brand["name"]
    volume = Path("/Volumes") / name
    if volume.exists():
        sys.exit(f"a disk called {name} is open already: eject it first")
    args.output.mkdir(parents=True, exist_ok=True)
    target = args.output.resolve() / f"{brand['package']}_{args.version}_macos.dmg"
    target.unlink(missing_ok=True)

    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        picture = work / "window.tiff"
        run("tiffutil", "-cathidpicheck", *(HERE / file for file in window.PICTURES.values()), "-out", picture)
        used = sum(p.lstat().st_size for p in args.app.rglob("*") if not p.is_dir()) + picture.stat().st_size
        disk = work / "disk.dmg"
        run("hdiutil", "create", "-size", f"{used * 6 // 5 // 2**20 + 40}m", "-fs", "HFS+", "-volname", name, disk)
        # "nobrowse": the Finder does not learn of it, so nothing appears on the screen.
        opened = plistlib.loads(run("hdiutil", "attach", "-nobrowse", "-noautoopen", "-owners", "off", "-plist", disk))
        part = next(p for p in opened["system-entities"] if p.get("mount-point"))
        try:
            if Path(part["mount-point"]) != volume:
                sys.exit(f"the disk was opened as {part['mount-point']}")
            app_name = f"{name}.app"
            run("ditto", "--norsrc", "--noextattr", args.app, volume / app_name)
            run("codesign", "--verify", "--deep", "--strict", volume / app_name)
            (volume / "Applications").symlink_to("/Applications")
            shutil.copyfile(picture, volume / BACKGROUND)
            shutil.copyfile(volume / app_name / "Contents/Resources/AppIcon.icns", volume / ".VolumeIcon.icns")
            # Tells the Finder that the disk has an icon of its own.
            run("xattr", "-wx", "com.apple.FinderInfo", "00" * 8 + "0400" + "00" * 22, volume)
            (volume / ".DS_Store").write_bytes(ds_store(look(alias(volume / BACKGROUND), app_name)))
            shutil.rmtree(volume / ".fseventsd", ignore_errors=True)
            os.sync()
        finally:
            detach(part["dev-entry"])
        run("hdiutil", "convert", disk, "-format", "ULMO", "-o", target)
    run("hdiutil", "verify", target)
    print(target)


if __name__ == "__main__":
    main()
