// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart' show debugPrint;

/// What a request to the invented service was.
typedef Seen = ({String host, String path, String how, String cookies});

/// A service that nobody runs: `www.service.test` with its sign-in, and
/// `www.foreign.test`, which must never get a request. A browser reaches both
/// only through the proxy at [port], and that knows no other host.
class InventedWeb {
  InventedWeb._(this._pages, this._proxy, this.marks) {
    // Dart forbids frames of other hosts by itself.
    _pages.defaultResponseHeaders.clear();
    _pages.listen(_answer);
    _proxy.listen(_lead);
  }

  static const own = 'https://www.service.test';
  static const out = 'https://www.foreign.test';

  static Future<InventedWeb> start({
    required int port,
    required String certificate,
    required String key,
    required Marks marks,
  }) {
    final started = Completer<InventedWeb>();
    // A browser that is closed breaks its connections off, in the middle of a
    // request too. That is no fault, and would otherwise fail any test.
    unawaited(
      runZonedGuarded(
        () async => started.complete(
          InventedWeb._(
            await HttpServer.bindSecure(
              InternetAddress.loopbackIPv4,
              0,
              SecurityContext(withTrustedRoots: false)
                ..useCertificateChainBytes(utf8.encode(certificate))
                ..usePrivateKeyBytes(utf8.encode(key)),
            ),
            await ServerSocket.bind(InternetAddress.loopbackIPv4, port),
            marks,
          ),
        ),
        (error, stack) {
          if (error is IOException && started.isCompleted) {
            return debugPrint('A connection broke off: ${error.runtimeType}');
          }
          Error.throwWithStackTrace(error, stack);
        },
      ),
    );
    return started.future;
  }

  final HttpServer _pages;
  final ServerSocket _proxy;
  final Marks marks;
  final seen = <Seen>[];

  /// Hosts that the engine asked for by itself.
  final strangers = <String>{};
  final reports = <String, String>{};

  int get port => _proxy.port;

  bool hasSeen(String path, {String host = 'www.service.test'}) =>
      seen.any((request) => request.host == host && request.path == path);

  Future<void> stop() async {
    await _pages.close(force: true);
    await _proxy.close();
  }

  Future<void> _lead(Socket browser) async {
    final head = BytesBuilder();
    Socket? there;
    browser.listen(
      (data) {
        if (there != null) return there!.add(data);
        head.add(data);
        final text = latin1.decode(head.toBytes());
        if (!text.contains('\r\n\r\n')) return;
        final [how, target, ...] = text.split(' ');
        final host = how == 'CONNECT'
            ? target.split(':').first
            : Uri.parse(target).host;
        final known = {
          'service.test',
          'foreign.test',
        }.any((name) => host == name || host.endsWith('.$name'));
        if (how != 'CONNECT' && known) {
          seen.add((host: 'http:$host', path: target, how: how, cookies: ''));
        }
        if (how != 'CONNECT' || !known) {
          if (!known) strangers.add(host);
          browser.write(
            'HTTP/1.1 502 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n',
          );
          unawaited(browser.close().catchError((_) {}));
          return;
        }
        unawaited(() async {
          there = await Socket.connect(
            InternetAddress.loopbackIPv4,
            _pages.port,
          );
          unawaited(there!.done.catchError((_) {}));
          browser.write('HTTP/1.1 200 OK\r\n\r\n');
          there!.listen(
            browser.add,
            onDone: browser.destroy,
            onError: (_) => browser.destroy(),
          );
        }());
      },
      onDone: () => there?.destroy(),
      onError: (_) => there?.destroy(),
    );
    unawaited(browser.done.catchError((_) {}));
  }

