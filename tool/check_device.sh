#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# The first start of the app on a real system, before a person does it by hand:
# passphrase, key and sign-in page, ended, opened again in both ways, erased.
#   sh tool/check_device.sh             an iPhone or Android device on the cable
#   sh tool/check_device.sh iphone      in the place of the real app, see below
#   sh tool/check_device.sh iphone own-id
#   sh tool/check_device.sh android     also an emulator that runs
#   sh tool/check_device.sh simulator   a new simulator of an iPhone, on a Mac
#
# On an iPhone the program for it takes the place of the real app: an Apple
# account without a subscription may have only three apps on a phone. The files
# and keys of the real app stay, because the program has other names for its own
# (StorageNames in app_core). It takes away what it has made, but it is still
# there afterwards: INSTALL THE REAL APP AGAIN, never delete it, or the phone
# deletes the vault with it. With "own-id" it stands beside the real app and is
# removed at the end; the first time that registers an ID with the account.
# Android has no such limit and always gets a program beside the app.
#
# Phones get a release build; for a simulator there are only debug builds. An
# iPhone must be unlocked, and the team that signs is asked of the Keychain,
# never written down here. What it said and pictures are in build/check_device.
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
real_id="$(sed -n 's/^app_id: //p' ids.yaml)"
real_folder="Library/Application Support/$(sed -n 's/^data_directory: //p' ids.yaml)"
id="$real_id"
case "$kind ${2:-}" in
  "android " | "iphone own-id") id="$real_id.check" ;;
  "iphone " | "simulator ") ;;
  *) echo "usage: sh tool/check_device.sh [iphone [own-id]|android|simulator]" >&2; exit 64 ;;
esac
out="$PWD/build/check_device"
rm -rf "$out"
mkdir -p "$out"
target=integration_test/first_start.dart
names=--dart-define=CHECKS_DEVICE=true
device=
simulator=
is_installed=
clean() {
  case "$kind" in
    iphone)
      [ -n "$is_installed" ] || return 0
      # Never the real one: the vault would go with it.
      if [ "$id" != "$real_id" ]; then
        xcrun devicectl device uninstall app --device "$device" "$id" >/dev/null 2>&1 || true
        return 0
      fi
      if [ "$is_installed" != clean ]; then
        start clean 2>/dev/null || echo "what the check has made may still be on the iPhone: run it again" >&2
      fi
      echo "The iPhone now has the program of this check. Install the real app again. Do not delete it first."
      ;;
    android) [ -z "$is_installed" ] || "$adb" uninstall "$id" >/dev/null 2>&1 || true ;;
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
    export FLUTTER_XCODE_DEVELOPMENT_TEAM
    [ "$id" = "$real_id" ] || export FLUTTER_XCODE_APP_ID="$id"
    (cd app && flutter build ios --release "$names" --target "$target") >"$out/build.log" 2>&1 || {
      sed "s/$FLUTTER_XCODE_DEVELOPMENT_TEAM/<team>/g" "$out/build.log" | tail -40 >&2; exit 1; }
    app=app/build/ios/iphoneos/Runner.app
    python3 tool/check_native.py "$app"
    # Every file with its size and date, never what is in it.
    files() { xcrun devicectl device info files --device "$device" --domain-type appDataContainer \
      --domain-identifier "$id" --hide-headers "$@" 2>/dev/null; }
    real_files() { files --subdirectory "$real_folder"; }
    before="$(real_files || true)"
    xcrun devicectl device install app --device "$device" "$app" >/dev/null
    is_installed=yes
    start() { xcrun devicectl device process launch --terminate-existing --device "$device" \
      --environment-variables "{\"CHECK_PART\": \"$1\"}" "$id" >/dev/null; }
    load() { xcrun devicectl device copy from --device "$device" --domain-type appDataContainer \
      --domain-identifier "$id" --source "Documents/$1" --destination "$out/$1" >/dev/null 2>&1; }
    ;;
  simulator)
    (cd app && flutter build ios --simulator --debug "$names" --target "$target")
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
      SIMCTL_CHILD_CHECK_PART="$1" xcrun simctl launch "$simulator" "$id" >/dev/null
    }
    load() { cp "$data/Documents/$1" "$out/$1" 2>/dev/null; }
    files() { (cd "$data" && find . -type f); }
    real_files() { (cd "$data/$real_folder" && find . -type f -exec stat -f '%N %z %m %c' {} + -exec shasum {} +); }
    ;;
  android)
    processor="$("$adb" shell getprop ro.product.cpu.abi | tr -d '\r')"
    case "$processor" in
      arm64-v8a) platform=android-arm64 name=arm64 ;;
      x86_64) platform=android-x64 name=x86_64 ;;
      *) echo "no Android device can be reached" >&2; exit 1 ;;
    esac
    (cd app && APP_ID_SUFFIX=.check flutter build apk --release "$names" --target-platform "$platform" --target "$target")
    app=app/build/app/outputs/flutter-apk/app-release.apk
    python3 tool/check_native.py "$app" --processors "$name"
    # One that was broken off has left its data.
    "$adb" uninstall "$id" >/dev/null 2>&1 || true
    ADB="$adb" sh tool/install_apk.sh "$app"
    is_installed=yes
    since="$("$adb" shell date '+%m-%d\ %H:%M:%S.000' | tr -d '\r')"
    echo "Android $("$adb" shell getprop ro.build.version.release | tr -d '\r')," \
      "a page of memory has $("$adb" shell getconf PAGE_SIZE | tr -d '\r') bytes"
    start() {
      "$adb" shell am force-stop "$id"
      "$adb" shell am start -W -n "$id/app.messenger.MainActivity" >/dev/null
    }
    load() { "$adb" pull "/sdcard/Android/data/$id/files/$1" "$out/$1" >/dev/null 2>&1; }
    ;;
