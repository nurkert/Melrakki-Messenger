#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs a command with throwaway mail servers beside it. See tool/with_mail_server.sh.

The command gets the addresses in its environment:
  MAIL_HOST                      the name the certificates are for
  MAIL_IMAPS, MAIL_IMAP          Dovecot with everything, TLS at once or through STARTTLS
  MAIL_OLD_IMAPS, MAIL_OLD_IMAP  Dovecot that announces no way to ask for changes
  MAIL_SMTPS, MAIL_SMTP          Postfix, which delivers to the first Dovecot
  MAIL_CA                        the certificate of the test authority
  MAIL_PASSWORD                  the password of everybody at example.org
  MAIL_CONTROL                   where a test asks for more, see Control below
"""
import asyncio
import base64
import hashlib
import hmac
import http.server
import imaplib
import io
import json
import logging
import os
import pathlib
import random
import re
import secrets
import signal
import ssl
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
import warnings

import faults
import mailbox

HERE = pathlib.Path(__file__).resolve().parent
# 2.4.4 of June 2026, and boky/postfix 5.2.1 with Postfix 3.11.7 of November 2026.
DOVECOT = "dovecot/dovecot@sha256:d6b2f80db2e656a9250583712a82397e2752b35ad7e4e2e71c85fdc0d510137d"
POSTFIX = "boky/postfix@sha256:f88cc3667ca4f48e0f96edc63fb1689b8f47430724b383938908449d17aa060b"
PASSWORD = 'Käse "und" \\ Brot'
NAMES = ["imaps", "imap", "oldImaps", "oldImap", "smtps", "smtp", "control"]
# Also a closed terminal, and Ctrl-C where a script started this beside itself.
ENDING = [signal.SIGINT, signal.SIGTERM, signal.SIGHUP]
USER = re.compile(r"[a-z0-9._+-]+@example\.org")


def run(*command, **more):
    done = subprocess.run(command, capture_output=True, **more)
    if done.returncode:
        raise SystemExit(f"{command[0]} {command[1]} failed: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout


def pack(files):
    """A tar of {path: content}; without content it is a folder for the mails."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w") as tar:
        for name, content in files.items():
            entry = tarfile.TarInfo(name)
            if content is None:
                entry.type, entry.mode, entry.uid, entry.gid = tarfile.DIRTYPE, 0o700, 1000, 1000
                tar.addfile(entry)
                continue
            entry.size, entry.mode = len(content), 0o644
            tar.addfile(entry, io.BytesIO(content))
    return out.getvalue()


