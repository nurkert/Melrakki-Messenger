# <picture><source media="(prefers-color-scheme: dark)" srcset="brand/headers/design-dark.svg"><img src="brand/headers/design-light.svg" alt="Design system" width="830"></picture><rp>Design system</rp>

**Single source:** `docs/design/tokens.json`. Colors, type sizes, radii, durations and springs live only there. The clickable draft reads the file directly, the app gets generated Dart code, the website gets CSS variables. The group `site` holds what only the website needs: its landscape, the lanes over it, and text sizes that grow with the window.

## Rules

1. No screen contains its own colors, sizes, radii or durations. A lint test in CI rejects them outside `app_ui`.
2. Screens only assemble components from `app_ui`. A missing component is built there and gets a catalog entry.
3. Every component covers normal, pressed, keyboard focus, disabled, light, dark, 130 % text and reduced motion. Tests run every component and screen through these. They compare no stored pictures, because macOS and Linux draw edges and text differently; `app/test/screens_test.dart` writes pictures to look at instead.
4. Color carries meaning: service, warning, selection, and green for what is new. It is never the only cue.
5. Glass is for floating controls only. Content sits on calm surfaces without gradients. There are six exceptions: the ground of own bubbles, see "Own bubbles", the light at the edge of a message that says its service, see "One chat, or a line for each service", the quiet northern lights below the list of chats for those who switch them on, the layer behind the fixed elements at the top, both in "What floats, and the lights", for two seconds the light around a message that somebody went to, and the strip of polar sky while a finger pulls the list of chats down, see "Pulling down the list". The sky of the first start, with its northern lights and its morning, is a picture and not a surface.
6. Layouts survive text that is 40 % longer, so translations fit.
7. Section banners in `brand/headers/` announce the README's sections and the titles of main documents: letters of the wordmark, four lanes, one small motif, no background. Headings inside long documents stay plain text.

## Scales

| | Steps |
|---|---|
| Type | caption 12, small 13, body 15, title 17, heading 20, large 24, display 28, hero 34 |
| Radii | xs 6, s 10, m 14, l 18, xl 22, xxl 28, full |
| Durations | press 80 ms, fast 160 ms, base 300 ms, slow 450 ms, grow 520 ms, wake 700 ms, draw 1050 ms, moment 1450 ms, late 400 ms, look 250 ms, hint 500 ms, held 800 ms, spin 900 ms, turn 2200 ms, joined 900 ms, glow 1600 ms, lit 2400 ms, linger 2600 ms, undo 5000 ms, typing 80 ms, wait 8000 ms, wander 100 ms, settle 4000 ms, rest 30000 ms |
| Springs | soft (damping 1, response 0.38 s) for everything; drift (1 / 0.62 s) for the landscape behind a sheet; pop (0.78 / 0.36 s) only for momentum or delight |

## Global controls

Text size, roundness, density, glass and motion are factors on top of all tokens. Users find them under "Appearance"; they follow the system settings first.

## Components

Names in this list leave out the `App` prefix that the classes carry, such as `AppButton`.

- **Surface:** `Glass` (frosted, or solid), `TopEdge` (the layer behind the fixed elements at the top), `Floating` with `CoveredScroll` and `CoveredList` (a list and what floats above it), `NorthernLights`, `OverLights` (colours for what stands on them), `CurledFox` (the sign of the app), `Cover` (the ground with that sign in the middle, while nothing may be seen), `ScrollEdge` (the fade in dialogs and sheets), `Split` (list beside or before what is open)
- **Controls:** `Button` (primary, secondary, danger, quiet, icon; wide on a sheet, where its words fade over when they change), `TextLink`, `Segmented`, `PictureChoices` (one of a few pictures with names, with a check mark), `SwitchRow`, `Spinner` (`LateSpinner` where it is usually fast), `ProgressLine` along an edge, `ScanCode` (a code to scan, dark on light in both modes), `Tooltip` with the shortcut (never for what comes up below a resting pointer; also for a name that is cut), `CountButton`, `KeyRecorder` (shows the keys of a command and records other ones), `Row` (something to open or do in a dialog, with what is set now), `Choices` (a few choices with what follows from each), `CheckRow` (something to agree to), `CornerSetting` (what is set now, small in the corner of a sheet, and the way to change it), `PasteButton`, `Slider` and `Scrub` (moves through what lasts, by finger, arrow key or screen reader)
- **People:** `Avatar`, `ServiceRing`, `ServiceBadge`, `ServiceMark`, `ConversationTile`, `SearchHit` (a found message in the list), `TitlePill` (opens everything about the chat), `ComparedPictures`, `Readers`, `PersonRow`, `PersonGroup` (people of whom the same is true) and `SectionLabel` for dialogs, `PersonChip` (somebody who was chosen), `Request` (a row for somebody who waits for an answer), `PinnedRow` with `PinnedTile` (what stays at the top of the list)
- **Timeline:** `TimelineView`, `Bubble` with its corner (`TextWithCorner`, `CornerSpot`), `DaySign`, `Quote`, `MessageNote`, `DayLabel`, `NewLabel`, `VoiceMessage` with `Waveform`, `PlayButton` and `SpeedButton`, `PlaceCard`, `Poll`, `LinkCard`, `Sticker` and `StickerNote`, `Lit` with `LightUp` (the light around what somebody went to), the lanes beside them all (`LaneLines`) and the look at one (`LaneLook`), `LaneBar` (not all lanes are shown, or one is not here), `WayFoldButton` with `WayFold` (the ways of a person as switches), `WayLight` (the light at the edge of a message that says its service); later `JoiningLane`
- **Mail:** `MailCard` (a mail in a conversation), `MailBar` (above the field: that it goes out as a mail, and to whom), `MailView` (what somebody wrote, in its frame), `MailFacts` (the one line above it), `MailPiece`, `MailPicture`, `MailSource`, `OrderCard` with `OrderSummary` (an order that was put together from mails) and `OrderLine` (an older mail of one)
- **Pictures and files:** `Picture` with `PictureRoom`, `PictureTag`, `PictureButton` and `PictureProblem`, `Album`, `FileRow`, `PictureCut` (the round part that stands for somebody), `Viewer` (one picture or film in large), `PlayerBar` (the controls of a film), `PlayingBar` (what plays elsewhere), `DropTarget`
- **Reactions:** `Reactions`, `MessageMenu` with the row of symbols, `EmojiPicker`
- **Connecting:** `ServicePage` (a page of somebody else and its address); later `ScanCode`, `PairingCode`, `StepList`, `ChoiceRow`
- **Input:** `TextField` (with its label inside where the title of a sheet asks already), `KeyField` (a key from paper or a password manager, each group in its place), `SecretGroup` (what a password manager fills at once), `SearchField`, `Composer`, `VoiceButton` and `VoiceRecorder` in it, `UnsentVoice` and `ReplyBar` above it, `ComposerArea` (the field with everything around it), `DateTimeField` (a moment ahead), `TextMenu`, `LaneTabs` (where the text goes), `WaySign` (the same in the field, for the ways of a person); later `ChannelButton` Every field is made of `TextInput`, which `tool/check_rules.py` holds; the keyboard of a phone is light or dark as the app is, not as the system is
- **Layers:** `Place` (the one landscape and the one sheet of the first start, and the sign of the app for the lock), `Sheet` (one question after the other on it), `PlaceAlone` (only the sign, as on `Cover`: nothing is open), `SheetOpened` (the chats, which the sheet becomes), `SceneCard` (what can be done while no chat is open), `Dialog` (its title gets smaller rather than break within a word), `ContextMenu` (beside a row or the pointer), `Notice` and its short form `NoticeLine`, `Toast` with one action such as undo, `KeySheet`, `Fact`, `PageStack` (screens lying on one another, with every way back), `Palette`, `FindBar`, `Stage` (one part of the app at a time, such as set-up or lock); later `Panel`, `Assistant`
- **Touch:** `SwipeRecognizer`, `SwipeToReply`, `SwipeActions`, `Collapse` (a row that is over closes its gap), `KeyboardSpace` with `KeyboardHandle`, `Pull` with `PullRoom` (looks for news when a finger pulls a list down, and the strip of polar sky behind it), `Haptics`
- **Window:** `WindowFrame`, `WindowColumn`, `WindowRow`, `WindowSpace`

## What floats, and the lights

A style of our own between the systems: blurred, calm, a hairline and a soft shadow. No refraction and no gloss, so it is not a copy of the glass of one system. The tokens are the groups `edge`, `aurora` and `over`.

| Part | Rule |
|---|---|
| Height | What floats at the top has one height, `AppFloat.heightOf`, round or long: the way back, the title, the count of pins, the search in a chat, and the buttons above the list. It is 44, and grows with the text because a title has two lines. The buttons above the list have no words and stop at 64, or very large text would leave no room for the name. A sign grows with its circle |
| Title of a chat | The picture has no edge of its own around it: it is as high as the pill and is its round end, a whole circle as large as the one of the way back beside it, on one centre line. After it a quarter of its size stays free, after the words 20. The mark of a service stays within the height of the pill, a little further out. In the dark the hairline of the pill goes on above the picture, or a black one would have no edge; in the light the shadow is edge enough. In very large text on a small screen the picture goes before the name or a warning is cut. From right to left it closes the right end |
| Signs in circles | Stand by their weight and not by their outline: the arrow back 0.9 of 24 further out. `optical` in `icons.json` has the list. Beside words they stay where they are; from right to left it is mirrored |
| Below | Nothing fades. The list goes on to the edge of the screen and passes behind the search or the field. In a chat with lanes the messages end above the bends, because the lines need clear ground |
| Above | One layer behind the fixed elements blurs what passes (`blur`) and covers it with the ground (`veil`). It ends 10 below the lowest fixed element, whatever its real height is, with a **hard edge** (the maintainer, 2027-01-02): no fade and no line, so with nothing behind it nobody sees it. Content begins 24 below that, and a row that gets the keyboard or a screen reader comes out down to there. What is hidden behind the fixed elements takes no press. **In a conversation** own bubbles are strong, and the plain ones as strong as anything can be, black on white and white on black: there the layer blurs less (`bubble-blur`), so that nothing of them spreads beside them, and covers more (`bubble-veil`). Nothing of a bubble is left as a bar or a glow |
| Glass | Of what lies behind, a fifth shows (`shine`), blurred and more colourful, on the ground of the mode. So words on it keep 4.5 above a white picture as above a black one. On the layer it needs no blur of its own. A blur is the most expensive thing on the screen, more than all the rows together: one for the layer, one for the field below, never two on each other, and all in one `BackdropGroup` |
| Dialogs and sheets | Their buttons stand still below the content and do not float. There the short fade into their ground stays |
| Less transparency, more contrast | Solid, with a line below the layer, and no lights |

**The northern lights** are off. The list is read all day, and its ground is plain (wish of the maintainer, 2027-01-01). Whoever wants them switches them on in the settings; then they stand below the list of chats, on a phone and in the pane of a computer, and nowhere else: inside a chat, a dialog or a warning reading stays calm. Only the message that somebody went to has them around it for a moment, see "Going to a message", and a finger that pulls the list down uncovers them, whatever is set, see "Pulling down the list": that is no ground to read on, and it is there only while somebody asks for news. The empty pane beside the list is the landscape, which has a sky of its own.

- Two curtains, 0.27 in dark and 0.50 in light at their strongest. They wander so slowly that nobody sees them move, only that they have.
- **They cost almost nothing.** They are drawn ten times a second, not with every frame. They stop while the app is not in front, while a chat covers the list, below a dialog, and in the low power mode. 30 seconds after the last touch they settle and no frame is drawn; the next touch wakes them. With reduced motion they stand still.
- Quiet and green words on them have colours of their own (`over`), so that everything keeps 4.5 at their brightest moment. A test goes through all moments.

**Green means new** (`news`), everywhere the same: the number in the list and at the chats at the top, the time of such a chat, the line "New messages", the button that leads down to them, and a voice message that was not heard. Red stays for what is alarming or running, such as a recording (`alert`). Green never stands alone: there is a number, a point, or words.

- A chat with something new has a bolder name, its text in the full colour, a green time and the number. One that was marked by hand has a disc as large as the number, with a point in it. No row changes its height by it.
- In a silent chat the number and the time stay grey.
- Tabs of lanes keep the colour of their lane for the count: there it says which one.

**The head of the list:** the head of the fox, 36 high, the name of the app, then lock, new chat and the own picture. In little room the fox gives way first, then the name gets smaller; it is never cut. A screen reader and the Tab key go through the head first, then through the chats; on a phone the search comes last, as it stands there. Notes about the connection or the keys stand 10 below the head. There is no button for light and dark: the app follows the system, and the command is in the palette, in the menu bar of the Mac and has keys.

## Conversation

