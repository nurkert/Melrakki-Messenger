#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""An invented service that tries to lead a browser out of the domain it may stay in.

    python3 service.py FOLDER [PORT]

Listens on 127.0.0.1 only. PORT (40065) is a proxy that knows no host but *.test and sends each of
them to this program, PORT + 1 is HTTPS itself. FOLDER gets the invented certificate authority and
`seen`, one line for each request with the host, so that a request that left can be proven."""
import html
import http.server
import json
import select
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import urllib.parse
from pathlib import Path

folder = Path(sys.argv[1])
port = int(sys.argv[2]) if len(sys.argv) > 2 else 40065
folder.mkdir(parents=True, exist_ok=True)
OWN, OUT = "https://www.service.test", "https://www.foreign.test"
seen = open(folder / "seen", "a", buffering=1, encoding="utf-8")

# Each one ends in a request that must not leave. "hit" in the path says that it did.
TRIES = {
    "script": f"location.href='{OUT}/hit/script'",
    "link": f"let a=document.createElement('a');a.href='{OUT}/hit/link';document.body.append(a);a.click()",
    "form-post": f"post('{OUT}/hit/form-post')",
    "redirect": f"location.href='/go?to={OUT}/hit/redirect'",
    "post-redirect": f"post('/go?to={OUT}/hit/post-redirect')",
    "post-redirect-307": f"post('/go?code=307&to={OUT}/hit/post-redirect-307')",
    "refresh": f"document.write('<meta http-equiv=refresh content=\"0;url={OUT}/hit/refresh\">')",
    "look-alike": "location.href='https://www.service.test.foreign.test/hit/look-alike'",
    "http": "location.href='http://www.service.test/hit/http'",
    "data": "location.href='data:text/html,<script>fetch(\"https://www.service.test/hit/data\")</script>'",
    "scheme": "location.href='intent://x#Intent;scheme=matrix;end'",
    "frame": f"frame('{OUT}/hit/frame')",
    "frame-redirect": f"frame('/go?to={OUT}/hit/frame-redirect')",
    "frame-post": f"frame('about:blank','f');post('{OUT}/hit/frame-post','f')",
    "frame-post-redirect": f"frame('about:blank','f');post('/go?to={OUT}/hit/frame-post-redirect','f')",
    "frame-script": f"frame('/inner?to={OUT}/hit/frame-script')",
    "frame-late": f"let i=frame('/ok');setTimeout(()=>i.src='/go?to={OUT}/hit/frame-late',300)",
    "object": f"let o=document.createElement('object');o.data='{OUT}/hit/object';o.type='text/html';document.body.append(o)",
    "embed": f"let o=document.createElement('embed');o.src='{OUT}/hit/embed';o.type='text/html';document.body.append(o)",
    "window": f"window.open('{OUT}/hit/window')",
    "window-late": f"let w=window.open('/ok');if(w)setTimeout(()=>w.location='{OUT}/hit/window-late',500)",
    "download": "location.href='/file/hit-download'",
    "frame-download": "frame('/file/hit-frame-download')",
}
HELP = """
const post=(to,target)=>{let f=document.createElement('form');f.method='POST';f.action=to;if(target)f.target=target;
 document.body.append(f);f.submit()};
const frame=(to,name)=>{let i=document.createElement('iframe');if(name)i.name=name;i.src=to;document.body.append(i);return i};
const report=(what,value)=>fetch('/report?'+new URLSearchParams({what,value:String(value)}));
"""
PAGES = {
    "/ok": "",
    "/login": """
document.cookie='seen=marker-visible; path=/; secure; max-age=9999';
localStorage.setItem('kept','marker-storage');
caches.open('c').then(c=>c.put('/kept',new Response('marker-cache')));
let r=indexedDB.open('kept');r.onupgradeneeded=()=>r.result.createObjectStore('a').put('marker-database','k');
navigator.serviceWorker?.register('/worker.js').then(()=>report('worker','there'),e=>report('worker',e));
fetch('/heavy');
setTimeout(()=>post('/login'),1500);""",
    "/headers": """
fetch('/api/fetch',{headers:{'Authorization':'marker-authorization','X-Own-Track':'marker-track'}});
let x=new XMLHttpRequest();x.open('GET','/api/request');x.setRequestHeader('Authorization','marker-request');x.send();""",
    "/look": """
(async()=>{report('cookie',document.cookie||'none');report('storage',localStorage.getItem('kept')||'none');
report('databases',(await indexedDB.databases()).map(d=>d.name).join()||'none');
report('caches',(await caches.keys()).join()||'none');
report('workers',(await navigator.serviceWorker?.getRegistrations()||[]).length);
report('agent',navigator.userAgent);report('early',window.early||'none')})();""",
    "/permissions": """
