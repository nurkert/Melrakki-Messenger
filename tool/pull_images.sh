#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches the images of Docker that are not here yet: sh tool/pull_images.sh <image> …
set -eu
for image in "$@"; do
  docker image inspect "$image" >/dev/null 2>&1 ||
    sh "$(dirname "$0")/again.sh" docker pull --quiet "$image" >/dev/null
done
