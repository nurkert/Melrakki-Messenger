// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The window for the page of a service in all its states, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_web.dart';

const _more = <Look>[
  (
    name: 'phone-double',
    locale: Locale('de'),
    size: Size(360, 640),
    scale: 2,
    brightness: Brightness.dark,
  ),
  (
    name: 'phone-double-english',
    locale: Locale('en'),
    size: Size(360, 640),
    scale: 2,
    brightness: Brightness.light,
  ),
];

const _own = 'https://accounts.a-very-long-name-for-a-service.service.test';

WebPage _page({bool needsReview = false, WebSource? from}) => WebPage(
  start: Uri.parse('$_own/sign-in/with/a/long/way?next=home'),
  domains: const {'service.test', 'another-part.test'},
  values: [
    for (final id in ['session', 'token'])
      WebValue(
        id: id,
        places: [WebPlace(source: from ?? WebSource.cookie, key: id)],
      ),
  ],
  finishedAt: SafePattern('https://.*/home'),
  needsReview: needsReview,
);

final class _Window {
  _Window(this.app, {WebPage? page, FakeWebEngine? engine, DateTime? until})
    : engine = engine ?? FakeWebEngine() {
    signIn = WebSignIn(
      page: page ?? _page(),
      engine: this.engine,
      expiresAt: until,
    );
  }

  final AppTester app;
  final FakeWebEngine engine;
  late final WebSignIn signIn;
  var otherWays = 0;

  Future<void> show({
    Locale locale = const Locale('en'),
    TextDirection direction = TextDirection.ltr,
    bool hasOther = true,
  }) async {
    addTearDown(signIn.dispose);
    await signIn.start();
    await app.showAlone(
      WebSignInPage(
        key: ObjectKey(signIn),
        signIn: signIn,
        service: 'Service',
        onOtherWay: hasOther ? () => otherWays++ : null,
      ),
      locale: locale,
      direction: direction,
    );
  }

  Future<void> expectCancelled() async {
    var isOver = false;
    unawaited(
      signIn.result.then((values) {
        expect(values, isNull);
        isOver = true;
      }),
    );
    // What a key begins goes on outside of the time of the test.
    await app.tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await app.tester.pump();
    expect(isOver, isTrue);
  }

  Future<void> goes(String address, {bool isFrame = false}) async {
    engine.visit.go(address, isFrame: isFrame);
    await app.settle();
  }
}

Finder get _surface => find.byKey(const ValueKey('page'));

