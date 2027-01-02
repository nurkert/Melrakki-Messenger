#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Reads what a finished .apk tells Android about itself: what it may do, what other apps can reach in it,
and whether its names are its own. Libraries add to it by themselves, so the file in the repository says
only a part.

Usage: check_manifest.py <answer of "aapt2 dump xmltree --file AndroidManifest.xml"> <app ID>
"""
import re
import sys
from pathlib import Path

# Everything the app may ask for. A new one is a decision, not something a library brings along.
PERMISSIONS = {
    "android.permission.INTERNET", "android.permission.POST_NOTIFICATIONS", "android.permission.RECORD_AUDIO",
    "android.permission.USE_BIOMETRIC",
    # For names and pictures from the contacts, after a press. The right to change them is none of the app's.
    "android.permission.READ_CONTACTS",
    # From Media3, which plays sound and video. Android gives both without asking. The second one also makes the
    # screen dark while a voice message is heard at the ear.
    "android.permission.ACCESS_NETWORK_STATE", "android.permission.WAKE_LOCK"}
# What other apps can start. The second one only answers to the system and to a computer with "adb".
OPEN = {"app.messenger.MainActivity": None, "androidx.profileinstaller.ProfileInstallReceiver": "android.permission.DUMP"}
# The entries in the list of apps, one for each app icon. They open the same activity and nothing else.
ICONS = "app.messenger.icon."


def elements(text):
    """All elements as (name, attributes), in their order."""
    found = []
    for line in text.splitlines():
        if match := re.match(r"\s*E: ([\w-]+) ", line):
            found.append((match[1], {}))
        elif match := re.match(r"\s*A: (?:\S*:)?(\w+)(?:\(0x\w+\))?=(\"[^\"]*\"|\S+)", line):
            if found:
                found[-1][1][match[1]] = match[2].strip('"')
    return found


def faults(text, own):
    every = elements(text)
    apps = [about for kind, about in every if kind == "application"]
    if len(apps) != 1 or not any(about.get("package") == own for kind, about in every if kind == "manifest"):
        return [f"this is not the manifest of {own}"]
    found, app = [], apps[0]
    if app.get("allowBackup") != "false":
        found.append("Android may copy the data of the app to a backup")
    if "dataExtractionRules" not in app:
        found.append("nothing keeps the data from moving to another phone")
    for name in ("debuggable", "testOnly", "usesCleartextTraffic"):
        if app.get(name, "false") != "false":
            found.append(f"{name} is on")
    names = []
    for kind, about in every:
        name = about.get("name", "")
        if kind.startswith("uses-permission") and name not in PERMISSIONS and not name.startswith(own + "."):
            found.append(f"asks for {name}")
        elif kind == "permission":
            names.append(name)
        elif kind in ("activity", "activity-alias", "service", "receiver", "provider"):
            names += about.get("authorities", own + ".").split(";")
            is_icon = (kind == "activity-alias" and name.startswith(ICONS)
                       and about.get("targetActivity") == "app.messenger.MainActivity")
            if about.get("exported", "false") != "false" and not is_icon and (name not in OPEN or OPEN[name] != about.get("permission")):
                found.append(f"other apps can reach {name}")
    # Two apps with the same name of a provider or a permission cannot be installed beside each other.
    return found + [f"{name} is a name that another channel would have too" for name in names if not name.startswith(own + ".")]


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    if wrong := faults(Path(sys.argv[1]).read_text(encoding="utf-8"), sys.argv[2]):
        sys.exit("\n".join(wrong))
    print("It asks for nothing new, opens nothing else to other apps, and all its names are its own.")
