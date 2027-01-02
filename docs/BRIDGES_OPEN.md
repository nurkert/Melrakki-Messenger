# Bridges: what nobody has tried

Nothing on this page counts as done. The page for people who use the app is [BRIDGES.md](BRIDGES.md), the settings are in the [guide for bridges](../server/BRIDGES.md). Whoever tries something ticks its box here, with version of app and bridge and the day. Never write down a server, a name, a number or a message.

## Tried only without a real service

| What | Where it was tried |
|---|---|
| Finding bridges, one question for all, a changed identity | Synapse and the simulated bridge |
| Signing in by number, code to scan, password and page | An invented bot on the screens, and the simulated bridge |
| The window for a page of a service | An invented service, with the real engines of macOS and Linux and in a simulator of an iPhone. Not on Wayland, not on a real Ubuntu desktop |
| The page that stays open while a code is fetched | A simulator of an iPhone |
| Codes to scan | A computer read the drawn codes. No camera has |
| A bridge that cannot read what is written, and `self_sign` | The simulated bridge |
| Arrived, not sent, send again | The simulated bridge and an invented server. Files, voice messages and stickers that go again: not at all |
| Clean names, and what a chat can do | Descriptions from the source of the bridges, and the simulated bridge |
| Starting chats and groups | The screens with an invented bot, the simulated bridge without screens |
| Joining by link | An invented bot only: the simulated bridge cannot do it |
| Blocking somebody, accepting a request | The simulated bridge without screens, and the screens with invented answers. At no service |
| Quiet chats | Synapse. A bridge that marks an archived chat: only read |
| A chat that its bridge has replaced | An invented server only |
| Two accounts at one service | An invented bot only |
| Finding a bridge by its name or address, and the first sign-in there | The simulated bridge without screens, the screens with invented answers |
| Several bridges for one service, and bridges on another server | Invented answers only |
| The provisioning API | The simulated bridge, by tests. No screen opens it |
| What the real bridges say | Recorded without an account, up to the first contact with the service |
| Homeservers other than Synapse, screen readers by ear | Not at all |

## Only with real accounts

### By service

A dash means that it does not exist there.

| | WhatsApp | Signal | Telegram | Messenger | Instagram | LinkedIn |
|---|---|---|---|---|---|---|
| Sign in with a code to scan | ☐ | ☐ | ☐ | – | – | – |
| Sign in with a number | ☐ | – | ☐ | – | – | – |
| Sign in on the page | – | – | – | ☐ | ☐ | ☐ (Linux) |
| Sign in with name and password | – | – | – | ☐ | ☐ | ☐ |
| Second factor, code from another app | – | – | ☐ | ☐ | ☐ | ☐ |
| Security check of the service | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| What is said when the service waits for something in its own app | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Signing in again keeps account and chats, "Not connected" goes | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Signing out, and the chats stay | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Private chats show only the person, with a clean name | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| "arrived at", and a refusal with the right reason | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Changing, deleting and reacting within the limits of the table | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Pictures, files, voice messages, stickers | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Starting a chat, by each thing the table names | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Making a group, and how long it takes | ☐ | ☐ | ☐ | ☐ | ☐ | ☐ |
| Joining by link | ☐ | – | ☐ | – | – | – |
| A link opens in the service's app, the chat then appears here | – | ☐ | – | – | – | – |

Discord is missing: the app does not sign in there, see the first decision.

### By device

| | iPhone | Android | Mac | Linux | Windows |
|---|---|---|---|---|---|
| The question for all bridges, and the chats after it | ☐ | ☐ | ☐ | ☐ | ☐ |
| Sign in with a number or a password | ☐ | ☐ | ☐ | ☐ | ☐ |
| Show a code that a phone scans | ☐ | ☐ | ☐ | ☐ | ☐ |
| The page of Instagram and of Messenger works in the window, on Apple systems in lockdown mode | ☐ | – | ☐ | ☐ | – |
| The page of LinkedIn | – | – | – | ☐ | – |
| The page stays open while a code is fetched from another app | ☐ | – | ☐ | ☐ | – |
| The hint to use another device is right | ☐ | ☐ | ☐ | – | ☐ |
| A code does not show in the app switcher | ☐ | ☐ | – | – | – |
| Links of Signal open the right app | ☐ | ☐ | ☐ | ☐ | ☐ |
| With a screen reader | ☐ | ☐ | ☐ | ☐ | ☐ |

### By server

- ☐ `self_sign` switched on at a real bridge that ran without it: old chats, new messages, sending again
- ☐ The query for the key of a bridge, at a bridge of an older version
- ☐ Double puppeting, history and names as in the guide
- ☐ A bridge set up anew: the question comes once, and one yes is enough
- ☐ An identity reset by a user, with `cross-signed-tofu`
- ☐ A reverse proxy with a certificate in front of the provisioning API
- ☐ The first sign-in at a bridge that has made no chat yet: found by its name, or by its address
- ☐ Two bridges for one service on one server, and a new chat through each of them
- ☐ A bridge on another server

## Missing in the app

- ☐ Choosing servers and channels of Discord
- ☐ Sharing confirmed bridges between the devices of a user
- ☐ Loading messages that are older than what the bridge brought
- ☐ Leaving a group, muting and archiving so that it counts at the service too: the pinned bridges take none of it from Matrix without a setting that the app cannot see, or not at all
- ☐ Taking over the chats that are pinned at a service
- ☐ A sign-in with a code that outlives leaving the app on a phone
- ☐ A screen that uses the provisioning API
- ☑ Names from the contacts of the system, or of a vCard file on Linux and Windows
- ☐ The number of somebody whom WhatsApp knows only by an internal number, from the API of the bridge

## Decisions

For the maintainer. None is taken.

1. ☐ **Discord 0.7.7.** Allow a readable chat with its bot, clearly marked, which also needs `require: false` at the bridge? Or wait for the successor? Until then the app does not sign in there.
2. **The window for sign-in pages** ([prototype 17](prototypes/17-web-sign-in.md)):
   - ☐ A script of ours that reads headers of requests on Mac and iPhone. Without it, LinkedIn's page works on Linux only.
   - ☐ Android: two exceptions to the rules of the window, or another device as now.
   - ☐ Windows: WebView2, a new package from Microsoft.
   - ☐ Security checks in frames of other companies, such as Instagram's. The window refuses them now.
   - ☐ Lockdown mode on Apple systems: keep it, though a service may not work in it?
   - ☐ Ubuntu 24.04: ship an AppArmor profile, open no page there, or go on without the engine's sandbox as now.
3. ☑ **Names from the address book:** a piece of its own, asked for on 2027-01-01.
4. ☐ **A bridge that does not sign its device:** how loud the app is about it.
5. ☐ **Blocking at the service:** the app asks each time now, with "Only here" first. Keep it so?
6. ☐ **Chats of an account that the user signed out themselves** say "Not connected" now, without a card. Keep it?
