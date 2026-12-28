#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with throwaway Matrix servers beside it that let people make an
# account in different ways:
#   sh tool/with_sign_up_servers.sh sh tool/check_app.sh app_matrix
# The command finds their addresses in SIGN_UP_CODE (an invitation code),
# SIGN_UP_TERMS (accepted terms), SIGN_UP_MAIL (a confirmed address), SIGN_UP_ALL
# (all three) and SIGN_UP_CAPTCHA (a captcha, which no app can solve), and in
# SIGN_UP_MAILS how to print the mails that were sent. They never leave the
# container. Each server has an administrator called "admin". Needs Docker.
set -eu
# v1.167.1, as in with_homeserver.sh
IMAGE=ghcr.io/element-hq/synapse@sha256:7349ce7195d8154b9aa1ba683cbae695d94b8eae172819bd3b372b94f2eb0550
PASSWORD=invented-password-of-a-test
PORT="${SIGN_UP_PORT:-28131}"
KINDS="code terms mail all captcha"
name="sign-up-$$"
folder="$(mktemp -d)"

stop() {
  docker rm -f -v "$name" >/dev/null 2>&1 || true
  rm -rf "$folder"
}
trap stop EXIT
trap 'exit 130' INT TERM

# The first part is the same for all, the rest is what the kind wants.
limit='{per_second: 1000, burst_count: 1000}'
mkdir -p "$folder/terms/en" "$folder/mails"
port=$PORT
for kind in $KINDS; do
  mkdir "$folder/$kind.d"
  case "$kind" in terms | all) resources='[client, consent]' ;; *) resources='[client]' ;; esac
  cat >"$folder/$kind.d/homeserver.yaml" <<YAML
server_name: localhost
public_baseurl: http://127.0.0.1:$port/
report_stats: false
signing_key_path: /servers/$kind.d/signing.key
media_store_path: /servers/$kind.d/media
pid_file: /servers/$kind.d/homeserver.pid
trusted_key_servers: []
database: {name: sqlite3, args: {database: /servers/$kind.d/homeserver.db}}
listeners:
  - {port: $port, type: http, bind_addresses: ["0.0.0.0"], resources: [{names: $resources}]}
enable_registration: true
registration_shared_secret: only-in-this-container
form_secret: only-in-this-container
macaroon_secret_key: only-in-this-container
rc_login: {address: $limit, account: $limit}
rc_registration: $limit
rc_registration_token_validity: $limit
rc_3pid_validation: $limit
YAML
  case "$kind" in code | all) cat >>"$folder/$kind.d/homeserver.yaml" <<YAML ;; esac
registration_requires_token: true
YAML
  case "$kind" in terms | all) cat >>"$folder/$kind.d/homeserver.yaml" <<YAML ;; esac
user_consent: {template_dir: /servers/terms, version: "1.0", require_at_registration: true, policy_name: Invented terms}
YAML
  # Only here: on the internet, terms alone keep nobody out.
  case "$kind" in terms) echo 'enable_registration_without_verification: true' >>"$folder/$kind.d/homeserver.yaml" ;; esac
  case "$kind" in mail | all) cat >>"$folder/$kind.d/homeserver.yaml" <<YAML ;; esac
registrations_require_3pid: [email]
email: {smtp_host: 127.0.0.1, smtp_port: 2525, enable_tls: false, notif_from: "nobody@example.test"}
YAML
  case "$kind" in captcha) cat >>"$folder/$kind.d/homeserver.yaml" <<YAML ;; esac
enable_registration_captcha: true
recaptcha_public_key: invented
recaptcha_private_key: invented
YAML
  port=$((port + 1))
done
echo '<!doctype html><title>Terms</title><p>Invented terms.</p>' >"$folder/terms/en/1.0.html"
echo '<!doctype html><title>Thanks</title><p>Accepted.</p>' >"$folder/terms/en/success.html"

# Takes every mail and keeps it as a file.
cat >"$folder/mail.py" <<'PYTHON'
import asyncio, itertools, pathlib

count = itertools.count()

async def talk(reader, writer):
    async def say(line):
        writer.write(line + b"\r\n")
        await writer.drain()
    await say(b"220 mail.test")
    while line := await reader.readline():
        word = line[:4].upper()
        if word == b"DATA":
            await say(b"354 go on")
            text = await reader.readuntil(b"\r\n.\r\n")
            pathlib.Path(f"/servers/mails/{next(count):04}").write_bytes(text)
        await say(b"221 bye" if word == b"QUIT" else b"250 fine")
        if word == b"QUIT":
            break
    writer.close()

async def main():
    async with await asyncio.start_server(talk, "127.0.0.1", 2525) as server:
        await server.serve_forever()

asyncio.run(main())
PYTHON

cat >"$folder/start.sh" <<SH
set -eu
python /servers/mail.py &
for kind in $KINDS; do
  config=/servers/\$kind.d/homeserver.yaml
  (python -m synapse.app.homeserver --generate-keys -c \$config
   exec python -m synapse.app.homeserver -c \$config) >/servers/\$kind.d/log 2>&1 &
done
wait
SH
chmod -R a+rX "$folder"

sh "$(dirname "$0")/pull_images.sh" "$IMAGE"
docker create --name "$name" -p "127.0.0.1:$PORT-$((PORT + 4)):$PORT-$((PORT + 4))" \
  --entrypoint sh "$IMAGE" /servers/start.sh >/dev/null
docker cp -q "$folder/." "$name:/servers"
docker start "$name" >/dev/null

port=$PORT
for kind in $KINDS; do
  tries=0
  until curl -fs "http://127.0.0.1:$port/_matrix/client/versions" >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ "$tries" -gt 120 ]; then
      echo "the server for $kind did not start" >&2
      docker exec "$name" tail -20 "/servers/$kind.d/log" >&2 || docker logs "$name" >&2
      exit 1
    fi
    sleep 0.5
  done
  docker exec "$name" register_new_matrix_user -u admin -p "$PASSWORD" -a \
    -c "/servers/$kind.d/homeserver.yaml" "http://127.0.0.1:$port" >"$folder/log" 2>&1 ||
    { cat "$folder/log" >&2; exit 1; }
  eval "$kind=http://127.0.0.1:$port"
  port=$((port + 1))
done
status=0
# shellcheck disable=SC2154
SIGN_UP_CODE="$code" SIGN_UP_TERMS="$terms" SIGN_UP_MAIL="$mail" SIGN_UP_ALL="$all" SIGN_UP_CAPTCHA="$captcha" \
  SIGN_UP_MAILS="docker exec $name sh -c 'cat /servers/mails/* 2>/dev/null || true'" "$@" || status=$?
exit "$status"
