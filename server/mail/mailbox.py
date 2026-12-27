#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Invents mails. The same seed gives the same bytes, on every computer and every day.

  mailbox.py 10000 > mails.tar     a Maildir with the folder INBOX

serve.py puts such an archive into a mailbox of the test server.
"""
import argparse
import base64
import io
import quopri
import random
import sys
import tarfile
from datetime import datetime, timedelta, timezone
from email.header import Header
from email.utils import format_datetime

# Not the day of the run, so that nothing changes from one day to the next.
NOW = datetime(2026, 12, 1, 12, tzinfo=timezone.utc)
FIRST = ["Anna", "Bert", "Chiara", "Dörte", "Emre", "Fatma", "Grzegorz", "Hélène", "Ivan", "Jürgen", "Kenji", "李娜"]
LAST = ["Beispiel", "Muster", "Example", "Größe", "Yılmaz", "Żółć", "Test", "山田", "Иванов"]
WORDS = ("garden ladder window river paper train coffee number morning letter orange bicycle winter "
         "table music island bridge pocket silver market station yellow forest kitchen").split()
SUBJECTS = ["Plans for {}", "Re: {}", "Grüße aus dem {}", "Your order of a {}", "{} 😀", "Протокол: {}", "{}の件", "Fwd: {}"]
# Character set and a text that needs it.
CHARSETS = [("utf-8", "Grüße, 你好, привет, 😀"), ("iso-8859-1", "Grüße aus Köln"), ("iso-8859-15", "10 € für Käse"),
            ("windows-1252", "“Käse” – 10 €"), ("windows-1251", "Привет, мир"), ("koi8-r", "Привет, мир"),
            ("iso-2022-jp", "こんにちは世界"), ("shift_jis", "こんにちは世界"), ("euc-jp", "こんにちは世界"),
            ("gb18030", "你好,世界"), ("big5", "你好,世界"), ("euc-kr", "안녕하세요"), ("us-ascii", "plain words")]
PIXEL = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")


def text_of(random_, words):
    lines = [" ".join(random_.choice(WORDS) for _ in range(random_.randint(4, 14))) for _ in range(max(1, words // 9))]
    return "\r\n".join(lines)


def part(kind, body, encoding, extra=""):
    if encoding == "base64":
        body = base64.encodebytes(body).replace(b"\n", b"\r\n")
    elif encoding == "quoted-printable":
        body = quopri.encodestring(body.replace(b"\r\n", b"\n")).replace(b"\n", b"\r\n")
    return f"Content-Type: {kind}\r\nContent-Transfer-Encoding: {encoding}\r\n{extra}\r\n".encode() + body


def mail(random_, number, before):
    """(time, bytes, flags) of one invented mail. "before" holds the Message-IDs of earlier ones."""
    when = NOW - timedelta(minutes=37 * (number + 1), seconds=random_.randint(0, 1800))
    first, last = random_.choice(FIRST), random_.choice(LAST)
    sender = f"person{random_.randint(1, 300)}@{random_.choice(['example.org', 'example.com', 'example.net'])}"
    charset, sample = random_.choice(CHARSETS)
    identity = f"<{number}.{random_.getrandbits(48):x}@example.org>"
    head = [f"From: {Header(f'{first} {last}', 'utf-8').encode()} <{sender}>",
            "To: reader@example.org",
            f"Subject: {Header(random_.choice(SUBJECTS).format(random_.choice(WORDS)), 'utf-8').encode()}",
            f"Date: {format_datetime(when)}", f"Message-ID: {identity}", "MIME-Version: 1.0"]
    if before and random_.random() < .4:
        answered = random_.choice(before[-50:])
        head += [f"In-Reply-To: {answered}", f"References: {answered}"]
    if random_.random() < .1:
        head.append(f"List-Id: Invented list <list{random_.randint(1, 9)}.example.net>")
    plain = part(f"text/plain; charset={charset}", (sample + "\r\n" + text_of(random_, random_.randint(5, 200))).encode(charset),
                 random_.choice(["quoted-printable", "base64"]))
    shape = random_.random()
    border = f"=_{random_.getrandbits(64):x}"
    if shape < .5:
        body = plain
    elif shape < .85:
        page = f"<html><body><p>{text_of(random_, 80)}</p><img src=\"https://tracker.example.com/{number}.png\"></body></html>"
        body = f"Content-Type: multipart/alternative; boundary=\"{border}\"\r\n\r\n".encode() + b"".join(
            f"--{border}\r\n".encode() + p + b"\r\n" for p in (plain, part("text/html; charset=utf-8", page.encode(), "quoted-printable"))
        ) + f"--{border}--\r\n".encode()
    else:
        added = PIXEL if shape < .95 else random_.randbytes(random_.randint(10_000, 60_000))
        body = f"Content-Type: multipart/mixed; boundary=\"{border}\"\r\n\r\n".encode() + b"".join(
            f"--{border}\r\n".encode() + p + b"\r\n" for p in (
                plain, part("application/octet-stream", added, "base64",
                            "Content-Disposition: attachment; filename*=utf-8''B%C3%BCcher.bin\r\n"))
        ) + f"--{border}--\r\n".encode()
    flags = "".join(f for f, chance in (("F", .05), ("R", .2), ("S", .8)) if random_.random() < chance)
    before.append(identity)
    return when, "\r\n".join(head).encode() + b"\r\n" + body, flags


def archive(count, seed, owner=1000):
    """The mails as a tar of a Maildir, the oldest first."""
    random_, before, out = random.Random(seed), [], io.BytesIO()
    with tarfile.open(fileobj=out, mode="w", format=tarfile.PAX_FORMAT) as tar:
        for name in ("cur", "new", "tmp"):
            folder = tarfile.TarInfo(name)
            folder.type, folder.mode, folder.uid, folder.gid = tarfile.DIRTYPE, 0o700, owner, owner
            tar.addfile(folder)
        for number in reversed(range(count)):
            when, content, flags = mail(random_, number, before)
            entry = tarfile.TarInfo(f"cur/{int(when.timestamp())}.M{number:06}P1.example,S={len(content)}:2,{flags}")
            entry.size, entry.mtime, entry.mode, entry.uid, entry.gid = len(content), int(when.timestamp()), 0o600, owner, owner
            tar.addfile(entry, io.BytesIO(content))
    return out.getvalue()


if __name__ == "__main__":
    arguments = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    arguments.add_argument("count", type=int)
    arguments.add_argument("--seed", type=int, default=1)
    chosen = arguments.parse_args()
    sys.stdout.buffer.write(archive(chosen.count, chosen.seed))
