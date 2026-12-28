# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/server-dark.svg"><img src="../brand/headers/server-light.svg" alt="Reference server" width="830"></picture><rp>Reference server</rp>

A complete local homeserver for tests: Synapse, PostgreSQL and the mautrix bridges for WhatsApp, Signal, Telegram, Messenger, Instagram, LinkedIn and Discord, with the settings that section 3a of the [plan](../docs/PLAN.md) requires. Images are pinned by digest. Every port is bound to `127.0.0.1`; there is no federation. It is not meant to be put on the internet as it is.

```sh
./setup.py                      # once: secrets and configuration into .env and data/
                                # or only some: ./setup.py whatsapp simulated
docker compose up -d --wait     # ready in about 15 seconds
docker compose down             # stop, keep everything
docker compose down -v && rm -rf data .env    # start over
```

Needs Docker with Compose, Python 3 and `openssl`. `.env` and `data/` hold secrets and are ignored by Git; the files in `config/` contain placeholders only.

| Service | Address on this machine | Provisioning API |
|---|---|---|
| Synapse | `http://127.0.0.1:18008` | |
| WhatsApp | `http://127.0.0.1:18318` | `/_matrix/provision/v3/...` |
| Signal | `http://127.0.0.1:18328` | same |
| Telegram | `http://127.0.0.1:18317` | same |
| Messenger (`meta`) | `http://127.0.0.1:18319` | same |
| Instagram | `http://127.0.0.1:18320` | same |
| LinkedIn | `http://127.0.0.1:18321` | same |
| Discord | `http://127.0.0.1:18322` | an older one of its own |
| Simulated | `http://127.0.0.1:18323` | as WhatsApp |

The server name is `matrix.test`. Create a user:

```sh
docker compose exec synapse register_new_matrix_user -c /data/homeserver.yaml http://127.0.0.1:8008
```

## Accounts made in the app

Melrakki makes accounts by itself where a server lets apps register and asks for nothing but a name and a password, an invitation code, accepted terms or a confirmed email address, in any combination. The reference server above allows none of it. For a server of your own on the internet, invitation codes are the way:

```yaml
# homeserver.yaml of Synapse
enable_registration: true
registration_requires_token: true
```

Never set `enable_registration_without_verification` there: everybody could make accounts, and strangers would soon use the server for spam. Terms alone keep nobody out either.

An administrator makes a code with the [admin API](https://element-hq.github.io/synapse/latest/usage/administration/admin_api/registration_tokens.html). This one is for one person and seven days; the answer holds the code as `token`:

```sh
curl -X POST https://matrix.example.org/_synapse/admin/v1/registration_tokens/new \
  -H "Authorization: Bearer $ADMIN_TOKEN" \
  -d "{\"uses_allowed\": 1, \"expiry_time\": $(( ($(date +%s) + 604800) * 1000 ))}"
```

`GET /_synapse/admin/v1/registration_tokens` lists the codes, `DELETE …/registration_tokens/<code>` takes one back. Leave the paths under `/_synapse/admin` closed to the internet and run this on the server itself.

To ask for a confirmed address instead, set `registrations_require_3pid: [email]` and the `email` section. To ask for accepted terms, use `user_consent` with `require_at_registration: true`; `public_baseurl` has to be HTTPS, because Melrakki opens no other terms. A captcha leads out of the app.

**With the Matrix Authentication Service** in front of Synapse no app can register: accounts are made on its own page, which Melrakki opens in the browser. Invitation codes are a setting of the service there (`account.registration_token_required`), made with `mas-cli manage issue-user-registration-token`. Signing in with a password in the app works as long as `passwords.enabled` is on.

`sh tool/with_sign_up_servers.sh <command>` starts a throwaway server for each of these ways.

## Simulated bridge

`simulated/` is a bridge to an invented service called Example, built on the same framework as the real ones, so its bot (`@examplebot:matrix.test`, prefix `!ex`) says the same sentences. It needs no account anywhere and is set up only on request: `./setup.py simulated`. `simulated/bridge/main.go` lists its ways to sign in and what it accepts: the code `12345` and the password `right horse`. A person called `nobody` does not exist, `broken` fails, and `expire` ends the session. The person who stands for an account is called `lid-` and its number, as at WhatsApp. The bridges do not act for users whose name begins with `alone`, so a chat of theirs has a person of the bridge for the user too.

`with_bridge.py` runs a command beside a throwaway copy with this bridge, on ports of its own; the tests of `app_matrix` that need a real bot use it:

```sh
python3 server/with_bridge.py sh -c 'cd packages/app_matrix && flutter test test/integration/bridge_api_test.dart test/integration/simulated_bridge_test.dart'
```

With `BRIDGE_SELF_SIGN=false` before it the bridge does not sign its device, like many that somebody runs; `bridge_reach_test.dart` needs that. With `BRIDGE_REPORTS=true` it says of each message what became of it; `message_reports_test.dart` runs with it and without. In a private chat of this bridge the other person repeats what the bridge could read.

What all bots say is recorded and compared by [`dialogues/`](dialogues/README.md).

The mail servers for tests are apart from all this, in [`mail/`](mail/README.md).

## Good to know

- **`encryption.self_sign: true` is needed for every bridge.** Without it the app gives the bridge no keys, so nothing arrives that is written there, and the app says so. It can be switched on later: the bridge signs its device at the next start, and what was written before stays unread. Tried with the framework 0.33.0 and Synapse 1.167.1, with `msc4190` and without it.
- **Old messages on a new device.** A bridge gives the keys of old messages only to its admins (`"@you:example.org": admin` in `bridge.permissions`), and only with `encryption.allow_key_sharing: true`, which is the default. Read in its source, an admin can also run every command as any other user (`sudo`), delete all chats of the bridge, and get the keys of every bridged chat, also of those they are not in. So nobody but whoever runs the bridge should have it, and it is not worth it just to read old messages. For everybody else the key backup brings them, once an older device has been online. Tried with the framework 0.33.0.
- **Meta is two bridges.** The project ships Messenger and Instagram as two programs with a bot, database and registration each.
- **OpenID tokens.** A bridge checks them at `https://matrix.test:8448`, found and verified like any federated server. Therefore Synapse has a TLS listener that offers only this endpoint, its self-signed certificate is added to the bridges' trusted roots, and the Docker network uses a documentation range (`198.51.100.0/24`): the bridges refuse private addresses. A real homeserver needs a public address and a valid certificate as seen from the bridges.
- **Discord** still has an older framework: another configuration file, other commands, and a device that it cannot sign itself.
- **Telegram** starts with placeholder API keys and lists its login flows. A real login needs keys from <https://my.telegram.org/apps> in `data/telegram/config.yaml`.
- **Rate limits** for signing in are raised, because all test clients share one address. Do not copy that to a real server.
- **HTTPS** for the provisioning API needs a reverse proxy, which is not part of this setup.
- The bridges run with `-n`: they do not rewrite `config.yaml`. After an update of an image compare the new defaults.
