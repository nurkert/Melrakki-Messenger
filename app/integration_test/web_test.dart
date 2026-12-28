// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The real engine of the system on the page of an invented service, in the
// window of the app. Run by tool/test_web.sh, which makes the certificate.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/web_sign_in/kept_page.dart';
import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app/src/window/window_frame.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:app_web/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as flutter_test;
import 'package:integration_test/integration_test.dart';

import '../../packages/app_matrix/test/support/disk_search.dart' show Mark;
import 'support/files_with.dart';
import 'support/invented_web.dart';
import 'support/keyboard.dart';

String _given(String base64) => utf8.decode(base64Decode(base64));
final certificate = _given(const String.fromEnvironment('WEB_CERTIFICATE'));
final otherCertificate = _given(const String.fromEnvironment('WEB_OTHER'));
final key = _given(const String.fromEnvironment('WEB_KEY'));

const own = InventedWeb.own;
final home = SafePattern(r'https://www\.service\.test/home(?:\?.*)?');

const session = WebValue(
  id: 'session',
  places: [
    WebPlace(source: WebSource.cookie, key: 'session', domain: 'service.test'),
  ],
);
const agent = WebValue(
  id: 'agent',
  places: [WebPlace(source: WebSource.userAgent, key: '')],
);
final line = WebValue(
  id: 'line',
  places: const [WebPlace(source: WebSource.cookieHeader, key: '')],
  pattern: SafePattern('.*session=.*'),
);
final header = WebValue(
  id: 'header',
  places: [
    WebPlace(
      source: WebSource.header,
      key: 'Authorization',
      url: SafePattern(r'https://www\.service\.test/api/.*'),
    ),
  ],
  pattern: SafePattern(r'[a-z0-9]+\.[a-z0-9]+\.[a-z0-9]+'),
);

WebPage service(
  String path, {
  String at = own,
  List<WebValue> values = const [session],
  Set<String> domains = const {'service.test'},
  bool needsReview = false,
  bool isLinked = true,
  WebScripts? scripts,
  List<WebCookie> cookies = const [],
  String? userAgent,
}) => WebPage(
  start: Uri.parse('$at$path'),
  domains: domains,
  values: values,
  finishedAt: isLinked ? home : null,
  needsReview: needsReview,
  scripts: scripts,
  cookies: cookies,
  userAgent: userAgent,
);

/// Empty for a process that has ended meanwhile.
String _read(String path) {
  try {
    return File(path).readAsStringSync();
  } on FileSystemException {
    return '';
  }
}

