#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs the very file that people get on an emulator that runs already, starts it twice, looks for the
# words of the first page, takes a picture of it and removes it. No person has done that yet on a phone.
#   test_apk.sh <file.apk> <channel> <folder for pictures>
set -eu
apk="$1" channel="$2" out="$3"
cd "$(dirname "$0")/../.."
mkdir -p "$out"
adb="$ANDROID_HOME/platform-tools/adb"
# The newest that is there.
tools="$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -n 1)"
from() { python3 -c 'import sys; sys.path.insert(0, "tool"); import generate_brand
brand, ids = generate_brand.settings(sys.argv[1]); print({**ids, **brand}[sys.argv[2]])' "$channel" "$1"; }
id="$(from app_id)"
title="$(python3 -c 'import json, sys
print(json.load(open("app/lib/l10n/app_en.arb", encoding="utf-8"))["welcomeTitle"].replace("{appName}", sys.argv[1]))' "$(from short_name)")"

# The app forbids pictures of its screen, so Android itself gives a black one. The emulator can take one from
# outside, as if somebody photographed the phone. An empty picture is much smaller than one of the first page.
photograph() {
  rm -rf "$out/shot"
  mkdir "$out/shot"
  "$adb" emu screenrecord screenshot "$(cd "$out/shot" && pwd)" >/dev/null
  tries=0
  until [ -n "$(find "$out/shot" -name '*.png' -size +0)" ]; do
    tries=$((tries + 1)); [ "$tries" -lt 20 ] || { echo "the emulator took no picture" >&2; exit 1; }
    sleep 1
  done
  sleep 1
  find "$out/shot" -name '*.png' -exec mv {} "$out/$1.png" \;
  rm -r "$out/shot"
}

echo "== what the package says about itself"
"$tools/aapt2" dump badging "$apk" >"$out/badging.txt"
grep -q "^package: name='$id' " "$out/badging.txt" || { echo "the package is not $id" >&2; exit 1; }
if grep -q '^application-debuggable' "$out/badging.txt"; then echo "anybody could look into this build" >&2; exit 1; fi
# Two apps with the same name of a provider or a permission cannot be installed beside each other.
"$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk" >"$out/manifest.txt"
python3 - "$out/manifest.txt" "$id" <<'P'
import re, sys
text, own = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2]
names = [n for all_ in re.findall(r':authorities\([^)]*\)="([^"]*)"', text) for n in all_.split(";")]
names += re.findall(r'E: permission \(line=\d+\)\n(?:\s+A: .*\n)*?\s+A: [^\n]*:name\([^)]*\)="([^"]*)"', text)
if not names:
    sys.exit("no provider was found, so this looked at nothing")
if foreign := [n for n in names if not n.startswith(own + ".")]:
    sys.exit(f"names that another channel would have too: {foreign}")
print("only its own:", *names)
P
"$tools/apksigner" verify --print-certs "$apk" | grep 'certificate SHA-256'

"$adb" uninstall "$id" >/dev/null 2>&1 || true
"$adb" install "$apk" >/dev/null
"$adb" logcat -c
for start in first second; do
  echo "== the $start start on Android $("$adb" shell getprop ro.build.version.release | tr -d '\r')"
  "$adb" shell am start -W -n "$id/app.messenger.MainActivity" >/dev/null
  tries=0
  # Asking for the words on the screen makes the app describe itself, as for a screen reader.
  until "$adb" exec-out uiautomator dump /dev/tty 2>/dev/null >"$out/words.xml" && grep -qF "$title" "$out/words.xml"; do
    tries=$((tries + 1))
    if [ "$tries" -gt 45 ]; then
      cat "$out/words.xml" >&2
      "$adb" logcat -d -s flutter:V AndroidRuntime:E DEBUG:F | tail -60 >&2
      echo "\"$title\" did not appear" >&2
      photograph app-failed
      exit 1
    fi
    sleep 2
  done
  sleep 3
  photograph "app-$start"
  size="$(wc -c <"$out/app-$start.png")"
  [ "$size" -gt 40000 ] || { echo "the picture has only $size bytes: is it black?" >&2; exit 1; }
  [ -n "$("$adb" shell pidof "$id" | tr -d '\r')" ] || { echo "the app ended by itself" >&2; exit 1; }
  "$adb" shell am force-stop "$id"
done
if "$adb" logcat -d -b crash | grep -F "$id"; then echo "it crashed" >&2; exit 1; fi

echo "== removed"
"$adb" uninstall "$id" >/dev/null
if "$adb" shell pm list packages | tr -d '\r' | grep -qx "package:$id"; then exit 1; fi
echo "Installed, started twice and removed: \"$title\" was on the screen."
