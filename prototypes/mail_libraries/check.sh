#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Everything of this prototype that a computer can repeat. Needs Rust and the servers:
#   sh tool/with_mail_server.sh sh prototypes/mail_libraries/check.sh
# CUTS is the number of cut connections for each way of asking for changes, 1000 without it.
set -eu
cd "$(dirname "$0")"
(cd native && cargo build --release --locked)
dart pub get --enforce-lockfile
dart analyze .
# One file after the other: they share the servers.
dart test -j1
mkdir -p build
dart compile exe bin/hostile.dart -o build/hostile
dart run bin/memory.dart build/hostile
