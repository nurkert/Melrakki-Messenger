#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs, starts, updates and removes a .deb inside a clean container, as root.
# Usage: test_deb.sh <file.deb> <newer file.deb>
set -eu
export DEBIAN_FRONTEND=noninteractive
name=$(dpkg-deb -f "$1" Package)
apt-get update -qq
apt-get install -qq --no-install-recommends xvfb xauth xdotool desktop-file-utils appstream procps dbus > /dev/null
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var -o -path /run \) -prune -o -type f -print | sort > /tmp/before

echo "== install"
apt-get install -qq --no-install-recommends "$1" > /dev/null
desktop-file-validate /usr/share/applications/*.desktop
# A mistake there, and no software centre shows the app. Without the network: the addresses are not asked.
appstreamcli validate --no-net "/usr/share/metainfo/$(basename "$(dirname "$(readlink -f "/usr/bin/$name")")").metainfo.xml"
# Whoever looks for the licences of the libraries can read them.
zcat "/usr/share/doc/$name/NOTICES.gz" | grep -q "GNU AFFERO GENERAL PUBLIC LICENSE"
ldd "/usr/lib/$(basename "$(dirname "$(readlink -f "/usr/bin/$name")")")/app" | grep "not found" && exit 1

echo "== start as a normal user"
useradd -m tester
cat > /tmp/start.sh <<'S'
"$1" > /tmp/out.log 2>&1 &
pid=$!
for _ in $(seq 1 30); do
  window=$(xdotool search --onlyvisible --pid "$pid" 2>/dev/null | head -n 1) && [ -n "$window" ] && break
  sleep 1
done
[ -n "${window:-}" ] || { cat /tmp/out.log; echo "no window appeared"; exit 1; }
echo "window: $(xdotool getwindowname "$window")"
sleep 3
# "Get started", then "Later". That asks for the keyring, which is not there, and an error that is not caught ends the app.
sleep 5
xdotool mousemove --window "$window" 1010 418 click 1
sleep 5
xdotool mousemove --window "$window" 1010 472 click 1
for _ in $(seq 1 20); do
  grep -q "libsecret_error" /tmp/out.log && break
  kill -0 "$pid" || { cat /tmp/out.log; echo "the app ended when it asked for the keyring"; exit 1; }
  sleep 1
done
grep -q "libsecret_error" /tmp/out.log || { echo "nobody asked for the keyring: are the buttons somewhere else?"; exit 1; }
# A second start ends by itself and leaves one window, the first one.
timeout 20 "$1" > /tmp/second.log 2>&1 || { cat /tmp/second.log; echo "the second copy did not end"; exit 1; }
test "$(xdotool search --onlyvisible --name "$(xdotool getwindowname "$window")" | wc -l)" -eq 1
kill -0 "$pid" || { cat /tmp/out.log; echo "the app ended by itself"; exit 1; }
kill "$pid"
# It ends in order, so the next start has nothing to say about it.
wait "$pid" || { cat /tmp/out.log; echo "the app did not end in order"; exit 1; }
S
su tester -c "LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a dbus-run-session -- sh /tmp/start.sh $name"

echo "== the engine for the page of a service comes with the recommended package"
engine="$(dirname "$(readlink -f "/usr/bin/$name")")/lib/libapp_web_engine.so"
ldd "$engine" | grep -q "libwebkit2gtk.*not found" || { echo "it is there already, so nothing was tried without it"; exit 1; }
apt-get install -qq --no-install-recommends "$(dpkg-deb -f "$1" Recommends)" > /dev/null
if LD_LIBRARY_PATH="$(dirname "$engine")" ldd "$engine" | grep "not found"; then exit 1; fi

echo "== update"
apt-get install -qq --no-install-recommends "$2" > /dev/null
test "$(dpkg-query -W -f '${Version}' "$name")" = "$(dpkg-deb -f "$2" Version)"
su tester -c "LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a dbus-run-session -- sh /tmp/start.sh $name"

echo "== remove"
# The program lies in a folder named after the permanent ID, not after the package.
id=$(basename "$(dirname "$(readlink -f "/usr/bin/$name")")")
apt-get purge -qq "$name" > /dev/null
if dpkg -L "$name" 2>/dev/null | grep .; then exit 1; fi
find / -xdev \( -path /proc -o -path /sys -o -path /tmp -o -path /var -o -path /run \) -prune -o -type f -print | sort > /tmp/after
# A package never touches what a person has at home. All the app may have put
# there before the first set-up are the empty files that keep two copies apart.
find ~tester/.local/share \( -name vault.lock -o -name running.lock \) -size 0 > /tmp/locks
if comm -13 /tmp/before /tmp/after | grep -vxFf /tmp/locks | grep -i "$name\|messenger\|$id"; then
  echo "files were left behind"
  exit 1
fi
echo "All steps passed on $(. /etc/os-release && echo "$PRETTY_NAME")."
