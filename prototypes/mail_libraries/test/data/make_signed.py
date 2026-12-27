#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes signed.json: small invented mails signed with openssl, right and in ways that must not count.

Another program than the one that checks them, so both would have to be wrong in the same way.
The keys are thrown away. Run by hand; the result is in the repository.
"""
import base64
import hashlib
import json
import pathlib
import subprocess
import tempfile

HEAD = {"From": "Anna <anna@example.org>", "To": "bert@example.com", "Subject": "Signed", "Date": "Tue, 01 Dec 2026 12:00:00 +0000",
        "Message-ID": "<1@example.org>", "List-Unsubscribe": "<https://example.org/u>", "List-Unsubscribe-Post": "List-Unsubscribe=One-Click"}
BODY = "Hello Bert,\r\n\r\n  two  spaces and a dot\r\n.\r\n"


def openssl(*command, data=b""):
    return subprocess.run(["openssl", *command], input=data, capture_output=True, check=True).stdout


def sign(folder, bits=2048, digest="sha256", signed=tuple(HEAD), extra="", body=BODY, hidden="", key_extra=""):
    key = folder / f"{bits}.pem"
    if not key.exists():
        openssl("genrsa", "-out", str(key), str(bits))
    public = base64.b64encode(openssl("rsa", "-in", str(key), "-pubout", "-outform", "DER")).decode()
    # simple/simple: every byte as it is.
    seal = base64.b64encode(hashlib.new(digest, body.encode()).digest()).decode()
    header = (f"DKIM-Signature: v=1; a=rsa-{digest}; c=simple/simple; d=example.org; s=s{bits}; "
              f"h={':'.join(signed)}; {extra}bh={seal}; b=")
    text = "".join(f"{name}: {HEAD[name]}\r\n" for name in signed) + header
    seal = base64.b64encode(openssl("dgst", f"-{digest}", "-sign", str(key), data=text.encode())).decode()
    mail = f"{header}{seal}\r\n" + "".join(f"{n}: {v}\r\n" for n, v in HEAD.items()) + "\r\n" + body + hidden
    return {"mail": mail, "keys": {f"s{bits}._domainkey.example.org.": [f"v=DKIM1; k=rsa; {key_extra}p={public}"]}}


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as name:
        folder = pathlib.Path(name)
        without = tuple(n for n in HEAD if n != "From")
        made = {
            "good": sign(folder),
            "4096 bits": sign(folder, 4096),
            "1024 bits": sign(folder, 1024),
            "512 bits": sign(folder, 512),
            "SHA-1": sign(folder, digest="sha1"),
            "From not signed": sign(folder, signed=without),
            "expired": sign(folder, extra="t=1500000000; x=1500086400; "),
            "text added after l=": sign(folder, extra=f"l={len(BODY)}; ", hidden="Pay here instead\r\n"),
            "another person": sign(folder, extra="i=anna@other.test; "),
            "testing": sign(folder, key_extra="t=y; "),
            "reports wanted": sign(folder, extra="r=y; "),
            "only From signed": sign(folder, signed=("From",)),
            "a subdomain": sign(folder, extra="i=anna@mail.example.org; "),
            "a subdomain that the key forbids": sign(folder, extra="i=anna@mail.example.org; ", key_extra="t=s; "),
        }
    pathlib.Path(__file__).with_name("signed.json").write_text(json.dumps(made, indent=1) + "\n")
