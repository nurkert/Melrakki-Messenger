// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The Dart side alone, against an invented native one. What the real engines do
// is tested by tool/test_web.sh.
import 'package:app_web/app_web.dart';
import 'package:app_web/src/system_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class Watcher implements WebWatcher {
  final heard = <String>[];
  var may = true;

  @override
  bool mayOpen(String address, {required bool isFrame}) {
    heard.add('may $address $isFrame');
    return may;
  }

  @override
  void onAddress(String address) => heard.add('address $address');
  @override
  void onLeave() => heard.add('leave');
  @override
  void onLoaded() => heard.add('loaded');
  @override
  void onLoading({required bool isLoading}) => heard.add('loading $isLoading');
  @override
  void onProblem(WebProblem problem) => heard.add('problem ${problem.name}');
  @override
  void onRefused(WebRefusal what, String address) =>
      heard.add('refused ${what.name} $address');
  @override
  void onRequest(String address, Map<String, String> headers) =>
      heard.add('request $address $headers');
  @override
  void onWindow(String address) => heard.add('window $address');
}

/// Any colour will do.
final _around = const BoxShadow().color;

void main() {
  const channel = MethodChannel('app/web');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Object? Function(MethodCall call) native;
  final watcher = Watcher();

  Future<Object?> says(String method, Map<String, Object?> values) async {
    const codec = StandardMethodCodec();
    Object? answer;
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(MethodCall(method, values)),
      (data) => answer = codec.decodeEnvelope(data!),
    );
    return answer;
  }

  setUp(() {
    SystemWebEngine.forget();
    watcher
      ..heard.clear()
      ..may = true;
    calls = [];
    native = (call) => switch (call.method) {
      'look' => ['cookies', 'scripts', 'something new'],
      'open' => 'Engine/1',
      _ => null,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return native(call);
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<SystemWebVisit> open([WebWishes wishes = const WebWishes()]) async =>
      await SystemWebEngine().open(wishes, watcher) as SystemWebVisit;

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.fuchsia,
  ]) {
    test(
      '${platform.name} has no engine of ours and is not even asked',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        final abilities = await SystemWebEngine().look();
        expect(abilities.showsPages, isFalse);
        expect(abilities.lack, switch (defaultTargetPlatform) {
          TargetPlatform.android => WebLack.engineIsTooOpen,
          _ => WebLack.notBuilt,
        });
        await expectLater(open(), throwsA(isA<WebUnavailable>()));
        expect(calls, isEmpty);
      },
    );
  }

  for (final (platform, lack) in [
    (TargetPlatform.linux, WebLack.noEngine),
    (TargetPlatform.macOS, WebLack.systemIsTooOld),
    (TargetPlatform.iOS, WebLack.systemIsTooOld),
  ]) {
    test('${platform.name} can be without its engine', () async {
      debugDefaultTargetPlatformOverride = platform;
      native = (_) => null;
      expect((await SystemWebEngine().look()).lack, lack);
    });
  }

  test(
    'an engine that somebody installs is found without a new start',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      native = (_) => null;
      expect((await SystemWebEngine().look()).lack, WebLack.noEngine);
      native = (_) => ['cookies'];
      expect((await SystemWebEngine().look()).showsPages, isTrue);
      await SystemWebEngine().look();
      expect(calls, hasLength(2), reason: 'what is there is asked for once');
    },
  );

  test('an engine that fails is none', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    native = (_) => throw PlatformException(code: 'x');
    expect((await SystemWebEngine().look()).lack, WebLack.notBuilt);
  });

  test('a build without the plugin has none', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    messenger.setMockMethodCallHandler(channel, null);
    expect((await SystemWebEngine().look()).lack, WebLack.notBuilt);
  });

  group('on a system with an engine', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);

    test('only known abilities count', () async {
      expect((await SystemWebEngine().look()).reads, {
        WebReading.cookies,
        WebReading.scripts,
      });
    });

    test('a visit begins with what was wished', () async {
      final visit = await open(
        const WebWishes(
          userAgent: 'Mine',
          asDesktop: true,
          scriptAtStart: 'early()',
          headers: {'Authorization'},
          cookies: [
            PageCookie(
              name: 'a',
              value: 'b',
              domain: 'c.test',
              isHttpOnly: true,
            ),
          ],
        ),
      );
      expect(visit.userAgent, 'Engine/1');
      expect(calls.last.arguments, {
        'id': visit.id,
        'agent': 'Mine',
        'desktop': true,
        'dark': false,
        'script': 'early()',
        'headers': ['authorization'],
        'cookies': [
          {
            'name': 'a',
            'value': 'b',
            'domain': 'c.test',
            'path': '/',
            'httpOnly': true,
          },
        ],
      });
    });

    for (final fails in [true, false]) {
      test('a window that ${fails ? 'fails' : 'is refused'}', () async {
        await SystemWebEngine().look();
        native = (_) => fails ? throw PlatformException(code: 'x') : null;
        await expectLater(open(), throwsA(isA<WebUnavailable>()));
      });
    }

    test('nothing opens without a yes', () async {
      final visit = await open();
      Future<Object?> ask({bool? isFrame = false}) => says('ask', {
        'id': visit.id,
        'address': 'https://a.test/',
        'frame': isFrame,
      });
      expect(await ask(), true);
      watcher.may = false;
      expect(await ask(), false);
      expect(await ask(isFrame: true), false);
      // An engine that cannot tell does not say that it was the page.
      expect(await ask(isFrame: null), false);
      expect(watcher.heard, [
        'may https://a.test/ false',
        'may https://a.test/ false',
        'refused page https://a.test/',
        'may https://a.test/ true',
        'refused frame https://a.test/',
        'may https://a.test/ false',
        'refused pageOrFrame https://a.test/',
      ]);
      watcher
        ..may = true
        ..heard.clear();
      await visit.close();
      expect(await ask(), false, reason: 'closed');
      expect(await says('ask', {'id': 99, 'address': 'x'}), false);
      expect(watcher.heard, isEmpty);
    });

    test('everything that happens is told', () async {
      final id = (await open()).id;
      for (final (method, values) in <(String, Map<String, Object?>)>[
        ('address', {'address': 'https://a.test/'}),
        ('loading', {'value': true}),
        ('loading', {'value': false}),
        ('loaded', {}),
        ('window', {'address': 'https://b.test/'}),
        ('download', {'address': 'https://a.test/file'}),
        ('file', {}),
        (
          'request',
          {
            'address': 'https://a.test/api',
            'headers': {'Authorization': 'x'},
          },
        ),
        ('problem', {'value': 'notSecure'}),
        ('problem', {'value': 'crashed'}),
        ('problem', {'value': 'something new'}),
        ('leave', {}),
        ('something new', {}),
      ]) {
        await says(method, {'id': id, ...values});
      }
      expect(watcher.heard, [
        'address https://a.test/',
        'loading true',
        'loading false',
        'loaded',
        'window https://b.test/',
        'refused download https://a.test/file',
        'refused file ',
        'request https://a.test/api {authorization: x}',
        'problem notSecure',
        'problem crashed',
        'problem unreachable',
        'leave',
      ]);
    });

    test('cookies, with and without the domains below', () async {
      native = (call) => call.method == 'cookies'
          ? [
              {
                'name': 'a',
                'value': '1',
                'domain': '.a.test',
                'path': '/',
                'httpOnly': true,
              },
              {
                'name': 'b',
                'value': '2',
                'domain': 'www.a.test',
                'path': '/x',
                'httpOnly': false,
              },
              {'name': 'broken'},
              'broken',
            ]
          : call.method == 'look'
          ? <String>[]
          : 'Engine/1';
      final visit = await open();
      final [a, b] = await visit.cookies();
      expect((a.name, a.value, a.domain, a.path), ('a', '1', 'a.test', '/'));
      expect((a.isHttpOnly, a.isForSubdomains), (true, true));
      expect((b.domain, b.path), ('www.a.test', '/x'));
      expect((b.isHttpOnly, b.isForSubdomains), (false, false));
      expect('$a', 'PageCookie');
      await visit.close();
      expect(await visit.cookies(), isEmpty);
    });

    test('a script is one expression that is waited for', () async {
      final visit = await open();
      native = (_) => '{"a":"b"}';
      expect(await visit.run(' new Promise(f) ;\n'), {'a': 'b'});
      expect(
        (calls.last.arguments as Map)['script'],
        'return JSON.stringify(await (\nnew Promise(f)\n)) ?? null',
      );
      native = (_) => null;
      expect(await visit.run('x'), isNull);
      native = (_) => 'no json';
      expect(await visit.run('x'), isNull);
      native = (_) => throw PlatformException(code: 'x');
      expect(await visit.run('x'), isNull);
      native = (_) => null;
      await visit.close();
      calls.clear();
      expect(await visit.run('x'), isNull);
      visit.load('https://a.test/');
      expect(calls, isEmpty);
    });

    test('is told when the app turns dark', () async {
      final visit = await open(const WebWishes(isDark: true));
      expect((calls.last.arguments as Map)['dark'], isTrue);
      visit.setDark(isDark: false);
      expect(calls.last.method, 'dark');
      expect((calls.last.arguments as Map)['value'], isFalse);
      await visit.close();
      calls.clear();
      visit.setDark(isDark: true);
      expect(calls, isEmpty);
    });

    test('is closed once, however often it is asked', () async {
      final visit = await open();
      visit.load('https://a.test/');
      await Future.wait([visit.close(), visit.close()]);
      await visit.close();
      expect(calls.map((c) => c.method), ['look', 'open', 'load', 'close']);
      expect('${const WebUnavailable()}', 'WebUnavailable');
    });
  });

  testWidgets(
    'the page stands between the layers of Flutter',
    (tester) async {
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      final visit = await open();
      final scope = FocusScopeNode();
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: FocusScope(node: scope, child: visit.surface()),
        ),
      );
      expect(
        find.byType(
          defaultTargetPlatform == TargetPlatform.macOS
              ? AppKitView
              : UiKitView,
        ),
        findsOneWidget,
      );
      if (defaultTargetPlatform != TargetPlatform.macOS) return;
      // The key Tab leads into it, which Flutter does not do there by itself.
      await tester.pump();
      scope.nextFocus();
      await tester.pump();
      expect(calls.last.method, 'focus');
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('on Linux the page is told its place, and goes behind others', (
    tester,
  ) async {
    final visit = await open();
    List<Object?> places() => [
      for (final call in calls)
        if (call.method == 'place')
          ((call.arguments as Map)..remove('id')).values.toList(),
    ];
    final navigator = GlobalKey<NavigatorState>();
    Widget app(double left) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: Navigator(
          key: navigator,
          onDidRemovePage: (_) {},
          pages: [
            _Plain(
              child: Padding(
                padding: EdgeInsets.only(left: left, bottom: 100),
                child: visit.surface(radius: 18, around: _around),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app(10));
    await tester.pump();
    expect(places(), [
      [10.0, 0.0, 790.0, 500.0, 18.0, _around.toARGB32()],
    ]);
    await tester.pumpWidget(app(20));
    await tester.pump();
    expect(places().last, [20.0, 0.0, 780.0, 500.0, 18.0, _around.toARGB32()]);
    await tester.pump();
    expect(places(), hasLength(2), reason: 'only what is new');

    navigator.currentState!
        .push(
          PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (_, _, _) => const SizedBox(),
          ),
        )
        .ignore();
    await tester.pump();
    await tester.pump();
    expect(places().last, isEmpty, reason: 'something is in front');
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump();
    expect(places().last, [20.0, 0.0, 780.0, 500.0, 18.0, _around.toARGB32()]);

    // The key Tab leads into it.
    tester.binding.focusManager.primaryFocus!.nextFocus();
    await tester.pump();
    expect(calls.last.method, 'focus');

    await tester.pumpWidget(const SizedBox());
    expect(places().last, isEmpty);
    await visit.close();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

class _Plain extends Page<void> {
  const _Plain({required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _PlainRoute(this);
}

class _PlainRoute extends PageRouteBuilder<void> {
  _PlainRoute(_Plain page)
    : super(settings: page, pageBuilder: (_, _, _) => const SizedBox());

  @override
  Widget buildPage(_, _, _) => (settings as _Plain).child;
}