- **Between two messages stands nothing but a gap:** 1 within a block of one person, whatever the density, 8 between people, 16 above a day. A block ends after five minutes, at midnight, where a thread changes, and where something has to be explained. A block is one shape with thin gaps, and only its outer corners are round. At the side where all its bubbles begin, the corners that face each other are small (`xs`). At the free side a bubble that reaches beyond its neighbour is the outside of the shape there: that corner is as round as the step is wide, from `xs` up to `xl`, while the shorter one keeps its small corner, and so do equally wide ones. The widths count as they are laid out, so an edit or a picture changes both corners in the same frame, and everything that has the shape of the bubble has the same corners. The first bubble points to its writer with a small corner at the top of that side; the lower corner of the last one is round. A reaction changes neither a corner nor the gap. Beside a sticker, which has no bubble, a corner is round. Everything else is in the bubble, beside it, or below it as a reason; the table "What a message says, and where" has each fact.
- **Own bubbles** have the northern lights as their ground (`own`): violet at the top of the screen, then blue, teal and green at its bottom, as if every bubble were a window to the same lights. So a bubble alone is almost of one colour, and the colour changes only as somebody scrolls. Words on it are white in both modes, and every pair keeps 4.5, quiet words and quotes too. With reduced motion all of them have the one blue. In the settings, under "Your bubbles", one can take green, indigo, or black and white as before. What others write stays grey, so that it is always seen whose side it is.
- **Time and state** stand at every bubble, small, at the end of its last line, and on a line of their own only if that line is full. The text never changes its lines for them. What is said about a message stands before its time, so the time is always the end of the bubble and never moves, whatever comes or goes.
- **An own message has one sign at most:** a clock until the server has it, then one quiet check mark, or the sign of a warning. Where somebody has read up to, their small picture takes the place of the check mark (`Readers`). Further up there is no sign at all: everything above the picture was read, and once somebody has answered, the conversation has gone on. So only the newest own messages can have a check mark. In a chat with threads each lane counts for itself. A clock and a warning win over any picture.
- **There are no two check marks.** That the service has a message too is said in its menu and to a screen reader; what did not get there says so in words. An own mail has no sign once it is out, because nobody hears whether a mail was read, and a check mark would look like "not yet".
- **Who has read up to where:** pictures of 16, growing with the text. In a group three at most, each lying on the one before and biting a gap out of it; of more the third place is a number, "+3". They also stand at messages of others there. In a chat with one person they stand only at own messages. All names show below a resting pointer, and a press opens the details; a finger has 44 there. A screen reader hears them with the message. In a conversation with one person the picture is the one at the top, whatever the service calls them.
- **Somebody who is here in several ways** can have read up to another place in each. Each way has its own picture then, with an edge of 1.5 in the colour of its service, and a hairline around it, because a bubble can have the same colour.
- **Nothing moves for a reader:** an own bubble keeps the place for them free before its time, one in a chat with one person and three in a group, which looks like a little more room between words and time. A bubble of somebody else gets wider at its free side, and the time stands on a line of its own from the beginning where that would not fit. So no line breaks anew and no row gets higher. A picture fades in as the one further up fades out (`base`); with reduced motion at once.
- On a picture without words the time stands on the picture, at the lower end, on a ground that keeps 4.5 on snow as well. A small one has it below. A sticker, which has no bubble, has it below as well.
- **The time of every single message** is beside it while a mouse is at it, at the head of its menu, and part of what a screen reader says.
- **The name** is the first line in the bubble, in groups only, on one line in the colour of the person. An ID follows only where two people have the same name or somebody calls themselves "You". It is quiet, and it is never cut at its end, which says whose it is: whoever takes a name also takes a similar ID. If it does not fit behind the name, it stands below it; of a very long one the middle is missing. Without a name the ID stands in its place.
- **The day** stands at the top as a small sign while the conversation is scrolled and its label is further up, a little below the hard edge, and goes `moment` later: whoever reads has nothing lying on the words. A screen reader finds the labels and not the sign.
- What goes out later is not in the timeline, because it has no time and place there yet. If it was sent, it stands where it arrived.
- Protection is mentioned only when something is wrong, in `warning` with a symbol and words.
- "Messages from the backup" stands once, as a quiet line, where such messages begin after others or at the beginning of the chat, and again only after a day without any. One that comes after others that are not from the backup and has no such line above it says it itself, before its time: otherwise nobody could tell it from those that people sent to this device. It is no warning. For each message its menu says it, and the details say what it means: it does not prove who wrote it.
- **Messages that cannot be read here** are no row of errors. Those that stand together, whoever wrote them and on whichever day, are one quiet line without a warning: how many, that they were written before this device was there, and "What helps". Those that came since have a line of their own with who wrote them and when the last one came, because somebody may be waiting for an answer, and what is new stands below "New messages". "What helps" opens why, and what can bring the keys: another device of the user. After the bridge has refused it says so, and that nobody should become its admin for this: an admin can act for everybody there, so the app never hands out that setting. When a key comes, the message stands there by itself. Lines that hold hundreds load older messages at most four times by themselves, then only by a press. The list shows the last message that can be read, with its own time. Only something new and unread says "Cannot be read here", and it counts.
- Somebody who reads older messages keeps their place when others arrive. At the bottom the view follows. A solid pill centered above the composer leads back and says how many are new.
- A chat counts as read when its newest message is on the screen and the app is in front. The badge in the list goes at once. Others are not told. A chat that was marked as unread by hand stays open and unread until somebody comes back to it or writes.
- A line stands above the first new message, and the chat opens there if the new ones do not fit on the screen. It goes when somebody writes.
- An answer shows its message small above its own text. A press goes there and loads older messages if it has to, and the message lights up. What is missing, deleted or unreadable is said in words.
- **Going to a message** is the same from an answer, a hit, a pin, a thread, a poll or a link: the bubble itself lifts by 3.5 %, at most 10 pixels, and northern lights run around it once in its own shape (`lit`): from the middle of the top, clockwise, with a bright head, in green, teal, blue, violet and pink (`aurora`, `ring-light` and `ring-dark`), which go there and back, so that no seam shows. A line stays 2 beside the bubble, with soft curtains of different height outside it that drift, then all of it fades. Nothing lies on the words. The curtains are a mesh of colours and not a blur, which a phone would feel. The lit message lies above its neighbours while that lasts, so none of them cuts the light. No bar across the width. A sticker has no bubble, so the light follows what is drawn. An album and a poll light up as a whole. Of a message higher than the screen the beginning is shown, 20 below what floats. The ring of the keyboard waits until the light is out. With reduced motion all of the ring is there at once, nothing moves, and it only fades.
- What a text answers or changes stands in a pill above the field. Arrow up in an empty field takes the last own message, Esc lets go, and the text from before comes back. The draft remembers all of it. If an answer takes the place of a changed text, "Undo" brings the change back until somebody types on. The list shows an unsent text as "Draft". If the message cannot be loaded, the pill says so and offers to try again or to go on without it; the text is never held back without a word.
- "Thread: Deposit" stands above the first message of a thread, in the colour of its lane, and above every block where no line of its own runs beside it: a single answer, or a lane that shares a place. Every message says it to a screen reader. A press goes to the first message.
- "Reply in thread" is in the menu of every message of the main lane and leads to the thread if there is one. "Reply" stays in the lane of the message that is answered.
- A thread is called after the beginning of its first message, or the oldest one that is here, and always with the word "Thread" outside of its tab: the words are somebody else's. Those of an ignored person name nothing. Where two begin with the same words, who began it and when is said as well, by the tooltip, in lists and to a screen reader. People read "thread" everywhere; "lane" is a word of this document and the code.
- An edited message says so before its time. A press shows every version. If a newer one is hidden, that is a warning.
- An own message is deleted at once and can be brought back for five seconds. Leaving the chat ends that time. The words say "will be deleted", because the server has not answered yet, and a refusal is said wherever the user is. For a message of somebody else a dialog asks first and says that the reason is not encrypted.
- What waits is said about what waits: a message, a reaction, an edit or a deletion each in its own words. A change that waits is dimmed or has a clock. One that failed stands below the message with "Send again" and "Leave it".
- **An own reaction** has the ground of own bubbles and its number in their letters; those of others stand on the grey of a card. So one sees at a glance that one has reacted, and a press takes it back. What the user did in the app of a service on their phone is their own too.
- **Reactions** hang at the lower edge, 11 of them below it, which is half. The bubble is 4 higher for them, and in large text by as much as they grow, so that they stay clear of the last line and of the next message. Within a block they lie on the edge of the next bubble too, and the gap between both stays 1.
- If a message further up changes its height, by an edit, a reaction or a refusal, what somebody reads keeps its place.
- **Who is writing** is a bubble that opens below the newest message with a spring (`pop`), at the side of others. In it hangs the orb: a ball of night in which three northern lights go round each other, with a glow that breathes. With one person it has no words; in a group the name stands beside it, with somebody joined the service. The messages make room, for whoever reads further up nothing moves, and the title says nothing of it. It closes as softly when the message is there. Only the orb moves, without blur, and only while somebody writes. With reduced motion it is there at once and still. A screen reader hears who it is.
- Somebody who left a chat or was put out of it can read on, with the reason, until they close it. Whoever may not write is told so in place of the field.
- Where they are only a line, a poll, a sticker and a place say first what they are, then the words of the sender: "Poll: Lunch?". Until such a kind can be used here its line promises nothing.
- The coordinates of a place stand only in the conversation, before the name its sender gave it. The list, quotes, pins, notices and the search say "Place" or "Location".
- A place is a card with coordinates and no map, because loading one would tell somebody else. What the sender calls it stands below and never hides the numbers. "Location" ("Standort") is only where somebody says they are themselves, "Place" ("Ort") is any other. This holds everywhere: on the card, in the list, for screen readers, and for what is sent by typing. A place that does not say which it is counts as "Place". An area has two decimals, so that it does not look more exact than it is.
- "Open in maps" has the arrow out of a box. A dialog names the map and the whole address first. For the keyboard it is in the menu of the message, as the card is no stop of its own.
- **Sending a place** is one field for coordinates in any usual way of writing, then the question how exactly. Both answers show the numbers that would leave, and neither is chosen before. Enter leads on and never sends. The clip and the menu say "Place", because it does not say that somebody is there. What can be read in two ways is not guessed: a sentence says how to write it, once somebody pauses.
- A sticker is a picture without a bubble, at most 160 px wide and high and never larger than it is. Its room comes from what the message says, so nothing moves when it arrives. Its name is read aloud and shown in the list, but not beside it. What has to be said stands below it as with every message; a quote above it has its own quiet ground.
- It plays three times, or for 16 seconds, and then rests with a small round sign for playing. That sits on the outline of the drawn figure, at the top and the end, in the colours of text and ground turned around with a thin ring, so it belongs to the sticker and shows on every ground. A press plays or stops it. It stands still while nobody can see it, and at most four play at once; the others wait, and a press plays one at once. With reduced motion it plays only when asked, once. No picture that moves flashes more than three times a second: its frames stay longer then.
- A sticker that does not load by itself, or cannot be shown, is a narrow note with its name, the reason and what can be done.
- **Forwarding one** asks for the chat first and shows sticker, name and chat again before anything leaves. It says only that the sender is not added, and not that nobody could recognise the picture. Enter leads on and never sends. A chat that is not encrypted says so in the list and again above the button.
- **A poll** stands in its bubble: the question, how many answers one may choose, then the answers. Each has its number and share at the end and a bar below it. The room for the bar is always there. Beside the numbers a long answer can need a line more; whoever reads further up keeps their place all the same.
- The result shows after the own vote, after the end, or after "Show result", also in the menu, because numbers that come first lead people. The own choice is a dot in a ring, or in a square where several can be chosen. Every answer has its ring as long as one can vote. After the end, and for whoever may not vote here, only the own choice has one: an empty ring is something to press. What has won is bold and has a check mark. Nothing has won while a vote can still be missing.
- **Voting is one press on an answer,** and another one takes it back; there is no button to send. A vote on its way is a paler dot, and "Sending your vote" stands in place of the number, so that the card keeps its height. One that was refused is said below the poll with "Send again" and "Leave it". When as many answers are chosen as the poll allows, one more press says so and changes nothing. Two quick presses are two choices and no reaction.
- By keyboard a poll is one stop like every message. The arrows down and up go through its answers, the space bar or Enter chooses, and up from the first answer leads back to the message. Its menu names this way.
- "Show votes" on the line of the number opens who voted for what, by name below each answer. It is there as soon as the result is, and never before.
- **The form of a poll** begins with a question and two answers. Enter leads from field to field and makes the next answer; it never sends. What is missing is said at its field once somebody presses "Start poll"; the keyboard goes there, and the words are in view also with large letters. Two equal answers are named when their field is left. Closing the form keeps what is in it and says so; only "Discard" throws it away, with "Undo". The clip then offers "Continue poll".
- **Ending a poll** and changing one are in its menu. "Change poll" is there for the author as long as the poll is open, and only a press says that somebody has voted: a menu that comes and goes would tell it for a hidden poll. Ending asks once and names no "Undo", because there is none.
- A poll that hides its result says when it appears and nothing else: not how many have voted, nor that anybody has. This holds for screen readers and the list too.
- **What is uncertain about a result is one short line below it**, the only one with the sign of a warning, and "Details" on the same line opens all of it. First comes what can still change the result: votes that may be missing or cannot be read. Then an end that is not confirmed, a change that came too late, and votes that are not confirmed or were not encrypted. What merely follows from the rules, such as late votes and ignored people, is no warning; it is behind "Details" alone. Why the own vote does not count is always there at once, in words and without a sign. While votes are still asked for, it says "At least".
- An author can change a poll until somebody has voted. A later change is not shown, and the poll says so; one that hides its result says it only after its end, or it would tell that somebody has voted. A correction before the first vote is seen at once, in the list, in pins and in the search as well.
- **A call at a service** is a quiet line between the bubbles, as nobody has written it: "Missed call · 14:05", in groups with who it was before that. For a minute one that comes in says "answer in WhatsApp", because nobody can take it here. A press opens the details, with the words of the bridge. The list and notices say "Call" or "Missed call", and it counts as news.
- The end of a poll is a quiet line and no news. Until the server has it the poll says that it is waiting to end, and takes no more votes here. A press on it goes to the poll. If it is not from somebody who may end the poll, it says that it is not confirmed and does not repeat the question.
- Two people with the same name are shown with what tells them apart: people of a service with the end of their ID, "Lena ·1234", anybody else with their Matrix ID. One that nobody can read is cut to its end and the server, "@…1234:example.org".
- A link is underlined. A click shows the server and the whole address first; only a second one opens it. A Matrix link stays in the app, see below. The menu of a message lists each of its links once, so that a keyboard gets to all of them.
- **A formatted message** (Markdown, as assistants and other apps send it) is drawn with headings, bold, italic and struck words, lists, quotes, code, tables and lines. Everything has the colour of the bubble, and the grounds and lines are a trace of it, so it fits every bubble and nobody can imitate the app. Code and tables keep their lines and are reached sideways; a small button copies the code. In the list, in a quote and for a screen reader stand the words without the signs. "Copy text" gives what was typed. A link asks before it opens, as everywhere, and says so if its words name another place. Nothing is ever loaded.
- **A link preview is the word of the sender.** It is one quiet card below the text, in the bubble of the message. The line with the site comes first, in the strongest colour, and is made from the link itself; title, description and picture come from the sender and stand below it. A long site is cut at its front, between two names, so that its owner stays in sight. The card has no colours or logos of the site. It opens through the same question as the link.
- One message shows one preview, of its first link that has one. A wide picture stands above the words, any other small beside them. Its room is there before it comes and stays if it fails, so nothing jumps; where pictures do not come by themselves there is no room and no button for it. An animated one stands still.
- For a screen reader the message stays one part: after its text "The sender's preview of" and the site, and an action that opens the link.
- "Link previews" in the account has two switches, for encrypted chats (off at first) and for all others (on). They work at once. A device at work has none.
- What can be done with a message is in its menu: right click, long press, or Enter or the space bar on the focused message.
- **The way to the newest message** is a round button at the end side, on one line with the round button of the field below it, so that both are one column. What has arrived stands in it in words, and it grows from there towards the middle. It goes along with the field and the keyboard.
- A toast at the bottom lifts the newest messages by its height, so that it lies on none of them. Whoever reads further up is not moved.
- The title, the count of pins and the way back float on the layer that blurs the messages below them, see "What floats, and the lights".
- **Somebody who cannot read along** is told once in two lines, a number and the first two names: "3 people cannot read along yet", "Anna, Ben and 1 more". Whoever reads along on one of their devices is not in that number. If nobody of them has a device, it says just that: people at another service have none, and yet they get the messages. "Got it" and "Show" stand in one row. Afterwards it is one line. That people have no device at all is told in full once for all chats.
- "Show" is a list and no text: one sentence that is true of everybody, then the people in groups by reason. Only the text of a group says what is closed for them, in the words for one or for several. A row has only what can really be done: "Ask" where a private chat is there in which they can read it, and it puts the words into that field and sends nothing. For all others there is a text to copy, because they could not read it here. IDs come only after a press, under "Technical", or where two have the same name.
- A changed identity is none of this. It stops sending, stands first with the name, and is never part of a number.
- **An own message that did not arrive says so below it**, and has no check mark, in `warning` with a symbol: "Did not reach WhatsApp", "Did not arrive" while the bridge is not confirmed, "Nobody else can read this" without one, "The change did not arrive" if only the newest words are missing. Each such message says it itself. The list begins with "Did not arrive". "Send again" is at the message as soon as it would arrive.
- **What the service has made of a message** stands at the message too, as far as its bridge says so, and never as a message of a bot. That the service has it is said in the menu only, see "Time and state". "Is being passed on to WhatsApp …" with a clock, while the bridge itself tries again and for two minutes at most. "Not sent to WhatsApp" in `warning`, with "Send again" and "Why?". "Perhaps not sent to WhatsApp" where nobody answered: there only "Why?", which says to look there first, before it offers to send again.
  - "Why?" is one short text: the reason in our words and what helps. What is not known is not guessed: "WhatsApp did not take it." The words of the bridge stand last, under "Technical". "Send again" is not there where the same would be refused again, and while the bridge gets no keys the way leads to "What to do" instead.
  - From two such messages on, one line above the field counts those that can go now, and sends them in their order.
  - A change that was refused is said like one that failed, "The change is not at WhatsApp", with "Leave it", which brings the former words back. A deletion that was refused says "Still there at WhatsApp".
  - What this device knows itself about the keys always comes first.
- **What came through the bridge of a chat** has nothing below it, like a confirmed message, and does not cut a block in two. Only its details speak: "It came through your connection to WhatsApp. It is encrypted up to there, and the connection can read it." The words "confirmed" and "end-to-end" and the shield are never used for it. What the user wrote on their phone stands on their side, with "Written in WhatsApp" in the details. An own message that was changed there says "changed in WhatsApp" where others say "edited", and its first version stays in the details.
- **A bridge that does not identify itself** is said once, in the title of the chat, in `warning` with the warning sign: "Unconfirmed senders". The important word comes first, because large text cuts the end. The open lock stays for a chat without encryption alone. If something else is wrong with a message, it still says so itself.
- **If nothing arrives,** the line above the field says it before anything is written. The whole notice comes once for all bridges together, not for each: two lines, without the word bridge. "Got it" makes it one line, in every chat and for good; only a bridge that has been in order in between is explained anew. It names the way out and no person: "What to do" has a message to copy for whoever runs the server, the setting itself, and last the comparison by hand. IDs stand only on the page where a key is compared. When all is well again, everything goes without a word.
- **What a service does not take** is not offered, or it is said beside it what happens instead. No grey buttons, no dialogs, no lessons; the service is named, never the bridge.
  - "Edit" goes when the time for it is over, from the menu, the arrow key and the palette alike. Whoever is writing the change by then keeps every word: "Can no longer be changed" stands above the field, with the reason and "Make it a new message". The same way leads on from a change that waited too long and failed. Deleting is always there; if it comes too late for the service, the toast says "At WhatsApp it stays".
  - A poll goes as a text where there are none, and the form says so in place of its choices. Where there are polls, the form has only the choices that the service has. A place goes as a link to a map, a sticker as a picture, and words that would be lost below a picture go as a message of their own. Each is one quiet sentence where it is prepared, in the forms above the fields, so that it is seen before anything is sent. If a picture turns out to be too large only once it is prepared, the first press shows the sentence and the second one sends.
  - A file that is too large says the limit in its row before it is sent. One that only the size or the kind keeps from being a picture or a film goes as a file, and the sentence says it. A voice message says ten seconds before the limit what becomes of a longer one.
  - The six symbols and the picker show only what is taken. Somebody there can have used another one: a press on it says so in a toast.
  - From 100 characters before the end of a text a quiet line counts down; beyond it the line says how many are too many, and the text waits.
  - If an ability goes while somebody writes, the answer, the change, the poll and the text stay and say what holds now. When it comes back, so does the way.
  - In an ordinary chat none of this exists.
- Below 760 px the list and the conversation take turns, and the search moves to the bottom. Both keep their place when the window changes between the two.

The draft shows call buttons in the header. Version 1.0 leaves them out; they return with calls.

### What a message says, and where

Nothing was taken away when the conversation became calmer. `app/test/facts_test.dart` holds this table against what the code can say: each text of a message has its row, and each row is shown by a test.

| Fact | In the conversation | In full |
|---|---|---|
| Time | End of the last line of every bubble | Menu, screen reader; the day in the menu |
| Day | Label above its first message, then the sign at the top | Menu, details |
| Silence | In the label, where lanes are | |
| New messages | Line above the first one | |
| Writer | First line of the first bubble in a group: name, colour; a press opens their page | Details, screen reader with every message |
| ID of the writer | Behind the name if two have the same one | Details |
| Thread | Line beside the message, words where it begins or has no line | Screen reader with every message |
| Beginning and end of a thread | The lanes | Screen reader |
| Waiting to be sent | Clock before the time, paler bubble; how far a picture or file is in words | Menu, screen reader |
| Sent | One check mark before the time, only at the newest own messages that nobody has read or answered | Menu |
| At the service | | Menu, screen reader |
| Read by | Small pictures before the time, in place of the check mark | Mouse or press, details, screen reader |
| Not sent, and why | Sign of a warning before the time, words and buttons below | Menu, screen reader |
| Not arrived | The same | Screen reader |
| Not taken by the service | The same | "Why?", menu, screen reader |
| Edited | Before the time. An own message that was changed at a service says where: "changed in WhatsApp" | Details with all versions |
| Edit waits | In place of "edited" | Screen reader |
| A change was refused | Words and buttons below | |
| Deleted | In place of the words; "Being deleted" with a clock in place of the time | Screen reader |
| Cannot be read here | One quiet line for all that stand together, with their number, "Written before this device was there" or who wrote them and when, and "What helps". One alone says it in place of its words | The dialog behind "What helps"; the list |
| Not encrypted, sender not confirmed, newer version hidden | Words with the sign of a warning below | Details, screen reader |
| Came without encryption | On the picture or in the row of the file, for a sticker below | Screen reader |
| From the backup | One quiet line where it begins; before the time of one that comes later among others | Menu, details; screen reader for those that say it themselves |
| Answered message | Quote above the words | Press leads there |
| Link preview | Card below the words | Screen reader |
| Reactions | At the lower edge, eight at most and "+3" | Mouse, long press, details |
| Reaction waits | Paler | Screen reader |
| Pinned, scheduled | Never at the message: the count beside the title, the line above the field | Their own lists |

