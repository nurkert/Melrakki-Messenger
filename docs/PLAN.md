# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/plan-dark.svg"><img src="../brand/headers/plan-light.svg" alt="Implementation plan" width="830"></picture><rp>Implementation plan</rp>

As of 2026-12-24. Confirmed by the maintainer; progress is in `docs/STATUS.md`.

## 1. What Melrakki is

A Matrix client in which every message lands with a person or a thing, whether it came through WhatsApp, Signal, Telegram, Matrix or email.

- **People:** one entry per human, even if they write through several services.
- **Mail:** senders such as shops or utilities. Mails that belong together become one object, such as an order.
- **Topics:** collections across senders, such as travel.

**Matrix and email come first.** Melrakki is a full Matrix client and a full email client, each complete without the other and without a single bridge. A native Matrix chat is the normal case. Bridges are a layer around it that is connected and removed while the app runs, and that feels as native as the service allows.

Target platforms, first priority: **iOS (with iPadOS), macOS, Linux desktop**. Then Windows and Android. All five build in CI from the start so nothing blocks them; polish and releases follow the priority.

## 2. Architecture

A Dart workspace of small packages. Dependencies only point inward to `app_core`; a CI test enforces it.

| Package | Job |
|---|---|
| `app_core` | Domain model (conversation, person, message, object, capability), pure Dart interfaces |
| `app_vault` | Keys, lock, encrypted database |
| `app_matrix` | Adapter around the Matrix SDK, sync, verification, rooms, attachments |
| `app_bridges` | Finding bridges, connectors, profiles, capabilities, native sign-in |
| `app_mail` | IMAP, SMTP, MIME, rendering, OpenPGP |
| `app_mail_native` | The Rust libraries that read mails, behind a small C interface |
| `app_player` | Plays video, sound and voice messages with the player of each system, records voice messages, everything in memory |
| `app_streams` | Rules, suggestions, objects built from mails |
| `app_ai` | Provider interface, local inference, transcription, model files. Created when stage 1b first needs it |
| `app_ui` | Design system, own components |
| `app_web` | Shows the page of a service in the web engine of each system, with a profile that is gone afterwards. Asks before anything opens and knows no rules itself |
| `app` | Composition, navigation, platform code |

Libraries: `matrix` (Famedly) with `vodozemac`, `sqlite3` with SQLCipher, `flutter_secure_storage`, `riverpod`, `re2`, and `enough_mail` (MPL-2.0) behind our own interface, at least 3.0.0 because older versions have serious security bugs. Only its low-level IMAP and SMTP clients are used, and only `app_mail/lib/src/server` may name it: a layer of our own opens the connection, bounds what a server can send, ends every call and keeps the words of the server out of logs. [Prototype 15](prototypes/15-mail-libraries.md) says why. It brings `basic_utils`, `encrypter_plus`, `pointycastle`, `asn1lib` and `enough_convert`; their cryptography serves functions that Melrakki does not call. The version is fixed to 3.0.0, the newest that was old enough on 2027-01-01; the next ones repair faults that the layer keeps away. `xml`, which comes with it, reads the settings that a provider has published. If the library fails, a Rust one for IMAP takes its place.

The squares of a code to scan are worked out by `qr` (BSD-3-Clause, needs only `meta`, pinned): a small library that has long existed for exactly this, while one with widgets would bring a drawing of its own. Melrakki draws the squares itself. Nothing in the app reads codes or pictures of them.

Pictures are read by Flutter and written by `image`; `mime` names the type of a file. `blurhash_dart` has had no release since 2023. It stays because it only turns a short text into a tiny picture and back, and that text is checked for its length and its number of parts first. If it breaks, a preview without a blurhash takes its place.

For video and sound: AVPlayer on Apple systems, GStreamer (LGPL-2.1, from the Linux distribution, not shipped by us), Media3 (Apache-2.0) on Android, `record` (BSD-3-Clause) for the microphone, and `libogg`, `libopus`, `libopusenc` and `opusfile` (all BSD-3-Clause) for voice messages. A build hook downloads the sources of these four, checks their SHA-256 and compiles them. No scanner watches them, so their releases are checked by hand before each of ours.

**UI library:** none off the shelf. forui, shadcn_ui and Material give Melrakki the look of other apps. We build about 25 components of our own on Flutter's primitives for focus, keyboard and screen readers.

### Matrix first, bridges around it

- `app_matrix` knows no bridge and no service. `app_bridges` adds to a Matrix room what it knows about it: service, person, capabilities. Without that, a room is simply a Matrix chat.
- `app_bridges` depends on `app_core` only and defines the narrow interfaces that it needs: for chats and for what can be learned about bots (members, bridge markers, profiles, identities), for the encrypted place of its records, and for HTTPS and the tokens that go with it. `app_matrix` implements them and depends on `app_bridges` for that alone; `app` joins them.
- A bridge can be connected, lose its connection or disappear at any time. Its chats keep their history and say what is missing; Matrix chats and mail notice nothing.
- Interface, lanes, search and notices work with capabilities, so a further service needs no change there. A service is an open text value, never an enumeration or the key of stored data.
- No Matrix feature is left out or weakened because a bridge lacks it. It is missing only in that bridge's chats.
- A test starts the app without bridges and without mail and runs the checks of stages 1a and 1b.

### The name can change

The product name may have to change, for example after a trademark objection. So it is a setting, not part of the structure.

**The name lives in one file,** `brand.yaml`: full name, short name for the place under the icon, package name, description, website, repository address, and paths to logo and icons. A small generator writes it into the platform projects, the Linux packages, the store texts and the website. CI fails if generated files are out of date.

**Neutral everywhere else:**

- Folders and Dart packages are named by their job (`app_core`, `app_mail`), and the main program's internal name is `app`. The prefix also avoids a clash with the public `matrix` package.
- Classes, tokens, database tables, environment variables and CI jobs do not contain the name. Shared components start with `App`, such as `AppButton`.
- Translated texts use the placeholder `{appName}`.

**Permanent IDs never contain the name,** because changing them later would lose data, sign-ins or updates: app ID, app group, keychain group, data directories, database and file formats, our own Matrix event and account data types, the login redirect scheme, the push app ID and the keys for signing updates. They are fixed once in `ids.yaml` and are based on a neutral domain the maintainer controls for the long term. The redirect scheme has to be that domain backwards, because servers refuse any other; `tool/generate_brand.py` checks it. That domain is chosen in stage 0, before the first build stores real data.

**Some visible places do carry the name** and have a prepared way to change it:

| Place | On a rename |
|---|---|
| Linux package names | The new package replaces the old one; an empty transitional package keeps `apt upgrade` working. AUR has its own replacement field |
| Update and package addresses | They run on the neutral domain, so installed apps keep finding updates |
| GitHub repository | GitHub redirects the old address as long as no new repository takes the old name |
| Stores, website, icon, screenshots | New texts and pictures from `brand.yaml` and the screenshot step; the store entry and its ID stay |

**Tests:** a CI check rejects the product name outside `brand.yaml`, generated files, documentation and legal texts. A second job builds the app with an invented name and looks for the old one in the interface, package details and file names. Before the beta, an installed version is updated to a renamed one on macOS and Debian: chats, sign-in and settings must survive.

### Stored data

- Melrakki and the Matrix SDK use separate database files in the same vault, each with its own schema version.
- Every Melrakki record that is or may be shared between devices has a random stable ID, account ID, version, change time, device and deletion marker from the first schema. Left out are tables that can be made again from the messages or belong to one device for good: transcripts, the note of which thread a message is in, and the columns of the lanes. Tables for mail locations and queued mail changes are part of the first schema draft.
- Drafts are the first of these records. There is one for each chat: its text, the message it answers or changes, its thread, and the new message that waits behind an edit. They have one home, the table for shared records, from which they are shared between the user's devices, see section 6. A deleted record keeps its row without the content, so that the deletion can be told to other devices. It holds the ID of the chat and goes with the account. Recordings and chosen files are not shared and stay outside.
- All queries, searches, rules, notices and consents go through an account scope enforced in `app_vault`. Tests with two accounts check that nothing crosses. Version 1 shows one Matrix account and any number of mail accounts; the schema allows more.
- Migrations are numbered, forward only and transactional. The number is given when a branch is merged, so that two branches never use the same one. An encrypted copy is kept while the steps run, see below. A build that meets a newer schema refuses to open it and changes nothing: it reads the numbers of all files before it opens one, because the first ones would otherwise have taken their steps when a later one refuses. The page then says that a newer version has been here, and to install that. Every new file of the vault belongs into the list `knownSchema` in the app.
- **The copy before a migration.** If a file is behind, its whole family is copied first, with the same key and every page checked: the chats with their keys and waiting work, or the mail accounts with their passwords. Attachments and the bytes of mails are left out unless they are behind themselves. Then all steps run, by code that knows no server. Then the copy is deleted, and only then may anything connect: it holds the state of the encryption, and putting it back after a connection would use keys twice. `app_vault` enforces this and opens no file but the main one until the copy is gone. The price is that a fault that shows only while the app opens, after steps that worked, is not taken back.
  - If a step fails, everything is put back by renaming, and the former version opens it again. A disk that is full in a step counts as too little room. If the app ends in the middle, the next opening puts it back first and tries once more; after two such ends it waits for a press. A lock or a phone that puts the app to sleep does not count.
  - While a copy counts, one database of each family has a mark in its number. Versions that know of no copies take the vault for one of a newer version then and leave it alone; otherwise somebody could go back to one, use it for days, and have that overwritten by the next update. A copy without a mark in the vault is never put back, only deleted: the vault was used since, or begun anew.
  - A copy that cannot be read whole does not stand in the way if every file of the vault is whole, with its journal: nothing has connected since, and each file goes on from the step its number names. While a copy is put back, the journals of the vault are kept until the old files are in their place. If the vault itself is damaged too, nothing opens, and the page says so and offers to erase everything.
  - It needs as much room as the copied files. Without room, or if a page is damaged, nothing is changed. Going on without a copy takes a press of its own that says what it means.
  - Erasing takes the copy along, and the protection cannot change while there is one. It never outlives the start in which the steps were done, so nothing old stays on a workplace device because of it.
- CI opens vaults that real packages have made, in `app/test/former`, together at most 2 MB; `tool/former_vault.sh` makes them. The search index may be rebuilt; drafts, rules, people and keys may not be lost.

### Languages

- English and German at launch. English is the source language, and the fallback when a translation is missing.
- All text lives in ARB files (`app/lib/l10n/`) and is compiled by Flutter's `gen-l10n`. A new language is one new file, no code.
- ICU messages handle plurals and gender; dates, numbers and currencies follow the locale. No sentences glued together from fragments.
- CI fails on missing keys, unused keys, differing placeholders and hard-coded interface text.
- Golden tests also run with a pseudo-language (40 % longer) and right-to-left, so later languages do not break layouts.
- The language follows the system and can be changed in the app. The website uses the same two languages.
- Mail and bridge parsing never depends on the interface language.

The repository itself, meaning code, comments, commits, issues and documentation, is in English.

## 3. Bridges that feel native

### One interface, several ways to talk

Screens never know how Melrakki talks to a bridge. They see one **connector** per confirmed bridge, and every connector offers the same things:

- **Capabilities** instead of a name: ways to sign in, `contacts`, `search`, `resolveIdentifier`, `createDm`, `createGroup`, `joinByLink`, `communities`, `history`. What is missing is not offered; what is unknown is ignored. There is no `if (whatsapp)` anywhere.
- **Status** as a stream: reachable or not, the accounts with their state, and how old this information is.
- **Sign-in** as a stream of steps, see below. A closed screen finds its way back to the current step.
- **Where secrets go:** straight to the bridge, into an encrypted chat, or into a readable one. The screen says it before the first entry.

| Way to talk | When | State |
|---|---|---|
| **Chat with the bridge's bot,** in the background, described by a profile | Always. It is enough by itself and needs no change on the server | First, stage 2 |
| **Provisioning API** (mautrix bridgev2) over HTTPS; v4 for signing in, and v3 for the rest and if the bridge answers `M_UNRECOGNIZED` | Where it is reachable and names the confirmed bot | Second, optional. The code is there and tested, but no screen opens it yet |
| **A protocol of our own** | See "Bridges of our own" | Prepared, not built |

Changing from the chat to the API needs no new sign-in, because both use the same bot and the same account IDs. The new address is confirmed once. **Each ability has its own way:** once the API is in use, it comes first, and the chat does what it lacks, such as joining by link. Today everything goes through the chat. The way is chosen before anything is sent. A running sign-in never changes its way, and what has failed or may have happened is not tried in the other one. A room without a bridge is plain Matrix.

**What the bot chat cannot do well:**

- Bots answer in English sentences without machine-readable fields. An update of the bridge can change them.
- There is no contact list, and older messages do not load on demand.
- For a web sign-in the bot names only the page, not the values it needs, so the profile carries them. Passkeys do not work.
- Answers do not say which command they belong to, so there is one command at a time per bot.
- The sign-in belongs to the person, not to the device: a second app can disturb it, and a restart of the bridge ends it silently.
- Commands, answers and entered secrets pass through a Matrix room, see "Secrets in the bot chat".

### Profiles: a bridge as data

A profile is a JSON file, never code. It holds no flow chart, because the bot leads; it says what each reply means: a question, a QR code, a code, a web page, a list, a note, done, refused, failed or not supported. It also names the service, the usual names of the bot, the command prefix, the ways to sign in, the actions, how risky the use is for the account and what its chats can do, what helps by the codes that a program gives, and which ways to sign in are only for systems on which the page of the service cannot be shown.

- All mautrix bridgev2 bridges share one base profile. A service adds 10 to 40 lines. The old Discord bridge has a profile of its own, bound to the program and not to the service.
- Profiles are checked against a schema. Patterns run on RE2, match a whole message and take effect only on messages of the confirmed bot. Inserted values are checked and contain no line breaks.
- A profile contains no scripts and cannot name another recipient. Web pages need HTTPS and must lie within the listed domains.
- An imported profile shows its commands, domains, requested values and recipient before activation. It could ask for the cookies of any site, so Melrakki says that only profiles from a trusted source belong here. It has a service of its own: one with the ID, the name or nearly the name of a service that the app knows is refused, so it never gets its look.

**Adding a bridge** takes the smallest of these steps that is enough:

1. **Nothing.** A bridgev2 bridge without a profile works through the base profile. Its logo, web sign-in and joining by link are missing.
2. **A profile,** with recorded replies as its test. No line of Dart. Names, logos and colours of services are data too; an unknown service gets a neutral picture.
3. **A connector,** where a bot cannot be described this way, for example because silence means success or the result arrives outside the chat. The profile language is not extended into a programming language for such cases.

`docs/BRIDGES.md` explains all three with an example.

### What version 1 can do

Six mautrix bridges are supported first: WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn. They serve as examples for others. Messenger follows with them, as planned. Through the bot chat:

| | Sign in | Start chat | Create group | Join by link | Risk for the account |
|---|---|---|---|---|---|
| WhatsApp | QR code, phone number with pairing code | Phone number | Yes | Yes, shows the name first | Normal |
| Telegram | Phone number, QR code | Number, user name, link | Yes | Yes, some groups only in the official app | Normal |
| Signal | QR code | Number, user name, link | Yes | No | Low |
| Instagram | Web page; name and password in newer versions | After a search | Yes, at least two others | No | Raised |
| LinkedIn | Name and password with second factor; web page as fallback | After a search | Yes, at least two others | No | High |
| Discord 0.7.7 | QR code; web page if a security check blocks it | No | No | No | High |
| Messenger | Not examined yet | | | | Raised |

The table comes from reading source code, not from looking at a server; the versions read are listed in 3a. The risk is a judgement based on the bridges' documentation. LinkedIn and Discord forbid this kind of use in their own rules and name restriction or termination of the account. The table is checked against the pinned versions at the start of stage 2. `docs/BRIDGES.md` then extends it with media, reactions, edits and threads.

- **Discord** runs on the old generation of the framework. Its API accepts only a secret that acts for every user of the bridge, so Melrakki never asks for it, and only the bot chat is left. That does not work encrypted: the bot answers in readable messages. Until the maintainer has decided (section 13), Melrakki does not connect Discord and says why. New private chats appear when a message arrives. Servers stay off until the person chooses them; the choice follows directly after the sign-in, and Melrakki never bridges a whole server on its own. A successor on bridgev2 is in development; when it answers, its flows are used without a new version of Melrakki.
- **Instagram** left the program `mautrix-meta` after v26.07 and is a program of its own since then. Both are recognized by greeting and flows, because the old one calls itself "Meta".

**Beginning something there** (`BridgeStarts` in `app_bridges`): what can be asked for comes from the profile without asking anybody. Before anything is sent, and after an answer that was lost, it looks whether the chat is there; the same wish then only looks until the user wants it sent again. The room that a bridge names is opened only once `ConversationResolver` has it as a chat of this bridge, with exactly the person who was asked for. The command of the bot starts a chat, not an invitation to the person from here: what comes of it carries the mark of the bot, and no room of ours is left over if it fails. For a group through the chat the app makes the room, gives the bot its rights, sends `create-group` only while exactly the chosen people are there, and takes command and answer out again. A room that has become no group is left, also after the app has ended in between (`group_rooms` in the work store). A chat that a bridge brings stands in the list once it is known who is in it, at the latest after five seconds and only the first time.

Where joining is not possible, Melrakki recognizes the link, offers to open it in the service's own app, and shows the group once the bridge delivers it. It never shows a button that fails. WhatsApp shows the group name before joining; Telegram cannot, and Melrakki says so. If several accounts exist at one service, Melrakki says which one will act. If a service demands a web view, the link opens in the official app.

### History without a fixed limit

Standard Matrix servers cannot insert older messages into an existing room, so a bridge imports history only when it first creates a chat. Beeper avoids this with a server of its own. Melrakki loads older messages itself:

1. When a chat is first bridged, the bridge imports the most recent messages (about 2,000), so there is something to read at once.
2. Scrolling past the oldest message asks the bridge for the next batch. Melrakki sorts it into the timeline by time and stores it in the vault. This also works for chats that were bridged long ago.
3. "Load everything" does the same in the background, for example to make a chat fully searchable.

**How:** the shared bridge framework (mautrix-go, MPL-2.0) already has `FetchMessages` with a cursor, and the source of all bridgev2 bridges named above implements it backwards. Our small addition exposes it as `history` in the provisioning API, with the same sign-in as the rest. It is offered upstream first; until it is accepted, `server/` builds the pinned bridges with the patch.

**Through the bot chat alone this does not work,** and neither does it with Discord 0.7.7. Steps 2 and 3 need the provisioning API and the addition. Without them the timeline ends with what the bridge imported, and its end says so.

**What each service allows** sets the real limit, and the end of the timeline names it:

| Service | Older messages |
|---|---|
| Telegram, Instagram, Messenger, LinkedIn | Fetched from the service at any time |
| WhatsApp | What the phone sent when linking (about 1 to 3 years with full sync), then on request from the phone while it is online |
| Signal | Only the history transferred from the phone when linking; it must be accepted then, and the bridge must keep it. Media older than about 45 days is missing |

**Limits:** these messages are not Matrix events. They can be read, searched, copied and quoted as text; reactions, edits and real replies to them are not possible at first. Each device loads them itself. The bridge sees them anyway, so nothing new is exposed, but a Signal transfer kept for this stays readable on the user's server; setup says so and offers to delete it.

**Proof in stage 2**, starting with Telegram, then WhatsApp: no gaps, no duplicates at the seam, no jump while scrolling. If the addition cannot be maintained, the fallback is to import everything the service offers when a chat is first bridged.

### Choosing the bot

Nobody has to dig out a bot. "Connect a service" shows the services, those with a bot found on the user's server first. There is no standard list of a server's bridges, so Melrakki collects evidence and writes to nobody while doing so:

| Evidence | Worth |
|---|---|
| Bridge markers (`m.bridge`, `uk.half-shot.bridge`) in rooms the user is in, sent by the bot they name; sender and bot are on the user's own server | A hint. Anybody who may change a room can name himself as its bot. It is strong only together with a reserved name, and finds only bridges already in use |
| The usual names from the profiles exist on the user's **own** server | Finds bots nobody has written to yet. An ordinary account looks the same. A refused lookup means "unknown", not "missing" |
| The server says that the name is reserved for an application service (`M_EXCLUSIVE`) | Strong. Most servers with closed registration do not say it |
| A private chat with it exists already | A hint; name and topic can be copied |

- **One question for all bridges** (2026-12-27; a page for each bridge before). Whoever has a server has mostly connected their services long ago with another app. So once the chats are here, one card above them says to which services the server is connected and asks whether their chats may look like all others. It opens one page with a line and a tick for each, and with the sentence that whoever runs this server can read these chats. One button is the yes to all that are ticked. Asked once on each device: "Later" is silent about the services that were named, and the account keeps the question. Where devices share, the others offer the same bridges, each once, see "State across devices". A service that is connected afterwards is a new question.
  - **Why one yes is enough:** with six bridges six pages are read by nobody, on every device again. What a yes can do is small: nothing is sent to anybody, no key and no token leaves, and only the look of chats that are there already changes. It can be taken back with one tap for each service.
  - **What still protects:** a tick is set in advance only if the bot itself has marked rooms, on the user's own server, *and* the server keeps its name for an application service or it has exactly the usual name and the server answers no questions about names, *and* nothing at all speaks against it. Two bots for one service, a profile that was added, an unknown service, another service named by the bot, another identity, an ordinary account and a name of which the server has said nothing yet all stand apart, without a tick, with the reasons and the full ID on a page of their own, and need a yes of their own. If only such ones are there, no card appears, because any member of a chat could cause it; they stand in the account. A bridge that has stopped is another question. And nobody is ever hidden beside a stranger, whatever was confirmed (see "The bot disappears").
  - The full ID of every bot is one press away on its line. The number of chats is shown only for a name that the server vouches for, counting chats in which everybody belongs to the bridge, with "at least" where there are others. What the accounts are called is read from the bridge's own collection of chats. The bot is not asked for it.
  - The same question comes on a workplace device, about the chosen chats alone and without accounts. No yes is taken over from another device there.
  - The rules are plain Dart (`bridge_question.dart` in `app_bridges`), tested with random mixtures.
- **A single bot,** when a service is being connected: a page with service, server, why Melrakki trusts it, and the sentence that whoever runs this server can read the chats that go through the bridge. Its button is the confirmation. If the bot has exactly the usual name from the profile on the user's own server, its full ID is behind the information symbol; otherwise it stands on the page.
- **Several for one service:** all are shown with their use, such as the people one writes to there or "never used", and with the full ID below. Melrakki never chooses silently. Several can be connected at once, each with its own accounts.
- **Use is counted only** for a bridge that is already confirmed, or in rooms whose other members fit the ghost pattern of a name the server reports as reserved. Otherwise an ordinary account could make itself look used. Without that proof the page says "not proven" instead of a number.
- **None:** "Melrakki sees no bridge for this service on your server", with a link to the guide. The last resort is typing the bot's ID. A bot on another server or an ordinary account needs a second confirmation after a warning.
- **Never a suggestion:** a match by display name, a bot on another server, or a bot that invites the user.
- **Changing it later:** under "Services" the user connects another bot, sets which one is used for new chats, or removes one. Existing chats stay with the bridge that made them.

**Trust.** Room state and a bot's greeting are claims, not proof. A bridge counts only after the user has confirmed it. The confirmed bridge is stored as a record with a random ID of its own, tied to the bot ID. If the bot later announces another service, its encryption identity changes, or an imported profile that describes it is not the same any more, Melrakki stops and asks again. Nothing more goes to the bot then, also in a sign-in that has begun. That is one question for the bridge, above the chats, and its yes also ends the question about the new identity in all chats with that bot, only for the bot and never for a person. In a chat the same question leads to the same page.

**First contact** happens only after the choice. Melrakki uses an existing private chat with the bot only if it is encrypted, has exactly the two members, nobody can come in or read along without an invitation, and both may delete messages. A chat that carries the marker of a bridge or was replaced by another one is never taken: the first belongs to other people, even if they are not in it yet. Otherwise it opens a new encrypted one, in which both may delete and only the user may invite anybody (so the server lets whoever is there delete, but who else comes in ends the talk), which works beside the old one because of the prefix. Then it reads the greeting, and asks for version, prefix, accounts and ways to sign in, all without starting a sign-in. Where a bot has no harmless question for that, as with Discord, the profile names the ways. It always sends the prefix, because a second chat with the same bot otherwise stays silent. If accounts are connected already, they are shown and nothing has to be signed in.

