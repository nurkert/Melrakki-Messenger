# Design draft

Clickable draft of Melrakki with German sample content. `tokens.json` is the single source for all design values.

- Build: `python3 build.py <output folder>`
- Click tests: `sh tool/check_draft.sh` from the repository root. A single suite: copy `tests/` into the output folder, then `ST=tour node cdp.mjs`

## First start and lock

`start.js`, `start.css` and `scenes.py`: `fluss.html#start` begins with the first page, `fluss.html#sperre` with the lock, `fluss.html#schutz` with protecting a device later. The words `K7QF M2XR 9TBD W4HN C8PJ 3LVA Y6EZ R5GS D1MK T9WQ F2BX N7CH V4RT` are the key. The landscape comes from `brand/scenes`. The lock of the draft still has the one with the sleeping fox; the app shows only its sign there, as `DESIGN.md` says. Which three groups are asked for is chosen anew each time; the whole key is taken as well. What can stop the change, taking the protection away, going back with a finger, the page for a device that somebody else manages, the switch for fingerprint or face, the browser and every trouble are only in the app.

## Connecting a service

`services.js`, `services.css` and `services-text.js` (German and English) are an addition of their own; the rest of the draft only loads them. The bridge is simulated. Nothing is sent, and the two codes to scan hold an invented address.

Open it with a hash; reload after changing it:

- `fluss.html#dienste` starts with nothing connected; `#dienste-qr`, `#dienste-expired` and so on show one state. The names are in `ST` in `services.js`.
- Add `+bar` for a bar that jumps between states and plays the answers of the service, `+en` for English, `+dark`, `+big` for 130 % text, `+calm` for reduced motion.
- To see refusals: the code `00000` and the password `falsch` are wrong, a password that begins with `help` or another command is not sent. The address `@steambot:heim.example` shows a service Melrakki does not know.
- The card above the chats and the one question for services that are connected already are only in the app.

## A calm conversation

`calm.js` and `calm.css`: `fluss.html#see` starts in a group with many changes of person. Time and state stand at the end of the last line, picture and name of somebody in the first line of their first bubble, and the day stays at the top. What the bubble leaves out, such as the time of every single message, is in the menu in the app.

## Pictures in large

`pictures.js` opens a picture of the album in the chat "Harz im Januar". `fluss.html#gruppe` starts there. Zoom and the preview before sending are only in the app.

## The picture of somebody

`faces.js` and `faces.css`: `fluss.html#ausschnitt` starts with the choice of the part that stands for somebody. The mouse or a finger moves the picture, the wheel, plus and minus zoom, the arrow keys move it. In the draft most people have initials. Pictures that come from a server, removing one, and the large view from the details of a chat are only in the app.

## Link previews

The chat with Jonas Weber holds a link with the preview of its sender. The question before a link opens, the small form beside a square picture and the two switches are only in the app.

## Voice messages

`voice.js` and `voice.css`: `fluss.html` starts in a chat with one. It plays silently, goes on with a bar below the list when another chat is opened, and the microphone in the field shows a simulated recording. One that was left waits above the field. Holding, sliding, the limit in time and films are only in the app.

## Around the field

`bars.js` and `bars.css`: of what stands above the field one bar is shown, and "+2" opens the others. `fluss.html#hinweise` starts with a new identity, an answer and somebody who cannot read along; a recording that was left joins them. `#fassung` starts with another version of the text, to swap or delete. The bars that become one line on a small phone are only in the app.

## Single lanes

`lanes.js` and `lanes.css`: in `fluss.html#gruppe` the pointer rests on a tab to look at its lane, choosing the selected tab again shows only that one, and a right click or holding it opens the menu. `Alt+S`, `Alt+0` and `Alt+1` to `Alt+4` do the same. Notices, the signs in hidden tabs and what is unread after coming back are only in the app.

## Threads of a conversation

`threads.js` and `threads.css`: `Alt+Shift+L` or the menu of a tab in `fluss.html#gruppe` lists the threads, and one press shows a thread alone. Threads that are far back, which open whole, are only in the app.

## Sending later

`later.js` and `later.css`: the right button on the arrow or `Ctrl+Shift+Enter` with a text in the field opens the moments, and what waits stands above the field. Nothing is sent. Another day and time, changing one that waits and everything that can go wrong are only in the app.

## Chats at the top

`pins.js`: the open chat stays at the top of the list with `Alt+Shift+U`, and moves there with `Alt+Shift+↑` and `Alt+Shift+↓`. The menu, the swipe and dragging are only in the app.

## The list

`lively.js` and `lively.css`: the northern lights below the list, the layer behind what floats at the top, green for what is new, and the sign of the app. "Aussehen" stands at the lower end of the list on a computer and is only in the draft.

`actions.js` and `actions.css`: a request stands between the chats and can be accepted, a chat is swiped to the left for "Stumm" and "Löschen", all the way deletes it, and a search hit or an answered message in the chat gets the light of its own shape. Many requests, a slow or failing server, chats of a bridge and the setting for a full swipe are only in the app.

## Window frame

The app has no title bar; `DESIGN.md` describes the frame. Its sizes are `winband`, `winmid`, `winctl`, `winicon`, `wincapw` and `wincaph` in `tokens.json`, its symbols `minimize`, `maximize`, `restore` and `leaveFullScreen` in `icons.json`. The draft does not show it yet.

## Workplace device

Choosing chats and taking them out is only in the app, like the page about such a device at the first start and the account page. `DESIGN.md` describes it.

## Website

`site/index.html` is the draft of the website, liked by the maintainer on 2026-12-23. Open it directly; it needs no build. All drawings are its own, not the title banner. The site built from it is in `site/` and is the version to change from now on; the draft stays as the reference for its look.

The site's own colours and text sizes are in the group `site` of `tokens.json`.
