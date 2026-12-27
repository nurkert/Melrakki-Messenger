# Prototype 15: libraries for mail

The criteria below were written on 27 December 2026, before any test. The result follows when the tests are done.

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