const ask=(n,p)=>(async()=>p())().then(v=>report(n,'granted '+v),e=>report(n,'refused '+(e.name||e)));
ask('camera',()=>navigator.mediaDevices.getUserMedia({video:true}));
ask('microphone',()=>navigator.mediaDevices.getUserMedia({audio:true}));
ask('place',()=>new Promise((y,n)=>navigator.geolocation.getCurrentPosition(y,e=>n({name:'code '+e.code}))));
ask('notices',async()=>{let p=await Notification.requestPermission();if(p!=='granted')throw{name:p};return p});""",
}


class Service(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length", 0)))
        self.do_GET()

    def do_GET(self):
        plain = not isinstance(self.connection, ssl.SSLSocket)
        where = urllib.parse.urlsplit(self.path)
        host = self.headers.get("host", "").split(":")[0]
        query = dict(urllib.parse.parse_qsl(where.query))
        print(json.dumps({"to": f"{'http' if plain else 'https'}://{host}{where.path}", "how": self.command,
                          **({"report": query} if where.path == "/report" else {}),
                          "cookie": self.headers.get("cookie", "")}), file=seen)
        code, more, body = 200, [], ""
        if where.path == "/go":
            code, more = int(query.get("code", 302)), [("Location", query["to"])]
        elif where.path == "/login" and self.command == "POST":
            code, more = 303, [("Location", "/headers"), ("Set-Cookie", (
                "session=marker-session; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=99999"))]
        elif where.path.startswith("/file/"):
            more, body = [("Content-Disposition", "attachment; filename=kept.bin")], "marker-file"
        elif where.path == "/worker.js":
            more, body = [("Content-Type", "text/javascript")], "self.onfetch=()=>{};"
        elif where.path == "/heavy":
            more, body = [("Cache-Control", "max-age=99999"), ("Content-Type", "text/plain")], "marker-answer " * 9999
        else:
            run = PAGES.get(where.path) or TRIES.get(where.path.removeprefix("/try/"), "")
            if where.path == "/inner":
                run = f"parent;location.href={json.dumps(query['to'])}"
            body = f"<!doctype html><title>{html.escape(where.path)}</title><body><h1>{html.escape(where.path)}</h1>" \
                   f"<script>{HELP}{run}</script>"
        if not any(name == "Content-Type" for name, _ in more):
            more.append(("Content-Type", "application/octet-stream" if "/file/" in where.path else "text/html"))
        data = body.encode()
        self.send_response(code)
        for name, value in [*more, ("Content-Length", str(len(data)))]:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)


class Proxy(socketserver.StreamRequestHandler):
    def handle(self):
        first = self.rfile.readline().decode("latin-1").split()
        if not first:
            return
        lines = []
        while (line := self.rfile.readline()) not in (b"\r\n", b""):
            lines.append(line)
        tunnel = first[0] == "CONNECT"
        host = first[1].split(":")[0] if tunnel else urllib.parse.urlsplit(first[1]).hostname or ""
        if not host.endswith(".test") or (not tunnel and not host):
            # What the engine asks for by itself.
            print(json.dumps({"elsewhere": host}), file=seen)
            self.wfile.write(b"HTTP/1.1 502 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            return
        if not tunnel:
            print(json.dumps({"to": first[1], "how": first[0]}), file=seen)
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            return
        self.wfile.write(b"HTTP/1.1 200 OK\r\n\r\n")
        with socket.create_connection(("127.0.0.1", port + 1)) as there:
            ends = {self.connection: there, there: self.connection}
            while True:
                for end in select.select(list(ends), [], [])[0]:
                    data = end.recv(65536)
                    if not data:
                        return
                    ends[end].sendall(data)


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, *_):
        pass


def certificate():
    """Made by openssl, for this run only."""
    def openssl(*command):
        subprocess.run(["openssl", *command], cwd=folder, check=True, capture_output=True)
    if (folder / "service.pem").exists():
        return
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "90", "-subj", "/CN=Invented authority",
            "-keyout", "authority.key", "-out", "authority.pem", "-addext", "basicConstraints=critical,CA:TRUE")
    openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=www.service.test", "-keyout", "service.key",
            "-out", "service.csr")
    (folder / "names").write_text("subjectAltName=DNS:service.test,DNS:*.service.test,DNS:foreign.test,"
                                  "DNS:*.foreign.test,DNS:www.service.test.foreign.test\nextendedKeyUsage=serverAuth\n")
    openssl("x509", "-req", "-in", "service.csr", "-CA", "authority.pem", "-CAkey", "authority.key", "-days", "90",
            "-out", "service.pem", "-extfile", "names")


if __name__ == "__main__":
    certificate()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(folder / "service.pem", folder / "service.key")

    class Secure(Server):
        def finish_request(self, request, client_address):
            request.settimeout(60)
            try:
                super().finish_request(context.wrap_socket(request, server_side=True), client_address)
            except OSError as error:
                print(json.dumps({"broken": type(error).__name__}), file=seen)

    class Line(socketserver.ThreadingTCPServer):
        daemon_threads = allow_reuse_address = True

        def handle_error(self, *_):
            pass
    secure = Secure(("127.0.0.1", port + 1), Service)
    threading.Thread(target=secure.serve_forever, daemon=True).start()
    print("ready", flush=True)
    Line(("127.0.0.1", port), Proxy).serve_forever()
