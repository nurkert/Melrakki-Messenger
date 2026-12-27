#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Inside a container with WebKitGTK, Xvfb and strace; the folder "web" is at /web:
#   docker run --rm --init -v "$PWD:/web:ro" IMAGE sh /web/linux/run.sh
set -eu
ulimit -c 0
c++ -std=c++17 /web/linux/main.cc $(pkg-config --cflags --libs webkit2gtk-4.1) -o /tmp/web
python3 /web/service.py /tmp/service 40065 &
sleep 2
export NO_AT_BRIDGE=1 HOME=/root LANG=C.UTF-8
marker='marker-(session|visible|storage|cache|database|answer|authorization|track|request|file)'
look() {
  echo "-- $1: files with a value"
  # Not the program, the server and this script, which hold the words themselves.
  find / \( -path /proc -o -path /sys -o -path /web -o -path /tmp/service -o -path /usr -o -path /dev \) -prune -o -type f -newer /tmp/web -print0 |
    xargs -0 grep -laE "$marker" 2>/dev/null | grep -v '^/tmp/\(web\|log\|calls\)' || echo none
  grep -rlaE "$marker" /dev/shm 2>/dev/null || true
}
tries=$(sed -n 's/^    "\([a-z0-9-]*\)": .*/\/try\/\1/p' /web/service.py)
echo "== a certificate that nobody trusts"
dbus-run-session -- xvfb-run -a /tmp/web 40065 "" /ok 2>&1 | grep -E 'CERT|ADDRESS'
: >/tmp/service/seen
dbus-run-session -- xvfb-run -a strace -f -qq -s 200 -e trace=open,openat,openat2,creat -o /tmp/calls \
  /tmp/web 40065 /tmp/service/service.pem /login /look /permissions new /look $tries 2>&1 | cat
look "ended"
echo "-- files opened for writing"
grep -E 'O_(WRONLY|RDWR|CREAT)|creat\(' /tmp/calls | grep -v ' = -1' | grep -oE '"[^"]*"' | sort | uniq -c | grep -vE '/dev/|/proc/|/tmp/\.X' | head -40
echo "-- left"
grep -E 'hit|elsewhere|"http:' /tmp/service/seen || echo none
grep -o '"report".*' /tmp/service/seen
# Killed in the middle.
dbus-run-session -- xvfb-run -a /tmp/web 40065 /tmp/service/service.pem /login /look /ok /ok /ok /ok >/tmp/log 2>&1 &
sleep 11
look "open"
pkill -9 -x web || true
sleep 1
look "killed"
