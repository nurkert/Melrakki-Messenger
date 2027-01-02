# Mail servers for tests

Throwaway servers on this machine, started for one command and removed afterwards:

```sh
sh tool/with_mail_server.sh python3 server/mail/test_servers.py   # checks the servers themselves
sh tool/with_mail_server.sh sh tool/check_app.sh app_mail         # the mail part of the app against them
MAIL_PORT=28200 sh tool/with_mail_server.sh <command>             # uses the 19 ports from 28200 on
```

Needs Docker, Python 3 and `openssl`. All ports are bound to `127.0.0.1`. Certificates, keys and tokens are made anew each time. Nothing is ever delivered to another server.

| The command finds | What it is |
|---|---|
| `MAIL_HOST` | The name in the certificates, `localhost` |
| `MAIL_CA` | The certificate of the test authority; without it nothing here is trusted |
| `MAIL_PASSWORD` | The password of everybody. Every name at `example.org` exists, so each test takes one of its own |
| `MAIL_IMAPS`, `MAIL_IMAP` | Dovecot 2.4.4 with all abilities, encrypted at once or through STARTTLS |
| `MAIL_OLD_IMAPS`, `MAIL_OLD_IMAP` | Dovecot that announces no CONDSTORE, QRESYNC, IDLE, MOVE, UIDPLUS, LITERAL+ or UTF8=ACCEPT. It hides them only: a client that uses them unasked is not refused |
| `MAIL_SMTPS`, `MAIL_SMTP` | Postfix 3.11.7, which delivers to the first Dovecot. `nobody@example.org` is refused, and so is every domain but `example.org`, `example.com`, `example.net` and `münchen.test` |
| `MAIL_CONTROL` | An address for more, with POST and JSON |

Both servers take passwords, XOAUTH2 and OAUTHBEARER.

## Asking for more

`POST $MAIL_CONTROL/<what>`; `server` is `dovecot` (the default) or `old`.

| What | Asked with | Does |
|---|---|---|
| `fill` | `user`, `count`, `seed` | Puts invented mails into an INBOX, 10,000 in about 3 s. The same seed gives the same bytes. By hand: `python3 server/mail/mailbox.py 100 > mails.tar` |
| `stir` | `user`, `count`, `seed` | Adds, marks, removes and moves mails at random, as another program would |
| `state` | `user`, `folder` | Flags and SHA-256 of every mail as Dovecot itself knows them, not over IMAP |
| `uidvalidity` | `user`, `folder`, `value` | Changes the UIDVALIDITY |
| `token` | `user`, `seconds` | An invented access token; with negative seconds it is over |
| `open` | a plan | Opens a port that misbehaves and answers with it |
| `change`, `cut`, `records`, `shut` | `port` | Another plan for later connections; ends those that are open now; what each connection sent, received and heard; closes it |
| `logs` | `server`, also `postfix` | What the server wrote |

A plan either passes everything on to a real server and cuts, delays or trickles it, or plays a server from a script, with a wrong, expired or unknown certificate, one for names of your choice, an old protocol or none. [`faults.py`](faults.py) describes both:

```json
{"to": "imaps", "cutDown": 1200, "how": "reset"}
{"greeting": "* OK hello\r\n", "script": [["LOGIN", ["{tag} OK\r\n", {"repeat": "a"}]]], "tls": "expired"}
```

## Good to know

- Apple's systems refuse a certificate that is valid for more than 825 days, also from an authority of one's own.
- The servers go away with the command, after Ctrl-C, a closed terminal and `kill`. Only `kill -9` leaves them: `docker ps --filter name=mail-` shows them.
- The containers ask for no name outside of their own network, and Postfix delivers to Dovecot only.
- Dovecot keeps connections only as long as its limits allow; they are raised here. Do not copy these settings to a real server.