| What happens | What Melrakki says |
|---|---|
| The bot does not join | It does not exist or the bridge is not running; from outside this looks the same |
| It joins and stays silent for about 10 seconds, and as long after a first question | The bridge probably cannot read encrypted chats. See "Secrets in the bot chat" |
| It has no device that could read encrypted messages | The same, said at once |
| None of its devices is signed | Nothing is sent. Melrakki shows the fingerprint of the device, to be compared by hand |
| It answers without encryption in the encrypted chat | Nobody can tell whether that is from the bot, and the server could read every code. Such answers are left out. Only those that say that a message could not be read, a device is not trusted or the user may not use the bridge end what was asked; their words are not shown |
| Somebody else is there or was invited, or others could now come in or read along | Nothing is sent, and the next talk begins in a new chat |
| It declines | The server does not allow this user to use the bridge |
| It says that this device is not trusted | Leads to the verification of the device |

The markers of rooms that nobody has opened are read from the database when they are needed. They need no entry in the SDK's list of important state, which would load them at every start; both ways are measured in 3a. Markers that come with an invitation count for nothing: the inviter's server can put any sender into them.

**The API, where it is reachable.** Melrakki calls `whoami`, and the bot ID in the answer must be the confirmed one. It sends a Matrix OpenID token (`openid:...`), which proves who the user is and gives no access to the Matrix account. The token is not bound to one bridge: until it expires, whoever receives it can use it at the user's other bridges. A bridge keeps accepting a token it has checked for up to an hour longer, so one can stay usable for about two hours, and bridges may write it to their log when a check fails. A bridge outside the user's own server therefore gets one only after a warning that says this; without consent the bot chat is used. The access token is used only if a bridge on the user's own server rejects the OpenID token, and after a warning; third-party bridges never get it. HTTPS only, no redirect at all, nothing logged. The bot is checked again at least every minute, after every break and before every entry. An address counts as one of the user's own server if it lies on the server's domain or the server names it in its public file `/.well-known/matrix/mautrix`; that file is a hint, and each address is still confirmed.

### Connecting a service: it just works

Nobody ever writes to a bot or copies a cookie, token or command. Connecting takes three steps: choose the service, sign in on a native screen, done. Behind it Melrakki sends the commands and turns every answer into one of these steps:

| Step | What the person sees |
|---|---|
| Ask | Phone number, code, name, password or a choice, with the right keyboard. The system may suggest phone numbers and one-time codes; passwords of a service are neither filled in nor offered for saving, because they would be filed under Melrakki. A refused entry keeps the question open and says why |
| Ask something unknown | Clearly marked as a question of the server, with the bot's own label as plain text, hidden like a password. The page says that Melrakki never asks for its own keys there. An entry with the format of the Matrix recovery key or the vault's recovery key is not sent; the existing library functions check the format |
| Show | QR code or pairing code, drawn by Melrakki from its content. A renewed code replaces the old one in place |
| Web page | The service's own page in a window of Melrakki |
| Passkey | The system's dialog; only through the API |
| Wait | "Approve this in the app on your phone", or that the service is working |
| Done, failed | The connected account, or one sentence that says what to do next |
| Not supported | Another way to sign in, or the bot's chat |

- **The best way comes first.** Melrakki asks the bridge which ways it offers and puts the easiest for this device on top: on a phone a way without a QR code where there is one. The others stay one tap away; ways for experts stand apart below them.
- **Done is proven, not read.** Melrakki reads the bridge's list of accounts before and after. A new sign-in counts only if a new account ID is there and connected; signing in again counts only if the same ID changed to connected. An account that was there before proves nothing.
- **Feedback at every moment:** loading, waiting for the service, connecting, importing chats, done. Every step has a time limit, because a bot can fall silent.
- **Cancel** ends the sign-in on the bridge too. Where a bridge cannot cancel, as with Discord's QR code, Melrakki hides the code and says that it runs out by itself. If a sign-in from another app is open, Melrakki asks before ending it.
- **A lost sign-in,** for example after a restart of the bridge, is named as such and starts again with one tap.
- **An expired session** offers "Sign in again" in the affected chats and keeps the history. Bridgev2 bots report this in a machine-readable field; Melrakki trusts it only from the confirmed bot. The page names the account that is meant and says that another one would replace it, because the bridge then signs the old one out at the service. If another ID comes back, Melrakki says so clearly.
- **Every account** has a page with "Sign out".
- **Honest notice before connecting:** the bridge can use this account like a signed-in device, and the service may object to unofficial clients. For services with a high risk it says that they forbid it and may close the account.

**QR code with the service's app on the same phone.** A phone cannot scan its own screen, and Signal's app on purpose does not link from an address or a picture in the photo library, so that nobody can be tricked into linking a stranger's device. Melrakki does not work around this. The code has to be on another screen for a moment:

1. **Melrakki on another device of the user** shows the code there, large. The phone says "Look at your other device" and offers to open the service's app. Melrakki passes the code on end-to-end encrypted, to verified full devices only. With the bot chat the bot has already sent it to every cross-signed device, see "Secrets in the bot chat".
2. **Any second phone, tablet or computer** photographs the code, and the service's app scans that picture. Melrakki explains this in three pictures, asks for a fresh code only once the other device is ready, and shows the seconds left. Signal's bridge renews the code every 45 seconds; a late scan uses the next one.
3. **Later, at a computer.** Linking is needed once and then serves all devices, so Melrakki offers a reminder.

This applies to every QR step on a phone, whatever the service. Built is the small form: the app draws the code with the help of `qr` (section 2), and a phone first says to open the app on a computer or on a second phone and to sign in there. The first way needs a transport between devices, and the second one does not work yet, because leaving the app to scan the photo ends the sign-in. There is no reminder.

**Web sign-in.** The page opens in a window inside Melrakki, which waits until all required values exist and the address means "signed in", passes them to the bridge and closes. Page and requested values come from the API, or from the profile when the chat is used. The API names no list of allowed domains, and what it names is chosen by the bridge. Where a profile exists, its domains are therefore the limit for the API too, and anything outside is refused. For a service without a profile Melrakki shows page, domains and requested values before the window opens, as for an imported profile. Two-factor codes, security checks and cookie notices happen on the service's page, as the person knows them.

- The window always shows the real domain, accepts HTTPS only and stays within the listed domains.
- Its profile is temporary, separate for each sign-in and erased afterwards.
- Melrakki never reads a password typed there. The collected values never go into logs.
- Scripts come only from the API of a confirmed bridge and run only in this window and on the domains allowed above. The chat and profiles deliver none.
- **Browser engine:** the system's own, through a small plugin of ours, by [prototype 17](prototypes/17-web-sign-in.md): WebKit on macOS and iOS, WebKitGTK on Linux. The window does not open on Android, whose engine lets a page lead a form or a frame out of the domains without asking and keeps something of a closed page, nor on Windows, where nothing is built yet.
- **Headers of requests,** which LinkedIn's web sign-in and Discord's need, can be read on Linux only. Protected cookies can be read wherever the window opens.
- **What a system cannot do is a fact** that Melrakki asks for before it offers this way. If a page or one of its values does not work there, nothing opens, and Melrakki names the devices on which it works. The sign-in is finished on one of them; the bridge keeps the account for all.
- On Linux the engine's own sandbox is on wherever the system allows one. It is tried once, with nothing in it, because WebKitGTK would end the whole app where it is forbidden, as on Ubuntu 24.04. There the page opens without it.
- A page never gets the microphone, the camera, the place or notices, and no file. Only iOS before 18.4 lets it ask for one, which the user then chooses. On Apple systems this needs the engine's lockdown mode, so iOS 15 and macOS 12 have no window.

### Secrets in the bot chat

Through the API, codes, cookies and passwords go straight to the bridge, stay in memory only and are then discarded. Through the chat they are messages, and Melrakki treats them accordingly:

- **Encrypted room.** Melrakki creates the chat with the bot encrypted. If the bridge cannot read that, it asks before using a readable room, also one that exists already, and warns again before a password, token or cookie that the server stores it in readable form. The answer is never remembered.
- **Exactly two members.** Before every command and every secret Melrakki checks that only the user and the confirmed bot are in the room and nobody else is invited. Otherwise it stops. The one exception is `create-group`: bridgev2 makes a group out of the room the command is sent in and takes the ghosts there as members. Melrakki sends it only in a room it has just created, whose members are exactly the user, the confirmed bot and the chosen ghosts of that bridge, and never sends a secret there.
- **Now or never.** An entry for a bot never enters the outbox, the offline queue or the undo window. It is sent at once, for the question that is still open, or discarded. Sent late, it would answer another question, or the bridge would take it for an unknown command and write its first word, often the whole password, to its log.
- **Deleted at once.** Bots delete passwords, tokens and cookies, but not phone numbers, one-time codes and pairing codes, and only if the room gives them the right. Melrakki gives the bot that right when it creates the room and deletes every entry itself as well. The bot can repeat a refused entry in its answer, so Melrakki also deletes every message of the bot in a sign-in that contains an entered value, a QR code or a pairing code, and removes entered values from the bot's text before showing it anywhere. The IDs of messages still to be deleted are kept in the vault and tried again after a crash or a lost connection, as soon as Melrakki is unlocked and without opening the chat. An entry is noted before it leaves, by the number of its request, because its ID comes only with the answer. If the app ends during a sign-in, everything the bot has said since its start goes, and also what it says until half an hour after the last step. Before a sign-out Melrakki tries once more to delete what is left, for ten seconds at most.
- **Who can read along:** every cross-signed device of the user, also other Matrix clients and a workplace device. The bot sends its codes to all of them, and Melrakki cannot prevent that. It withholds the keys of its own messages in this room, and so all entered secrets, from devices that are not on the list of full devices. The SDK allows it: every room key passes one function before it is sent to a device. When a device is taken off the list, the next line gets a new key. The keys of this chat never get into the key backup, because other apps of the user can open that; on a new device its old messages stay locked. If there is a workplace device or withholding is not possible, Melrakki says so before the first code and offers the provisioning API where it is reachable.
- **What remains:** the server keeps a deleted message for a while, with Synapse seven days by default, encrypted if the room is. Until the deletion, the user's other devices and the vault hold it too. The bridge keeps the session with the service. Its detailed log can contain QR and pairing codes, and the first word of an entry it did not expect. The page says that the entry is deleted after the sign-in; what remains stands behind the information symbol.
- **Never elsewhere:** the chat with the bot is left out of search, notices, previews and logs.
- **A trap:** a password whose first word is a command of the bot, such as "help", runs that command, whether in capitals or not, and the bot then does not delete it. Melrakki refuses to send it, explains why and offers another way. The list of words is the one in the profile, with all aliases, together with what the installed bot names in `help`, which leaves aliases out. A test builds the base list from the pinned source of the framework, so that a new version cannot add a word unnoticed.

### When a reply is not understood

- An unknown reply, a missing one or one in an unexpected order is never a success. Melrakki does not guess and does not repeat the command by itself.
- The screen shows a clear notice, the bot's own text as plain text and as what the server said, never as the words of the service, and three ways on: try again, another way to sign in, or "Open the chat with the bot", where everything can be done by hand.
- After a sign-in done by hand Melrakki reads the list of accounts and goes on from there.
- A profile that does not fit the installed version says so under "Technical", with program and version, so that a report is easy. Nothing is sent automatically.

### The bot disappears

The Matrix SDK does not evaluate the necessary markers, so our own `ConversationResolver` does:

- A bot is hidden, ghosts are merged and a room appears as a private chat only if `m.bridge` was sent by a confirmed bot or by a ghost of the same bridge, and every other member is the user, that bot or a known ghost. Discord sends the marker as the ghost in private chats, and there the bot may not be in the room at all.
- Ghosts are known by the Matrix IDs the bridge returns, or by the ghost ID pattern on the bridge's own homeserver, which comes from the profile and is confirmed together with the bot. A member from another homeserver is never a ghost. If the pattern is unknown, everybody is shown.
- `io.element.functional_members` alone never hides anyone.
- A private chat needs `com.beeper.room_type.v2` = `dm`. The older `com.beeper.room_type` is also `dm` for groups and counts only when exactly one ghost remains.
- **Before everybody is known** a private chat already looks like one (wish of the maintainer, 2027-01-01): the bridge itself calls it private, one person of it is known, and the server counts nobody more than them, the bot and the user at the service. Then messages need no name, and the chat is called after that person. Nobody is hidden for it: the details name everybody, and encryption, deleting and joining wait for the people (`Chat.likelyId`, beside `isDirect`). Whoever else writes has their name, and with them, with one more who joins and with one more who is counted all names are back.
- **One person, several users of the bridge.** A bridge can make a new user for somebody and go on with it, as happened at WhatsApp with its internal IDs. In a private chat whose bridge says so, every user that this bridge has made and that is not the user themself, nor there beside the person, counts as that person: name, colour, picture, quotes, reactions, receipts, typing and search (`BridgedChats.standsFor`). By the ID alone, never by the name. Whoever is no user of the bridge keeps their name, and the details of a message, the list of members and everything about encryption name the user who was there.
- Older messages say nothing about who is there now. A membership that comes with a page of them never replaces a newer one.
- The user's own ghost comes from the bridge's reply for the user's own identifier, from what the bridge wrote into a private chat, or is confirmed once, never guessed from the name. Until then it is shown. What it writes is called "You" and is not counted as unread.
- The word of the bridge counts in a private chat only if the confirmed bot itself wrote the service members, names the ghost before itself there, made the room for one account at the service (`fi.mau.receiver`), and nobody but the bridge's own people and the user was ever in it. Behind itself the framework names assistants of the service, who are not the user. Somebody else on the server could have invited the user into a chat of their own. "This is not me" stands above the word of the bridge.
- Hide management rooms and the bot's join messages. A management room is one without a marker in which nobody but the user and the bot has ever been, and which one of the two has made; whoever invites the bot into a chat and leaves must not hide it.
- Hiding makes nothing look safer: the encryption is called "up to the bridge" in the chat info as soon as a confirmed bridge made the room, warnings about devices go on naming everybody, and a chat with a hidden bot offers no identity to compare. Receipts of a hidden bot say nothing about the person.
- **"Every other member" needs the whole list,** and the server names only those who write. So `app_matrix` asks once for the people of all rooms of a bridge, with one request for all of them, and notes for which rooms it knows everybody. A gap in the sync takes the note back before the sync is stored. The room keeps its look until the server has said who is there now, for half a minute at most once there is a connection, also if the app was closed or locked in between; anybody else who joins, is invited or writes ends it at once, and so does a number of people that is not the one this device knows. Where the server does not count the people it is three seconds. (It was three seconds everywhere until 2027-01-01. A phone locks often and a server with many chats is slower than that, so chats changed while the maintainer looked at them. The keys of what is written meanwhile go only to people whom this device knows, and if one of those did not belong to the bridge, everybody would be shown.) Groups of more than 1,000 people are asked for when they are opened and show everybody until then.
- **A bridged private chat is a private chat in every place** (decided by the maintainer on 2026-12-27): list, title, conversation, chat info, search, forwarding, chats at the top, "New chat", screen reader, and the colour and letters of its picture. A notice says "Tobi: Hello", never "Tobi in Tobi". What the hidden bot says or the user has written at the service is told by no notice and not counted in one. The rule stands in `app_core` (`Chat.tellsOf`, `Chat.namesSenderOf`), so that push follows it too.
- **On by default, with one switch for all bridges** in the account, on this device alone. Switched off, everybody is shown as Matrix has it, at once and without a restart. The chat with the bot is then in the list as well, but without its words, and stays out of notices, search and previews. The encryption is called "up to the bridge" either way.
- The bot stays visible in the chat info under "Technical", and "Open the chat with the bot" is there and under "Services". An invisible participant would be a security problem.

Tests: a stranger forges `m.bridge`, `functional_members` and the room type, also with the ID of the real bot in it; nobody may be hidden. The rules are plain Dart (`resolver_test.dart` in `app_bridges`); `bridged_chats_test.dart` in `app_matrix` feeds them from a server in any order, and once more from the simulated bridge.

### How people of a service are called

One place decides it, `PersonNames` in `app_bridges`, and every screen, notice and search asks it. The words come from the app, the facts from the profile (`people`): what the program puts behind every name, what it says of somebody without one, and the form of its IDs.

1. The name that the user has given them, and then the one in the contacts of the device. `Chat.shownName` in the app puts these before what follows.
2. The name that the bridge reports, in the room or for the private chat, without the ending of the program such as "(WA)", taken off once. No name are: an ID, the words of the program for "unknown", and a telephone number.
3. The telephone number, if the ID is one. The profile names the form, and only WhatsApp's own IDs without `lid-` are such. The country is set apart and the rest cut into threes, which claims nothing about how a country writes its numbers; only North American ones are written as there.
4. The user name with an @, if the ID is one. No profile of the app has that.
5. A whole telephone number with its country that stands in place of a name, in quotation marks: “+49 171 392 0012”. The programs for WhatsApp and Signal put it there if they know nothing else, and that is so for many people, but anybody can also call themselves so. The page about the person says that it has not been checked. One that is cut or without its country is not shown.
6. "Person on WhatsApp ·1234": the last four characters of the ID, more where two in a chat would be the same.

- **No service gives the name from the user's own address book by itself** (read in the example settings of the programs, 2027-01-01). WhatsApp has `FullName`, "name you set in the contacts list", and Signal `ContactName`, but the templates that come with both take what people call themselves (`PushName`, `ProfileName`); Signal's calls its own unsafe where several people use the bridge. Telegram gives for a contact the name that the user has saved, and the bridge takes it unless another of its users had named that person first; for everybody else it is their own. Nothing says which of the two it is. Whoever runs the bridge can change each of these, and no room says so. So no profile claims it, and such names have no place of their own in the order.
- **Without quotation marks stands only a number that is known to be theirs**, for everybody: whoever writes from anywhere in Matrix and calls themselves like a number, or the private chat, gets them too.
- The bridges could name the number in a way that nobody chooses, as `tel:` in `com.beeper.bridge.identifiers` of the profile. It is not used: two settings that are off by default would have to be on (`ghost_extra_profile_info`, `phone_numbers_in_profile`), and it stands in no room, so each person would have to be asked for. The topic of a private chat at Signal has it too, but nothing in groups, and somebody must not be called differently in two places. The `identifiers` in the list of contacts that the API of a bridge gives are the better way (asked for one person, it leaves the number out with the same two settings off), and the number alone is taken from them, never for a name; a bridge without the API gives nothing, and its bot is not asked.
- Only those whom a confirmed bridge that holds has made, and whose ID has a form that its program makes, are people of a service. Everybody else is called as anywhere in Matrix. Where two bridges could have made an ID, only the bridge of the room decides, and outside of one nobody does.
- **Nobody is called by an ID that a person cannot read,** whoever made it: a long number, or many characters. That is "Person without a name ·1234", without a word about a service. An ID that somebody has chosen, such as `@mira:example.org`, stays what it was.
- Two people of one name: at a service with the end of the ID, "Lena ·1234"; anybody else with their address, and always with the server, "Lena (@…1234:example.org)". So a stranger never looks like the first. Nobody can end a name of their own in our sign.
- Whoever at no service calls themselves like a telephone number is shown with their address as well where names stand alone.
- The whole ID stands on the page about somebody, under "Technical".
- Names that come late change what is on the screen and notices that are still shown, and nobody is asked for one by one: the people of a chat come with one question for many chats, and those who have written last in the chats at the top with one for all.
- Names that a text, a caption, a poll or a place mentions are written the same way, for the people that the message itself names. Links stay as they are.
- After a yes to a bridge, or without it, only its chats are read again, those at the top of the list first and twenty at a time.
- Chats of the same name are told apart by their service, by the person, by how many are in them, by the time of the last message, and at last by a number. Never by an ID, and never by the name of somebody in them. Where the sign at the picture says the service, a row of the list and a found message show none of it; the head of the chat and a screen reader do.

### What a chat of a service can do

A bridgev2 bridge writes into each room what its service takes there, `com.beeper.room_features`: edits with their time and number, deleting, reactions, answers, threads, polls, places, kinds and sizes of files, the length of a text, and what of a group can be changed.

- **One reader** for everything that a bridge says in a room: `RoomReader` in `app_bridges`. It takes plain maps and gives types of our own; the names of the events stand nowhere else. Its one gate, `said`, lets through only what the bot of a confirmed bridge has written itself, not its ghosts, as long as the bridge holds. New kinds of words, such as whether a message was delivered, get through the same gate.
- What it reads becomes `ChatAbilities` in `app_core`. `TimelineState` asks it in every question about what can be done, so buttons, menus, keys, the palette and screen readers get one answer.
- **What a bridge leaves out counts as not taken,** because the programs leave out what is 0. That goes for an event that states something; an empty one says nothing. A value that makes no sense, or a limit with which nobody could write, is not believed.
- **Where the bridge says nothing,** a table in the profile of the service (`chats`) counts, with its source and the day it was read, in the same words. It keeps back only what works for nobody at that service, for example the limits of a paid account. "Technical" in the chat info says whose word it is. Of an unknown service everything is offered but threads.
- **It decides only what is offered.** These events are not encrypted, so the server can invent one. The worst it can do is to keep something from the user, to let it fail, or to have it go in a simpler form that is said before. Nothing is called safe because of them, no message is sent or deleted by them, and deleting is never kept back. One thing is taken back: where a service keeps only so many reactions of one person, a new one takes the place of the user's own oldest.
- What goes out in another form is made by us, before it leaves: a poll or a place as a text, a sticker as a picture, a large picture as a file, words below a picture as a message of their own. Then it is in the chat as it arrives there.
- What does not arrive is not stored for sending either. It stays where it was written, whatever changed meanwhile.
- **The time for changes goes by the clock of the server,** as each answer to a sync tells it, not by the one of the device. A change that waited for a connection until its time was over is not sent: it fails, says so, and its words can become a new message.
- Without a confirmed bridge nothing of this is believed, as before: only threads are not offered in a room with a mark, unless whoever has written the mark says that they arrive.

Tests: `room_words_test.dart` in `app_bridges`, `abilities_test.dart` in `app_core`, `app_matrix` and `app`, and `chat_abilities_test.dart` with the simulated bridge.

### Chats that a bridge brings, and what its bot says

- **An invitation of a confirmed bridge is no question.** If the inviter is exactly the bot of a confirmed bridge that holds at that moment, on the user's own server, the chat is joined without a request and without a notice. Everybody else, also a person of the bridge, a bot on another server or a stopped bridge, is an ordinary request. The marks in an invitation prove nothing and are looked at after joining; then the rules above decide, so a room with a stranger or without a mark shows everybody. Spaces are not joined, and no question is asked about them. Whoever has switched the hiding off sees them as requests.
- They are joined one after the other as fast as the server allows, go on after a restart, and stop in the moment in which the bridge stops. If more than three are waiting, one quiet line above the chats says how many. One that the server refuses twice becomes a request.
- **What a bridge fills in is no news:** in such a chat only what was written after the joining makes a notice. The decision stands in one place without a screen (`BridgeInvitation` in `app_bridges`), so that push follows it too.
- **"Signed out by the service"** is said by the bot only in the chat with it, which the yes hides. So Melrakki reads it there: only the machine-readable part of a message that the server names as from the confirmed bot, in all chats in which nobody but that bot is. A bridge reports in the first private chat it had with the user, which can be one from another app, or opens one for it; so Melrakki neither writes to the bot nor changes that chat. One neutral line above the chats says it once, until the account was connected in between. A later message through the same account ends it, because bridges do not always say that an account is back. While a bridge has stopped nobody reads there, so after a new yes the reading goes on where it ended. If the key of such a message is missing, the backup is asked. If it has not come after a minute, one line says that there is a message that cannot be read here and that it may be that one. It is silent if every account of the bridge was heard of since then.
- **Signed out by typing** to the bot, for example in another app, is not said for programs at all: the bridge only answers "Logged out". So the command of the user is read together with the sentence of the bot, by the words in the profile (`TypedSignOuts`), also in what happened while the app was closed. A list of the accounts that was understood in full, as the page of the service asks for it, says the rest: an account that the chats name and the list does not is signed out. The app writes to no bot to find that out by itself. A sentence of the bot about a new sign-in ends it where it could be that account: better one too many that counts as connected.
- **The chats of an account that is signed out can be put out of the list,** all at once and only when the user wants it. Nothing is left, deleted or told to anybody. They are then not in the list, its numbers, the notices or the places to forward to, and still in the search. Which ones belong to it says the bridge, by the account of each chat; a chat that names none counts only if no account there is known to work. They come back by themselves as soon as the account is heard of as connected, a chat of an unknown account with any account of that service; a single one also with its next message. Only what was said after the decision counts, because right after a start not everything is read yet. All of them come back if the service itself is taken away. The decision lies in the vault of this device and is not shared.

### Bridges of our own (prepared, not built)

