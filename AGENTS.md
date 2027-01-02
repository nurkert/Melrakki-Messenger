# Rules for agents and contributors

Melrakki Messenger is a Matrix messenger that brings bridged chats and email together. Flutter; iOS, macOS and Linux first, then Windows and Android. Progress is in `docs/STATUS.md`.

These rules apply to every change. If a request conflicts with one of them, say so before you change anything. If a rule itself is wrong, change it in the same pull request and give the reason.

## Read first

| Before you … | Read |
|---|---|
| build or change anything | the matching section of `docs/PLAN.md`; section 12 lists settled decisions |
| touch anything visible | `DESIGN.md` in full, and `docs/design/tokens.json` |
| touch encryption, login, storage, notifications or mail rendering | `docs/PLAN.md` section 6, and section 4 for mail |
| wonder what the product is | `PRODUCT.md` |

Do not reopen decisions in section 12 of the plan. A feature that is not in the plan needs the maintainer's approval first. Build stages in the order of section 10.

## Design

1. **Tokens only.** Colours, type sizes, radii, shadows and durations come from `docs/design/tokens.json`. Never write such a value into a screen or component. If one is missing, add a token with a light and a dark value.
2. **Shared components only.** Screens assemble components from `app_ui`. Build a missing component there, not in the screen. No Material, Cupertino or shadcn look.
3. **Every state.** Normal, pressed, keyboard focus, disabled, light, dark, 130 % text, reduced motion.
4. **Calm surfaces.** Content sits on calm surfaces. Glass is only for floating controls. No decorative gradients, except the ground of own bubbles, the quiet northern lights below the list of chats, which are off until the user wants them, those that run once around a message somebody went to, and the strip of polar sky behind the list while a finger pulls it down, because there the sky is what the finger uncovers and it says how far it is; what goes away behind fixed elements does so as `DESIGN.md` says in "What floats, and the lights".
5. **Colour has a meaning** (service, warning, selection, green for what is new) and is never the only cue.
6. **Lanes** follow the "Lanes" section in `DESIGN.md`: parallel columns, round corners, no slanted lines, no crossings.
7. **Motion explains something** or it goes; the northern lights are the one exception. Every motion has a reduced version.
8. **Keyboard:** every command is in the action registry, so it can be found and rebound. Components never bind keys themselves.
9. **Text** goes into the translation files, English and German together. Layouts survive text that is 40 % longer.
10. **The logo and the scenes** are used only from `brand/` and `brand/scenes/`, not redrawn or recoloured. Scenes follow "First start and lock" in `DESIGN.md`; their colours are the `scene` tokens. Section banners in the README and main documents come from `tool/generate_headers.py`, which also prints their headings; never write either by hand.

After a visible change, look at it: desktop and phone width, light and dark. If the look changes on purpose, update `DESIGN.md`, `tokens.json` and the draft in the same pull request.

## Code

- **The product name is a setting.** It appears in `brand.yaml`, documentation and legal texts only. Never use it in folders, packages, classes, database names or permanent IDs. Packages are named by their job: `app_core`, `app_ui`, `app_mail`.
- Dependencies point inward to `app_core`.
- New source files start with `SPDX-License-Identifier: AGPL-3.0-or-later`. Dependencies must have a licence that fits; see section 9 of the plan.
- Tests come with the change. Never weaken or skip a test to make it pass.
- Tests wait for what has to come, never for a fixed time: `comes`, and `staysSo` for what must not come, in `packages/app_matrix/test/support/waiting.dart`. A test that fails now and then has a cause; find it, and never repeat the test to hide it.
- An isolate that may be ended with `Isolate.immediate` makes no finalizer: Dart 3.14 can crash there. See `NativeRoom` in `packages/app_mail_native`.
- Everything in the repository is in English. Exceptions are translation files, the release notes, which are in English and German, the German sample content in the draft and the invented imprint for tests.

## Security

