#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Opens a disk image as a person does, looks at its window, drags the app into Applications and starts it:
#   test_dmg.sh <file.dmg> <folder for pictures>
# It opens windows and replaces the app in Applications, so it runs only on a computer of CI.
set -eu
[ "${CI:-}" = true ] || { echo "this opens windows and changes Applications: only for CI" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$2"
work="$(mktemp -d)"
swiftc -o "$work/window_of" "$here/window_of.swift"
echo "== the disk image is whole"
hdiutil verify -quiet "$1"
hdiutil attach -noautoopen -plist "$1" >"$work/disk.plist"
volume="$(python3 -c 'import plistlib, sys
print(next(p["mount-point"] for p in plistlib.load(open(sys.argv[1], "rb"))["system-entities"] if p.get("mount-point")))' "$work/disk.plist")"
name="$(basename "$volume")"
app="/Applications/$name.app"
trap 'defaults delete -g AppleInterfaceStyle 2>/dev/null || true; hdiutil detach -quiet "$volume" || true; rm -rf "$work"' EXIT
test "$(readlink "$volume/Applications")" = /Applications

# On the Intel computers of CI the Finder often does not come back once it was ended. The window is the same
# file on both processors, so the Finder stays as it is there, and the dark one is looked at on the others.
looks="light dark"
[ "$(uname -m)" = arm64 ] || { looks=light; echo "NOT CHECKED here: the dark window"; }
for look in $looks; do
  echo "== its window, $look"
  if [ "$look" = dark ]; then defaults write -g AppleInterfaceStyle Dark; else defaults delete -g AppleInterfaceStyle 2>/dev/null || true; fi
  if [ "$(uname -m)" = arm64 ]; then killall Finder 2>/dev/null || true; sleep 5; fi
  # It takes no orders before it has started again, which takes longer on a slow computer.
  tries=0
  until open "$volume" 2>/dev/null; do
    tries=$((tries + 1)); [ "$tries" -lt 30 ] || { echo "the Finder does not come back" >&2; exit 1; }
    # The system starts it again by itself, but not always when that happens twice in a short time.
    pgrep -x Finder >/dev/null || launchctl kickstart "gui/$(id -u)/com.apple.Finder" 2>/dev/null || true
    sleep 3
  done
  window="$("$work/window_of" "$(pgrep -x Finder | head -n 1)")" || { screencapture -x "$2/no-window-$look.png"; echo "no window of the Finder" >&2; exit 1; }
  sleep 5
  screencapture -x -o -l "$window" "$2/window-$look.png"
  python3 "$here/check_window.py" "$2/window-$look.png"
done
defaults delete -g AppleInterfaceStyle 2>/dev/null || true

echo "== into Applications, twice, as with an update"
for _ in 1 2; do rm -rf "$app"; ditto "$volume/$name.app" "$app"; done
codesign --verify --deep --strict "$app"
codesign -dv "$app" 2>&1 | grep -q '^Signature=adhoc' || { echo "the signature is another one than the release notes say" >&2; exit 1; }
for processor in arm64 x86_64; do lipo "$app/Contents/MacOS/app" -verify_arch "$processor"; done
# The notes tell how to open an app that Apple has not checked. If that is no longer so, they are wrong.
if ! spctl --status 2>&1 | grep -q enabled; then
  echo "NOT CHECKED: Gatekeeper is off on this computer"
elif spctl --assess --type execute "$app" 2>/dev/null; then
  echo "Apple's check lets it pass, unlike the release notes say" >&2
  exit 1
fi

for start in first second; do
  echo "== the $start start on $(uname -m)"
  open "$app"
  sleep 3
  process="$(pgrep -f "^$app/Contents/MacOS/app" | head -n 1)" || { echo "the app ended at once" >&2; exit 1; }
  window="$("$work/window_of" "$process")" || { screencapture -x "$2/no-app-$start.png"; echo "no window of the app" >&2; exit 1; }
  sleep 10
  screencapture -x -o -l "$window" "$2/app-$start.png"
  kill -0 "$process" || { echo "the app ended by itself" >&2; exit 1; }
  kill "$process"
  tries=0
  while kill -0 "$process" 2>/dev/null; do
    tries=$((tries + 1)); [ "$tries" -lt 20 ] || { echo "the app does not end" >&2; exit 1; }
    sleep 1
  done
done

echo "== removed"
rm -rf "$app"
echo "All steps passed on macOS $(sw_vers -productVersion), $(uname -m)."
