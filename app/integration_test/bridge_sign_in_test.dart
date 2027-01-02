// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The whole way through the screens of the app: signing in to a service on its
// page, being signed out by it, and signing in again. The bridge is the
// simulated one, the page an invented one in the real engine of the system.
// Needs a server with that bridge and the certificate of the page:
//
//   python3 server/with_bridge.py env \
//     WEB_TARGET=integration_test/bridge_sign_in_test.dart sh tool/test_web.sh
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app/src/app.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_web/app_web.dart';
import 'package:app_web/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../packages/app_matrix/test/support/bot_talk.dart' show leftIn;
import '../../packages/app_matrix/test/support/disk_search.dart' show Mark;
import 'support/files_with.dart';
import 'support/invented_web.dart';

String _given(String base64) => utf8.decode(base64Decode(base64));
final certificate = _given(const String.fromEnvironment('WEB_CERTIFICATE'));
final key = _given(const String.fromEnvironment('WEB_KEY'));

/// The profile of the invented service, as if it came with the app.
final profile = _given(const String.fromEnvironment('WEB_PROFILE'));
const homeserver = String.fromEnvironment('HOMESERVER');
const bridgeApi = String.fromEnvironment('BRIDGE_API');
const bot = '@examplebot:matrix.test';
const passphrase = 'invented words for a test';
const service = '\u2068Example\u2069';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final started = DateTime.now().subtract(const Duration(seconds: 1));
  final random = Random.secure();
  final marks = Marks(
    () =>
        'm${[for (var i = 0; i < 6; i++) random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')].join()}',
  );
  final folder = Directory.systemTemp.createTempSync('bridge-sign-in-');
  final printed = <String>[];
  late InventedWeb web;

  setUpAll(() async {
    expect(homeserver, isNotEmpty, reason: 'see the head of this file');
    web = await InventedWeb.start(
      port: 0,
      certificate: certificate,
      key: key,
      marks: marks,
    );
  });
  tearDownAll(() async {
    await web.stop();
    folder.deleteSync(recursive: true);
  });

  testWidgets('signs in, is signed out, and signs in again', (tester) async {
    final before = debugPrint;
    debugPrint = (text, {wrapWidth}) {
      if (text != null) printed.add(text);
      before(text, wrapWidth: wrapWidth);
    };
    addTearDown(() => debugPrint = before);
    final book = await _book();
    final container = ProviderContainer(
      overrides: [
        environmentProvider.overrideWithValue(
          AppEnvironment(
            openVault: (prompt) => platformVault(
              Directory('${folder.path}/vault'),
              prompt,
              known: knownSchema,
              copied: copiedBefore,
              marks: markedFiles,
            ),
            startRecord: () async => StartRecord(folder),
            // As on a phone: leaving the app closes the vault.
            suspendsInBackground: true,
            openWebEngine: () => SystemWebEngine(
              invented: InventedService(
                port: web.port,
                certificate: certificate,
              ),
            ),
            openAccount: (profile, openDatabase, openSearchIndex) =>
                MatrixAccount.open(
                  profile: profile,
                  openDatabase: openDatabase,
                  openSearchIndex: openSearchIndex,
                  loadLibrary: loadEncryptionLibrary,
                  loadProfiles: () async => book,
                  allowLoopbackHttp: true,
                ),
          ),
        ),
      ],
    );
    final app = _Screens(tester, container);
    await app.start();
    await app.makeAccount();
    // Another one after each opening of the vault.
    MatrixAccount accountNow() =>
        (container.read(appControllerProvider) as Unlocked).content.read(
          accountProvider,
        ) as MatrixAccount;
    final account = accountNow();

    // The yes to the bridge, which has a page of its own once it has chats.
    final registry = await account.bridgeRegistry();
    final candidate = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(bot, const ServiceId('example'));
    final bridge = await registry.confirm(
      candidate!,
      accepted: candidate.warnings,
    );

    Future<void> signIn(String button) async {
      web.seen.clear();
      await app.press(button);
      await app.waitFor(find.byType(WebSignInPage));
      await app.pageIsThere(web);
      // Somebody fetches a code from another app. The vault closes, and with it
      // the sign-in at the bridge. The page is the same afterwards.
      // Its script and what it loads in small parts may still be on the way.
      int opened() => web.seen.where((one) => one.path == '/login').length;
      expect(opened(), 1);
      await app.leaveAndComeBack();
      await app.waitFor(find.byType(WebSignInPage));
      await app.pressInPage(web);
      expect(opened(), 1, reason: 'the page was not opened anew');
      await app.waitFor(find.text('Example is connected'));
      expect(find.byType(WebSignInPage), findsNothing);
      await app.press('Done');
      await app.waitFor(find.byType(AppDialog), isGone: true);
    }

    await app.waitForValue(
      () => ActionScope.registryOf(app.home).canRun(AppAction.openServices)
          ? true
          : null,
    );
    ActionScope.registryOf(app.home).run(AppAction.openServices);
    await app.tap(find.widgetWithText(AppRow, service));
    await app.waitFor(find.text('No account of yours is signed in there.'));
    web.seen.clear();
    await app.press('Sign in');
    await app.waitFor(find.byType(WebSignInPage));
    await app.pressInPage(web);
    await app.waitFor(find.text('Example is connected'));
    await app.press('Done');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppDialog), isGone: true);

    // The service signs the account out, and the bot says so.
    final connection = account.connections[bridge.id]!;
    final login = connection.now.logins!.single.id;
    await _expire(account, bridge, book, login);
    await app.waitFor(find.text('$service has signed you out'));

    // One line, because the key of the account still waits to be kept.
    await app.tap(
      find.widgetWithText(AppNoticeLine, '$service has signed you out'),
    );
    await app.waitFor(find.text('Signed out'));
    await signIn('Sign in again');
    final after = accountNow();
    expect(after, isNot(same(account)));
    final back = after.connections[bridge.id]!;
    expect(back.now.logins!.single.id, login);
    expect(back.now.logins!.single.state, LoginState.connected);
    await app.waitFor(find.text('$service has signed you out'), isGone: true);

    // Nothing of the page is left: in the chat, on the disk, in the output.
    final chat = await app.waitForValue(() => after.chatsWithBots.firstOrNull);
    await app.waitForLater(() async => back.now.leftovers.waiting == 0);
    expect(back.now.leftovers.refused, 0);
    for (final one in await leftIn(after.sdkClient!, chat.id)) {
      for (final MapEntry(:key, :value) in marks.all.entries) {
        expect(one.text.contains(value), isFalse, reason: '$key in the chat');
      }
    }
    await tester.runAsync(() => app.controller.lock());
    expect(
      findWritten([
        for (final MapEntry(:key, :value) in marks.all.entries)
          Mark(key, value),
      ], started),
      isEmpty,
    );
    for (final value in marks.all.values) {
      expect(printed.where((line) => line.contains(value)), isEmpty);
    }
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }, semanticsEnabled: false);
}