/// Somebody may sit at this computer.
class _WhatThisIs extends StatelessWidget {
  const _WhatThisIs();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: Text(
          'Automatic test with an invented page. Closes by itself.',
          style: AppTheme.of(context).text(AppTextSizes.caption),
        ),
      ),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final started = DateTime.now().subtract(const Duration(seconds: 1));
  final random = Random.secure();
  final marks = Marks(
    () =>
        'm${[for (var i = 0; i < 6; i++) random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')].join()}',
  );
  late InventedWeb web;
  WebSignIn? last;
  late WebEngine engine;
  final actions = ActionRegistry();

  setUpAll(() async {
    web = await InventedWeb.start(
      port: const int.fromEnvironment('WEB_PORT'),
      certificate: certificate,
      key: key,
      marks: marks,
    );
    engine = SystemWebEngine(
      invented: InventedService(port: web.port, certificate: certificate),
    );
  });
  tearDownAll(() => web.stop());
  setUp(() {
    web.seen.clear();
    web.reports.clear();
    web.answered.clear();
  });

  /// Lets the page work until [condition] holds.
  Future<void> until(
    WidgetTester tester,
    bool Function() condition, {
    String? what,
    // Far more than any of it needs, for a computer with other work.
    int seconds = 90,
  }) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsed.inSeconds > seconds) {
        fail(
          'waited too long for $what: ${last?.phase} ${last?.end} '
          '${last?.host} ${last?.refusedHost} ${[for (final r in web.seen) r.path]} ${web.reports}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> rest(WidgetTester tester, int milliseconds) async {
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < milliseconds) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(WidgetTester tester, WebSignIn signIn) async {
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        debugShowCheckedModeBanner: false,
        builder: (_, _) => AppTheme(
          // The frame of the real app, with its place for the buttons.
          child: ActionScope(
            registry: actions,
            keymap: Keymap.defaults,
            child: WindowFrame(
              child: Stack(
                children: [
                  // As a page of the app has it, so that the keys do something.
                  FocusScope(
                    autofocus: true,
                    child: Overlay.wrap(
                      child: WebSignInPage(
                        signIn: signIn,
                        service: 'Invented Service',
                        isChecked: true,
                      ),
                    ),
                  ),
                  const _WhatThisIs(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      signIn.dispose();
    });
  }

  Future<WebSignIn> open(
    WidgetTester tester,
    WebPage page, {
    DateTime? expiresAt,
    WebEngine? by,
  }) async {
    final signIn = last = WebSignIn(
      page: page,
      engine: by ?? engine,
      expiresAt: expiresAt,
    );
    await show(tester, signIn);
    unawaited(signIn.start());
    return signIn;
  }

  /// Presses the button of the page, as somebody would.
  Future<void> press(WidgetTester tester, WebSignIn signIn, String at) async {
    await until(
      tester,
      () => web.hasSeen(at) && signIn.host.isNotEmpty && !signIn.isLoading,
      what: at,
    );
    var isPressed = false;
    unawaited(
      signIn.visit!
          .run("document.getElementById('next').click()")
          .whenComplete(() => isPressed = true),
    );
    await until(tester, () => isPressed, what: 'the button of $at');
  }

  Map<String, Set<String>> left() => findWritten([
    for (final MapEntry(:key, :value) in marks.all.entries) Mark(key, value),
  ], started);

  Future<Map<String, String>?> plain(
    WidgetTester tester,
    WebSignIn signIn,
  ) async {
    var isThere = false;
    Map<String, Secret>? values;
    unawaited(
      signIn.result.then((found) {
        values = found;
        isThere = true;
      }),
    );
    await until(tester, () => isThere, what: 'the result');
    return values?.map(
      (id, value) => MapEntry(id, value.use((value) => value)),
    );
  }

  // To look at one of them: WEB_ONLY=certificate sh tool/test_web.sh
  void testWidgets(String name, WidgetTesterCallback body) {
    if (name.contains(const String.fromEnvironment('WEB_ONLY'))) {
      flutter_test.testWidgets(name, body);
    }
  }

  testWidgets('the search finds what lies on the disk', (tester) async {
    final file = File('${Directory.systemTemp.path}/planted-by-test')
      ..writeAsStringSync('x ${marks.session} y');
    addTearDown(file.deleteSync);
    expect(left().keys, ['session']);
  });

  testWidgets('the engine says what the documents say', (tester) async {
    final abilities = await engine.look();
    expect(abilities.showsPages, isTrue);
    expect(
      abilities.reads,
      (Platform.isLinux ? WebAbilities.onLinux : WebAbilities.onApple).reads,
    );
  });

  testWidgets('success: the values and nothing else', (tester) async {
    final signIn = await open(
      tester,
      service('/login', values: [session, agent, line]),
    );
    await press(tester, signIn, '/login');
    final values = (await plain(tester, signIn))!;
    expect(values.keys, unorderedEquals(['session', 'agent', 'line']));
    expect(values['session'], marks.session);
    expect(values['agent'], startsWith('Mozilla/5.0'));
    expect(
      values['line']!.split('; '),
      unorderedEquals([
        'session=${marks.session}',
        'step=${marks.step}',
        'visible=${marks.visible}',
      ]),
    );
    expect(values.values.join(), isNot(contains(marks.password)));
    expect(signIn.phase, WebSignInPhase.done);
    expect(signIn.visit, isNull);
    expect(left(), isEmpty);
  });

  testWidgets('success with a header of a request', (tester) async {
    final page = service('/login', values: [header], isLinked: false);
    final signIn = await open(tester, page);
    if (!Platform.isLinux) {
      await until(tester, () => signIn.obstacle != null, what: 'the obstacle');
      expect(signIn.obstacle, WebObstacle.notReadable);
      expect(webElsewhere(page), WebElsewhere.linux);
      expect(web.seen, isEmpty);
      return;
    }
    await press(tester, signIn, '/login');
    expect(await plain(tester, signIn), {'header': marks.header});
    expect(left(), isEmpty);
  });

  testWidgets('a second factor', (tester) async {
    final signIn = await open(tester, service('/login#factor'));
    await press(tester, signIn, '/login');
    await press(tester, signIn, '/factor');
    expect(await plain(tester, signIn), {'session': marks.session});
    expect(left(), isEmpty);
  });

  testWidgets('a page that is left for a code is there again', (tester) async {
    var isLeft = false;
    final kept = KeptPage(
      uptime: () => Duration(hours: isLeft ? 2 : 1),
      now: () => DateTime(2026),
    );
    addTearDown(kept.close);
    const purpose = (user: 'a', bridge: 'b', login: null);
    final signIn = await open(tester, service('/login#factor'));
    kept.opened(signIn, purpose);
    await press(tester, signIn, '/login');
    await until(tester, () => web.hasSeen('/factor'), what: 'the factor');
    await until(tester, () => !signIn.isLoading, what: 'all of it');
    kept.leave();
    expect(signIn.visit, isNull);
    await tester.pumpWidget(const SizedBox());
    await rest(tester, 2000);
    expect(left(), isEmpty, reason: 'while nobody sees it');

    final held = kept.offer()!;
    kept.taken(held);
    final next = last = WebSignIn.from(held, engine: engine);
    await show(tester, next);
    unawaited(next.start());
    await until(tester, () => next.visit != null, what: 'the page again');
    // The answer to the second page needs what the first one has set.
    web.seen.clear();
    unawaited(next.visit!.run("document.getElementById('next').click()"));
    await until(tester, () => web.hasSeen('/home'), what: 'the end');
    await rest(tester, 1500);
    expect(next.phase, WebSignInPhase.open, reason: 'no bridge has asked');
    next.adopt();
    expect(await plain(tester, next), {'session': marks.session});
    expect(left(), isEmpty);

    // One that was away for too long is closed, and nothing of it stays.
    final late = await open(tester, service('/login'));
    kept.opened(late, purpose);
    await until(tester, () => !late.isLoading, what: 'the page');
    kept.leave();
    isLeft = true;
    kept.comeBack('a');
    expect(kept.offer(), isNull);
    await tester.pumpWidget(const SizedBox());
    await rest(tester, 500);
    expect(left(), isEmpty);
  });

  testWidgets('a security check, one part of it from elsewhere', (
    tester,
  ) async {
    final signIn = await open(tester, service('/login#check'));
    await press(tester, signIn, '/login');
    await until(
      tester,
      () => signIn.refusedHost != null && web.reports['inner'] == 'there',
      what: 'both frames',
    );
    expect(signIn.refusedHost, 'www.foreign.test');
    expect(
      find.textContaining('www.foreign.test was not opened. If the page'),
      findsOneWidget,
    );
    await press(tester, signIn, '/check');
    expect(await plain(tester, signIn), {'session': marks.session});
    expect(web.seen.where((r) => r.host.contains('foreign')), isEmpty);
    expect(left(), isEmpty);
  });

  testWidgets('cancel in the middle, and nothing of it in the next one', (
    tester,
  ) async {
    final signIn = await open(tester, service('/login#factor'));
    await press(tester, signIn, '/login');
    await until(tester, () => web.hasSeen('/factor'), what: '/factor');
    // Also while it is open nothing lies there.
    await rest(tester, 1500);
    expect(left(), isEmpty);
    await tester.tap(find.bySemanticsLabel('Cancel'));
    expect(await plain(tester, signIn), isNull);
    expect(left(), isEmpty);

    web.seen.clear();
    final next = await open(tester, service('/look', isLinked: false));
    await until(
      tester,
      () =>
          web.reports.containsKey('microphone') &&
          web.reports.containsKey('notices'),
      what: 'the reports',
    );
    await rest(tester, 2500);
    expect(web.reports, containsPair('cookies', 'none'));
    expect(web.reports, containsPair('storage', 'none'));
    expect(web.reports, containsPair('databases', '0'));
    expect(web.reports, containsPair('caches', '0'));
    expect(web.reports, containsPair('workers', '0'));
    expect(web.reports, containsPair('camera', 'refused'));
    expect(web.reports, containsPair('microphone', 'refused'));
    expect(web.reports, containsPair('notices', 'refused'));
    // 1 is a refusal; others mean that the place could not be found. WebKit on a
    // Mac says nothing at all to the page.
    expect(
      web.reports['place'],
      Platform.isLinux ? 'refused 1' : anyOf(isNull, 'refused 1'),
    );
    expect(web.reports['agent'], next.visit!.userAgent);
    expect(web.seen.map((r) => r.cookies).toSet(), {''});
  });

  testWidgets('too late', (tester) async {
    final signIn = await open(
      tester,
      service('/login'),
      expiresAt: DateTime.now().add(const Duration(seconds: 4)),
    );
    await until(
      tester,
      () => signIn.phase == WebSignInPhase.ended,
      what: 'the end',
    );
    expect(signIn.end, WebSignInEnd.expired);
    expect(find.text('Start again'), findsNothing);
    await tester.tap(find.text('Close'));
    expect(await plain(tester, signIn), isNull);
    expect(left(), isEmpty);
  });

  testWidgets('nothing leads out of the domain', (tester) async {
    for (final name in InventedWeb.tries.keys) {
      web.seen.clear();
      final signIn = await open(tester, service('/try/$name'));
      await until(tester, () => web.hasSeen('/try/$name'), what: name);
      // The engine itself blocks what a script opens without a press, and pages
      // written into their address. Everything else is refused by us.
      if (!const {'window', 'link', 'data', 'blob'}.contains(name)) {
        await until(tester, () => signIn.refusedHost != null, what: name);
      }
      await rest(tester, 1000);
      expect(
        web.seen.where((r) => '${r.host}${r.path}'.contains('hit')),
        isEmpty,
        reason: name,
      );
      expect(signIn.phase, WebSignInPhase.open, reason: name);
      expect(signIn.host, 'www.service.test', reason: name);
      // One at a time, as in the app: each window has processes of its own.
      await signIn.cancel();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a link to another part of the service goes on in the window', (
    tester,
  ) async {
    final signIn = await open(tester, service('/links'));
    await press(tester, signIn, '/links');
    await until(
      tester,
      () => signIn.host == 'check.service.test' && !signIn.isLoading,
      what: 'the other part',
    );
    expect(web.hasSeen('/ok', host: 'check.service.test'), isTrue);
  });

  testWidgets('the keyboard goes into the page and out of it again', (
    tester,
  ) async {
    final signIn = await open(tester, service('/keys'));
    await until(
      tester,
      () => signIn.host.isNotEmpty && !signIn.isLoading,
      what: 'the page',
    );
    // The window of the test may lie behind others, and then Flutter gives the
    // keyboard to nothing by itself.
    void enter() =>
        FocusScope.of(tester.element(find.byType(WebSignInPage)))
            .requestFocus();
    Future<void> tap(RealKey key) async {
      await pressReal(key);
      await rest(tester, 500);
    }

    // Several times: it was once a question of who came first.
    for (var round = 0; round < 5; round++) {
      enter();
      // Past the information and the way out. Later it begins at the latter.
      for (var i = 0; i < (round == 0 ? 3 : 1); i++) {
        await tap(RealKey.tab);
      }
      web.reports.clear();
      web.seen.clear();
      await tap(RealKey.a);
      await until(tester, () => web.reports['key'] == 'a', what: 'the key');
      await rest(tester, 500);
      expect(web.seen, hasLength(1), reason: 'one press is one key');
      await tap(RealKey.escape);
      expect(signIn.phase, WebSignInPhase.open, reason: 'Esc ends nothing');
      web.reports.clear();
      await tap(RealKey.a);
      expect(web.reports, isEmpty, reason: 'the page has it no more, $round');
    }
    await tap(RealKey.enter);
    expect(await plain(tester, signIn), isNull);

    // Also when the window goes while the page has the keyboard.
    await tester.pumpWidget(const SizedBox());
    final next = await open(tester, service('/keys'));
    await until(
      tester,
      () => next.host.isNotEmpty && !next.isLoading,
      what: 'the page',
    );
    enter();
    // Past the way out and the information.
    for (var i = 0; i < 3; i++) {
      await tap(RealKey.tab);
    }
    await tap(RealKey.a);
    await until(tester, () => web.reports['key'] == 'a', what: 'the key');
    await next.cancel();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final heard = <String?>[];
    await tester.pumpWidget(
      Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: (_, event) {
          heard.add(event.character);
          return KeyEventResult.handled;
        },
        child: const SizedBox.expand(),
      ),
    );
    await tap(RealKey.a);
    expect(heard, contains('a'));
  });

  testWidgets('no file, no printing, and never over the address', (
    tester,
  ) async {
    final signIn = await open(tester, service('/more'));
    await until(
      tester,
      () => signIn.host.isNotEmpty && !signIn.isLoading,
      what: 'the page',
    );
    // Neither may hold the page up with a window of the system.
    unawaited(signIn.visit!.run("document.getElementById('file').click()"));
    unawaited(signIn.visit!.run('window.print()'));
    unawaited(
      signIn.visit!.run('document.documentElement.requestFullscreen()'),
    );
    await until(tester, () => signIn.refusedHost != null, what: 'the file');
    expect(signIn.refusedHost, isEmpty);
    await rest(tester, 1000);
    expect(web.reports['full'], isNull);
    expect(await signIn.visit!.run('1+1'), 2, reason: 'it goes on');
  });

  testWidgets('the engine of Linux is in its sandbox where there can be one', (
    tester,
  ) async {
    if (!Platform.isLinux) return;
    final signIn = await open(tester, service('/slow'));
    await until(tester, () => signIn.host.isNotEmpty, what: 'the page');
    // As the plugin tries it, but by the shell.
    final attempt = await Process.run('sh', [
      '-c',
      'test -x /usr/bin/xdg-dbus-proxy && exec /usr/bin/bwrap --unshare-user '
          '--unshare-pid --unshare-ipc --unshare-uts --unshare-net '
          '--ro-bind / / --proc /proc --dev /dev true',
    ]);
    // The way to a network of its own is one of the walls, and easy to see.
    String? netOf(String process) {
      try {
        return Link('$process/ns/net').targetSync();
      } on FileSystemException {
        return null;
      }
    }

    final nets = {
      for (final folder in Directory('/proc').listSync())
        if (_read('${folder.path}/comm').startsWith('WebKitWebProces'))
          ?netOf(folder.path),
    };
    debugPrint('Sandbox: possible ${attempt.exitCode == 0}');
    expect(
      nets,
      attempt.exitCode == 0
          ? isNot(contains(netOf('/proc/self')))
          : {netOf('/proc/self')},
    );
    expect(nets, isNotEmpty);
  });

  testWidgets('a file is not taken', (tester) async {
    final signIn = await open(tester, service('/file'));
    await until(tester, () => signIn.refusedHost != null, what: 'the refusal');
    expect(signIn.refusedHost, 'www.service.test');
    expect(left(), isEmpty);
  });

  testWidgets('signed in, but a value is missing', (tester) async {
    final signIn = await open(tester, service('/login#enter-badly'));
    await press(tester, signIn, '/login');
    await until(tester, () => signIn.isMissing, what: 'the notice');
    expect(signIn.phase, WebSignInPhase.open);
    await tester.tap(find.text('Start again'));
    web.seen.clear();
    await until(
      tester,
      () => signIn.phase == WebSignInPhase.open && web.hasSeen('/login'),
      what: 'the beginning',
    );
    expect(web.seen.first.cookies, '');
    expect(signIn.isMissing, isFalse);
  });

  testWidgets('the window closes while the engine is asked something', (
    tester,
  ) async {
    // It once ended the app of Linux now and then, or let it stand still.
    for (var round = 0; round < 20; round++) {
      web.seen.clear();
      final signIn = await open(
        tester,
        service(
          '/ok',
          cookies: [
            WebCookie(
              name: 'given',
              value: Secret(marks.given),
              domain: 'service.test',
              isHttpOnly: true,
            ),
          ],
        ),
      );
      await until(
        tester,
        () => web.hasSeen('/ok') && signIn.host.isNotEmpty,
        what: 'the page, $round',
      );
      final answers = [for (var i = 0; i < 3; i++) signIn.visit!.cookies()];
      var isClosed = false;
      unawaited(signIn.cancel().whenComplete(() => isClosed = true));
      await until(tester, () => isClosed, what: 'the end, $round');
      var isAnswered = false;
      unawaited(Future.wait(answers).whenComplete(() => isAnswered = true));
      await until(tester, () => isAnswered, what: 'the answers, $round');
      await tester.pumpWidget(const SizedBox());
    }
    expect(left(), isEmpty);
  });

  testWidgets('no address stands there before its page does', (tester) async {
    final signIn = await open(tester, service('/slow'));
    await until(tester, () => web.hasSeen('/slow'), what: 'the request');
    // As long as the server waits, however fast this computer is just now.
    while (!web.answered.contains('/slow')) {
      expect(signIn.host, isEmpty);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await until(tester, () => signIn.host == 'www.service.test', what: 'it');
  });

  testWidgets('a certificate that nobody trusts', (tester) async {
    final strict = SystemWebEngine(
      invented: InventedService(port: web.port, certificate: otherCertificate),
    );
    // On a host of its own: where a certificate was taken once in this test, the
    // TLS library of Linux goes on with that session and does not ask again.
    final signIn = await open(
      tester,
      service('/strict', at: 'https://strange.service.test'),
      by: strict,
    );
    await until(tester, () => signIn.end != null, what: 'the end');
    expect(signIn.end, WebSignInEnd.notSecure);
    expect(web.seen.where((request) => request.path == '/strict'), isEmpty);
  });

  testWidgets('a server that is not there', (tester) async {
    final signIn = await open(
      tester,
      WebPage(
        start: Uri.parse('https://www.nowhere.test/'),
        domains: const {'nowhere.test'},
        values: const [session],
      ),
    );
    await until(tester, () => signIn.end != null, what: 'the end');
    expect(signIn.end, WebSignInEnd.unreachable);
  });

  testWidgets('what the bridge brings along: a cookie, a name, two scripts', (
    tester,
  ) async {
    final signIn = await open(
      tester,
      service(
        '/look',
        isLinked: false,
        userAgent: 'Invented/1.0',
        cookies: [
          WebCookie(
            name: 'given',
            value: Secret(marks.given),
            domain: 'service.test',
            isHttpOnly: true,
          ),
        ],
        scripts: WebScripts(
          atStart: "window.early='before'",
          collect:
              "window.told.then(()=>({code:'${marks.collected}',other:'x'})); ",
          isNeeded: true,
        ),
        values: const [WebValue(id: 'code', places: [])],
      ),
    );
    expect(await plain(tester, signIn), {'code': marks.collected});
    expect(web.seen.first.cookies, 'given=${marks.given}');
    expect(web.reports['early'], 'before');
    expect(web.reports['agent'], 'Invented/1.0');
    expect(web.reports['cookies'], 'none');
    expect(left(), isEmpty);
  });

  testWidgets('nothing opens before somebody has agreed', (tester) async {
    final signIn = await open(tester, service('/login', needsReview: true));
    await until(
      tester,
      () => signIn.phase == WebSignInPhase.review,
      what: 'the question',
    );
    await rest(tester, 800);
    expect(web.seen, isEmpty);
    expect(find.text('$own/login'), findsOneWidget);
    expect(find.text('service.test'), findsOneWidget);
    expect(find.text('session'), findsOneWidget);
    await tester.ensureVisible(find.text('Open the page'));
    await tester.tap(find.text('Open the page'));
    await until(tester, () => web.hasSeen('/login'), what: 'the page');
  });

  testWidgets('the engine asked for nothing else', (tester) async {
    expect(web.strangers.difference({'www.nowhere.test'}), isEmpty);
    expect(left(), isEmpty);
  });
}
