# Prototype 15: libraries for mail

**Verdict: go for enough_mail**, its low-level IMAP and SMTP clients only, behind a layer of our own of about 1,000 lines. One criterion, OAUTHBEARER, fails with the version that is old enough today and is repaired in newer ones. **The checks around it** (DKIM, Public Suffix List, internationalised domains, character sets) go to established Rust libraries behind one small binding; for DKIM there is nothing for Dart. That binding ran on macOS and Linux, and its libraries need the maintainer's approval.

**The plan has to change in one point:** our own DKIM check asks the name server of the sender, who can learn from it when a mail was read. So it may not run because a mail was opened. See "What a DKIM check tells the sender".

The criteria were written on 27 December 2026, before any test, and are unchanged. One of them turned out to be too strict; that is said at the results.

## Question

Which libraries carry the mail client: IMAP and SMTP, the check of DKIM signatures, the Public Suffix List, addresses, internationalised domains, character sets and DNS? What do they not do, and is the answer a small layer of our own, a corrected copy as for the Matrix SDK, or another library?

## Pass criteria for IMAP and SMTP

Tested against `server/mail/`: Dovecot, a second Dovecot that announces neither CONDSTORE nor QRESYNC, Postfix, and servers that misbehave on purpose. "We" means the library together with what we put around it; what the library does alone is written down beside it.

| # | Criterion | Passes when |
|---|---|---|
| 1 | Licence and upkeep | Fits AGPL-3.0 and an App Store build, or the reason is recorded. A release within 12 months, the pinned version at least 14 days old, no open known vulnerability |
| 2 | Abilities of IMAP | IDLE, CONDSTORE, QRESYNC with VANISHED, MOVE, UIDPLUS, SPECIAL-USE, NAMESPACE each work against Dovecot, and the result equals what the server says when asked another way. LITERAL+ and UTF8=ACCEPT are used, or work without them |
| 3 | Signing in | Password with quotes, backslash and umlauts, XOAUTH2 and OAUTHBEARER, for IMAP and SMTP. A wrong password and an expired token fail within 10 s, and the connection says so |
| 4 | Folder names | Umlauts, Chinese, emoji, `&`, quotes, spaces and `%` survive creating, listing, selecting, renaming, with and without UTF8=ACCEPT |
| 5 | No change is lost | 1,000 random changes from a second connection are seen in all three ways of asking (QRESYNC, CONDSTORE, comparing); the mirror equals the server |
| 6 | Cut connections | 1,000 connections cut at random points, half of them inside a line or a literal: no call is open 10 s later, no unhandled error, and the mirror after connecting again equals the server. No result that was cut off is taken for complete |
| 7 | SMTP | A mail arrives byte for byte, also with lines of a single dot. Cut at every step: each result is "sent", "not sent" or "unknown", and never "not sent" for a mail that arrived |
| 8 | Silence | Every call ends by itself against a server that says nothing, says it slowly, or never ends; at most the set time plus 2 s |
| 9 | Cancelling | A running call is given up within 1 s, and the next one works on a new connection |
| 10 | A fixed amount of memory | A server that sends an endless line, an endless literal, endless responses, a literal said to be 4 GB, or brackets 1,000,000 deep costs at most 100 MB more than the process had, and is left within 30 s |
| 11 | TLS cannot be weakened | Wrong name, expired, unknown authority, TLS 1.1, STARTTLS missing, STARTTLS refused, and answers put in before the encryption: the call fails, and the server heard no name, password or token |
| 12 | No secrets outside | With a marker in password, token, subject, address, folder and file name: nothing printed and no text of an exception holds one |
| 13 | A wrong answer is not taken for a right one | Answers that cannot be read make the call fail instead of being skipped |

**Go** when all hold with a layer of at most 1,000 lines or a patch of at most 300. Otherwise the fallback: a binding to a library in Rust or C, compared below by facts.

## Pass criteria for the others