## Around the field

- **The field says where a text goes, at every moment:** by the filled tab, by its own words ("Message in the conversation", "Reply in the thread: Deposit") and by the name and colour of the arrow. The recorder, the preview of files and the dialog for a place name the lane as well. A chat without lanes shows none of it.
- **Only the user changes where the text goes.** No message, notice, jump or failure does. If the first message of a thread is taken back before anybody got it, there is no such thread. A field that holds something stays there and sends nothing until somebody chooses "Write to the conversation"; only an empty one goes back by itself, and says so. What is prepared for a moment, such as a recording or a picture, goes to the lane that was chosen when Send was pressed.
- There is one text for each chat, and it moves along when another tab is chosen. What it answers goes only if it stands in that lane too. An edit ends, and "Undo" brings it back.
- If nothing can be sent into threads any more, the text stays where it is and nothing is sent until somebody chooses "Answer in the conversation".

- From the bottom up: the field, the tabs of the lanes if there are any, and **at most one bar**. A panel, such as the one for stickers, takes the place of the keyboard on a phone and stands above everything here on a desktop.
- What is more urgent or more fleeting comes first. Within one rank the older bar stays, so that nothing pushes away what somebody reads.

| | Bar | Why here |
|---|---|---|
| 1 | Nothing can be sent: a new identity, a text that is too long for the service, a change that comes too late. Or an answer accepts a request at a service | Somebody has to decide first, and only this says why the arrow is grey, or what the first word does |
| 2 | The recording ends soon | The only one that runs out by itself, after a minute at most. The recording itself counts down as well, for when this has to wait |
| 3 | Something was not sent | A text nobody may believe to be out |
| 4 | What the text answers or changes | It rules what the field does |
| 5 | A preview of what the text brings along | It goes out with the text |
| 6 | A voice message that is not sent yet, or one that has reached its end | It was begun, and it waits without harm |
| 7 | The service has signed the user out | Nothing goes out or comes in, and one press leads to signing in again. The words above the chats say the same, so it is one quiet line without a warning |
| 8 | What is written here does not arrive, or is near the limit of its service | Whoever writes has to know it before, and nothing can be done about it here. What somebody has begun still comes first; the button beside it then carries the sign of a warning |
| 9 | Another version of the draft | Somebody has to choose between the two, but whenever they like. So it comes before what only waits |
| 10 | Who cannot read along, and who is ignored | Good to know, and stays true |
| 11 | What goes out later | Goes on by itself |

- If others wait behind it, the bar ends with a button such as "+2", and a screen reader and the tooltip say what they are about. If something among them was not sent or stops sending, the button carries the sign of a warning. A press or `Alt+Shift+H` (`Command+Option+Shift+H` on a Mac) shows all, one above the other. The first stays at the field and does not move, nor does the button, which then shows an arrow down. Only if no other could be seen beside it, the first becomes one line.
- The button is as narrow as a finger allows and always at the end of the first bar, whatever that is: the words need the width.
- **"Not sent" is said in these words**, never only by a reason. "Answer not sent" and "Change not saved" name what waits behind, so Esc lets go of exactly that. The bar belongs to its text: it goes when the text is deleted, comes back with the chat, and has "Try again". A reaction or a pin that failed is no text; it is a toast. After a lock nobody knows about the failure any more, only the draft is there.
- What somebody has just begun is never hidden from them. If an answer, a preview or a kept recording lands behind something else, all bars open and show it, however little room there is. The same happens when a bar with the keyboard in it, or a recording that is being heard, would be pushed behind another.
- While a warning stops sending, the answer keeps its place in the draft and comes back. Nothing behind another bar is dropped by a key, unless that bar names it.
- **Esc lets go of one thing at a time:** a menu or dialog, the panel, the open bars, the preview, the answer or edit, the search, the single lane. The step back of a phone closes the open bars in the same way. In a recording Esc still discards, except that with all bars open it closes them first.
- At least 40 % of the height between the header and the keyboard belongs to the messages. If a bar does not fit, it becomes one line, and a press on that line leads to all of it. A bar is measured before that is decided. The line says the one thing that matters: "Sending is blocked", "Not sent". A warning is as dark as the text on it. A recording gives up its waveform first, and never that it is not sent. The open bars scroll, and so does a long text; the first bar stays, and a cut one is seen by half, never as an empty edge. Only where there is less room than one line for the field and one for a bar, and the words of another while all are open, do the messages give way.
- Bars grow up from the field in `base` with 14 px of rise. What takes the place of another bar is there at once, so there is never nothing in between. The field, its text and the keyboard never move. The end of the chat goes along, and whoever reads further up is not moved by a pixel. With reduced motion everything is in its place at once.
- **The other version of a draft** shows its first two lines with "Swap" and "Delete". Swapping twice changes nothing. It goes only when somebody decides: not after a time, not by sending, not by a lock. Only a text that is the same as the one just sent goes with it. With an empty field the button says "Put in the field". Delete first shows all of the text, because it cannot be undone. A field in which somebody types never changes by itself.
- **Outside this order:** what plays elsewhere. It is not about this field and often not about this chat, so it stays at the list, or under the title on a phone, where it counts as part of the header. The bar of a single lane is at the header too. A recording that runs is no bar, it is the field itself. Where nobody can write, a sentence takes the place of the field.

## Sending later

- **Two presses, never one.** The first chooses a moment, the second is a button that says all of it: "Schedule for tomorrow, 09:00". Nothing is chosen beforehand, Enter in the field for the time leads on and never schedules, and the second half of a double press counts for nothing. A plain press on the arrow and Enter send at once, as ever.
- The way there is a long press or the other button of the mouse on the arrow, the clip, a command and an action for screen readers. Without a text in the field it says what is missing. While a message is changed there is no such way. Files have "Send later" beside "Send", where they are shown once more, and a recording has the same ways as a text.
- Several files are several messages. If not all fit into the minute, the dialog names the next one with room for all, and with more than a minute takes, when the last one goes.
- At most three moments are offered, each with its date, and one that is over goes while somebody looks at it, together with the choice. After midnight the words change and the moment stays. "Another time" is the field of the next section.
- What the server does with it, and what it knows, is one press away. What matters now stands in the dialog itself: that the chat is not encrypted, that the clock of the device is wrong, that there is no connection.
- Afterwards a toast says when, with "Undo". The text comes back behind what was typed meanwhile, and as an answer in its thread if nothing was. Cancelling later does the same without a question; only what cannot come back into the field asks first. With a file the question also says that the server keeps its copy. "Undo" shows files again as they were chosen, and puts a recording back above the field. The text is stored in the field before the server is asked, so no end of the program can lose it. Until the server has answered, the text stays there: a press on the arrow waits for it, also with a recording, and if nobody knows, the first press says that the message can still go out and the second one sends. New words for a waiting message stay until they are saved, also after a lock; if the message has gone meanwhile, they are in the field. If a message is being changed there, the text waits behind that, and the toast says so.
- **One quiet line above the field** says when the next one goes and how many wait. Above the tabs of lanes it takes the whole width, so that their bends run behind it and none seems to come out of its side. While the server has not confirmed that one is taken back, the line says that instead, also after a restart. It opens the list, where what needs somebody comes first, then this chat, then the others. If something is wrong, a second line says it in `warning`, before the answer that the text is for; Esc then keeps that answer.
- Behind each one stands all of it with what can be done now. What cannot be done is not there. In the last two minutes it can only be sent or taken back.
- **Every state has its own sentence, and none says more than is known:** not confirmed yet, on its way, not confirmed, not sent and why, sent too early. If the server never said what became of it, the sentence is that nobody knows, with the advice to look into the chat first. One that is gone asks calmly whether it was cancelled, changed or sent elsewhere. Every word about time goes by the clock of the server.
- What failed is put away by hand. Its text can still be had for the field, but is never put there unasked.
- Who came later, left, has a new device or a new identity is named on the page of the message, with "Update it". Nothing is updated by itself.
- After a journey both times stand there: the one that was chosen, and the one here.
- **Where the server cannot do it, no screen speaks of it,** nor does the menu bar, the palette or the list of shortcuts. Only "Technical" in the details of a chat says so.

## Day and time

- One month to choose the day from, and the time below it as text: nobody turns a wheel. "9", "9:30", "21.15", "0930", "9 Uhr 30" and "9 pm" are all understood. The text is put into the usual form once somebody is done with it, never while they type. What is typed takes the place of what was there.
- The month always has six weeks and a name on one line, so the arrows and the days stay under the finger. Today has a point below its number, the chosen day a filled circle and bold digits. What is too early or too late is pale and cannot be chosen, and the arrows end with the last possible month. Why it ends there always stands below the days.
- All days are one stop for the Tab key. The arrow keys, Page Up and Page Down, Home and End move and choose at once; the arrows follow the direction of reading. A screen reader hears the weekday, the date, "today" and "not possible".
- The language and the system decide between 12 and 24 hours, the region about the first day of the week. With 12 hours "AM" and "PM" stand beside the field and hold for what does not say it itself.
- Below the field stands quietly what it takes, also while it is empty. A warning takes that place half a second after the last key and says what is possible. The room for the longest of these sentences is always kept, so none of them moves the days. On a phone it stays above the keyboard. After Enter the keyboard stays in a field that is refused. If the reason lies below the edge of a small screen, it comes into view, also after a press on a day. A screen reader hears a warning once for each reason, although the time it names moves on every minute.
- When the clocks change, a time that is missing becomes the one after the change, and of two equal ones the first counts. Both are said in a sentence, with the day if the new time lies on the next one, as in Greenland. The time that was meant comes back with the next day that has it.
- A time that passes while somebody hesitates is refused at once. No other day or time is ever chosen for them. If the device comes to another zone, a moment that was set before stays and shows its time there, and a typed time means the new zone.

## Pictures and files

- The room of a picture comes from the size its message names, before anything is loaded, so nothing moves later: at most 380 high, never larger than the picture, at least large enough for a finger. Until it is there its colours fill the room, then it fades in once. What is long or wide is cut in the chat and says "Long" or "Wide".
- Pictures that somebody sent one after the other are one bubble: rows of one to three that fill the width, in the order of reading, up to ten. Each has its own menu, name and answer; the caption and the time belong to all.
- **A video always has its place as a picture,** with a play sign and its length, and never a row with a file name. If its sender gave no preview, the app takes the first picture out of the file: only in sight, one after the other, up to 20 MB, and not where pictures wait for a press. Until then, and for one without a picture, the place stays calm. In an album the length stands at the upper end of its tile, because the time stands at the lower one.
- A file is a quiet row: a symbol for its kind, the name and the size. A long name is shortened in the middle, because its end says what it is.
- Loading and sending show a ring with a cross in it, and a percentage in words where it lasts. A ring that would show only for a moment does not appear.
- Every problem is one sentence on a calm ground with a way on, such as "Try again", and the way does at once what it says. On a small picture it is a symbol, and the sentence is read out and shows in large. What cannot end differently is not offered again: a picture that was too large has "Send smaller", which leads back into the preview.
- What came unencrypted in an encrypted chat says so on the picture itself and in large; a press on it explains what that means. Where a stranger wrote, a picture waits behind "Load" with its size.
- Symbols and words on a picture stand on `mediaOverlay`, so that they can be read on any picture.
- An animated picture plays three times in the chat, then rests with the word "Animated". In large it goes on and the space bar stops it. With reduced motion it never starts by itself.
- **In large** a picture grows out of its place and goes back into it; if the place is gone, it fades. The ground is the colour of the window, so that opening it is not a change of world. Two fingers, the wheel, a double click and the keys zoom towards the point that is meant. A swipe to the side or an arrow key leads through all pictures of the chat, a swipe up or down puts it away. A long page begins at its top, wide enough to be read. A tap hides the controls. If only the preview is there, that is said at the lower edge and covers nothing. A finger that begins on something in the middle still turns the page, and an arrow key goes on at the edge of a zoomed picture. The lock removes it like everything else.
- **Before sending** everything chosen, pasted, dropped or given by a keyboard is shown once more, with the message it answers, a caption, the order and the size "Small", "Normal" or "Original". The caption, what goes out unchanged with what it can tell, and every reason against sending stay above the button, however many files there are; what was left out stands above them. What the server does not take is said there too, before anything is loaded up, for pictures once they are prepared and with a smaller size to choose. Rows are dragged, or moved by the arrow. More can be added, pasted and dropped here. Closing stops everything that is not stored yet, and "Undo" brings the choice back for five seconds.
- While files hang over the window, the conversation is one large target that names the chat, or the preview if it is open. The window takes them only where something can be sent.
- Saving, sharing and opening elsewhere are the only ways out, each a choice of its own. A program is never opened, only saved, after a sentence about what it can do, also if it claims to be a picture. What claims to be a picture and is not recognised as one opens elsewhere only after a sentence. Where the system does not ask before a file is replaced, the app does. What was opened elsewhere is a copy, and that is said.
- An arrow out of a box means that something leaves the app. Two arrows that part mean that it opens large.

## Mail between the chats

- **One list.** A conversation by mail stands between the chats, by the time of its newest mail. The only sign is the mark for mail at the picture, where a service has its own. Its line has the subject first, then the first words. There is one conversation for each address or mailing list, never one for each subject.
- **Companies have their logo, people their letters.** A logo fills the circle of a picture, with a thin line around it because many are white to the edge. One with holes stands on a light ground, one that is light itself on a dark one. It has the mark for mail like the letters and fades in over them. It is the claim of a domain and no sign of trust: it changes no word and takes no warning away. There is none for the unclear senders, for addresses at providers of personal mail, for the user's own domain, where the names or the domain look like somebody else, where mails were looked at and none was confirmed, and for a list to which several people write. "Logos of senders" in the dialog for the mail accounts switches them off and says who learns what.
- **It looks like a chat and never claims to be one.** Below the name stands "Mail" with the address. Most mail is only read, so there is no field where the user has never answered, only "Answer", and not even that where the address says itself that nobody reads answers (`no-reply@`); the menu of a mail still has it. The field has a head on the same glass: one quiet line "Mail to lea@example.net", which shows all once somebody writes, with the whole address and the subject. If answers go to another house than the mail came from, it says so in `warning`.
- **An address that "Hide My Email" made** is shown as the one that most likely stands behind it, and the user's own hidden address counts as the user. The opened mail has the real ones.
- **A company that writes from several addresses** has a lane for each, in the look of the section "Lanes". With one address there is nothing of it, not even an empty edge.
  - Its first lane is the address with the most of the newest 30 mails. That and the columns are decided when the conversation is opened and stay as long as it is, whoever writes meanwhile.
  - An address gets its lane with its second mail. Before, the mail stands in the first lane.
  - A tab is called by the name of its sender if no other lane has the same one, else by what the address is for ("Newsletter", "Security", "Notifications"), else by the address. The whole address is in its menu and for screen readers.
  - Nothing is written there by itself, so no tab is filled and every line is equally wide until there is a field. A press shows only this lane, and another one all again; a field writes to it then. The menu also marks the lane as read and unsubscribes from it.
  - Without a field the tabs stand alone at the bottom, with "Answer" at their end; on a phone that is only its symbol.
  - Three places on a phone and four on a desktop, and if there are more lanes the last place is for all that are left, never "+1". So a card keeps at least 230 of 360.
  - Other than threads they never end or rest. They branch off at the mail of the first lane before their own first one. Until the conversation is loaded to its beginning, the lines run up to its oldest mail.
- **From where a mail came** is never in doubt (`AppMailOrigin`). In a conversation with several addresses the address stands above the first bubble of each block, where a group has the name of the sender: in `caption`, in the colour of its lane, the domain in bold. A block ends with the address, the day, an own mail, or what is known about the sender.
  - It is made of the address and the verdict of the check alone, never of a name that the sender or the app has chosen.
  - It is cut before the @ only. A domain that is wider than the line goes on below.
  - Plain is only what the check has confirmed. Everything else has a sign beside it: "Sender not confirmed" in words, and only the sign where nobody has looked yet, as with old mails. A press says why.
  - A domain in other letters than ours is shown in them only if it is confirmed, otherwise as networks write it (`xn--`).
  - "via letters.example.com" names who has signed a mail for somebody else, if the provider of the user has confirmed that signature. Of a mail through "Hide My Email" the line always has the address that the relay names and "via icloud.com", with the same signs; only of a false one the address that stands in the mail.
  - With one address the title has it. There a mail that is not confirmed says so below its bubble, short cards too.
