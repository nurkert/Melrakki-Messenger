#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs the real app on this computer against a real Matrix server, twice as a
# device of the user and once as a workplace device, and checks that its output
# contains no message:
#   sh tool/with_homeserver.sh sh tool/with_mail_server.sh sh tool/test_real_app.sh
# Without the mail servers it leaves out the account for mail.
# Needs a screen. On Linux without one, put xvfb-run before it.
set -eu
cd "$(dirname "$0")/../app"
sh ../tool/check_room.sh
case "$(uname -s)" in Darwin) device=macos ;; *) device=linux ;; esac
log="$(mktemp)"
names="$(mktemp -d)"
trap 'rm -rf "$log" "$names"' EXIT
run="$(date +%s)"
mail=
if [ -n "${MAIL_HOST:-}" ]; then
  mail="$(python3 -c 'import base64, json, os
e = os.environ
told = {"imaps": e["MAIL_IMAPS"], "smtps": e["MAIL_SMTPS"], "password": e["MAIL_PASSWORD"], "ca": open(e["MAIL_CA"]).read()}
print(base64.b64encode(json.dumps(told).encode()).decode())')"
fi
if [ "$device" = macos ]; then swiftc -o "$names/check" ../tool/check_accessibility.swift; fi
for part in first second workplace; do
  # In a small window the second run never shows the list.
  if [ "$part" = first ]; then list=Search; else list=; fi
  status=0
  if [ "$device" = macos ]; then
    rm -f "$names/over"
    # shellcheck disable=SC2086
    "$names/check" "$PWD/build/macos" "$names/over" Passphrase Message $list >"$names/result" &
    watcher=$!
  fi
  # On GitHub, Flutter would choose a report without the words checked below.
  flutter test integration_test/app_test.dart -d "$device" --name "$part run" --reporter expanded \
    --dart-define=HOMESERVER="$HOMESERVER" --dart-define=RUN="$run" --dart-define=MAIL="$mail" >"$log" 2>&1 || status=$?
  if [ "$status" -ne 0 ]; then
    [ "$device" != macos ] || kill "$watcher" 2>/dev/null || true
    cat "$log"
    exit "$status"
  fi
  if grep -i zebrafinch "$log"; then
    echo "the output of the $part run contains a message" >&2
    exit 1
  fi
  if ! grep -q 'All tests passed' "$log" || grep -q 'All tests skipped' "$log"; then
    cat "$log"
    echo "the $part run did not test anything" >&2
    exit 1
  fi
  if [ "$device" = macos ]; then
    touch "$names/over"
    status=0
    wait "$watcher" || status=$?
    cat "$names/result"
    [ "$status" -eq 0 ] || exit "$status"
  fi
  echo "$part run passed"
done
