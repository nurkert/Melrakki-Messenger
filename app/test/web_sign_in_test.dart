// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the app takes from the page of a service, and where that page may go.
// The real engines are tested by tool/test_web.sh.
import 'dart:async';
import 'dart:math';

import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_web/app_web.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_web.dart';

const own = 'https://www.service.test';

WebValue value(
  String id,
  WebSource source, {
  String? key,
  String? domain,
  String? url,
  String? pattern,
  bool isOptional = false,
}) => WebValue(
  id: id,
  isOptional: isOptional,
  pattern: pattern == null ? null : SafePattern(pattern),
  places: [
    WebPlace(
      source: source,
      key: key ?? id,
      domain: domain,
      url: url == null ? null : SafePattern(url),
    ),
  ],
);

final session = value('session', WebSource.cookie, domain: 'service.test');

WebPage page({
  List<WebValue>? values,
  bool isLinked = true,
  bool needsReview = false,
  WebScripts? scripts,
  List<WebCookie> cookies = const [],
  String? userAgent,
  bool asItself = false,
  bool asDesktop = false,
  Set<String> domains = const {'service.test'},
}) => WebPage(
  start: Uri.parse('$own/login'),
  domains: domains,
  values: values ?? [session],
  finishedAt: isLinked ? SafePattern(r'https://www\.service\.test/home') : null,
  needsReview: needsReview,
  scripts: scripts,
  cookies: cookies,
  userAgent: userAgent,
  asItself: asItself,
  asDesktop: asDesktop,
);

/// One sign-in in a time that the test moves.
final class Scene {
  Scene(this.time, WebPage page, {FakeWebEngine? engine, Duration? limit})
    : engine = engine ?? FakeWebEngine() {
    final start = DateTime(2030);
    signIn = WebSignIn(
      page: page,
      engine: this.engine,
      expiresAt: limit == null ? null : start.add(limit),
      now: () => start.add(time.elapsed),
    );
    unawaited(
      signIn.result.then((found) {
        isOver = true;
        values = found?.map(
          (id, value) => MapEntry(id, value.use((value) => value)),
        );
      }),
    );
    unawaited(signIn.start());
    settle();
  }

  final FakeAsync time;
  final FakeWebEngine engine;
  late final WebSignIn signIn;
  var isOver = false;
  Map<String, String>? values;

  FakeVisit get visit => engine.visit;

  void settle() => time.flushMicrotasks();

  void go(String address) {
    visit.go(address);
    settle();
  }

  void wait([int seconds = 1]) => time.elapse(Duration(seconds: seconds));

  void does(Future<void> Function() what) {
    unawaited(what());
    settle();
  }
}

void scene(String name, void Function(FakeAsync time) body) =>
    test(name, () => fakeAsync(body));