Later the project may offer bridges of its own, perhaps forks of mautrix, that talk to Melrakki through a protocol instead of a chat, so that people can build their own decentralised server environments. This comes after 1.0. Only these decisions hold today, because changing them later would be expensive:

- A bridge is a record with its own random ID. It is not a service, an address or a room, and there can be several per service.
- Steps, capabilities and errors are our own types, with "not supported" for anything unknown. Nothing of mautrix or of a chat appears above the connector.
- Trust sits above the connector. A new way to talk to a confirmed bridge is a new recipient and is confirmed again.
- Accounts are stored under the bridge's own account ID, chats under the bridge record, so the way to talk can change without a new sign-in.
- Such a bridge stays a separate program. Foreign AGPL code never enters the app, because our App Store exception covers only our own code. mautrix-go is MPL-2.0, the bridges are AGPL-3.0: whoever runs a changed one for others has to offer them its source.

Transport, versions, tokens bound to one bridge, discovery and resuming are left open on purpose.

### Tests for bridges

- **Dialogues** per bridge and version are test data: recorded from the real programs up to the contact with the service, invented from there on, and marked as one or the other. A new bridge version is recorded again and compared before it is pinned.
- **A simulated bot,** built on the unchanged framework with an invented service, plays complete sign-ins in CI: every step, wrong entries, renewed and expired codes, cancel, several accounts, start chat, group, search, expired session.
- **Hostile and broken bots:** look-alikes, forged markers, a third member before a secret, silence, a late or doubled answer, a restart in the middle, a second app, a changed sentence that sounds like success, contact names with links and markup, endless lists, a web address outside the profile.
- **Bots that lie or slip:** an ordinary account that names itself in a bridge marker; an old unencrypted chat with the bot; a bot that repeats secrets; a question for the recovery key; a restart between question and answer; an account that was there before; signing in again with another account; one member too many in the room for a new group; a page outside the profile that comes through the API; a manipulated workplace client that tries to read the chat.
- **Web sign-in:** a simulated page covers success, second factor, security check, cancel, expiry, a foreign domain and a missing value.
- After each run a search finds none of the entered secrets in files, in the app's or the bridge's log, or in messages of either side that are still in the room.
- **Only the maintainer can confirm,** once per service with a real account: the sign-in with its real sentences and times, scanning a photographed code, second factors and security checks, private chats that look native, starting a chat and a group, joining by link, and signing out.

## 3a. Server contract

`server/` holds a tested Compose setup with placeholder secrets and pinned versions. Integration tests run against exactly this setup. Other homeservers work as far as they report the features.

**Nothing has to change for the bot chat:** a running bridge that lets the user in is enough. The settings below make it safer and more complete; the provisioning API is optional.

**The reference server gains** LinkedIn (v26.11 of 2026-11-16) and Discord (0.7.7 of 2026-08-16) at the start of stage 2, both pinned by digest and older than 14 days. It then has seven bridges: WhatsApp, Telegram, Signal, Instagram, LinkedIn, Discord and Messenger. The v26.12 versions follow once they are 14 days old and their dialogues are recorded. Without accounts the bridges answer only up to the contact with their service; the simulated bot covers the rest.

**Versions whose source was read** for section 3: WhatsApp, Telegram and Signal v26.12, LinkedIn v26.11, Discord 0.7.7, the last release of the old generation, and Instagram v26.07, the last version inside `mautrix-meta`. That one is included because its bot introduces itself differently from its successor; a recorded dialogue covers it.

**Settings**
- Bridges based on mautrix bridgev2, except Discord, where no released version uses it. Messenger and Instagram are two separate programs. Double puppeting through an appservice registration.
- Optional, for contacts, older messages and secrets that never enter a room: the provisioning API reachable over HTTPS. The bridges must then reach the homeserver's OpenID userinfo endpoint. From their point of view its name must resolve to a public address with a valid certificate, otherwise they refuse every token (prototype 5).
- Bridge encryption: `allow`, `default`, `require`, `self_sign` and `msc4190` on; `verification_levels` (`receive`, `send`, `share`) set to `cross-signed-tofu`. Synapse 1.141 or later supports `msc4190` directly; older versions also need `io.element.msc4190: true` in each bridge registration and `msc3202_device_masquerading: true` under `experimental_features`. The existing server is checked for this before stage 2. Discord 0.7.7 has no `self_sign` (read in its source), see section 6.
- `backfill.enabled` on and `max_initial_messages` set to about 2,000 **before the first bridge login**. For WhatsApp also `request_full_sync`; for Signal the history transfer is accepted when linking. For Discord the limits have other names and are 0 by default. Older messages load through `history` where the API is reachable (see "History without a fixed limit").
- `max_event_delay_duration` set to 90 days for scheduled messages, with Synapse 1.164 or later. Melrakki reads what the server offers and shows nothing where it is missing. With Synapse's standard limits about ten messages can leave at once and later ones are lost, so Melrakki plans at most five for one minute. A limit for how long the server keeps its own files (`media_retention.local_media_lifetime`) has to be longer than that delay, or a file can be gone before its message goes out.
- For push: one gateway, see 5e.

**Sign-in** happens inside the app wherever the server allows it, and otherwise in the system browser. What a server offers comes from its own answers, and Melrakki shows one clear choice:

- **A password** (`m.login.password`): the first way wherever the server lists it, also beside OAuth, with "In the browser instead" quietly below it for accounts that were made with another service. This is easier for people who have never heard of Matrix. It has a price: Melrakki sees the password of the account for a moment. It is used once, never stored, and never sent anywhere but to this server over TLS. If the server refuses this way, Melrakki says so and offers the browser. Where the server gives tokens that end, Melrakki takes those and renews them. A session that began in the browser is also continued there.
- **OAuth 2.0** (Matrix 1.18, `auth_metadata`): the browser, where the server lists no password or the user prefers it. Only a server that says it has no such thing counts as one without it. An address without TLS, a limit, a block or no answer is an error and never a reason to fall back to the older single sign-on.
- **The older single sign-on** (`m.login.sso`): the browser first, a password beside it if the server lists one. It uses the same way out and back.
- **Neither:** a sentence says that Melrakki cannot sign in there.

**The first page about the account** asks "Create an account" or "I have one". The provider stands small in a corner and can be changed there; it begins with matrix.org, which is kept in one place of the configuration. A new account is made inside the app where the server lets apps register with steps that Melrakki knows: nothing more, an invitation code, accepted terms, or a confirmed email address. Everything else, such as a captcha, leads to the browser, opened at the page for a new account where the server supports that. matrix.org itself lets no app register (asked on 2026-12-27), so there it is the browser. The [server guide](../server/README.md) says how an own server allows it, with invitation codes and never open to everybody. If there are several ways, Melrakki takes the one that asks the user for least; an invitation code counts as most, because not everybody has one.

**After a new account** its identity and its backup are set up without a question, because there is nothing that could be replaced. The recovery key lies in the vault until the user keeps it: one page offers that, now or later, and one line above the chats reminds of it. If any part of an identity is there by then, or another device, Melrakki asks as with every other account.

**The way to the browser and back** belongs to the app and knows nothing about Matrix, so that mail (section 4) uses the same one. iOS and macOS use the system's own sign-in window, Linux and Windows the default browser and a port of this computer that listens only on 127.0.0.1 and only for the attempt, Android the default browser and the redirect scheme. There is one attempt at a time, for ten minutes at most. The attempt is stored in the vault and removed before its answer is used, so it works once. An answer that arrives while Melrakki is locked waits for the unlock.

**With OAuth the server's account page does what a password does elsewhere:** Melrakki opens it, after showing its address, to remove another device, to allow a new identity and to change the password. The address comes only from the server's metadata and needs TLS. New tokens are stored before they are used, and one refresh serves everybody who waits for it. No network and a fault of the server leave the session as it is; a refusal leads into the soft logout of section 6, and so does a server that has given up OAuth, once the token has ended. Signing out revokes the session at the server, and fails if the server refuses that. Whether there is an account page follows from what the server says now, so a session that began with a password uses it too after the server has moved to OAuth.

Melrakki checks what a client can see (server capabilities, encryption of new bridged rooms, reachability of the provisioning API) and lists what is missing under "Technical". Of a bridge that is: whether its device is signed, whether it encrypts what it passes on, and whether it turns on the encryption of its chats itself. A missing API is shown as a possible improvement, not as a fault.

The Matrix SDK has no sliding sync, so we use classic sync with lazy-loaded members. Prototype 4 measured this: with 1,000 rooms the SDK's defaults take 16 s until the list is usable and block the interface for up to 0.18 s. Stage 1a therefore uses the planned fallback, with medians between 10.9 and 13.8 s against a limit of 15 s. Single runs on a busy Mac took up to 15.8 s, so there is little margin:

- A slim filter for the very first request only, and decoding the answer outside the interface isolate.
- Readiness comes from the sync events, not from the login call: the SDK gives its first request 10 seconds and hides a failure.
- Repeated in the real app with the encrypted database and on an iPhone before 1a is done.

**Bridge markers** do not touch this. With 1,000 bridged rooms in the encrypted database, asking for all markers takes 23 ms (22 to 26) on the thread of the database and holds up the interface for at most 6 ms, whenever somebody needs them. As important state of the SDK they would make every start read the rooms in 39 instead of 17 ms, and block the interface for 25 ms (20 to 41), more than one frame; storing the first sync takes the same time either way, about 1.3 s. Measured on the Mac as JIT code (`packages/app_matrix/benchmark/bridge_marks_test.dart`), not on a phone.

## 4. A complete email client

- IMAP with IDLE, SMTP, multiple accounts, drafts, folders, archive, search, To/Cc/Bcc, forwarding, attachments.
- Straight from the device to the mail server. Credentials never leave the device, unless the user turns on the watcher for an account.
- Rendered from sanitized HTML without scripts; external images and trackers blocked. Every mail has an original view.
- When replying in a person's conversation the channel is always visible, so nobody sends a mail instead of a message by accident.

### Accounts and new mail

**Sign-in.** OAuth 2.0 with PKCE in the system browser, never in an embedded view; otherwise a password over TLS. iCloud Mail needs an app-specific password, and setup links to the instructions. Tokens and passwords live only in the vault. Client IDs are build configuration and count as public; no client secret is treated as confidential. A build without a client ID hides that sign-in. The maintainer's private Google project is set to "In production" (unverified, with Google's warning at sign-in), because in "Testing" Google ends every sign-in after seven days. An expired sign-in shows one clear notice and loses no queued mail.

**Finding the servers** (2027-01-01). Address and password are enough; nobody has to know a server, a port or a kind of encryption. After the press Melrakki looks for them, mostly side by side, and the first of these that works counts:

1. what has worked on this device for this domain;
2. the list within the app;
3. who takes the mail of the domain (MX), if that is a provider of the list: a domain of one's own at a large provider;
4. the records for mail programs (SRV, RFC 6186 and 8314);
5. what the domain publishes over HTTPS, in the form of Thunderbird;
6. usual names of the domain and of its owner (`imap.`, `mail.`, `smtp.`, the name itself, `pop.`), at 993, 465, 143 and 587.

Trying means to connect, to check the certificate and to ask what the server can do. The search is a part of its own that gets the domain only, so neither the address nor the password can leave before. What works waits 1.5 seconds for something better. One server has 8 seconds, the name server 5, the website 6, and all of it 15. The name server is asked through the system, as for the keys of signatures; hickory-proto reads what it says.

A certificate that holds for another name of the same owner (Public Suffix List) leads to that name, where everything is checked from the beginning. A wrong name is never accepted, and there is no way on without the check. If the name belongs to somebody else, the app says so and offers it as another server to look at.

**Where the password goes without a question** (this replaces the rule that every unknown server is shown before). It goes only over an encrypted connection whose certificate was checked, and only to

- the owner of the domain of the address: whoever can have a certificate for a name of that domain has its mail anyway;
- a server that the domain names itself over HTTPS, because that is checked with the same certificate;
- a server of the list within the app, also if only MX has named the provider: a forger would send the password to a large provider, and not to himself;
- a server where signing in has worked before for this domain.

A server of somebody else that only the name server has named is shown with its name and one button, because such answers are mostly not signed and whoever controls the network can change them. A name that the user has typed is the answer to that question. The desk in `app_mail` holds this rule and refuses everything else, whatever a screen asks for. Hardly anybody knows which servers a provider has, so a question at every unknown one would only be pressed away.

**The user name** is the whole address, and after a plain "no" to that the part before the `@`. Never more than these two at one server for one press, because servers lock an account after a few wrong tries, and none after an answer that means something else. Sending can have another one than receiving. With a provider of the list only the address is tried.

**What is remembered** for each domain: the servers, their encryption and which form of the name worked. It lies in the vault, without address, name and password, also if somebody has typed it in, and stays when the account is removed, so that the next one there is easy. The 100 newest domains stay. It goes with the vault.

If nothing answers on any port for mail although names for it exist, and no other account has a connection, the network probably blocks mail, and the app says that. The servers, the password and the name that others see can be changed on the page of the account. Other servers are tried with the password that is there before they are taken.

**New mail.** On desktop, IDLE runs while Melrakki is unlocked. On iPhone and iPad, iOS ends the connection in the background, and a locked vault has no password, so by default new mail appears when Melrakki is open and unlocked. The settings say this per account. Android states its limits the same way.

**Watcher (opt-in per account).** A small open-source service on the user's own server that keeps an IMAP connection open and sends a fixed "New mail" through the push gateway, without sender or subject. It should get its own app password so it can be revoked alone. It stores no mails. Setup says plainly that this login can read the whole mailbox and now lives on that server. Turning the watcher off, removing the mail account or erasing Melrakki deletes the login and the push token from the watcher. If the watcher cannot be reached, Melrakki says that the login is still there and links to the page for revoking it.

### Sync

The server is the truth; the vault holds a mirror and a queue of local changes.

- One mail is stored once, with a table of its locations (account, folder, UIDVALIDITY, UID). Two mails count as one only if their whole header block and their size are the same and the provider's IDs do not say otherwise. In doubt there are two, so a mail can show twice but none hides another. `Message-ID` alone is never treated as unique.
- Changes come through QRESYNC, then CONDSTORE, then a plain comparison. When more changed than fits into one answer (20,000 mails, 8 MB), Melrakki asks in portions by CONDSTORE. A new UIDVALIDITY rebuilds the folder without losing drafts, rules or groups.
- First sync loads the last 90 days. Older mail loads on scrolling, attachments on demand, and server search covers the rest.
- Folder roles come from SPECIAL-USE, with a manual choice if missing.
- Read, archive, move and delete are queued offline and safe to repeat. Delete means move to trash. Acting on a whole conversation names the number of mails and can be undone.
- At most three connections per account; IDLE on the inbox, polling elsewhere.
- Sent copy: one setting per account, saved by the server or uploaded by Melrakki, preset for known providers. Either way Melrakki first looks for the mail in the folder by its `Message-ID`, so there is never a second copy. Where the server should keep one and has none after two minutes, Melrakki puts it there: the only copy must not get lost.
- A folder is read from its newest mail down, by places. Between the oldest mail that is here and the newest none is missing, so older ones come as portions of the whole folder and never for one person alone.
- Connections end at once at a lock. Only a mail that still waits so that it can be taken back gets up to two seconds to go out, as messages do.
- After a sleep, or in another network, Melrakki asks the servers anew: a dead connection says nothing by itself.
- What others have marked as deleted is hidden, as other programs do, and comes back if the mark goes.
- A mail that leaves a folder in another program can be on its way to another one. The sent mails, the archive, spam and the trash are looked through at once then. If it is in none of them it leaves its conversation, and the vault a day later. What the user has written stays, because that can be the only copy.
- A mail whose sending result is unknown is marked and never resent silently.

Tests: Dovecot, a server without CONDSTORE, a UIDVALIDITY change, connection loss while sending.

### Finding mails

(2027-01-02)

- **What is found:** the subject, the sender, the names of files, and what the sender wrote, without what is quoted and at most 10,000 letters of it. Words are found from their beginning; in the first three also from inside, as in messages. In the text that is left out, because the ends of all its words would make the index many times as large.
- **Where it lies:** each account has an encrypted file of its own for the index (`mail_N_search`), the same kind as for messages, which goes with the account. It knows mails by their numbers only. The own words lie in the file of the mails, so that the index can be made again without the bytes, which can go to make room. Triggers of the database note each mail that came, changed, moved to another conversation or went, in the same step.
- New mails are taken in at once, with their text as soon as it was read. Older ones follow a few at a time. For mails from before the index the words come from the bytes that are here; nothing is loaded for it.
- **Every hit is read again** before it is shown. What is in spam, in the trash, or has a false sender is never among what the list finds. Spam, the trash and every other folder have a search of their own, false mails are found in the conversation of the unclear senders.
- **At the provider,** only after a press, and it says that the provider learns what is looked for. Only mails that are older than those here are asked for. What comes is shown and can be read, and nothing of it is stored: one old mail alone would leave a gap in its folder and in its conversation that nobody can see. So these do not open in their conversation. A device at work does not offer it.
- **After a change to another mailbox** the index keeps what the mails keep that stay here, and loses with them what goes. What a provider had found before is let go of at once: the same numbers can name other mails there.
- **In an order** the mail to which a search leads stands there itself, and not its card or line, because these do not say what was found.

### From mail to conversation

- Every address is its own identity, however its domain and its capitals from A to Z are written: another dot, a plus sign or a letter of another alphabet makes another address. Each mail keeps the address as it was written; for showing and writing, the way in the newest mail of that person counts.
- **A service that writes from several addresses is one conversation** (decided on 2027-01-01, loosened the same day after the first try with a real mailbox: too little joined by itself). It holds within one owner of a domain (Public Suffix List). Never at providers of personal mail, where everybody can be anybody, and never at the user's own domain, where colleagues write.
  1. **The same name joins**, whatever stands before the `@`. Capitals, blanks and characters that nobody sees make no difference in a name; letters that only look alike do. Two people with one full name at one company become one line that way. That is rare, and one press separates them.
  2. **The programs of a house are one conversation.** An address is one of a program if an office stands at the beginning or end of its first part (`no-reply`, `news-berlin`, `reply+7f3a9c`, a table in English and German), or if most of its first mails say that a program sent them: `List-Id`, `List-Unsubscribe`, `Feedback-ID`, `Precedence: bulk`, `Auto-Submitted: auto-generated`, headers of the large senders, or a return path for bounces. It belongs to the house if it has no name or that of an office ("Info"), if its name holds the chosen part of the domain ("Example", "Example Calendar", "The Example Shop"), or if it carries more than two names, as where a tracker writes with the name of whoever said something.
  3. A program with one other name ("Garden Letters" at a platform of newsletters) stays with those of this name only: platforms, shop systems and ticket systems write for many. "Lea via Example" from an address of her own is Lea.
  4. An address that was made for one case (`msg-82371102`) and does not say that it is a program joins nobody: two buyers called Max are two people.
  5. People with different names never meet. So each address counts with one name only, the first that it has used twice, and never with each of its names: otherwise somebody who once wrote as his company would bring all colleagues together.
- **What is one stays one.** An address is judged by its 200 oldest mails, and by the earliest of them that are enough. A new mail changes nothing any more after that, and still the order in which mails reach this device plays no part. Only older mails that are loaded later can add something, or deleting those that decided. A single forged mail with another name does nothing.
- **Different owners of a domain are never joined by the rule**, also not `example.com` and `example.net` with the same name. Anybody can buy the name of a company under another ending, sign his mails there, and pass every check. His mail would stand in the conversation with the real company, below what it has really written. That one mail from there was confirmed says only that he owns his own domain, so it does not help. Melrakki proposes such a pair instead, and the user decides.
- Joining moves no mail and no lane, and says nothing about who sent a mail: the check, the mark and the reasons stay with each one. An answer goes to the address of the mail that is answered, a new mail to that of the newest one from there.
- **The user has the last word.** He can join any conversations of one account, several with one press, take single addresses out again, and separate all of it. That holds from then on, also for addresses that come later with the same house and name, and while all mails are gone for a time. Separating takes back what he joined first; only then the rule. Who was taken out and is joined elsewhere goes alone. Everything can be undone, in any order. The screen offers conversations of the same house or with the same name first, and only as an order: a name proves nothing. Those with the same name are checked already, and nothing is joined before the button is pressed. Conversations of other accounts and the unclear senders are not offered, because they can be joined with nobody here.
- **What was joined is never out of sight.** It stands under the name from which the user started, at the place of its newest mail. The list goes there and lights it up once. A second circle behind the picture says that it stands for several, and the screen for joining names all addresses. If only some of them were kept at the end of the list, nothing stays there: otherwise a line from the middle of the list would seem gone. One that is kept at the top brings all others there.
- **Several at once:** "Select several" in the menu of a conversation by mail turns the rows of mail into rows with a mark. A bar takes the place of the search field: join, mark as read or unread, archive, trash, and unsubscribe if one is selected. One undo takes all of it back, except for read and unread. Chats step back meanwhile and cannot be pressed.
- **Tidying up:** Melrakki finds groups that probably belong together: one name at several owners of a domain, or houses that are called the same, such as `example.org` and `example.net`. A first name alone, the name of an office or working at the same company is not enough. Each group is a card with its addresses; the user joins it, gives it a name, or keeps it apart, and then it is never proposed again. What he has separated is not proposed either. The page of the mail accounts leads there, and with three groups or more a note above the list, which he can close for good.
- **A name of the user's own** holds on this device only. No server and no sender learns of it. The screen where he changes it says what the mails call themselves and from which addresses they come, and the title always has the address, so no name can hide who writes. Empty is the name from the mails again. Joined conversations have the one that the user gives them, otherwise that of the oldest one that has one; the names of the others come back when they are separated. If he takes an address out, the name stays with the group.
- **Each of its addresses is a lane** of that conversation (`SenderLanes` in `app_streams`), not each thread. Which address is the first lane, and where the others stand, is worked out when the conversation is opened and never stored. An address needs two mails for a lane. One is the same with and without "Hide My Email", and `no-reply-7f3a9c@` is the same as `no-reply@`. Whoever writes to a list has no lane. An own mail stands in the lane of the mail it answers. Older mails change no row that is there; only when the beginning of the conversation is known, the lines above the first mail of a lane go. Mails of a hidden lane are not marked as read.
- Apple's "Hide My Email" puts an address of its own in place of the sender, which holds the real one. Melrakki reads it for the name, and for the rule above: the part behind the last `_at_` is the domain, because no host name has an underscore, and nobody can choose such an address, because names at iCloud have 20 characters at most. It is never proof of who wrote a mail. The address of the relay is the one that is written to and that stands in the details.
- **The name of a conversation** is in this order: what the user calls it; the shortest real name that the newest mails use again and again, otherwise that of the newest one, where mails with an unconfirmed sender come last; for an office the domain of its owner; otherwise the address, or the one behind the relay. What is an address itself, has no letter or only says "noreply" is no real name. The legal form at the end and the country beside it are left out ("Lantern Tea Ireland Limited" is "Lantern Tea"); that is for showing only and joins nothing.
- Conversations have their own ID. That of a group is the one this device has known longest; the others lead to it.
- A mail without one clear address, or whose sender was found to be false, stands alone in a place for unclear senders. It is in nobody's conversation and nothing of it is lost. A `From` that is not written as it should be, such as `Hut: News <news@example.org>`, still has one clear address, and the mail belongs there. But nothing confirms such a mail, because programs may read it differently.
- A mailing list is where people write to each other: it has a `List-Post` address, or was sent to the address of its `List-Id`. It is grouped by that ID, with the author on each mail, and called after its name if that says something. Newsletters have a `List-Id` too, but are letters from their sender and stand there.
- A mail with several recipients stays in its sender's conversation as a mail topic lane. Other recipients are shown, "reply all" is a visible choice, and the whole thread can be opened as one view.
- A mail from the user belongs to its recipient; with several, to the first one, with the others shown. A reply that goes where a mail asked for it, to a `Reply-To` or to its list, stays in the lane of that mail. One that goes to somebody else belongs there. A Message-ID that a mail of the user has, or that leads to several conversations, says nothing here, because everybody who got a mail can copy its ID.
- A lane holds the mails of one conversation that have or name a common Message-ID, also that of a mail which is missing. It never reaches into another conversation: whoever names the mail of somebody else stays in the own one. In the view of the whole thread, mails from people to whom nobody in it has written are marked.
- The order in which mails arrive changes nothing. If a late mail joins two lanes, the one that this device has known longer gives the ID; whatever hangs on the other one still finds the lane. If the mail goes, both are back with their IDs and names. An ID belongs to one conversation: a mail that is away for a while, in the trash or with the unclear senders, comes back to its ID, its name and what the user had joined.
- Conversations are made of what the app reads by itself: the inbox, the sent mails and the archive, and for those who have no archive what was put into the folder with all mails from here. Mails that are only in spam, trash, drafts or a folder of the user's own are in the folder view only. So a look into a folder never changes the list of conversations, also not for the older mails of the archive that it brings here.
- `Reply-To` is used for replying, never for identity. The display name is only a label. If it contains another address or matches a known contact with a different address, the mail shows a warning.
- Assigning to a topic never moves mail on the server unless a rule says so.
- The classic folder view is always available, from the page of the mail accounts and the palette. It leaves out the inbox, because that is what the conversations are.
- **Folders** (2027-01-01). Spam is read with the inbox, at first its newest 200 mails, header blocks only. Every other folder is read once somebody opens it, in portions of 200, and followed from then on. What comes here by such a look stands in no conversation until that loads its older mails itself. How much is unread is the count of the server (STATUS), and is said only for spam and own folders.
- **Spam and back.** "Spam" moves the mails of others to the junk folder and marks them `$Junk`, "Not spam" moves one to the inbox and marks it `$NotJunk`. Where a server keeps no such marks they are left out. Both wait a few seconds like archiving, and undoing brings the marks from before back. Out of the trash a mail goes to where it belongs: the inbox, the sent mails or the drafts. A mail that was in spam or the trash first gives no notice when it comes to the inbox.
- **A mail in spam by mistake.** If one that is unread and at most two weeks old says it is from an address to which the user has written, or that is in the contacts, one line above the list says so, with the address and never with the name. It gives no notice and does not claim that the mail is honest. If the provider says that the sender is false, there is no line. Closing it holds for the mails that are there.