- **Never write cryptography yourself.** This covers encrypting, decrypting, signing, checking signatures and certificates, deriving and wrapping keys, hashing passwords, random numbers, key exchange and secure deletion. Use the libraries in the table "Trusted libraries" in section 6 of the plan, through their high-level functions.
- Do not combine primitives into a scheme of your own, copy cryptographic code into the repository, or fix a problem by switching off a check.
- If no listed library fits, stop and propose one with the criteria from that section. Adding or replacing one needs the maintainer's approval.
- The same goes for other risky parsers, such as mail, HTML, calendar files and images: use an established library. If one exists for a job, prefer it to code of our own.
- Encryption is on for every new chat, set while the room is created.
- Nothing decrypted, and no key or token, goes into logs, crash reports, notifications or unencrypted files.
- Mail, messages, links and bridge data are untrusted input.
- This repository is public. No secrets, personal data, real messages or private server names, also not in tests and screenshots.
- The imprint is fetched only while the official website is built. Never save or print its text or put it into a screenshot; tests use the invented pages in `site/tests/`.

## Checks

```sh
python3 tool/check_rules.py    # design rules, name, links, private data; seconds
sh tool/check_app.sh changed   # generated files, format, analysis, tests, coverage
sh tool/check_draft.sh         # clicks through the draft in Chrome; about a minute
(cd site && npm ci && npm test) # website: imprint rules, links, HTML, three browsers; about a minute
python3 tool/check_npm_age.py  # after a change to the website's packages
python3 tool/check_crates.py   # after a change to the crates of our own Rust library
python3 tool/test_release_tools.py # after a change to packages, channels or release notes; seconds
python3 tool/check_native.py <built app> # after a build that somebody gets; seconds
sh tool/check_device.sh        # the first start on a phone on the cable, a simulator or an emulator
sh tool/screenshots.sh         # after a visible change: draws docs/screenshots; two to three minutes
```

`sh tool/with_homeserver.sh sh tool/check_app.sh` adds the tests against a real Matrix server; it needs Docker. `sh tool/with_homeserver.sh sh tool/with_sign_in_server.sh sh tool/check_app.sh` also adds a server on which people sign in in the browser. Use it after changes in `app_matrix`; CI always does. `sh tool/with_sign_up_servers.sh <command>` puts five servers beside a command, one for each way in which people make an account; CI does so too.

`python3 server/with_bridge.py <command>` starts Synapse with the simulated bridge for the tests that need a real bot, such as `simulated_bridge_test.dart`, `bot_room_test.dart`, `bridge_sign_in_test.dart`, `bridged_chats_test.dart`, `chat_abilities_test.dart`, `bridge_proof_test.dart`, `old_messages_test.dart` and `bridge_api_test.dart`, with `BRIDGE_SELF_SIGN=false` for `bridge_reach_test.dart`, and with `BRIDGE_REPORTS=true` and without for `message_reports_test.dart`, in `packages/app_matrix/test/integration`. CI does so when bridge code changes.

`sh tool/with_homeserver.sh sh tool/with_element.sh sh tool/check_element.sh` runs our client against Element Web; it also needs Node and Chrome. Use it after a change to what is sent to a chat or read from it; CI does so only on `main` and by hand.

`sh tool/with_mail_server.sh <command>` puts mail servers beside a command, also hostile ones; see `server/mail/README.md`. Use it after changes in `app_mail`, as in `sh tool/with_mail_server.sh sh tool/check_app.sh app_mail`: without them the tests of everything that talks to a server are left out. CI always does. It also goes through the screens with the real mail below them, in `app/test/mail_hands`: `hands` press what a person presses and wait with `comes`; a failed random test says its `SEED`.

`sh tool/test_notices.sh` closes the window of the real app and looks whether a new message still gives a notice and the window comes back. Use it after a change to the window or the notices of a computer; CI does so on macOS and Linux.

A new step of a database runs before anything can connect, while the copy from before is still there. So it never belongs into code that opens an account; `bringMatrixForward` and `bringMailForward` have to reach it. `sh tool/former_vault.sh` makes a vault with a released package, for `app/test/former_vaults_test.dart`.

