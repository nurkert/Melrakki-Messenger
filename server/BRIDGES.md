# Bridges on your own server

Settings for whoever runs a Matrix server with bridges that people use through this app. The page for those people is [docs/BRIDGES.md](../docs/BRIDGES.md). How to install a bridge is described by [its authors](https://docs.mau.fi/bridges/); this page only says what to set and why.

All of it belongs into the `config.yaml` of each bridge. Restart the bridge afterwards. Where a section exists already, change the line in it: a second section of the same name does not work.

## What this is based on

| Bridge | Version |
|---|---|
| WhatsApp, Signal, Telegram, LinkedIn, Messenger, Instagram | mautrix v26.11 (`v0.2611.0`, for Instagram `ig-v0.2611.0`), of 16 November 2026, on the framework mautrix-go 0.33.0 |
| Discord | mautrix-discord 0.7.7, of the older generation, with another configuration file |
| Server | Synapse 1.167.1 |

Names and standard values come from the example configurations of exactly these programs. **Tried** means: with the [simulated bridge](README.md#simulated-bridge), which is built on the same framework, and this Synapse. **Read** means: in the source, the example configuration or the documentation, and not run. Nothing here was tried with a real account at a service. Other homeservers were not tried at all. After an update, compare the new example configuration.

## In short

| Setting | Without it | Standard | State |
|---|---|---|---|
| [`self_sign`](#let-the-bridge-sign-its-device) | Nothing arrives that is written in the app | Off | Tried |
| [Encryption](#encryption) | Bridged chats are readable on the server | Off | Tried |
| [Double puppeting](#double-puppeting) | An invitation for each chat, own messages from the phone come from a stranger | Off | Tried in the reference server |
| [`message_status_events`](#say-what-became-of-a-message) | The app cannot say "arrived at" | Off | Tried |
| [History](#history) | Chats begin empty | Off | Read |
| [Permissions](#permissions) | Nobody can sign in | Examples only | `user` tried, `admin` read |

## Let the bridge sign its device

```yaml
encryption:
  self_sign: true
```

**What it does:** the bridge makes an identity for its bot and signs its own device with it. The app gives keys only to devices that are signed. Without this it gives the bridge none, so the bridge cannot read what is written, and the app says "Does not reach … yet" in every chat.

**What it costs:** nothing in daily use. The recovery key of the bot lies in the database of the bridge (`kv_store`, entry `recovery_key`). If you delete that database, the bot gets a new identity and the app asks everybody once whether that is right, so tell them. By the comment in the example configuration the signing then fails without the latest version of MSC4190.

It can be switched on at any time. The bridge signs at its next start; what was written before stays unread and can be sent again. Tried, with `msc4190` and without it.

**Discord 0.7.7 has no such setting** and also answers without encryption. The app does not sign in with it.

If the setting cannot be changed, somebody can compare the key of the bridge by hand in the app, on each device. The app has the query for the bridge's database.

## Encryption

This is what the reference server uses:

```yaml
encryption:
  allow: true
  default: true
  require: true
  self_sign: true
  msc4190: true
  verification_levels:
    receive: cross-signed-tofu
    send: cross-signed-tofu
    share: cross-signed-tofu
```

| Line | What it does | What it costs |
|---|---|---|
| `allow`, `default` | The bridge can encrypt, and does so in every chat it makes | Chats made before stay as they are |
| `require` | The bridge drops what comes without encryption | An app that does not encrypt cannot be used there |
| `msc4190` | The bridge makes its device in a newer way. Needed with the Matrix Authentication Service | Synapse 1.141 or later. Older ones need `io.element.msc4190: true` in the registration of the bridge and `msc3202_device_masquerading: true` under `experimental_features` (read) |
| `verification_levels` | Only confirmed devices of a user get keys (`receive`), may write (`send`) and may ask for keys (`share`) | A new device can do nothing in bridged chats until it is confirmed. The bridge remembers the first identity of each user: **whoever resets their identity is locked out** until you change the database of the bridge (read in its documentation) |

The standard for `receive` and `send` is `unverified`. Then a device that somebody added to an account unnoticed gets the messages too.

Encryption reaches up to the bridge. Whoever runs it can read everything that goes through. Keep `pickle_key`, the database and the logs of the bridge as safe as the chats themselves; the logs can contain telephone numbers (read).

## Double puppeting

**What it does:** the bridge may act as your user on your own server. New chats are there at once and not as an invitation each. What you write on your phone stands on your side here. Private chats are marked as private, and pinned and muted chats come over, by default only when the chat is made. Archived chats of WhatsApp need `network.archive_tag: m.lowpriority` as well (read); the app then folds them away with its quiet chats, and does so with every chat that has this tag.

**What it costs:** one token that can act as every user of your server that the file names. Whoever has it can read and write as them. Limit `regex` to those who use bridges, and protect the file like a password.

A registration for the server, here `doublepuppet.yaml`. Make two long random values, for example with `openssl rand -hex 32`:

```yaml
id: doublepuppet
url: null
as_token: "<first random value>"
hs_token: "<second random value>"
sender_localpart: "<another random name>"
rate_limited: false
namespaces:
  users:
    - regex: '@.*:example\.org'
      exclusive: false
```

Name it in `homeserver.yaml` of Synapse and restart it:

```yaml
app_service_config_files:
  - /data/registrations/doublepuppet.yaml
```

And in each bridge:

```yaml
double_puppet:
  secrets:
    example.org: "as_token:<first random value>"
```

`example.org` is the part of your user IDs behind the colon. The [authors' page](https://docs.mau.fi/bridges/general/double-puppeting.html) has more. Discord 0.7.7 has other names for this (`login_shared_secret_map`); that was not looked at further.

The bot also knows a command with which each user can hand it an access token instead. Do not recommend it: the token opens the whole account and goes through a chat.

## Say what became of a message

```yaml
matrix:
  message_status_events: true
  delivery_receipts: true
```

| Line | What it does | What it costs |
|---|---|---|
| `message_status_events` | The bridge says of each message whether the service took it, tries again or refused it, with the reason. The app shows "arrived at …", "Not sent to …" and what helps. It also reports refused changes that are silent otherwise (read) | One or two more events for each message (read). They are not encrypted: your server sees state and reason |
| `delivery_receipts` | The bot marks a message as read once the service has it. The app shows "arrived at …" | No more events. By itself it says nothing about refusals: a message that the bridge drops without a word then only lacks the "arrived". The server keeps the newest receipt alone, so after a restart older messages lack it too |

If you want only one, take `message_status_events`. Both together were tried, and neither. With neither, the app learns only of failures, from the notices of the bot; `message_error_notices` is on by default and should stay on.

## History

Before anybody signs in for the first time:

```yaml
backfill:
  enabled: true
  max_initial_messages: 2000
```

**What it does:** a new chat begins with its last messages. The bridge brings them only when it makes the chat. A Matrix server cannot put older ones in later, and the app cannot fetch them yet either.

**What it costs:** a longer first import, and more data on your server. The standard is 50 messages, and off.

Each under `network`, all read and not tried:

| Bridge | Setting | What it does |
|---|---|---|
| WhatsApp | `history_sync: {request_full_sync: true}` | Asks the phone for a year instead of three months, at the sign-in |
| Telegram | `sync: {create_limit: -1}` | Makes all chats at the start. The standard is the last 15 |
| LinkedIn | `sync: {create_limit: 0}` | The same. The standard is the last 10 |
| Signal | None | The transfer of the history is offered on the phone when linking, and has to be accepted there |

## Permissions

```yaml
bridge:
  permissions:
    "example.org": user
```

`user` is enough for everything in this app. Leave out the lines of the example that you do not need, and never write `"*": user`: then anybody on any Matrix server could use your bridge.

**Nobody should become an admin for old messages.** `encryption.allow_key_sharing` is on by default. A bridge then gives the keys of old messages to a new device, but only to its admins (tried). In the source, `admin` also means: run every command as any other user, delete all chats of the bridge, and get the keys of every bridged chat, also of those one is not in. For everybody else the key backup brings old messages, once an older device has been online. Only whoever runs the bridge should have this right.

`allow_key_sharing: false` takes this way from the admins too. The app does not need it.

## Names

The app takes endings such as "(WA)" away by itself, so nothing has to be set. **Only if one person alone uses the bridge** it can show the names from their address book. Everybody else on the bridge would see them too. Read, not tried:

```yaml
network:
  # WhatsApp
  displayname_template: '{{or .FullName .BusinessName .PushName .Phone .RedactedPhone "Unknown user"}}'
```

```yaml
network:
  # Signal
  displayname_template: '{{or .Nickname .ContactName .ProfileName .PhoneNumber .Username "Unknown user"}}'
```

## Leave these as they are

| Setting | Why |
|---|---|
| `bridge.bridge_matrix_leave: false` | With `true`, leaving a chat here also leaves the group at the service. The app cannot see this setting. It only says that one normally stays, and that some servers pass the leaving on |
| `bridge.cleanup_on_logout`, off | With `delete` for lost sessions, all chats would go when the service signs the bridge out |
| `bridge.split_portals: false` | Cannot be taken back, by its own comment |
| `encryption.delete_keys`, all off | A bridge that has deleted keys may not understand apps that still use an old one |

## The provisioning API

**The app does not use it today.** It signs in and starts chats through an encrypted chat with the bot. The code for the API is there and was tried with the simulated bridge, but no screen opens it. So do not open it to the internet for this app.

It is on by default, on the port of the bridge, below `/_matrix/provision/`. What it opens:

- **`provisioning.shared_secret`** acts for every user of the bridge. Never give it to anybody or to an app.
- **`provisioning.allow_matrix_auth: true`**, the standard, lets a user in with a Matrix token, for their own accounts: sign in, sign out, list contacts, start chats.
- A bridge can write an OpenID token into its log when its check fails (tried).

To switch it off, if no other program of yours needs it:

```yaml
provisioning:
  shared_secret: disable
```

To use it with another program, put a reverse proxy with HTTPS in front, and pass on only `/_matrix/provision/`. For OpenID tokens the bridge must reach your homeserver at a public address with a valid certificate; it refuses private addresses (tried, [prototype 5](../docs/prototypes/05-openid-bridges.md)). A real proxy with a certificate was not tried.

## The first sign-in

The app shows a bridge by itself only once it has made a chat for the user. Before that the user opens "Chats from other services" and presses "Look for connections". The app then asks this server for the usual names of the bots, such as `@whatsappbot:example.org`, and shows what is there. After a yes the user signs in on the page of the service. Tried with the simulated bridge, not with a real one.

- **Leave the bots their usual names,** and let the registration file of the bridge reserve them (`exclusive: true`, the standard). Then the server confirms that the name belongs to a program.
- **With another name** give your users the full address of the bot. They enter it under "Enter an address".

Users of other apps write `login` to the bot in an encrypted private chat. Nobody else may be in it.

## Discord

The bridge 0.7.7 cannot be used with this app now: it cannot sign its device and answers without encryption. Its API accepts only the secret for all users, which the app never asks for. A successor on the newer framework is in development. What happens until then is an [open decision](../docs/BRIDGES_OPEN.md#decisions).

## Linux: the window for sign-in pages

The app shows the page of a service with WebKitGTK (`libwebkit2gtk-4.1`). The engine's own sandbox is on where the system allows it, as on Debian. Ubuntu 24.04 does not, and there the page opens without it.