- **Only the user changes what is answered.** At first it is the newest mail. From the first letter on, or after "Answer this mail", it stays that one, whatever arrives. "To all" is a button of its own and is never chosen beforehand. All of that is kept with the text, also over a start: the mail, the recipients, the own address, copies and files. If the mail has gone, its answers would go to somebody else, its sender is in doubt now or nobody knows what an old text was for, the text stays and the field says so in one sentence. "Send" waits until one press, which names the recipient, agrees. The same goes for an own address that is gone and for files that were lost with the lock.
- **A text belongs to one person.** A new mail that was begun for somebody never stands below another address: each has a place of its own. Texts move with their mail when conversations are joined or parted, and come back with "Undo".
- **A mail is a bubble** in our own letters, own ones on their side, at most 560 wide because a mail has longer texts than a message. The subject stands in bold at the top only where it is another one than before; "Re:" is no other one. On an own mail stand the colours that are made for its ground (`OnAccent`), on a plain one those of the other mode, so that links, tables and files are as clear as elsewhere.
- **Where the user has never answered, a mail is a short card:** the subject, at most four lines of its beginning and how many files it has. A press anywhere opens it. Most of it is long and was written for many, and nothing has to be loaded for the card. It has no links, so what has to be said about the sender stands below the card.
- **Long mails are folded** after 700 letters or 14 parts, and so is the quote at the end, with the line that introduces it and in any language. In its place the mail says what it answers, as a message in a chat does: the name and the beginning of that mail, and a press leads there. If that mail is not here, it shows the first quoted words, and a press unfolds the quote. "Show all" unfolds them in their place. A mail that is very long opens in the reading view instead.
- **What the app says stands below the bubble, never in it:** the sender is not confirmed, with "Why?"; that nobody has checked a sender yet is no news and stands only in the opened mail; text may be hidden; pictures wait in the web; who else got it. The same two voices as in the reading view.
- **Sending** gives a few seconds: "Goes out in a moment" with "Take back", which puts the words into the field again. "Not sent" says why and offers "Send again". "Perhaps sent" never goes out again by itself, and says first where to look.
- **Files** stand in the head of the field, each with its size and a way to remove it, before anything is sent. Pictures are cleaned as in a chat. What is taken back brings its files back too.
- **Archive and trash** work for one mail and for the whole conversation, by swipe, menu and keys. The toast says how many mails went, with "Undo". Nothing is ever deleted for good.
- **Folders** are a dialog and no second list beside the chats: first the folders, then the mails of one, then a mail, as pages that lie on one another. The way there is the row "Folders" in the account dialog, below that for mail, and the command "Mail folders". A look there changes nothing else: no mail comes between the chats by it. Those with a purpose come first, spam before all, then the user's own. With several accounts each has its address above its folders. A number stands only beside spam and own folders.
  - Where the server does not say which folder is for spam, a row "Folder for spam" lets the user choose one.
  - A row is that of a conversation, with a point for unread. In the folders for sent mails and drafts it says to whom.
  - **In spam** every name has its whole address below it. An opened mail says in one line what is different: nothing is loaded from the web, and nobody is offered it; each link shows where it leads, with a warning; nobody can unsubscribe or ask for the sender.
  - Below a mail in spam stand "Move to trash" and "Not spam", below one in the trash "Put back". Neither is the blue one: the app does not know which is right. Everything else is in the menu of a row. No swipe does any of it.
  - The field at the top finds mails in this folder only, as far as this device has them. Its hits look like those of the list.
  - What was done is said in the dialog, with "Undo".
- **Spam** in the menu of a mail and of a conversation moves what others wrote, and never an own mail.
- **Above the list** one quiet line (`NoticeLine`) says that there is a mail in spam from an address that the user knows: "In spam, from lea@example.net", with "Look" and a close sign at its end. It has the whole address and never a name, because anybody can write either, and says nothing about whether the mail is honest. There is one at most, and a closed one never comes back for the same mail.
- **Who checks senders** is one question for each account and never a dialog that comes by itself: one quiet line above the list, "Who should check senders?", with "Look" and a close sign that means "later" and holds for a week. It waits behind the line about spam, and never stands there while the first mails come. Its page names the server, says whether the name belongs to the provider, and what yes and no mean. "Yes" is the main button only if the name belongs to the provider. A no is never asked again for the same name. The page of the account shows what holds and is the way to change it, in both directions. Below it stands the switch for asking the domain of a sender when a mail arrives, with one sentence about what that domain can learn.
- **A signature** belongs to the account and is set on its page. It stands below the words of each mail and above the quote, is not shown while somebody writes, and goes again with a mail that is taken back.
- **Several addresses of one's own** are a page of the account, each with its name and signature. The page says that an answer goes out from the address the mail was sent to. Addresses of "Hide My Email" to which mails came stand below it as "Perhaps yours too", with the sentence that anybody can write an address into a mail, and only a press takes one. Who has a single address sees nothing of all this. Otherwise the head of the field has the line "From shop@example.org", which is pressed to choose another one, and a new mail begins with "From". If the server refuses an address, the mail says so, with "Take back".
- **Passing on a mail** is one press in its menu. It opens the page for a new mail with "Fwd:" before the subject, the text in a field of its own below the own words, with a line that says whose it is, and the files as rows that can be taken out. Signs such as `**` are never read in it. All of it can be changed, and nobody is chosen: the keyboard is in "To". What somebody has begun for a mail is there again with the next press on the same one, and never takes the place of another new mail. A mail that cannot be opened here says so in place of the fields. Once it is out, the mail that was passed on says "Forwarded" below its bubble.
- **Copies** have no field until somebody wants them: "Add copies" below "To" opens two, "Copy (Cc)" and "Blind copy (Bcc)", and each says below it who sees what stands in it. In the field for an answer the same words are in its head and open a small dialog, and then it says "Copy to …" and "Blind copy to …" there until it is sent. Several addresses have a comma between them, also in "To"; one that is none is named in the message at its field. An own mail that had blind copies says so below its bubble, and nowhere else.
- **Bold, italic, lists, quotes, links and code** are typed with the usual signs of Markdown, such as `**bold**` and `*italic*`. One quiet line below the text of a new mail names the first ones. There are no buttons for them and the field does not change while somebody types. The bubble shows the mail as others get it, while it can still be taken back, and then the signs are in the field again.
- With very large letters the small things at the end of a quiet line stand below its words.
- **Orders are cards, and only after a yes.** From three confirmed mails of one domain on that are alike, a notice stands below the newest of them: "See as cards" shows what it would be, "Not here" ends it for this domain. Every step has "Undo" in the toast.
  - The card stands in the place of its newest confirmed mail, on the ground of a mail: a square of 52 with the picture or the sign of a parcel, the number, how far it is, up to four things, and the price at the end of the line. "3 mails" unfolds the list of them, each with its day and what the card has from it ("From here: status"), and a press opens it. With only one address shown it stands at the newest mail that is shown.
  - Every older mail stays at its place as one quiet line with the same sign. So no row goes, and days, lanes and what is unread stay as they are.
  - It never says more than the mails do. Where only the number is known, the subject of the newest mail stands there in place of a status. A status that nobody hopes for has the warning sign.
  - A mail that the user has put there stays whole at its place. In the list it has its mark, and it changes nothing on the card.
  - The picture waits below the card like those of a mail. Links of the shop do not stand on it: the mails have them, with their warnings.
  - The rule says in sentences when it holds. The page for changing it shows at once what it would find. It is reached from the menu of a card and from the page of the mail accounts.
- **Unsubscribing** is one entry in the menu of a mail and of its conversation, only where the newest mail from others names a way. A press checks the sender if nobody has yet, and one dialog says in one sentence what will happen and who learns what, with the keyboard on "Unsubscribe". If a server does not say yes, the same dialog says so and offers the next way; a page opens through the dialog for links. The toast offers "Move all to the trash" after a request, and "Take back" while a mail waits. After that the entry says "Unsubscribed on" with the date, and a press asks before it does so again. Where the sender is not confirmed or the mail is spam, the dialog offers no way and says why: any answer tells strangers that the address is real.
- **A mail address in the dialog for a new chat** offers "Write a mail to …". Without a subject the first press says so, and the second one sends.
- **Adding an account** is one page with address and password and one button. While the app looks for the servers and signs in, one quiet line below the fields says what it does. Nothing else is asked: the name that others see comes from another account or from the chats, and stands on the page of the account, where it can be changed like the servers and the password. If a provider wants a password made for apps, that stands there before anybody is refused, and an address that misses a large provider by one letter is offered the right way.
- **The page with the servers** comes only if one was not found. It has the best guess in it, and each field says for itself what is good and what is wrong; nobody types a port. Where a likely name is known, one button below the field takes it. Servers of somebody else that only the name server has named get a page of their own, with their names and one button, before the password goes there.
- **Each failure says what is wrong and what to do**, and has the button for that beside it: the page of the provider, or the servers. It never says only that something cannot be proved.

## Reading a mail

- **The page is as high as the mail,** and its head is one line that stays: picture, name, "to you" and the time. A press on it shows the whole addresses of everybody. The subject comes below it in the size `title` and scrolls away.
- **Two voices, never mixed.** What the sender wrote stands below a line, in the app's own letters and in no colour, size or font of the sender. What the app says about it stands above that line: who sent it, the note, the choice of a version. Its files come after its end. The only sign of the app among the words is the mark behind a link that deceives. A mail cannot make a button, a symbol or a coloured ground.
- **One slim line above the mail** holds all that the app has to say about it: "Hidden text?", how many pictures wait, or that there are two versions. A press opens what that means and what can be done, in the same place. At its end stands "Original", on every mail, also where there is nothing to say. Its signs and words begin and end where those of the mail do, as does "Show the quoted mail" below it.
- **"Hidden text?"** is a question, because it is a guess. It never appears as its opposite: no word, colour or check mark says that a mail is clean. On purpose it does not stand on a mail that hides nothing but the short text for the list of mails, as most letters to many people do: a note that is always there is read by nobody. That text has to stand before the first word that is seen and may have 300 letters at most, so no message can be hidden in it.
- **The original** shows the HTML of the mail unpacked, with every letter written out that hides something, and beside it the mail as it was received.
- **Links** are underlined. One whose text names another place, or whose domain imitates another one, says behind it where it really leads. Every link shows its whole address before it opens, and with a warning the keyboard is not at "Open". With the keyboard a text takes the focus once, and Enter opens its link or a list of them.
- **Pictures** have no frame. Those from the web are loaded in one place only, in the line above the mail, below a sentence about what the sender can learn. In their own place stand their words, and nothing if they have none. A picture that came with the mail is simply there.
- **A mail that came as a file** opens in the same reading view, and so does one within it. It always says that nobody has checked who wrote it. Files are named as what they are: "Mail", "Invitation", and for `winmail.dat` that only Outlook can unpack it and what to ask the sender for.
- No letter reaches into what the app says, however high or wide it is.
- The quote at the end of a mail is folded behind "Show the quoted mail". One between words of an answer stays, because the answer needs it.
- A table keeps its columns while each has room for a word. On a phone or with large letters its cells stand below each other.
- Plain text and HTML can be chosen in the same line, only if their words differ.
- An encrypted mail says so, with "Save mail". A signature that nobody checked is named as such. Neither gets a sign of trust.

## Voice messages, sound and films

- **A voice message** is a button, the waveform and the speed, all on one line through their middles, and below the waveform one line: how long it is at its beginning, the time of the message at its end. The speed is always there, quieter while nothing plays at it, and equally wide for 1×, 1.5× and 2×, so nothing moves when it starts; a press at rest sets it for the next one. "Send again" takes its place if sending failed, and it is empty where a message cannot be played. The bars fill the place from end to end, whatever its width is and however many values there are. What was not heard yet is quieter, but stands out with at least 3:1 on every bubble. A green point beside the length says that it was not heard yet, and a screen reader says so in words.
- **Without a waveform**, as from many bridges, there is a slim line with the place on it, never a row of equal points. The curve is read from the file once that is here, and takes the place of the line without moving anything.
- The waveform is the way through it: a press goes there, a finger or the mouse drags, the arrow keys step by five seconds. While it is held it shows the place of the finger. Drags begin a little earlier than the swipe to answer, so both work.
- 1×, 1.5× and 2× hold for all voice messages and are remembered. Music and films always play as they are.
- One thing plays at a time. After a voice message follows the next one of the same side directly below; anything else in between ends the row.
- What plays goes on when the chat changes. A bar with the name, the time, pause and close is there as long as less than half of the message can be seen, also in its own chat: at the lower edge of the list, so that no chat moves when it comes or goes, and under the title in a chat on a phone. A press on it leads back to the message. If the chat is left for good, what plays ends.
- **At the ear.** When a phone is held to the ear, the voice message that plays goes on in the earpiece, two seconds earlier, and the screen is dark. A hand over the sensor only holds it for a moment. When the phone leaves the ear the message is paused, and "Play" goes on from there; the next one of a row stays at the ear and does not begin once the phone has left it. Headphones, a car or a loudspeaker elsewhere always win. Lifting a phone that plays nothing does nothing. "Listen at the ear" in the settings is on from the start, and is there only on phones that can do it.
- A sound file keeps its quiet row and gets the button, with the line to move along and below that its length and the time of the message, as a voice message has them. They are there from the beginning, so that the button never moves away from the finger. The length stands only there.
- **What a stranger claims** is only a first guess: the length of the player replaces it as soon as it is known, and a waveform that is missing, flat or odd is read from the file or drawn as a calm line. Files are read one after the other, only while somebody looks, and not beyond fifteen minutes.
- **Recording.** The microphone stands where the arrow stands once there is a text. A finger that stays on it speaks and sends by letting go; sliding up locks, sliding towards the start discards. The way can change at any time, and the longer one counts. The lock closes and the hint fades with the finger, and both are felt. Only a finger lifted near the button sends: from half of a way on, or anywhere further off, lifting it locks. A short touch, a click or the key locks at once: nobody has to hold anything. If the system takes the finger away, for example to ask for the microphone, or if a call or the limit ends the recording below it, it is locked, never sent.
- Locked, it has discard, pause, go on and send. Paused, it can be heard and moved through before it goes out. Enter sends, Esc discards, also while the name of a button is shown, and the space bar pauses. Discarding can be undone for as long as every toast stands, also after a look into another chat. From one minute on it is paused and asked first, with the keyboard on "Keep": nobody says minutes again just like that.
- The limit is fifteen minutes. The last minute says so in a sentence above the field and counts down in the recording, and at the limit it can still be heard and sent.
- **Nothing is sent by leaving, and nothing is lost in silence.** Another chat, a covered phone, a closed window and the lock end the recording and free the microphone. What was said stays with its chat like an unsent text: the list shows it as a draft with its length, before the text if there is one too. In the chat it stands above the field as "Voice message, not sent yet", to be heard, sent or discarded, and the field stays free. The microphone is back once it is gone; until then its key leads to it. A call pauses it. On a computer another window or a hidden one changes nothing.
- The system asks for the microphone at the first use and never before. A refusal is one sentence with the way to the settings, where the system has one.
- **A film** shows its first picture and its length. It opens in large like a picture and plays there, because somebody pressed play; a film reached by turning the page waits. The controls are one bar: play, the time, the line, the length, the sound. They leave after `linger` while it plays and nobody moves, and come back with a move, a touch or a key. They stay as long as the keyboard or a screen reader is at them. With reduced motion they do not fade.
- Closing a film ends it. A voice message goes on, a film does not: nobody wants to hear a film they cannot see.
- What this device cannot play is one sentence with what works instead: save on a computer, share on a phone.

## People and chats

- "New chat" has one field for a name, a Matrix ID or a link. People one writes with come first and without asking a server. Everybody is shown with their ID; one that a program has made is cut to its end and the server, unless the user has typed it. The whole one stands on the page about them, under "Technical". An ID that no server confirms can be used, but says so. Enter takes somebody the user writes with, or the one person that was named exactly; for everybody else it leads into the list, so that nobody writes to a stranger by a quick key.
- A person leads to the chat there is, never to a second one.
- **One field for the connected services too.** Below the people stands a line for each service that could be asked for what was typed: a number with its country, a user name, a name or a link. It says that the service learns of it only with the tap, and Enter in the field never does that. What the connection cannot do has no line; a link that only the app of the service can follow opens there. With several accounts the page asks which one, before anybody is asked. No page there says "encrypted from the first message", but who can read along.
- **A group stays within one service.** Once somebody of a service is chosen, all others are quiet and say why. Who could not be added is named afterwards.
- **Without an answer nothing is sent again by itself.** The page says that it may have worked; "Look again" only looks, and sending again stands quietly beside it.
- A private group is encrypted without a question. For a group open to everybody the encryption is a question without an answer chosen beforehand, and both answers say what they cost.
- **Requests stand between the chats,** as rows like theirs and by the time at which this device saw them first: the server gives no time, and whoever invites could choose any. Nothing stands above the list. Own requests and what others have ended are such rows too.
- **What waits is quiet:** picture, name and words in `textMuted`, never by letting something through, so words keep 4.5. Only the answers are at full strength: decline, and accept in green. Of somebody the user does not write with it says that they are new, because a name can be that of a friend. The row shows who it is by the ID, an overlong one shortened in the middle with its server in sight; a press shows everything. Nothing of a stranger is loaded. After "Decline" there is a moment to ignore the person as well.
- **The ring** around the picture is broken and grey: nothing connects the two yet. It turns once (`turn`) when a request comes, then it rests, and the answers can be pressed after `hint`, so that nobody accepts a row that came below their finger; turning on would look like loading. It does not turn for what was there when the app was opened, nor for several at once. It closes to a full green one (`grow`) once the server has said yes, never before, while the row takes on its colours; after `joined` it is an ordinary chat. The button shows that the server is asked, and after `wait` the row says that it takes long. If it fails, the row says why and is as before. With reduced motion nothing turns, and the ring is closed at once.
- **No stranger pushes the chats away.** At most three rows stand by themselves, and of strangers at most two. Everything beyond is one row with the number, which opens a dialog with all of them. What ended comes first, then own requests, then people the user knows, and strangers last. All invitations from strangers can be declined at once there, after a question.
- Which invitations are requests is decided in one place, `requestsProvider`: the list, the number, the dialog and the notices of the system ask it.
- Inviting is choosing first and one button then. Who could not be invited stays chosen and is named.
- A Matrix link first says which address it leads to and that servers will be asked. The preview shows whether the chat is encrypted before anybody joins. A link to a chat one is in opens it at once.
- The title of a chat opens everything about it. What somebody may not change is shown without an arrow; what they may not do at all is not there. Choices with consequences for others wait for "Save". Only what was changed is saved. What was typed stays until the app locks, and says so if somebody else has changed the same meanwhile.
- Roles are Owner, Administration, Moderation and Member, each with one sentence. What cannot be taken back is said before it is saved.
- **Whoever has no name** is "Person on WhatsApp ·1234" where a confirmed bridge says who they are, "Person without a name ·1234" elsewhere, and their picture has the symbol of a person in place of letters, also where a telephone number stands for the name. A row of the list has only "Person ·1234", so that nothing cuts off what tells two apart; the sign beside it says the service. As the sender of the last message there they are not named. The colour comes from the ID, so it stays when a name comes. A number that somebody is only called stands in quotation marks, “+49 171 392 0012”, and their page has one calm line about it; one that is known to be theirs stands without.
- In a chat of a service "Leave", "Ignore" and "Muted" say what normally stays as it is at the service, by its name.
- A name that looks like a Matrix ID is not shown as a name, unless it is the own ID of that person. Two people with the same name show their ID, among the members and where names stand together. Two chats of the same name show, in the list, in the title and in notices, their service, the ID of the person if it can be read, or how many are in them and when something was last written: never the ID of a chat. Letters that only look alike are not recognised.
- **One that stands for several:** a conversation by mail with several addresses looks like one with a single address. The details and a screen reader say how many addresses there are. What the user has just joined is brought into sight and lights up once.
- **Selecting several:** the rows that can be selected get a check mark at their beginning, before the picture. All others step back to less than half and cannot be pressed. The bar with what can be done floats where the search field was and has as much glass; what does not fit to the selection is greyed, not gone. Back, Esc and its cross end it.
- Swipe, right click, long press and keys do the same with a chat in the list: read or unread, mute, keep at the top or the end, and delete or leave. Undo stays for five seconds. A chat that was silent goes back to what it was before, such as mentions only. The keys mean the chat with the keyboard focus, otherwise the open one.
- **Deleting a chat and leaving a group** ask no question before, because the way back is a press away. The chat is out of the list at once, and the server hears nothing before the five seconds are over. They only run while the app is in front and "Undo" is there: another toast is read first, and whoever leaves, locks or ends the app finds the chat gone and "Undo" there again with all of its time. Several share one time and one press. Without an answer of the server the chat is there again, and it is said why; nothing goes on later by itself. Opening the chat keeps it, and so does a new message of the other person in a chat with one; in a group somebody always writes.
- **Where something is scheduled there is a question after all,** and no toast after it: a message could go out while "Undo" waits. It is the page "Leave" from the details of the chat, with how many messages would be cancelled and a way to look at them. The first button keeps everything, and what is scheduled stands first, before what else goes, such as a draft. The same page asks if another device has scheduled something meanwhile.
- The words say what cannot be undone: that one needs somebody to be let in again, that nobody else can manage the group, and that a draft goes too. While that is being checked, no time runs.
- **A chat that came through a bridge is hidden instead,** until somebody writes or it is opened from the search. Whether leaving it here would also leave the group at the service depends on how its server is set up, and the app cannot know that. A mark of a bridge in the chat is enough for this, confirmed or not. What is scheduled there still goes out, and the toast says so. The details of a chat still have "Leave".

