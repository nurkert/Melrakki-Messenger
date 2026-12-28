#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fails if Android has noted that an app crashed or did not answer, and shows
# what: sh tool/check_android_end.sh <application ID> [since, as the log says it]
# The emulator of CI hides the windows that would say so, see start_emulator.sh.
set -eu
adb="${ADB:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb}"
id="$1" since="${2:-}"
# Not in the pipe: a phone that does not answer must not look like one without a crash.
crashes="$("$adb" logcat -d -b crash ${since:+-T "$since"})"
events="$("$adb" logcat -d -b events ${since:+-T "$since"})"
# Only where Android says who it was: another app that ends can name ours in its
# message. The ID as a whole, since that of the check begins like that of the
# app. Behind a colon stands a process of its own.
name="$(printf '%s' "$id" | sed 's/\./\\./g')"
crashed="$(echo "$crashes" | grep -E "(Process: |Cmdline: |>>> )$name([:,[:space:]]|\$)" || true)"
silent="$(echo "$events" | grep -E "am_(anr|crash) *: *\[[0-9]+,[0-9]+,$name[:,]" || true)"
[ -n "$crashed$silent" ] || exit 0
echo "$id crashed or did not answer:" >&2
printf '%s\n' "$silent" "$crashes" | tail -60 >&2
exit 1
