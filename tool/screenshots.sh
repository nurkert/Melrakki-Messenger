#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Draws the pictures of the app in docs/screenshots: the real widgets with invented accounts, without
# a server, a screen or the network. app/test/gallery_test.dart says what they show.
#   sh tool/screenshots.sh              draws all of them, says which changed, and removes what is no
#                                       longer made. Commit docs/screenshots afterwards
#   sh tool/screenshots.sh try <name>   draws only pictures with this name, into build/screenshots
#   sh tool/screenshots.sh check        only says which of the committed ones look different
set -eu
cd "$(dirname "$0")/.."
drawn=$PWD/build/screenshots
rm -rf "$drawn"
mkdir -p "$drawn"
(cd app && flutter gen-l10n > /dev/null)
draw() {
  # The same clock everywhere; the day itself stands in app/test/support/story.dart.
  (cd app && TZ=UTC GALLERY=$drawn flutter test --no-pub --reporter failures-only test/gallery_test.dart "$@")
}
case "${1:-}" in
  "") draw && dart tool/pack_screenshots.dart "$drawn" ;;
  check) draw && dart tool/pack_screenshots.dart "$drawn" --check ;;
  try) draw --plain-name "${2:?which one?} " && ls "$drawn"/*.png ;;
  *) echo "there is no \"$1\"; see the first lines of this script" >&2; exit 64 ;;
esac