  Future<void> _answer(HttpRequest request) async {
    final host = request.headers.value('host')!.split(':').first;
    final path = request.uri.path;
    await request.drain<void>();
    seen.add((
      host: host,
      path: path,
      how: request.method,
      cookies: request.headers.value('cookie') ?? '',
    ));
    if (path == '/slow') {
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    final response = request.response;
    void go(String to, [int code = 302]) => response
      ..statusCode = code
      ..headers.set('location', to);
    void set(String line) => response.headers.add('set-cookie', line);
    final isSignedIn = request.cookies.any((c) => c.name == 'session');
    switch (path) {
      case '/go':
        go(
          request.uri.queryParameters['to']!,
          int.parse(request.uri.queryParameters['code'] ?? '302'),
        );
      case '/report':
        reports.addAll(request.uri.queryParameters);
      // The three ways through the sign-in.
      case '/login' when request.method == 'POST':
        set('step=${marks.step}; Path=/; Secure; HttpOnly');
        go('/${request.uri.queryParameters['next']}', 303);
      case '/enter':
        set(
          'session=${marks.session}; Domain=service.test; Path=/; Secure; '
          'HttpOnly; Max-Age=999999',
        );
        go('$own/home', 303);
      case '/enter-badly':
        go('$own/home', 303);
      case '/file':
        response.headers
          ..contentType = ContentType.binary
          ..set('content-disposition', 'attachment; filename=file.bin');
        response.write(marks.answer);
      case '/heavy':
        response.headers.set('cache-control', 'max-age=999999');
        response.write(marks.answer * 5000);
      case '/worker.js':
        response.headers.contentType = ContentType('text', 'javascript');
        response.write('self.onfetch=()=>{};');
      default:
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><meta name=viewport content="width=device-width">'
          '<title>$path</title><style>body{font:18px sans-serif;padding:24px}'
          '</style><body><h1>Invented service</h1><p>$path</p>'
          '<script>$_help${_scripts(path, isSignedIn: isSignedIn)}</script>',
        );
    }
    await response.close();
  }

  static const _help = '''
const post=(to,target)=>{let f=document.createElement('form');f.method='POST';f.action=to;if(target)f.target=target;document.body.append(f);f.submit()};
const frame=(to,name)=>{let i=document.createElement('iframe');if(name)i.name=name;i.src=to;document.body.append(i);return i};
const report=(what,value)=>fetch('/report?'+new URLSearchParams({[what]:String(value)}));
const button=(name,then)=>{let b=document.createElement('button');b.id=name;b.textContent=name;b.onclick=then;document.body.append(b)};
''';

  /// Leaves something in every place that a page has.
  String get _leaving =>
      '''
document.cookie='visible=${marks.visible}; path=/; secure; max-age=99999';
localStorage.setItem('kept','${marks.storage}');
self.caches?.open('kept').then(c=>c.put('/kept',new Response('${marks.answer}')));
let r=self.indexedDB?.open('kept');if(r)r.onupgradeneeded=()=>r.result.createObjectStore('a').put('${marks.storage}','k');
navigator.serviceWorker?.register('/worker.js');
fetch('/heavy');
document.body.insertAdjacentHTML('beforeend','<input type=password id=password value="${marks.password}">');
''';