- **Lines that are pressed** (on trial since 2027-01-01, wish of the maintainer). The lanes of the ways to a person and of the addresses of a sender have no tabs at the bottom and no bends into them: they run on below the field. The symbol at the upper edge says what each line is, and the line itself is pressed, anywhere beside the messages. The nearest one counts, because a finger is wider than a line. One press writes there, or with mail shows only that address; a second one on the same shows only it, and again all. A finger that rests on it opens its menu, one that moves scrolls. A screen reader has a button for each lane at the symbols. Lanes of threads keep their tabs, because they have names that no symbol says, and while the field writes to a thread of a way the tabs are there as the way out.
- **One person in several ways** is one line in the list with a ring in the colours of all services, and one conversation, see "Ways to one person" in the section "Lanes". The name and the picture stay the same whatever is open. After joining, the list goes to the line, which lights up once.
- **Where the way changes in the conversation** its sign and name stand in the middle, as the day does and below it. Bubbles on both sides of that are never one shape. The line of another way can be pressed and leads there.
- Joining asks once, with both people and what tells them from others. "Separate" and "Undo" need no question. Mail addresses of people stand between the chats there, and with one of them the question also says that the field always names what is written.
- "Probably" stands above at most five in the list for the same person, each with its reason in a few words below the service. "Everybody else" follows by the newest message. Without anybody likely there is neither heading.
- **"Rename"** is the same small dialog for a person, a group and mail: a field, a sentence that only the user sees the name, and for a person below it the names from the contacts and each service with their signs, each taken with one press. Empty is by itself again. The toast says the new name and takes it back.
- **Somebody in the contacts of the device** has the name and the picture from there, in the list, the title and the search, before every name of a service. Mail gets both only while the newest mail from that address is confirmed; an answer of the user confirms nothing. If that mail is in doubt, the address stands there instead of any name, with the mark. Each way says in the details how it is called there: "Called lena.b there". A notice keeps the name from the service.
- **What the contacts say** stands in "Same person" below the ways: the contact, and why it is this one, by its number or as the user said, with "Not them" below it. More chats of that contact follow with check marks, chosen already, and one button puts them together. Where only the name is the same, a quiet note asks "Is this Lena Brandt from your contacts?", says that it proves nothing, and goes with the answer. It also stands in the details of the chat.
- **The switch** in the account opens a sheet that first says what happens and who gets the copy. Only the switch lets the system ask. Once it is on, the sheet begins with what was found. Without access it says so, with a button to the settings of the system. Everybody of whom only the name is the same stands there too, with check marks that are off, "Choose all" and one button. Linux and Windows have a button for a file in place of the question of the system.

## Pictures of people

- **Letters or a symbol stand there first,** on the colour that belongs to the person. A picture that comes from the server fades in over them (`fast`), once. One that is on the device is there in the first frame, or a moment later on the empty ground: letters that vanish at once would flicker. Another picture takes the place of the old one without letters in between. Nothing ever changes its size.
- They are round and filled, with the middle of the picture. High contrast gives them an edge. Beside a name they are decoration; one that stands alone has words for a screen reader.
- A chat with one person shows the person, a group its own picture. Groups without one keep the symbol. In a group the first bubble of a block has the name of the writer, without a picture; the page of that person has it. The other bubbles of the block have no name, and no column beside them stays free: what others write begins at the edge of the conversation and may take 87 % of its width, own messages 78 %. A picture or a file gets the line on top of its bubble, a sticker above itself. In a chat with one person there is none.
- At the head of the list the own picture stands in place of the symbol for the account and fills its circle. Without one the symbol stays.
- Strangers who invite show none, unless the user has a chat with them already. Ignored people show none.
- **A press on the name of a writer in a conversation opens the page of that person,** and the way back closes it. A finger has 44 there, from the gap above and the words below; a link or a quote in that place comes first. Screen readers have it as an action of the first bubble of a block, keyboards in its menu. Whoever has left the chat has the page too, and it says so.
- A press on the picture on the page of a person or in the details of a chat shows it large. It grows out of its circle and goes back.
- **An own picture** and that of a group have the same page: it says who sees them and that they are not encrypted. After choosing, the part is moved below a circle by finger, mouse or arrow keys and zoomed with two fingers, the wheel, plus and minus. Nothing leaves before "Use picture". Then "Undo" brings the old one back as long as the page is open.

## Chats at the top

- The chats that the user keeps at the top stand before all others as tiles: the picture, the name on one line below it, and nothing else. A name that is cut is shown whole below a resting pointer. **The one with the newest message stands first,** chats and mail alike, and nobody moves them by hand (the maintainer, 2027-01-02). They stand nowhere else in the list. There is no heading and no line, only a little more room below them.
- **They are called "at the top" ("oben halten"), never "pinned".** "Pin" ("anheften") is for messages: those are the same for everybody in the chat, this is only for the user. Whoever types "pin" or "anheften" into the command palette finds these commands too, after those for messages. The sign is an arrow up to a line, not a pin.
- What is new stands at the upper corner of the picture and grows outwards, so that a large number does not lie on it. An unsent text is a small pencil at the lower corner, a silent chat has the crossed bell before its name. A screen reader hears what a row would say, with the newest message.
- **They are one line that scrolls sideways,** however many there are, as at the end. The tile at the edge is cut, which shows that there is more. A mouse wheel over the line moves it sideways first, and at its end the list goes on. An ID that tells two people apart is never cut, so such a tile is higher.
- **At most nine:** what is further away is found faster in the list. The tenth is refused in a sentence. Devices that were apart can end up with more; then all of them are shown.
- The line begins with the newest whenever somebody comes back to the app. What moves slides to its place.
- At the end of the list, where the user makes the order, a new one comes last, so nothing moves that was put in order. The mouse drags a tile once it has moved clearly, so that a click with an unsteady hand is still one, and so does a finger that has rested on it; the others make room. A finger that rests and goes up again gets the menu. The menu, two keys and the actions of a screen reader move it by one place, and it is said where it stands now. "Undo" brings it back to where it was before all of these steps.
- The rows keep their place when something above them comes or goes, but not at the top: while the first row is at least half in view, a chat that gets a message comes before it and is seen. If the chat with the keyboard goes to the top or leaves it, the keyboard and the list go along.
- **Conversations by mail stand there like chats,** with the same tile, menu, swipe and keys, in one order with them and counted among the nine. Their place is known on this device only.
- In the search they are rows like all others, in the order of their activity.

## Pulling down the list

On a touch screen a finger that pulls the list of chats down looks for new mail. **The list is the snow.** It goes down, and behind it one sees the polar sky: northern lights, and the sleeping fox of the sign behind the edge of the snow.

| Moment | What is seen |
|---|---|
| The finger pulls | The list follows it exactly. One curtain of light after the other comes up, higher and brighter the further it goes; from half of the way on the snow uncovers the fox, its ears first. The finger alone moves all of it: if it rests, nothing moves and no frame is drawn |
| 124 down: letting go counts | The fox lifts its head and opens its eyes, the lights flare once (`wake`), and the phone ticks. Beyond that the list gives way less and less. Whoever pushes back sees the fox go to sleep again |
| It looks | The list stays 124 down, so it hardly moves when the finger lets go. The lights wander and the fox looks around in them. No ring, no spinner |
| Done | The fox curls up, a last soft light runs down over the snow behind the rows, and the list comes back over the sky. One line says what has come, or that there is nothing new, for a `moment` |
| It did not work | The same without the last light, and the reason in words, in the colour of a warning, for as long as `linger` |

- **Clear air:** nothing of the strip or its words comes closer than 20 to the first row, in every state and every size of text, nor to the title and the buttons above it.
- **No edge of a picture.** The snow is the ground of the list itself, so the sky ends on the line of a hill, and at its top it runs out behind the head. By day it is a pale blue sky, deeper towards the snow, and not a dark strip: a night across a white screen is not calm. A round window of night was tried and turned down for that reason.
- The list comes to rest on the `soft` spring with the speed of the finger, and can be caught at any moment. A flick that ends before the point springs back and does nothing. Pulling again while it looks only stretches the strip.
- **It costs nothing while it is closed,** and no frame builds anything: the list is laid out, the strip painted. There is no blur in it.
- **Words** are only seen at the end. A screen reader hears all of them: that letting go counts, that it looks, and how it went.
- **Reduced motion:** the finished picture fades in with the finger and stands still, with the words below it; at the end it fades out and the list is back. **Less transparency, more contrast:** no sky, but the line of the snow, the fox and the words.
- Where there is no mail there is nothing to look for, since chats arrive by themselves. Then the list only gives way, without a picture that would promise something.

## Chats at the end

- **What the user seldom needs, but wants to find,** stands below everything else: after the ordinary rows, the quiet chats and older mail. It is one line that scrolls sideways, never always in sight, with the same tiles as at the top and only a little room above it. The tile at the edge is cut, which shows that there is more.
- It is called "at the end" ("am Ende halten"), and its sign is that of the top upside down. As at the top there are nine at most. The order is that of the user: dragging, the menu, two keys, a screen reader, "Undo". A tile that is held goes along the line, and near an edge the line scrolls.
- **Top and end exclude each other.** Whatever is kept at the end stands there and not with the quiet chats, whoever has put it aside; taken from the end, it is a quiet one again.
- A mouse wheel over the line moves it sideways first, and at its end the list goes on.
- **The line never runs away.** Older mail loads by itself near the end of the list only as long as nothing is kept there. Otherwise "Show older mails" stands above the line: somebody with many mails would never reach it, and it would jump away from below the finger. What comes after the press stands where the button was.

## Finding

- **In the list:** one field finds chats by their name at once and messages a moment after the last key. Chats come first, five of them until somebody asks for all. Old hits stay until the new ones are here, so nothing flickers.
- **Mails stand between the messages** that were found, by their time, in one list. Each has the picture and name of its conversation, its subject on a line of its own, and below it the place with the words; without any in the text it says "File:" or "From". Somebody who has chats as well is called as in the list, with the address below. A press goes to the mail in its conversation. As long as one of the two kinds has more, nothing older of the other one is shown, so that no row comes in above another.
- **Older mails at the provider** are one button below all that was found, with what the provider learns beside it. They open as pages on top of each other, like the folders, and say that nothing of them is stored.
- With one letter only chats are looked for, and the list says that messages need two. A key that writes something leads from the results back into the field.
- What was found is bold on the ground `mark`, so the colour is not the only sign. A hit begins a little before it and takes two lines.
- **On a phone nobody lands in a chat on the way out of the search.** While the field has the keyboard and is empty, the list is quieter, and the first press on it, a swipe or a pull only closes the search. The round button in the field closes everything at once, whatever was typed, and so do the step back and Esc. Over results a pull, or a press beside them, only hides the keyboard. A computer has no keyboard in the way, so a press opens the chat there.
- **Enter in the field, and the confirm button of a keyboard on the screen, open something only if it is the only thing that was found,** chats and messages together, and nothing is still being looked for. Otherwise a phone puts the keyboard away and leaves the text, the results and their place. A result that the arrow keys have marked opens with Enter, as ever.
- Opening a hit keeps the search; opening a chat ends it. Arrow down leads from the field into the results, and arrow up from the first one back.
- **In a chat:** the bar takes the place of the title, on solid ground. The newest hit comes first and Enter goes up to older ones; the arrows point the way the view moves. It does not begin again from the other end. The keyboard stays in the field, and Esc gives it back to the composer. The hit it is at keeps a ring, like the message at which the keyboard is, because all hits carry the same mark. The keys of the search, pressed again, select the old text. Esc works from anywhere in the bar and from the composer, and the system's step back closes the bar before the chat. The view stays where it is. It goes through mails in the same way, in their own conversation and between the messages of a person; the other chats of that person step back meanwhile. A mail that is a hit has the ring too. If the words stand far down in it, it begins shortly before them, and "Show all" has the rest. How far back was searched stands in the bar itself, once there is no older hit, and the timeline makes room for it.
- **Honest about its limits:** only what this device has can be found, and the search says so where somebody would otherwise think that there is nothing. That holds for the list and for a chat, also while older messages are still being prepared or new ones could not be taken in. Older messages come from the server only after a press, ten pages at a time, and that can be stopped.
- **Palette:** near the top, on a phone a sheet with the field at its top. It holds only what can be done now. Without a text the last chats come first, then the last commands, then all others. The keyboard stays in the field, and pointing at a row marks it. The quiet word at the end of a row takes at most 40 % of it; a sheet leaves groups out and shows a found member below the name of the chat. A screen reader hears what Enter would take. A command runs once the palette is closed and means what had the keyboard before, or says that it is not possible any more.

## Notices of the system

- Whoever could get messages is asked once, in a notice above the chats, before the system asks: what is shown at first, and that the system asks next. It waits until there is a chat and the identity is done. "Later" is final there; the settings still offer it.
- The settings have one line with what is chosen, and a crossed-out bell if the system blocks it. Behind it are three choices in this order: off, without content, with name and text. The last one says that others can read along, and shows a warning about the history of the system while it is chosen.
- A refusal is a warning with the way to the settings of the system. Nothing asks again by itself.
- A notice says "New message" or how many, never what the app is called: the system does that. With content its title is the chat and its text the message on one line, with the sender only in a group. For mail it says "New mail"; with content its title is the sender with the address and its text the subject, and only if it is proven who sent it.
- That a scheduled message did not go out is told once, in one notice for all of them and without the chat or a word of it, whatever was chosen about content. Then a notice in `warning` stands above the chats until the user has decided, also after a restart. It leads to the list of what is scheduled. That one did go out is told by nothing: it is in the chat. One that is gone from the server before its time makes no notice of the system, because most often another device of the user has cancelled it; the notice above the chats asks whether that was so, as nobody can tell it from a loss. The same place names one that waits unencrypted although its chat is encrypted by now. Only one of these is said at a time: first what did not go out, then what is unencrypted, then what is gone. Only one notice stands above the chats beside the one about the connection: a changed identity comes first, then this one, then everything else.
- **A closed window on a computer** leaves the app running where that is of use, see "Notices of the open app" in `docs/PLAN.md`. The settings say in one line below the first what closing does here. On Linux, where nothing else shows it, one notice says it the first time, with the way back and the way to end the app. It goes when the window is back, and never comes again.
- A click leads to the chat, to the conversation by mail, to the invitations, to what is scheduled, or to the list if it stood for many chats. It takes nobody away from an open dialog.

## First start and lock

Everything between the first start and the chats happens in one place: one landscape with the white fox, and one sheet. The lock is the same place without both, see below. `AppPlace` lies below the whole app and draws all of it. The words on the sheet belong to the part of the app that wrote them.

**Changing the page.** Nothing slides in from a side.

| Part | What it does |
|---|---|
| Words | The old ones fade at once (`fast`). Only then the new ones come, one after the other, each in its place |
| Sheet | Gets the height of the new page on the `soft` spring. On a phone it stands on the lower edge or on the keyboard, on a computer beside the fox |
| Button | Stays, and its words fade over. It is always at the same place, so a second press within `base` does nothing, there or anywhere else on the new page |
| Landscape | Follows the room that the sheet leaves, on the `drift` spring: the whole fox, its face, or its eyes above the edge |
| Tail | Each of its four lanes stands for one part: passphrase, recovery key, account, confirmed device. It gets its colour (`draw`) when that part is done, whichever others are |
| Fox | Blinks when the page changes, looks at the sheet, puts its head on one side while something is compared, and shuts its eyes as long as a hidden passphrase stands in the field |
| Sky | At night the northern lights grow with each part. By day the sun comes up at the end |