void main() {
  group('whether a page can be used here', () {
    const everything = WebAbilities.onLinux;
    for (final (what, wanted, onLinux, onApple) in [
      ('a cookie', session, null, null),
      ('all cookies', value('a', WebSource.cookieHeader), null, null),
      ('the name of the browser', value('a', WebSource.userAgent), null, null),
      ('the last address', value('a', WebSource.redirectUrl), null, null),
      ('a header', value('a', WebSource.header), null, WebObstacle.notReadable),
      (
        'an optional header',
        value('a', WebSource.header, isOptional: true),
        null,
        null,
      ),
      for (final source in [
        WebSource.storage,
        WebSource.requestBody,
        WebSource.special,
      ])
        (
          source.name,
          value('a', source),
          WebObstacle.notReadable,
          WebObstacle.notReadable,
        ),
      (
        'nothing but a script',
        const WebValue(id: 'a', places: []),
        WebObstacle.notReadable,
        WebObstacle.notReadable,
      ),
    ]) {
      test('$what is known before anything opens', () {
        final wants = page(values: [session, wanted]);
        expect(webObstacle(wants, everything), onLinux);
        expect(webObstacle(wants, WebAbilities.onApple), onApple);
        expect(
          webElsewhere(wants),
          onLinux != null
              ? WebElsewhere.nowhere
              : onApple != null
              ? WebElsewhere.linux
              : WebElsewhere.appleOrLinux,
        );
      });
    }

    test('any of the places will do', () {
      final either = WebValue(
        id: 'a',
        places: [
          ...value('a', WebSource.storage).places,
          ...value('a', WebSource.cookie).places,
        ],
      );
      expect(webObstacle(page(values: [either]), WebAbilities.onApple), null);
    });

    test('a script of the bridge can bring what cannot be read', () {
      const collected = WebValue(id: 'a', places: []);
      const script = WebScripts(collect: 'x', isNeeded: true);
      final wants = page(values: [collected], scripts: script);
      expect(webObstacle(wants, everything), isNull);
      const without = WebAbilities({WebReading.cookies});
      expect(webObstacle(wants, without), WebObstacle.notReadable);
      expect(
        webObstacle(page(scripts: script), without),
        WebObstacle.notReadable,
        reason: 'the bridge says that it does not work without',
      );
    });

    test('every system that shows none has its reason', () {
      for (final lack in WebLack.values) {
        expect(
          webObstacle(page(), WebAbilities.none(lack)),
          lack == WebLack.noEngine ? WebObstacle.noEngine : WebObstacle.noPages,
        );
      }
    });

    scene('nothing opens if it cannot work', (time) {
      final it = Scene(
        time,
        page(values: [value('a', WebSource.header)]),
        engine: FakeWebEngine(WebAbilities.onApple),
      );
      expect(it.signIn.phase, WebSignInPhase.impossible);
      expect(it.signIn.obstacle, WebObstacle.notReadable);
      it
        ..does(it.signIn.agree)
        ..does(it.signIn.again);
      expect(it.engine.visits, isEmpty);
      it.does(it.signIn.cancel);
      expect((it.isOver, it.values), (true, null));
    });
  });

  scene('takes the values once the page says so, then everything is gone', (
    time,
  ) {
    final it = Scene(time, page());
    expect(it.visit.loaded, ['$own/login']);
    expect(it.signIn.phase, WebSignInPhase.open);
    expect(it.signIn.host, '');
    it.go('$own/login');
    expect(it.signIn.host, 'www.service.test');
    it.visit.set('session', 'early');
    it.wait(5);
    expect(it.isOver, isFalse, reason: 'the page does not say so yet');
    expect(it.visit.asked, 0, reason: 'and nothing is even looked at');
    it.visit.set('session', 'right');
    it.go('$own/home');
    expect(it.values, {'session': 'right'});
    expect(it.visit.isClosed, isTrue);
    expect(it.signIn.phase, WebSignInPhase.done);
    expect(it.signIn.visit, isNull);
    expect(time.pendingTimers, isEmpty);
  });

  scene('a cookie that comes a little later is found', (time) {
    final it = Scene(time, page())..go('$own/home');
    expect(it.isOver, isFalse);
    it.visit.set('session', 'late');
    it.wait();
    expect(it.values, {'session': 'late'});
  });

  scene('an empty or endless value is none', (time) {
    final it = Scene(time, page())..go('$own/home');
    it.visit.set('session', '');
    it.wait();
    it.visit.set('session', 'x' * (WebSignIn.maxValue + 1));
    it.wait();
    expect(it.isOver, isFalse);
  });

  scene('only cookies of the named domain', (time) {
    final it = Scene(
      time,
      page(
        values: [value('session', WebSource.cookie, domain: 'a.service.test')],
      ),
    )..go('$own/home');
    it.visit
      ..set('session', 'wide')
      ..set('session', 'other', domain: 'b.service.test')
      ..set('session', 'foreign', domain: 'foreign.test')
      ..set('session', 'alike', domain: 'xa.service.test');
    it.wait();
    expect(it.isOver, isFalse);
    it.visit.set('session', 'right', domain: 'a.service.test');
    it.wait();
    expect(it.values, {'session': 'right'});
  });

  scene('never a cookie from outside of the page', (time) {
    final it = Scene(
      time,
      page(values: [value('session', WebSource.cookie)], isLinked: false),
    )..go('$own/x');
    it.visit.set('session', 'foreign', domain: 'foreign.test');
    it.wait(3);
    expect(it.isOver, isFalse);
  });

  scene('all cookies in one line, as a browser sends them', (time) {
    final it = Scene(
      time,
      page(
        values: [
          value('line', WebSource.cookieHeader, url: 'https://www[.].*'),
          value('agent', WebSource.userAgent),
          value('to', WebSource.redirectUrl),
          value('maybe', WebSource.cookie, isOptional: true),
        ],
      ),
    );
    it.visit.jar.addAll(const [
      PageCookie(name: 'a', value: '1', domain: 'service.test'),
      PageCookie(
        name: 'b',
        value: '2',
        domain: 'www.service.test',
        path: '/home',
      ),
      PageCookie(
        name: 'c',
        value: '3',
        domain: 'www.service.test',
        path: '/ho',
      ),
      PageCookie(name: 'd', value: '4', domain: 'x.service.test'),
      PageCookie(
        name: 'e',
        value: '5',
        domain: 'service.test',
        isForSubdomains: false,
      ),
    ]);
    it.go('$own/home');
    expect(it.values, {
      'line': 'b=2; a=1',
      'agent': 'Engine/1',
      'to': '$own/home',
    });
  });

  group('headers of requests', () {
    final header = value(
      'token',
      WebSource.header,
      key: 'Authorization',
      url: 'https://.*/api/.*',
      pattern: '[a-z]+[.][a-z]+',
    );
    scene('only of the right address and in the right form', (time) {
      final it = Scene(time, page(values: [header], isLinked: false))
        ..go('$own/x');
      expect(it.visit.wishes.headers, {'authorization'});
      void sends(String address, String value) {
        it.visit.watcher.onRequest(address, {'authorization': value});
        it.settle();
      }

      sends('$own/other', 'a.b');
      sends('https://www.foreign.test/api/me', 'a.b');
      sends('http://www.service.test/api/me', 'a.b');
      sends('$own/api/me', 'undefined');
      it.visit.watcher.onRequest('$own/api/me', {'cookie': 'a.b'});
      it.wait(3);
      expect(it.isOver, isFalse);
      sends('$own/api/me', 'a.b');
      expect(it.values, {'token': 'a.b'});
    });

    scene('the last one counts, and those of an earlier try do not', (time) {
      final it = Scene(time, page(values: [header, session]))..go('$own/login');
      void sends(String value) =>
          it.visit.watcher.onRequest('$own/api/me', {'authorization': value});
      sends('old.one');
      it.does(it.signIn.again);
      it.go('$own/home');
      it.visit.set('session', 'x');
      it.wait();
      expect(it.isOver, isFalse, reason: 'the window before is gone');
      sends('first.one');
      expect(it.isOver, isFalse);
      sends('last.one');
      it.settle();
      expect(it.values, {'token': 'last.one', 'session': 'x'});
    });
  });

  group('where the page may go', () {
    scene('only to its domains, and it says what it refused', (time) {
      final it = Scene(time, page())..go('$own/login');
      for (final (address, host) in [
        ('https://www.foreign.test/', 'www.foreign.test'),
        ('https://service.test.foreign.test/', 'service.test.foreign.test'),
        ('http://www.service.test/', 'www.service.test'),
        ('https://www.service.test:444/', 'www.service.test'),
        ('https://www.service.test@foreign.test/', 'foreign.test'),
        ('data:text/html,x', ''),
        ('about:blank', ''),
        ('javascript:x', ''),
        // The app of the service on a phone.
        ('photos://user?name=anna', ''),
        ('%', ''),
      ]) {
        for (final isFrame in [false, true]) {
          if (isFrame && address == 'about:blank') continue;
          expect(
            it.visit.go(address, isFrame: isFrame),
            isFalse,
            reason: address,
          );
          expect(it.signIn.refusedHost, host);
        }
      }
      expect(it.signIn.host, 'www.service.test');
      for (final frame in [
        'about:blank',
        'about:srcdoc',
        'https://check.service.test/x',
      ]) {
        expect(it.visit.go(frame, isFrame: true), isTrue);
      }
      it.go('$own/next');
      expect(it.signIn.refusedHost, isNull, reason: 'it goes on');
    });

    scene('a page of the service that wants a window gets this one', (time) {
      final it = Scene(time, page())..go('$own/login');
      it.visit.watcher
        ..onWindow('$own/help')
        ..onWindow('https://www.foreign.test/');
      expect(it.visit.loaded, ['$own/login', '$own/help']);
      expect(it.signIn.refusedHost, 'www.foreign.test');
    });

    scene('it ends if an engine opens something without asking', (time) {
      final it = Scene(time, page(isLinked: false))..go('$own/login');
      final visit = it.visit..set('session', 'x', domain: 'foreign.test');
      visit.watcher.onAddress('https://www.foreign.test/');
      it.settle();
      expect(it.signIn.end, WebSignInEnd.ledOut);
      expect((it.isOver, visit.isClosed), (false, true));
    });
  });

  group('how it can end', () {
    scene('cancel takes nothing along', (time) {
      final it = Scene(time, page())..go('$own/login');
      it.visit.set('session', 'x');
      it.does(it.signIn.cancel);
      expect((it.isOver, it.values), (true, null));
      expect(it.visit.isClosed, isTrue);
      it.go('$own/home');
      it.wait(20);
      expect(it.values, isNull);
      it
        ..does(it.signIn.cancel)
        ..does(it.signIn.again);
      expect(it.engine.visits, hasLength(1));
      expect(time.pendingTimers, isEmpty);
    });

    scene('cancel while the cookies are read', (time) {
      final it = Scene(time, page());
      it.visit
        ..set('session', 'x')
        ..holdsCookies = Completer();
      it
        ..go('$own/home')
        ..does(it.signIn.cancel);
      it.visit.holdsCookies!.complete();
      it.settle();
      expect((it.isOver, it.values), (true, null));
    });

    scene('an engine that never answers holds nothing up', (time) {
      final it = Scene(time, page(), limit: const Duration(seconds: 30));
      it.visit.holdsCookies = Completer();
      it
        ..go('$own/home')
        ..does(it.signIn.again);
      it.visit.set('session', 'x');
      it.go('$own/home');
      expect(it.values, {'session': 'x'}, reason: 'a new beginning');

      final late = Scene(time, page(), limit: const Duration(seconds: 30));
      late.visit.holdsCookies = Completer();
      late
        ..go('$own/home')
        ..wait(100);
      expect(late.signIn.end, WebSignInEnd.expired);
      late.signIn.dispose();
    });

    scene('a window that never says it is closed holds nothing up', (time) {
      final again = Scene(time, page());
      final first = again.visit..holdsClosing = Completer();
      again.does(again.signIn.again);
      expect(first.isClosed, isTrue);
      expect(again.engine.visits, hasLength(1), reason: 'it gets some time');
      again.wait(5);
      expect(again.engine.visits, hasLength(2));
      expect(again.signIn.phase, WebSignInPhase.open);

      final cancelled = Scene(time, page());
      cancelled.visit.holdsClosing = Completer();
      cancelled
        ..does(cancelled.signIn.cancel)
        ..wait(5);
      expect((cancelled.isOver, cancelled.values), (true, null));

      final done = Scene(time, page());
      done.visit
        ..set('session', 'x')
        ..holdsClosing = Completer();
      done
        ..go('$own/home')
        ..wait(5);
      expect(done.values, {'session': 'x'});
      again.signIn.dispose();
    });

    scene('a window that never opens ends with the time', (time) {
      final engine = FakeWebEngine()..holds = Completer();
      final it = Scene(
        time,
        page(),
        engine: engine,
        limit: const Duration(seconds: 200),
      )..wait(200);
      expect(it.signIn.end, WebSignInEnd.expired);
      engine.holds!.complete();
      it.settle();
      expect(engine.visit.isClosed, isTrue);
      expect(engine.visit.loaded, isEmpty);
      expect(time.pendingTimers, isEmpty);
    });

    scene('the page goes on while the cookies are read', (time) {
      final it = Scene(time, page());
      it.visit
        ..set('session', 'x')
        ..holdsCookies = Completer();
      it
        ..go('$own/home')
        ..go('$own/login');
      it.visit.holdsCookies!.complete();
      it.settle();
      expect(it.isOver, isFalse);
    });

    scene('cancel while the window opens', (time) {
      final engine = FakeWebEngine()..holds = Completer();
      final it = Scene(time, page(), engine: engine);
      expect(it.signIn.phase, WebSignInPhase.starting);
      it.does(it.signIn.cancel);
      engine.holds!.complete();
      it.settle();
      expect((it.isOver, it.values), (true, null));
      expect(engine.visit.isClosed, isTrue);
      expect(engine.visit.loaded, isEmpty);
    });

    scene('closing the screen ends it like cancel', (time) {
      final it = Scene(time, page())..go('$own/login');
      it.signIn.dispose();
      it.settle();
      expect((it.isOver, it.values), (true, null));
      expect(it.visit.isClosed, isTrue);
      expect(time.pendingTimers, isEmpty);
    });

    scene('too late: nothing counts any more, and no new beginning', (time) {
      final it = Scene(time, page(), limit: const Duration(seconds: 30))
        ..go('$own/login')
        ..wait(29);
      expect(it.signIn.phase, WebSignInPhase.open);
      it.wait();
      expect(it.signIn.end, WebSignInEnd.expired);
      expect(it.visit.isClosed, isTrue);
      it.visit.set('session', 'x');
      it
        ..go('$own/home')
        ..does(it.signIn.again)
        ..wait(5);
      expect((it.isOver, it.engine.visits.length), (false, 1));
      it.does(it.signIn.cancel);
      expect((it.isOver, it.values), (true, null));
    });

    test('a computer that slept past the end takes nothing', () async {
      // Its timers have not run yet when it wakes up.
      var now = DateTime(2030);
      final engine = FakeWebEngine();
      final signIn = WebSignIn(
        page: page(),
        engine: engine,
        expiresAt: DateTime(2030, 1, 1, 1),
        now: () => now,
      );
      addTearDown(signIn.dispose);
      await signIn.start();
      engine.visit.set('session', 'x');
      now = DateTime(2030, 1, 1, 2);
      engine.visit.go('$own/home');
      await pumpEventQueue();
      expect(signIn.end, WebSignInEnd.expired);
    });

    scene('too late before it began', (time) {
      final it = Scene(time, page(), limit: Duration.zero);
      expect(it.signIn.end, WebSignInEnd.expired);
      expect(it.engine.visits, isEmpty);
    });

    for (final (problem, end) in [
      (WebProblem.unreachable, WebSignInEnd.unreachable),
      (WebProblem.notSecure, WebSignInEnd.notSecure),
      (WebProblem.crashed, WebSignInEnd.crashed),
    ]) {
      scene('${problem.name}: said, and it can begin again', (time) {
        final it = Scene(time, page());
        it.visit.watcher.onProblem(problem);
        it.settle();
        expect((it.signIn.phase, it.signIn.end), (WebSignInPhase.ended, end));
        expect(it.isOver, isFalse);
        expect(it.visit.isClosed, isTrue);
        // What the window before still says does not count.
        it.visit.watcher
          ..onProblem(WebProblem.crashed)
          ..onAddress('$own/home');
        expect(it.signIn.end, end);
        it.does(it.signIn.again);
        expect(it.signIn.phase, WebSignInPhase.open);
        it.visit.set('session', 'x');
        it.go('$own/home');
        expect(it.values, {'session': 'x'});
      });
    }

    scene('an engine that opens nothing', (time) {
      final it = Scene(time, page(), engine: FakeWebEngine()..fails = true);
      expect(it.signIn.end, WebSignInEnd.crashed);
    });

    scene('signed in, but something is missing: said, never a success', (time) {
      final it = Scene(time, page())
        ..go('$own/home')
        ..wait(9);
      expect(it.signIn.isMissing, isFalse);
      it.wait();
      expect(it.signIn.isMissing, isTrue);
      expect((it.isOver, it.signIn.phase), (false, WebSignInPhase.open));
      it.go('$own/login');
      expect(it.signIn.isMissing, isFalse, reason: 'it goes on');
      it
        ..go('$own/home')
        ..wait(10);
      expect(it.signIn.isMissing, isTrue);
      it.does(it.signIn.again);
      expect(it.signIn.isMissing, isFalse);
      expect(it.engine.visits, hasLength(2));
      expect(it.engine.visits.first.isClosed, isTrue);
    });
  });

  group('what the bridge brings along', () {
    scene('nothing opens before somebody has agreed', (time) {
      final it = Scene(time, page(needsReview: true))..wait(60);
      expect(it.signIn.phase, WebSignInPhase.review);
      expect(it.engine.visits, isEmpty);
      it.does(it.signIn.again);
      expect(it.engine.visits, isEmpty);
      it.does(it.signIn.agree);
      expect(it.visit.loaded, ['$own/login']);
      it.does(it.signIn.agree);
      expect(it.engine.visits, hasLength(1));
    });

    scene('cookies only for its domains, and a name', (time) {
      // A touch screen gets no page for a computer, see service_test.dart.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      WebCookie cookie(String domain) => WebCookie(
        name: 'a',
        value: const Secret('b'),
        domain: domain,
        isHttpOnly: true,
      );
      final it = Scene(
        time,
        page(
          cookies: [cookie('service.test'), cookie('foreign.test')],
          userAgent: 'Mine',
          asDesktop: true,
        ),
      );
      final given = it.visit.wishes.cookies.single;
      expect((given.value, given.domain), ('b', 'service.test'));
      expect(given.isHttpOnly, isTrue);
      expect(it.visit.wishes.userAgent, 'Mine');
      expect(it.visit.wishes.asDesktop, isTrue);
    });

    scene('a service that turns others away gets the engine as it is', (time) {
      final it = Scene(
        time,
        page(userAgent: 'Mine', asDesktop: true, asItself: true),
      );
      expect(it.visit.wishes.userAgent, isNull);
      expect(it.visit.wishes.asDesktop, isFalse);
    });

    scene('no script runs where the bridge has brought none', (time) {
      final it = Scene(time, page())..go('$own/login');
      expect(it.visit.wishes.scriptAtStart, isNull);
      expect(it.visit.scripts, isEmpty);
    });

    const scripts = WebScripts(atStart: 'early()', collect: 'late()');
    const code = WebValue(id: 'code', places: []);

    scene('a script gives only what was asked for', (time) {
      final it = Scene(
        time,
        page(values: [code, session], scripts: scripts, isLinked: false),
      );
      expect(it.visit.wishes.scriptAtStart, 'early()');
      for (final odd in [
        null,
        'text',
        ['code'],
        {'code': 5},
        {'code': ''},
        {'other': 'x'},
      ]) {
        it.visit.says = odd;
        it.go('$own/$odd'.replaceAll(RegExp('[^a-z:/.]'), ''));
      }
      expect(it.isOver, isFalse);
      it.visit
        ..says = {'code': 'c', 'other': 'x'}
        ..set('session', 's');
      it.go('$own/last');
      expect(it.values, {'code': 'c', 'session': 's'});
    });

    scene('and runs on no page that is not allowed', (time) {
      final it = Scene(time, page(values: [code], scripts: scripts))
        ..visit.watcher.onLoaded();
      it.settle();
      expect(it.visit.scripts, isEmpty);
      it.go('https://www.foreign.test/');
      expect(it.visit.scripts, isEmpty);
      it.go('$own/login');
      expect(it.visit.scripts, ['late()']);
    });
  });

  test('in 3,000 random orders nothing wrong ever counts', () {
    var finished = 0;
    for (var seed = 0; seed < 3000; seed++) {
      fakeAsync((time) {
        final random = Random(seed);
        final it = Scene(
          time,
          page(
            values: [
              session,
              value('token', WebSource.header, url: 'https://.*/api'),
            ],
          ),
          limit: Duration(seconds: 20 + random.nextInt(60)),
        );
        // Of this window, and not of one before it.
        final right = <String>{};
        var isAtHome = false;
        for (var step = 0; step < 25 && !it.isOver; step++) {
          final visit = it.visit;
          final fresh = 's$seed.$step';
          switch (random.nextInt(9)) {
            case 0:
              it.go('$own/login');
              isAtHome = false;
            case 1:
              isAtHome = !visit.isClosed;
              it.go('$own/home');
            case 2:
              right.add(fresh);
              visit.set('session', fresh);
            case 3:
              visit.set('session', 'bad$fresh', domain: 'foreign.test');
            case 4:
              right.add(fresh);
              visit.watcher.onRequest('$own/api', {'token': fresh});
            case 5:
              visit.watcher.onRequest('https://www.foreign.test/api', {
                'token': 'bad$fresh',
              });
            case 6:
              it.go('https://www.foreign.test/home');
            case 7:
              right.clear();
              it.does(it.signIn.again);
              isAtHome = false;
            case 8:
              it.wait(random.nextInt(15));
          }
          it.settle();
        }
        if (it.isOver) {
          expect(isAtHome, isTrue, reason: 'seed $seed');
          expect(it.values!.keys, ['session', 'token'], reason: 'seed $seed');
          expect(right, containsAll(it.values!.values), reason: 'seed $seed');
          expect(
            it.values!['session'],
            it.visit.jar.where((c) => c.domain == 'service.test').last.value,
          );
        }
        if (it.isOver) finished++;
        it.signIn.dispose();
        it.settle();
        expect(it.isOver, isTrue, reason: 'seed $seed');
        expect(it.engine.visits.every((visit) => visit.isClosed), isTrue);
        expect(time.pendingTimers, isEmpty, reason: 'seed $seed');
      });
    }
    // Otherwise it would prove nothing.
    expect(finished, inInclusiveRange(500, 2900));
  });
}