class Certificates:
    """An authority that lives as long as this run, and certificates that are right or wrong."""

    def __init__(self, folder):
        self.folder = folder
        (folder / "serial").write_text("01\n")
        (folder / "index").write_text("")
        (folder / "index.attr").write_text("unique_subject = no\n")
        (folder / "ca.conf").write_text(
            f"[ca]\ndefault_ca = d\n[d]\ndatabase = {folder}/index\nserial = {folder}/serial\nnew_certs_dir = {folder}\n"
            "default_md = sha256\npolicy = p\ncopy_extensions = copy\n[p]\ncommonName = supplied\n"
            "[req]\ndistinguished_name = n\nprompt = no\n[n]\ncommonName = invented\n"
            "[v3_ca]\nbasicConstraints = critical,CA:true\nkeyUsage = critical,keyCertSign,cRLSign\nsubjectKeyIdentifier = hash\n")
        for authority in ("ca", "stranger-ca"):
            self.key(authority)
            run("openssl", "req", "-x509", "-new", "-config", folder / "ca.conf", "-extensions", "v3_ca", "-key",
                folder / f"{authority}.key", "-subj", f"/CN=Test authority {authority}", "-days", "3650", "-out", folder / f"{authority}.crt")
        here = "DNS:localhost,DNS:mail.example.org,DNS:dovecot,IP:127.0.0.1"
        self.make("good", here)
        self.make("wrongName", "DNS:mail.other.test")
        self.make("expired", here, "20200101000000Z", "20210101000000Z")
        self.make("stranger", here, authority="stranger-ca")

    def key(self, name):
        run("openssl", "genrsa", "-out", self.folder / f"{name}.key", "2048")

    def make(self, name, subjects, start=None, end=None, authority="ca", subject=None):
        # Apple's systems refuse a certificate for more than 825 days.
        day = lambda ahead: time.strftime("%Y%m%d%H%M%SZ", time.gmtime(time.time() + ahead * 86400))
        start, end = start or day(-1), end or day(90)
        self.key(name)
        extra = self.folder / f"{name}.ext"
        extra.write_text(f"subjectAltName = {subjects}\nextendedKeyUsage = serverAuth\nbasicConstraints = CA:false\n"
                         "subjectKeyIdentifier = hash\nauthorityKeyIdentifier = keyid\n")
        run("openssl", "req", "-new", "-config", self.folder / "ca.conf", "-key", self.folder / f"{name}.key", "-subj",
            f"/CN={subject or name}", "-out", self.folder / f"{name}.csr")
        run("openssl", "ca", "-batch", "-notext", "-config", self.folder / "ca.conf", "-cert", self.folder / f"{authority}.crt",
            "-keyfile", self.folder / f"{authority}.key", "-in", self.folder / f"{name}.csr", "-out", self.folder / f"{name}.crt",
            "-extfile", extra, "-startdate", start, "-enddate", end)

    def read(self, name):
        return (self.folder / name).read_bytes()

    def contexts(self):
        """What a listener can begin with, by the names in faults.py."""
        found = Contexts(self)
        found[None] = None
        for name in ("good", "wrongName", "expired", "stranger", "old"):
            context = found[name] = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            source = "good" if name == "old" else name
            context.load_cert_chain(self.folder / f"{source}.crt", self.folder / f"{source}.key")
        # TLS 1.0 and 1.1 only.
        old = found["old"]
        warnings.simplefilter("ignore", DeprecationWarning)
        old.minimum_version, old.maximum_version = ssl.TLSVersion.TLSv1, ssl.TLSVersion.TLSv1_1
        old.set_ciphers("ALL:@SECLEVEL=0")
        return found


class Contexts(dict):
    """Also "names:a.test,b.test": a good certificate for exactly these names, made when it is asked for first."""

    def __init__(self, certificates):
        super().__init__()
        self.certificates = certificates

    def __missing__(self, kind):
        names = kind.removeprefix("names:").split(",")
        if not kind.startswith("names:") or not all(re.fullmatch(r"(\*\.)?[a-z0-9.-]+", name) for name in names):
            raise KeyError(kind)
        file = f"names{len(self)}"
        self.certificates.make(file, ",".join(f"DNS:{name}" for name in names), subject=names[0])
        context = self[kind] = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(self.certificates.folder / f"{file}.crt", self.certificates.folder / f"{file}.key")
        return context