### Writing

- **Several addresses in one account** (2027-01-02). Each has a name and a signature of its own. An answer goes out from the first of them that stands in `To` or `Cc`, otherwise from that of the account; the user can choose another one for each mail, and for a new one. The server is told the same address as the sender, so what does not arrive comes back there. Whether a server lets one write from an address is known only after the first mail. Its refusal is told from that of a recipient by its words and codes, and said as what it is. Mails that come from such an address are the user's own.
- An address that is removed stays one of the user as long as there are mails that were sent from it. Otherwise they would stand in a conversation with a stranger who has the user's own address.
- **Addresses of "Hide My Email"** are proposed if a mail that Apple has passed on was sent to them, and only for accounts at Apple: no other server lets one write from them, and some put another address in its place without a word. Nobody can prove that such an address is the user's, so none is ever taken without a press.

- **Copies.** Who gets a blind copy is told to the server as a recipient and never stands in the mail, also not in the copy for the folder of sent mails. So only this device knows it, where it is stored beside the mail; on another device nobody can see it. Whoever stands in several fields gets the mail once, in sight if one of them is.
- **Format.** What the user types goes out as plain text, with the signs in it, and only if there are any also as HTML beside it. The package `markdown` of the Dart team, which comes with the Matrix SDK anyway, reads the signs; the HTML is written by our own code, from a fixed list of elements, without styles, and everything else is escaped. A link leads to `https`, `http` or `mailto` only. The signature, the quoted mail and the words of a mail that is passed on are never looked at for signs, because others have written them. Both versions have to read the same: if a word or a number would be another one, as in `1.` twice, the mail goes out as plain text only. Signs within a word are no signs, so `5*3*2` and `a_file_name` stay what they are.
- **Passing on a mail** takes what the reading view shows, as text, with the address of each link behind its words, and the files. Nothing of it names a picture in the web: whoever got the mail would tell the first sender when it is read. A picture without a file leaves only the words that stand for it, and pictures within the words that are smaller than 20 kB, mostly logos, stay behind. The new mail says who wrote the first one, when, and its subject, and not who else got it. It begins a thread of its own and does not name the ID of the first one. The signature stands below the user's own words and above that mail. A long text ends after 50,000 letters, and the page says so.
- The mail that was passed on is marked with `$Forwarded` on the server, where other programs know it, and only once the new one has gone out. If that goes out from another account, or the server keeps no such marks, there is none.

### Who really sent it

One component, `SenderCheck`, gives each mail a `SenderVerdict`: `verified`, `unverified` or `failed`, with the reasons that a screen can say in plain words. It is stored with the mail. `unverified` means that nobody knows; it is no accusation.

**What has to be right first.** One `From` with one address, at a domain that belongs to somebody by the Public Suffix List, in a mail that every program reads the same: no header twice, no signs in the name of a header that some programs cut off, no NUL, no single line ends, no characters that nobody sees in the name of the sender. In a subject such characters are only a warning: honest programs write soft hyphens and signs for the direction of a line. Otherwise nothing verifies the mail.

1. **The word of the provider.** Only the topmost `Authentication-Results` counts, only if its server is trusted for that account, and only if not more `Received` stand above it than where that server writes. If the same name stands in a second such header, neither counts, because the server lets others use its name. `verified` needs a DMARC pass for exactly the domain in `From`, or a DKIM pass of a domain that stands for it; an SPF pass alone or a pass for another domain is not enough. If the mail did not come straight from the server of that domain, its signature has to cover what one reads, as below.
2. **Our own check** if there is no such word: a DKIM signature, checked with mail-auth. The signer is the domain in `From` or one above it with the same owner. A domain below or beside it does not count, though DMARC allows it: `pages.example.org` can be in other hands. The key comes through the resolver of the system.
3. **What a signature has to cover:** `From`, the subject, the date and the whole text, and how the text is to be read (`Content-Type` and the like). Some large providers leave out the last. Then it is enough if the text can be read in one way only: as plain text, or as plain text and HTML between borders that begin and end it. What else is not covered, such as `Reply-To`, is known and gets no trust.
4. **`failed` needs three things:** the provider says no by DMARC, the domain in `From` asks to refuse such mails, and nothing in the mail shows how an honest one could have come to this, such as a mailing list, a mail that was passed on or a broken signature of the right domain. What stands above the word of the provider is from the provider itself and shows nothing of that kind. Our own check never says `failed`: lists break signatures, keys go, and name servers do not answer.

**Names.** A mail is not `verified` either, and says why, if the name of the sender holds another address, if it is the name of somebody to whom the user has written at another address (names of offices such as "Support" do not count), or if the domain looks like one that the user has written to or uses. What looks alike is decided by the skeletons of Unicode's UTS 39 with its list of confusable characters. Whom the user has written to comes only from mails that were sent from here or lie in the folder for sent ones. Once the user has written to the other address, it is known.

**Trusted servers are learned with a question.** Melrakki proposes a server that marks nine of ten of the newest mails, from at least five owners of domains, and whose name never stands twice in one mail. The user confirms it, and the question says what it means and whether the name belongs to the provider. Nothing is trusted by itself. Half of these mails at least have to hold a result for DKIM or DMARC in that header, otherwise a yes would change nothing. A no is remembered for the name, and "later" holds for a week. After a yes, and after it is taken back, the verdicts that rest on others than our own check go and the mails are looked at again; if the app ends meanwhile, that goes on when the vault opens. Mails older than a week ask no name server then either. Large providers are preset once a test with a real account has shown that they take out foreign headers with their name; so far none is.

**What the question for the key tells.** It reaches the name server of the sender, who can learn from it when a mail was checked. So Melrakki asks when the mail arrives, which says nothing about reading; each account has a switch for this, on by default. A mail that is older than a week when it first comes to the device did not just arrive, and nobody is asked. When a mail is opened that was not checked yet, it asks by itself only if the user has written to this address before; otherwise there is a button. It never asks for mail in the spam folder, and never if no answer could verify the mail. One sentence in the settings says what the sender can learn.

Only verified mail joins a merged person's conversation without a mark. Unverified mail appears there as a card marked "sender not confirmed", and so does mail that nobody has looked at yet, with words of its own. Failed mail stays outside. Automatic rules, order cards and one-time-code buttons need `verified` and the exact domain confirmed in the rule. Other mail can be added to a card by hand but never changes the card's data.

Tests: forged header, wrong server name, two headers, forwarded mail, lookalike domain, signed mails that were sent once more with other headers, name servers that lie, hang or answer too much.

### Rendering and untrusted content

- **Reading view**, the default: strictly sanitized HTML converted into Melrakki's own widgets. No browser engine, same on every platform.
- **Hidden text** is detected as well as possible, not with certainty; that would take a browser engine. What is not understood is flagged. The source text can be reached from every mail, not only from flagged ones, and the note is never described as proof that a mail without it is clean. Independent attackers test the rules again before release.
- **Original view** means original layout, not original rights. The platform's web engine shows the sanitized HTML with JavaScript off, a policy that blocks everything, no network, no cookies, temporary storage and no navigation. If an engine cannot enforce this, only the reading view and the source text are offered. Linux offers only the reading view and the source text in 1.0, because no mature engine package exists there; none was tested.
- **Remote images** are never loaded by a view. After a click Melrakki fetches them itself, without cookies or referrer, and checks type and size.
- **Logos of senders** are not images of a mail. Who writes is shown by the icon that the website of the domain has for phones and browsers, one for the owner of a domain (Public Suffix List), also behind "Hide My Email", and never at a provider of personal mail. On by default, with a switch (wish of the maintainer, 2027-01-01).
  - Only that website is asked, at the domain and with `www`, never a service that collects such pictures. An icon or a redirect at another owner's domain is refused: it would lend somebody the logo of somebody else. The same connecting code as for remote images is used: public addresses only, no cookies, no name of the app.
  - It is asked when a conversation is seen in the list, never when one is opened, at most once in 30 days whatever comes of it, or 7 if nobody answers, two at a time and only while the account is connected. It learns an internet address and a time. Whoever makes up a domain for one person can learn that this person's device has the mail in its list; that is the price, and the switch is the way out.
  - A logo needs a domain that has spoken: a mail that was confirmed, or only mails that nobody could look at, such as those from before the account. If mails were looked at and none was confirmed, or if the name or the domain imitates somebody, there is none.
  - The file is checked for size and pixels, drawn anew as a small square and only then stored, in the database of the account. It goes with the last conversation that could show it. SVG is not drawn. Where a website has no icon for phones, its old `/favicon.ico` is taken, opened by the decoder of Flutter with the same limits and shown small (wish of the maintainer, 2027-01-01). BIMI is left out: its logos are SVG, and there is no trusted way to draw it here.
- **Encrypted mail** always uses the reading view and never loads remote content, not even after a click. MIME parts are rendered separately, so decrypted text never mixes with foreign HTML.
- **Links** open in the system browser, with a warning when text and target differ or characters imitate another domain. Only https, http, mailto, tel and matrix are opened.
- **Media** is checked for size, pixels, duration and nesting before decoding. SVG is not rendered. Files from strangers load only after a click.
- **Deep links** are untrusted input: they open a preview or draft behind the lock, and never send, join or confirm. Login redirects are bound to a pending request by state and PKCE.

The prototype uses synthetic newsletters and hostile mails from the repository plus a private local set that is never committed. It passes when no request leaves and the marker search finds nothing.

### OpenPGP

**Comes after 0.1.0** (decided on 2026-12-27). Until then Melrakki recognises mails that are encrypted or signed with OpenPGP and says plainly that it cannot open or check them yet. It never shows them as damaged or empty, and hands them on as a file for another program. A signature that nobody checked gets no sign of trust. Answering or forwarding an encrypted mail says before sending that the answer goes out without OpenPGP. The rest of this section describes the later stage.

Melrakki writes no key-validity logic. The library must handle expiry, revocation, key flags, rejection of SHA-1 and MD5 signatures, and refusal of messages without integrity protection. It is Sequoia-PGP with OpenSSL, used under version 2 of the LGPL. rPGP with rpgpie accepted SHA-1 and MD5 signatures that claimed to be old enough, so it is not used. Before the first store upload the Sequoia project is asked in writing whether it agrees with our reading of its licence.

**Known gap:** GnuPG 2.5 asks for its own message format (packet 20) in keys it makes with default settings. Sequoia cannot read such mails. Melrakki says so plainly and never shows them as damaged; on desktop the installed GnuPG can open them later. Keys made by Melrakki do not ask for this format. Two libraries are not combined, because secret session keys would have to pass between them.

The binding is a small, fuzzed Rust crate with high-level calls only.

New keys are Ed25519/X25519 in v4 format; RSA keys can be imported. A signature is valid only if the key's address matches the From address.

**Key states:** verified (fingerprint confirmed) or discovered (WKD, Autocrypt).

**Sending rules, each tested:**
1. All keys verified: encrypt and sign automatically.
2. A key is only discovered: encrypt automatically for WKD, and for Autocrypt when both sides prefer it, shown as "encrypted, key not verified". For other Autocrypt keys the composer offers it with one click.
3. A recipient has no key: TLS only, and the composer says "not encrypted" before sending.
4. A reply to or forward of an encrypted mail never goes out unencrypted without confirmation that names the recipients without a key.
5. A changed verified key stops sending until confirmed.

Bcc recipients get separate copies. WKD is asked once per new recipient and can be turned off; public key servers are never asked automatically.

**Drafts** live in the vault and in Melrakki's encrypted sync. Uploading them to the mail server is off by default and always encrypted where the account has a key; otherwise Melrakki says the provider can read them. Decrypted text and its index exist only in the vault. If the subject cannot be protected, the composer says so.

- Import existing keys, create new ones, find keys through WKD and Autocrypt.
- Clear states: encrypted and signed, signed only, not encrypted, invalid signature.
- Protection against EFAIL: never load external content in encrypted mails, do not display messages without integrity protection.
- Private keys live in the vault. For hardware keys on desktop, optionally the installed GnuPG.

### Acceptance list for 1.0

- **Reading:** common character sets and encodings, broken MIME shown as source instead of an error, inline images, attached mails.
- **Writing:** plain text and simple HTML with a text alternative, quoting, signature and aliases per account, correct `In-Reply-To` and `References`, offline outbox.
- **Calendar:** an invitation appears as a card with title, local time, place and organizer; the file can be handed to the system calendar.
- **S/MIME:** signed mails are readable with the note "signature not checked"; encrypted ones say they cannot be opened. `winmail.dat` is named as such.
- **Spam:** the provider's junk folder comes first and gives no notices. Melrakki's own probability comes with the classifiers in stage 4 and is not part of the stage 3a acceptance; it only adds a mark and mutes the notice. "Spam" and "Not spam" move the mail on the server after a click. Nothing is deleted automatically.
- **Unsubscribe:** outside spam and only after a click. Melrakki itself sends something only for verified mail. Where nobody can confirm the sender, as with much that was passed on, it says so and offers only the sender's page, which is no more than a link in the mail; never for a false sender. One-click requests (RFC 8058) are sent only if a valid DKIM signature covers both unsubscribe headers, without cookies or redirects. Otherwise Melrakki sends a mail, which can be taken back for a few seconds, or shows the link's target and opens the browser. If nobody has checked the sender yet, the click is the consent to do so. Of `mailto:` only the address, the subject and the text count. A mail that came through "Hide My Email" is never answered past the relay. The vault keeps from which sender and list the user has unsubscribed, and when.

Each item has a test against the test mail server.

## 5. Objects and rules

1. **Detect:** structured data in the mail (schema.org) comes first, then similar subjects from the same verified sender.
2. **Suggest:** from three similar mails on, with a preview. Nothing happens without consent.
3. **Apply:** mails with the same order number become one card with picture, item, price and status. Every original mail stays reachable.
4. **Adjust:** conditions in plain language, plus a regex field for advanced users.

**How cards for orders are made** (2027-01-02). A card is stored nowhere. It is worked out from the mails that are here, one rule for each domain, and what the user has done by hand. So the order in which mails arrive changes nothing, a mail that goes takes what it said with it, and nothing is left of a rule that was undone.

- A rule holds for exactly the domain in `From`, neither for one above nor for one below, and only for `verified` mails. There is none for providers of personal mail and for the domains of the user.
- The data is JSON-LD or microdata with `Order`, `ParcelDelivery` or `Invoice`. A platform can pass on what its users write, with microdata in it. So microdata counts only where no JSON-LD speaks of an order, neither in the same mail nor in another one about the same order, whichever came first: a mail with such microdata stands beside the card, and the user can put it there. Nothing counts in what a mail quotes, and what is said twice and not the same does not count. It is read in a run of its own after the mail, with its own limits, so a mail is shown whatever stands in it. What can be read in two ways is left out: "1.299" is no price. Links in it are not kept.
- Without data a word for an order in the subject with a number behind it is enough. That gives the number and the mails, never a status or a price.
- An order is its domain, its number and its conversation: a platform sends for many shops from one domain, and two of them can have the same number.
- What the user does by hand has a way back for good, not only in the word that follows it: each mail of an order that was taken apart offers to make it a card again, and the page with the rules lists the domains for which nothing is proposed.
- Status, things and price each come from the newest mail that has them, and the card says from which. What speaks of the whole order counts before a parcel or a bill.
- The mails of a conversation are read and judged once while the vault is open. A new mail or another rule works out only what it touches, in pieces of a few milliseconds.
- Rules stay on this device until the sharing between devices takes them.

A sender can have any number of groups, such as orders, invoices and ads. A mail may belong to several, and each group has its own presentation and its own notification setting.

### Interchangeable classifiers

All suggestions come through one `Classifier` interface. It returns group, tags, spam probability, extracted fields and a reason. Implementations:

1. **Patterns and structured data**, always on, on the device.
2. **Local model**, on the device or on the user's own server.
3. **LLM API** of choice, off by default.

Rules for every model:

- It suggests, the user confirms. It never sends, deletes or moves anything on its own.
- Mails are untrusted: the model has no tools and its answer must match a fixed schema. A mail with hidden instructions can at worst be filed wrongly.
- Confirmed suggestions become fixed rules. That saves cost and stays traceable.
- Cloud use needs consent per account. PGP-encrypted mails and bridged chats never leave. The user sees beforehand which fields are sent.

Pattern detection runs on the device. Regexes run on RE2 in linear time, so a crafted mail cannot freeze the app. Automatic rules need a verified sender (see "Who really sent it" in section 4); otherwise a scammer could alter a real order card.

### People and local models

**Person.** A person has a random ID and any number of identities: bridge, login and remote user ID; a Matrix ID; or a mail address. Ghost ID, room ID, phone number and name are attributes, not keys. If a bridge replaces a ghost or room, the identity is updated and the link stays.

Suggestions need the same phone number or address from a confirmed bridge or verified mail, or one entry of the system address book that holds both, see below. The same name never causes a merge: it sorts the manual merge dialog, and it offers the entry of the address book that alone has it, always marked as not proven. Manual merging is one action from any chat. Every merge shows the identifiers and can be undone. A new identity never becomes the reply channel on its own.

**Built first, before the rest of stage 4** (wish of the maintainer, 2027-01-01): joining chats by hand.

- From the list or the details of a chat with one person the user looks for the same person, sees through what each is reached and by which ID, and confirms. Who is probably the same comes first, at most five, each with the reason: the same contact or number, the same name also in another order or spelling, a user name that holds it, a part of it, or one slip. Two at one account of a service, somebody already joined and a first name that several have count less. Nobody is chosen in advance, and equal names say that they prove nothing. Everybody else follows by the newest message. Whoever was taken apart from this person is only found by the search. `LikelyPeople` in `app_core` decides it. Separating is one press, and both can be undone at once.
- It names the Matrix IDs of the people, `Chat.contactId`, and no rooms. So it holds when a bridge replaces a room. If a bridge gives somebody a new ID in the same private chat, that one takes the place of the former by itself; anywhere else they have to be joined again. Only chats with one person count: one that a stranger has come to stands alone, in the list at once, and in a conversation that is open from the next time on.
- The list has one line for the person, at the place of the newest chat, with the name and the picture of the one that was joined first, unless another is called more as people are: a name goes before one with ornaments, that before a handle, and that before a number. It has the signs of all services. Reading, muting, keeping at the top and putting aside mean all of them. Leaving and hiding are not offered there, because nobody means all with one press. A chat in which nobody has written never folds the others away with it, and two of those joined are in the list as well. After joining the list goes to the line, which lights up once.
- **The conversation shows all ways by their time, each as a lane** (`WayLanes`), in the order in which they were joined. What is written goes the way whose tab is chosen, and the field names it. Everything that can be done with a message from another way leads there first; nothing moves by that, because all ways are one page and only the field changes. Only one way alone can be shown, as with lanes; that lasts while the conversation is open. It opens once all ways are there, but waits for none longer than a moment: one that never opens, or cannot be opened, keeps its lane, and the conversation says that it is not here yet, with a way to try again. "New messages" stands at the oldest one that is new in any of them, also in one that came later. Who is writing and what is pinned is that of all ways, each with its service. **While it is open it is a conversation with a person and not one of its chats** (`OpenWays`): its ways only become more. Until the members of a chat are loaded it can look like a group, have no bridge or be out of the list; then what was known before counts, and what was shown stays. It ends when the user leaves it or says that these are different people. The same goes for the addresses of a conversation by mail.
- **The way that is used most** counts for the signs at the picture and for where a conversation begins, never for the lanes and tabs, which keep one order. It is worked out from the messages of the last 60 days that this device has, own ones counting double, without asking a server: at most once a day, and when a way comes or goes. Another one takes the place only if it is ahead by more than a third. A conversation opens with the way in which something was begun, else with that of the newest message if it is unread, else with this one.
- **Threads of a way** have no lane between the ways. Their messages keep the line that names the thread, and a thread that the field writes to has a tab behind that of its way. Where a way is shown alone, it has its own lanes like any other chat.
- **What one way has not loaded is never shown as if nobody had written.** All that is loaded of every way is there, whichever is open. Above the oldest message of a way that goes on, while older ones of others stand further up, a line says "Older messages on Signal", and they load as soon as it is near. After four pages that bring nothing only a press asks again. While somebody searches, the open chat and the mails are shown, because these are what is searched; going through the other chats as well is open.
- **A name by hand** for every person and every group, from the long press and the details, also with one press from what the contacts and each service say. It is for the user alone and never becomes the name of the room. It hangs on the Matrix ID of the person, in all ways of somebody who was joined, and of a group on its chat; a chat that a bridge puts in its place gets it too. Joining takes the name of the one from whom the user started, or else the only one there is. Separating leaves it with both. The details always say what the services call them. It is a kind of its own in what devices share, `names`.
- **A mail address is one more way** (wish of the maintainer, 2027-01-02). It can be joined with the chats of a person from both sides: a conversation by mail with one person, never a list, somebody unclear, an office or a program (`isOfService`), and nothing that can be unsubscribed from. One entry of the address book that has both is a strong reason; a name or the part before the @ is a weak one, and the name of a mail that is not confirmed is none. Nothing is joined by itself.
  - **It holds by address,** `mailto:` and the address as `mailContact` writes it, among the contacts of the person. So it is found in every mail account, and removing one takes nothing away. All addresses of a conversation by mail go in and out together. At most nine are stored, and any of them finds the whole conversation. A version of the app that knows nothing of mail finds no chat for such a contact, shows what it knew and keeps it. Mail addresses alone are joined in the vault of the device, as in section 4, and not here.
  - **One line,** a `Chat` with `mails`: the newest of both, what is unread in both, all signs. Reading, muting, the top and the end mean all of it. A mail of somebody who is muted gives no notice. Separated, each part is as it was; a name by hand for the mail stays with the mail.
  - **One timeline** out of both, `mergeWays`: by the time, and of two of one moment by their names, so that the order depends neither on which way is open nor on what came first. Mail is never the open chat: `openChatProvider` is always a chat, and `mailWayProvider` says that the field writes a mail, and where.
  - **What nobody has confirmed** follows "Who really sent it" in section 4. The store keeps mails with a false sender with the unclear ones and spam in its folder; the screen leaves both out as well, for the moment in which a verdict changes. `MailDesk.falseMailsFrom` finds them by the address that they name.
  - **Where an answer goes** is always the address in the head. If the sender is not confirmed, every other address than that of the sender is called another one there, also at the same house; with a confirmed one only that of another house.
  - **Two fields and two ways out.** Each asks right before it sends whether it is the one that is chosen. What is being made ready when the user changes is not sent.
  - **A text that was begun** for a mail goes with its account, also one from before this rule: nothing could lead to it any more.
- It lies in the vault and is one more kind of what devices share, `people`. If two devices joined somebody in two ways, the first ID counts on all of them and nothing is joined that nobody said. **Who was separated stays separated:** for each two people the newest word of the user counts, whichever device said it and in whatever order the records come (`PeopleWords` in `app_core`). So each pair has its time in the record, and an undo is a record of its own, because another device can have gone on with what is undone. Where nothing is sure, people are apart. Older versions read over the times; they show two people as joined if a record of a device that was away comes after the separation, until they are updated. Separations and undos have half of the room of the kind. Above that the oldest go, but none that a record still speaks against, so forgetting joins nobody; only a device that was away since before then can bring them together again. Showing that conflict is open, and so are suggestions by telephone number, and a workplace device, which does not offer it.

