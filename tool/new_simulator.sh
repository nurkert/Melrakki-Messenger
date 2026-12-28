#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes and starts a new simulator with the newest iOS that is here, and prints
# its ID. Whoever asked for it deletes it:
#   sh tool/new_simulator.sh NAME [small]
# The newest iPhone that this iOS knows, or the one with the smallest screen.
set -eu
choice="$(xcrun simctl list runtimes --json | python3 -c 'import json, sys
known = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["name"].startswith("iOS")]
newest = max(known, key=lambda r: [int(n) for n in r["version"].split(".")])
phones = [t["identifier"] for t in newest["supportedDeviceTypes"] if ".iPhone-" in t["identifier"]]
wanted = [t for t in phones if (".iPhone-SE-" in t if sys.argv[1] else t.split(".iPhone-")[-1].isdigit())]
number = lambda t: max(int(n) for n in "".join(c if c.isdigit() else " " for c in t).split())
print(max(wanted, key=number), newest["identifier"], newest["name"].replace(" ", "_"))' "${2:-}")"
name="$1"
# shellcheck disable=SC2086
set -- $choice
echo "${1##*.} with $3" >&2
simulator="$(xcrun simctl create "$name" "$1" "$2")"
echo "$simulator"
xcrun simctl boot "$simulator" >&2
xcrun simctl bootstatus "$simulator" -b >/dev/null
