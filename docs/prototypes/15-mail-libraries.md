# Prototype 15: libraries for mail

**Verdict: go for enough_mail**, its low-level IMAP and SMTP clients only, behind a layer of our own. Two criteria do not hold as they were written: OAUTHBEARER fails with the version that is old enough today and is repaired in newer ones, and the layer has 1,157 lines where at most 1,000 were allowed. Why we go on all the same stands under "The layer is larger than it should be". **The checks around it** (DKIM, Public Suffix List, internationalised domains, character sets) go to established Rust libraries behind one small binding; for DKIM there is nothing for Dart. Its libraries need the maintainer's approval.

**Open: a change to the plan.** Our own DKIM check asks the name server of the sender, who can learn from it when a mail was checked. We propose that it never runs because a mail was opened. See "What a DKIM check tells the sender" and the proposals at the end; `docs/PLAN.md` is unchanged.

The criteria were written on 27 December 2026 and are in a commit of their own before the tests. They are unchanged. One of them turned out to be too strict; that is said at the results. A separate review then attacked the layer; what that found is under "Found in the review".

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
| IMAP and SMTP | **[enough_mail](https://pub.dev/packages/enough_mail)**, `ImapClient` and `SmtpClient` only, behind our layer | 3.0.0 of 26 October 2026, MPL-2.0 | **One person** wrote 547 of about 600 commits and alone can publish. One release between December 2023 and October 2026; very active since September 2026, with contributions of several others taken in within days. In that month the author [reviewed its security himself](https://github.com/Enough-Software/enough_mail/pull/296) and repaired serious faults, such as a mail that could end early and go on as commands. None of them was published as an advisory: there is no entry in [OSV](https://osv.dev/list?q=enough_mail&ecosystem=Pub), no security policy and no private way to report, so an empty list proves nothing and we have to read the changelog. 27 open issues | below |
| Settings of a provider, the high-level `MailClient`, `Discover` | **not used** | | `MailClient` (3,765 lines) keeps a state, reconnects and polls in its own way, which M4 to M6 need to control. `Discover` prints each address it tries and also asks over plain HTTP | read, not run |
| DKIM | **[mail-auth](https://github.com/stalwartlabs/mail-auth)** through a binding of about 300 lines, with mail-parser | 0.17.1 of 7 December 2026, Apache-2.0 or MIT | Stalwart Labs, used in their mail server. Nearly all by one person, who alone can publish; a release every one or two weeks, so ours is always some behind. [security policy](https://github.com/stalwartlabs/mail-auth/security/policy), no open issue | below |
| Public Suffix List | **[psl](https://crates.io/crates/psl)** in the same binding: the list is compiled in | 2.1.277, MIT or Apache-2.0 | One owner. A new version every few days, following the [list](https://publicsuffix.org) | the list's own [73 vectors](https://github.com/publicsuffix/list/blob/main/tests/test_psl.txt) |
| Internationalised domains | **[idna](https://crates.io/crates/idna)** in the same binding | 1.1.0, MIT or Apache-2.0 | The Servo project; Rust's `url` rests on it, 360 million downloads in 90 days | 6,394 of 6,394 lines of the Unicode [test file](https://www.unicode.org/Public/idna/latest/IdnaTestV2.txt), without those that hold half a character |
| Character sets | **[encoding_rs](https://crates.io/crates/encoding_rs)** in the same binding | 0.8.44, Apache-2.0 or MIT, and BSD-3 | Written for Firefox by one person at Mozilla | 41 character sets, below |
| Addresses | mail-parser in the same binding for "who really sent it", with a strict rule on top, see limits; enough_mail is fooled once, below | | | 40 fields, below |
| DNS | The system's own function on each of the five, about 100 lines, no package | | | macOS and Linux run |

**Fallbacks without Rust.** `public_suffix` 3.0.0 passes the same 73 vectors with the list as a file; enough_mail reads the common character sets, but no Japanese, Korean or Windows Baltic ones; there is no DKIM check, so mails without a trusted header stay `unverified`; and nothing for Dart converts domains as the standard says.

**Fallbacks for enough_mail**, none of them tried:

- **[imap-codec](https://github.com/duesee/imap-codec)** (MIT or Apache-2.0) in the same Rust binding. It only reads and writes the protocol, has CONDSTORE and QRESYNC, is fuzzed, and was not looked at in the first round. Its connection, and all of our layer's times, would be ours. Also mostly one person, and 2.0 is an alpha. For sending: [lettre](https://github.com/lettre/lettre) (MIT) or mail-send (Apache-2.0 or MIT).
- [async-imap](https://github.com/chatmail/async-imap) (Delta Chat, 0.12.0, Apache-2.0 or MIT) has more people behind it, but no QRESYNC.
- [libetpan](https://github.com/dinhvh/libetpan) (C, 2.0.1 of November 2026, BSD) has QRESYNC but parses hostile input in C.

How real that is: nothing outside of `imap.dart` and `smtp.dart` may name a type of enough_mail. Then a change costs these two files and their tests, which already exist; we reckon with weeks, not days. If the author stops, a corrected copy is allowed by the licence and keeps us going meanwhile. M4 has to keep that border: today `run` still hands out enough_mail's client.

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
- The comparison of the libraries that were left ran at commit `de14c9cc` and once more in the review, with the same numbers; its script is not kept.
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
| 7 | SMTP | Says "sent" when DATA is answered with 250, though the mail never went out; also in 3.0.4. Says "refused" after a second 354, though it did. Leaves single CR and LF in a mail | **pass**, also with every kind of last answer. If one of several recipients is refused, the mail goes to nobody, and which one it was is not told |
| 8 | Silence | Waits without end unless a time is given; after that time the late answer is taken for that of the next command | **pass** |
| 9 | Cancelling | Only by closing the connection | **pass**, by closing the connection |
| 10 | A fixed amount of memory | **fails**, below | **pass**: at most 39 MB |
| 11 | TLS cannot be weakened | Checks names and certificates; STARTTLS is not verified by the low-level client itself | **pass**: 18 tests; the server never heard a name or a password. If a server goes silent in the middle of the TLS handshake, the call ends in time, but `dart:io` cannot close that connection: it stays until the server or the system ends it |
| 12 | No secrets outside | **fails**: prints lines of the server with its log switched off, and puts the server's words into exceptions | **pass** |
| 13 | A wrong answer is not taken for a right one | **fails**: a UID, a MODSEQ or flags that cannot be read are left out in silence | **pass** |

**A criterion that was too strict:** number 13 says that every answer that cannot be read must fail. [RFC 3501](https://www.rfc-editor.org/rfc/rfc3501#section-2.2.2) wants a client to ignore answers it does not know. So unknown kinds of answers are ignored, and only those on which the state of a folder rests must be right.

**What the layer is**, 1,157 lines, no patch: it opens the connection and does STARTTLS itself, before enough_mail sees anything; lets only whole answers of a bounded size through; checks FETCH and SEARCH and reads VANISHED and STATUS itself; ends the connection when anything is wrong, late or unreadable; and turns every error into a word from a fixed list.

### The layer is larger than it should be

The criterion allowed 1,000 lines, and the first version had 996. The repairs of the review brought it to 1,157. By the letter that means the fallback. We still recommend enough_mail, for these reasons, and the maintainer may see it differently:

- Most of the layer (`wire.dart`, times, "sent" or "unknown", errors without words of the server) would be needed around every library, imap-codec most of all.
- About 150 lines work around faults of enough_mail and go when they are repaired there.
- What the number was to warn of is true, though: **enough_mail guesses where a strict parser would refuse**, so everything it is asked must be looked at first. A new command in M5 or M6 needs its own look at its answers. If that grows by some hundred lines more, imap-codec is the better choice, and M4 is the last cheap moment to change.

### Found in the review

Each was shown by a test that failed (`test/attacks_test.dart`), then repaired.

| Fault | What it did |
|---|---|
| Only bytes from the server counted as life | Every mail that took longer than 30 s to send ended as "unknown", and every upload to "Sent" as lost: about 10 MB at 3 Mbit/s. An SMTP server also had only 30 s to answer a whole mail; [RFC 5321](https://www.rfc-editor.org/rfc/rfc5321#section-4.5.3.2) asks for 10 minutes |
| A second 354, or another strange last answer after the mail | "Not sent", though the server had all of it: the mail could have gone out twice. 150 was "sent" |
| A change of another mail while the bytes of one were fetched | An ordinary event; the connection ended as "unreadable". Bytes of another mail, or more than asked for, were taken |
| Ranges in COPYUID and ESEARCH | 200 letters cost 5.6 GB and stood still for 34 s |
| A space before the star, small letters | Went past every check; enough_mail cuts the space off |
| SEARCH with a word it cannot read, SEARCH without an answer, SELECT without UIDNEXT | The mails that were missing looked deleted |
| Each command kept its result until the connection ended | Memory grew with every fetch |
| Line ends in a flag, a search or the part of a FETCH | A second command could go in. Nothing in the prototype puts foreign text there |
| Single CR or LF in a mail | Some servers take a dot between them for its end. A quoted mail could have sent another one in our name |
| The end of IDLE without an answer | Was called a refusal, and the connection went on |
| Another command during IDLE, folders whose names come as literals, 8 bits to a server that does not take them | Sent, wrong name, sent |

`test/random_test.dart` plays servers at random with a seed; every seed can be played again. In the long run:

- 20,000 servers that were right, but whose mails held texts made to look like answers, in every way of writing them, cut into random pieces: flags, sizes and bytes came out as they were meant.
- 24,000 servers with broken, repeated and mixed up answers: every call ended, the slowest after 0.5 s with a limit of 0.4 s for silence. Nothing went unhandled or was printed.
- 20,000 SMTP servers with replies at random: no mail that a server had taken was "not sent", and none was "sent" that it had not.

38 safeguards were taken out one by one. In the first round 11 of them were missed by the tests: three were not needed and are gone, the others got a test, and now each is noticed.

### Cut connections

Each connection signed in, asked what changed, fetched mails in portions of 1,500 bytes, set a flag and was cut at a random byte by closing, resetting or falling silent. Another program changed the mailbox meanwhile.

| Way of asking | Cut | Ended as lost | Ended by our time limit | Slowest |
|---|---|---|---|---|
| QRESYNC | 1,000 | 873 | 127 | 5.0 s |
| CONDSTORE | 1,000 | 907 | 93 | 1.7 s |
| Comparing | 1,000 | 899 | 101 | 5.0 s |

No call stayed open, no error went unhandled, and the mirror was equal, contents included, at each of the 20 or more comparisons. The time limits were 1 s for silence and 5 s for connecting. These are the numbers after the repairs; before them they were much the same.

**SMTP**, cut after every single byte in both directions, 814 connections: 4 sent and arrived, 535 not sent and not arrived, 275 unknown, of which 37 had arrived. No mail that arrived was called "not sent", and none arrived twice.

### Memory

What a hostile answer to one FETCH costs. The library alone was stopped at 1,500 MB or after 30 s.

| Answer of the server | enough_mail alone | with our layer |
|---|---|---|
| Endless line | 20 MB in 30 s, but reading the whole line again for every piece | 7 MB, left after 32 ms |
| Brackets 1,000,000 deep | 170 MB | 1 MB, left after 6 ms |
| A literal of 100 MB | 555 MB | 0 MB, left after 5 ms |
| Literals of 1 MB without end | 970 MB in 30 s | 29 MB, left after 179 ms |
| Lists of 190,000 flags without end | 202 MB in 30 s | 29 MB, left after 28 ms |
| Empty literals without end | over 1,500 MB in 5 s | 1 MB, left after 5 ms |
| Short answers without end | over 1,500 MB in 17 s | 12 MB, left after 87 ms |
| Envelopes without end | over 1,500 MB in 11 s | 39 MB, left after 87 ms |
| `VANISHED 1:16000000`, 30 bytes | 269 MB | 0 MB, done after 5 ms |
| As many bytes, words or envelopes as the limits allow, and a proper end | not measured | 28, 38 and 30 MB, read in at most 99 ms |

Eight more kinds are in `lib/hostile.dart`; none cost more. **Two first limits were too wide** and the measurement showed it: 32 MB for each command cost 216 MB, because enough_mail holds the bytes several times, and 200,000 words for each answer cost 187 MB, because there can be many answers. Now it is 8 MB and 300,000 words for all answers to a command together. Other runs differed by up to 12 MB.

## Limits that later pieces must set

| What | Limit | Then |
|---|---|---|
| One answer of an IMAP server with its literals | 2 MB, 2,000 literals, brackets 100 deep; mails are fetched in portions of 512 KB | the connection ends; so do all the others |
| All answers to one command | 8 MB, 20,000 answers, 300,000 words; ranges for at most 300,000 numbers | |
| Mails asked about in one command | 5,000 for flags, 200 for envelopes; reckoned from the two limits above, not tried at this size | |
| Line of an SMTP server | 64 KB, 20,000 lines | |
| Connecting, encrypting and greeting | 20 s together | |
| Silence in a command, in both directions | 30 s | |
| One command | 5 min, and 1 s more for every 8 KB we send | |
| Answer of an SMTP server to a whole mail | 10 min | `unknown` |
| A whole mail | not limited here: a server can add to it portion by portion without end. M5 must hold it to its RFC822.SIZE and to a limit of its own | |
| IDLE | ended and begun again after at most 29 min | |
| Mail checked for DKIM | 25 MB, 16 signatures, no `l=`, RSA from 1,024 bits | `unverified` |
| Names of keys asked for in one mail | 3, a proposal | the others count as not checked |

- **An honest server can pass them once:** the answer to `SELECT ... QRESYNC` cannot be divided. If more than 20,000 mails changed, the connection ends as "too much". M5 must then select without it and ask in portions (`UID FETCH ... CHANGEDSINCE`). Not tested.
- **After any broken connection only the mirror counts.** What the server tells without being asked, also in IDLE, is only a reason to ask. The stored state moves on only after SELECT and everything that followed was read.
- **A mail is `sent` only after 354 and a last 2xx, `not sent` only before its first byte or after a last 4xx or 5xx.** Everything else is `unknown`, and the connection ends. M12 has to encode mails so that they need no 8 bits, has to find out which recipient was refused, and should show that a server is still thinking.
- **UIDNEXT can be large.** Asking in portions of 5,000 UIDs up to 4,294,967,295 never ends in practice. M5 should ask by places in the folder instead.
- **A From that counts** has exactly one From header with exactly one address, whose domain converts by UTS 46. mail-auth says "pass" for a mail with a second From put in front (tested; [RFC 6376, section 8.15](https://www.rfc-editor.org/rfc/rfc6376#section-8.15)). Everything else is `unverified` at best. That field is read by mail-parser, not by enough_mail.
- **A signing domain that counts** belongs to somebody: `co.uk` or `github.io` in `d=` is on the Public Suffix List and matches nobody. Without this rule whoever holds the key of a suffix would speak for all domains below it.
- **What is shown must be signed.** A pass covers the body and the headers in `h=`, each only as often as it is named there. A subject, a Reply-To or a Content-Type that is not signed, or a second one, can come from anybody on the way, and the signature stays good (tested). The binding names them as `uncovered`. We propose for M9: From and Subject must be covered for `verified`; whatever else is not gets no weight. Content-Type is harder: with another one the same body can read differently, but some large providers are said not to sign it, so M9 has to look at real mails first.
- **A dead connection in IDLE** is noticed only when IDLE is ended. M5 needs its own rule for sleep and for a change of the network; nothing of that was tried.

## Results for the others

**DKIM.** The examples of RFC 8463 (Ed25519 and RSA) and RFC 6376 pass; the latter only after its spaces are put right, which the printed text has wrong. 14 mails signed by openssl, another program, come out right, with one exception: **mail-auth accepted an RSA key of 512 bits**, which anybody can break; [RFC 8301](https://www.rfc-editor.org/rfc/rfc8301#section-3.2) forbids it. The binding refuses it. SHA-1, an expired one, `l=`, a From that is not signed and a wrong `i=` are refused by the library. None of 1,000 mails changed in one letter passes. 10,000 signatures take 3 ms, 25 MB of body at most 50 ms, 5,000 damaged mails no crash. In the review 400 mails signed by [dkimpy](https://pypi.org/project/dkimpy/), with every mix of `simple` and `relaxed`, RSA and Ed25519, some of them changed on the way, got the same verdict from both programs.

- **What a pass proves:** somebody with the key of the signing domain signed this body and these headers, at some time. Not that the person in From wrote it, not who sent this copy (a signed mail can be sent again to anybody), and nothing about headers that are not signed.
- **Three more things the binding does itself**, because mail-auth leaves them out: it ignores keys that their record keeps for other uses than mail (`s=`) or for other hashes than SHA-256 (`h=`), as [RFC 6376, section 6.1.2](https://www.rfc-editor.org/rfc/rfc6376#section-6.1.2) says, and it calls a key in testing (`t=y`) `testing`, not `pass`. The first two should be reported with the 512 bits.
- **Expiry counts from today.** A mail with `x=` that is checked weeks later is expired, though it was good when it came. Another reason to keep a result and never to call this `failed`.
- **It asks nobody.** The key is handed in; without one the binding answers with the name to ask for. This rests on the cache interface of the library, and a second safeguard gives its resolver no server.
- **How mature it is:** until version 0.17.0 of 3 December 2026 it accepted a signature that does not cover From. Researchers found it, and it was fixed at once. The [audits of 2023 and 2025](https://stalw.art/blog/security-audit-2025/) were of the whole mail server; we found none of this library alone.
- **Two choices for its cryptography.** Tested: the Rust ones (`rsa`, audited once; `ed25519-dalek`; and `ml-dsa`, never audited, for the coming DKIM2). [RUSTSEC-2023-0071](https://rustsec.org/advisories/RUSTSEC-2023-0071) on `rsa` is about secret keys, which we do not have. The other is AWS-LC, long in use at Amazon and strict about short keys: built on the Mac without trouble, 4.8 instead of 2.7 MB for one processor, needs a C compiler for every system. **Recommended: AWS-LC**, if it builds on all five.
- It always compiles a DNS client in, 210 packages in all, which we do not use.
- **Size and builds.** With the Rust cryptography one processor costs 2.7 MB on macOS and 2.8 MB on Android, where a build for ARM and one for x86-64 ran through; for Windows the code was checked but not linked; iOS was not tried. A build from nothing takes about 50 s on this Mac, for each processor. It could go into one library with other Rust code of the app, which was not tried.

**Addresses.** 40 fields, 15 of them made to mislead. enough_mail reads 29 and mail-parser, which comes with mail-auth, 33 exactly as RFC 5322 has it. The differences are missing comments, spaces, and broken fields that they read anyway. mail-parser never took the bank for the sender where the standard says otherwise. **enough_mail did once:** in `evil@example.net (bank@example.com)` it takes the comment for the address and the sender for the name, so it must not decide who sent a mail. And `<bank@example.com> <evil@example.net>` is read as evil by one and as nonsense by the other, and must count as broken.

**Character sets.** Every character that Python can write, 41 sets:

| | encoding_rs | enough_mail 3.0.0 | charset 2.0.1 |
|---|---|---|---|
| All right | 36 | 24 | 28 |
| A few differ | 5: Big5 260 of 13,801, others up to 6 | 3: Big5 10, ISO-8859-8 2, Windows-1256 1 | 1: EUC-JP 1 |
| Wrong for more | 0 | 1: GB 18030 | 6 |
| Unknown | 0 | 13: Japanese, Korean, Thai, Hebrew, Baltic and Vietnamese Windows, UTF-16, Mac, DOS | 6 |

The few that differ are where Python and the web standard disagree. UTF-7 is unknown on purpose.

**Structure of mails** (for M7): both parsers bear 10,000 nested parts, 200,000 parts and a million headers in under 0.5 s; mail-parser needs a tenth of the time and stops at depth 64 and at 10,000 parts. M7 should compare it with enough_mail before it decides.

### Which parser reads the mails

Added on 27 December 2026, when `app_mail` was built on it. **Decision: mail-parser 1.0.4**, in the library of our own `packages/app_mail_native`, with encoding_rs, idna and psl.

`test/parsers_test.dart` gives both the same mails. Compared are the subject, every text, every file name and the number of parts.

| Mails | mail-parser | enough_mail 3.0.0 |
|---|---|---|
| 3,000 at random, written as programs do, with nested parts, umlauts, Chinese and emoji | 3,000 as they were meant | 3,000 as they were meant |
| 868 of the corpus of invented mails | the same in all | the same in all |
| 3,000 at random, half of them damaged on purpose | 1,840 the same in both; for the rest nobody can say who is right | |

So honest mails do not decide it. These do:

- **One parser for one mail.** Who is in From is decided by mail-parser anyway, because enough_mail takes a comment for an address. Two parsers for one mail are what forgers look for.
- **enough_mail prints words of a mail** when it does not know an encoding or a character set ("no decoder found for content-transfer-encoding [...]"), which our rules forbid.
- enough_mail knows no Japanese or Korean, and reads unencoded UTF-8 in headers as Latin-1 (up to 3.0.2, by the notes of prototype 7).
- mail-parser says what was wrong with the structure and where each part is in the bytes, has limits for depth and parts, and needs a tenth of the time.

What it costs: Rust for every build, also on the Mac and for iPhones; one author with a release every one or two weeks. Before 1.0.6, which is too young until 29 December 2026, it has no limit for headers and parameters: millions of tiny ones cost many times the size of the mail. Our library counts them before it lets the parser run.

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

The question goes to the reader's resolver (router, provider, VPN or the encrypted one in the system), which sees the name of the sender's domain, and from there to the name server **of the sender**. The sender chooses the name in the question. In a trial with a name server of our own the mail for reader 4711 named the key `reader-4711`, and that server saw exactly this (its script is not kept). [RFC 6376, section 8.10](https://www.rfc-editor.org/rfc/rfc6376#section-8.10) describes it: one selector for each mail tells the sender when it was checked. The RFC compares it with a "web bug" that shows when the signature was checked, not when the mail was read; if we check on opening, that is the same moment. It works like a tracking picture, with the resolver's address in place of the reader's. Most senders use one name for all their mails, and then a resolver with many users answers from its memory, so little is learned. But the reader cannot tell the two kinds apart.

Our rule is that the first request a mail causes is one a person asked for. So we propose, and **the maintainer has not decided it yet**:

1. The trusted `Authentication-Results` header comes first and needs no request.
2. Without one the mail is `unverified`, with "Check the sender" as an action. A click may ask.
3. A setting for each account may check mails when they arrive, not when they are opened. Off by default, with a sentence that says what it tells whom. It still tells that a device was running, and roughly where.
4. A key is kept for the time its record says, and a mail is never checked twice.
5. Unsubscribing with one click (RFC 8058) needs the check, and that click allows it.

**What follows for the user, plainly:** at a provider without a trusted header (a small or own server that writes none, or one whose name nobody confirmed) **every mail is "sender not confirmed" until somebody clicks**, also the good ones, and by section 4 of the plan each of them stands in a merged conversation as a marked card, and rules, order cards and one-time codes do not work for them. A mark on everything is soon read by nobody. So the header matters much more than our own check: the set-up has to ask for the server's name wherever it can, and must say what is missing where it cannot. Which providers write the header was not tested. The other way, checking every mail on arrival by default, would mark far fewer mails and tell every sender who uses a name for each mail that it arrived and when.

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
10. SEARCH leaves out numbers it cannot read; ranges in COPYUID and ESEARCH are written out, up to 16 million numbers each and without a limit for their number.
11. SMTP: a reply such as 334 or a second 354 after the mail counts as a refusal, 150 as taken.
12. IDLE that the server refuses is waited for without end.
13. A comment after an address is taken for the address: `evil@example.net (bank@example.com)`.
14. Prints the name of an encoding or a character set it does not know, which is any text the sender wrote there.

10 to 14 come from later and were not looked up in 3.0.4.

## For the maintainer to decide

**Decided on 27 December 2026:** mail-auth may be used (2). Point 3 was too hard: the key is asked for when a mail arrives, and the plan holds the whole rule. Faults are reported after the maintainer has seen the texts (4).

1. **enough_mail 3.0.x**, MPL-2.0, with five more packages, although our layer is larger than the criterion allowed and one person maintains it. Recommended, with the border that keeps a change possible. Move to 3.0.4 or later from 8 January 2027 and run this again, before M4.
2. **A Rust library of our own** with mail-auth, mail-parser, psl, idna and encoding_rs. Recommended. mail-auth belongs into the table "Trusted libraries"; it lacks a review of its own, so it would come in with that note.
3. **No DKIM question on its own**, as above, with its price: more mails without a confirmed sender. Recommended.
4. **Reporting the faults** to enough_mail, and the 512-bit key and the tags `s=` and `h=` to mail-auth through their security contact. Recommended; it needs the maintainer's account.

### Proposed changes to `docs/PLAN.md`

**In the plan since 27 December 2026,** the first one with another rule, the last one still open.

| Place | Proposed text |
|---|---|
| Section 4, "Who really sent it", point 2, at its end | "The question for the key reaches the name server of the sender, who can tell from it when the mail was checked. So it is asked only after a click, or on arrival if the account allows it (off by default), and never because a mail was opened." |
| The same section | "A mail with more than one From header or address is never `verified`, nor is one whose Subject the signature does not cover, or whose signing domain is a public suffix." |
| Section 4, the mirror | "When more changed than fits into one answer (20,000 mails, 8 MB), it asks in portions by CONDSTORE." |
| Section 6, "Trusted libraries", DKIM signatures | "mail-auth with AWS-LC, through a binding of our own. It has no review of its own; the server it belongs to has two." |
| Section 4, settings of a provider | "Settings are fetched by our own code with limits, only over HTTPS." |

## In the app since 1 January 2027

The layer is in `packages/app_mail/lib/src/server`, with the tests of the review that fit there. `run` does not hand out the client of enough_mail any more, no type of it leaves the folder, and a connection can be given up while it is being opened. A FETCH does not reach enough_mail at all: the layer already had to look at every part on which the state of a folder rests, and now takes it from there. The version is still 3.0.0, because 3.0.1 to 3.0.6 came out between 22 and 28 December 2026. 3.0.6 repairs several faults that we reported (late answers after a time limit, parts left out in silence, lines of the server printed, ranges in COPYUID).

## Not tested

- **Real providers.** Gmail and Microsoft differ from the standard in many small ways.
- The binding on iOS, and running on Android and Windows. How it gets into the app's build is open.
- enough_mail 3.0.4, because it is young.
- A server that announces UTF8=ONLY, and addresses with an umlaut before the @ at a server that insists on SMTPUTF8: enough_mail does not announce it with DATA. Postfix took such a mail.
- Client certificates, proxies, NTLM, POP3, COMPRESS.
- A system that sleeps while connected, and a change of the network.
- Giving up while a connection is being opened: it ends after at most 20 s, not at once.
- More than one command at a time on one connection; the layer refuses it.
- Whether the old Dovecot configuration behaves like a real old server: it hides abilities, it does not lack them.