void main() {
  setUpAll(loadPictureFont);

  for (final look in [...looks, ..._more]) {
    testWidgets(
      'every state fits in ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final app = await AppTester.create(tester);
        await app.start(
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        final texts = lookupAppLocalizations(look.locale);
        Future<_Window> open(
          String name, {
          WebPage? page,
          FakeWebEngine? engine,
          DateTime? until,
          Future<void> Function(_Window window)? act,
        }) async {
          final window = _Window(app, page: page, engine: engine, until: until);
          await window.show(locale: look.locale);
          await act?.call(window);
          await app.settle();
          await app.picture('web-$name-${look.name}', isCut: true);
          expect(tester.takeException(), isNull, reason: name);
          return window;
        }

        await open('1-loading');
        await open('2-open', act: (it) => it.goes('$_own/sign-in'));
        final host = Uri.parse(_own).host;
        final shown = tester.renderObject<RenderParagraph>(
          find.byWidgetPredicate(
            (widget) =>
                widget is RichText &&
                widget.text.toPlainText().replaceAll('\u200B', '') == host,
          ),
        );
        expect(shown.didExceedMaxLines, isFalse, reason: 'never cut');
        expect(shown.overflow, isNot(TextOverflow.ellipsis));
        final page = tester.getSize(_surface);
        expect(
          page.height,
          greaterThan(look.scale == 2 ? 120 : look.size.height * 0.35),
          reason: 'most of the room is for the page',
        );
        await open(
          '3-refused',
          act: (it) async {
            await it.goes('$_own/sign-in');
            await it.goes('https://check.somebody-else.test/', isFrame: true);
          },
        );
        await open(
          '4-missing',
          act: (it) async {
            await it.goes('$_own/home');
            await tester.pump(WebSignIn.patience);
          },
        );
        expect(find.text(texts.webAgain), findsOneWidget);
        await open('5-review', page: _page(needsReview: true));
        for (final (name, engine, wanted) in [
          (
            '6-no-pages',
            FakeWebEngine(const WebAbilities.none(WebLack.engineIsTooOpen)),
            null,
          ),
          (
            '7-no-engine',
            FakeWebEngine(const WebAbilities.none(WebLack.noEngine)),
            null,
          ),
          ('8-header', FakeWebEngine(WebAbilities.onApple), WebSource.header),
          ('9-nowhere', FakeWebEngine(), WebSource.special),
        ]) {
          await open(
            name,
            engine: engine,
            page: _page(from: wanted),
          );
          expect(_surface, findsNothing);
          expect(find.text(texts.webAgain), findsNothing);
          expect(find.text(texts.webOtherWay), findsOneWidget);
          expect(find.text(texts.close), findsOneWidget);
        }
        for (final (n, problem) in WebProblem.values.indexed) {
          await open(
            '1$n-${problem.name}',
            act: (it) async => it.engine.visit.watcher.onProblem(problem),
          );
          expect(find.text(texts.webAgain), findsOneWidget);
        }
        await open('13-expired', until: DateTime(2000));
        expect(find.text(texts.webAgain), findsNothing);
      },
    );
  }

  testWidgets(
    'stands from right to left, but the address does not',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: const Size(360, 640), textScale: 1.3);
      final window = _Window(app);
      await window.show(direction: TextDirection.rtl);
      await window.goes('https://www.service.test/');
      await app.picture('web-mirrored', isCut: true);
      final text = tester.widget<Text>(
        find.text('www\u200B.service\u200B.test'),
      );
      expect(text.textDirection, TextDirection.ltr);
      final lock = tester.getCenter(
        find.descendant(
          of: find.byType(AppServicePage),
          matching: find.byType(AppIcon),
        ),
      );
      expect(lock.dx, greaterThan(300));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the keyboard of a phone leaves room for the page and the way out',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: const Size(375, 667));
      final window = _Window(app);
      await window.show();
      await window.goes('$_own/sign-in');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await app.settle();
      final inset = 300 * 3 / tester.view.devicePixelRatio;
      final end = 667 - inset;
      expect(tester.getBottomLeft(find.text('Cancel')).dy, lessThan(end));
      expect(tester.getSize(_surface).height, greaterThan(end * 0.3));
      expect(find.textContaining('read by the app'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('every button does what it says', (tester) async {
    final app = await AppTester.create(tester);
    await app.start(size: desktop);
    final window = _Window(app);
    await window.show();
    await window.goes('$_own/sign-in');
    await window.goes('https://www.foreign.test/');
    expect(find.textContaining('www.foreign.test'), findsOneWidget);
    await app.press('Another way to sign in');
    expect(window.otherWays, 1);
    await window.expectCancelled();
    expect(window.engine.visit.isClosed, isTrue);

    final next = _Window(app);
    await next.show(hasOther: false);
    expect(find.text('Another way to sign in'), findsNothing);
    next.engine.visit.watcher.onProblem(WebProblem.crashed);
    await app.settle();
    expect(find.text('Another way to sign in'), findsNothing);
    await app.press('Start again');
    expect(_surface, findsOneWidget);
    await app.press('Cancel');
    await next.expectCancelled();

    final asks = _Window(app, page: _page(needsReview: true));
    await asks.show();
    // Everything that matters stands there before anything opens.
    expect(
      find.text('$_own/sign-in/with/a/long/way?next=home'),
      findsOneWidget,
    );
    for (final said in [
      'service.test',
      'another-part.test',
      'session',
      'token',
    ]) {
      expect(find.text(said), findsOneWidget);
    }
    expect(asks.engine.visits, isEmpty);
    // Enter does not agree to it.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(asks.engine.visits, isEmpty);
    await asks.expectCancelled();

    final agreed = _Window(app, page: _page(needsReview: true));
    await agreed.show();
    await app.press('Open the page');
    expect(agreed.engine.visit.loaded, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the keyboard comes back out of the page', (tester) async {
    final app = await AppTester.create(tester);
    await app.start(size: desktop);
    final window = _Window(app);
    await window.show();
    await window.goes('$_own/sign-in');
    window.engine.visit.watcher.onLeave();
    await app.settle();
    // Esc in the page ends nothing by itself.
    expect(window.signIn.phase, WebSignInPhase.open);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    await window.expectCancelled();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a screen reader hears whose page it is, and every change', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final app = await AppTester.create(tester);
    await app.start(size: desktop);
    final window = _Window(app);
    await window.show();
    expect(find.bySemanticsLabel('Loading the page'), findsOneWidget);
    await window.goes('$_own/sign-in');
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('Page of ${Uri.parse(_own).host}'),
      ),
      isSemantics(isLiveRegion: true),
    );
    await window.goes('https://www.foreign.test/');
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('www.foreign.test'))),
      isSemantics(isLiveRegion: true),
    );
    handle.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('leaving the screen erases the page', (tester) async {
    final app = await AppTester.create(tester);
    await app.start(size: desktop);
    final window = _Window(app);
    unawaited(window.signIn.start());
    await tester.pump();
    window.signIn.dispose();
    await tester.pump();
    expect(window.engine.visit.isClosed, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