class Servers:
    """The containers: two Dovecots and a Postfix in a network of their own."""

    def __init__(self, certificates):
        self.name = f"mail-{os.getpid()}"
        self.certificates = certificates
        self.token_key = secrets.token_bytes(32)
        self.made = []

    def start(self, ports):
        # A registry refuses a request now and then, and gives the next one.
        run("sh", str(HERE.parent.parent / "tool/pull_images.sh"), DOVECOT, POSTFIX)
        run("docker", "network", "create", self.name)
        common = {"etc/dovecot/test/server.crt": self.certificates.read("good.crt"),
                  "etc/dovecot/test/server.key": self.certificates.read("good.key"),
                  "etc/dovecot/test/keys/default/HS256/default": base64.b64encode(self.token_key),
                  "srv/vmail/all": None}
        dovecot = (HERE / "config/dovecot.conf").read_bytes()
        old = dovecot + (HERE / "config/plain.conf").read_bytes()
        for which, config, names in (("dovecot", dovecot, ("imaps", "imap")), ("old", old, ("oldImaps", "oldImap"))):
            self.container(which, DOVECOT, {**common, "etc/dovecot/dovecot.conf": config},
                           {ports[names[0]]: 993, ports[names[1]]: 143}, ["-e", f"TEST_PASSWORD={PASSWORD}"], [])
        self.container("postfix", POSTFIX,
                       {"etc/postfix/test/server.crt": self.certificates.read("good.crt"),
                        "etc/postfix/test/server.key": self.certificates.read("good.key"),
                        "etc/postfix/main.cf": (HERE / "config/main.cf").read_bytes(),
                        "etc/postfix/master.cf": (HERE / "config/master.cf").read_bytes()},
                       {ports["smtps"]: 465, ports["smtp"]: 587}, ["--entrypoint", "postfix"], ["start-fg"])

    def container(self, which, image, files, ports, options, command):
        name = f"{self.name}-{which}"
        self.made.append(name)
        published = [f"--publish=127.0.0.1:{outside}:{inside}" for outside, inside in ports.items()]
        run("docker", "create", "--no-healthcheck", "--name", name, "--network", self.name, "--network-alias", which,
            # The containers find each other by name; a question for any other name goes nowhere.
            "--dns=127.0.0.1", *published, *options, image, *command)
        # Copied, because Docker on a Mac does not see every folder.
        run("docker", "cp", "-", f"{name}:/", input=pack(files))
        run("docker", "start", name)

    def stop(self):
        for name in self.made:
            subprocess.run(["docker", "rm", "-fv", name], capture_output=True)
        subprocess.run(["docker", "network", "rm", self.name], capture_output=True)

    def logs(self, which):
        done = subprocess.run(["docker", "logs", f"{self.name}-{which}"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return done.stdout.decode(errors="replace")

    def doveadm(self, server, *arguments):
        run("docker", "exec", f"{self.name}-{server}", "doveadm", *arguments)

    def fill(self, server, user, count, seed):
        """Puts invented mails into an empty INBOX."""
        folder = f"/srv/vmail/all/{user}/mail"
        # Makes the folder with the right owner first.
        self.doveadm(server, "mailbox", "status", "-u", user, "messages", "INBOX")
        run("docker", "exec", "-i", f"{self.name}-{server}", "tar", "-x", "-C", folder, input=mailbox.archive(count, seed))
        self.doveadm(server, "force-resync", "-u", user, "INBOX")

    def state(self, server, user, folder):
        found = run("docker", "exec", f"{self.name}-{server}", "doveadm", "-f", "json", "fetch", "-u", user, "uid flags text",
                    "mailbox", folder, "all")
        return {mail["uid"]: [sorted(f for f in mail["flags"].split() if f != "\\Recent"),
                              hashlib.sha256(mail["text"].replace("\r\n", "\n").rstrip().encode()).hexdigest()] for mail in json.loads(found)}

    def token(self, user, seconds):
        """A signed token for signing in without a password, already over if "seconds" is negative."""
        now = int(time.time())
        parts = [{"alg": "HS256", "typ": "JWT"}, {"email": user, "sub": user, "iat": now - 86400, "exp": now + seconds}]
        body = ".".join(base64.urlsafe_b64encode(json.dumps(p).encode()).decode().rstrip("=") for p in parts)
        seal = hmac.new(self.token_key, body.encode(), hashlib.sha256).digest()
        return body + "." + base64.urlsafe_b64encode(seal).decode().rstrip("=")


class Control:
    """What a test can ask for with POST and JSON. The secret in the address keeps web pages out.

    open {plan, see faults.py} -> {port}    change {port, plan}    cut {port}    records {port} -> [...]    shut {port}
    fill {user, count, seed, server}        uidvalidity {user, folder, value, server}
    token {user, seconds} -> {token}        logs {server} -> {text}
    stir {user, count, seed, server}        changes an INBOX at random, as another program would
    state {user, folder, server} -> {uid: [flags, SHA-256 of the mail]}, not over IMAP;
                                            the mail with \\n for a line end and no space at its end
    """

    def __init__(self, servers, certificates, ports, spare):
        self.servers, self.spare, self.listeners = servers, spare, {}
        self.contexts = certificates.contexts()
        self.trusted = ssl.create_default_context(cafile=certificates.folder / "ca.crt")
        self.targets = {name: ("127.0.0.1", port, name.lower().endswith("s")) for name, port in ports.items() if name != "control"}
        # A connection that ends badly is the purpose here.
        logging.getLogger("asyncio").setLevel(logging.CRITICAL)
        self.loop = asyncio.new_event_loop()
        threading.Thread(target=self.loop.run_forever, daemon=True).start()

    def wait(self, work):
        return asyncio.run_coroutine_threadsafe(work, self.loop).result(30)

    def do_open(self, plan):
        listener = faults.Listener(plan, self.targets, self.contexts, self.trusted)
        for port in self.spare or [0]:
            if port not in self.listeners:
                try:
                    port = self.wait(listener.open(port))
                except OSError:
                    continue
                self.listeners[port] = listener
                return {"port": port}
        raise ValueError("no port is left; shut some")

    def do_change(self, plan):
        self.listeners[plan.pop("port")].plan = plan

    def do_cut(self, asked):
        self.wait(self.listeners[asked["port"]].cut())

    def do_records(self, asked):
        return self.listeners[asked["port"]].records

    def do_shut(self, asked):
        self.wait(self.listeners.pop(asked["port"]).shut())

    def do_fill(self, asked):
        self.servers.fill(asked.get("server", "dovecot"), self.known(asked), int(asked["count"]), int(asked.get("seed", 1)))

    def do_uidvalidity(self, asked):
        self.servers.doveadm(asked.get("server", "dovecot"), "mailbox", "update", "-u", self.known(asked),
                             "--uid-validity", str(int(asked["value"])), "--", asked.get("folder", "INBOX"))

    def do_token(self, asked):
        return {"token": self.servers.token(self.known(asked), int(asked.get("seconds", 3600)))}

    def do_stir(self, asked):
        chosen = random.Random(int(asked["seed"]))
        port = self.targets["oldImaps" if asked.get("server") == "old" else "imaps"][1]
        done = dict.fromkeys(["added", "marked", "removed", "moved"], 0)
        with imaplib.IMAP4_SSL("localhost", port, ssl_context=self.trusted) as other:
            other.authenticate("PLAIN", lambda _: f"\0{self.known(asked)}\0{PASSWORD}".encode())
            other.select()
            uids = [int(u) for u in other.uid("SEARCH", "ALL")[1][0].split()]
            for number in range(int(asked["count"])):
                what = chosen.choices(["added", "marked", "removed", "moved"], [3, 6, 1, 1])[0]
                if what == "added" or not uids:
                    what = "added"
                    _, content, _ = mailbox.mail(chosen, chosen.randrange(10 ** 6), [])
                    answer = other.append("INBOX", None, None, content)
                    uids.append(int(re.search(rb"APPENDUID \d+ (\d+)", answer[1][0])[1]))
                else:
                    uid = chosen.choice(uids)
                    if what == "marked":
                        flags = " ".join(chosen.sample(["\\Seen", "\\Flagged", "\\Answered", "$Forwarded", "invented"], 2))
                        answer = other.uid("STORE", str(uid), chosen.choice(["+FLAGS", "-FLAGS", "FLAGS"]), f"({flags})")
                    elif what == "moved":
                        answer = other.uid("MOVE", str(uid), "Archive")
                    else:
                        other.uid("STORE", str(uid), "+FLAGS", "(\\Deleted)")
                        answer = other.uid("EXPUNGE", str(uid))
                    if what != "marked":
                        uids.remove(uid)
                if answer[0] != "OK":
                    raise ValueError(f"{what}: {answer}")
                done[what] += 1
        return done

    def do_state(self, asked):
        return self.servers.state(asked.get("server", "dovecot"), self.known(asked), asked.get("folder", "INBOX"))

    def do_logs(self, asked):
        return {"text": self.servers.logs(asked.get("server", "dovecot"))}

    @staticmethod
    def known(asked):
        if not USER.fullmatch(asked["user"]):
            raise ValueError("no such user")
        return asked["user"]

    def serve(self, port):
        control, secret = self, secrets.token_urlsafe(24)

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                path = urllib.parse.urlsplit(self.path).path.strip("/").split("/")
                work = getattr(control, f"do_{path[-1]}", None)
                if len(path) != 2 or not secrets.compare_digest(path[0], secret) or work is None:
                    return self.answer(404, None)
                try:
                    asked = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or "{}")
                    self.answer(200, work(asked))
                except (Exception, SystemExit) as error:  # noqa: BLE001 - told to the test
                    self.answer(500, f"{type(error).__name__}: {error}")

            def answer(self, status, value):
                body = json.dumps(value).encode()
                self.send_response(status)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *_):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return f"http://127.0.0.1:{server.server_port}/{secret}"


