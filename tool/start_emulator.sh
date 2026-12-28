#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# For CI on Linux with KVM: starts an Android emulator without a window and
# waits until it is ready. Pages of memory have 16 KB in it, as on new devices.
# An emulator that does not come up is started once more; that says nothing
# about the app.
set -eu
image="${1:-system-images;android-35;google_apis_ps16k;x86_64}"
sudo chmod 666 /dev/kvm
# Its tools do not agree on a folder by themselves.
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
tools="$ANDROID_HOME/cmdline-tools/latest/bin"
yes 2>/dev/null | "$tools/sdkmanager" --install emulator platform-tools "$image" >/dev/null
echo no | "$tools/avdmanager" create avd --force --name check --package "$image" --device pixel_7 >/dev/null
adb="$ANDROID_HOME/platform-tools/adb"
for try in 1 2; do
  "$ANDROID_HOME/emulator/emulator" -avd check -no-window -no-audio -no-boot-anim -no-snapshot \
    -gpu swiftshader_indirect -memory 3072 -cores 3 >emulator.log 2>&1 &
  process=$!
  tries=0
  while [ "$tries" -lt 120 ]; do
    if [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] &&
      "$adb" shell pm path android >/dev/null 2>&1; then
      # Android says that it has started, and may still start its own services
      # again after that. Then everything that is asked for in between breaks off.
      # So the same process has to answer for 20 s.
      services() { "$adb" shell pidof system_server 2>/dev/null | tr -d '\r'; }
      before="$(services)" calm=0
      while [ "$calm" -lt 10 ] && [ "$tries" -lt 120 ]; do
        sleep 2
        now="$(services)"
        if [ -n "$now" ] && [ "$now" = "$before" ] && "$adb" shell pm path android >/dev/null 2>&1; then
          calm=$((calm + 1))
        else
          calm=0
        fi
        before="$now"
        tries=$((tries + 1))
      done
      [ "$calm" -eq 10 ] || break
      "$adb" shell input keyevent 82
      # A service of Google crashed there once, and the window that says so stood
      # above the app. Whether ours crashes is looked up in the log instead:
      # check_android_end.sh.
      "$adb" shell settings put global hide_error_dialogs 1
      echo "the emulator is ready"
      exit 0
    fi
    kill -0 "$process" 2>/dev/null || break
    tries=$((tries + 1))
    sleep 2
  done
  echo "the emulator did not come up, try $try" >&2
  tail -20 emulator.log >&2
  kill "$process" 2>/dev/null || true
  sleep 5
done
exit 1
