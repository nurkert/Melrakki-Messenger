#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Closes the window of the real app, and looks whether it goes on, tells about a
# new message and comes back:
#   sh tool/test_notices.sh
# On Linux it needs dunst, openbox, wmctrl, xdotool and libxss1, and a screen of
# its own, because it ends every dunst:
#   dbus-run-session -- xvfb-run -a sh tool/test_notices.sh
set -eu
cd "$(dirname "$0")/../app"
sh ../tool/check_room.sh
case "$(uname -s)" in
  Darwin) exec flutter test integration_test/notices_test.dart -d macos --reporter expanded ;;
esac
settings="$(mktemp -d)"
windows=
trap '[ -z "$windows" ] || kill "$windows" 2>/dev/null || true; pkill -x dunst || true; rm -rf "$settings"' EXIT
# Nothing goes by itself, and the settings of the person are not read.
mkdir "$settings/dunst"
printf '[urgency_low]\ntimeout = 0\n[urgency_normal]\ntimeout = 0\n' >"$settings/dunst/dunstrc"
export XDG_CONFIG_HOME="$settings"
openbox >/dev/null 2>&1 &
windows=$!
dunst >/dev/null 2>&1 &
flutter test integration_test/notices_test.dart -d linux --reporter expanded
