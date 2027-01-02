#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Everything that must hold for the app code: generated files, format, analysis, tests, coverage.
# Tests against a real homeserver run only through tool/with_homeserver.sh.
#   sh tool/check_app.sh                      all of it
#   sh tool/check_app.sh changed              what the changes since main can break
#   sh tool/check_app.sh static app_core app  these parts; "static" is everything but the tests
#   sh tool/check_app.sh rest                 the tests of all packages but app_matrix and app,
#                                             which CI runs beside it because they take longest
#   sh tool/check_app.sh app_matrix:1/2       the first half of its test files. Its coverage is counted
#                                             with that of the others: tool/check_coverage.py
# TEST_JOBS is how many test files run at once; without it, Flutter and Dart choose.
set -eu
cd "$(dirname "$0")/.."
sh tool/check_room.sh
all="$(ls packages) app"
[ $# -gt 0 ] || set -- static $all
parts=
for part in "$@"; do
  case "$part" in
    changed) parts="$parts $(python3 tool/changed_parts.py)" ;;
    rest) for name in $all; do case "$name" in app_matrix | app) ;; *) parts="$parts $name" ;; esac; done ;;
    static | app) parts="$parts $part" ;;
    *:*) [ -d "packages/${part%%:*}" ] && python3 tool/share_of_tests.py "${part%%:*}" "${part#*:}" >/dev/null || exit 64
      parts="$parts $part" ;;
    *) [ -d "packages/$part" ] || { echo "there is no part \"$part\"" >&2; exit 64; }; parts="$parts $part" ;;
  esac
done
echo "parts:$parts"

(cd app && flutter gen-l10n)
sh tool/fetch_vodozemac.sh
jobs=${TEST_JOBS:+--concurrency=$TEST_JOBS}
tested=
for part in $parts; do
  echo "== $part"
  # Which test files: none named means all.
  files=
  case "$part" in *:*) files=$(python3 tool/share_of_tests.py "${part%%:*}" "${part#*:}"); part=${part%%:*} ;; esac
  if [ "$part" = static ]; then
    python3 tool/generate_brand.py --check
    python3 tool/test_release_tools.py
    python3 tool/test_dart_test.py
    python3 tool/generate_tokens.py --check
    python3 tool/generate_icons.py --check
    python3 tool/generate_scenes.py --check
    sh tool/generate_app_icon.sh --check
    python3 tool/generate_headers.py --check
    python3 tool/check_l10n.py
    dart format --output none --set-exit-if-changed app/lib app/test app/integration_test packages tool
    flutter analyze --no-pub app packages tool
    continue
  fi
  dir=packages/$part
  [ "$part" != app ] || dir=app
  # Without a server its tests against one are left out, and much stays unseen.
  if [ -n "$files" ]; then
    echo "coverage of $part is not checked: only a share of its tests runs"
  elif [ "$part" = app_matrix ] && [ -z "${HOMESERVER:-}" ]; then
    echo "coverage of app_matrix is not checked: no homeserver"
  elif [ "$part" = app_mail ] && [ -z "${MAIL_HOST:-}" ]; then
    echo "coverage of app_mail is not checked: no mail server"
  else
    tested="$tested $part"
  fi
  if [ -f "$dir/native/Cargo.toml" ]; then
    # Those of rustup, which follow rust-toolchain.toml there.
    bin="${CARGO_HOME:-$HOME/.cargo}/bin"
    (cd "$dir/native" && RUSTC="$bin/rustc" "$bin/cargo" test --release --locked --quiet)
  fi
  find "$dir/test" -name '*_test.dart' 2>/dev/null | grep -q . || continue
  # shellcheck disable=SC2086
  if grep -q 'sdk: flutter' "$dir/pubspec.yaml"; then
    (cd "$dir" && flutter test --no-pub $jobs --coverage --reporter failures-only $files)
  else
    (cd "$dir" && python3 ../../tool/dart_test.py dart test $jobs --coverage-path=coverage/lcov.info --reporter failures-only $files)
  fi
  # The screens with the real mail below them need the same servers. In CI the app itself is tested without them.
  if [ "$part" = app_mail ] && [ -n "${MAIL_HOST:-}" ]; then
    case " $parts " in *" app "*) ;; *)
      (cd app && flutter test --no-pub $jobs --reporter failures-only test/mail_server_test.dart test/mail_hands) ;;
    esac
  fi
done
# shellcheck disable=SC2086
[ -z "$tested" ] || python3 tool/check_coverage.py $tested
