#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Sees that a build of this system refuses, before it compiles anything, when
# too little of the disk is free:
#   sh tool/test_check_room.sh linux|windows|macos|apk
#   sh tool/test_check_room.sh ios --no-codesign
set -eu
cd "$(dirname "$0")/../app"
export ROOM_NEEDED_GB=999999
if said="$(flutter build "$@" --release 2>&1)"; then
  echo "it was built without room" >&2
  exit 1
fi
# CMake breaks its lines.
said="$(echo "$said" | tr -s '\r\n ' '   ')"
case "$said" in
  *"Make room first"*) echo "without room $1 is not built" ;;
  *) echo "$said" >&2; echo "it failed for another reason" >&2; exit 1 ;;
esac
