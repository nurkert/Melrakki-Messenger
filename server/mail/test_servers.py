#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Checks that the mail servers do what README.md says, with Python's own clients.

  sh tool/with_mail_server.sh python3 server/mail/test_servers.py
"""
import base64
import imaplib
import json
import os
import smtplib
import socket
import ssl
import time
import unittest
import urllib.request

import mailbox

HOST, WORD = os.environ["MAIL_HOST"], os.environ["MAIL_PASSWORD"]
TRUSTED = ssl.create_default_context(cafile=os.environ["MAIL_CA"])


def control(what, **asked):
    with urllib.request.urlopen(f"{os.environ['MAIL_CONTROL']}/{what}", json.dumps(asked).encode(), timeout=60) as answer:
        return json.load(answer)


def imap(test, user, port="IMAPS", token=None):
    client = imaplib.IMAP4_SSL(HOST, int(os.environ[f"MAIL_{port}"]), ssl_context=TRUSTED)
    test.addCleanup(client.shutdown)
    if token:
        client.authenticate("XOAUTH2", lambda _: f"user={user}\1auth=Bearer {token}\1\1".encode())
    else:
        client.authenticate("PLAIN", lambda _: f"\0{user}\0{WORD}".encode())
    return client


class Servers(unittest.TestCase):
    def test_same_mails_every_time(self):
        self.assertEqual(mailbox.archive(300, 1), mailbox.archive(300, 1))
        self.assertNotEqual(mailbox.archive(10, 1), mailbox.archive(10, 2))

    def test_large_mailbox(self):
        control("fill", user="ten-thousand@example.org", count=10000)
        self.assertEqual(imap(self, "ten-thousand@example.org").select()[1], [b"10000"])
        control("uidvalidity", user="ten-thousand@example.org", value=123456)
        self.assertIn(b"123456", imap(self, "ten-thousand@example.org").status("INBOX", "(UIDVALIDITY)")[1][0])

    def test_abilities(self):
        def offered(port):
            return set(imap(self, "anna@example.org", port).capability()[1][0].decode().split())
        self.assertLessEqual({"CONDSTORE", "QRESYNC", "IDLE", "MOVE", "UIDPLUS", "SPECIAL-USE", "NAMESPACE", "LITERAL+",
                              "UTF8=ACCEPT"}, offered("IMAPS"))
        self.assertFalse({"CONDSTORE", "QRESYNC", "IDLE", "MOVE", "UIDPLUS", "LITERAL+", "UTF8=ACCEPT"} & offered("OLD_IMAPS"))

    def test_no_password_without_encryption(self):
        for port in ("IMAP", "OLD_IMAP"):
            client = imaplib.IMAP4(HOST, int(os.environ[f"MAIL_{port}"]))
            self.addCleanup(client.shutdown)
            with self.assertRaises(imaplib.IMAP4.error):
                client.login("anna@example.org", "invented")
        with smtplib.SMTP(HOST, int(os.environ["MAIL_SMTP"])) as client:
            client.ehlo("localhost")
            self.assertFalse(client.has_extn("auth"))

    def test_tokens(self):
        user = "token@example.org"
        imap(self, user, token=control("token", user=user)["token"])
        for wrong in (control("token", user=user, seconds=-3600)["token"], "nonsense"):
            with self.assertRaises(imaplib.IMAP4.error):
                imap(self, user, token=wrong)

    def test_delivery(self):
        user = "delivery@example.org"
        with smtplib.SMTP_SSL(HOST, int(os.environ["MAIL_SMTPS"]), context=TRUSTED, local_hostname="localhost") as client:
            client.ehlo()
            # smtplib knows only passwords in ASCII.
            words = base64.b64encode(f"\0anna@example.org\0{WORD}".encode()).decode()
            self.assertEqual(client.docmd("AUTH", f"PLAIN {words}")[0], 235)
            client.sendmail("anna@example.org", [user], "Subject: hello\r\n\r\nx\r\n")
            with self.assertRaises(smtplib.SMTPRecipientsRefused):
                client.sendmail("anna@example.org", ["somebody@elsewhere.test"], "Subject: no\r\n\r\nx\r\n")
        for _ in range(40):
            if len(control("state", user=user)) == 1:
                return
            time.sleep(.25)
        self.fail("the mail did not arrive")

    def test_wrong_certificates(self):
        for kind in ("wrongName", "expired", "stranger"):
            port = control("open", tls=kind, greeting="* OK hello\r\n", script=[])["port"]
            with self.assertRaises(ssl.SSLCertVerificationError), socket.create_connection((HOST, port)) as plain:
                TRUSTED.wrap_socket(plain, server_hostname=HOST)
            control("shut", port=port)

    def test_proxy_cuts_where_it_was_told(self):
        port = control("open", to="imaps", cutDown=10)["port"]
        with TRUSTED.wrap_socket(socket.create_connection((HOST, port)), server_hostname=HOST) as secure:
            got = b""
            while piece := secure.recv(100):
                got += piece
        self.assertEqual(got, b"* OK [CAPA")
        control("shut", port=port)

    def test_endless_answer(self):
        port = control("open", greeting=[{"repeat": "a"}], script=[])["port"]
        with TRUSTED.wrap_socket(socket.create_connection((HOST, port)), server_hostname=HOST) as secure:
            self.assertGreater(sum(len(secure.recv(65536)) for _ in range(200)), 200_000)
        control("shut", port=port)


if __name__ == "__main__":
    unittest.main()
