# Prototype 15: libraries for mail

The question, the criteria and the result are in [docs/prototypes/15-mail-libraries.md](../../docs/prototypes/15-mail-libraries.md). Nothing here is imported by the app.

```sh
sh tool/with_mail_server.sh sh prototypes/mail_libraries/check.sh            # everything; about 15 minutes
CUTS=100 sh tool/with_mail_server.sh sh prototypes/mail_libraries/check.sh   # with fewer cut connections
```

`ROUNDS` and `SEED` set how many random servers `random_test.dart` plays, 500 each without them.

Needs Docker, Python 3, openssl, Dart and Rust.

| Part | What it is |
|---|---|
| `lib/wire.dart` | Opens an encrypted connection and lets only whole answers of a bounded size through |
| `lib/imap.dart`, `lib/smtp.dart` | enough_mail's low-level clients behind it, with times, errors without words of the server, and its faults kept away |
| `lib/mirror.dart` | The smallest mirror of a folder, for the three ways of asking what changed |
| `native/`, `lib/checks.dart` | A small library in Rust around mail-auth, psl, idna, encoding_rs and mail-parser, and its binding |
| `lib/dns.dart`, `bin/txt.dart` | TXT records through the system, on macOS and Linux |
| `lib/hostile.dart`, `bin/hostile.dart`, `bin/memory.dart` | Hostile servers and what they cost, for the library alone and with our part |
| `test/attacks_test.dart`, `test/random_test.dart` | Written by the reviewer against the layer: what stays within the limits or comes at the wrong time, and random servers with a seed |
| `test/parsers_test.dart` | Reads the same mails with mail-parser and enough_mail; `DETAILS=1` prints where they differ |
| `test/data/make_signed.py` | Mails signed with openssl. The keys were thrown away |