Future<ProfileBook> _book() async {
  final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
  const base = 'packages/app_bridges/profiles/mautrix-bridgev2.json';
  expect(assets.listAssets(), contains(base));
  return ProfileBook.read({
    'mautrix-bridgev2.json': await rootBundle.loadString(base),
    'example.json': profile,
  });
}

/// The session at the service ends, which another app of the user brings about.
Future<void> _expire(
  MatrixAccount account,
  ConfirmedBridge bridge,
  ProfileBook book,
  LoginId login,
) async {
  final address = ApiAddress(
    bridgeApi,
    isNamedByServer: true,
    allowLoopback: true,
  );
  final opening = await openApi(
    bridge: bridge,
    address: address,
    profile: book['example']!,
    line: BridgeApiLine(allowLoopback: true),
    tokens: account.apiTokens,
    holds: () => true,
    looksLikeOwnKey: (_) => false,
    hasPasskeys: false,
    consent: ApiConsent(
      bridge: bridge.id,
      bot: bridge.bot,
      address: address.value,
      risks: const {ApiRisk.newAddress},
    ),
  );
  final connector = (opening as ApiOpened).connector;
  await expectLater(
    connector.people!.resolve(login, 'expire'),
    throwsA(isA<BridgeFailure>()),
  );
  await connector.close();
}

