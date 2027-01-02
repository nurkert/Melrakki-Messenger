#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes a vault of a released Debian package for app/test/former, with invented
# people on a server that is thrown away. Needs Docker. Nothing opens on the
# screen of this computer.
#   sh tool/former_vault.sh start <package.deb>  a computer with the app and a server
#   sh tool/former_vault.sh shot <picture.png>   what its screen shows now
#   sh tool/former_vault.sh press <x> <y>        a place on that picture
#   sh tool/former_vault.sh type <text>          slowly, as a hand does
#   sh tool/former_vault.sh key <name>           such as Return
#   sh tool/former_vault.sh finish <name>        ends the app and packs the vault
#   sh tool/former_vault.sh stop                 throws everything away
# The pages change from version to version, so somebody has to look where to
# press: choose a passphrase, type the recovery key from the picture, and sign in
# as "anna" with "invented-pass-1" at "localhost:8448". Open a chat, begin a text
# and leave it. Afterwards add the vault to app/test/former/vaults.json.
set -eu
cd "$(dirname "$0")/.."
desk=former-vault-desk
server=former-vault-server
# The same as in tool/with_homeserver.sh.
SYNAPSE=ghcr.io/element-hq/synapse@sha256:7349ce7195d8154b9aa1ba683cbae695d94b8eae172819bd3b372b94f2eb0550

usage() {
  sed -n 's/^#   //p' "$0" >&2
  exit 64
}
inside() { docker exec -i -e DISPLAY=:7 "$desk" "$@"; }
stop() { docker rm -f "$desk" "$server" >/dev/null 2>&1 || true; }

start() {
  [ -f "$1" ] || usage
  stop
  # If the rest fails, nothing is left.
  trap stop EXIT
  sh tool/pull_images.sh "$SYNAPSE"
  # shellcheck disable=SC2016
  docker run -d --name "$server" -e CONFIG='server_name: localhost
report_stats: false
signing_key_path: /tmp/signing.key
media_store_path: /tmp/media
pid_file: /tmp/homeserver.pid
trusted_key_servers: []
database: {name: sqlite3, args: {database: /tmp/homeserver.db}}
listeners:
  - {port: 8008, type: http, bind_addresses: ["127.0.0.1"], resources: [{names: [client]}]}
enable_registration: true
enable_registration_without_verification: true
rc_message: {per_second: 1000, burst_count: 1000}' --entrypoint sh "$SYNAPSE" -c '
    printf "%s\n" "$CONFIG" > /tmp/homeserver.yaml
    python -m synapse.app.homeserver --generate-keys -c /tmp/homeserver.yaml
    exec python -m synapse.app.homeserver -c /tmp/homeserver.yaml' >/dev/null
  docker run -d --name "$desk" --network "container:$server" debian:13 sleep infinity >/dev/null
  docker cp -q "$1" "$desk:/tmp/app.deb"
  inside sh -eu <<'END'
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -qq --no-install-recommends xvfb xauth xdotool procps dbus \
  imagemagick openssl ca-certificates socat python3 /tmp/app.deb >/dev/null 2>&1
useradd -m tester
# The app speaks to no server without TLS, so this one gets a certificate that
# only this computer trusts.
mkdir /root/tls && cd /root/tls
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 30 -subj /CN=invented >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -keyout s.key -out s.csr -subj /CN=localhost >/dev/null 2>&1
echo 'subjectAltName=DNS:localhost,IP:127.0.0.1' > names
openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile names -out s.crt >/dev/null 2>&1
cat s.crt s.key > s.pem
cp ca.crt /usr/local/share/ca-certificates/invented.crt
update-ca-certificates >/dev/null
socat OPENSSL-LISTEN:8448,fork,reuseaddr,cert=s.pem,verify=0 TCP:127.0.0.1:8008 >/dev/null 2>&1 &
cat > /tmp/people.py <<'PEOPLE'
import json, time, urllib.request
def call(method, path, body=None, token=None):
    request = urllib.request.Request(
        "http://127.0.0.1:8008/_matrix/client/" + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type": "application/json",
                 **({"Authorization": "Bearer " + token} if token else {})})
    return json.load(urllib.request.urlopen(request))
for _ in range(120):
    try:
        call("GET", "versions")
        break
    except OSError:
        time.sleep(0.5)
def person(name):
    return call("POST", "v3/register", {
        "username": name, "password": "invented-pass-1",
        "auth": {"type": "m.login.dummy"}})["access_token"]
anna, ben = person("anna"), person("ben")
for name in ("Garden", "Choir", "Hut"):
    room = call("POST", "v3/createRoom",
                {"name": name, "invite": ["@anna:localhost"]}, ben)["room_id"]
    call("POST", f"v3/join/{room}", {}, anna)
    for i in range(40):
        call("PUT", f"v3/rooms/{room}/send/m.room.message/{name}{i}",
             {"msgtype": "m.text", "body": f"{name} message {i}"},
             ben if i % 2 else anna)
PEOPLE
python3 /tmp/people.py
# A program installs under the name of its package.
dpkg-deb -f /tmp/app.deb Package > /tmp/name
Xvfb :7 -screen 0 1280x900x24 >/dev/null 2>&1 &
sleep 2
su tester -c "DISPLAY=:7 LIBGL_ALWAYS_SOFTWARE=1 dbus-run-session -- $(cat /tmp/name) >/tmp/app.log 2>&1 &"
END
  trap - EXIT
  echo "The app starts. Look at it with: sh tool/former_vault.sh shot <picture.png>"
}

finish() {
  # An ending in order, so that no message is half written.
  inside sh -eu <<'END'
pkill -TERM -u tester -f "$(cat /tmp/name)" || true
sleep 5
main="$(find /home/tester -name app.db | head -1)"
[ -n "$main" ] || { echo "there is no vault" >&2; exit 1; }
cd "$(dirname "$main")/.."
# What SQLite makes again. The times and owners say nothing and would only
# change the file.
tar --exclude='*-shm' --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
  -czf /tmp/vault.tar.gz vault
END
  docker cp -q "$desk:/tmp/vault.tar.gz" "app/test/former/$1.tar.gz"
  ls -l "app/test/former/$1.tar.gz"
}

case "${1:-}-$#" in
  start-2) start "$2" ;;
  shot-2)
    inside import -window root /tmp/shot.png
    docker cp -q "$desk:/tmp/shot.png" "$2"
    ;;
  press-3) inside xdotool mousemove "$2" "$3" click 1 ;;
  type-2) inside xdotool type --delay 150 "$2" ;;
  key-2) inside xdotool key "$2" ;;
  finish-2) finish "$2" ;;
  stop-1) stop ;;
  *) usage ;;
esac
