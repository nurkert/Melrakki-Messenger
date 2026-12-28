#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command that asks another computer for something, up to five times:
# servers now and then refuse one request, also with 403, and give the next one.
#   sh tool/again.sh docker pull <image>
# Only for downloads. A test or a check that fails has a reason to be found.
set -u
[ $# -gt 0 ] || { echo "usage: sh tool/again.sh <command> [arguments]" >&2; exit 64; }
wait=${AGAIN_WAIT:-2}
for try in 1 2 3 4 5; do
  "$@" && exit 0
  status=$?
  [ "$try" -lt 5 ] || break
  echo "$1 failed with $status, try $try of 5; again in $wait s" >&2
  sleep "$wait"
  wait=$((wait * 3))
done
exit "$status"
