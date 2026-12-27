#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Signs in on the page of an invented service with the real web engine of this
# system, and looks for what is left of it on the disk:
#   sh tool/test_web.sh
# Needs openssl and a screen. On Linux without one, put xvfb-run before it:
#   dbus-run-session -- xvfb-run -a sh tool/test_web.sh
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# For this run only. The app takes the first, and only in a debug build.
for name in service other; do
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=www.service.test" -keyout "$work/$name.key" \
    -out "$work/$name.pem" -addext "extendedKeyUsage=serverAuth" \
    -addext "subjectAltName=DNS:service.test,DNS:*.service.test,DNS:foreign.test,DNS:*.foreign.test,DNS:www.service.test.foreign.test" \
    2>/dev/null
done
one_line() { base64 <"$1" | tr -d '\n'; }
set -- --debug --target integration_test/web_test.dart \
  --dart-define=WEB_PORT="${WEB_PORT:-0}" \
  --dart-define=WEB_CERTIFICATE="$(one_line "$work/service.pem")" \
  --dart-define=WEB_KEY="$(one_line "$work/service.key")" \
  --dart-define=WEB_OTHER="$(one_line "$work/other.pem")" \
  --dart-define=WEB_ONLY="${WEB_ONLY:-}"
# The tests as a program of its own, which starts by itself.
if [ "$(uname -s)" = Darwin ]; then
  (cd app && flutter build macos "$@")
  # A copy, in which the system leaves the check of this certificate to the app,
  # and which never comes to the front by itself: somebody may be at work.
  # Without it App Transport Security refuses every one that it does not know.
  cp -R app/build/macos/Build/Products/Debug/app.app "$work/app.app"
  bundle="$work/app.app"
  codesign -d --entitlements - --xml "$bundle" >"$work/rights.plist" 2>/dev/null
  rule=":NSAppTransportSecurity:NSExceptionDomains"
  /usr/libexec/PlistBuddy \
    -c "Add $rule:service.test:NSIncludesSubdomains bool true" \
    -c "Add $rule:service.test:NSExceptionAllowsInsecureHTTPLoads bool true" \
    -c "Add :LSUIElement bool true" "$bundle/Contents/Info.plist"
  codesign --sign - --force --entitlements "$work/rights.plist" "$bundle"
  program="$bundle/Contents/MacOS/app"
else
  (cd app && flutter build linux "$@")
  program="$(echo app/build/linux/*/debug/bundle/app)"
fi
# tool/check_no_invented_web.sh searches a release for this word. If that is not
# in the native code of this build, the search is worthless.
if [ "$(uname -s)" = Darwin ]; then native="$bundle/Contents/MacOS"; else native="$(dirname "$program")/lib/libapp_web_engine.so"; fi
grep -rqa inventedServiceCertificate "$native" || { echo "the word to search for is not here" >&2; exit 1; }
"$program" >"$work/log" 2>&1 &
app=$!
trap 'kill "$app" 2>/dev/null || true; rm -rf "$work"' EXIT
seconds=0
until grep -q 'All tests passed!\|Some tests failed' "$work/log"; do
  seconds=$((seconds + 1))
  if [ "$seconds" -gt 900 ] || ! kill -0 "$app" 2>/dev/null; then break; fi
  sleep 1
done
cat "$work/log"
if ! kill -0 "$app" 2>/dev/null; then
  status=0
  wait "$app" || status=$?
  echo "the app is gone: status $status" >&2
fi
grep -q 'All tests passed!' "$work/log" || { echo "no result, or a bad one, after $seconds seconds" >&2; exit 1; }