| Library for | Passes when |
|---|---|
| DKIM | Established and maintained, checks the examples of RFC 6376 and RFC 8463, refuses each of 1,000 changed mails, takes the key from us instead of asking the network itself, and has limits against many signatures |
| Public Suffix List | The official test vectors of the list pass; it is known how a new list reaches the app |
| Addresses | 40 written examples, ordinary and hostile, are read as expected, and none is read as another address than the server would |
| Internationalised domains | The conversion follows UTS 46; the official test file passes, or the difference is named |
| Character sets | All of the WHATWG list decode as Python or the web standard does; no input ends in an exception |
| DNS | A way to read TXT records exists on all five systems without choosing a server for the reader; it is written down who sees the question |

No limit is moved after the measurement. If one proves wrong, the result says so.

## Decisions

As of 27 December 2026. "Young" means less than 14 days old, so not allowed yet.

| Job | Decision | Version, licence | Upkeep | Proof |
|---|---|---|---|---|
| IMAP and SMTP | **[enough_mail](https://pub.dev/packages/enough_mail)**, `ImapClient` and `SmtpClient` only, behind our layer | 3.0.0 of 26 October 2026, MPL-2.0 | One main author (547 of about 600 commits), several contributors. A break from 2023 to 2025, very active since September 2026: a [security review](https://github.com/Enough-Software/enough_mail/pull/296), and faults repaired within days. 27 open issues. No entry in [OSV](https://osv.dev/list?q=enough_mail&ecosystem=Pub), but also no security policy | below |
| Settings of a provider, the high-level `MailClient`, `Discover` | **not used** | | `MailClient` (3,765 lines) keeps a state, reconnects and polls in its own way, which M4 to M6 need to control. `Discover` prints each address it tries and also asks over plain HTTP | read, not run |
| DKIM | **[mail-auth](https://github.com/stalwartlabs/mail-auth)** through a binding of about 200 lines | 0.17.1 of 7 December 2026, Apache-2.0 or MIT | Stalwart Labs, used in their mail server. Active, [security policy](https://github.com/stalwartlabs/mail-auth/security/policy), no open issue | below |
| Public Suffix List | **[psl](https://crates.io/crates/psl)** in the same binding: the list is compiled in | 2.1.277, MIT or Apache-2.0 | A new version every few days, following the [list](https://publicsuffix.org) | the list's own [73 vectors](https://github.com/publicsuffix/list/blob/main/tests/test_psl.txt) |
| Internationalised domains | **[idna](https://crates.io/crates/idna)** in the same binding | 1.1.0, MIT or Apache-2.0 | The Servo project; Rust's `url` rests on it | 6,394 of 6,394 lines of the Unicode [test file](https://www.unicode.org/Public/idna/latest/IdnaTestV2.txt), without those that hold half a character |
| Character sets | **[encoding_rs](https://crates.io/crates/encoding_rs)** in the same binding | 0.8.44, Apache-2.0 or MIT, and BSD-3 | Written for Firefox | 41 character sets, below |
| Addresses | enough_mail to show them; for "who really sent it" a strict rule on top, see limits | | | 40 fields, below |
| DNS | The system's own function on each of the five, about 100 lines, no package | | | macOS and Linux run |

**Fallbacks.** If the maintainer does not want Rust here: `public_suffix` 3.0.0 passes the same 73 vectors with the list as a file; enough_mail reads the common character sets, but no Japanese, Korean or Windows Baltic ones; there is no DKIM check, so mails without a trusted header stay `unverified`; and nothing for Dart converts domains as the standard says. If enough_mail is given up: [async-imap](https://github.com/chatmail/async-imap) (Delta Chat, 0.12.0, Apache-2.0 or MIT) in the same binding, but it has no QRESYNC, or [libetpan](https://github.com/dinhvh/libetpan) (C, 2.0.1 of November 2026, BSD), which has it but parses hostile input in C.

### Looked at and left

| Library | Why not |
|---|---|
| `enough_mail_plus` 2.3.3 | A fork by one of the contributors, whose changes also go into the original |
| `imap_client` 0.2.9 | Last release in 2020 |
| `mailer` 7.4.0 (MIT, active, widely used) | Sends only, opens its own connection, and is made for programs that send, not for a client that must know what became of a mail |
| `smtp` | Last release in 2018 |
| Packages for DKIM on pub.dev | None checks a signature: they ask a paid web service or read the DNS record. enough_mail can sign, not check |
| [OpenDKIM](https://github.com/trusteddomainproject/OpenDKIM) | Its last release is a beta; [CVE-2022-48521](https://nvd.nist.gov/vuln/detail/CVE-2022-48521) is fixed by distributions only. C |
| `go-msgauth` | MIT and active, but would bring the Go runtime into the app |
| `punycoder` 0.3.0 | 1,481 of 6,394 lines right; 149 good names converted wrongly or refused, because it knows no UTS 46 |
| `charset` 2.0.1 | Last release in 2023; wrong or missing for 12 of 41 sets |
| `dnsolve` 3.0.0 | Brings a compiled resolver without mobile systems; few users |

## Setup

- MacBook with M1 Max, macOS 27, Dart 3.14.2, Rust 1.100. Servers in containers on the same machine: [`server/mail/`](../../server/mail/README.md).
- The whole check, with 150 cuts for each way of asking, also ran in a Debian 13 container (arm64).
- Code: [`prototypes/mail_libraries/`](../../prototypes/mail_libraries/README.md). The memory was measured with a compiled program, one process for each server.
- No mail provider was contacted. The only question to a public server was for the TXT records of `example.org`.

## Results for IMAP and SMTP

| # | Criterion | enough_mail 3.0.0 alone | With our layer |
|---|---|---|---|
| 1 | Licence and upkeep | **pass**: MPL-2.0 names the AGPL as a permitted licence and applies file by file | It brings 6 packages that the app does not have yet: `basic_utils`, `encrypter_plus`, `pointycastle`, `asn1lib`, `enough_convert` and itself. The cryptographic ones serve functions we do not use |
| 2 | Abilities | IDLE, CONDSTORE, QRESYNC, MOVE, UIDPLUS, SPECIAL-USE, NAMESPACE work. LITERAL+ is not used; it waits for the server instead, which costs one round trip. A VANISHED during a FETCH is dropped | **pass** |
| 3 | Signing in | Password, XOAUTH2: pass. **OAUTHBEARER fails even with a good token**: it writes `u=` for the `a=` of [RFC 7628](https://www.rfc-editor.org/rfc/rfc7628), and stays silent when refused. Repaired in 3.0.2, by its source. No OAUTHBEARER for SMTP | **fails for OAUTHBEARER** with 3.0.0, but ends at once and says so. The rest passes |
| 4 | Folder names | Fails for `"`, `\` and folders inside a folder with an umlaut | **pass** without UTF8=ACCEPT, which is therefore never switched on: with it, the state of a folder cannot be read |
| 5 | No change is lost | | **pass**: 3 x 1,000 changes, compared 60 times with what Dovecot itself says, and after a change of UIDVALIDITY |
| 6 | Cut connections | | **pass**: 3 x 1,000 cuts, below |
| 7 | SMTP | Says "sent" when DATA is answered with 250, though the mail never went out; also in 3.0.4 | **pass** |
| 8 | Silence | Waits without end unless a time is given; after that time the late answer is taken for that of the next command | **pass** |
| 9 | Cancelling | Only by closing the connection | **pass**, by closing the connection |
| 10 | A fixed amount of memory | **fails**, below | **pass**: at most 42 MB |
| 11 | TLS cannot be weakened | Checks names and certificates; STARTTLS is not verified by the low-level client itself | **pass**: 18 tests; the server never heard a name or a password |
| 12 | No secrets outside | **fails**: prints lines of the server with its log switched off, and puts the server's words into exceptions | **pass** |
| 13 | A wrong answer is not taken for a right one | **fails**: a UID, a MODSEQ or flags that cannot be read are left out in silence | **pass** |

**A criterion that was too strict:** number 13 says that every answer that cannot be read must fail. [RFC 3501](https://www.rfc-editor.org/rfc/rfc3501#section-2.2.2) wants a client to ignore answers it does not know. So unknown kinds of answers are ignored, and only those on which the state of a folder rests must be right.

**What the layer is**, 996 lines, no patch: it opens the connection and does STARTTLS itself, before enough_mail sees anything; lets only whole answers of a bounded size through; checks FETCH and reads VANISHED and STATUS itself; ends the connection when anything is wrong, late or unreadable; and turns every error into a word from a fixed list. Its limit of 1,000 lines is all but used up. Reporting the faults upstream would let about 100 of them go.

### Cut connections

Each connection signed in, asked what changed, fetched mails in portions of 1,500 bytes, set a flag and was cut at a random byte by closing, resetting or falling silent. Another program changed the mailbox meanwhile.

| Way of asking | Cut | Ended as lost | Ended by our time limit | Slowest |
|---|---|---|---|---|
| QRESYNC | 1,000 | 913 | 87 | 1.8 s |
| CONDSTORE | 1,000 | 908 | 92 | 1.8 s |
| Comparing | 1,000 | 923 | 77 | 5.0 s |

No call stayed open, no error went unhandled, and the mirror was equal, contents included, at each of the 20 or more comparisons. The time limit for silence was 1 s in this test.

**SMTP**, cut after every single byte in both directions, 814 connections: 4 sent and arrived, 535 not sent and not arrived, 275 unknown, of which 37 had arrived. No mail that arrived was called "not sent", and none arrived twice.

### Memory

What a hostile answer to one FETCH costs. The library alone was stopped at 1,500 MB or after 30 s.

| Answer of the server | enough_mail alone | with our layer |
|---|---|---|
| Endless line | 20 MB in 30 s, but reading the whole line again for every piece | 4 MB, left after 24 ms |
| Brackets 1,000,000 deep | 170 MB | 0 MB, left after 5 ms |
| A literal of 100 MB | 555 MB | 0 MB, left after 5 ms |
| Literals of 1 MB without end | 970 MB in 30 s | 42 MB, left after 111 ms |
| Lists of 190,000 flags without end | 202 MB in 30 s | 28 MB, left after 27 ms |
| Empty literals without end | over 1,500 MB in 5 s | 4 MB, left after 9 ms |
| Short answers without end | over 1,500 MB in 17 s | 12 MB, left after 63 ms |
| Envelopes without end | over 1,500 MB in 11 s | 29 MB, left after 70 ms |
| `VANISHED 1:16000000`, 30 bytes | 269 MB | 0 MB, left after 4 ms |

Eight more kinds are in `lib/hostile.dart`; none cost more. **Two first limits were too wide** and the measurement showed it: 32 MB for each command cost 216 MB, because enough_mail holds the bytes several times, and 200,000 words for each answer cost 187 MB, because there can be many answers. Now it is 8 MB and 300,000 words for all answers to a command together. Other runs differed by up to 12 MB.

## Limits that later pieces must set

| What | Limit | Then |
|---|---|---|
| Line of an IMAP server | 1 MB | the connection ends; so do all the others |
| Literal | 1 MB; mails are fetched in portions of 512 KB | |
| One answer with its literals | 2 MB, brackets 100 deep | |
| All answers to one command | 8 MB, 20,000 answers, 300,000 words | |
| Mails asked about in one command | 5,000 for flags, 200 for envelopes; reckoned from the two limits above, not tried at this size | |
| Reply of an SMTP server | 64 KB | |
| Connecting, encrypting and greeting | 20 s together | |
| Silence in a command | 30 s | |
| One command | 5 min | |
| IDLE | ended and begun again after at most 29 min | |
| Mail checked for DKIM | 25 MB, 16 signatures, no `l=`, RSA from 1,024 bits | `unverified` |
| Names of keys asked for in one mail | 3, a proposal | the others count as not checked |

- **An honest server can pass them once:** the answer to `SELECT ... QRESYNC` cannot be divided. If more than 20,000 mails changed, the connection ends as "too much". M5 must then select without it and ask in portions (`UID FETCH ... CHANGEDSINCE`). Not tested.
- **After any broken connection only the mirror counts.** What the server tells without being asked, also in IDLE, is only a reason to ask. The stored state moves on only after SELECT and everything that followed was read.
- **A mail is `sent` only after 354 and a last 250.** From the 354 on, a lost connection means `unknown`.
- **A From that counts** has exactly one From header with exactly one address, whose domain converts by UTS 46. mail-auth says "pass" for a mail with a second From put in front (tested; [RFC 6376, section 8.15](https://www.rfc-editor.org/rfc/rfc6376#section-8.15)). Everything else is `unverified` at best.
- **A dead connection in IDLE** is noticed only when IDLE is ended. M5 needs its own rule for sleep and for a change of the network; nothing of that was tried.

## Results for the others

**DKIM.** The examples of RFC 8463 (Ed25519 and RSA) and RFC 6376 pass; the latter only after its spaces are put right, which the printed text has wrong. 11 mails signed by openssl, another program, come out right, with one exception: **mail-auth accepted an RSA key of 512 bits**, which anybody can break; [RFC 8301](https://www.rfc-editor.org/rfc/rfc8301#section-3.2) forbids it. The binding refuses it. SHA-1, an expired one, `l=`, a From that is not signed and a wrong `i=` are refused by the library. None of 1,000 mails changed in one letter passes. 10,000 signatures take 3 ms, 25 MB of body at most 50 ms, 5,000 damaged mails no crash.

- **It asks nobody.** The key is handed in; without one the binding answers with the name to ask for. This rests on the cache interface of the library, and a second safeguard gives its resolver no server.
- **How mature it is:** until version 0.17.0 of 3 December 2026 it accepted a signature that does not cover From. Researchers found it, and it was fixed at once. The [audits of 2023 and 2025](https://stalw.art/blog/security-audit-2025/) were of the whole mail server; we found none of this library alone.
- **Two choices for its cryptography.** Tested: the Rust ones (`rsa`, audited once; `ed25519-dalek`; and `ml-dsa`, never audited, for the coming DKIM2). [RUSTSEC-2023-0071](https://rustsec.org/advisories/RUSTSEC-2023-0071) on `rsa` is about secret keys, which we do not have. The other is AWS-LC, long in use at Amazon and strict about short keys: built on the Mac without trouble, 4.8 instead of 2.7 MB for one processor, needs a C compiler for every system. **Recommended: AWS-LC**, if it builds on all five.
- It always compiles a DNS client in, 210 packages in all, which we do not use.

**Addresses.** 40 fields, 15 of them made to mislead. enough_mail reads 29 and mail-parser, which comes with mail-auth, 33 exactly as RFC 5322 has it. The differences are missing comments, spaces, and broken fields that they read anyway. **Neither ever took the bank for the sender** where the standard says otherwise; `<bank@example.com> <evil@example.net>` is read as evil by one and as nonsense by the other, and must count as broken.

**Character sets.** Every character that Python can write, 41 sets:

| | encoding_rs | enough_mail 3.0.0 | charset 2.0.1 |
|---|---|---|---|
| All right | 36 | 26 | 28 |
| A few differ | 5: Big5 260 of 13,801, others up to 6 | 1: Big5 10 | 1: EUC-JP 1 |
| Wrong for more | 0 | 1: GB 18030 | 6 |
| Unknown | 0 | 13: Japanese, Korean, Thai, Hebrew, Baltic and Vietnamese Windows, UTF-16, Mac, DOS | 6 |

The few that differ are where Python and the web standard disagree. UTF-7 is unknown on purpose.

**Structure of mails** (for M7): both parsers bear 10,000 nested parts, 200,000 parts and a million headers in under 0.5 s; mail-parser needs a tenth of the time and stops at depth 64 and at 10,000 parts. M7 should compare it with enough_mail before it decides.

### DNS on the five systems

`dart:io` reads addresses only. Nothing is chosen for the reader: each system asks whom it always asks, so a VPN or an encrypted resolver stays in charge.

| System | Function | State |
|---|---|---|
| macOS | `DNSServiceQueryRecord` in `dns_sd.h` | run: `example.org` in 67 ms |
| iOS | the same | not run |
| Linux | `res_query` in glibc, with its own reader `ns_parserr` | run in a container against a server of our own; needs a line of C to tell "none" from "no answer" |
| Android | [`android_res_nquery`](https://developer.android.com/ndk/reference/group/networking), from Android 10 | not run; below 10 the answer is "not checked" |
| Windows | `DnsQuery_W` | not run |

Answers are not signed for most domains. Whoever controls the network can forge a key and with it a `verified`. A trusted header of the provider is therefore the better proof.

### What a DKIM check tells the sender

The question goes to the reader's resolver (router, provider, VPN or the encrypted one in the system), which sees the name of the sender's domain, and from there to the name server **of the sender**. The sender chooses the name in the question. In our test the mail for reader 4711 named the key `reader-4711`, and the sender's server saw exactly that. [RFC 6376, section 8.10](https://www.rfc-editor.org/rfc/rfc6376#section-8.10) describes it: one selector for each mail tells the sender when it was checked. It works like a tracking picture, with the resolver's address in place of the reader's.

Our rule is that the first request a mail causes is one a person asked for. So:

1. The trusted `Authentication-Results` header comes first and needs no request.
2. Without one the mail is `unverified`, with "Check the sender" as an action. A click may ask.
3. A setting for each account may check mails when they arrive, not when they are opened. Off by default, with a sentence that says what it tells whom. It still tells that a device was running, and roughly where.
4. A key is kept for the time its record says, and a mail is never checked twice.
5. Unsubscribing with one click (RFC 8058) needs the check, and that click allows it.

## Faults of enough_mail 3.0.0

`test/alone_test.dart` holds most of them and fails when one is gone. By their source, 3.0.4 of 25 December 2026 still has all but the first two.

1. OAUTHBEARER: `u=` instead of `a=`, and no answer to the refusal.
2. IDLE: ending it before it has begun.
3. SMTP: "sent" after 250 for DATA.
4. A list of folders keeps the backslashes in names; STATUS stumbles over a quote in a name; CREATE and RENAME encode only the last part of a path.
5. `{5}` alone on a line after another literal is taken for text.
6. FETCH: what cannot be read is left out in silence. VANISHED during a FETCH is dropped, and written out number by number elsewhere.
7. No limit for a line, an answer, or all answers; 128 MB for a literal, not to be changed from outside.
8. After a time limit the connection goes on in a wrong state.
9. Prints lines of the server with the log off.

## For the maintainer to decide

1. **enough_mail 3.0.x**, MPL-2.0, with five more packages. Recommended. Move to 3.0.4 or later from 8 January 2027 and run this again, before M4.
2. **A Rust library of our own** with mail-auth, psl, idna and encoding_rs. Recommended. mail-auth belongs into the table "Trusted libraries"; it lacks a review of its own, so it would come in with that note.
3. **No DKIM question on its own**, as above. Recommended.
4. **Reporting the faults** to enough_mail and the 512-bit key to mail-auth. Recommended; it needs the maintainer's account. The second one through their security contact.

## Not tested

- **Real providers.** Gmail and Microsoft differ from the standard in many small ways.
- The binding on iOS, Android and Windows. How it gets into the app's build is open.
- enough_mail 3.0.4, because it is young.
- A server that announces UTF8=ONLY, and addresses with an umlaut before the @ at a server that insists on SMTPUTF8: enough_mail does not announce it with DATA. Postfix took such a mail.
- Client certificates, proxies, NTLM, POP3, COMPRESS.
- A system that sleeps while connected, and a change of the network.
- More than one command at a time on one connection; the layer refuses it.
- Whether the old Dovecot configuration behaves like a real old server: it hides abilities, it does not lack them.
