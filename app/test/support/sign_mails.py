#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Signs invented mails as their providers would, with the program that made packages/app_mail/test/sender/signed.json.

Reads [{"domain": ..., "head": [[name, value], ...], "body": ...}, ...] and writes {"key": record, "mails": [...]}.
The key is thrown away at the end, and every mail has the selector s2048.
"""
import json
import pathlib
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[3] / "packages/app_mail/test/sender"))
import make_signed  # noqa: E402

with tempfile.TemporaryDirectory() as folder:
    signer = make_signed.Signer(pathlib.Path(folder))
    signer.key(2048)
    mails = []
    for mail in json.load(sys.stdin):
        head = [tuple(one) for one in mail["head"]]
        seal = signer.seal(head, mail["body"], mail["domain"], signed=[name for name, _ in head])
        mails.append(seal + "".join(f"{name}: {value}\r\n" for name, value in head) + "\r\n" + mail["body"])
    json.dump({"key": signer.records["s2048"], "mails": mails}, sys.stdout)
