#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Refuses to build when little of the disk is free. A build that runs out of
# room does not always fail: tools that try something and take every fault for
# a "no" go on, and the app that comes out ends when it is used.
# Called by the scripts beside it and by the builds of all systems but Android
# and Windows, which ask in app/android/build.gradle.kts and
# app/windows/CMakeLists.txt.
set -eu
need="${ROOM_NEEDED_GB:-5}"
# Where the build is written, and where its tools put their own files.
for place in "$(dirname "$0")" "${TMPDIR:-/tmp}"; do
  free=$(df -Pk "$place" | awk 'NR == 2 { print int($4 / 1048576) }')
  if [ "$free" -lt "$need" ]; then
    echo "error: Only $free GB of the disk are free, and a build needs $need. On a full disk" \
      "libraries are built wrongly without a word. Make room first." >&2
    exit 75
  fi
done
