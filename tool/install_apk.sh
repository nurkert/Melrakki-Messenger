#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Installs a package on the one Android device that is there:
# sh tool/install_apk.sh <file.apk>
set -eu
exec sh "$(dirname "$0")/ask_android.sh" install -r --no-streaming "$1"
