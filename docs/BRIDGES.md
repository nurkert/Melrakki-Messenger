# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/bridges-dark.svg"><img src="../brand/headers/bridges-light.svg" alt="Bridges" width="830"></picture><rp>Bridges</rp>

A bridge connects your account here with another service, such as WhatsApp or Signal. It is a program that runs beside your Matrix server, is signed in at the service like one more device of yours, and passes messages on in both directions. You then read and write those chats in this app like all others.

This page is for people who use the app. Whoever runs the server finds the settings in the [guide for bridges](../server/BRIDGES.md). What nobody has tried with a real account yet is in the [open list](BRIDGES_OPEN.md), and that is a lot: **until now this was tested with a simulated bridge and invented services, not with real ones.**

## What you need

- A Matrix server with a bridge for the service. Either you run it, or somebody you trust does. The app brings no bridge along. Public servers usually have none for you.
- An account at the service, and mostly the phone on which you use it.
- If the bridge has made no chat for you yet: one tap, see [The first sign-in at a new bridge](#the-first-sign-in-at-a-new-bridge).

## Showing the chats

When the app finds bridges on your own server, a card above your chats says "Your server is connected to other services". Press it, look at the ticks, and press "Show them". What has a tick then looks like your other chats. Nothing is sent to anybody by this, and you can take it back.

What stands under "Not certain" has no tick. Look at each one first, and say yes only if you know that it is yours. If unsure, ask whoever runs the server.

Later you find all this in your account under "Chats from other services".

### The first sign-in at a new bridge

A bridge that has made no chat for you yet does not show by itself.

1. Open "Chats from other services" in your account and press "Look for connections". The app asks your own server once for each usual name of such a bridge. It writes to nobody.
2. What it finds stands under "Found by name", without a tick, because a name alone does not show what is behind it. Open it, read what speaks for and against it, and press "Use it all the same" only if you know that it is yours.
3. The page of the service opens. Press "Sign in".

If nothing is found, the bridge may have another name. "Enter an address" then takes the full address of its bot, such as `@name:example.org`. Enter only one that you have from whoever runs the bridge. If it is on another server, that server gets what you write there and the key to your account at the service, and the app says so.

### Several bridges for one service

Each has a line of its own with your account there, the number of its chats or "Never used", and its address below. The page of a service says which one it is about. In "New chat" each has a line of its own too, and the one that you press is used.

## Connecting an account

Open your account, then "Chats from other services", then the line with the name of the service. There are your accounts at the service, and "Sign in". The app begins with one way; "Another way" shows the others that your bridge offers.

Some services do not like this. The app says so before you begin: LinkedIn and Discord forbid it in their rules and may restrict or close your account. Instagram and Messenger sometimes ask whether it is really you.

### On the page of the service (Instagram, Messenger)

1. Press "Sign in". The page of the service opens in a window of the app. Its address stands above it.
2. Sign in there as usual, also with a code if the service asks for one. If you have to fetch the code from another app, the page stays open for three minutes.
3. The window closes by itself when you are signed in. The app does not read your password.

This works on an iPhone or iPad with iOS 16 or later, on a Mac with macOS 13 or later, and on Linux. On Android and Windows no such page opens. There the app offers name and password if your bridge can do that, or names a device on which the page works. Once is enough: the chats appear on all your devices.

### With your telephone number (WhatsApp, Telegram)

1. Choose "With your telephone number" and write it with the code of the country, for example +49.
2. **Telegram** sends you a code. Enter it in the app, and your password there if you have set one.
3. **WhatsApp** works the other way round: the app shows a code, and you enter it in WhatsApp on your phone.

On a phone, stay in the app until it is done: leaving it ends the sign-in. For WhatsApp you need the other app in between, so sign in on a computer.

### With a code to scan (Signal, WhatsApp, Telegram)

1. The app shows a square code.
2. Open the service's app on your phone, look in its settings for linked devices, and add one.
3. Point the camera at the code. If a new code comes, it takes the place of the old one.

**A phone cannot scan its own screen.** If the service's app is on the same phone, open this app on a computer or on a second phone, sign in to the service there, and scan that screen. Signal has no other way. Scanning a photo of the code does not work yet, because leaving the app ends the sign-in.

### With name and password (LinkedIn)

Enter both, and then the code if LinkedIn asks for one. Both go to your server, which signs you in with them. LinkedIn's own page can be used on Linux only.

### When it is done

The app says "connected" only when the bridge lists the account. Your chats then appear one after the other. The service may tell you about a new sign-in: that is your server.

## New chats

"New chat" also asks the services you have connected. Write a number with its country, a name, a user name or a link; the table below says what each takes. The service learns whom you look for once you tap its line, not before. A group stays within one service.

## Blocking, requests and quiet chats

- **Ignoring somebody** counts only here. In a private chat, where the bridge says that it can block, the app asks each time: "Only here" comes first, and "Block on … too" is a choice of its own. It says that it worked only once the bridge has said so. If the bridge says nothing, look in the service's own app; nothing is tried again by itself. LinkedIn's block cannot be taken back from here. In a group nobody can be blocked at the service.
- **A request** from somebody you have not let in at the service says so above the field, where the bridge knows it (Signal, Instagram, Messenger, LinkedIn). Writing back accepts it. "Accept" without writing is there where the bridge can do it.
- **Quiet chats** stand folded at the end of the list. Put a chat there from its menu. A new message does not bring it back, but one that names you does, and so does one of yours that did not arrive. Chats that you have archived in WhatsApp arrive there only if the server passes it on, see the [guide for the server](../server/BRIDGES.md#double-puppeting). The mark is Matrix's own for low priority, so your server can read which chats are quiet.
- **A chat that its bridge has replaced** goes to the quiet ones too, and leads to the new one.

None of this was tried with a real service. The simulated bridge has taken blocks and requests.

## What the signs mean

| What you see | What it means |
|---|---|
| "arrived at Signal" | The service has your message. It does not say that the person has it on their phone, or has read it |
| "Sent", without a word about the service | Your server has it. The bridge says nothing about what came after. Many do not, see the [guide](../server/BRIDGES.md#say-what-became-of-a-message) |
| "Is being passed on to Signal …" | The bridge tries again by itself. You do not have to do anything |
| "Not sent to Signal" | The service does not have it. The message says why and what helps, and mostly has "Send again" |
| "Perhaps not sent to Signal" | Nobody knows. Look in the service's own app before you send it again, or it can stand there twice |
| "The change is not at Signal" | People there still read the former words |
| "Still there at Signal" | It is deleted here, but not there |
| "Does not reach Signal yet" | The bridge cannot read what you write, because a setting is missing. "What to do" has the text for whoever runs the server |
| "Not connected" | No account of yours is signed in there now. Nothing comes, and nothing you write arrives |
| "It came through your connection to Signal" | In the details of a message: it is encrypted up to the bridge, which can read it. The app can tell that the bridge sent it, not that the person did |

## Who can read along

- **Whoever runs your server can read these chats.** The bridge has to open every message to pass it on. The encryption reaches up to the bridge, and from there it is that of the service. That is less than in a chat between two people on Matrix, and the app never calls it the same.
- **The bridge is signed in as you.** Whoever controls it can write in your name at the service. Use a bridge only on a server you trust.
- **The service** sees what it sees in its own app.
- **Your server** also sees names of chats and people, who writes when, and what the bridge reports about a message. These are not encrypted.
- **What you enter to sign in** goes to the bridge in an encrypted chat for the two of you, and the app deletes it there afterwards. If it cannot, it says so. The bridge keeps the session as long as you are signed in.

To sign out, open the info of a chat from that service and choose "Your account at …", or go to "Chats from other services" in your account. Then open the account there. If you sign out in the app, your server ends the sign-in at the service. Normally the chats stay here. You can also end it at the service, in its list of linked devices, or by writing to the bot; the app notices that too.

Nothing new comes into the chats of an account that is signed out. The app offers to hide them until you sign in again. The search still finds them, nothing is deleted, and the page of the service shows them again.

## What works where

From the descriptions of the services that come with the app. They were taken from the source of the bridges, not tried. If your bridge says something else about a chat, the app goes by that. Your server may take smaller files than the service.

| | Sign in | Start a chat with | New group | Join by link |
|---|---|---|---|---|
| WhatsApp | Code to scan, number | Number | Yes | Yes, says the name of a group first |
| Signal | Code to scan | Number, user name, link | Yes | No. The link opens in Signal, the chat then appears here |
| Telegram | Code to scan, number | Number, user name, link | Yes | Yes, does not say before where the link leads |
| Messenger | Page, name and password | A search for the name | Yes, at least two others | No |
| Instagram | Page, name and password | A search for the name | Yes, at least two others | No |
| LinkedIn | Name and password, page on Linux | A search for the name | Yes, at least two others | No |
| Discord | Not possible now, see below | No | No | No. The link opens in Discord |

| | Change a message | Delete for all | Polls | Places | Longest text | Largest file |
|---|---|---|---|---|---|---|
| WhatsApp | 15 minutes | 2 days | Yes | Yes | 65,536 characters | 2,000 MiB |
| Signal | 1 day, 10 times | 1 day | Yes | In another form | 65,536 | 100 MiB |
| Telegram | 2 days in private chats | Yes | Groups only | Yes | 4,096 | 4,000 MiB, pictures 10 MiB |
| Messenger | 15 minutes, 5 times | Yes | Groups only, several answers | No | 20,000 | 100 MB |
| Instagram | 15 minutes, 5 times | Yes | Groups only, several answers | No | 1,000 | 25 MB, no caption |
| LinkedIn | 1 hour | 1 hour | No | No | 8,000 | 20 MiB |
| Discord | Yes | Yes | No | No | 4,000 | Not known |

Replies and reactions work at all of them. WhatsApp, Signal, Messenger and Instagram take one reaction from each person, Telegram up to three. None has threads except Discord. Where a service takes no poll or place, the app sends the poll as text and the place as a link to a map, and says so before. Stickers go to LinkedIn and Discord as pictures.

### What does not work, and why

| | Why |
|---|---|
| **Discord** | The bridge 0.7.7 answers without encryption, so your server could read every code. The app does not sign in with it. Channels of Discord's servers cannot be chosen in the app either |
| **Your yes on all devices** | Each device asks for itself which bridges it may show like other chats |
| **Older messages** | You see what the bridge brought along when it made the chat. The app cannot fetch what is older |
| **Leaving a group there, muting and archiving there** | From here you cannot. Taking a chat out of the list normally leaves you in the group at the service, and a chat that you mute or move to the quiet ones here stays as it is there. The bridge does not pass that on, or only if its server is set up so, which the app cannot see. Do it in the service's own app |
| **Names from your contacts** | On iPhone, iPad and Mac the app can use them if you switch that on. It needs the telephone number, and the bridge does not always name one: WhatsApp now has people without it, and Instagram has none. Then you choose the contact yourself. On Android, Linux and Windows you see the name that the bridge gives |

## When something goes wrong

| What happens | What to do |
|---|---|
| "Does not reach … yet" | Press "What to do". If you run the server, set what stands there. If not, send the message to whoever does. What you wrote before can then be sent again |
| "… has signed you out", or "Not connected" | Open the connection and sign in again **with the same account**. Your chats stay. Another account takes the place of this one |
| The service wants something in its own app | Do that first. Signing in again here does not help |
| The service lets nobody in for a while | Wait some hours, and do not try again at once |
| The security check does not appear or does not go on | Finish it in the service's app or in a browser, then start again |
| "The connection does not answer" | The bridge is perhaps not running. Ask whoever runs the server |
| "The connection to … has changed" | Somebody may have set it up anew. If nobody told you, ask first. Until you have looked at it, its chats show everybody in them, and the app sends its bot nothing |
| "… messages cannot be read on this device", in old chats on a new device | Open the app on an older device and leave it open for a moment. If the backup is on, the keys then come by themselves. The bridge gives old keys to its admins only, and nobody should become one for that |
| You are listed twice in a group | Open the person that is you, and press "This is me" |
| Your message stands there twice | It was sent again although the first one had arrived. Delete one |

Never give anybody your recovery key for this. No service and no bridge needs it.
