#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# The first start of the app on a real system, before a person does it by hand:
# passphrase, key and sign-in page, ended, opened again in both ways, erased.
#   sh tool/check_device.sh             an iPhone or Android device on the cable
#   sh tool/check_device.sh iphone
#   sh tool/check_device.sh android     also an emulator that runs
#   sh tool/check_device.sh simulator   a new simulator of an iPhone, on a Mac
# The app for it has an ID of its own, so it stands beside the real one, cannot
# touch its data, and is removed at the end. Phones get a release build; for a
# simulator there are only debug builds. An iPhone must be unlocked, and the
# team that signs is asked of the Keychain, never written down here.
# What it said and pictures are in build/check_device.
set -eu
cd "$(dirname "$0")/.."
sh tool/check_room.sh
kind="${1:-}"
adb="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
iphone() { xcrun devicectl list devices --hide-headers --filter "State != 'unavailable'" --columns Identifier 2>/dev/null |
  grep -oE '[0-9A-F]{8}-[0-9A-F-]{16,}' | head -1; }
if [ -z "$kind" ]; then
  if [ "$(uname -s)" = Darwin ] && [ -n "$(iphone)" ]; then kind=iphone; else kind=android; fi
fi
id="$(sed -n 's/^app_id: //p' ids.yaml).check"
out="$PWD/build/check_device"
rm -rf "$out"
mkdir -p "$out"
target=integration_test/first_start.dart
device=
simulator=
clean() {
  case "$kind" in
    iphone) [ -z "$device" ] || xcrun devicectl device uninstall app --device "$device" "$id" >/dev/null 2>&1 || true ;;
    android) "$adb" uninstall "$id" >/dev/null 2>&1 || true ;;
    simulator) [ -z "$simulator" ] || xcrun simctl delete "$simulator" >/dev/null 2>&1 || true ;;
  esac
}
trap clean EXIT

case "$kind" in
  iphone)
    device="$(iphone)"
    [ -n "$device" ] || { echo "no iPhone can be reached: connect it, unlock it, and trust this Mac" >&2; exit 1; }
    FLUTTER_XCODE_DEVELOPMENT_TEAM="$(security find-certificate -c "Apple Development" -p |
      openssl x509 -noout -subject -nameopt multiline | awk -F' = ' '/organizationalUnitName/ { print $2 }')"
    [ -n "$FLUTTER_XCODE_DEVELOPMENT_TEAM" ] || { echo "there is no certificate to sign with in the Keychain" >&2; exit 1; }
    export FLUTTER_XCODE_DEVELOPMENT_TEAM FLUTTER_XCODE_APP_ID="$id"
    (cd app && flutter build ios --release --target "$target") >"$out/build.log" 2>&1 || {
      sed "s/$FLUTTER_XCODE_DEVELOPMENT_TEAM/<team>/g" "$out/build.log" | tail -40 >&2; exit 1; }
    app=app/build/ios/iphoneos/Runner.app
    python3 tool/check_native.py "$app"
    xcrun devicectl device install app --device "$device" "$app" >/dev/null
    start() { xcrun devicectl device process launch --terminate-existing --device "$device" "$id" >/dev/null; }
    load() { xcrun devicectl device copy from --device "$device" --domain-type appDataContainer \
      --domain-identifier "$id" --source "Documents/$1" --destination "$out/$1" >/dev/null 2>&1; }
    ;;
  simulator)
    FLUTTER_XCODE_APP_ID="$id"
    export FLUTTER_XCODE_APP_ID
    (cd app && flutter build ios --simulator --debug --target "$target")
    app=app/build/ios/iphonesimulator/Runner.app
    python3 tool/check_native.py "$app"
    # The newest iOS that is here, on the newest iPhone that it knows.
    choice="$(xcrun simctl list runtimes --json | python3 -c 'import json, sys
known = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS")]
newest = max(known, key=lambda r: [int(n) for n in r["version"].split(".")])
phones = [t["identifier"] for t in newest["supportedDeviceTypes"] if t["identifier"].split(".iPhone-")[-1].isdigit()]
print(max(phones, key=lambda t: int(t.split("-")[-1])), newest["identifier"], newest["name"].replace(" ", "_"))')"
    # shellcheck disable=SC2086
    set -- $choice
    echo "${1##*.} with $3"
    simulator="$(xcrun simctl create "first start" "$1" "$2")"
    xcrun simctl boot "$simulator"
    xcrun simctl bootstatus "$simulator" -b >/dev/null
    xcrun simctl install "$simulator" "$app"
    data="$(xcrun simctl get_app_container "$simulator" "$id" data)"
    start() {
      xcrun simctl terminate "$simulator" "$id" >/dev/null 2>&1 || true
      xcrun simctl launch "$simulator" "$id" >/dev/null
    }
    load() { cp "$data/Documents/$1" "$out/$1" 2>/dev/null; }
    ;;
  android)
    processor="$("$adb" shell getprop ro.product.cpu.abi | tr -d '\r')"
    case "$processor" in
      arm64-v8a) platform=android-arm64 name=arm64 ;;
      x86_64) platform=android-x64 name=x86_64 ;;
      *) echo "no Android device can be reached" >&2; exit 1 ;;
    esac
    (cd app && APP_ID_SUFFIX=.check flutter build apk --release --target-platform "$platform" --target "$target")
    app=app/build/app/outputs/flutter-apk/app-release.apk
    python3 tool/check_native.py "$app" --processors "$name"
    "$adb" install -r "$app" >/dev/null
    echo "Android $("$adb" shell getprop ro.build.version.release | tr -d '\r')," \
      "a page of memory has $("$adb" shell getconf PAGE_SIZE | tr -d '\r') bytes"
    start() {
      "$adb" shell am force-stop "$id"
      "$adb" shell am start -W -n "$id/app.messenger.MainActivity" >/dev/null
    }
    load() { "$adb" pull "/sdcard/Android/data/$id/files/$1" "$out/$1" >/dev/null 2>&1; }
    ;;
  *) echo "usage: sh tool/check_device.sh [iphone|android|simulator]" >&2; exit 64 ;;
esac

for part in first second; do
  start
  tries=0
  until load check.txt && grep -qE "^($part start passed|failed: )" "$out/check.txt"; do
    tries=$((tries + 1))
    if [ "$tries" -gt 150 ]; then
      echo "the $part start did not end. It said:" >&2
      cat "$out/check.txt" >&2 || echo "nothing at all: the app ended before its first line" >&2
      [ "$kind" != android ] || "$adb" logcat -d -s flutter:V AndroidRuntime:E | tail -60 >&2
      exit 1
    fi
    sleep 2
  done
  for picture in check-1 check-2 check-failed; do load "$picture.png" || true; done
  if grep -q '^failed: ' "$out/check.txt"; then
    cat "$out/check.txt" >&2
    exit 1
  fi
done
grep -E 'self-test|passed' "$out/check.txt"
echo "the first start works here. The last page: $out/check-2.png"
