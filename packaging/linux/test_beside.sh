#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Two channels on one computer, for one person, at the same time, inside a clean container, as root:
#   test_beside.sh <file.deb of one channel> <file.deb of the other>
# Each has its own window, files and entry in the menu, and taking one away leaves the other as it was.
set -eu
export DEBIAN_FRONTEND=noninteractive
one=$(dpkg-deb -f "$1" Package)
other=$(dpkg-deb -f "$2" Package)
[ "$one" != "$other" ] || { echo "both are the same package" >&2; exit 1; }
apt-get update -qq
apt-get install -qq --no-install-recommends xvfb xauth xdotool procps dbus > /dev/null

echo "== both are installed"
apt-get install -qq --no-install-recommends "$1" "$2" > /dev/null
dpkg -L "$one" | sort > /tmp/one
dpkg -L "$other" | sort > /tmp/other
for file in $(comm -12 /tmp/one /tmp/other); do
  [ -d "$file" ] || { echo "both have the file $file" >&2; exit 1; }
done

useradd -m tester
cat > /tmp/both.sh <<'S'
set -eu
start() {
  "$1" > "/tmp/$1.log" 2>&1 &
  process=$!
  for _ in $(seq 1 30); do
    window=$(xdotool search --onlyvisible --pid "$process" 2>/dev/null | head -n 1) && [ -n "$window" ] && break
    sleep 1
  done
  [ -n "${window:-}" ] || { cat "/tmp/$1.log"; echo "no window of $1"; exit 1; }
  sleep 3
  # The second one of the same channel would only have shown the first and ended.
  kill -0 "$process" || { cat "/tmp/$1.log"; echo "$1 ended by itself"; exit 1; }
}
start "$1"; first=$process; first_window=$window
if [ $# -gt 1 ]; then
  start "$2"
  kill -0 "$first" || { echo "$1 ended when $2 began"; exit 1; }
  a=$(xdotool getwindowname "$first_window"); b=$(xdotool getwindowname "$window")
  echo "windows: $a, $b"
  [ "$a" != "$b" ] || { echo "nobody can tell the windows apart"; exit 1; }
  kill "$process"
  wait "$process" 2>/dev/null || true
fi
kill "$first"
wait "$first" 2>/dev/null || true
S
begin() { su tester -c "LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a dbus-run-session -- sh /tmp/both.sh $*"; }

echo "== both run at the same time"
begin "$one" "$other"
# Each has made its lock file in a folder of its own.
find ~tester/.local/share -name vault.lock | sort > /tmp/locks
cat /tmp/locks
[ "$(wc -l < /tmp/locks)" -eq 2 ] || { echo "the two do not have a folder each" >&2; exit 1; }

echo "== one goes, the other stays"
# What stands for the vault of a person, in the folders of both.
for lock in $(cat /tmp/locks); do
  mkdir -p "$(dirname "$lock")/vault"
  echo "invented" > "$(dirname "$lock")/vault/invented"
done
chown -R tester: ~tester
content() { find ~tester/.local/share -path '*/vault/invented' -exec sha256sum {} + | sort; }
content > /tmp/before
apt-get purge -qq "$one" > /dev/null
content | cmp - /tmp/before
# Not looked at while a vault seems to be there: the other one starts with its own folder only.
for lock in $(cat /tmp/locks); do rm -r "$(dirname "$lock")/vault"; done
begin "$other"
echo "Both live side by side on $(. /etc/os-release && echo "$PRETTY_NAME")."
