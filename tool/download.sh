#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Downloads one file and keeps it only with the right checksum:
#   sh tool/download.sh <address> <file> <SHA-256>
set -eu
[ $# = 3 ] || { echo "usage: sh tool/download.sh <address> <file> <SHA-256>" >&2; exit 64; }
trap 'rm -f "$2.part"' EXIT
sh "$(dirname "$0")/again.sh" curl -fsSL --connect-timeout 20 --max-time 300 -o "$2.part" "$1"
echo "$3  $2.part" | shasum -a 256 -c - >/dev/null 2>&1 || { echo "wrong checksum for $1" >&2; exit 1; }
mv "$2.part" "$2"
