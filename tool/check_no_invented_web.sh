#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# A release must not hold the way in which tests lead a page to an invented
# service with a certificate of its own:
#   sh tool/check_no_invented_web.sh FOLDER_OF_THE_BUILD
set -eu
[ -d "$1" ] || { echo "there is no build in $1" >&2; exit 1; }
# A folder without the plugin would pass as well.
grep -rqaE 'WebPlugin|web_plugin_register' "$1" || { echo "the plugin is not in $1" >&2; exit 1; }
if grep -rlaE 'inventedService(Port|Certificate|Keeps)' "$1"; then
  echo "the build takes the certificate of a test" >&2
  exit 1
fi