Tests: changed WhatsApp IDs, room replacement, two strangers with one name, undoing a merge.

**System address book.** Optional, off until the user turns it on, and nothing depends on it. A phone number and a mail address have nothing in common by themselves; an entry that holds both is the missing link.

- **Asking:** Melrakki explains the use first and lets the system ask only then, at a moment where it helps, such as the first merge. A refusal is not brought up again. If the system lets the user share only some entries, that is enough.
- **Merging:** "Merge WhatsApp and email of Lena Brandt?" The user confirms one or several at once, sees the identifiers, and can undo it. Nothing merges by itself. If a number or address stands in several entries, as with a family's landline or an office mailbox, there is no suggestion.
- **Names and pictures:** the entry's name replaces a bare number, and its picture is shown if the user wants. The name a person gave in a service stays visible in the chat info. A name from the address book never confirms who somebody is.
- **New chat:** the search finds entries and shows the services already known for them. Whether a number is reachable on another service is asked only for that one number after a tap, because the service learns it.
- **What is read:** names, numbers, mail addresses and pictures, no notes, birthdays or postal addresses. Numbers are compared in international form through an established library.
- **Where it stays:** in the vault on this device. It is never changed, never uploaded, never handed to a bridge, a model or the agent, and never synced; only merges the user confirmed sync. Turning it off deletes the copy; confirmed merges stay. The workplace profile does not offer it.
- **Mail:** an entry never replaces the check of the sender. Unverified mail stays marked, also if its address is in the address book.

| System | Source |
|---|---|
| iPhone, iPad, Mac | The system's contacts |
| Android | The system's contacts |
| Linux | No common interface: a vCard file that the user chooses |
| Windows | The same |

**Built on 2027-01-01** for iPhone, iPad, Mac and Android with `flutter_contacts` 2.6.4 (MIT, chosen by the maintainer), and for Linux and Windows with a vCard file that its reader opens, on an isolate of its own, for 20 seconds at most and with at most 100 numbers and addresses of each entry. What the user has said of an entry goes on with the one of the same name in the next file, if it is clear which that is:

- **Only `SystemContacts` in the app uses the package,** which could write as well. The app asks for the right to read, has no right to write on Android, and no entitlement for notes. It reads names, numbers, mail addresses and the organisation, which is the name of an entry without one.
- **Where a number comes from:** the ID of somebody at WhatsApp, if the profile knows it as a number and not as an internal one (`lid-`), and the topic of a private chat at Signal, if the bot itself has written it (on by default in its settings). Telegram, Instagram, Messenger, LinkedIn and Discord name none. For people at WhatsApp with an internal ID the API of a bridge names the number: while the contacts are switched on, it is asked for its own contacts once a day at most, or when somebody new without a number comes, and the answer stays on this device and goes with the switch or the bridge (built on 2027-01-02; it does nothing until a screen can open the API).
- **Without a number** somebody at a confirmed bridge who has the name of exactly one entry, and is the only one of that name there, is offered: in the details of the chat, under "Same person", and for all at once in "Contacts", where nobody is chosen in advance. Any other entry can be chosen by hand. Nothing of it happens by itself, and it stays on this device. Whoever is joined has the entry in all ways that one of them leads to.
- **The name:** what the user has given by hand, then the entry, then the services.
- **Numbers without a country** get the one of the user's own number, if a bridge says it, or else the one that at least three numbers and two thirds of them have, and only where a zero before them or ten digits in North America make it sure. The language of the device says nothing. Everything else fits nobody. This is the place for an established library, which needs the maintainer's yes.
- **The copy** has names, numbers and addresses, and is there in the first frame after unlocking. Of those who stand in a chat or a mail a small drawn picture lies there too, of 192 points, and goes with the contact, a new picture and the switch; the large one is asked of the system. Notices do not use the entry.
- **Mail** of an address that one entry has gets its name and picture, unless the newest mail is not confirmed. Chats and conversations by mail with one entry are proposed to be one. Whoever the user has taken apart is never proposed together, nor chosen in advance.
- **Open:** entries in the search for a new chat; names in groups.

The way for each system, above all inside the Mac and Flatpak sandboxes, is tried out at the start of stage 2. Import of a vCard file works everywhere as the fallback.

Tests: access refused, limited and withdrawn; one number in two entries; numbers with and without country code; a forged mail from a known address; no contact data in requests, logs or synced data.

**Local models.** No core feature depends on one. Models are optional downloads; size and licence are shown first, and only files whose hash is pinned in the signed app are loaded. A system service is used only if it can be forced to stay on the device. A user's own model server needs HTTPS and the same consent per account as a cloud provider. Inference stops and releases its memory when the app locks.

**Transcription** starts on request, covers German and English, and stores its text in the vault. Default: a multilingual Whisper model through whisper.cpp. Its size is chosen in stage 1b by measuring the oldest supported iPhone, a Mac and a Linux computer; a larger model is optional. Too weak a device does not show the control. The engine for classification is chosen the same way at the start of stage 4.

## 5a. Chat features from the start

- **Media:** photo albums, videos, files, full-screen view, selectable compression; metadata such as location is removed before sending. Everything that is chosen, pasted or dropped is shown before it goes out, with caption, order and size. Pictures are always drawn again. Videos and other files go out as they are, and the app says before sending that they can tell place, device and author.
- **Voice:** recording with waveform, 1x, 1.5x and 2x, playback continues after switching chats, on-device transcription. Held to the ear, a phone plays it in the earpiece. A recording that somebody leaves, also by the lock, is neither sent nor lost: it waits with its chat in the vault. Only a crash or a killed app loses what was not finished. On a phone that is covered nothing plays on, because the content of the app is closed then; playing there would need the vault to stay open and waits for a decision.
- **Playing and recording** never leave memory: no temporary file, no local port. No published package does that everywhere, so one small plugin of our own hands the bytes to the player of the system: AVPlayer, GStreamer, Media3 and Media Foundation. Voice messages are written and, where the system cannot read them, read with the Opus library. WebM does not play on Apple systems; Melrakki says so and offers to save the file. Results and limits are in [prototype 11](prototypes/11-playback.md). `app_player` is built from it. On Windows it reads and writes voice messages but does not play yet: the app shows that this is not available there.
- **Conversation:** replies, threads, reactions, editing, deleting, read receipts, typing indicator, polls, location, scheduled messages, stickers, GIFs, link previews, search.
- **Calls** come after 1.0 (see section 10). Until then the app shows no call buttons.

If a bridge cannot do something, Melrakki does not show it there.

**Pictures of people and chats** stand wherever somebody is named with room for one. A chat with one person shows that person, a group its own picture, and whoever has none their initials or a symbol. If there are several pictures of a person, the first of these counts:

1. the one the user has chosen for them (stage 4),
2. the one of the device's address book, if the user has allowed that; off by default (stage 4, or a small piece before),
3. the one of the service over which the user writes with them most, counted on the device over the last 90 days in both directions. Another service takes over only with a third more messages, so that the picture does not switch back and forth,
4. any other, the newest first,
5. the initials.

Until people are joined over several services each private chat is one person, and 3 and 4 are the picture of that person and the one of the room. One function decides, `choosePicture` in `app_core`; whoever knows another picture only adds a candidate. Small versions come from the user's own server and lie in the vault, up to 40 MB, 8 MB on a workplace device. Ones not seen for 90 days go. The user sets, cuts, removes and takes back the own picture and that of a group.

**Native Matrix chats** need no bridge and are complete by themselves:

- **New chat** starts on Matrix. A person is found by name on the user's homeserver, by full Matrix ID, by link or by QR code. Connected services stand beside it as a choice and are never picked silently.
- **Reply channel:** a reply goes through the service of the message it answers. Without one, it goes where the person last wrote, because that is where they read. Where nobody has written yet, Matrix is chosen if the person has it. The channel is always visible and changes only by the user's hand.
- **Invitations** appear as requests with the inviter's full Matrix ID, to accept, decline, or decline and ignore. No picture or link from a stranger loads before that.
- **Leaving a chat** works from the list with a swipe, the menu or a key, and can be undone for five seconds, in which nothing is sent. Where something is scheduled it asks before instead, and says that this is cancelled. A chat of a bridge is only hidden there until somebody writes, as long as the app cannot know what leaving does at the service.
- **Groups and rooms:** create, invite, remove, leave, name, picture, roles and who may join; join by address or invitation, also on other servers; ask to join where a room allows it.
- **Matrix links** (`matrix.to` and `matrix:`) open inside Melrakki, with a preview and a question before joining.

**Scheduled messages** use Matrix delayed events, so the server sends them even when all devices are off. In encrypted chats Melrakki encrypts first and schedules the encrypted event. It uses the specified endpoints, or the newer of the two unstable ways; the older one is left out, because a server that does not know it would send the message at once. Without server support the control does not appear.

- **What waits** is listed on every device of the user if the server can list it, as Synapse does; this is not in the specification yet. Otherwise only the device that scheduled a message knows it, and says so.
- **Changing** means cancel, then schedule again, newly encrypted. It needs a connection. Nothing that waits is changed without the user, also not when people join or leave. The dialog says that devices or people who join later may not be able to read the message, and the chat offers "Update it" when that has happened.
- **If it did not go out,** the device that scheduled it says so in the chat, above the chat list and with one neutral notice, the next time it is open. A server may drop a message without a reason, so the words claim no more than is known. One that is gone from the server before its time stays there with its words as well, without a notice: another device can have cancelled it or the server can have lost it, and nobody can tell which.
- **Files, albums and voice messages** go to the server when they are scheduled, encrypted as always and each once: other words or another time leave the file where it is. An album goes out in its order, at most five messages in one minute. The own copy stays in the vault until the message was sent, cancelled or put away; it counts for the space there and is never cleared away. Matrix has no way to delete a file from the server, so what is cancelled leaves its encrypted copy there, and the app says so.
- **Before the user leaves a chat, signs out or takes a chat from a workplace device,** one question says what becomes of what waits. Leaving cancels it. Signing out and taking out let the server send what it has, unless the user chooses to cancel first; then nothing else happens until the server has confirmed that. If others put the user out of a chat, what waits is cancelled and told.
- **Not scheduled** are polls, places, edits, reactions and deletions.

Scheduled **mail** waits in the vault and needs a running, unlocked Melrakki; the dialog says so. If the time has passed, Melrakki asks before sending.

**Polls** are read in both forms in use and sent in the one that Element uses. A press on an answer votes, and a second one takes the vote back. It shows at once and leaves after a second without another press, or when the chat closes, so whoever looks for their answer sends one vote and not five. The choice is written down at once: if the app ends within that second, the vote leaves at the next start. A vote for words that changed within it is not sent. Everything is stored first and works offline. Ending asks once, because nothing takes it back. Votes count by the rules of MSC3381, the same on every device whatever order they come in. A vote can be changed until the end; nobody is asked for an end date. Votes and an end count only if they are protected well enough compared with the poll, not with the chat, so a poll from before the encryption keeps its votes. What is uncertain is named below the result. An edit after the first vote is not shown. On purpose this is stricter than Element Web, which shows such an edit, counts votes and ends that came unencrypted to an encrypted poll, and of two votes of one moment takes the one that reached it first; here the smaller ID counts, so that all devices agree. Its shares are of all choices, ours of all people. Who voted for what can be looked up as soon as the result may be seen, because every device in the chat receives it anyway. An author can correct a poll until somebody has voted. An answer whose words change gets a new ID, and so do all when the question changes, so that no vote counts for words its voter did not see. Element Web does the same, but goes on showing the words from before until its page is loaded anew, and in an encrypted chat it cannot load a corrected poll at all after that, not even its own (1.12.36). The form of an unfinished poll is kept in the vault like a draft: over a lock and a restart, on a workplace device only for the chosen days.

**Stickers** are imported from files, taken over from a received one, or come from the Matrix image pack of a room or bridge. Own ones lie in the vault and not on the server, because the pictures of a Matrix pack are never encrypted. In an encrypted chat a sticker is sent encrypted. A received one can be forwarded to any chat without a pack: it is drawn again and goes out as a new one. Own stickers are not shared between devices; the panel says so and saves a pack as a folder. Creating packs in rooms comes after 0.1.0.

Whether a picture or a sticker of others loads by itself follows the stricter of two rules: ours, which never loads in chats with strangers, and the setting of the account (`m.media_preview_config`, and its earlier name `io.element.msc4278.media_preview_config`, the only one that Element Web still writes). A value that is not known counts as no. This holds on a workplace device too.

**GIFs** are uploaded as encrypted media in encrypted chats, so recipients never contact a provider. They come from files, the clipboard and the keyboard. What a keyboard gives, also its stickers, is shown before it is sent; only PNG, JPEG, GIF and WebP count, by their content, and an address beside them is never followed. Only keyboards of Android can hand over a picture; elsewhere they copy it, and the menu of the field offers to paste it. On iPhones and Macs the app reads a copied GIF, WebP, PNG or JPEG as it was copied, so one that moves still does; iOS can ask first. Other kinds and other systems give a still picture. A GIF or WebP goes before text that is only its address; other text goes first. GIF search is off until the user enters the address of a small proxy on their own server; the search service then sees only that server.

**Location** sends one position after a tap, exact or as an area of about one kilometre, and shows coordinates with "Open in maps". Coordinates can also be typed; that is sent as a place and not as where somebody is. No map tiles are loaded, and live location is not in version 1.

**Formatted messages** (2027-01-02) are read from `formatted_body` with the parser `html`, which comes with the SDK, and become the same blocks as a mail: a list says what is allowed, and there is no block for a script, a style or a picture from elsewhere. Size, depth and the number of elements are bounded before and while it is parsed. What cannot be read, or hides a word behind a spoiler, is shown as its plain text. Messages that are written here still go out as plain text.

**Link previews** are fetched by nobody but the device of the sender, after a press on a button that names the site, and travel inside the message. No homeserver and no receiver fetches one. In encrypted chats they are off by default, for showing and for adding. A message with a link that goes out without a preview carries an empty list, which asks other apps and bridges not to fetch one either. The list stands under the name of the proposal MSC4095 and under the older one, because Element, Beeper and the bridges read only that.

**Ignoring a user** and **reporting a message** to the server admin are part of stage 1a.

## 5b. Lanes

The leitmotif is a branch graph. It answers two questions: which things run in parallel here, and where does my reply go?

**A lane is one thing:** a service, a mail topic, a thread or an order. It has a name, a symbol, a color and a fixed column.

- **Origin is truthful.** Only a thread forks, at the message it answers, and merges back when finished. Services, mail topics and orders start on their own with a symbol and end with a check.
- **Open lanes end in reply tabs** above the composer. The selected lane is thicker. Choosing the selected tab again shows only this lane, see "Showing single lanes".
- **State sits at the live end:** unread count in the tab. A "your turn" mark comes later and only when it is certain.
- **Gaps over six hours** break the lanes with a dashed section and a caption. Distance never represents time.
- **When a lane's start has scrolled away,** its symbol stays at the top edge. Color is never the only cue.
- **No reply tabs and no graph** where a chat has only one lane. A thread with a single answer counts as none: it has a caption and a quote. From the second answer on it has its line and its tab, and keeps them while the chat is open.
- **A thread rests** after three days without a message, and its tab goes. The next message opens it again. It never rests while it has unread messages, a draft, or something that waits to be sent, nor while the chat is open. It can be finished by hand, on this device only for now.
- **Limits:** three columns on a phone, four on a desktop. Further lanes share one neutral "+N" column. A finished lane frees its column.

### Showing single lanes

The merged view is the default. It must be easy to see one conversation as the other person sees it.

- **Look:** resting the pointer on a tab or a line, or holding a tab on a phone, fades the other lanes. Nothing moves, and letting go ends it.
- **Only this lane:** choosing the selected tab again, or a shortcut, takes the messages of all other lanes out. The rest closes up and reads like the chat in that service. The message in the middle of the screen stays where it is. At the end of the chat the end of the lane is shown instead, and a lane that fits on the screen is shown completely. A thread keeps the message it answers. A bar names the lane and offers "Show all"; Escape does the same.
- **Hiding one lane:** the menu of a tab and shortcuts hide or show each lane by itself, so any combination is possible.
- **The services of one person begin without lines** (wish of the maintainer, 2027-01-02). The conversation looks like one chat, and a light at the edge of each message has the colour of its service. A button at the title unfolds into a switch for each service and one for the lines. The state is the same as above; lines on or off holds on the device. `DESIGN.md`, "One chat, or a line for each service".
- **Where we were:** with a single lane shown, a mark says how far the other person has read, if the service reports it. Without a report there is no mark, never a guess. In a thread a report for that thread counts, or one for the whole chat; one for the main lane says nothing about a thread. Only in a chat with one other person.
- **Nothing gets lost:** hidden lanes keep their tab, muted, with their unread count. A message counts as read only once it was shown. A quote or search hit from a hidden lane shows that lane again. The bar says how many lanes are hidden. A message in a hidden lane gives a notice although its chat is open. What came while a lane was hidden counts as read only once somebody has seen the first of it. Something is hidden only as long as a tab says so: when the last hidden lane ends, all are back.
- **It is a view, not a setting:** leaving the chat shows all lanes again. Replies go to the shown lane.

### A thread on its own

A thread can be far above what the chat has loaded, or in a part that this device never had.

- **Shown alone it is whole.** Its messages are asked from the server by their relation to the first one, then the edits of them and the reactions, each page checked as if the server lied. One load asks at most 20 times, whatever the answers say; more comes only when somebody asks for it, and never more than 5,000 messages. Of the messages that are answered there and lie elsewhere, at most 50 are asked for while the chat is open. If the server asks for a rest, no thread is asked for before that is over.
- **It stays in memory** as long as somebody looks at it or the field has an answer to one of its messages. In the stored timeline it has no place: a chat there is one piece with one end where older messages go on, and a guess would hide a gap. So nothing changes in the chat itself, neither what is loaded nor what counts as read. A workplace device shows only what its days allow and stores none of its messages. A picture or a file that somebody opens there lies encrypted among the files like any other, and goes at the next unlock.
- **What this device has comes first**, from the notes on every stored message. If the database has everything since the first message, no server is asked. A stored message that the server does not name any more was probably deleted: it is asked for by itself, and left out if there is no answer.
- **Offline** the stored part is shown, and the rest is said. It is asked for as soon as the server answers again. After a gap in the sync the thread is read anew, while what was there stays.
- **A server without these questions** (Matrix before 1.3) makes the chat load back to the first message, at most 20 pages at once. One that does not go deeper than one step (before 1.10) names the newest edit of each message, but not all reactions; that is said.
- **The list of all threads** comes from the server, by the newest answer. Without it, from the notes of this device. Only the server says how many answers there are.

Tests: every combination of up to four lanes keeps order and graph rules; no receipt is sent for a hidden message; the anchor message does not move.

### Deriving lanes

Pure Dart in `app_streams`, worked out from the messages each time a chat is opened. Stored are only the column a lane had on this device and the message after which the user finished it. The color follows from the column.

| Lane | Identity |
|---|---|
| Service | One chat or conversation by mail with a person whom the user has joined with others |
| Thread | Room plus `m.thread` root; a plain reply opens no lane |
| Sender | One address within a conversation by mail, as a reader sees it |
| Mail topic | Message-IDs in common within one conversation (`References`, `In-Reply-To`), or joined by the user; never the subject |
| Order | Rule plus order number |

Inside one room, messages keep the order of the server: receipts follow that order, and a false timestamp must not hide a message far above. Only where several rooms or mail meet, the time plus the event ID decides, frozen on arrival and never against the order inside one of them. In the list of chats a message that claims a time in the future counts from when it came.

A lane takes the lowest free column and keeps it. Loading older history never changes rows that already exist.

Rules from prototype 9 and check C:

- Each lane knows whether its first message is loaded. Until then it is drawn up to the oldest loaded row, so loading history changes nothing below.
- Column 0 belongs to the main service.
- Where time decides the order, a late message older than its lane's start is placed right after that start. A late finish never cuts off later messages of the lane.
- Threads are accepted in every room. "Reply in thread" is offered in bridged chats only where the room reports the `thread` capability or the profile names it: WhatsApp announcement groups, Facebook community chats and, to be checked in stage 2, Discord. Each Telegram topic is a room of its own.
- The SDK drops unread counts per thread, so Melrakki counts them from the receipts. The server's own count can lag behind a first receipt.

Rules of the lanes as built:

- Only messages that arrive or change alter the rows that are there. A lane that opens for another reason has its tab at once, and its line begins at the next row: one that is found further up and has not rested or has unread messages, or a rested one in which something is being written.
- Rows that were left in the main lane for this reason join their thread when the user changes which lanes are shown, or when its next message comes.
- A draft or an unsent message alone holds a tab only as long as it is there. Sending it opens the lane.
- A lane that the user finished has no tab until something newer comes, also after a gap in the sync. While something in it is unread, being written or waiting to be sent, the tab stays; what waited at that moment belongs to what is finished. If the chat is closed before it is sent, the device no longer knows that, and the lane opens again.
- A message that arrives at the end opens its lane, however old it says it is. One that is put further up, or whose thread becomes known late, does so only if the lane had not rested when the chat was opened.
- With hidden lanes the main lane always has its tab, so its unread messages are never out of sight.
- Unread messages name a lane before one of them is loaded, so a busy chat does not hide it.
- Lanes in the "+N" column stay there while the chat is open. A lane moves to another column only if its own was taken in the meantime.
- A thread that is shown without the main lane keeps the message it answers.
- At most 2,000 lanes are worked out for each open chat. The messages of further threads stay in the main lane.

Rules from [prototype 14](prototypes/14-threads-and-holding.md):

- The database notes the thread of every message, because a deletion takes the relation away. For an encrypted message only the relation outside the encryption counts.
- A message for a thread names the last message of the thread that is not deleted, looked up when it leaves. If the server refuses the thread, the message is marked and never goes out without it by itself.
- Whether a bridged room takes threads comes from what its bridge says, see "What a chat of a service can do" in section 3. Where neither it nor the profile says so, there are none.
- A receipt for a thread names the newest event of the lane that is not deleted; the server refuses a deleted one. While all lanes are shown, one receipt for everything goes out as before. While some are hidden, each shown lane gets its own and `m.fully_read` stays where it is. This is the default until the maintainer decides otherwise.
- A message is read if it is at or before the position for everything or that of its own lane. `m.fully_read` counts for the main lane only, and an own message ends the unread ones of its lane. An own reaction, change or deletion, a deleted message and one sent by a schedule end nothing: they do not show that somebody has read. An own message does not take away the user's mark for an unread chat.
- A receipt that the server refuses is never repeated without its thread. The lane stays read on this device alone. A server without Matrix 1.4 is told nothing while lanes are hidden, and everything once all are shown.
- The message that stays in the middle is held exactly, also while the list scrolls.

### Drawing lanes

One painter around the list draws all lanes, from the symbols at the upper edge to the tabs. In every frame in which the rows move it asks those that are built where they stand and what they say about the lanes, so the list stays virtualized. Prototype 9 let each row paint its own piece; that is changed for two reasons: a lane is one line across all rows, so there is no border at which it could show a seam, and everything can be moved to whole pixels wherever the list comes to rest, which a row in a layer of its own does not know. Bends are at most 40 px high. Animations repaint this painter only, never the layout. The width of the room for the lanes changes only while the end of the chat is in view.

Targets: 8.3 ms per frame at 120 Hz, at most 1 ms of it for the graph. Prototype 9 met them on an M1 Max with 10,000 rows of random height, four lanes, paging and late messages, without seams or jumps; the graph took 0.33 ms at most. The app's own conversation keeps to them while it scrolls through 10,000 messages with lanes on the same computer: with five threads at a time at most 0.53 ms for the lanes, with 300 of them 1.25 ms in one frame of 1,100, and every frame within 8.3 ms (`app/integration_test/lanes_speed_test.dart`). Where macOS slowed the hidden window down to about a fifth, a few frames in a thousand needed up to 1.7 ms for the lanes. A message that arrives while so many are loaded takes longer than a frame, with threads and without. iPhone and slow computers are still to be measured.

Screen readers do not see the graph. Each message announces its lane and offers "next in lane" and "reply in lane".

### Shortcuts

Every command is registered once in the action layer (see 5d) with a name, a group and a default binding. Menus, tooltips, the palette and the settings read from there.