`sh tool/test_web.sh` signs in on the page of an invented service with the real web engine of this system and looks for what is left on the disk. Use it after a change in `app_web` or to the window for such a page; CI does so on macOS and Linux. `sh tool/test_web.sh iphone` does the same in a simulator, also with real fingers; it needs Xcode with a simulator of iOS. `python3 server/with_bridge.py env WEB_TARGET=integration_test/bridge_sign_in_test.dart sh tool/test_web.sh` goes through the screens of the app instead, beside the simulated bridge.

While you work, `sh tool/check_app.sh changed` runs only what the changes since `main` can break, and `sh tool/check_app.sh app_core` one package. CI runs all parts side by side before a merge.

Run the first two before every commit, the second with `changed`, the third after any change in `docs/design/`, and the fourth after any change in `site/`, `tokens.json`, `brand/` or `brand.yaml`. The website tests need `npx playwright install` once. CI runs them on every pull request they concern, and builds every platform.

Generated files are never edited by hand: `tool/generate_tokens.py` writes the design tokens, `tool/generate_icons.py` the icons, `tool/generate_scenes.py` the landscape of the first start and the sign of the app, `tool/generate_app_icon.sh` the app icons, `tool/generate_brand.py` the name, the permanent IDs and the list of app icons, `tool/generate_headers.py` the section banners, `tool/generate_personal_domains.py` the providers of personal mail. Add new rules to the script where a script can check them.

## Before a build reaches a person

A build that says "success" can still end the app after somebody has typed a passphrase and a key. That happened: on a full disk libsodium was built wrongly without a word.

1. **Room.** At least 5 GB free. The builds and scripts refuse below that; make room, never lower the number.
2. **Build** a release from a clean commit, never a debug build.
3. **Look into it:** `python3 tool/check_native.py <built app>`. If it finds a fault, it deletes what the build kept; build again. A new library that belongs to the app is added to the script, with the functions it must have.
4. **Try it on a real device:** `sh tool/check_device.sh` with an iPhone or an Android phone on the cable. It goes through the first start, opens the vault in both ways and erases it. On an iPhone it runs in the place of the real app, because a free Apple account may have only three; the files and keys of the real app have other names and stay. Afterwards install the real app over it, and never delete it first: that deletes the vault. `simulator` and an emulator are what CI uses; they do not replace this step for iPhones, whose release builds run nowhere else.
5. **Only then** install or publish it.

Signing teams, device IDs and names of devices stay out of the repository, the logs and pull requests.

## Screenshots

`docs/screenshots/` shows the real app, drawn by `sh tool/screenshots.sh` without a server or a screen. Every piece that changes a screen runs it and commits what changed; a job on `main` draws them again and says when they are out of date. If two branches changed the same picture, take either side of the conflict and run the script again.

To add one, write a few lines into `app/test/gallery_test.dart`:

```dart
picture(
  'poll', // the file name, never the product name
  Topic.conversation,
  'A poll settles when everybody leaves.', // one plain sentence
  places: [onPhone, onPhone.german, onComputer.dark],
  act: (at) async {
    await at.open(Story.hut);
    await at.scrollTo(find.byType(AppPoll));
  },
);
```

- `sh tool/screenshots.sh try poll` draws only this one, into `build/screenshots`. Look at it in full size.
- All pictures tell one story, in `app/test/support/story.dart`, at one moment that never changes. Put new people, chats and messages there, in English and German. Everything is invented.
- Screens ask `clockTime()` for the time, not the system; otherwise the pictures would change every day.
- An emoji that the gallery does not know yet is added in `tool/generate_emoji_font.py`.
- Choose what a newcomer should see, not every state. All files together stay below 8 MB; `tool/check_rules.py` fails above that.

## Git

- One task, one branch, one worktree beside the repository. Never commit straight to `main`.
- Small commits with a clear English subject in the imperative.
- Open a pull request that says what changed and how it was checked. Merge once the checks pass, then remove the branch and worktree.
- Never force-push `main`. Releases, tags, store uploads and repository settings need the maintainer's approval. `docs/RELEASE.md` says how a release is made.