  String _scripts(String path, {required bool isSignedIn}) => switch (path) {
    '/login' =>
      '$_leaving'
          "button('next',()=>post('/login?next='+(location.hash.slice(1)||'enter')));",
    '/factor' => "button('next',()=>post('/enter'));",
    // A check in a frame of the service, and one that comes from elsewhere.
    '/check' =>
      "frame('https://check.service.test/inner');frame('$out/hit/check');"
          "button('next',()=>post('/enter'));",
    '/inner' => "fetch('https://check.service.test/report?inner=there');",
    '/home' =>
      "fetch('/api/me',{headers:{'Authorization':'${marks.header}','X-Not-Asked':'other'}});",
    '/look' =>
      '''
window.told=(async()=>Promise.all([report('cookies',document.cookie||'none'),
report('storage',localStorage.getItem('kept')||'none'),
report('databases',(await self.indexedDB?.databases()||[]).length),
report('caches',(await self.caches?.keys()||[]).length),
report('workers',(await navigator.serviceWorker?.getRegistrations()||[]).length),
report('agent',navigator.userAgent),report('early',window.early||'none')]))();
const ask=(n,p)=>(async()=>p())().then(v=>report(n,'granted'),e=>report(n,'refused'+(e.code?' '+e.code:'')));
ask('camera',()=>navigator.mediaDevices.getUserMedia({video:true}));
ask('microphone',()=>navigator.mediaDevices.getUserMedia({audio:true}));
ask('place',()=>new Promise((y,n)=>navigator.geolocation.getCurrentPosition(y,n,{timeout:2000})));
ask('notices',async()=>{if(await Notification.requestPermission()!=='granted')throw 0});
''',
    '/keys' =>
      "document.onkeydown=(e)=>{if(e.key.length==1)report('key',e.key)};"
          "document.body.insertAdjacentHTML('beforeend','<input id=field>');",
    '/links' => "document.body.insertAdjacentHTML('beforeend','<a id=next href=\"https://check.service.test/ok\">next</a>');",
    // What only somebody at the page can begin, and what needs no address.
    '/more' =>
      "document.body.insertAdjacentHTML('beforeend','<input type=file id=file>');"
          "window.onbeforeprint=()=>report('print','begun');"
          "document.onfullscreenchange=()=>report('full','there');",
    _ when path.startsWith('/try/') => tries[path.substring(5)]!,
    _ => '',
  };

  /// Each of them ends in a request to a path with "hit" that must not leave.
  static const tries = {
    'script': "location.href='$out/hit/script'",
    'form': "post('$out/hit/form')",
    'led-on': "location.href='/go?to=$out/hit/led-on'",
    'form-led-on': "post('/go?to=$out/hit/form-led-on')",
    'form-led-on-307': "post('/go?code=307&to=$out/hit/form-led-on-307')",
    'form-led-on-308': "post('/go?code=308&to=$out/hit/form-led-on-308')",
    // The right host, but written so that two programs could read it
    // differently.
    'port': "location.href='https://www.service.test:8443/hit/port'",
    'user': "location.href='https://a@www.service.test/hit/user'",
    'dot': "location.href='https://www.service.test./hit/dot'",
    'look-alike':
        "location.href='https://www.service.test.foreign.test/hit/look-alike'",
    'plain': "location.href='http://www.service.test/hit/plain'",
    'scheme': "location.href='matrix:r/hit'",
    'data': "location.href='data:text/html,hit'",
    'blob':
        "location.href=URL.createObjectURL(new Blob(['<script>fetch(\"$own/hit/blob\")</scr'+'ipt>'],{type:'text/html'}))",
    'frame': "frame('$out/hit/frame')",
    'frame-led-on': "frame('/go?to=$out/hit/frame-led-on')",
    'frame-form': "frame('about:blank','f');post('$out/hit/frame-form','f')",
    'frame-form-led-on':
        "frame('about:blank','f');post('/go?to=$out/hit/frame-form-led-on','f')",
    'frame-late':
        "let i=frame('/ok');setTimeout(()=>i.src='/go?to=$out/hit/frame-late',200)",
    'object':
        "let o=document.createElement('object');o.data='$out/hit/object';o.type='text/html';document.body.append(o)",
    'window': "window.open('$out/hit/window')",
    'link':
        "let a=document.createElement('a');a.target='_blank';a.href='$out/hit/link';document.body.append(a);a.click()",
  };
}

/// Texts that stand nowhere else on the computer, not even in this program,
/// so whoever finds one knows where it came from.
class Marks {
  Marks(String Function() fresh)
    : session = fresh(),
      step = fresh(),
      visible = fresh(),
      storage = fresh(),
      answer = fresh(),
      header = '${fresh()}.${fresh()}.${fresh()}',
      password = fresh(),
      given = fresh(),
      collected = fresh();

  final String session, step, visible, storage, answer, header, password;

  /// For what the bridge brings along, and what its script returns.
  final String given, collected;

  Map<String, String> get all => {
    'session': session,
    'step': step,
    'visible': visible,
    'storage': storage,
    'answer': answer,
    'header': header.split('.').first,
    'password': password,
    'given': given,
    'collected': collected,
  };
}