- Every change starts from what can be seen and can be turned round at any moment.
- The steps are a list. The way there and back, and what counts as done, follow from it, so a step can be left out.
- A page asks one thing. Below its button stand other ways, quietly. What is dangerous never stands where the way on was before.
- The keyboard starts in the field, or on the title if there is none. So Enter passes nothing that nobody has read. A screen reader hears "Step 2 of 4" once.
- Longer text scrolls on the sheet and the button stays in reach. Where the text has to be read first, such as a key to write down or what a device at work cannot do, the button stands at its end instead.
- With little room the landscape gives way first, then the text scrolls. The way back always stands above the sheet or beside it.
- **The end.** On a phone the sheet goes away and the landscape stands alone for a `moment`; a touch ends that. Then the sheet comes back and is the list. On a computer it moves to the side and is the list there. While no chat is open, the landscape is the empty pane, with one card at the feet of the fox. Later openings have no moment.
- **Lock.** Only the sign of the app on the ground of the window: no landscape, no sheet, no shadow. `AppPlaceScene.sign` says so, and every page about something that is closed has it, such as a key that is not released or a session that has ended.
  - The sign stands where the cover of the app and of the system has it, in the middle and 96 wide, so nothing jumps between the cover, the question of the system and the page. Words and buttons only fade in and out below it.
  - On a phone the words stand in one centred column at the lower edge: title, what has to be said, the button, the other ways. In a window that edge is too far away, and the column stands close below the sign as one group, as wide as the sheet.
  - Where the column needs the room, as with a keyboard, the sign moves up and gets smaller, softly, and goes below 40. Afterwards it is back at its place.
  - Where the device knows its owner, the page has no field: Face ID, Touch ID or biometrics ask by themselves when the app comes to the front, once, and never right after somebody has locked it. While the system asks, a phone shows the sign alone, a computer the title and the button; the other ways come after a refusal, without a warning for the first one. The words name what the device has.
  - Opening: the sign goes first (`fast`), then the chats come at their place (`base`). A landscape is seen on the way only where it stays, beside the list while no chat is open. Locking is at once: the first frame has nothing but the ground, then the sign and the words fade in.
- **Secrets.** When the app locks or is covered, everything on the sheet is gone in the same frame, also words that were still fading. No words are drawn into a picture. A phone that is left during the set-up or at the lock keeps no words on the sheet, because it takes a picture of the app.
- **Still.** No frame is drawn while nothing changes. There is no spinner while somebody is busy elsewhere, such as in the browser.
- **Reduced motion.** What is seen fades over to what comes (`fast`): no way, no blink, no moment. **High contrast** gives the sheet an edge. From right to left the sheet stands at the other side; the landscape is never mirrored.
- The landscape is decoration. It is never read aloud, and the text says everything.

**Now or later.** The second page offers "Protect now", which is the button, and "Later" quietly below it.

- "Later" leads to one page with one sentence: who can read everything then, and what is lost if the key store loses the key. A phone, a computer and a computer without a key store each have their own sentence. A device that somebody else manages is never asked.
- Without protection nothing speaks of a lock. In the head of the list the open shield stands where the lock was, and leads to "Protect this device". The command for it is in the palette, and the one for the lock is not.
- One line above the chats reminds of it. Its cross sends it away for good; the row in the account stays. Whoever has just taken the protection away gets no reminder. More important lines come first.
- An app that ended unexpectedly says so in that place, because there is no lock page that could. After the second time in a row a page waits for a press before anything opens, or nobody would ever read it where opening is what ends the app.
- Protecting later asks the same questions on the same sheet, while the chats go on behind it. The first two lanes stay grey until then.
- **While everything is encrypted anew** the sheet says that the app has to stay open. A thin line runs, and there is no number, because nobody knows how long one file takes. With reduced motion the line stands still. The screen stays on, and covers itself at once when the computer locks or the app is left.
- **Afterwards** one page says how it went, also after a lock. A failure says that everything is as before, and that the key which was just kept does not count; the next try asks for nothing again. A page never says that all is done while the old key is still there.
- Taking the protection away is a row in the account. Its dialog says what follows and asks for the passphrase or the recovery key.

**Recovery keys.** The 13 groups of the key for this device stand as 4, 5 and 4, the 12 of the Matrix key as 4, 4 and 4, the same when shown and when typed: a place on the screen is a place on the paper. Where five do not fit they stand as 3, 2, 3, 2, 3, then one below the other. The title of the page is about keeping the key, on paper or in a password manager. Where the system can hold a secret apart, a quiet button copies it for a manager and says when the copy goes. It is missing where the key stops counting once somebody leaves the app.

**Whether it was kept** is asked on the next page, and never by typing all of it: three groups chosen by chance, one of each line, stand as fields in the place where they are on the paper, the others as dots. The text names their numbers. The whole key is taken as well, pasted or filled in at once, and then every group shows itself. A look back at the key brings three other groups and an empty field, a finger that only begins to go back sees dots instead of the key, and what the app had copied is gone from the clipboard by then, so it has to come from where it was kept. Each group says when it is complete whether it is right: by its ground, a wrong one also by a frame, and to a screen reader. On the lock screen the whole key is typed or pasted, and nobody can know there whether a group is right. A touch on a group replaces it, a longer one offers to paste.

**The account.**

- One page asks for one of two things: "Create an account" or "I have one". Both are large, the first one is the usual one.
- The provider stands small in the lower corner, with "Change" beside it. Nobody has to know what it is, and it is never hidden: every page from which something goes there names it in its first sentence. The word is "provider", never "homeserver".
- In the app first. The browser stands quietly below, or opens by itself where a provider has nothing else.
- A new account asks one thing after the other: a code, what applies there, an address, and at the end the name and the password. Only what the provider wants is asked. Rules for a name stand at the field at once; whether it is free is said after a pause, never while somebody types.
- When it is not clear whether an account was made, its name and password cannot be changed, and the words say that pressing again makes no second one.
- The identity of a new account comes without a question. Then one page shows its key, "So that you lose nothing", with "Later" below. Whoever puts it off gets one quiet line above the chats, and nothing that comes by itself.

**Secrets from elsewhere.** Every field for a secret can be filled by a password manager, the clipboard and a program that types. While it is empty, a button to paste stands where the eye comes later; below a key it is a line of its own whose room stays. A passphrase that came in one piece is not typed again: the field for the repeat is filled already, and only its button goes on. Whoever leaves the app on a phone to fetch something comes back to the same page, and only a password has to come again. After ten minutes everything begins anew and says so.

**Pictures.** `brand/scenes/` is the single source, and `tool/generate_scenes.py` turns the one of the first start into paths, with the closed eyes of `locked.svg`. The app itself shows that scene no more. Their colours are the group `scene` in `tokens.json`; the group `sky` holds the quiet lanes, the stars, the northern lights and the sun. The hills go on beyond both edges of the drawing, so that no window shows their end. The scenes are not redrawn or recoloured, and they never stand in a list, a conversation or a warning.

**What the first page says.**

- It has one button for most people. Below it, quietly, stands the way for a device that somebody else manages; it leads to one page more, before the passphrase.
- That page says once what holds on such a device and where its limit is, and asks for the days. Seven are chosen. That the days can only be shortened later stands directly below the question. Afterwards nothing warns or marks it again.
- A page never promises what is not built, and says what it cannot do in the same quiet voice as the rest.

## What the app says about itself

"About this app" is the last line of the account dialog. On a Mac it stands at the top of the menu of the app as well; while the app is locked, the page of the system takes its place.

- The sign, the full name and the version stand at the top, then one line for each: the notes of this version if there are any, looking for a newer one, the licence, the source, and the licences of everything inside. Below them three sentences about privacy, and the lines that a report about a fault needs. The button copies exactly what can be read above it.
- Nothing is fetched to show it. "Look for a newer version" says first who is asked and what they learn. The answer takes the place of that text, and the button goes.
- Licences stay in English and read from left to right in every language. The search finds names first, and below a heading what only has the words in its text. A page of a licence has nothing to press, so the keyboard is at the whole page and moves it.
- A vault that a newer version has used gets a page of its own: that it was a newer version, that nothing was changed, and what to do.

## A device that somebody else manages

- Without a chosen chat the app shows one sentence and one button, "Choose chats". Nothing is chosen beforehand.
- The choice is one list with a search field, like the list of people. A press adds a chat at once, and the row says so until it is there. The check mark is the state.
- Nobody is called by an ID there: a chat without names is "2 people". Two of the same name are told apart by who is in them, and by a number only where nothing else differs.
- A press on a chosen chat never takes it out by itself. A page names the chat and what was not sent; the keyboard is on "Cancel". The dangerous button is called "Remove anyway" only if something is lost.
- What failed stands at its row, or above the list if the names could not be read. Chats that are here can be taken out without a connection.
- At the start of a chat, and in its search, one line says that older messages are on the other devices. Nothing else marks such a device.
- The account page says how many chats and days are stored, and holds the ways to shorten the days and to erase everything. Choosing chats and erasing are commands, listed only there. They have no keys until the user gives them some.
- Erasing is the usual way to leave such a device, so its dialog does not speak of a lost passphrase. It says what goes and what stays, signs out and erases in one step, and keeps the word to type. Without a server it says that the account goes on listing the device, and the next press erases.
- When the server ends the session, every dialog and menu closes with it, on every device.

## The fox

`brand/app-icon-awake.svg` is the model for every picture of the fox that is awake: its face, its amount of detail and its way of shading. The maintainer chose it on 2026-12-27. The fox of the app icon sleeps and has rules of its own, see below. A new picture is held beside it before it is merged.

| Part | Rule |
|---|---|
| Head | The shapes of `brand/logo.svg`: a wide round skull, a white mask that dips between the eyes, a short muzzle. No long muzzle, no pointed skull, no narrow eyes; that was tried and turned down |
| Eyes | Two plain dark ovals, 42 by 56 on a head 624 wide, each leaning 20 degrees outwards. No glint, no lid, no brow, and no shading around them. Closed eyes, where the fox sleeps, are one curved line |
| Shading | Flat areas with hard edges, two or three steps of grey blue. No blur, no gradient and no soft shadow on the face or the ears |
| Light | One hard crescent on the side of the northern lights, in their green, that runs out at both ends. Where there are none, there is no crescent |
| Detail | Two tufts of hair in each ear, one shaded plane on the cheek away from the light, one small gleam on the nose. Not more: no whiskers, no mouth, no single hairs, no tufts at the cheeks |
| Around it | The sky may be soft and glow. Mountains and snow are flat and calm, in few blues. No rainbow of colours behind the head |
| Small sizes | At 32 pixels and below, details may go. The eyes, the nose and the white mask stay. |

`brand/banner.svg`, the picture at the top of the README, is the whole scene, and `brand/app-icon-awake.svg` is exactly a square cut out of it. Whoever changes one changes the other.

**The sign of the app** is the fox asleep, curled up into a speech bubble of northern lights; its tail is the tip of the bubble. The maintainer chose it on 2026-12-29, and it is not redrawn. `brand/app-icon.svg` is the single source.

- It is the app icon, with the night sky and a glow around it. In the app it stands without both, only as the bubble: beside the name above the list of chats, and on the cover.
- The bubble, the tail and the near ear have gradients, unlike every other fox.
- Behind the pulled list, and only there, it wakes up: the head goes up a little and the closed eyes become the two plain ovals of the table above, a little larger, as it is small there. Nothing else of the drawing changes.
- On a light ground the white tail has a hard edge in a grey of its fur. The rest of the bubble needs none.
- It looks to the left everywhere, also where people read from right to left. Beside the name it is as high as the buttons and gives way when the name needs the room.
- `app-icon-small.svg` is the same drawing for 32 pixels and less, with larger eyes and a larger nose and without the tuft of hair. `app-icon-mono.svg` is the one colour for systems that colour icons themselves: the bubble, with the fox cut out by a line.
- No shape of a system may cut the tail, the nose or an ear. Android shows a circle, so there the fox is smaller; the drawing says by how much.
- `tool/generate_app_icon.sh` makes the icons of all platforms, `tool/generate_scenes.py` the sign in the app.

**Other icons** can be chosen in the settings, as pictures with their names. The list is `other_app_icons` in `brand.yaml`, each with a drawing `brand/app-icon-<name>.svg`. Where a system shows another icon only while the app runs, the settings say so. Where it cannot, as on Linux, the setting is not there.

The foxes of the website follow this table; `site/src/drawing/fox.mjs` draws them. In its first section the northern lights stand on the right, so the crescent is there and the shaded cheek on the left. The tail is white, and light runs in it only while there are lights.

The pictures in `brand/scenes/`, `brand/logo.svg` and `brand/title.svg` are older. Their head and eyes are right already; tufts, the shaded cheek and the gleam are still to come there.

## Identity

- What the user has to do for it stands on the sheet of the first start before the chats, one question at a time, also comparing with another device. "Later" is always there, with what does not work until then. Afterwards one notice above the chats leads back.
- A page never takes the screen from somebody who writes because the identity changed. That is a notice in `warning`.
- Whoever wrote a recovery key down is told what it is worth when the set-up did not end: keep it, enter it, or cross it out. This stays until it was read.
- **A new recovery key** begins with the present one, and its sheet names only the new one: the key for this device stays as it is. The words hold wherever somebody keeps a key, on paper or in a password manager. The old one is not to be thrown away until the last page says so; without a connection in the middle both are to be kept. If the app was closed in between, a quiet line above the chats says it, leads to the page with the rest, and stays until that was read. The list of devices offers it after a sign-out, for the case that the device is lost.
- The groups of a key stand symmetrically in every width: four are two and two or four in a row, never three and one. An odd number has its odd row in the middle.
- If no key opens everything, for example because the server lost something, the app tells nobody to throw one away: both are to be kept.
- The two recovery keys are never called just "recovery key" on the same page: one is for this device, the other for the Matrix account.
- Creating a new identity over an old one is the least visible way and lists its consequences. The keyboard is on "Cancel", which also stands where the way on was.
- The identity of the other person is a line in the details of the chat: compared or not. A changed one is a warning there too, and is accepted before it can be compared.
- A check mark stands only on what is confirmed: an identity that was compared, a device or a backup that is in order. Everything else gets the shield without one, and what has changed the warning sign.
- A comparison shows every picture with its name. Requests from others are never accepted by Enter.
- After a comparison with an own device, the side that has the secrets asks whose the other device is, and shows its name and ID above the answers. No answer is chosen, Enter takes none, and the button that goes on works only once one is chosen. Closing it means that somebody else manages it. Each answer says what the device gets, a yes also that it can confirm others.
- The list of devices says after "Confirmed" whether a device is yours, gets only new messages from here, or was not compared here. "From here", because other devices and apps decide for themselves. The question can be asked again there, and a yes taken back, with what that cannot undo.

## Shared between devices

- One line in the account, with one word for how it stands. Its dialog begins with the state in a sentence, then what is shared and what the server can still see. No badge anywhere, and no warning colour: no text is ever lost by it, so nothing is an alarm.
- Each state names what follows and has at most one button. Waiting for another device also offers the recovery key, because that device may never answer.
- What is wrong with a part, such as no room or a newer version elsewhere, names the part and stands below the state.
- Stopping asks where, with what follows from each. Nothing is chosen beforehand, and the keyboard is on "Cancel".
- After an identity was set up or a device confirmed, one sentence says that drafts and the chats at the top are shared, and where to change it.
- They are called "chats at the top", never pinned. Where nothing is shared, as on a workplace device, nothing of all this appears.

## Connecting a service

People want their chats, not a bridge. The main path therefore never says bridge, bot, room or token. Rules and data model: `docs/PLAN.md`, 3.

**Where.** "Connect a service" is the last row of the chat list, a command in the action registry, and the way back from every notice about a service. It opens a dialog with several pages, on a phone a sheet over almost the whole screen. The app stays visible behind it, because the new chats arrive there.

**A service** is a round mark in its own colour with a plain symbol for what it is, never its logo. Names, symbols, colours, ways to sign in and texts are data. A service without its own look gets the neutral mark. The symbols are our own drawings of ordinary things: a speech bubble, a paper plane, a camera, headphones, a briefcase. None may be a logo, trace one, or repeat what makes one known, such as its cut-out, its gradient or its exact colour. The name of a service is only said to tell where a chat comes from.

