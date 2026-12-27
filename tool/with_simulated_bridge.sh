#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with a throwaway copy of the reference server beside it, which
# has only the simulated bridge, and removes everything afterwards:
#   sh tool/with_simulated_bridge.sh sh -c 'cd packages/app_matrix && flutter test test/integration/simulated_bridge_test.dart'
# The command finds the address of Synapse in SIMULATED_BRIDGE and in HOMESERVER.
# The server name is matrix.test, the bot is @examplebot:matrix.test, and
# everybody can register, so that somebody can take the name of a bot.
# Needs Docker, Python 3 and openssl. SIMULATED_PORT is the port on 127.0.0.1.
set -eu
[ $# -gt 0 ] || { echo "usage: sh tool/with_simulated_bridge.sh <command> [arguments]" >&2; exit 64; }
cd "$(dirname "$0")/.."
port="${SIMULATED_PORT:-28128}"
# Docker Desktop sees the files of the user, but not always the temporary ones.
folder="$(mktemp -d "$PWD/server/throwaway-XXXXXX")"
export COMPOSE_PROJECT_NAME="simulated-$$" COMPOSE_FILE="compose.yaml:throwaway.yaml"

compose() { (cd "$folder" && docker compose "$@"); }
stop() {
  # setup.py may not have come far enough for the values that Compose wants.
  RUN_AS="${RUN_AS:-0}" POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-none}" \
    compose --profile '*' down -v --rmi local --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$folder"
}
trap stop EXIT
trap 'exit 130' INT TERM

cp -R server/compose.yaml server/setup.py server/config server/simulated "$folder"
cat > "$folder/throwaway.yaml" <<YAML
# Beside anything else: another port, and no fixed network.
services:
  synapse: {ports: !override ["127.0.0.1:$port:8008"]}
  simulated: {ports: !reset []}
networks:
  default:
    ipam: !reset null
YAML
free='{per_second: 1000, burst_count: 1000}'
# The app goes on at the address that the server names after the sign-in.
sed -i.bak -e 's/^enable_registration: false$/enable_registration: true/' \
  -e "s#127.0.0.1:18008#127.0.0.1:$port#" "$folder/config/homeserver.yaml.in"
rm "$folder/config/homeserver.yaml.in.bak"
cat >> "$folder/config/homeserver.yaml.in" <<YAML

enable_registration_without_verification: true
rc_registration: $free
rc_message: $free
rc_room_creation: $free
rc_invites: {per_room: $free, per_user: $free, per_issuer: $free}
YAML

# Joined, because set -e does not end what stands before "||".
(
  cd "$folder" &&
    RUN_AS=0 POSTGRES_PASSWORD=none docker compose build -q simulated &&
    python3 setup.py simulated >/dev/null &&
    docker compose up -d --wait --quiet-pull
) || { compose logs --tail 20 >&2 || true; exit 1; }

status=0
SIMULATED_BRIDGE="http://127.0.0.1:$port" HOMESERVER="http://127.0.0.1:$port" "$@" || status=$?
exit "$status"