def ready(ports, certificates):
    """Waits until every server greets."""
    trusted = ssl.create_default_context(cafile=certificates.folder / "ca.crt")
    import socket
    for name, port in ports.items():
        if name == "control":
            continue
        for _ in range(240):
            try:
                with socket.create_connection(("127.0.0.1", port), 5) as plain:
                    if name.endswith("s"):
                        with trusted.wrap_socket(plain, server_hostname="localhost") as secure:
                            greeting = secure.recv(100)
                    else:
                        greeting = plain.recv(100)
                if greeting.startswith((b"* OK", b"220")):
                    break
            except OSError:
                pass
            time.sleep(.25)
        else:
            raise SystemExit(f"the mail server for {name} did not start")


def free_ports(first):
    """Ports for the servers and spare ones for tests: from "first" on, or whichever are free."""
    if first:
        return dict(zip(NAMES, range(first, first + len(NAMES)))), list(range(first + len(NAMES), first + 19))
    import socket
    held = [socket.create_server(("127.0.0.1", 0)) for _ in NAMES]
    ports = {name: one.getsockname()[1] for name, one in zip(NAMES, held)}
    for one in held:
        one.close()
    return ports, []


def main():
    if len(sys.argv) < 2:
        raise SystemExit("usage: serve.py <command> [arguments]")
    ports, spare = free_ports(int(os.environ.get("MAIL_PORT", 0)))
    with tempfile.TemporaryDirectory() as folder:
        certificates = Certificates(pathlib.Path(folder))
        servers = Servers(certificates)
        try:
            servers.start(ports)
            try:
                ready(ports, certificates)
            except SystemExit:
                for which in ("dovecot", "old", "postfix"):
                    print(f"== {which}\n{servers.logs(which)[-3000:]}", file=sys.stderr)
                raise
            control = Control(servers, certificates, ports, spare).serve(ports["control"])
            words = {"MAIL_HOST": "localhost", "MAIL_CA": f"{folder}/ca.crt", "MAIL_PASSWORD": PASSWORD, "MAIL_CONTROL": control,
                     **{"MAIL_" + re.sub("([A-Z])", r"_\1", n).upper(): str(p) for n, p in ports.items() if n != "control"}}
            return subprocess.run(sys.argv[1:], env={**os.environ, **words}).returncode
        finally:
            # Whoever is impatient would leave the containers behind.
            for number in ENDING:
                signal.signal(number, signal.SIG_IGN)
            servers.stop()


if __name__ == "__main__":
    for number in ENDING:
        signal.signal(number, lambda number, _: sys.exit(128 + number))
    sys.exit(main())