/// Presses what a person would press. As in app_test.dart, which tries all the
/// rest of the app.
final class _Screens {
  _Screens(this.tester, this.container);

  final WidgetTester tester;
  final ProviderContainer container;

  AppController get controller =>
      container.read(appControllerProvider.notifier);
  Element get home => tester.element(find.byType(AppSplit).first);

  Future<void> start() async {
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    SystemChannels.lifecycle.setMessageHandler((_) async => null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const App(locale: Locale('en')),
      ),
    );
  }

  Future<void> makeAccount() async {
    await press('Get started');
    await press('Protect now');
    for (final page in ['Choose a passphrase', 'Once more, to be safe']) {
      await waitFor(find.text(page));
      await tester.enterText(find.byType(EditableText).last, passphrase);
      await press('Continue');
    }
    await waitFor(find.byType(AppKeySheet));
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await press('I have kept it');
    await tester.enterText(find.byType(EditableText), key);
    await press('Finish');
    await tap(
      find.descendant(
        of: find.byType(AppCornerSetting),
        matching: find.byType(AppPressable),
      ),
    );
    await waitFor(find.text('Another provider'));
    await tester.enterText(find.byType(EditableText), homeserver);
    await press('Use this one');
    await waitFor(find.text('Your account'));
    await press('Create an account');
    await waitFor(find.text('New account'));
    await tester.enterText(
      find.byType(EditableText).first,
      'bridge-${DateTime.now().microsecondsSinceEpoch}',
    );
    await waitFor(find.textContaining('is free'));
    await tester.enterText(
      find.byType(EditableText).last,
      'invented-password-of-a-test',
    );
    await press('Create an account');
    await waitFor(find.text('So that you lose nothing'));
    await press('Later');
    await waitFor(find.text('New chats appear here.'));
  }

  Future<void> leaveAndComeBack() async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(container.read(appControllerProvider), isA<Covered>());
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await waitForValue(
      () => container.read(appControllerProvider) is Unlocked ? true : null,
    );
  }

  /// The button on the page of the service, in the real engine.
  Future<void> pressInPage(InventedWeb web) async {
    await pageIsThere(web);
    unawaited(
      tester
          .widget<WebSignInPage>(find.byType(WebSignInPage))
          .signIn
          .visit!
          .run("document.getElementById('next').click()"),
    );
  }

  Future<void> pageIsThere(InventedWeb web) async {
    WebSignInPage page() =>
        tester.widget<WebSignInPage>(find.byType(WebSignInPage));
    await waitForValue(
      () =>
          web.hasSeen('/login') &&
              page().signIn.visit != null &&
              page().signIn.host.isNotEmpty &&
              !page().signIn.isLoading
          ? true
          : null,
    );
  }

  Future<T> waitForValue<T extends Object>(T? Function() probe) async {
    final watch = Stopwatch()..start();
    while (true) {
      if (probe() case final value?) return value;
      controller.used();
      if (watch.elapsed.inSeconds > 80) {
        fail(
          'waited too long, on the screen: '
          '${[for (final text in tester.widgetList<Text>(find.byType(Text))) text.data]}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> waitForLater(Future<bool> Function() probe) async {
    final watch = Stopwatch()..start();
    while (!await probe()) {
      if (watch.elapsed.inSeconds > 80) fail('waited too long');
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> waitFor(Finder finder, {bool isGone = false}) =>
      waitForValue(() => finder.evaluate().isEmpty == isGone ? true : null);

  Future<void> tap(Finder finder) async {
    await waitFor(finder);
    // Until moving things have come to rest.
    await tester.pump(const Duration(milliseconds: 600));
    final target = finder.evaluate().last;
    if (target.findAncestorWidgetOfExactType<AppSheet>() != null &&
        Scrollable.maybeOf(target) == null) {
      for (final part in tester.stateList<ScrollableState>(
        find.descendant(
          of: find.byType(AppSheet),
          matching: find.byType(Scrollable),
        ),
      )) {
        if (part.widget.axis == Axis.vertical &&
            part.context.findAncestorWidgetOfExactType<EditableText>() ==
                null) {
          part.position.jumpTo(part.position.maxScrollExtent);
        }
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(finder.last);
    await tester.tap(finder.last);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));
}
