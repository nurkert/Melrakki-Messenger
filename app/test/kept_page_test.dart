// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:developer';

import 'package:app/src/start/app_controller.dart';
import 'package:app/src/web_sign_in/kept_page.dart';
import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app/src/workplace/kept_chats.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_web/app_web.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';
import 'support/fake_web.dart';

const _purpose = (user: anna, bridge: 'one', login: '17');

/// Something of an open vault.
final class _OfTheVault {}

/// The page of a service that outlives the moment in which a phone closes the
/// vault, because somebody fetches a code.
void main() {
  group('the page alone', () {
    var uptime = Duration.zero;
    var clock = DateTime(2026);
    late FakeWebEngine engine;
    late KeptPage kept;

    void later(Duration time) {
      uptime += time;
      clock = clock.add(time);
    }

    WebSignIn window({WebPage? page}) => WebSignIn(
      page: page ?? inventedPage(),
      engine: engine,
      now: () => clock,
    );

    /// One that is open, and then left.
    Future<WebSignIn> left({WebPage? page}) async {
      final open = window(page: page);
      await open.start();
      kept.opened(open, _purpose);
      engine.visit.go('https://www.service.test/code');
      kept.leave();
      return open;
    }

    setUp(() {
      uptime = const Duration(hours: 1);
      clock = DateTime(2026);
      engine = FakeWebEngine();
      kept = KeptPage(uptime: () => uptime, now: () => clock);
      addTearDown(kept.close);
    });

    test('stays where it was, and its first owner has nothing', () async {
      final open = await left();
      expect(await open.result, isNull);
      expect(open.visit, isNull);
      open.dispose();
      expect(engine.visit.isClosed, isFalse);
      later(const Duration(minutes: 2));
      kept.comeBack(anna);
      expect(kept.waits, _purpose);
      final held = kept.offer()!;
      kept.taken(held);
      final next = WebSignIn.from(held, engine: engine);
      expect(next.visit, isNull, reason: 'it could be gone');
      await next.start();
      expect(next.visit, isNotNull);
      expect(next.phase, WebSignInPhase.open);
      expect(next.host, 'www.service.test');
      expect(kept.waits, isNull);
      expect(engine.visits, hasLength(1));
      next.dispose();
      expect(engine.visit.isClosed, isTrue);
    });

    test('nothing is taken from it before a bridge asks for it', () async {
      final values = [
        ...inventedPage().values,
        const WebValue(
          id: 'header',
          isOptional: true,
          places: [WebPlace(source: WebSource.header, key: 'token')],
        ),
      ];
      final page = inventedPage(values: values);
      await left(page: page);
      final visit = engine.visit;
      final asked = visit.asked;
      void signedIn() {
        visit
          ..set('session', 'secret')
          ..go('https://www.service.test/home')
          ..watcher.onRequest('https://www.service.test/api', {'token': 'x'})
          ..watcher.onLoaded();
      }

      signedIn();
      await pumpEventQueue();
      expect(visit.asked, asked, reason: 'while it is left');
      final next = WebSignIn.from(kept.offer()!, engine: engine);
      signedIn();
      await pumpEventQueue();
      expect(visit.asked, asked, reason: 'and before the bridge has asked');
      next.adopt();
      expect((await next.result)!.keys, ['session']);
      expect(visit.isClosed, isTrue);
    });

    test('opens nothing else while nobody sees it', () async {
      await left();
      final visit = engine.visit;
      expect(visit.go('https://www.foreign.test/'), isFalse);
      expect(visit.isClosed, isFalse);
      expect(visit.go('https://www.service.test/next'), isTrue);
      final loaded = visit.loaded.length;
      visit.watcher.onWindow('https://www.service.test/window');
      expect(visit.loaded, hasLength(loaded));
      // If the engine did not keep to it, the page is over.
      visit.watcher.onAddress('https://www.foreign.test/');
      expect(visit.isClosed, isTrue);
      expect(kept.waits, isNull);
      expect(visit.go('https://www.service.test/'), isFalse);
    });

    test('one that the system has ended is told apart', () async {
      for (final (problem, isGone) in [
        (WebProblem.crashed, true),
        (WebProblem.unreachable, true),
        // Nobody opens that again by itself.
        (WebProblem.notSecure, false),
      ]) {
        await left();
        engine.visit.watcher.onProblem(problem);
        expect(engine.visit.isClosed, isTrue);
        kept.comeBack(anna);
        expect(kept.offer()?.isGone ?? false, isGone, reason: problem.name);
      }
      await left();
      engine.visit.watcher.onProblem(WebProblem.crashed);
      later(KeptPage.patience);
      expect(kept.offer(), isNull, reason: 'too late for that too');
    });

    test('one that is empty is never shown', () {
      fakeAsync((time) {
        unawaited(left());
        time.flushMicrotasks();
        engine.visit.address = '';
        final next = WebSignIn.from(kept.offer()!, engine: engine);
        unawaited(next.start());
        time.flushMicrotasks();
        expect(next.visit, isNull);
        time.elapse(const Duration(seconds: 3));
        expect(next.end, WebSignInEnd.crashed);
        expect(engine.visit.isClosed, isTrue);
        next.dispose();
      });
    });

    test('one that is on its way to the next page is waited for', () {
      fakeAsync((time) {
        unawaited(left());
        time.flushMicrotasks();
        engine.visit.address = '';
        final next = WebSignIn.from(kept.offer()!, engine: engine);
        unawaited(next.start());
        time.elapse(const Duration(milliseconds: 500));
        engine.visit.go('https://www.service.test/next');
        time.elapse(const Duration(seconds: 1));
        expect(next.visit, isNotNull);
        next.dispose();
        time.flushMicrotasks();
      });
    });

    test('three minutes, by every clock', () async {
      Future<void> over(String how, void Function() pass) async {
        await left();
        final visit = engine.visit;
        pass();
        kept.comeBack(anna);
        expect(visit.isClosed, isTrue, reason: how);
        expect(kept.offer(), isNull, reason: how);
      }

      await over('both', () => later(KeptPage.patience));
      await over('uptime', () => uptime += KeptPage.patience);
      await over('clock', () => clock = clock.add(KeptPage.patience));
      await over(
        'set back',
        () => clock = clock.subtract(const Duration(seconds: 1)),
      );
      await over('started again', () => uptime -= const Duration(minutes: 1));
      // Also between coming back and taking it up.
      await left();
      later(const Duration(minutes: 2));
      kept.comeBack(anna);
      later(const Duration(minutes: 2));
      expect(kept.offer(), isNull);
      expect(engine.visit.isClosed, isTrue);
    });

    test('where timers run, it goes without anybody coming back', () {
      fakeAsync((time) {
        unawaited(left());
        time
          ..flushMicrotasks()
          ..elapse(KeptPage.patience - const Duration(seconds: 1));
        expect(engine.visit.isClosed, isFalse);
        time.elapse(const Duration(seconds: 1));
        expect(engine.visit.isClosed, isTrue);
      });
    });

    test('is for nobody else', () async {
      for (final user in [null, '@ben:example.org']) {
        await left();
        kept.comeBack(user);
        expect(engine.visit.isClosed, isTrue, reason: '$user');
        expect(kept.waits, isNull);
      }
    });

    test('nobody has taken it over yet: every end still reaches it', () async {
      // The phone draws nothing any more, so its screen is never built.
      await left();
      expect(kept.offer(), isNotNull);
      kept.close();
      expect(engine.visit.isClosed, isTrue, reason: 'locked');

      await left();
      later(const Duration(minutes: 2));
      expect(kept.offer(), isNotNull);
      kept.leave();
      expect(engine.visit.isClosed, isFalse, reason: 'left at once again');
      expect(kept.waits, _purpose);
      later(const Duration(minutes: 1));
      kept.comeBack(anna);
      expect(engine.visit.isClosed, isTrue, reason: 'the time goes on');

      // Whoever has it closes it.
      await left();
      final held = kept.offer()!;
      kept
        ..taken(held)
        ..close();
      expect(engine.visit.isClosed, isFalse);
      held.close();
    });

    test('what cannot be kept ends at once, without a picture', () async {
      // A phone out of sight draws nothing, so its screen is still there.
      engine.holds = Completer();
      final opening = window();
      unawaited(opening.start());
      await pumpEventQueue();
      kept
        ..opened(opening, _purpose)
        ..leave();
      expect(await opening.result, isNull);
      engine.holds!.complete();
      await pumpEventQueue();
      expect(engine.visit.isClosed, isTrue);
      expect(engine.visit.loaded, isEmpty);

      engine.holds = null;
      final complete = window();
      await complete.start();
      kept.opened(complete, _purpose);
      engine.visit
        ..holdsClosing = Completer()
        ..set('session', 'secret')
        ..go('https://www.service.test/home');
      await pumpEventQueue();
      kept.leave();
      engine.visit.holdsClosing!.complete();
      expect(await complete.result, isNull, reason: 'the values go nowhere');
      expect(kept.waits, isNull);
    });

    test('one that was closed before is not kept', () async {
      final open = window();
      await open.start();
      kept.opened(open, _purpose);
      await open.cancel();
      kept
        ..ended(open)
        ..leave();
      expect(kept.waits, isNull);
      expect(engine.visit.isClosed, isTrue);
    });

    test('holds nothing of the vault', () async {
      // What the first owner had: a screen that listens, waits and can be left.
      WeakReference<_OfTheVault> open() {
        final secret = _OfTheVault();
        final signIn = WebSignIn(
          page: inventedPage(),
          engine: engine,
          now: () => secret.hashCode == 0 ? clock : clock,
        )..onLeavePage = (() => secret.hashCode);
        unawaited(signIn.result.then((_) => secret.hashCode));
        unawaited(signIn.start());
        kept.opened(signIn, _purpose);
        return WeakReference(secret);
      }

      final secret = open();
      await pumpEventQueue();
      expect(secret.target, isNotNull, reason: 'the control');
      expect(kept.waits, isNull);
      kept.leave();
      expect(kept.waits, isNotNull);
      final before = reachabilityBarrier;
      for (var i = 0; reachabilityBarrier < before + 3 && i < 20000; i++) {
        List<int>.filled(30000, i);
        await Future<void>.delayed(Duration.zero);
      }
      expect(secret.target, isNull);
      expect(engine.visit.isClosed, isFalse);
    });
  });

  test('the same page is the same in everything', () {
    WebPage page({
      String start = 'https://www.service.test/login',
      Set<String> domains = const {'service.test'},
      List<WebValue>? values,
      String done = 'https://www.service.test/home',
      WebScripts? scripts,
      List<WebCookie> cookies = const [],
      String? userAgent,
      bool asDesktop = false,
    }) => WebPage(
      start: Uri.parse(start),
      domains: domains,
      values: values ?? inventedPage().values,
      finishedAt: SafePattern(done),
      scripts: scripts,
      cookies: cookies,
      userAgent: userAgent,
      asDesktop: asDesktop,
    );
    expect(page().isSameAs(page()), isTrue);
    WebValue value({String key = 'session', String? domain, String? pattern}) =>
        WebValue(
          id: 'session',
          pattern: pattern == null ? null : SafePattern(pattern),
          places: [
            WebPlace(
              source: WebSource.cookie,
              key: key,
              domain: domain ?? 'service.test',
            ),
          ],
        );
    expect(page().isSameAs(page(values: [value()])), isTrue);
    WebCookie cookie(String text) =>
        WebCookie(name: 'a', value: Secret(text), domain: 'service.test');
    for (final other in [
      page(start: 'https://www.service.test/other'),
      page(domains: {'service.test', 'other.test'}),
      page(values: const []),
      page(values: [value(key: 'other')]),
      page(values: [value(domain: 'www.service.test')]),
      page(values: [value(pattern: 'a')]),
      page(done: 'https://www.service.test/'),
      page(scripts: const WebScripts(collect: 'x')),
      page(scripts: const WebScripts(atStart: 'x')),
      page(cookies: [cookie('b')]),
      page(userAgent: 'x'),
      page(asDesktop: true),
    ]) {
      expect(page().isSameAs(other), isFalse);
    }
    expect(
      page(cookies: [cookie('b')]).isSameAs(page(cookies: [cookie('c')])),
      isFalse,
    );
  });

  group('in the app', () {
    var away = Duration.zero;
    setUp(() => away = Duration.zero);
    final window = find.byType(WebSignInPage);

    /// The page of the service itself. A page of the dialog has the same key.
    final surface = find.byWidgetPredicate(
      (w) => w is SizedBox && w.key == const ValueKey('page'),
    );

    WebStep step(int id, {WebPage? page}) =>
        WebStep(id: StepId(id), page: page ?? inventedPage());

    /// The app goes out of sight and comes back [later].
    Future<void> leave(
      AppTester app, {
      Duration later = const Duration(minutes: 1),
      Future<void> Function()? meanwhile,
    }) async {
      final binding = app.tester.binding;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await app.tester.pump(const Duration(milliseconds: 50));
      await app.tester.pump(const Duration(milliseconds: 50));
      expect(app.phase, isA<Covered>());
      expect(window, findsNothing, reason: 'in the picture of the system');
      expect(surface, findsNothing);
      await meanwhile?.call();
      away += later;
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await app.settle();
      await app.until(() => app.phase is! Covered);
      await app.settle();
    }

    /// The accounts of each opening, the last one at the end.
    Future<(AppTester, List<FakeAccount>)> open(
      WidgetTester tester, {
      void Function(FakeAccount account, int opening)? prepare,
      LockPolicy? policy,
    }) async {
      final app = await AppTester.create(tester);
      app
        ..uptime = (() => timeSinceBoot() + away)
        ..clock = (() => DateTime.now().add(away))
        ..suspendsInBackground = true
        ..policy = policy;
      await app.createVault();
      final accounts = <FakeAccount>[];
      app.newAccount = () {
        final account = FakeAccount(chats: [chat('a', name: 'Lena')])
          ..services.shown = const [
            ShownService(
              id: 'one',
              service: 'instagram',
              name: 'Photos',
              bot: '@photobot:example.org',
              canSignIn: true,
            ),
          ];
        account.connections.all['one'] = FakeConnection(
          logins: [login('17', state: LoginState.signInAgain)],
        );
        prepare?.call(account, accounts.length);
        accounts.add(account);
        return account;
      };
      await app.start(size: phone);
      await app.unlock();
      await app.settle();
      await app.run(AppAction.openServices);
      await app.tap(find.widgetWithText(AppRow, '\u2068Photos\u2069').first);
      await app.tap(find.widgetWithText(AppButton, 'Sign in again'));
      accounts.last.connections.all['one']!.go(step(1));
      await app.settle();
      expect(window, findsOneWidget);
      app.web.visit.go('https://www.service.test/code');
      await app.settle();
      return (app, accounts);
    }

    testWidgets('the code is fetched, and the page goes into a new sign-in', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      final first = accounts.last.connections.all['one']!;
      final visit = app.web.visit;
      final asked = visit.asked;
      await leave(app);
      expect(accounts, hasLength(2));
      final now = accounts.last.connections.all['one']!;
      expect(window, findsOneWidget, reason: 'where it was');
      expect(surface, findsOneWidget, reason: 'the control');
      expect(app.web.visits, hasLength(1));
      expect(visit.isClosed, isFalse);
      expect(now.calls, ['open', 'sign in 17 and end the other']);

      // The person is faster than the bridge.
      visit
        ..set('session', 'secret')
        ..go('https://www.service.test/home');
      await app.settle();
      expect(visit.asked, asked);
      now.go(step(7));
      await app.settle();
      expect(window, findsNothing);
      expect(now.given, {
        7: {'session': 'secret'},
      });
      expect(first.given, isEmpty);
      expect(visit.isClosed, isTrue);
    }, variant: _onPhone);

    for (final (how, gone, isAsked)
        in <(String, void Function(FakeVisit), bool)>[
          (
            'and says so while the app is away',
            (visit) => visit.watcher.onProblem(WebProblem.crashed),
            false,
          ),
          ('and says nothing', (visit) => visit.address = '', false),
          ('after the bridge has asked', (visit) => visit.address = '', true),
        ]) {
      testWidgets('the system ends the engine $how: opened again', (
        tester,
      ) async {
        final (app, accounts) = await open(tester);
        final old = app.web.visit;
        await leave(app, meanwhile: () async => gone(old));
        final now = accounts.last.connections.all['one']!;
        expect(now.calls, ['open', 'sign in 17 and end the other']);
        if (isAsked) now.go(step(7));
        // Never an empty page, nor a word that nothing was connected.
        for (var i = 0; i < 40 && app.web.visits.length == 1; i++) {
          expect(surface, findsNothing);
          expect(find.textContaining('not signed in'), findsNothing);
          await tester.pump(const Duration(milliseconds: 100));
        }
        if (!isAsked) now.go(step(7));
        await app.settle();
        expect(old.isClosed, isTrue);
        expect(app.web.visits, hasLength(2));
        expect(app.web.visit.loaded, ['https://www.service.test/login']);
        expect(window, findsOneWidget);
        expect(find.textContaining('had to be opened again'), findsOneWidget);
        expect(now.calls, isNot(contains('cancel')));
        app.web.visit
          ..set('session', 'secret')
          ..go('https://www.service.test/home');
        await app.settle();
        expect(now.given, {
          7: {'session': 'secret'},
        });
      }, variant: _onPhone);
    }

    testWidgets('the system says it right after the return: opened again', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      final old = app.web.visit;
      await leave(app);
      final now = accounts.last.connections.all['one']!..go(step(7));
      await app.settle();
      old.watcher.onProblem(WebProblem.crashed);
      await app.settle();
      expect(app.web.visits, hasLength(2));
      expect(find.textContaining('had to be opened again'), findsOneWidget);
      expect(now.calls, isNot(contains('cancel')));
      // The new one that fails too is said in the usual words.
      app.web.visit.watcher.onProblem(WebProblem.crashed);
      await app.settle();
      expect(app.web.visits, hasLength(2));
      expect(find.textContaining('ended unexpectedly'), findsOneWidget);
    }, variant: _onPhone);

    for (final (at, isAsked, isReading) in [
      ('before the bridge has asked', false, false),
      ('while the values are read', true, true),
    ]) {
      testWidgets('the system says it on the screen, $at: one page anew', (
        tester,
      ) async {
        final (app, accounts) = await open(tester);
        final old = app.web.visit;
        await leave(app);
        final now = accounts.last.connections.all['one']!;
        final reads = isReading ? old.holdsCookies = Completer<void>() : null;
        // All of it is there, and then the engine loses it.
        old
          ..set('session', 'old')
          ..go('https://www.service.test/home');
        if (isAsked) now.go(step(7));
        await app.settle();
        old.watcher.onProblem(WebProblem.crashed);
        reads?.complete();
        await app.settle();
        if (!isAsked) now.go(step(7));
        await app.settle();
        expect(old.isClosed, isTrue);
        expect(now.given, isEmpty);
        expect(app.web.visits, hasLength(2));
        expect(surface, findsOneWidget);
        expect(find.textContaining('had to be opened again'), findsOneWidget);
        // Told twice, or late, it says nothing about the new one.
        old.watcher.onProblem(WebProblem.crashed);
        await app.settle();
        expect(app.web.visits, hasLength(2));
        app.web.visit
          ..set('session', 'new')
          ..go('https://www.service.test/home');
        await app.settle();
        expect(now.given, {
          7: {'session': 'new'},
        });
        expect(now.calls, ['open', 'sign in 17 and end the other']);
      }, variant: _onPhone);
    }

    testWidgets('the engine ends once the values are taken: they go once', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      final old = app.web.visit;
      await leave(app);
      final now = accounts.last.connections.all['one']!;
      old
        ..holdsClosing = Completer<void>()
        ..set('session', 'secret')
        ..go('https://www.service.test/home');
      now.go(step(7));
      await tester.pump(const Duration(milliseconds: 100));
      expect(now.given, isEmpty, reason: 'it closes first');
      old.watcher.onProblem(WebProblem.crashed);
      old.holdsClosing!.complete();
      await app.settle();
      expect(now.given, {
        7: {'session': 'secret'},
      });
      expect(app.web.visits, hasLength(1));
      expect(window, findsNothing);
    }, variant: _onPhone);

    testWidgets('left while the page closes with its values: nothing goes', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      final first = accounts.last.connections.all['one']!;
      final visit = app.web.visit
        ..holdsClosing = Completer<void>()
        ..set('session', 'secret')
        ..go('https://www.service.test/home');
      await tester.pump(const Duration(milliseconds: 20));
      await leave(app, meanwhile: () async => visit.holdsClosing!.complete());
      expect(first.given, isEmpty);
      expect(accounts.last.connections.all['one']!.given, isEmpty);
      expect(visit.isClosed, isTrue);
      expect(window, findsNothing);
    }, variant: _onPhone);

    testWidgets('one that was gone and then cancelled does not come again', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      await leave(
        app,
        meanwhile: () async =>
            app.web.visit.watcher.onProblem(WebProblem.crashed),
      );
      final now = accounts.last.connections.all['one']!;
      expect(now.calls.last, 'sign in 17 and end the other');
      await app.tap(find.widgetWithText(AppButton, 'Cancel'));
      expect(now.calls.last, 'cancel');
      await leave(app, later: const Duration(seconds: 20));
      expect(find.byType(AppDialog), findsNothing);
      expect(accounts.last.connections.all['one']!.calls, isEmpty);
    }, variant: _onPhone);

    testWidgets('left again and again, it is still the same page', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      await leave(app, later: const Duration(minutes: 2));
      // Before the bridge has asked, and after it.
      await leave(app, later: const Duration(minutes: 2));
      accounts.last.connections.all['one']!.go(step(3));
      await app.settle();
      await leave(app, later: const Duration(minutes: 2));
      expect(app.web.visits, hasLength(1));
      expect(app.web.visit.isClosed, isFalse);
      expect(window, findsOneWidget);
    }, variant: _onPhone);

    testWidgets('another page than before begins in the usual way', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      final old = app.web.visit..set('session', 'secret');
      await leave(app);
      final now = accounts.last.connections.all['one']!
        ..go(step(4, page: inventedPage(values: const [])));
      await app.settle();
      expect(old.isClosed, isTrue);
      expect(app.web.visits, hasLength(2));
      expect(window, findsOneWidget);
      expect(now.given, isEmpty);
      expect(now.calls, isNot(contains('cancel')));
    }, variant: _onPhone);

    testWidgets('it goes if the bridge asks for something else or fails', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      await leave(app);
      accounts.last.connections.all['one']!.go(
        const SignInFailed(id: StepId(4), reason: FailReason.limitedByService),
      );
      await app.settle();
      expect(window, findsNothing);
      expect(app.web.visit.isClosed, isTrue);
      expect(find.textContaining('lets nobody in'), findsOneWidget);
    }, variant: _onPhone);

    testWidgets('closed by hand before the bridge has asked, all of it ends', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      await leave(app);
      await app.tap(
        find.descendant(of: window, matching: find.bySemanticsLabel('Cancel')),
      );
      expect(window, findsNothing);
      expect(app.web.visit.isClosed, isTrue);
      expect(accounts.last.connections.all['one']!.calls.last, 'cancel');
    }, variant: _onPhone);

    for (final (why, later, policy) in [
      ('too long away', const Duration(minutes: 4), null),
      (
        'the time without use is over',
        const Duration(minutes: 2),
        const LockPolicy(Duration(minutes: 1), countsSystemUse: false),
      ),
    ]) {
      testWidgets('$why: the page is gone', (tester) async {
        final (app, _) = await open(tester, policy: policy);
        await leave(app, later: later);
        expect(app.web.visit.isClosed, isTrue);
        expect(window, findsNothing);
        if (app.phase is Locked) {
          await app.unlock();
          await app.settle();
        }
        expect(window, findsNothing);
        expect(app.web.visits, hasLength(1));
      }, variant: _onPhone);
    }

    for (final (why, change) in <(String, void Function(FakeAccount))>[
      ('another account', (account) => account.userId = '@ben:example.org'),
      (
        'a session that has ended',
        (account) => account.state = AccountState.ended,
      ),
      (
        'a bridge that has stopped',
        (account) => account.services.shown = [
          ShownService(
            id: 'one',
            service: 'instagram',
            name: 'Photos',
            bot: '@photobot:example.org',
            canSignIn: true,
            stop: ServiceStop(hasOtherIdentity: true),
          ),
        ],
      ),
      ('a bridge that is gone', (account) => account.services.shown = const []),
      (
        'an account at the service that is gone',
        (account) => account.connections.all['one']!.logins = const [],
      ),
    ]) {
      testWidgets('$why: the page is gone', (tester) async {
        final (app, _) = await open(
          tester,
          prepare: (account, opening) => opening == 0 ? null : change(account),
        );
        await leave(app);
        expect(app.web.visit.isClosed, isTrue);
        expect(window, findsNothing);
        expect(app.web.visits, hasLength(1));
      }, variant: _onPhone);
    }

    for (final (how, end) in <(String, Future<void> Function(AppTester))>[
      ('signed out by hand', (app) => app.account.signOut()),
      ('erased', (app) => _content(app).read(eraseDeviceProvider)()),
    ]) {
      testWidgets('$how while the page waits: it goes at once', (tester) async {
        final (app, _) = await open(
          tester,
          // The question about this device lies in its way.
          prepare: (account, opening) =>
              account.ownIdentity.status = opening == 0
              ? allDone
              : const IdentityStatus(state: IdentityState.unconfirmed),
        );
        await leave(app);
        final visit = app.web.visit;
        expect(window, findsNothing);
        expect(visit.isClosed, isFalse, reason: 'the control');
        var isOver = false;
        unawaited(end(app).whenComplete(() => isOver = true));
        await app.until(() => isOver);
        await app.settle();
        expect(visit.isClosed, isTrue);
      }, variant: _onPhone);

      testWidgets('$how while the page is open: it goes', (tester) async {
        final (app, _) = await open(tester);
        await leave(app);
        expect(window, findsOneWidget);
        var isOver = false;
        unawaited(end(app).whenComplete(() => isOver = true));
        await app.until(() => isOver);
        await app.settle();
        expect(app.web.visit.isClosed, isTrue);
        expect(window, findsNothing);
        expect(find.byType(AppDialog), findsNothing);
        expect(app.web.visits, hasLength(1));
      }, variant: _onPhone);
    }

    testWidgets('a network that needs its time costs nobody the page', (
      tester,
    ) async {
      final (app, accounts) = await open(
        tester,
        prepare: (account, opening) {
          if (opening == 0) return;
          account.connections.all['one']!.problem = ContactProblem.unreachable;
        },
      );
      await leave(app);
      final now = accounts.last.connections.all['one']!;
      await tester.pump(const Duration(seconds: 12));
      expect(window, findsOneWidget);
      now.problem = null;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(window, findsOneWidget);
      expect(now.calls.last, 'sign in 17 and end the other');
      // One that does not come back is said.
      expect(app.web.visit.isClosed, isFalse);
    }, variant: _onPhone);

    testWidgets('locked while it is out of sight', (tester) async {
      final (app, _) = await open(tester);
      await leave(
        app,
        meanwhile: () async {
          app.computerLocks.add(null);
          await tester.pump();
          expect(app.web.visit.isClosed, isTrue);
          var isLocked = false;
          unawaited(app.controller!.closed.whenComplete(() => isLocked = true));
          await app.until(() => isLocked);
        },
      );
      expect(window, findsNothing);
    }, variant: _onPhone);

    testWidgets('locked by hand while the page is open', (tester) async {
      final (app, _) = await open(tester);
      await app.lock();
      expect(app.web.visit.isClosed, isTrue);
      await app.unlock();
      await app.settle();
      expect(window, findsNothing);
    }, variant: _onPhone);

    testWidgets('the app ends while the page is open', (tester) async {
      final (app, _) = await open(tester);
      var isOver = false;
      unawaited(app.controller!.end().whenComplete(() => isOver = true));
      await app.until(() => isOver);
      expect(app.web.visit.isClosed, isTrue);
    }, variant: _onPhone);

    testWidgets('while the bridge works, it asks to stay in the app', (
      tester,
    ) async {
      final (app, _) = await open(tester);
      app.web.visit
        ..set('session', 'secret')
        ..go('https://www.service.test/home');
      await app.settle();
      await tester.pump(AppDurations.linger);
      expect(find.textContaining('Stay in the app'), findsOneWidget);
      expect(find.textContaining('it goes on'), findsNothing);
    }, variant: _onPhone);

    testWidgets('a question of the bridge cannot be kept, and it says so', (
      tester,
    ) async {
      final (app, accounts) = await open(tester);
      accounts.last.connections.all['one']!.go(
        AskStep(
          id: const StepId(2),
          fields: [
            SignInField(
              id: 'entry',
              kind: FieldKind.code,
              label: BridgeText('Code'),
            ),
          ],
        ),
      );
      await app.settle();
      expect(window, findsNothing);
      expect(find.textContaining('Stay in the app'), findsOneWidget);
      await leave(app);
      expect(find.byType(AppDialog), findsNothing);
    }, variant: _onPhone);
  });
}

ProviderContainer _content(AppTester app) => (app.phase as Unlocked).content;

final _onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);