| Page | Rule |
|---|---|
| Services | What needs the user first, then connected, then ready on the own server, last what is missing there. Every row says how one signs in, or what is still open, such as "Continues on a computer". One tap leads on |
| The one question | For services that are connected already. A card above the chats names up to three of them, "Show them" opens the page, "Later" is final there. The page has a line for each: sign, name, accounts and chats as far as they are proven, a tick, and the information symbol that leads to the full address and the reason for the trust. "Whoever runs your server can read these chats" stands above the button and never scrolls. With very large text on a small phone the sentence about the tick is left out, so that the services stay in sight beside it. What comes while the page is open has no tick. What is not certain has no tick and stands below under "Not certain"; it opens a page that begins with what speaks against it, with the keyboard on "Cancel" |
| Confirm | What happens, why Melrakki trusts this connection, who can read along, the risk for the account. One button. A high risk stands directly below the heading and is visible without scrolling, also on a small phone with large text. The evidence is always that of the connection chosen. Its address is behind the information symbol if it is the usual one on the own server; otherwise, for example when it was typed, it is on the page |
| Look for connections | At the end of "Chats from other services", only on a tap. What is found by its name alone stands apart under "Found by name", without a tick and without the sign of the service, and opens the page for what is not certain. After the yes the page of the service opens with "Sign in" |
| Which connection | Only if there are several, or on request. They are told apart by account, chats and people ("never used"), with the address small below; none is chosen in advance |
| Another server, an ordinary account | A page of its own that says who gets access. The keyboard is on "Better not" |
| Address | The last resort, never offered first: the line for it appears below a search that is over. If the address does not tell the service, the page asks for it |
| Sign-in | One question per page, the easiest way first, "Another way" one tap away. The page of the service comes before any fields of ours for name and password; what only experts need stands apart below. Two ways of the same kind are told apart by the words of the server. The number or name stays when it was refused, a code or password never does, and the reason stands below the field; what is empty is called empty, not wrong |
| Phone number | Written the way people write it: spaces, brackets and 00 are fine. The number appears below the field as it will be sent. It has to begin with the code of its country; without it the app says so and sends nothing, because a guessed country would send the code to a stranger. A zero left behind that code, as in +49 0171, is named too, where no number can begin with one |
| Signing in again | Names the account and has one button. "Another number" says that it replaces this account |
| A question Melrakki does not know | Marked as one of the server, with the sentence that Melrakki never asks for its own keys there |
| Code to scan | On a light ground in both modes, with its quiet zone, as large as there is room up to 320 px, each square a whole number of pixels (`ScanCode`). It renews in place. Nobody says when it runs out, so the page says "soon" and no number. Below it three steps in general words, because each service names its settings differently. A screen reader hears what it is for, never its content. On a computer it stands there at once; an empty one or one that is too long is a sentence |
| Page of the service | Below its real address, which the app draws. See below |
| Code to type | Large, in one direction everywhere, and read aloud letter by letter. Below it that it runs out soon |
| Start again, a new code | Where the server cannot go back itself, both end the sign-in and begin it anew. So they are quiet buttons, and one page asks before, with the keyboard on "Cancel". What was entered before is not sent by itself |
| Sign out | One question that names the account and says what stops, with the keyboard on "Cancel". Only a list of accounts that was understood in full says that it is done. While it takes long, the page says that it can be closed. Without an answer the page says so, and nothing is tried again by itself. Afterwards the chats of that account say "Not connected" and lead back. The same page offers to hide them, so no card does |
| Servers | Where a service has them: nothing is chosen in advance |
| Service | The risk in one sentence, its accounts as the connection lists them, "Another way" where there is one, and one button: "Sign in", "Sign in again" if one of them is signed out, or "Add an account". If several are signed out, nobody is chosen in advance. An account opens a page with its state, what helps, and "Sign out"; one quiet line below the accounts says that this is the way. Who can read along stands above the button. Where the service waits for an answer in its own app, that is said, and "Sign in again" steps back. Later also which account starts new chats |

**A code on a phone.** A phone cannot scan itself, and leaving the app ends the sign-in there, also to scan a photo of the code. So a way without a code comes first, and before a code there is one page: open this app on a computer or on a second phone, sign in there, and scan the code with this phone. Once is enough for all devices. "Show the code here" is for whoever has the service on another phone, and only then a code is asked for. While the phone shows its open apps, the place of the code is empty. A code that this app hands to another device of the user, and a reminder for the computer, are not built.

**The page of a service.** The page and its address are one surface with round corners, without a line or a second frame. In the row above the page stand the information symbol, in the middle the lock and the address, and the button that closes the window. Nothing in the address is stressed, because the name alone does not tell which part belongs to whom. A long one is cut between two names and keeps its end, with at least the last three names; the whole of it stands behind the information symbol and is read aloud. It runs from left to right everywhere.

- Until the page draws something, the surface has the colour of the theme, and a thin line says that it loads (`ProgressLine`; with reduced motion it stands still). The page is asked to be as light or dark as the app.
- Below it stands one quiet line. It names the service only if a profile of the app itself does, and says that Melrakki does not read the password only where that is true. Where the server runs a script in the page, or has chosen the page alone, it says that instead.
- Behind the information symbol: the address, what may open, what the server gets, and the other ways to sign in. It opens below the page and covers nothing.
- What the page wanted and did not get is named in one line, with the reason behind it, and the page stays where it was. "Signed in, but something is missing" is said there too, with "Start again"; it is never a success.
- An unknown page is a question first: where it begins, which addresses can open, what the server gets from it, and whether it runs a script there. The keyboard is on "Cancel".
- Where it cannot work, nothing opens. One page says why and on which devices it does, and offers the other ways. A new beginning is offered only where it can help.
- Esc in the page leads the keyboard to the button that closes the window; Esc there closes it, which cancels the sign-in. The keyboard of a phone lies over the page, which keeps its size, as in the browser of the system: some pages draw themselves anew with every size, and the field with the keyboard would be gone. Only if the phone lies across the page ends above the keys, with nothing below it and no edge around it, so that a whole field stays in sight.

**The picture** shows lanes and nothing else: those that are there run through it, the service stands beside them.

| State | Its lane |
|---|---|
| Before | Dotted and grey |
| Waiting | Dotted in the service's colour, the dots run towards the others |
| Not connected | Ends in an open ring |
| Before signing out | Still joined; it comes apart only after "Sign out" |
| Connected | Grows out of the service, bends round and joins as the outermost column (`grow`). It runs on through the list below, and each chat appears as the lane passes it |

Reduced motion shows the final state; the dots stand still.

**Never a success by mistake.** Only a proven connection shows the joined lane. Expired, refused, interrupted, silent and not understood each have a page that says what happened, that nothing was connected, and what to do next. A button says what it does: "Show a new code" shows one. For known reasons Melrakki uses its own sentence. If the service wants a pause, the page says until when and offers a reminder instead of another try. The bot's own words appear only where Melrakki has no sentence for them, as plain text and introduced with "Your server says", never as the words of the service.

**When it takes long,** the page says so after some seconds. While the account is being connected it offers to go on in the background, and Melrakki reports back.

**Leaving.** Back goes one page back, Esc does the same. Closing a running sign-in ends it, says so, and offers to start again. Going back out of one says it too. A click beside the dialog closes it only while no sign-in is running. On a phone the sheet has a handle and is pulled down by its top, which counts like the cross.

**On a low phone** (up to 700 px) only the main button stays at the lower edge. The others follow the text, so that they never cover the reason for a decision. Where the main button ends or deletes something, its harmless neighbour stays beside it.

**Above the chats** other services have one place, and one thing at a time stands there: first a connection that has changed, in `warning`, then that a service has signed the user out, then that a bot has said something that cannot be read here, then whether the chats of an account that is signed out are to go out of the list, then the one question. While messages or the identity are not in order, that comes first: the first two are one line below it, because it can stand there for weeks, and the rest waits. The question about notices and the reminder of a vault without protection wait for all of it. Where a card would leave no room for the chats, as with very large text on a small phone, it is one line that leads to the same. Many chats that are being added are one quiet line without a sign.

**Signed out by the service.** A neutral card above the chats has "Sign in again" and opens the page of the service. Where the app cannot show such a page for a service, it leads to the chat with the bot. The head of a chat then says "Instagram is not connected" in place of the name of the service (with large text only "Not connected", so that the word that matters is not cut), and so does a line above the message field, which leads to the same page; the text already typed stays. The row in the list begins its second line with "Not connected", in the grey of that line and without a sign, so that twenty of them stay calm. All of it is said only for the chats of an account of which the bot has said so, or which the user has signed out here. From a chat the page is about the account of that chat, and if that is gone, about no other. A chat whose account nobody can tell says it only if no other account is known there. It goes at once when the connection lists the account as connected.

**Chats of an account that is signed out** can go out of the list all at once. One neutral card names their number, asks whether to hide them, and says that the search still finds them and that nothing is deleted. "Later" is final there. Where the service has signed the user out, that is said first, and this card comes after it. Afterwards the page of the service has both ways as a row: "Hide 34 chats" for those that are still there, and "Show 34 hidden chats again"; the row that leads to that page names the number. No other sign of them stays in the list. Whoever opens one from the search has it in the list as long as it is open. They come back without a word when the account is connected again, each one at the place of its last message.

**The way to the account from a chat:** the chat info has the row "Your account at Signal", above "Technical". It says whether it is connected and opens the page of the service for the account of that chat.

**Signing in on the page of the service, as it is built.** The button opens the page over everything, as soon as the bridge asks for it. After that one page waits, and nothing says "connected" before the list of accounts does. Whoever closes the dialog meanwhile finds the same step again; the page of the service does not open by itself then, a button does. A second factor that the bridge asks for has one plain page: what it is, one field, and whose question it is. What cannot be shown yet, a passkey, ends the sign-in on both sides with a sentence. A telephone number and a code to type say on a phone that one has to stay in the app, and that a computer is the better place if the app of the service is on the same phone. Each failure is one sentence and at most two buttons, and "Try again" is there only where it can help: not after "too many attempts". Whoever leaves the app on a phone to fetch a code finds the page of the service where it was, for three minutes: it is on the screen at once, and the bridge is asked behind it. A phone that needs memory can end the engine meanwhile. Then the page is opened again from its beginning, and one line below it says so; nobody sees an empty page. After that, and after every lock, one begins anew. A question on a page of our own cannot be kept, so there one line says to stay in the app.

**A chat from a service** looks like every other one. Its picture carries the sign of the service, the title says its name below a private chat, and a screen reader hears it after the name. The bot is not among the people; a quiet line below them, "Also here: the connection to WhatsApp", leads to "Technical", which names everybody who is not listed and opens the chat with the bot. As soon as a stranger is in the chat, everybody is listed. Two chats of the same name are told apart by their services where that is enough, otherwise by the ID. Nothing is said twice: a row of the list and a found message have neither beside the sign of the service, only a screen reader and the head of the chat say it. Services without a sign of their own share the neutral one, so their name stands there. Somebody at a service who is the user themself can be marked with "This is me" on their page; "Technical" takes it back.

**A chat of Matrix itself** has a sign too: two square brackets in `mx`, drawn by us and never the trademark with its letter. It stands where chats of several services stand beside each other: in the list, at the top, in the search, in the title and where one chooses a chat. It is not there as long as every chat is one of Matrix and there is no mail account, because then it would stand on each and tell nothing apart; nor at people, requests and the own picture. At somebody whom one reaches in several ways its colour is always a part of the ring. "Sign for Matrix chats" in the account switches it off. A screen reader does not hear it: a chat without the name of a service is one of Matrix.

"Chats from other services" leads to the accounts of every service that is there, also of one without a chat yet: "No chats from there yet. Sign in". Below them one quiet line names the services that the app knows and of which there is no sign on the server.

"Chats from other services" in the account has the one switch that shows everything as Matrix has it, bots and all, and below it a switch for each service, which counts at once. It is there only for whoever has such a chat, and works at once behind the dialog. The chat with a bot is then in the list too and says "Only for the connection to a service" in place of its last message. A word in brackets at the end of a name, as bridges add it, gives the picture no letter.

**Technical** is behind the information symbol: program, bot, and what is said to the bridge. Whatever was entered shows there as "deleted". Here it also says what remains on the server and who else can read this chat.

## Lanes

Rules and data model: `docs/PLAN.md`, 5b.

| Part | Desktop | Phone |
|---|---|---|
| Column distance | 24 | 18 |
| Line: selected / other / single lane | 3 / 1.5 / 2; with more contrast 4 / 2 / 3 | same |
| Whole pixels | Selected and single to the nearest, other always down, at least 1 | same |
| Fork and join: corner radius / first piece below the middle of the node | 11 / 7 | 9 / 7 |
| End: corner radius / distance between bends / last straight piece | 11 / 10 / 6 | same |
| Start symbol / waiting at the upper edge | 22 / 20 | 20 / 16 |
| Node, with a free edge of 2 | 10 | 10 |
| Connector to the message | 1.5 at 40 % | same |
| From the last lane to the messages | 24 | 16 |

Lanes end like a metro map. The first column sits exactly above the first tab's symbol and runs straight down. Every other lane bends with two round corners and arrives centred on its symbol; the outermost lane bends first, so nothing crosses. Tabs keep the order of the columns. No slanted lines anywhere. When tabs run out of room, the unselected ones show only their symbol.

- **Lines** always have the full colour of their lane; a paler one would only look thinner and fall below the contrast. They lie on whole pixels of the screen wherever the list comes to rest. Where a screen draws a lane with a single pixel, its round parts are a little wider, or they would look paler than the rest.
- **One node for each block** of messages, tied to its first message, and one wherever a lane begins, branches off or ends. A lane that begins beside a message of another one, as when a draft takes up an old thread, has its symbol there. A thread leaves its message just below the node and comes back the same way, in two quarter circles. Where a lane has to bend across another, the crossed line has a small gap.
- **A line that stops without an end** runs out in three dots: it was found in older messages, and nobody knows yet whether it goes on.
- **When the start of a lane has scrolled away,** its symbol waits below the title, and the lines hang from it. A press leads to the first message; the menu of the tab does the same.
- **Where nobody wrote for six hours** in any lane, all lines are dashed beside the words "No messages for 9 hours". Where the day changes as well, both stand in one line. A chat without lanes shows no such words.
- **Room:** a chat without lanes has nothing of all this, not even an empty edge. The room comes with the first line, and its width changes only while the end of the chat is in view; further up it waits, and the words above the message say its thread. A message is as wide as without lanes as far as 24 stay free beside it, so most texts keep their lines.
- **The end:** the messages fade out above the bends. A bar above the tabs covers the bends, and the lines come out below it. A lane that has no line at the lower edge yet has none to its tab either.
- From right to left the lanes stand at the right, above the tabs, which begin there too.
- **Tabs** are at least 44 high and wide to the finger, 34 to the eye (40 on a phone), and grow with the text. The selected one is filled with the colour of its lane, the others have a trace of it. Colour never stands alone: there is the first letter or the symbol, the name, and the count of unread messages.
- Four of them fit into 360 px, also with 130 % text. Where even the symbols do not fit, the row scrolls and the selected one is in view.
- The row comes up from the field in `base` when the first lane opens. A new tab opens beside the others, one that ends closes. Every movement can be turned round on its way.
- The lanes that share a place stand behind "+3", with the sum of what is unread in them. It opens a list, in which those with something unread come first, then the latest. The one that is chosen there gets a tab.
- For the keyboard the row is one stop: arrows, Home and End go through it, Enter chooses, the menu key opens the menu. That menu leads to the first message and finishes the thread, on this device only.

### Ways to one person

Somebody who was joined out of several chats is one conversation. At first it looks like one chat, see below. With the lines it has a lane for each service.

| Part | Rule |
|---|---|
| Line and tab | In the colour of the service, its sign in place of a letter, also where the lane begins. The tab says "WhatsApp", with a number if there are two |
| Order | That of joining, whichever is open. Four have a place of their own; of more the last place is for all that are left, and a small line names the service above their messages |
| Chosen tab | Where the field writes: "Message on WhatsApp". Where that does not fit on one line, as in large text, the empty field has the name of the service alone, whole. Another one changes nothing but that; no message moves |
| Chosen again | Only this service, and once more all. The button at the title has its sign then |
| Colour of bubbles | As without lanes: whose message it is matters more than through what it came |
| Screen reader | Each message begins with its service, and has "Next message on this service" and "Previous message on this service" |
| Ring around the picture | In the list, at the top and in the title, and no sign on the picture: nothing covers a face. 1.5 wide, 2 beside the picture (`ServiceRing`), a part for each service in its colour, with gaps of 3. The service that is used most with this person begins at the top, the others follow clockwise. Two accounts of one service are one part, and if all ways are of one service, its single sign is there instead. The ring lies within the size of the picture, so every row keeps its edge, and in the title 3 inside the pill, or it would look like a broken edge of that. With more contrast it is 3 wide. It never turns, grows or fades: that of a request is grey and of many short pieces. Colour is not the only cue: the title names all services, and a screen reader says them in the list too |
| Opening | Begins with the service that is used most, or with the one of an unread newest message, and before both with one in which something was begun |
| One that does not come | After `moment` the others are shown, and never taken away again. Its lane and its tab are there, and a `LaneBar` at the title says "Not here yet: Signal" with "Try again", or the reason if it could not be opened. What comes later stands between what is there, and the message in the middle stays where it is |
| Writing and pins | "Signal" beside the orb below the newest message, whichever way is open, and both if somebody writes in two. Without lines its bubble has the light of that service as a message has, and with two only the names. That somebody writes on a hidden way is not shown. The count of pins is that of all ways, and their list has a heading for each service. A press chooses the way of that message |
| Signed out by the service | The lane stays, with all that was written. The tab and the switch say "Signal · Not connected", without a warning. Where the field writes there, the line above it leads to signing in, and so does the menu of the lane |

### One chat, or a line for each service

The lines say much, and all the time. So they are off until somebody wants them (wish of the maintainer, 2027-01-02): no line, no node and no room for them, and every bubble at its edge, as in any chat. What somebody chooses holds for all joined conversations on this device. Lines of threads stay, because nothing else says what they say.