esac

# run <part> <what it says at the end>
run() {
  start "$1"
  tries=0
  until load check.txt && grep -qE "^($2$|failed: )" "$out/check.txt"; do
    tries=$((tries + 1))
    if [ "$tries" -gt 150 ]; then
      echo "the part \"$1\" did not end. It said:" >&2
      cat "$out/check.txt" >&2 || echo "nothing at all: the app ended before its first line" >&2
      [ "$kind" != android ] || "$adb" logcat -d -s flutter:V AndroidRuntime:E | tail -60 >&2
      [ "$kind" != android ] || ADB="$adb" sh tool/check_android_end.sh "$id" "$since" || true
      exit 1
    fi
    sleep 2
  done
  for picture in check-1 check-2 check-failed; do load "$picture.png" || true; done
  if grep -q '^failed: ' "$out/check.txt"; then
    cat "$out/check.txt" >&2
    exit 1
  fi
}

# Takes away everything of the check, and looks whether it is gone.
take_away() {
  cp "$out/check.txt" "$out/said.txt" 2>/dev/null || true
  start clean
  tries=0
  # Not only no answer: the files of the system itself have to be listed.
  until left="$(files)" && [ -n "$left" ] && ! echo "$left" | grep -qE 'Documents/check|\.check(/|[[:space:]]|$)'; do
    tries=$((tries + 1))
    if [ "$tries" -gt 30 ]; then
      echo "the check has left something behind:" >&2
      echo "$left" | grep check >&2 || true
      ! load check.txt || cat "$out/check.txt" >&2
      exit 1
    fi
    sleep 2
  done
  [ -z "$is_installed" ] || is_installed=clean
}

if [ "$kind" = simulator ]; then
  # What stands for the vault of a person, under the names of the real app.
  mkdir -p "$data/$real_folder/vault"
  for file in vault/main.db vault/passphrase.slot vault.lock running brightness; do
    echo "invented $file" >"$data/$real_folder/$file"
  done
  before="$(real_files)"
  run plant planted
fi
# What an earlier one that was broken off has left.
if [ "$id" = "$real_id" ]; then take_away; fi
run first "first start passed"
run second "second start passed"
if [ "$kind" = android ]; then ADB="$adb" sh tool/check_android_end.sh "$id" "$since"; fi
if [ "$id" = "$real_id" ]; then
  take_away
  mv "$out/said.txt" "$out/check.txt"
  if [ -z "$before" ]; then
    echo "there was no vault of the real app, or its files cannot be listed: nothing to compare"
  elif [ "$(real_files)" = "$before" ]; then
    echo "the files of the real app are as they were"
  else
    echo "the files of the real app are not as they were" >&2
    exit 1
  fi
fi
if [ "$kind" = simulator ]; then
  cp "$out/check.txt" "$out/said.txt"
  run compare untouched
  echo "its keys are as they were"
  mv "$out/said.txt" "$out/check.txt"
fi
if [ "$kind" != simulator ] && ! grep -q '^self-test: .* release build$' "$out/check.txt"; then
  echo "that was no release build" >&2
  exit 1
fi
grep -E 'self-test|passed' "$out/check.txt"
echo "the first start works here. The last page: $out/check-2.png"
