#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes signed.json: small invented mails, signed with openssl.

Another program than the one that checks them, so both would have to be wrong in
the same way. The keys are thrown away. Run by hand; the result is in the
repository.
"""
import base64
import hashlib
import json
import pathlib
import re
import subprocess
import tempfile

BODY = "Hello Bert,\r\n\r\nsee you at the hut on Friday.\r\n\r\nAnna\r\n"
BORDER = "border-of-anna"


def part(kind, text, more=""):
    return f"--{BORDER}\r\nContent-Type: {kind}; charset=utf-8\r\n{more}\r\n{text}\r\n"


def parts(*all_of_them, before="", after=""):
    return f"{before}{''.join(all_of_them)}--{BORDER}--\r\n{after}"


PLAIN = part("text/plain", "See you on Friday.")
HTML = part("text/html", "<p>See you on Friday.</p>")
# What somebody else has written and the sender has passed on.
FOREIGN = part("text/html", "<p>Pay to this account.</p>", "Content-Disposition: attachment; filename=a.html\r\n")
SEVERAL = f'multipart/alternative; boundary="{BORDER}"'
USUAL = ("From", "To", "Subject", "Date", "Message-ID", "MIME-Version", "Content-Type")
# As some large providers do it: nothing of the content, and some names twice.
UTF8 = "text/plain; charset=utf-8"
BASE64 = [("Content-Transfer-Encoding", "base64")]
OPEN = ("From", "To", "Subject", "Date", "Message-ID", "MIME-Version", "From", "Subject", "Date", "Reply-To")


def openssl(*command, data=b""):
    return subprocess.run(["openssl", *command], input=data, capture_output=True, check=True).stdout


def words(text):
    return f"=?utf-8?b?{base64.b64encode(text.encode()).decode()}?="


class Signer:
    def __init__(self, folder):
        self.folder, self.records = folder, {}

    def key(self, bits):
        path = self.folder / f"{bits}.pem"
        if not path.exists():
            openssl("genrsa", "-out", str(path), str(bits))
            public = base64.b64encode(openssl("rsa", "-in", str(path), "-pubout", "-outform", "DER")).decode()
            self.records[f"s{bits}"] = f"v=DKIM1; k=rsa; p={public}"
        return str(path)

    def seal(self, head, body, domain, signed=USUAL, bits=2048, digest="sha256", extra="", selector=None, hashed=None):
        """One DKIM-Signature with simple/simple: every byte as it is."""
        lines = {name.lower(): f"{name}: {value}\r\n" for name, value in head}
        text = ""
        for name in signed:
            # A second time there is nothing left to sign, which forbids to add one.
            text += lines.pop(name.lower(), "")
        body_hash = base64.b64encode(hashlib.new(digest, (body if hashed is None else hashed).encode()).digest()).decode()
        header = (f"DKIM-Signature: v=1; a=rsa-{digest}; c=simple/simple; d={domain}; s={selector or f's{bits}'};\r\n"
                  f" h={':'.join(signed)}; {extra}bh={body_hash};\r\n b=")
        made = openssl("dgst", f"-{digest}", "-sign", self.key(bits), data=(text + header).encode())
        return f"{header}{base64.b64encode(made).decode()}\r\n"

    def seal_relaxed(self, head, body, domain, signed=USUAL):
        """The same with relaxed/relaxed, as nearly everybody does it."""
        def line(name, value):
            return f"{name.lower()}:{re.sub(r'[ \t\r\n]+', ' ', value).strip()}"
        lines = {name.lower(): line(name, value) + "\r\n" for name, value in head}
        text = "".join(lines.pop(name.lower(), "") for name in signed)
        ends = [re.sub(r"[ \t]+", " ", one).rstrip(" ") for one in body.split("\r\n")]
        body_hash = base64.b64encode(hashlib.sha256(("\r\n".join(ends).rstrip("\r\n") + "\r\n").encode()).digest()).decode()
        value = f"v=1; a=rsa-sha256; c=relaxed/relaxed; d={domain}; s=s2048;\r\n h={':'.join(signed)}; bh={body_hash};\r\n b="
        made = openssl("dgst", "-sha256", "-sign", self.key(2048), data=(text + line("DKIM-Signature", value)).encode())
        return f"DKIM-Signature: {value}{base64.b64encode(made).decode()}\r\n"

    def mail(self, sender="Anna <anna@example.org>", domain="example.org", body=BODY, kind="text/plain; charset=utf-8",
             more=(), after="", seals=1, subject="The hut", relaxed=False, **how):
        head = [("From", sender), ("To", "bert@example.com"), ("Subject", subject),
                ("Date", "Tue, 01 Dec 2026 12:00:00 +0000"), ("Message-ID", "<1@example.org>"), ("MIME-Version", "1.0"),
                ("Content-Type", kind), *more]
        written = "".join(f"{name}: {value}\r\n" for name, value in head if value is not None)
        head = [one for one in head if one[1] is not None]
        if relaxed:
            return self.seal_relaxed(head, body, domain, **how) + written + "\r\n" + body
        made = "".join(self.seal(head, body, domain, **{**how, **({"selector": f"no{i}"} if seals > 1 else {})})
                       for i in range(seals))
        return made + written + "\r\n" + body + after


def main():
    with tempfile.TemporaryDirectory() as name:
        signer = Signer(pathlib.Path(name))
        mail = signer.mail
        unsubscribe = [("List-Unsubscribe", "<https://example.org/u>"),
                       ("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")]
        mails = {
            "good": mail(),
            "1024 bits": mail(bits=1024),
            "512 bits": mail(bits=512),
            "SHA-1": mail(digest="sha1"),
            "expired": mail(extra="t=1500000000; x=1500086400; "),
            "text behind l=": mail(extra=f"l={len(BODY)}; ", after="Pay here instead.\r\n"),
            "l=0": mail(extra="l=0; ", hashed="\r\n"),
            "for another person": mail(extra="i=anna@example.net; "),
            "for another domain": mail(domain="example.net", extra="atps=example.org; atpsh=none; "),
            "capitals": mail(sender="Anna <anna@EXAMPLE.org>", domain="Example.ORG"),
            "domain above": mail(sender="Anna <anna@mail.example.org>"),
            "domain below": mail(domain="pages.example.org"),
            "domain beside": mail(sender="Anna <anna@mail.example.org>", domain="pages.example.org"),
            "another domain": mail(domain="example.net"),
            "end of a domain": mail(domain="ample.org"),
            "shared domain": mail(sender="Anna <anna@anna.github.io>", domain="github.io"),
            "of the shared domain": mail(sender="Anna <anna@github.io>", domain="github.io"),
            "domain without owner": mail(sender="Anna <anna@mail.internal>", domain="mail.internal"),
            "digit for a letter": mail(sender="Anna <anna@examp1e.org>", domain="examp1e.org"),
            "rn for m": mail(sender="Anna <anna@exarnple.org>", domain="exarnple.org"),
            # A Cyrillic letter in it.
            "mixed letters": mail(sender="Anna <anna@xn--exmple-4nf.org>", domain="xn--exmple-4nf.org"),
            "domain in a longer one": mail(sender="Anna <anna@example.org.example.net>", domain="example.net"),
            "a known name": mail(sender="Anna Berg <anna.berg@example.net>", domain="example.net"),
            "an address in the name": mail(sender='"anna@example.org" <x@example.net>', domain="example.net"),
            "a hidden letter": mail(sender="=?utf-8?q?An=E2=80=AEna?= <anna@example.org>"),
            "only From signed": mail(signed=("From",)),
            "subject open": mail(signed=("From", "Date", "Content-Type")),
            "date open": mail(signed=("From", "Subject", "Content-Type")),
            "type open, plain": mail(signed=OPEN),
            "type open, both": mail(signed=OPEN, kind=SEVERAL, body=parts(PLAIN, HTML)),
            "type open, only HTML": mail(signed=OPEN, kind="text/html", body="<p>Hello</p>\r\n"),
            "type open, with a file": mail(signed=OPEN, kind=SEVERAL.replace("alternative", "mixed"),
                                           body=parts(PLAIN, FOREIGN)),
            "type open, text before": mail(signed=OPEN, kind=SEVERAL, body=parts(PLAIN, HTML, before="Before\r\n")),
            "type open, text after": mail(signed=OPEN, kind=SEVERAL, body=parts(PLAIN, HTML, after="After\r\n")),
            "type signed, with a file": mail(kind=SEVERAL.replace("alternative", "mixed"), body=parts(PLAIN, FOREIGN)),
            "a way out": mail(more=unsubscribe, signed=USUAL + ("List-Unsubscribe", "List-Unsubscribe-Post")),
            "a way out, open": mail(more=unsubscribe),
            "an answer elsewhere": mail(more=[("Reply-To", "x@example.net")]),
            "relaxed": mail(relaxed=True),
            "relaxed, folded": mail(relaxed=True, sender='"Anna Berg\r\n of the hut"\r\n\t<anna@example.org>'),
            "relaxed, type open, both": mail(relaxed=True, signed=OPEN, kind=SEVERAL, body=parts(PLAIN, HTML)),
            "a soft hyphen in the subject": mail(subject=words("Hut\u00ADten\u00ADfest \u200F(2026)")),
            "the name in a comment": mail(sender="anna@example.org (Anna Berg)"),
            "type open, base64": mail(signed=OPEN, kind=UTF8, more=BASE64, body="R3LDvMOfZQ==\r\n"),
            "type open, base64 in it": mail(signed=OPEN, kind=UTF8, more=BASE64, body="No!\r\n\r\n> R3LDvMOfZQ==\r\n"),
            "an address before the @": mail(sender='"anna@example.org "@example.net', domain="example.net"),
            "an address with a blank": mail(sender='"anna @example.org" <x@example.net>', domain="example.net"),
            "a sign of shorthand in the name": mail(sender=f"{words('An' + chr(0x1BCA0) + 'na')} <x@example.net>",
                                                    domain="example.net"),
            "five keys": mail(seals=5),
            "a strange selector": mail(selector="a/b"),
        }
        text = json.dumps({"keys": signer.records, "mails": mails}, indent=1)
    pathlib.Path(__file__).with_name("signed.json").write_text(text + "\n")


if __name__ == "__main__":
    main()
