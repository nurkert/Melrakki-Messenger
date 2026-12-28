#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs a package on the one Android device that is there:
# sh tool/install_apk.sh <file.apk>
#
# On the emulator of CI Android's own services have ended in the middle of this,
# several times on 28 December 2026. Only if they really did, it is asked once more, and
# the log says why they ended. Whatever Android itself refuses stays refused.
set -eu
adb="${ADB:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb}"
apk="$1"
services() { "$adb" shell pidof system_server 2>/dev/null | tr -d '\r'; }
before="$(services)"
if ! "$adb" install -r --no-streaming "$apk" >/dev/null; then
  sleep 5
  "$adb" logcat -d -b crash,system,main '*:E' | tail -80 >&2
  "$adb" shell df -h /data >&2 || true
  [ "$(services)" != "$before" ] || { echo "Android has not taken the package" >&2; exit 1; }
  echo "Android's own services have ended, once more" >&2
  calm=0 tries=0
  while [ "$calm" -lt 10 ]; do
    tries=$((tries + 1))
    [ "$tries" -le 90 ] || { echo "Android does not come back" >&2; exit 1; }
    sleep 2
    now="$(services)"
    if [ -n "$now" ] && [ "$now" = "$before" ] && "$adb" shell pm path android >/dev/null 2>&1; then
      calm=$((calm + 1))
    else
      calm=0
    fi
    before="$now"
  done
  "$adb" install -r --no-streaming "$apk" >/dev/null
fi