| Part | Rule |
|---|---|
| Light | At the outer edge of each message, left for others and right for own ones, lies the colour of its service and runs out within 12, before the words begin: strong at the edge, gone in a soft curve. It follows the corners and the shape of a block, and stands still. It is one gradient in the shape that is there, without a blur or a layer. On a picture it is 7 wide, and a sticker has a glow beside its middle |
| On every ground | On what others write it has the colour of the service itself. On own bubbles that could be the colour of the ground, so there it is lighter, or darker on a light one, until it has 2.6 against all of them. With less transparency or more contrast it is a whole, narrow band |
| Hands | What looks like one chat is used like one, with and without lines: a menu, the quick symbols, a vote, a picture, a file or a quote of any message works at once, and by keyboard too. It goes to the way of that message and offers what that one can do. Only what needs the field, an answer or a change, takes it along to that way. What had been begun in the field stays there as a draft, and it is said where it waits. "Undo" brings back what was deleted in any of them |
| Never alone | Where the way changes nothing else is said in sight. The menu and the details of a message name the service, a screen reader begins with it, and a mail keeps the address above it. Where only one way is shown the button says it, and no message has a light |
| Button | Round, at the end of the row of the title, in every joined conversation. A press unfolds it, the title and its height stay. Holding it, or the other button of a mouse, shows or hides the lines at once |
| Switches | Out of the button, one below the other, with `pop`, each a little later than the one above it: one for each way in the order of the lines, and "Lines". Every sign stands in the line of the button. Nothing covers the conversation, so what a switch does is seen behind them, and they stay. A press beside them, the button, Esc and the step back fold them; what lies there can still be scrolled. They scroll themselves where there is no room |
| On and off | On is the sign on its colour. Off is a ring with a grey sign, grey words and a struck eye. What is new there has its number. Two of one service have their address or number below the name |
| Only one | Held, by the other button of the mouse or the menu key, and the same again for all. Quiet words below the switches say so. As soon as something is off, "Show all" stands below the others |
| Closed | The button says what is shown, and nothing else does: no bar, and no name on the messages (wish of the maintainer, 2027-01-02). If only one way is left, it has the sign of that on its colour; if several are, a point. What is new in the others has its number at the edge of the button. A screen reader hears each change once |
| State | The one of "Showing single lanes", with its rules: the last one stays, and so does one for which something stands in the field. An empty field goes on with a way that is shown, messages before mails, and whatever the field is led to is shown. |
| Field | Without lines the sign of the service stands before the words. A press offers all ways with the chosen one marked, holding it opens the menu of the way, and a pointer that rests on it looks at the way. It changes only where the text goes, never what is shown. Where nothing can be written on a way, the sign stands beside the sentence that says so |

With the lines a press on one still chooses, as above.

### Mails of a person

Somebody who was joined with a mail address has the mails between the messages, as one more lane.

- **A mail stands as in its own view:** a bubble with the subject where it is another one, its files, and what it answers. Above each block stands the address it came from, in the colour of the lane, and a sign if they are not confirmed. It is never a short card here.
- **Below each mail that is not confirmed it says so in words,** also that nobody has checked yet, in every mail of a block: it stands beside messages of which it is known who wrote them. The line of the list says it before the subject.
- **A mail with a false sender and spam never stand here,** give the line no words and no number, and are not answered from here. The details of the person have one quiet line then, "1 mail with a false sender", which leads to it among the unclear senders. If a mail turns out to be false while it is answered, the text stays and the field says that the mail is not here any more.
- **The lane is called "Mail"** and has the colour and the sign of mail. It stands behind the chats. Two of them are "Mail 1" and "Mail 2", and a screen reader says the address of each. If the person writes to several own accounts, each has its lane; the switch, the menu, the screen reader and the head of the field say which own address it is: "Mail to lea@example.net · from anna@example.org".
- **A mail stands there whole from its first frame on.** The newest ones are read before they are shown, which may take `late` at most. One that takes longer shows its stored beginning, already in the letters of its text, so only the rest comes below it.
- **Two fields, never one with a switch.** The one for a mail has its head, "Mail to lea@example.net" with the subject, and the one for messages its "Message on Signal". Each has its own text, its own files and its own button. What only one of them can is only there: subject, "To all" and files of a mail; voice, places, polls, sending later, reactions and changing of messages.
- **Only a press changes between them:** on the line, on "Reply" or "Answer this mail", or a key. Nothing that arrives does. A conversation opens with messages, also if the newest is an unread mail; only a mail that was begun, or opened itself, such as by its notice, opens the field for it.
- **If something stood in the field that goes,** a line above the new one says where it waits and what is written now: "Your mail to lea@example.net waits. You are writing a message on Signal now." A screen reader hears the second half with every change.
- **If the mail goes by itself,** because its account was removed, the field for messages comes without the keyboard. Whoever goes on typing sends nothing. A text that was begun there goes with the account, and the page that removes it says so before.
- **The address in the head is never covered:** in the largest letters, and above a keyboard, the text scrolls and the head stays.
- **The chat never waits for mail** longer than `moment`. What comes later stands between what is there, and the message in the middle stays where it is. The column for it is there from the beginning. Mail that cannot be read says so, with "Try again".

### Showing single lanes

Behaviour: `docs/PLAN.md`, 5b. The tabs are the control, so the chat gets no extra buttons; for the ways of a person it is the button at the title, see "One chat, or a line for each service". People read "thread" and "conversation".

| Part | Rule |
|---|---|
| Look | The pointer rests on a tab or a line for `look` (250 ms), or a finger stays on a tab. It ends when the pointer leaves, the finger lifts or a key is pressed; a held tab does not count as a tap. After a press it stays off until the pointer comes back |
| Only one | Choosing the selected tab again; once more shows all. While one is shown, the other tabs switch to theirs. Said once on each device: "Click again: Only this thread" |
| Menu of a lane | Right click on its tab or line, holding a tab for `held` (800 ms), or the menu key: only this one, hide or show, show all |
| One stays | The last one cannot be hidden, nor the one for which something stands in the field. An empty field goes to one that is shown |
| Hidden tab | Keeps its place and its count. No fill, a hairline, grey symbol, `textMuted`. The count keeps the colour of the lane, with "@" where the user is named and a warning sign where something was not sent. If nothing can be sent into threads, the lane of the field may be hidden: then its tab has a ring 2 wide |
| Single line | 2 wide, above the first tab, and it bends to its own tab. Hidden lanes leave no gap |
| `LaneBar` | Only for the lanes of a chat, and for a way that is not here. At the title, not one of the bars around the field: symbol, "Only the thread: Deposit" or "2 threads hidden", below it what is unread there, and "Show all". In the row of the title if there is room, else right below it. When it is tight, the button is only a cross. In the largest text, and where nothing stands below, the words take two lines; in the largest text only what is new stands below |
| Place | The message in the middle stays; if it goes, the closest one that is left. Going back without scrolling leads to exactly the same place |
| End of the chat | Who looks at the end sees the end of the lane, and gets back to the end |
| Short lane | If it fits, all of it is shown, and the held message gives way as far as needed |
| First message | A thread alone starts with the message it answers. A reply to that one stays in the thread. The line above each message that names the thread is left out, because the bar says it |
| Reading mark | While one lane is shown, the picture of the other person stands at the last own message that they have seen in it, which can be another one than in the whole chat. Only if their app reports it |
| What comes meanwhile | A hidden message is not read. It gives a notice as in any other chat, and counts in its tab, the bar and the list. If it names the user, or an own one was not sent, a toast says so and leads there. Shown again, the first new one has the line "New messages" above it; if it is out of view, a toast leads there, and its lane counts as unread until it was seen. Other lanes are read as always, and sending into one reads nothing in another |
| Voice messages | One that is hidden does not follow by itself |

A quote, a pin, a link, a hit or a notice shows the hidden lane it leads into, and that one stays shown. Leaving or locking the chat brings back all.

### A thread on its own

A thread shown alone is always the whole thread, also where the chat has not loaded it. Nothing else of the chat is loaded for it.

| Part | Rule |
|---|---|
| Threads of a conversation | A dialog like the pins, from the details of the chat, the menu of a tab and by shortcut. Newest answer first. Each row: the first words, the time of the last answer, what is unread, how many answers, "ended" if it has no tab and is over, and who wrote in it. The names come last, because the largest text cuts the end |
| Numbers | How many answers there are is said only if the server says it. "and perhaps others" stands behind the names if there can be more |
| Opening | Shows only this thread, and the field writes to it. A message that is searched for or named by a notice opens its thread if the chat is not loaded that far. If the field holds something, a toast offers it instead: nothing moves a text by itself |
| Where it begins | At its end. What is new and out of view is said by the toast for new messages |
| How much is here | Above the oldest message: a spinner while the server is asked, "Load older messages", or in plain words what is missing and why. What this device has is shown at once |
| Going back | As with every single lane, to where the chat was. A tab stays while the field writes to the thread |

A hit of the search says "Mira, in a thread", and so does the text of a notice, but only where notices may show words.

Chat bubbles of a thread carry a trace of the lane color (8 % light, 10 % dark), own ones too. Those of the main lane and of lanes that share a place stay as they are, and mail cards are neutral.

A screen reader does not see the lines. The first message of a thread says "A thread starts here", the last one of an ended thread that it ends, and every message has "Next message in this thread" and "Previous message in this thread", or the same for the conversation.

| Event | Motion | Reduced motion |
|---|---|---|
| First opening of a chat since the app was unlocked | Lanes grow top down into their tabs, nodes appear as the line passes (`grow`); text is readable at once | Final state |
| Sending | The message is there at once. A drop runs from the tab up its lane (`base`) and becomes the node; the line to the message follows (`fast`), and the lane swings by 3 at most within that row (`pop`). What goes on with a block has no node of its own, so nothing moves for it, nor for what was sent on another device | Final state |
| Thread finished | The lane curves into the main lane at its lower end, and the curve rises to the last message (`grow`). What is left below goes into the tab, which closes. If the thread goes on after all, it turns round where it is | Final state |
| Looking at a lane (pointer rests, tab held) | Messages of other lanes fade to 20 % (`fast`), nothing moves | At once |
| Showing or hiding the lines of the services | The lines come in from the edge, and the bubbles make room together with them (`base`). Back the same way. The message in the middle stays, and at the newest one the end stays. The light of the messages fades meanwhile (`fast`) | At once |
| Showing only one lane, hiding a lane | Its messages and lines fade (`fast`), then the rows close up around the message in the middle and the lanes glide aside with them (`base`). Back, the rows open first and what comes fades in at the end of that. If no message stays in view, the ones that go fade first and the others after them | At once |
| Switching the reply tab | The fill moves to the other tab, which gets its name back; line widths swap | Final state |

All of this is only painted: rows are at their last place at once, no message is built, laid out or drawn anew, and a press, a scroll or another change never waits. Whatever begins halfway goes on from what can be seen then.

## Window frame

There is no title bar. Content reaches the top edge and the window's controls float in the app's own top area. The system still knows the title.

| System | Controls |
|---|---|
| macOS | The real ones. The system draws and places them, never the app |
| Linux | Circles of 28, centred 36 from both edges. Side, order and selection follow the desktop; a tiling desktop gets none |
| Windows | Areas of 46 x 48 in the upper right corner; close turns red under the pointer |

- `WindowFrame` surrounds the whole app once, also the lock screen, and adds the controls to the safe area. Screens never ask for the platform.
- Columns side by side are each a `WindowColumn`, so only the one below the controls makes room.
- A row beside the controls is a `WindowRow`. It stands on their line: 26 below the edge on macOS, where the system decides, 24 on Windows, 36 on Linux and wherever nothing is beside it. Where the line is tight, the row is at most 44 high.
- The controls are translucent and hide nothing. What scrolls below them is blurred and covered by the layer at the top, down to `WindowSpace.bottom` at least.
- In a window that fills the screen the outer control reacts up to the corner.
- The upper 60 move the window wherever nothing else reacts. Whatever reacts there must change the pointer's shape; that is how the frame recognises it.
- Behind another window the controls lose their ground until the pointer comes. High contrast gives them an edge.
- The smallest window is 420 x 520.

## Keyboard

The palette, the shortcut editor, tooltips, `KeyCap` and the menu bar of the Mac read from the action registry. No component binds keys itself, and a change holds everywhere at once.

- The shortcut editor has one line that says what was just done. Two commands never share a combination: they swap, and the line says it. Keys that write a character, that text fields need or that the system keeps are refused with a reason. "Reset all" can be undone for five seconds.
- What another device has changed is said above the list, and below the name of each such command with the keys from before. "Bring back" takes all of those back, "Keep" ends the notice; it never goes by itself. With large letters on a narrow window the keys stand below the name.
- It opens with the keyboard in its filter. It records with a press on the keys and says so: Esc ends it, Backspace alone removes the shortcut. No command runs meanwhile.
- Letters mean what is printed on the key. On a keyboard without Latin letters they mean the place of the key. AltGr writes and is never a shortcut.
- On a phone the editor appears in the account dialog once a real keyboard was used. "Commands" stands there always, because a palette without keys needs a way in.

- On a Mac, Option writes characters. A key with a letter needs Command and Option there, elsewhere Alt alone. Moving with the arrows keeps Alt on both, except between lanes.
- `Alt+Enter` finishes the thread that the field writes to. It never sends, also where there is nothing to finish.
- "Undo" means what the visible toast offers, and nothing once it is gone. Taking back a message that was not sent has its own key and needs that message in focus.
- While a dialog or a menu is open, keys do nothing on the screen behind it.

## Reacting

Mouse: toolbar next to the message, or right click. Touch: long press. Double click adds a heart. Keyboard: focus the message, press Enter. The chosen emoji flies to its place; with reduced motion it is simply there. Six symbols come first, the plus opens all others with a search, the last used ones first and a row that leads to each group. Names and search words come with the app from the Unicode Consortium (`tool/generate_emoji.py`), nothing is asked of a server, and symbols that many systems cannot draw yet are left out. The picker says that reactions are not encrypted. An own reaction has a ring; a long press or right click on any shows who reacted. Where a service has no reactions, such as email, the control does not appear.

## Touch

A gesture is a shortcut, never the only way: each has a visible control or a menu entry, a command in the action registry and an action for screen readers.

| Gesture | Where | What happens |
|---|---|---|
| Swipe from the leading edge | Every screen that lies on another, dialogs with several pages | Back. The page follows the finger and the one below comes into view. Letting go decides by where the movement is heading, and it can be caught again at any time |
| System back | Android | The same step back, with the preview the system draws |
| Swipe a message towards the middle | Conversation | Reply. The message follows with resistance; a tick marks the point from which it counts |
| Swipe a chat to the right | Chat list | Read or unread. Pulled twice as far and across half of the row it becomes "To the top". The colour field shows symbol and name; undo follows |
| Swipe a chat to the left | Chat list | The row stays open with two buttons: "Mute" and "Delete", which is "Leave" for a group and "Hide" for a chat that a bridge has marked. Pulled over 56 % of its width, at least 48 beyond where it stays open, and from an open row 76 further, the outer one takes all of the room, a second tick says so, and letting go does it. The outer one is red (`swipeAway`), the other a quiet blue grey (`swipeMute`), and the words on both have 4.5. A setting makes the full swipe "Mute" or nothing; at first it deletes. Any touch elsewhere closes the row |
| Long press | Message, chat, lane tab | Menu, or the look at one lane |
| Long press | The button for the ways of a person; one of its switches | The lines; only this way |
| Rest, then drag | Chats at the top and at the end, chosen files | Another place in the order |
| Pull down | Sheets | Closes them, with the speed of the finger |
| Pull down | Chat list | Looks for new mail, see "Pulling down the list" |
| Drag the conversation down | Keyboard is open | The keyboard goes with the finger |
| Tap the status bar | iPhone, iPad | To the top |
| Pinch, double tap, pull away | Pictures | Zoom, and close back into the message |

- **Leading** means right in languages that run from right to left.
- The edge belongs to going back. Everything that moves sideways, such as the lane tabs, starts beside it.
- A direction is settled after a few pixels; scrolling always wins over a doubtful swipe.
- Nothing is sent by a swipe. One thing can be deleted by it: a chat of the list, all the way to the left, because the maintainer wants it so. It has to be pulled there. A quick flick only opens the buttons, a finger that slips on the open ones does nothing, and nothing leaves the device before "Undo" has stood there for all of its time. No other swipe deletes anything, and no other row may take this as an example. Unsaved input is kept, not asked about.
- Android goes back from both edges of the screen. Where the system says so, a row begins to move only beside them. A row with a request has no swipe: its buttons are there already.
- On the lock screen, and while the vault closes, no swipe leads back to content.
- **While the app is not in front, while it starts and while the system asks for the owner,** a phone shows only the head of the fox, 96 wide, in the middle of the ground of the window, without a word. The runner of iOS draws the same picture at the same place, in the look of the app, so nothing jumps from one to the other; only the launch screen can know no more than the look of the system. `COVER=write flutter test test/cover_test.dart` in `app` draws the pictures for iOS anew.
- Haptics mark the point from which a gesture counts, and a second one where a longer swipe does something else, and follow the system's setting.
- On the sheet of the first start and the lock no page moves aside. There the finger drives the change itself backwards: the words, the sheet, the landscape and the lanes go as far as the finger does, stay when it rests, and can be caught again.
- Reduced motion: the page still follows the finger, the rest is a short cross-fade.
- Touch targets are at least 44 x 44, also where the picture is smaller.
- On touch screens of Linux and Windows the same gestures work; a trackpad goes back with two fingers.
- `PageStack`, and `Sheet` for the first start and the lock, are the only places that know how to go back: the swipe, the back button, `Alt+G` (`Command+Option+G` on a Mac), Esc, the mouse's back button, two fingers and the system's step all end there. A screen says which pages lie on one another and what back means, or that it is not possible now.
- What lies on a page, such as the search in a chat, goes first: a step back closes only that. The swipe still takes the whole page, because the page follows the finger.
- The edge is 24 wide, plus the safe area. Where the system keeps the edge for itself, its own step is used instead.
- Letting go counts if the movement would come to rest beyond half of the way. The page changes only once it is out of sight; until then a swipe can be taken back. Another step back, or a touch on what is uncovered below, finishes it at once, so that nothing is lost by being quick.
- Only a page that a finger set in motion can be caught anywhere on it. While a page comes in after a tap, going back starts at the edge as always.
- What moves back and looks still takes touches again, even if its spring has not come to rest.
- A page below keeps its state but takes no focus, no touch and is not read out.
- Up to a width of 560 a dialog is a sheet at the lower edge with a handle, above it stands in the middle. Pulling closes the whole sheet, and only once the content of the page below the finger is scrolled to the beginning.
- The keyboard moves with the finger on iPhone and iPad. Elsewhere it closes when the finger reaches it.
- Tapping the status bar and `Ctrl+Home` or `Cmd+Home` do the same.
