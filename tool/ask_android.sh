#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Asks the one Android device that is there for something that its own services do:
# sh tool/ask_android.sh <what adb gets, such as: shell am start …>
#
# On the emulator of CI Android's own services have ended in the middle of this,
# several times on 28 December 2026. Only if they really did, it is asked once more, and
# the log says why they ended. Whatever Android itself refuses stays refused.
set -eu
adb="${ADB:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb}"
pause="${ANDROID_PAUSE:-2}" # Only the tests wait for less.
# None at all is an answer too: then they have ended.
services() { { "$adb" shell pidof system_server 2>/dev/null || true; } | tr -d '\r'; }
before="$(services)"
code=0
"$adb" "$@" >/dev/null || code=$?
[ "$code" -ne 0 ] || exit 0
sleep "$pause"
sleep "$pause"
"$adb" logcat -d -b crash,system,main '*:E' | tail -80 >&2 || true
"$adb" shell df -h /data >&2 || true
[ "$(services)" != "$before" ] || { echo "Android has not done it, code $code: $*" >&2; exit 1; }
echo "Android's own services have ended, once more: $*" >&2
calm=0 tries=0
while [ "$calm" -lt 10 ]; do
  tries=$((tries + 1))
  [ "$tries" -le 90 ] || { echo "Android does not come back" >&2; exit 1; }
  sleep "$pause"
  now="$(services)"
  if [ -n "$now" ] && [ "$now" = "$before" ] && "$adb" shell pm path android >/dev/null 2>&1; then
    calm=$((calm + 1))
  else
    calm=0
  fi
  before="$now"
done
"$adb" "$@" >/dev/null