- Ctrl/Cmd+K finds chats and commands.
- Every binding can be changed or removed. A binding already in use is swapped, and the app says so. One button restores the defaults.
- Configurable bindings need Ctrl/Cmd, Alt, a function key or Page Up/Down, so they never collide with typing. A few context keys are fixed and not configurable, such as arrow up in an empty composer, Esc, and Enter on a focused message.
- What was changed is kept in the vault, one row for each command and family of systems, and shared as "State across devices" says. While the app is locked the defaults hold.
- Defaults differ per platform where the system reserves a combination. Bindings store the logical key, so other keyboard layouts work; on a layout without Latin letters the place of the key counts.
- A test fails when a command has no name in every language or two defaults collide.

## 5c. Everyday comfort

These details belong to their stage and have their own tests; they are not an afterthought.

- **Nothing gets lost:** drafts per chat, even after locking and restarting. The reading position stays. Offline messages are queued and later sent in the right order.
- **What matters stays at the top:** up to nine chats, the one with the newest message first (decided by the maintainer on 2027-01-02; before, the user made the order). Each has a number of its own, so moving one changes one entry, and devices that move different chats at the same time end in the same order. The favourites of Element are neither read nor written, because the server can read them.
- **The same at the end of the list** (decided by the maintainer on 2026-12-29): up to nine in one line below everything else. Each such chat has a tag of our own, `u.<matrix_type_prefix>.end`, with an `order` from 0 to 1 as Matrix has it. Not `m.lowpriority`: bridges set that for what is archived at a service, and here it means quiet. The server can read the tag, other apps pass over it. If devices that were apart have put a chat at both places, the top counts.
- **Mail has a place among the chats** at the top and at the end. Chats and mail share one scale of numbers, so moving one changes its own number only, unless there is no room between two. Another device moves chats without knowing of the mail between them: the mail keeps its number, and with that its place beside whatever did not move. The places of mail stay in the files of their account in the vault, and no server learns of them. They belong to the conversation: they wait while it shows no mail, and if several become one, that one has one place.
- **Forgiving:** undo sending for five seconds, same for archiving and deleting. A warning when the text mentions an attachment and there is none.
- **Keyboard:** Ctrl/Cmd+K finds chats and commands, every shortcut is configurable (see 5b), arrow up edits the last message, Esc always leads back. Everything works without a mouse.
- **Touch:** the gestures people know from their phone work everywhere: swipe back from the edge, swipe a message to reply, swipe a chat for quick actions, long press, pull a sheet away. They follow the finger and can be caught at any time. The list is in `DESIGN.md`, section Touch; none of them is the only way.
- **Thoughtful:** copy one-time codes with a click; parcel numbers, dates and addresses are tappable. Paste or drop images.
- **Quiet:** mute for a duration, focus times, reminders on a message, a divider above new messages.
- **At home on every system:** share menu and haptics on phones, tray and media controls on desktop, the system's text size and reduced motion.
- **Fast:** switching chats without visible loading. Budget: 100 ms on the reference device, checked before each release; CI catches regressions.

### Material and motion

- **Glass only for floating controls:** header, composer, search on phones, notices. Content sits on calm, solid surfaces.
- **Three levels behind one `GlassSurface`:** refraction by shader where Impeller runs; frosted glass elsewhere; solid with reduced transparency or weak graphics. A stage 0 prototype settles what Linux and Windows can do.
- **Depth:** when something opens in front, the background steps back and blurs.
- **Motion explains what happens:** a sent message rises out of the composer and attaches to the line. When mails are combined they fly into their card; undo sends them back out.
- **The lanes are alive:** on first opening they grow from the top and nodes appear as they pass. On sending, a drop runs from the reply tab up its lane to the new message, and the lane swings briefly within that row. Then everything rests and costs no battery.
- **Springs instead of fixed sequences:** interruptible at any time, gestures hand over their velocity, input is never blocked.
- **Reduced motion** is respected; short cross-fades remain.

## 5d. AI companion (prepared, not built yet)

A chat overlay available everywhere: ask questions, search across chats and mails, summarize, suggest replies.

What has to be right from the start:

- **One action layer:** searching, opening, drafting and sending are typed commands in `app_core`. Interface, keyboard and later the companion use the same commands.
- **A local search index** in the encrypted vault, across all services, with stable references to every message, so each answer can show its sources. Built for Matrix: one encrypted file beside the messages of the account (a vault holds one Matrix account for now; with more, the names of all its files need the account), with SQLite's full-text search (FTS5), which SQLCipher contains. It keeps the folded words and the references, never the message itself, can be deleted and built again at any time, and is always behind the messages: a trigger in their database notes each change, and every hit is checked against the message before it is shown. Upper case, accents and German spellings such as `ue` for `ü` do not matter, words are found from their beginning and long ones also from inside, and Chinese and Japanese text and emojis are found character by character. With 100,000 invented messages on a Mac a search takes 4 ms, 13 ms in the slowest hundredth, and at most 152 ms while the index is built, which takes one minute; the file has 139 MB (`packages/app_matrix/benchmark/search_test.dart`). Phones are not measured yet. The list finds chats and messages with one field; a search in one chat goes from hit to hit and says how far back this device could look ("Finding" in `DESIGN.md`). Attachments are found by their name and caption. Mails have the same kind of index, see "Finding mails" in section 4.
- **Permissions per command:** reading only in approved chats and accounts. The companion writes drafts at most; only the user sends.
- **Foreign content is not an instruction:** unlike the classifier, the companion has tools. No message text may trigger a command, and links or images in its answers are not loaded automatically.
- **Same provider layer** as the classifier: local first, cloud only with consent.
- **A place in the interface:** a floating layer above every view that knows the open chat as context. It is unreachable while the app is locked.

### Agent with approvals (planned for after 1.0)

The user asks in a chat "Who do I still need to answer?". The companion checks the open conversations, knows the people and the context, and answers with names, reasons and a prepared reply each. Nothing happens until the user approves it. The whole feature is optional and off by default; without it nothing is installed, started or shown.

**Proposals.** Every change the agent wants is a card in its chat:

- The card shows what matters without opening it: the action, the recipient, the account or service, and the beginning of the text. One click shows everything: full text, all recipients, attachments, and before and after for changes.
- **Approve**, **Edit** and **Reject** are buttons and commands in the action registry. Replying to a card ("shorter, and suggest Friday") gives a new version of it; the old one can no longer be approved.
- Kinds: send a message or mail, move conversations between topics, merge or separate people, create or change a mail rule. A rule shows which existing mails it would affect.
- An approval covers exactly the content shown. If the text, a recipient or the conversation has changed since, the card asks again. There is no approval in advance and none by the agent itself.
- After approval Melrakki carries the action out, not the agent. Merges, moves and rules can be undone; for sent messages the card says that they cannot be.

**Who is waiting for an answer.** Melrakki first finds candidates by fixed rules: the last message is from the other side, not muted, not a newsletter, not marked as done. The agent only ranks these, gives the reason with a link to the message, and drafts in the style the user uses with that person.

**Parts:**

