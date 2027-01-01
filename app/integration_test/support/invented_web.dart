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

  /// The paths whose answer has begun to leave.
  final answered = <String>{};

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
    answered.add(path);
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
      case '/cleared':
        // As a service does it that begins anew.
        response.headers
          ..set('clear-site-data', '"cookies", "storage"')
          ..contentType = ContentType.html;
        response.write('<!doctype html><title>Cleared</title><p>Cleared</p>');
      case '/heavy':
        response.headers.set('cache-control', 'max-age=999999');
        response.write(marks.answer * 5000);
      case '/worker.js':
        response.headers.contentType = ContentType('text', 'javascript');
        response.write('self.onfetch=()=>{};');
      default:
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><html lang=en>'
          '<meta name=viewport content="width=device-width">'
          '<meta name=color-scheme content="light dark">'
          '<title>Invented Service</title><style>$_look</style><body><main>'
          '<svg viewBox="0 0 40 40"><rect width=40 height=40 rx=11 />'
          '<path d="M11 14l9 7 9-7M11 14v13h18V14z"/></svg>'
          '<h1>Invented Service</h1>${_form(path)}'
          '<script>$_help${_scripts(path, isSignedIn: isSignedIn)}</script>',
        );
    }
    await response.close();
  }

  /// A service that never was, in a look of its own, light and dark.
  static const _look = '''
:root{color-scheme:light dark;--ground:#eef1f7;--text:#1a2030;--quiet:#5c667c;--field:#fff;--line:#c7cfdd;--mark:#3553c8;--on:#fff}
@media(prefers-color-scheme:dark){:root{--ground:#151a26;--text:#eef1f8;--quiet:#a3adc2;--field:#1f2636;--line:#3a4459;--mark:#8ea4ff;--on:#141a2b}}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;padding:24px;background:var(--ground);color:var(--text);font:16px/1.4 system-ui,sans-serif}
main{width:100%;max-width:320px}
svg{width:44px;display:block;margin:0 auto 14px;fill:var(--mark)}path{fill:none;stroke:var(--on);stroke-width:2.4;stroke-linejoin:round}
h1{font-size:23px;text-align:center;margin:0}p{text-align:center;color:var(--quiet);margin:4px 0 24px}
label{display:block;font-size:14px;font-weight:600;margin:0 0 14px}
input{display:block;width:100%;margin-top:6px;padding:11px 12px;border:1px solid var(--line);border-radius:9px;background:var(--field);color:inherit;font:inherit}
.small input,.small select{font-size:14px}
select{display:block;width:100%;margin-top:6px;padding:10px}
button{width:100%;padding:12px;margin-top:6px;border:0;border-radius:9px;background:var(--mark);color:var(--on);font:inherit;font-weight:600}
''';

  String _form(String path) => switch (path) {
    '/login' =>
      '<p>Sign in to go on</p><label>Email<input value="robin@service.test">'
          '</label><label>Password<input type=password id=password '
          'value="${marks.password}"></label>',
    '/factor' =>
      '<p>Enter the code from your other device</p>'
          '<label>Code<input inputmode=numeric value="204 816"></label>',
    '/check' => '<p>A short check before you go on</p>',
    // Longer than a phone, and with letters so small that iOS comes closer.
    '/form' || '/anew' =>
      '<p>Sign in to go on</p><div class=small>'
          '<label>Name<input autocomplete=username id=name></label>'
          '<label>Password<input type=password id=secret '
          'autocomplete=current-password></label>'
          '<label>Country<select id=country aria-label=Country>'
          '<option>Norway<option>Iceland<option>Finland</select></label></div>'
          '<p style="margin:500px 0">Further down</p>'
          '<div class=small><label>Code<input id=code inputmode=numeric '
          'autocomplete=one-time-code></label></div>',
    _ => '<p>$path</p>',
  };

  /// As some pages do whenever their size changes: what was pressed is gone.
  static const _drawsAnew = '''
addEventListener('resize',()=>{for(const e of document.querySelectorAll('input'))e.replaceWith(e.cloneNode())});
''';

  static const _help = '''
const post=(to,target)=>{let f=document.createElement('form');f.method='POST';f.action=to;if(target)f.target=target;document.body.append(f);f.submit()};
const frame=(to,name)=>{let i=document.createElement('iframe');if(name)i.name=name;i.src=to;document.body.append(i);return i};
const report=(what,value)=>fetch('/report?'+new URLSearchParams({[what]:String(value)}));
const button=(name,then,text)=>{let b=document.createElement('button');b.id=name;b.textContent=text;b.onclick=then;document.querySelector('main').append(b)};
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
''';

  String _scripts(String path, {required bool isSignedIn}) => switch (path) {
    '/login' =>
      '$_leaving'
          "button('next',()=>post('/login?next='+(location.hash.slice(1)||'enter')),'Sign in');",
    '/factor' => "button('next',()=>post('/enter'),'Go on');",
    // A check in a frame of the service, and one that comes from elsewhere.
    '/check' =>
      "frame('https://check.service.test/inner');frame('$out/hit/check');"
          "button('next',()=>post('/enter'),'Go on');",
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
    // How much of it is seen, and what is typed.
    '/form' || '/anew' =>
      '''
${path == '/anew' ? _drawsAnew : ''}
document.cookie='visible=${marks.visible}; path=/; secure';localStorage.setItem('kept','${marks.storage}');
const all=()=>{let v=window.visualViewport,o=(n)=>{let r=document.getElementById(n).getBoundingClientRect();
return[r.top-v.offsetTop,r.bottom-v.offsetTop].map((y)=>Math.round(y*v.scale))};
report('view',JSON.stringify({scale:v.scale,width:Math.round(v.width),height:Math.round(v.height*v.scale),wide:innerWidth,
dark:matchMedia('(prefers-color-scheme: dark)').matches,
focus:document.activeElement?.id||'',name:o('name'),code:o('code')}))};
for(let n of ['resize','scroll'])window.visualViewport.addEventListener(n,all);
matchMedia('(prefers-color-scheme: dark)').addEventListener('change',all);
for(let n of ['focusin','focusout'])document.addEventListener(n,()=>setTimeout(all));
document.oninput=(e)=>report('typed '+e.target.id,e.target.value);
all();
button('next',()=>post('/enter'),'Sign in');
''',
    // Each asks for something that a page may not have, by a real finger.
    '/asking' =>
      '''
const ask=(n,p)=>button(n,()=>{report('pressed',n);(async()=>p())().then(v=>report(n,'granted '+v),e=>report(n,'refused '+(e.name||e.code||e)))},n);
const link=(n,to,more)=>{let a=document.createElement('a');a.textContent=n;a.href=to;Object.assign(a,more||{});a.style='display:block;padding:12px';
a.addEventListener('click',()=>report('pressed',n));document.querySelector('main').append(a)};
ask('camera',()=>navigator.mediaDevices.getUserMedia({video:true}));
ask('microphone',()=>navigator.mediaDevices.getUserMedia({audio:true}));
ask('place',()=>new Promise((y,n)=>navigator.geolocation.getCurrentPosition(y,n,{timeout:4000})));
ask('motion',()=>DeviceMotionEvent.requestPermission().then(v=>{if(v!='granted')throw{name:v};return v}));
ask('notices',()=>Notification.requestPermission().then(v=>{if(v!='granted')throw{name:v};return v}));
ask('share',()=>navigator.share({title:'x',url:'https://www.service.test/shared'}));
ask('clipboard',()=>navigator.clipboard.readText());
ask('passkey',()=>navigator.credentials.get({publicKey:{challenge:new Uint8Array(32),rpId:'service.test'}}));
ask('dialog',()=>{alert('page says');return confirm('page asks')+' '+prompt('page wants')});
ask('print',()=>print());
ask('full',()=>document.documentElement.requestFullscreen());
ask('opened',()=>String(window.open('$out/hit/opened')));
ask('left',()=>{location.href='$out/hit/left'});
ask('app',()=>{location.href='itms-apps://apps.apple.com/hit'});
let f=document.createElement('input');f.type='file';f.id='file';f.style.display='none';f.oncancel=()=>report('file','cancelled');document.body.append(f);
ask('choose',()=>f.click());
link('outside','$out/hit/outside');
link('beside','$out/hit/beside',{target:'_blank'});
link('phone','tel:5550100');
link('matrix','matrix:r/hit');
link('saved','/heavy',{download:'kept.txt'});
link('stored','/file');
''',
    // One that wants the whole screen by itself, and one that is asked to.
    '/film' =>
      '''
for(let n of ['plain','inline']){let v=document.createElement('video');v.src='data:video/mp4;base64,$_film';
v.loop=true;v.muted=true;v.playsInline=n=='inline';v.style.height='60px';
v.addEventListener('webkitbeginfullscreen',()=>report('began',n));v.addEventListener('webkitendfullscreen',()=>report('ended',n));
document.querySelector('main').append(v);
button(n,()=>v.play().then(()=>report(n,'plays'),e=>report(n,'refused '+e.name)),n);
if(v.playsInline)button('whole',()=>v.webkitEnterFullscreen(),'whole')}
''',
    '/drop' =>
      "document.body.insertAdjacentHTML('beforeend','<a href=\"/ok\" style=\"padding:20px\">dragged</a>"
          "<textarea id=target aria-label=Target style=\"width:90%;height:120px\"></textarea>');",
    '/links-by-form' => "button('next',()=>post('/go?code=303&to=https://check.service.test/ok'),'next');",
    '/links-by-script' => "button('next',()=>{location.href='https://check.service.test/ok'},'next');",
    // What only somebody at the page can begin, and what needs no address.
    '/more' =>
      "document.body.insertAdjacentHTML('beforeend','<input type=file id=file>');"
          "window.onbeforeprint=()=>report('print','begun');"
          "document.onfullscreenchange=()=>report('full','there');",
    _ when path.startsWith('/try/') => tries[path.substring(5)]!,
    _ => '',
  };

  /// Twenty seconds of blue.
  static const _film =
      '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';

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