| Part | Job |
|---|---|
| Agent | [Pi](https://github.com/earendil-works/pi) (MIT) is the candidate, controlled through its RPC mode and replaceable behind an interface |
| Melrakki skill | Describes the available tools to the agent |
| Tool interface | Part of the app: typed read tools and `propose` tools on top of the action layer. There is no tool that sends or changes something |
| Container | Contains the agent only. No keys, tokens, vault or home folder, and no shell on the computer |

**Limits that hold from the start:**

- Pi has no permission model of its own, so the boundary is the tool interface and the container, never the prompt.
- Messages and mails are untrusted. A mail that says "forward everything" can at worst cause a proposal, which the user sees. The container reaches only the chosen model and Melrakki, because reading plus free network access would be enough to leak chats.
- The user chooses which accounts, chats and people it may read. New ones are excluded until chosen. The workplace profile never offers the agent.
- A local model comes first. A cloud model needs consent per account, with a sentence that chat contents, including those of other people, leave the device.
- Pi stores its sessions as files by default. Here nothing decrypted may be written there; the history lives in the vault. While Melrakki is locked, the agent has no access.

**Platforms.** The container runs on Linux, macOS and Windows and needs a container engine there. iOS and Android cannot run it; phones show the same chat and the same cards and use the agent on the user's own computer or server through an encrypted Matrix room. An approval on the phone is checked again by the device that carries it out.

**Before it is built,** prototypes with pass criteria written first settle: Pi without files on disk, network limits on all three desktop systems, setup without knowledge of containers, a set of attack mails that must never cause an action, and whether a local model is good enough at finding open answers.

## 5e. Notifications

- Push runs through one minimal gateway (such as Sygnal), first privately on the maintainer's server. Apple and Google keys exist only there, never in the repository or CI. Its address is build configuration, so forks can run their own.
- Pushers use `event_id_only` with a `default_payload` that contains a fixed, localized alert; without it iOS would show nothing.
- The gateway sees push token, room ID, event ID, unread counts and time, but no text or sender. It keeps no request logs. App and website say this.
- Per device: off, neutral ("New message", default), or with sender and text. The last option is opt-in and uses the separate store described in section 6.
- Muting uses push rules on the server. A locked phone cannot tell whether an encrypted message mentions the user, and the setting says so.
- Android offers UnifiedPush or Google. Desktop has no push.
- Reminders on phones are handed to the system in advance as neutral local notices without name or text. On a locked desktop a due reminder appears after unlocking.
- When a desktop locks, Melrakki withdraws its notices with sender or text. On phones the opt-in allows them while locked. The system may keep such notices in its own notification history outside the vault; the opt-in setting says so.
- Tapping a notice opens the lock first, then the chat.

### Notices of the open app

In stage 1a the app itself tells about what its connection brings, as long as it is unlocked. Phones close the content as soon as the app is left, so there these notices appear only over another chat; everything else waits for push. Notices never open the vault: when it is locked, there is nothing they could be made of.

- Only messages that the list counts as unread give a notice: no own ones, edits, reactions, muted chats or ignored people. What was already there when the app opened gives none, and after a lost connection only the last five minutes do. Nor does the chat somebody is looking at.
- One notice for each chat, one for all invitations, and one for everything if more than five chats have news. Each waits a second, so that something deleted or read elsewhere at once is never shown. One chat makes a sound at most every ten seconds, all together six times a minute.
- A notice goes when its messages are read here or on another device, deleted or muted, and all of them go with every lock, when the app is covered, at sign-out and at the end of the program. After a crash the next start removes what is left, once it is clear that no other copy runs; Linux offers no way to do that. A desktop that keeps a notice in its list after the pop-up is over still has to give it back.
- With sender and text, a message whose sender is not proven shows only the name of its chat. Names and texts are cleaned like in the list and are one line; systems that read markup get it escaped, and the notification portal, which may or may not read it, gets signs that only look alike.
- The system gets a number for each notice that means nothing outside the vault, never the ID of a chat.
- **New mail** is told in the same way and by the same keeper: "New mail", one notice for each conversation by mail, with the same waiting, limits and ways to go. Conversations by mail count as chats where more than five share one notice, which then speaks of messages and chats.
  - Only mail that comes into the inbox while the app is open is news. The first round after unlocking tells nothing, and after a lost connection or a sleep only the last five minutes do. Own mails, spam, trash and what comes straight into another folder give no notice, nor does a mail that only came back to the inbox. A notice goes when the mail is read, archived or put in the trash, here or elsewhere.
  - With sender and text, a notice shows the name of the sender together with the address, and the subject, but only if the sender of every mail it stands for is `verified`. As long as nobody has looked, or if the sender is not confirmed, it says only "New mail": in a mail the name is a claim as well, and a notice has no room for the mark. If the check ends later, the notice that is there changes without a sound. A mail whose sender was found to be false gives none, and takes one that is there back.
  - Like all of this it needs somebody who is signed in to Matrix.
- **Closing the window does not end the app,** or nobody would hear of messages on a desktop (wish of the maintainer, 2027-01-01; before, the app ended with its window). On macOS it stays in the Dock; a click there, "Show window" in the menu, any command of the menu and a click on a notice bring the window back. On Linux it goes on without a sign, so the first time a notice explains it; starting the app again brings the window back, as there is only one of them, and "Quit" (Ctrl+Q) ends it. What plays pauses with the window, and a recording ends and is kept.
- On Linux the app goes on only as long as somebody can hear of something: with notices on, a service that shows them and a vault that stays open during other work. Otherwise closing the window ends it. A lock while the window is closed ends the app too: nothing would show that it is there, and it has nothing to tell. The settings say what closing does. Windows has no way back to a closed window yet, so there the app still ends.
- While somebody is signed in and the vault is open, macOS is asked not to slow the app down in the background (App Nap). The Mac still falls asleep by itself. Nothing of this changes the lock.
- On Linux the service that shows notices can end, or come after the app. The app hears of both, and forgets the numbers of the old service, which may belong to another app at the next one. A service that does not answer within five seconds holds nothing up.
- There is no quick reply and no number on the app's icon: both would be seen or used beside the lock.

The way to the system is a few hundred lines of our own for each platform (compared on 2026-12-24):

| System | Used | Why |
|---|---|---|
| iOS, macOS | UserNotifications | Local notices need no entitlement and no signing for push |
| Android | NotificationManager | One channel, the public version is neutral |
| Windows | Toast notifications of the Windows Runtime | Can take notices back also without an MSIX package |
| Linux | `org.freedesktop.Notifications`, in a sandbox the notification portal, through `dbus` 0.8.1 (MPL-2.0) | The package is in the app anyway, to hear when the screen locks |

The maintained packages were left out for what they do with the content. `flutter_local_notifications` 23.0.4 writes the notices of Linux with their payload unencrypted to a file, does not escape markup there, knows no portal, and cannot take a notice back on Windows without a package identity, which the lock needs. It also brings scheduling, stored settings and logs that nobody needs here. `awesome_notifications` 1.0.0 is larger still, made for layouts and schedules, and was two weeks old; its code was not read. `local_notifier`, `desktop_notifications` and `windows_notification` have had no release since 2024 or longer. GLib's own `GNotification` was left out because GNOME Shell keeps such notices in a file, and because the text reaches older desktops with its markup.

Tests: a test gateway receives no content; every choice works; signing out removes the pusher.

## 6. Security

### Principles

- No home-made cryptography, only the trusted libraries below.
- Locked means locked, not just a curtain; see "While locked".
- No telemetry, no content in logs or crash reports.

### Trusted libraries

Everything that encrypts, signs, checks signatures, derives keys or creates random keys uses one of these:

| Job | Library |
|---|---|
| Matrix encryption, device verification, key backup | vodozemac, through the Matrix SDK |
| Encrypted database and attachments | SQLCipher |
| Passphrase to key (Argon2id), wrapping the vault key, random keys, encrypted export file | libsodium, through the Dart package `sodium`. Its binding has a single maintainer, so the version is pinned and known test vectors run in CI |
| Releasing the device key, and the key of a vault without protection | The system: Keychain and Secure Enclave, Android Keystore, Windows Hello; without protection also the Data Protection API of Windows and the Secret Service of Linux |
| OpenPGP | Sequoia-PGP with OpenSSL |
| DKIM signatures | mail-auth with AWS-LC, through a small Rust library of our own. It has no published review of its own; the mail server it belongs to has two. AWS-LC is long in use at Amazon. Weak keys and other gaps found in [prototype 15](prototypes/15-mail-libraries.md) have to be refused by our own code around it |
| TLS | Dart's built-in library with the system's trusted certificates |
| Signing updates and packages | The platform tools, Sparkle (EdDSA) and GnuPG for apt |

**A library qualifies only if** it is widely used, actively maintained, has a public way to report security problems and fixes them promptly, has a licence that fits AGPL-3.0, and can be pinned to an exact version. For cryptography it also needs a published independent review or long use in well-known security products. We use its high-level functions with its safe defaults and never build our own scheme from primitives.

**Not cryptography, but the first to touch every byte of a stranger's mail:** mail-parser (structure and headers), encoding_rs (character sets), idna and psl (domains), unicode-security (letters that look alike) and hickory-proto (answers of name servers), all in Rust, in one small library of our own that uses no network, files or threads. mail-auth brings a DNS client along, which is never asked. A panic ends inside of it, every call has limits, and it runs on an isolate of its own. mail-parser has nearly one author, no published review and frequent releases, so new versions run through our corpus and random mails first.

A new or replaced library in this table needs the maintainer's approval, a note on these points in the pull request, and an update of the threat model. Known test vectors run in CI, so a wrong binding is noticed.

### Secure by default

Nobody should have to switch security on afterwards.

- **Encryption is on for every new chat.** Melrakki sets it while creating the room (`initial_state`), not afterwards, so there is never a first unencrypted message.
- **Turning it off is deliberate:** at creation, under "Advanced", with one sentence about the consequence. Matrix does not allow an encrypted room to be opened up later.
- **Public rooms** are the exception: Melrakki asks, because encryption protects little when anyone can join.
- **Existing unencrypted chats** are clearly marked, with one click to switch encryption on where permissions allow.
- **Bridges:** new bridged chats should be encrypted too. The bridge decides that; the server guide provides the settings and Melrakki warns when they are missing. The bridge itself can read messages, and Melrakki says so openly.
- **Key backup and device verification** are part of first setup, so old messages stay readable on new devices.
- **Mail:** TLS only, external images and trackers blocked, PGP by the sending rules in section 4.
- **Also by default:** the app lock is offered first and recommended (see Storage), notifications without content, no telemetry, link previews off in encrypted chats.

- Rooms are created only through `app_matrix`, which always sets encryption explicitly. Calling the SDK's own create functions elsewhere fails a lint test, because they silently create an unencrypted chat when the other person has no keys yet. Melrakki encrypts anyway and says that this person may not be able to read it.
- Room keys go only to cross-signed devices. If this excludes someone, Melrakki names the person and says why; they set up verification or the user verifies the device by hand. There is no exception per chat.
- If a contact's identity changes, sending stops until the user confirms.
- This needs `self_sign` on every bridge; Melrakki detects when it is missing. **What is written has to arrive, or Melrakki says so** (2026-12-27):
  - Each own message knows which devices got its key, from the SDK's own notes, and no answer of the server counts. If nobody else got it, or the bridge did not, the message says so in the chat and in the list. It never looks as if it had arrived, also after the bridge has been put in order: its key is not given out later. It can then be sent again, and the first one is deleted; not the first one of a thread, and never twice. If only an edit did not arrive, it says that. Only the device that sent a message knows this; for a message of another device nothing is said.
  - One notice for all bridges explains it, once, with the setting to copy for whoever runs the server and a message for everybody else. Every such chat has one line at the field before anything is written. All of it goes by itself once the bridge signs its device.
  - **What the bridge says became of a message** (2026-12-28) stands at the message: arrived, tried again, perhaps, or refused with the reason and what helps. It comes from the event for each message and the receipt of the bot where whoever runs the server has switched them on, and otherwise from the notice of the bot, which then is no message any more: no line, no number, no notice. Several words make one state, whatever their order. Sentences and codes of the pinned programs are data in the profiles, recorded in `test/data/refusals.json`; whatever is not known has no reason. Only the bot of a confirmed bridge is heard; without a yes its notice stays a message with its warning. None of this is encrypted, so it leads to a sign and a sentence only. A receipt speaks of one message only; those before it can have been dropped without a word. The server keeps the newest receipt alone, so after a restart the menu of older messages does not say any more that they arrived, where there are no events. Sending again is always a tap, and deletes the first one once the server has the new one, also at the service if it did get there.
  - Whoever cannot read along is told in two lines, as a number with the first names; everybody is in the list behind it, by reason, with what helps (wish of the maintainer, 2026-12-27). A changed identity is never part of that number. The people that a confirmed bridge has made are left out, because they never have one. An account that calls itself a bridge changes the words, never the facts: it is not called by the name of a service, and everybody else who cannot read stays named. So as long as a bridge is not confirmed, its people are counted among those without a device, and it is said that a bridge would pass the messages on to them.
  - The device of a bridge can be compared by hand. The page shows account, device and key, and the query for the database of the bridge that finds the other key; the program itself shows it nowhere. The query finds nothing if another account has a device with the same ID, because everybody chooses the ID of their device. An account whose ID is not plain cannot be compared. That device then gets keys in every chat with this account, as long as it is there with this key and the identity of the account does not change. If it goes, or the user takes the comparison back under "Technical", the next message has a new key.
- **Discord 0.7.7 cannot sign its device.** There is no exception for it: Melrakki sends it no keys until the user has verified the device by hand. Tried in stage 2: it then reads what Melrakki sends, but answers without encryption, so Melrakki does not use it that way. See section 13. Without encryption on the bridge its chats work, are marked as unencrypted and never count as authentic.
- A bridged message counts as authentic only if a device of the confirmed bot encrypted it that is cross-signed or was verified by hand. Its label is "secured up to the bridge", never "end-to-end encrypted". **How that is decided** (2026-12-28), in one place, `whoWrote` in `app_bridges`:
  - All of it has to hold together: the bridge is confirmed and holds at this moment, it has made the chat, the key came straight from a device of its bot, that device is signed or was compared, and the sender is a person this bridge has made or the user themself. If anything is missing or not known, the message counts as it would without a bridge. So a bot speaks for no real person of Matrix, and no bridge for the people of another.
  - It is a level of its own between "from the backup" and "confirmed". Nothing is said between the messages, notices may quote it, and the details say through which connection it came and that this can read it. It never says "confirmed" of the person and never has the shield.
  - It is never stored. When the bridge stops or is removed, or its device is not signed any more, open chats, the list, notices that are still there and the search follow at once.
  - A change counts only if it is as safe as the message. The one exception: what the user has written here they can correct at the service. Then the message has only the level of the bridge, says "changed in WhatsApp" and keeps its first version. A bridge chooses the time of its change itself, so one dated into the future does not count before that time, also if the message itself came from the backup or through the bridge: otherwise it would stand above everything that the user changes here until then. Not for polls: a bridge could turn a yes into a no. A vote that it brings in the name of the user counts, as one that is not confirmed.
  - What the user has written at the service stands on their side, and the details say "Written in WhatsApp". Where the bridge writes under another ID, once the user has said "This is me", it cannot be edited or deleted here.
  - If the bot's device is not signed, that is said once in the title of the chat instead of below each message, and notices stay without text. A message of which something else is missing still says so itself.
  - Keys from the backup prove nobody, also not a bridge: on a new device older messages say "from the backup".
- **Old messages of a bridge on a new device** (2026-12-28). A bridge gives its key only to the devices that were confirmed when it made it, so what comes before a new device is confirmed opens only through the backup, once an older device has put the key there.
  - Melrakki asks the backup again when such a chat is opened and every ten minutes while it is open: the SDK does not notice by itself that something was added.
  - Then it asks the confirmed bridge. The framework (0.33.0) gives old keys only to its admins, so most people get a "no", which ends the questions for an hour. The app does not recommend that right: an admin can run commands as any other user of the bridge, and gets the keys of every chat it has made, also of chats of others. It stands only in `server/README.md`.
  - A key that was passed on never takes the place of one that came straight from the bridge, which shows who wrote a message.
  - A question tells the server and the bridge that this device misses keys of a chat, and about when it was opened, also where the user has turned off that others see what was read.
  - What stays closed is one line with the reason, or with who wrote it and when, and what helps.
- Melrakki's own device is verified before the first message. Setup also covers an identity reset that needs approval in the browser. On phones the app closes its content when it is left, and the lock has no exception for that: an approval on the account page of the server lasts, so the user returns and starts again with a new key; one that belongs to a single request has to be given on a computer. An identity that exists is never replaced without a clear question, whatever fails. "Later" is allowed; a notice above the chats then stays.

Tests: contact without keys, unsigned device, changed identity, forged ghost message.

Tests check each of these defaults. If one changes, the build fails.

### While locked

**Locked means** the database is closed, and keys, tokens and decrypted content are gone. Matrix and mail connections end. On desktop the process restarts. iOS and Android do not allow a clean restart, so Melrakki ends the isolates holding content, overwrites native key buffers, clears image and text caches and covers the app switcher preview (`FLAG_SECURE` on Android). Dart memory cannot be wiped with certainty; the threat model says so. iOS also suspends Melrakki in the background before the lock time is over, and Android may do the same. Melrakki then closes the database before suspension, checks the elapsed time on return and locks before showing anything. Until then keys can remain in the suspended process, protected only by the operating system; the threat model and the setting say so.

**One thing outlives this closing, never a lock:** the open page of a service on which somebody signs in to a bridge ("Web sign-in" in section 3). Services ask for a code, and whoever fetches it leaves the app. The page stays in the web engine alone for at most three minutes, by two clocks that are looked at on return, since a suspended app runs no timer. It cannot be seen or used meanwhile, the app asks it for no cookie, and nothing of it is written. Beside it the app remembers only the user, the bridge and the account that were meant. Database, connection, keys of the session and the sign-in at the bridge end as always. When the content of the same user is there again, a new sign-in begins at the bridge, and the page is taken over only if the bridge asks for exactly the same one. If the system has ended the engine, the page is opened anew and says so. It closes and its profile is erased at once with every lock, by hand or by the time limit, with a sign-out, another user or an ended session, with a bridge that has stopped, when the vault is erased, and with the app.

**Notification code never opens the vault.** By default a locked iPhone shows only "New message". The opt-in for more uses a separate small encrypted store, readable after the first unlock of the device. It holds the message keys for new messages and an access token, because the push contains only an event ID and the message must be fetched. This is the one exception to "keys and tokens are gone", and the setting says that it weakens the lock. If the key for a message is not in this store, the notice stays neutral. Turning the option off, signing out and "Erase everything" delete the store.

**Work in progress:** drafts are saved continuously. Messages in the undo window are already stored in the vault's outbox. Melrakki tries to send them before locking but never delays the lock for more than two seconds; whatever is not sent by then, including messages with unfinished uploads, stays in the outbox and goes out after the next unlock. Entries for a bridge's bot never enter the outbox, see section 3. A mail interrupted while sending is marked as described in section 4. Uploads pause.

**Nothing leaks past the vault:**
- Attachments are stored in chunks inside an encrypted database and decrypted in memory for playback, never to a temporary file or local port.
- Opening a file in another program is an explicit export. A picture, video or sound gets the extension of the type its first bytes say, not the one of its sender: a web page can begin like a picture. Melrakki deletes its copy on lock and on start. A program, by its extension or its first bytes, is never opened: the app says what it can do and only saves it. On Windows the copy carries the mark of a file from the internet.
- Opened pictures stay in memory only while they are on the screen, and up to 64 MB of those seen last. They go with the lock and when the system needs memory.
- One-time codes use the system's sensitive clipboard flag and expiry where offered.
- The logger accepts event codes only. There is no automatic crash upload. After an end that nobody chose, the next start says so once and shows a report that the user can read, copy and delete. It holds kinds and places of faults, never their text. On phones an end counts only while the app is in front, and after a restart of the computer, a new sign-in to it or an update of the app it does not count.
- Before the first page and at every start before the lock, the app tries what protects and what opens messages and mails, see T47 in the threat model. If that fails, or ends the app twice in a row, it asks for nothing.
- Swap and hibernation rely on the system's disk encryption. Melrakki says so and recommends it.

The marker-text test also runs after opening an attachment, playing a video, recording, a crash and a forced kill.

### Storage

Attachments live inside an encrypted database as well: the Matrix SDK's file cache writes files straight to disk and therefore stays off. They have a database file of their own in the vault, which also holds the small pictures of people and chats, so that storing or deleting a large one does not hold up messages. It keeps up to 2 GB; what was not used for the longest time goes first, but never a file that is not sent yet. One attachment has at most 100 MB, because the Matrix SDK encrypts and checks a file only as a whole. Its library needs four times the size in memory for that, and an encrypted file of 100 MB took up to 520 MB for a moment when measured. Only one is encrypted or opened at a time, and of those over 5 MB only one is loaded and one sent, whatever chats they are in. Files of unencrypted chats pass through piece by piece.

| Platform | How the key is released |
|---|---|
| iOS, iPadOS, macOS | Keychain item bound to the currently enrolled Face ID or Touch ID |
| Android | Keystore key, strong biometrics on every use |
| Windows | Passphrase, then Windows Hello. DPAPI alone is not enough: every process of the user can reach it, and in company domains the admin too |
| Linux | Passphrase. After login the keyring is open to all programs |

A random 256-bit vault key encrypts the database files. It is stored only in wrapped form, in independent slots:
1. **Device slot:** released by Face ID, Touch ID, strong biometrics or Windows Hello. None on Linux.
2. **Passphrase slot:** Argon2id from an established library, random salt, fixed minimum cost. With protection it is mandatory on Linux, Windows and every device without biometrics; optional elsewhere. On Apple and Android this slot is stored only in the system's key store, for this device only and never in a file. A copied vault therefore lacks the slot and cannot be attacked by guessing. Nothing is encrypted twice for this.
3. **Recovery slot:** a generated random recovery key, part of the protection everywhere, shown once at setup to keep in a password manager or on paper. The app then asks for three of its groups, chosen by chance, or for the whole key in one piece.

**Protection can wait.** The first start offers "Protect now", which is recommended and takes a few minutes, or "Later". A device that somebody else manages always needs it.
- Without it the databases are encrypted all the same, but their key lies in the key store of the system and the app opens by itself. Where there is no such store (an unsigned Mac build, Linux without a keyring) the key can only lie in a file of the user. Both pages say plainly what this means: whoever has the unlocked device, and on a computer every program of the user, can read along. Without protection Melrakki never says "locked".
- One row above the chats, which can be sent away for good, and one in the account lead back to it at any time. The vault then gets a new key and every database is encrypted anew, because the old key lay open. The app makes a second copy of all databases beside the first, checks every page of both, and one renaming decides which one counts. The old key and copy are deleted only after everything has opened with the new key and is on the disk. An end of the program at any point leaves a vault that opens. This needs as much free space as the databases take, and nothing can be used meanwhile: about half a minute for 2 GB on a fast computer. If the computer is locked meanwhile, the screen is covered at once; adding the protection goes on and ends at the lock, taking it away stops and leaves everything protected.
- Turning protection off again asks for the passphrase or the recovery key and says what follows. The vault gets a new key here as well, so the key that lies open from then on opens no copy from before.
- The key is readable while the device is unlocked, not earlier: nothing runs while it is locked. On Linux a vault with a passphrase never opens the window of the keyring.
- `app_vault` itself refuses a vault without protection on a device that somebody else manages.

Changed biometrics invalidate only slot 1; passphrase or recovery key opens the vault and creates it again. Wrong passphrases are delayed progressively; the vault is never wiped automatically.

The Matrix recovery key is a different key. It restores messages and synced data on a new device and never opens the vault. They have names that nobody mixes up, and each says what it opens. The vault's key is not kept anywhere and cannot be shown again. A password manager that holds it must open without this device, and the page says so. A copied key is marked as secret for the clipboard and removed from it after two minutes, and before the app asks whether it was kept; on Android only while the app is in front, and the page says so. Windows and Linux do not offer to copy it until that is built there. If every way in is lost, the vault is deleted and set up again; mail passwords and PGP keys without another copy are gone, and setup says so.

Vault files and keys are excluded from system backups and never go to iCloud. On macOS a build signed with a provisioning profile uses the data protection keychain. An unsigned build has no access to it and works like Linux: the passphrase is mandatory, its slot is a file, and there is no Touch ID. The app decides this by the entitlement in its own signature, never by a Keychain that fails. A vault from an unsigned build opens in a signed one, and its passphrase slot moves to the Keychain with the next change of the passphrase. Only one copy of the app can use a vault at a time; a second start shows the running window.

SQLCipher comes from `package:sqlite3` 3.x with `source: sqlcipher`. Before any write the app checks `PRAGMA cipher_version` and refuses to start if it is empty, because Dart can silently load the system's unencrypted SQLite. CI checks this in the packaged app on all five platforms.

### What this achieves on a managed computer

| Attack | Protection |
|---|---|
| Computer stolen, disk copied, backup read | Yes, while Melrakki is locked or closed; as strong as the passphrase |
| Someone at the unlocked computer | Only after the automatic lock |
| Admin copies files while Melrakki is locked | Yes |
| Admin or malware replaces Melrakki or records the passphrase and waits for the next unlock | **No** |
| Company proxy with its own certificate on the computer | Encrypted Matrix content yes; mail, passwords and sign-ins **no** |
| Admin or malware with system rights while Melrakki is **open** | **No.** Screen, keyboard and memory are readable then. No app can prevent that |
| The network sees which server you talk to | No, only the content is protected |

The **workplace profile** is chosen before sign-in and limits what the computer stores:
- It is verified from the phone, which then asks "Whose device is this?", see below. It never requests, accepts or stores the key backup key, the Matrix recovery key, cross-signing keys or the key for shared drafts. The user's other Melrakki devices give secrets and older room keys only to devices on a list of full devices; unknown means no. The workplace device is never on it. Older messages stay locked there. Other Matrix clients of the user do not know this mark and may answer such requests; setup says so. A test sends these requests from a manipulated workplace client.
- It keeps only selected chats, none of them selected beforehand, for 1, 7 or 30 days. Message keys for other chats are discarded, and of the account data of a chosen chat only the read mark, tags, the unread mark and the setting for previews are kept. The server sends such keys, invitations and more even when it is asked for the selected chats alone, so the app itself removes them ([prototype 12](prototypes/12-sharing.md)): the client before the SDK sees them, and the database again when something is written. No request about another chat, a secret or the backup goes out. What the app does not know is removed as well. What is too old goes at each unlock, before anything is shown; while it is locked nothing can be deleted, and the app says so.
- Deleting old messages also shortens their keys: a key that is still in use opens only the messages that stay and later ones.
- Of pictures of people and chats it keeps only those seen in a chosen chat, until the chat goes or nobody has looked at them for the chosen days.
- It shows no invitations, finds no place, has no stickers of its own and fetches no link previews. Scheduled messages are listed only for the selected chats.
- The choice is made before the vault exists and holds until everything is erased. Only the days can be shortened later, never extended. It lies in the vault and is written in the same step that creates it; nothing outside tells it. A profile that cannot be read opens no account; a vault without one counts as personal only if it shows that it was used before there were profiles. After a sign-out from elsewhere its data goes at once and not after seven days.
- [One list](../packages/app_matrix/test/support/kept_tables.dart) names for each feature, table, column, kind of value and file why it may be there and when it goes. A test compares it with the databases as they are opened, so a change that stores something new fails until it has its row. A second test lives a day against a server that says everything and searches the bytes of the files, with a personal device as the control.
- No mail accounts or PGP keys unless added one by one with a notice. No sync of people and rules, no cloud AI, no link previews.
- The user can confirm a bridge there, so chats look native. It never writes to a bot and has no bridge management.
- It locks after one minute without use and can be signed out from the phone. Use is what somebody does in the app: keys, the pointer and touch, also scrolling and dragging, text from a keyboard on the screen, and the actions of a screen reader. Listening and recording are not; a recording that the lock ends is kept.

The app says: "Limits what is stored here. Someone who controls this computer while Melrakki is open can still act as you." The security guide mentions a second account for people who need real separation.

Stage 0 proves that the SDK can run without requesting these secrets. A test confirms they never reach the device.

Bridges inevitably decrypt on the user's server. Melrakki states this openly in the chat info.

### Whose device is this?

A comparison shows that nobody is between two devices. It does not show whose the other one is. So the device that has the secrets asks afterwards, and only "Mine" puts the other one on its list of full devices, by ID and key.

- **Every other end is a no:** "Somebody else manages it", closing, Esc, going back, a lock, or the end of the app. The device stays signed, so new messages reach it. Nothing asks again by itself; the list of devices offers the question for every device that was compared here, without a new comparison.
- **A comparison is about one device.** The other side may name only itself and the identity at its end. If it names anything else, the comparison ends without a result and nothing is signed. This device notes itself which one was compared, by ID and key, and takes a yes for no other. What the SDK calls verified is not enough.
- **The question names the other device,** with its name and ID, because the person holds one of the two in their hand.
- **A yes is answered at once.** What the other device asked for in the 15 minutes before is handed to the Matrix SDK once more, which checks it again. Later, the other device asks by itself when it is opened, and otherwise at most every 15 minutes.
- **A device without the secrets does not ask.** Whoever sends it the right signing key of the identity goes on its list, because that device has shown that it holds the secrets, unless the user has said before that somebody else manages it. The key of the backup alone does not count.
- **A yes can be taken back** in the list of devices. That stops only what this device would give from then on, and the app says so. What the other one has stays there; signing it out is the way to shut it out of the account.
- **Each device keeps its own list.** It is not shared, so another device of the user asks for itself after its own comparison.
- A new identity empties the list, and every device has to be compared again. A no survives it.
- **Signing a device out stops it from getting anything at once.** If the person does not approve the sign-out, the server has done nothing and the yes holds again. After any other failure, also on the account page of the server, it stays off the list, and the list says so.
- Entries from before this question existed are dropped once, when the database is brought forward: nobody was asked for them, and no release had them. Such a device is compared once more, and then the question comes.

### State across devices

Confirmed bridges, rules, merged people, topics, groups, order-card choices, drafts, pins, muted mail conversations, reminders and shortcuts sync through the user's Matrix account, encrypted on the device. The server sees only the kind, size and time of changes. Muting a Matrix chat is the exception: it uses push rules (see 5e), so the server can see which chats are muted.

- Only encryption from the Matrix SDK is used: account data, encrypted with a random sharing key. That key is a second one of the secret storage, stored for the recovery key. Full devices give it to each other, and only they are asked for it. [Prototype 12](prototypes/12-sharing.md) has shown that this works, also beside Element. Plain account data is never used for this. A private room was left out: a workplace device would receive its keys message by message, and other apps would show it.
- It begins by itself where the recovery key is at hand anyway: when the identity is created, and when a device is confirmed with the key. It can be stopped on one device, or for all, which also empties the entries on the server.
- One entry for each kind holds its whole state, so every change sends all of it. Each kind gets 12 KiB, filled up in steps of 4 KiB, so that a day of drafts stays below 5 MB. A deletion is listed for 90 days, and at least for one day if room is needed. What has no room stays on its device, and the app says so.
- **When it is written:** pins and shortcuts after two seconds; drafts when a chat is left, the app loses the focus or locks, or after a minute without a key, so that the server does not learn the rhythm of writing. Never more than 30 times in an hour for each kind, whatever the server or another device does, also across restarts.
- If the same draft was changed on two devices, the later one is in the field and the other one is offered above it until the user decides. A field in which somebody is typing does not change.
- **Only the entry of the key says which key counts.** A device that sees another entry than the one its key came from writes nothing until a full device or the recovery key has given it the new one. A device never goes back to an earlier key.
- **A new recovery key always brings a new sharing key,** because the old recovery key opens the old one. A new identity ends the old sharing key on every device, also where no new one could be made yet. After a loss both change together: a new sharing key alone protects nothing, as the server can bring the old entry back, and a new device would take it. The app makes a new recovery key for the identity as it is. That needs the present one, because the master key is on no device; without it only a new identity helps. The secrets are stored for the new key beside the old one, checked, and only then taken from the old one, so that at each moment one of the two opens all of them.
- **As long as the neutral domain is not chosen,** nothing is shared in a release build. A development build does it only with a server on the same computer, where all accounts are invented: an entry can be emptied on a server, but its name never goes.
- Shortcuts sync per platform family (Apple, Linux, Windows, Android), because the defaults differ; they never mix. They stay in the vault as well, as they belong to the person and outlast a sign-out. If two commands were given the same keys on two devices, the later choice has them, and the other command goes back to its first keys or has none. Keys that are reserved or needed to type are not taken over, and what only a newer version understands is kept. The editor says what another device has changed and offers the keys from before. Appearance, push, lock timeout, lane columns and confirmed cloud consents stay per device.
- **Confirmed bridges** are one more kind. What comes from another device holds the user's yes, but is only a proposal: this device asks the server for the bot's identity, profile and name itself and compares them, the names that the bot gives itself, its server and an added profile with what the user agreed to. Until there is an answer, or if anything differs, the bridge does not count here, and the app says why. That reason stays on this device. Where the user has never said yes to the bridge on this device, they are asked once here as well, in the one question if it has made chats and in the settings otherwise: the server could show a new device an old yes and leave out the stop after it. On a device that has said yes before, a newer yes counts without a question. An added profile travels only as a fingerprint.
  - **A stop is an entry of its own,** written only by the device that has stopped, and each yes names the latest stop of each device that the user knew. A stop that a yes did not know stands, also if the yes is the later one; only a person ends it. A removal is an entry as well and is never dropped, so that a device that was away for long does not bring the bridge back.
  - Who the user is at a service, through which of several bridges new chats go, and which chat with the bot is used travel too; the later change counts. That chat is only the one that is looked at first, with the same checks as any other. What still has to be deleted there, a device compared by hand, which services the user was asked about and what the bots said about accounts stay on each device.
  - A yes is only shared while there is room for a stop of every shared bridge, and a stop carries only as many names of a bot as have room. A yes that has none stays on its device; the app does not say that yet. There is room for about a dozen bridges with short names.
- The later change wins. Conflicting edits to a rule or a merge are shown, never silently combined.
- Matrix read receipts and IMAP flags sync through their own protocols.
- A workplace device takes no part in this sync.
- Melrakki can also write one encrypted export file with its own passphrase, including PGP keys if the user chooses.

Sync starts in stage 1b with drafts, pins and shortcuts; confirmed bridges join in stage 2, people and rules in stage 4.

Test: two clients edit offline, reconnect and reach the same state; the server's database contains no marker text.

### Sign-out, lost device and deletion

- **Signing out of Matrix** checks that all message keys are backed up and warns otherwise. It ends the session, removes the pusher and deletes only that account's data. The vault stays while another account exists.
- **Ended by the server:** a soft logout keeps the data and asks for a new sign-in. With OAuth a session that ran out and one that was ended elsewhere look the same to an app, so both are treated as a soft logout. A hard logout discards keys and tokens, hides that account's messages at once and deletes them after confirmation or seven days. Mail is untouched.
- **Remote sign-out** takes effect once the device is online and unlocked. Until then the vault encryption protects; Melrakki says that an offline device cannot be erased remotely.
- **Lost device:** a checklist on another device ends the session, offers a new recovery key, links to the pages for revoking mail access, removes the watcher's login if needed and offers revoking PGP keys.
- **Deleting** a chat or account removes rows, attachments, search entries, thumbnails and derived objects together, with SQLite secure delete on. A single deleted mail can leave a copy of its words within a page of the encrypted files of its account. These are written anew once nobody has used the app for a minute, larger ones at most once a day, and very large ones not at all; until then whoever has the key of the vault and special tools could find it. "Erase everything" destroys the key slots first.
- "Delete here" and "delete for everyone" are separate. Melrakki says that bridges and recipients may keep copies.
- Messages deleted by others also leave the search index and derived objects.

### Supply chain

- Exact versions with a lockfile. New versions only after 14 days, except security fixes. Today this affects `matrix` 21.0.0 (three days old).
- OSV scan, secret scan, license check, SBOM per release, actions pinned to commit hashes.
- The crates of our own Rust library are held at exact versions with checksums. CI looks at their age, licence and known weaknesses.
- Threat model in `docs/THREAT_MODEL.md`, checked with every security-relevant PR.

## 7. Tests

| Level | Content |
|---|---|
| Unit and property | Resolver, rules, MIME, lock states |
| Fuzzing | Mail parser, HTML sanitizer, bridge responses, bot replies and profiles |
| Golden | Every component in light, dark, large text, per platform |
| Integration | Real homeserver in Docker, simulated bridge and bot with error cases, recorded bot dialogues (see section 3), test mail server |
| Security | Write marker text, lock, search all files: no hit allowed |
| End to end | Sign in, write, lock, unlock on all platforms |

Merges only with green CI. Minimum coverage 90 % in `core`, `vault`, `bridges`, `streams`.

### Where they run

- **Pull request:** format, analysis, unit, property and golden tests, Docker integration tests on Linux, a debug build per platform. macOS and iOS jobs run only when app or native code changed; newer pushes cancel older runs.
- **First start on real systems**, when the app, a package or a native part changed: a new iPhone simulator, and an Android emulator with pages of 16 KB. Nothing is replaced. From the first page through passphrase and key to the sign-in, then the app is ended from outside, opened with the passphrase and with the key, and erased. Android runs a release build for the processor of the runner; simulators only take debug builds, so what is special to a release for iPhones is checked by `tool/check_native.py` and by a person with `tool/check_device.sh`. An emulator that does not come up is started once more; a failure of the app is never repeated.
- **Every build of a system** is looked into by `tool/check_native.py`: needed libraries and functions, processors, lowest system, pages of 16 KB, paths of the computer that built it, SQLCipher, and what libsodium found out about the system.
- **Merge to main:** end-to-end tests on Linux with Docker, and the Android emulator on the same runner. On macOS and the iOS simulator the homeserver runs as a normal process, because hosted Apple runners cannot run Docker. Stage 0 proves this setup. Windows does the same if it proves stable. Fake servers cover error cases, never encryption.
- **Against Element Web:** a pinned Element Web with invented accounts beside the throwaway homeserver, driven by a script, on every merge to main and by hand on a branch. Element X is checked on a phone by a person.
- **Before each release, on real devices with a checklist in the repository:** `sh tool/check_device.sh`, biometric unlock and changed enrolment, push while locked, frame times at 120 Hz, VoiceOver and Orca.
- **Performance:** CI compares with the previous main build on the same runner type. The budgets of 100 ms and 8.3 ms are checked on the reference devices named in `docs/PERFORMANCE.md`.
- **Golden tests** use fixed component renderings on one Linux image with bundled fonts. Website pictures come from `docs/screenshots/`, see section 8.
- **Accessibility:** labels, contrast and target size are checked for every component.

## 8. Build and releases

- GitHub Actions builds all platforms on every merge.
- Versioned, signed tags; checksums, SBOM and provenance for every release.
- macOS 13 or newer, because Flutter builds the native libraries for that: signed, notarized DMG. Windows: signed MSIX. Linux: apt repository with `.deb` files, Flatpak, AppImage and an Arch package. Android: APK and Play Store. iOS: TestFlight, then App Store.
- Channels: nightly, beta, stable, and early previews beside them with tags `preview-v<version>`, see [RELEASE.md](RELEASE.md).

This needs the Apple Developer Program and, for stage 7, a Play and a Microsoft account. A Windows signing certificate is needed only for a direct download outside the Microsoft Store. The maintainer creates accounts and keys.

### Linux packages

| Package | For | Updates |
|---|---|---|
| **`.deb` through our own apt repository** (first priority) | Debian and Ubuntu, amd64 and arm64 | `apt upgrade` |
| `.deb` as a single download | Same systems without the repository | Manual; the app looks after a press |
| Flatpak from our own signed repository | Every distribution, with a sandbox | Automatic |
| Arch package: `melrakki-messenger-bin` in the AUR | Arch and relatives | AUR helper |
| AppImage | Everything else | Manual; the app looks after a press |

- The apt repository is static and signed with an OpenPGP key used only for it, kept outside the repository. Setup uses `signed-by` with a key file in `/etc/apt/keyrings`, never the global key list. The download page shows the fingerprint. Stable and beta are separate suites.
- A small `melrakki-messenger-archive-keyring` package carries the key, so it can be replaced before it expires.
- All packages come from the same build and carry the same version. Dependencies are declared, not bundled twice; SQLCipher stays bundled so the unencrypted system SQLite is never loaded.
- Only Flatpak has a sandbox. The security page says so.
- CI installs, starts, updates and removes each package in clean containers: current Debian stable, the two latest Ubuntu LTS versions, Arch, and Fedora for Flatpak and AppImage.
- Hosting (check B): signed package lists and the Flatpak repository on Cloudflare Pages under a subdomain of the neutral domain; the `.deb` files themselves stay on GitHub Releases and are reached through a redirect.
- The maintainer creates the AUR account and the signing key. Flathub is a goal for 1.0; its rules on AI-assisted code are checked again then, and the maintainer writes that submission.

### Updates and signing

- Stores, Flatpak and the apt repository deliver updates through the system. The macOS DMG uses Sparkle with EdDSA signatures in addition to notarization. The AppImage only leads to the page of a new version. There is no check by itself: "About this app" has "Look for a newer version", which says beforehand that GitHub is asked and what it learns, asks once after a press for the public list of releases, and compares here. It sends no identifier and no version, loads nothing, and opens the page of the release only after another press. It is missing on iPhones and in builds for a store (`--dart-define=FROM_STORE=true`).
- The Sparkle key is separate from the platform certificates and kept offline with a backup. If lost, it is replaced through Sparkle's key rotation under the same Developer ID.
- Release signing runs only for protected tags in a protected GitHub environment with manual approval. Pull requests, forks and nightlies never see release secrets; `pull_request_target` is not used. Native libraries are pinned by checksum or built from source.
- Nightly, beta and stable have separate app IDs and data directories. So do the early previews: their IDs stand in `ids-preview.yaml` and never change, and `tool/check_channel.py` refuses a build that holds IDs of another channel.
- Windows comes through the Microsoft Store first, which signs MSIX packages at no cost. A direct download follows once a certificate exists, with SignPath Foundation checked first. The Play and Microsoft accounts are needed only for stage 7.
- `SECURITY.md` names a private reporting channel. `docs/RELEASE.md` covers a stolen key and a withdrawn release.

Test before the beta: an update from the previous build on macOS, including rejection of a wrongly signed package.

### Store readiness

**From the start:** store material uses no third-party names or logos. No bridge, server or bot address is bundled; the app contains only profiles that describe how to talk to a bridge the user already has, with the usual names of its bot. A build flag can remove the in-app bridge login as a fallback if Apple objects. Melrakki creates no accounts in 1.0.

**Until the beta** the maintainer and an invited team use internal TestFlight once the Apple account exists. Before that, Apple builds go only to the maintainer's own devices, installed directly (see section 10).

**Once the Apple account exists, ideally after stage 3b,** a first build goes through external TestFlight review, so a refusal shows up long before 1.0. It needs a demo server with invented data and a simulated bridge, plus review notes.

**Before the public beta:** encryption answers in App Store Connect, the French encryption declaration or leaving France out at first, a privacy policy and a published contact address.

### Website and downloads

An Astro site under `site/`, deployed to GitHub Pages with GitHub Actions. It uses the same tokens as the app: `tokens.json` becomes CSS while it is built. Home with the downloads, imprint, privacy and the page for wrong addresses are built. Bridge guides and changelog follow with their content.

- **It goes live with preview 0.0.1** (decided on 2026-12-27; before, it was the first beta). The deploy jobs run only when the maintainer sets the repository variable `SITE_LIVE` to `true` and Pages to "GitHub Actions".
- **What works and what is planned** are never mixed: the page has a list for each, says at every example that it is the plan for 0.1.0, and calls the preview a preview. The words about the release change by themselves with the first release. Whoever moves something from one list to the other changes `systems.today` and `systems.planned` in `site/src/text/de.json` and `en.json`; `docs/STATUS.md` decides.

- **Content:** home, downloads, security, bridge guides, changelog. English and German.
- **Downloads** are read from the GitHub releases while the site is built: the newest published one, previews included, with its `.deb` for amd64 and arm64, its `.dmg` and its `.apk`. The page lists only files that exist, with their size and the SHA-256 checksum GitHub computed. If the newest release has no files, because it was taken back, the page offers nothing: an older one never stands in for it. Beside the image for the Mac stands that Apple has not checked it, with a link to the steps in the notes of that release (their headings are checked), and beside the `.apk` that a newer version cannot be installed over it. A file without a checksum, or a wrong answer, stops the build, and the old site stays online. Only the official build asks (`RELEASES_URL` in `.github/workflows/site.yml`); after a release the workflow is started by hand, or the daily run brings it.
- **The scene** of the first section, the landscape and the devices are drawn by the code in `site/src/drawing` while the site is built, and moved by `site/src/scripts/home`. Two kinds of pictures are committed as results: the bodies of the devices (`site/src/pictures/devices/README.md`) and the finished pictures for visitors without script or WebGL (`site/scripts/make-stills.mjs`).
- **Pictures from the real app:** `tool/screenshots.sh` draws a chosen set of screens as phone, tablet and computer from the real widgets with one invented story, and always gives the same bytes on the same system. They are committed in `docs/screenshots/`, so every change of a screen shows its new pictures in the same pull request. A job on `main` draws them again and says when they are out of date; it never writes. Simulators would be slower, need a server and never give the same picture twice. The pictures are for the documentation and the website, not golden tests. They use the free fonts Inter and Noto Emoji, because Apple allows its own only for drafts and on its own systems. Real user data never appears in them.
- **Release flow:** test, build and sign packages, capture pictures, create the release, build the site, check links, deploy. If a step fails, the old site stays online.
- **Pull requests** build the site and attach it as an artifact without publishing it.
- **Permissions:** actions are pinned to commit hashes, every job has only the rights it needs, and only the deploy job may write to Pages.
- **No trackers**, no third-party fonts, no cookies.
- **Imprint:** a page of its own in the site's design. The maintainer's address never stands in the repository; `tool/check_rules.py` refuses the common German forms of one; that is a net, not a guarantee. The official build sets `IMPRINT_URL` to `https://nurkert.de/impressum` and fetches the page once per build.
  - HTTPS only, no redirects, 15 seconds, 64 KB. `hast-util-sanitize` reduces the page to a few text tags without attributes; only `https`, `mailto` and `tel` links stay links.
  - If the address does not answer, the page is not titled as an imprint or it has no postal address, the build stops and the old site stays online. A maintenance notice therefore never replaces the imprint.
  - Forks set their own address (`IMPRINT_URL`, and `IMPRINT_TITLE` if the page is not called "Impressum", "Imprint" or "Legal notice") or show a note, so nobody publishes a foreign imprint by accident.
  - If the page names no usable mail address, the build warns. It never repairs one that is written differently, such as with "(at)".
  - Pull request builds never fetch it, because their files can be downloaded. The site is deployed through the Pages action, never through a branch, so the address does not end up in a commit.
  - The Pages artifact holds the imprint, and anyone signed in to GitHub can download artifacts of a public repository. It is kept for one day at most and deleted right after the deployment.
  - A daily build keeps the imprint current. The full check runs too, but its failure does not hold this build back, nor one that is started by hand, for example after a release was taken back; the check of links and files inside the build still does.

## 9. License

`LICENSE` is AGPL-3.0, source files carry `AGPL-3.0-or-later` SPDX headers, and `APP_STORE_EXCEPTION.md` grants for Melrakki's own code the same additional permission Famedly grants for its code. Contributions are accepted under these terms including the exception, confirmed by a sign-off on each commit; `CONTRIBUTING.md` says so. The licence was changed from GPL-3.0 on 2026-12-23.

Famedly's exception covers only Famedly's code. The CI license check therefore rejects GPL, LGPL and AGPL dependencies in App Store builds unless they carry their own exception or the maintainer has recorded why they are allowed.

Every release publishes the complete matching source under the same tag. The app names the license, the exception and the address of the source of exactly its version under "About this app", with both texts and the licences of everything inside; a store page names the same. App ID, app group and keychain group are fixed in `ids.yaml` (see "The name can change"). A specialist reviews license and name before the first store release. This is not legal advice.

## 10. Stages

| Stage | Contains | Done when |
|---|---|---|
| **0 Foundation** | Workspace, CI, `brand.yaml` and `ids.yaml` with their checks, neutral domain, threat model, tokens, both languages, action layer, reference server. Prototypes: SQLCipher under the Matrix SDK, key slots, SDK without backup secrets, sync speed, OpenID token with all four bridges, PGP, mail rendering, glass, lanes. Checks: homeserver as a normal process on Apple runners, hosting of the Linux repositories, thread support in the Matrix SDK and the bridges | Pass criteria, including times for first sync and resume, are written down before each prototype starts. Every prototype and check has a written result: go, the fallback named in this plan, or, where none is named, a plan change the maintainer approves before stage 1a |
| **1a Matrix core** | Sign-in, verification, key backup, vault, lock, encrypted chats, media, voice messages, replies, edits, deletion, reactions, receipts, new chats, invitations, groups and rooms, Matrix links, drafts, read position, pins, local search, shortcuts, palette, touch gestures, ignore and report, muting, local notices while Melrakki runs unlocked | The owner uses it daily for Matrix chats on iPhone, Mac and Linux. The file test finds no plain text |
| **1b Full chat** | Threads, lanes, polls, stickers, GIFs, location, scheduled messages, link previews, transcription, workplace profile, encrypted sync | Features with a Matrix event are tested between two Melrakki clients and once against Element; local features have their own tests |
| **2 Bridges** | WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn, then Messenger. First: connector interface, profiles, choosing the bot, native sign-in through the bot chat, in-app browser window. Then: provisioning API and on-demand history where it is reachable, names from the system address book, server guide, `docs/BRIDGES.md`. Prototypes: browser window on every platform, Discord with encryption | Every supported entry passes against the simulated bot and bridge in CI and once by hand. All six work with the bot chat alone, Discord as decided in section 13. A new bridgev2 bridge is added with a profile and no code. The bot appears only in the chat info and under "Services" |
| **3a Mail** | Accounts, conversations per sender, sync, reading, writing, search | The acceptance list in section 4 passes. The owner replaces the current mail program for one account for two weeks |
| **3b Watcher** | Optional new-mail watcher | The watcher's notice arrives at a test gateway without sender or subject. The check on a locked iPhone follows as soon as the Apple account exists, at the latest in stage 5 |
| **4 Fusion** | People with suggestions from the system address book, topics, rules, order cards, classifiers | Fixed, invented sample mails give the expected cards; every merge and rule can be undone |
| **5 Public beta** | Push through the gateway (started as soon as the Apple account exists), website, all Linux packages, beta on iOS, macOS and Linux | Every package installs, updates and is removed cleanly; messages and the watcher's "New mail" reach a locked iPhone as neutral notices |
| **6 Release 0.1.0** | First public release of everything above. Internal security review, release pipeline, `.deb` files for amd64 and arm64 on GitHub Releases with checksums, SBOM and provenance | The tagged release is built by CI. The `.deb` files downloaded from GitHub install, start, update and are removed cleanly on current Debian stable and the two latest Ubuntu LTS versions. No open high finding. Everything still waiting for the maintainer is listed in the release notes |
| **Later: OpenPGP** | Encrypted and signed mail, see section 4 | After 0.1.0. Mails work with Thunderbird and GnuPG in both directions; all EFAIL tests pass |
| **Later: 1.0** | External security review, stores | No open high finding |
| **Later: agent** | Companion with approvals, see section 5d | Decided after 1.0; prototypes first |
| **Later: own bridges** | A protocol of our own instead of the bot chat, perhaps forks of mautrix, see section 3 | Decided after 1.0; prepared in the connector interface, not built |
| **Later: calls** | Voice and video calls that work with Element. LiveKit on the user's server. First step is a prototype for iOS, macOS and Linux | Decided after 1.0 |
| **7 Windows and Android** | Polish and signed packages | End-to-end tests and a manual checklist pass on both |

**Two kinds of "done".** `docs/STATUS.md` tracks both for every stage:

- **Built and tested:** code, tests and written results exist and CI is green. Work moves to the next stage on this.
- **Confirmed by the maintainer:** needs a person, an account or a device, such as daily use, a real iPhone, real bridge logins or the Apple account. These stay visibly open, are never reported as done, and do not stop the next stage. Two exceptions stop work: a prototype without a named fallback fails, or a step would store real data before the neutral domain is chosen.

Accessibility, both languages, keyboard operation, reduced motion and the default-security tests are part of "done" in every stage. Every stage ends with an installable build.

**Signing may come at any time or never** (decided on 2026-12-23). Nothing else waits for it: whatever depends on it is postponed, stays listed as open in `docs/STATUS.md`, and is kept possible in the design. Every feature has a way that works unsigned or a clear notice why it is missing. The dates for the Apple account in this plan mean "once it exists".

**Until the Apple Developer Program account exists**, Apple builds run on the maintainer's own devices with free development signing. Such a build stops starting after seven days and is then reinstalled over the old one, which keeps its data. These builds use a separate, neutral development app ID, never the final one, because an ID registered under free signing may not be available to the later account. The move to the final ID is a new installation: sign in again and restore from the Matrix recovery key; local-only data moves with the encrypted export file. Push, TestFlight, the notarized DMG and the final keychain setup stay unproven until then. External TestFlight and neutral push follow as soon as the account exists. An unsigned Mac app can be built from the source. The early previews are the only public download for the Mac before signing; their notes say how to open them and what that means.

## 11. Biggest risks

1. **SQLCipher beneath the Matrix SDK** is supported by the SDK but unproven by us on five platforms, hence the prototype first.
2. **A locked iPhone cannot decrypt by default.** Notices stay neutral unless the user turns on the separate notification store for that device, which weakens the lock; see section 6.
3. **Account bans** through unofficial bridges, above all LinkedIn and Discord, which forbid this use. Melrakki can warn, not prevent.
4. **Scope:** messenger and mail client are two products. Every stage must be usable on its own.
5. **Apple may refuse in-app access to unofficial bridges.** Fallback: a build without bridge login, with bridges connected on the server.
6. **Google may demand a costly assessment** before Gmail sign-in is open to everyone. We ask Google in writing, naming both the device-only client and the self-hosted watcher.
7. **Bots answer in sentences.** A bridge update can change them and stop the guided sign-in. Recorded dialogues show it before we pin a version; for a user who updates earlier, the notice and the open bot chat remain.
8. **Discord depends on an old program** without signed encryption devices, with a CAPTCHA its QR sign-in cannot pass. Its successor has no release.
9. **No Apple account yet, perhaps never.** Push and signing on Apple devices are proven late or stay open, see section 10.

## 12. Decided

- An early preview can come before the stages are done, as an app of its own beside the later one (wish of the maintainer, 2026-12-27). It is the exception to the rule that nothing stores real data before the neutral domain is chosen: its data never moves to the real app, and its notes say so.
- Audience: own use first, later public as open source.
- Server: own homeserver with full access.
- Bridges in the first version: WhatsApp, Telegram, Signal, Instagram, Discord and LinkedIn, all with mautrix, and Messenger as planned before (2026-12-24; replaces the list without Discord and LinkedIn).
- Bridges are used through the chat with their bot first, behind native screens, so nobody writes to a bot. The provisioning API is an optional better way and no longer a requirement (2026-12-24).
- Bridges are loosely coupled: the mautrix bridges are the first examples, and further ones are easy to add (2026-12-24).
- The user chooses in a native screen which bridge bot Melrakki talks to for a service. The sign-in is as native and as smart as possible (2026-12-24). Details in section 3.
- Bridges of our own with their own protocol, perhaps forks of mautrix, are kept in mind in the design and not built now (2026-12-24).
- Melrakki is first a Matrix client and an email client. New chats start on Matrix; bridges are a layer around it, connected while the app runs, and feel as native as possible (wish of the maintainer, 2026-12-23). Details in sections 2 and 5a.
- Sign-in through the browser needs no further package: each system gets a small piece of its own code, because the known packages bring an embedded view or fall back to one (2026-12-24).
- Email directly over IMAP.
- Push selectable per device, without content by default.
- License AGPL-3.0 with App Store exception.
- Stickers/GIFs, transcription, polls and threads belong in the first version. Calls come after 1.0.
- Encryption and all protections are on by default.
- AI: interchangeable interface, starting with a local model, cloud only with consent per mail account.
- Order after the Matrix core: bridges, mail, fusion.
- People: Melrakki suggests merging, the user confirms.
- Mail: a service that writes from several addresses of one owner is one conversation by itself, several people of one company never are, and the user can join and separate conversations by hand (wish of the maintainer, 2027-01-01; replaces "nothing else is guessed"). Details in section 4.
- Mail: the app finds the servers by itself and remembers what worked for a domain. It asks before the password goes to a server only if that belongs to somebody else and nobody but the name server has named it (wish of the maintainer, 2027-01-01). Details in section 4.
- Joining the chats of one person by hand comes before mail and the rest of stage 4 (wish of the maintainer, 2027-01-01). Details in section 5.
- The system address book can be used to suggest merges and show names, if the user turns it on. It stays on the device (2026-12-23; replaces the earlier decision not to read it in version 1). Details in section 5.
- Languages: English and German at launch. The repository is in English.
- Design: draft "Melrakki Fluss" approved on 2026-12-22; rules in `DESIGN.md`.
- Notifications while locked are neutral: no name, no text, because no key is available. Can be loosened per device.
- New mail on iOS: by default it appears when Melrakki is open and unlocked, because a locked vault has no mail password. An optional small watcher on the user's own server reports "new mail" at once; it needs access to the mailbox, so it is opt-in and says so.
- Mail providers in the first version: plain IMAP, Gmail, iCloud Mail. Microsoft comes later.
- Rules, merged people, drafts, pinned chats and shortcuts sync through the Matrix account, end-to-end encrypted with a key only verified devices hold. The workplace profile takes no part.
- Auto-lock: 5 minutes after last use, 1 minute in the workplace profile, and at once when the computer locks or sleeps. If that happens while a passphrase is still checked, the app stays locked and says why, in the same words whether the passphrase was right or wrong. Configurable.
- Recovery: a recovery key at setup, for a password manager or for paper. Without it and the passphrase, local data is lost; there is no back door.
- Work happens on branches with pull requests; each task has its own git worktree. A branch is merged into `main` once its checks pass, also by the coding assistant.
- The first release is 0.0.1, the real app, for Debian and Ubuntu (wish of the maintainer, 2027-01-02). It comes before 0.1.0 and not in the place of it. Tags `v<version>` are always the real app, previews have `preview-v<version>`; before, the number 0.0.x meant a preview.
- Android: the real app has no `.apk` until the maintainer has made a lasting key. That waits (2027-01-02).
- The website goes public with release 0.0.1 (changed on 2026-12-27, before it was the first beta).
- Homeserver: the existing Synapse stays; its settings are checked against the server contract (3a).
- Desktop lock on private computers: 5 minutes without mouse or keyboard, so notices keep arriving during other work. On Linux the X server, GNOME, or the compositor through version 2 of `ext-idle-notify-v1` reports that time (KDE, Sway and others; version 1 counts a film as somebody who is there and is not used). Where nothing does, the last use of Melrakki counts. The workplace profile locks 1 minute after the last use of Melrakki.
- A locked desktop shows no notices; the phone does.
- History has no fixed limit: the newest messages come at once, older ones load while scrolling, as far as the service delivers them. This needs the provisioning API with our addition; through the bot chat alone the history ends with what the bridge imported.
- Gmail: a private Google project for the maintainer, app password as fallback. Google's verification is decided before the public beta.
- Mail passwords and PGP keys do not sync. PGP keys move with an encrypted backup file, offered when a key is created or imported.
- Mail client in 1.0 leaves out answering invitations, S/MIME, POP3, Exchange, contact and calendar sync, and server-side filters. Answering invitations is the first candidate afterwards.
- GIF search only through the user's own server, off by default.
- Linux: apt repository and `.deb` first, plus Flatpak, AppImage and an Arch package.
- Logo: the sitting arctic fox with a tail of four lanes, approved on 2026-12-23. The files are in `brand/`: colour, app icon, single colour, and simplified versions for 32 and 16 pixels, plus a title banner: the fox on snow, whose tail lanes run on above the name and merge like a graph. On 2026-12-27 the maintainer chose a new app icon, the face of the fox close up before mountains and northern lights, and a banner of the README to match. On 2026-12-29 the maintainer chose the app icon anew: the fox asleep, curled up into a speech bubble of northern lights. It also stands beside the name and on the cover. The one before stays as a choice in the settings, and the logo and the banner stay as they are. How the fox has to look everywhere stands in [DESIGN.md](../DESIGN.md#the-fox).
- Name: **Melrakki**, Icelandic for arctic fox, decided on 2026-12-23 as long as nobody objects and the maintainer has no second thoughts. The GitHub repository already has this name. A search on 2026-12-22 found no app with this name in the German App Store, but a Swedish app developer called Melrakki AB and an Icelandic word mark for tourism. The name therefore lives only in `brand.yaml`, and no permanent ID, folder or package contains it. A forced rename must cost no data and no updates.
- First public release is **0.1.0** (decided on 2026-12-23): all features up to stage 5, with at least the `.deb` files on GitHub Releases. OpenPGP is not among them since 2026-12-27; it comes after this release. The external security review and the stores belong to 1.0. The maintainer confirmed this plan on 2026-12-23.
- Services with a web login are connected through an in-app browser window; nobody copies cookies (decided on 2026-12-23).
- libsodium through the Dart package `sodium` is approved for Argon2id, key wrapping, random keys and the export file (2026-12-23).
- The passphrase slot lies in the system's key store on Apple and Android instead of a second layer of encryption (2026-12-23).
- Devices are trusted with secrets through a list of full devices, not refused through a mark, because the mark could arrive too late (result of prototype 3). Only the user's answer to "Whose device is this?" puts a compared device on it (2026-12-25).
- The Matrix SDK loses a message in rare cases after a restart. It is reported as [matrix-dart-sdk #2641](https://github.com/famedly/matrix-dart-sdk/issues/2641). Until it is fixed there, a pinned, tested correction of `Box.get`, `Box.getAll` and `Box.getAllKeys` is carried (2026-12-23).
- Flutter moves to 3.50.2 before stage 1a, because the current SQLCipher and libsodium packages need it (2026-12-23).
- Hidden text in mail is detected as well as possible, with the source text on every mail. A 1 MB mail is parsed away from the interface; the interface isolate is blocked for at most 16 ms in 99 % of the passes, measured without a timer, and no frame takes longer than 16 ms to build (result of prototype 7, 2026-12-23).
- OpenPGP is Sequoia-PGP alone. Mails in the format only GnuPG uses show a clear notice (result of prototype 6, 2026-12-23).
- In a chat, single lanes can be looked at, shown alone or hidden, so that one conversation reads as the other person sees it (wish of the maintainer, 2026-12-23). Details in section 5b.
- The product, the project and the repository are called **Melrakki Messenger**; package files are called `melrakki-messenger`. Where space is short, such as under the app icon, and in running text it is "Melrakki" (decided on 2026-12-23).
- Video and sound play through the systems' own players behind one small plugin, voice messages through the Opus library, everything in memory (result of prototype 11, 2026-12-24). The Linux packages depend on GStreamer's base, good and libav packages.
- State between devices travels as account data with a key of its own, not in a private room (result of prototype 12, 2026-12-25). Without another answer of the maintainer: each kind gets 12 KiB in the lean form, and a new recovery key always brings a new sharing key (2026-12-26). Details in section 6.
- Notices go to the system through a little code of our own for each platform and `dbus` on Linux, without a notification package (2026-12-24). Reasons in section 5e.
- Link previews are made only by the sender's device, after a press (2026-12-24, stage 1b).
- The first start is one place and one sheet instead of pages that slide in. Protecting the app with a passphrase is offered first but can wait; the emergency key may go into a password manager instead of onto paper (wishes of the maintainer, 2026-12-27). Details in section 6.
- Signing in happens inside the app by default, the browser is the other way; matrix.org is the provider that a new user finds set (2026-12-27; replaces "only the browser" for servers with OAuth). Details in section 3a.
- DKIM signatures are checked with mail-auth, and the question for the key follows the rule in section 4 (2026-12-27).
- Private chats over a bridge look and sound like private chats everywhere, without the bot, also in notices and push; on by default, with one switch for all bridges. Where the app is not sure, everybody stays in sight (2026-12-27). Details in section 3, "The bot disappears".
- People of a service are called by a clean name everywhere, and nobody by an ID that a person cannot read. A number is a telephone number only if the ID or the bridge says so (wish of the maintainer, 2026-12-27). Details in section 3, "How people of a service are called".
- One yes for all bridges that are found on the user's own server with strong evidence, instead of a page for each; everything else is asked for alone (wish of the maintainer, 2026-12-27, the default until they say otherwise). Reasons and what still protects in section 3, "Choosing the bot".
- Faults found in libraries of others are reported to them, after the maintainer has seen the text (2026-12-27).
- `docs/screenshots` shows the real app and is drawn anew with every visible change (2026-12-27).
- The chats of a service at which the user is signed out can be put out of the list until they sign in there again. It is offered once and stays possible on the page of the service; nothing happens without being asked (wish of the maintainer, 2027-01-01). Details in section 3, "Chats that a bridge brings, and what its bot says".

## 13. Open

None of these blocks the start of stage 0.

- Discord 0.7.7 and encryption: its bridge cannot sign its device. Tried with the real program, without an account: after the device was verified by hand it reads encrypted messages, but its bot answers in readable ones, also with the code of a sign-in. In a readable chat it works, but only if the bridge does not require encryption (`require: false`), and then everything lies readable on the server. Until the maintainer decides between a readable chat with a clear mark and waiting for the successor, Melrakki does not use it and says why.
- Before the public beta the maintainer decides whether to ask Melrakki AB in writing if the name is a problem for them.
- The neutral domain for permanent IDs and update addresses: chosen by the maintainer in stage 0, before the first build that stores real data.
- Trademark registers (DPMA, EUIPO, WIPO) for the name: checked by the maintainer before the public beta.
- Push for other people's iPhones: before the public beta.
- Matrix spaces: whether 0.1.0 shows them as a filter in the chat list or leaves them for later. Their rooms appear as normal chats either way. Decided before stage 1b.
- Google verification: before the public beta.
- A session ended on the server's account page looks like one that ran out, so its data stay in the vault until the user signs in again or signs out. The Matrix specification would discard the keys. Whether Melrakki should is decided by the maintainer before the public beta.
- Mail on a device that somebody else manages: built so that only mail of the days chosen for chats stays there. Each mail account keeps at most 1 GB of raw mail; a limit for all accounts together is open. Both hold unless the maintainer says otherwise.
- Whether and when to join the Apple Developer Program. No stage waits for it, see section 10.
