// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Somebody leaves the app on a phone, for a password manager, a mail or a page,
// and comes back.
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/left_place.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show LockPolicy, timeSinceBoot;
import 'package:app_vault/testing_vault.dart' show TestDeviceKeys;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

const have = 'I have one';
const make = 'Create an account';
const words = 'an invented password';

/// How long the phone was in a pocket.
var _away = Duration.zero;

/// Time goes on while the app is left. [AppTester.start] comes afterwards.
void _useClock(AppTester app) => app
  ..uptime = (() => timeSinceBoot() + _away)
  ..clock = () => DateTime.now().add(_away);

void main() {
  setUp(() => _away = Duration.zero);

  final onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

  Finder field(int i) => find.byType(EditableText).at(i);
  String text(WidgetTester tester, int i) =>
      tester.widget<EditableText>(field(i)).controller.text;

  /// The app goes to the background and comes back [later].
  Future<void> leave(
    AppTester app, {
    Duration later = const Duration(minutes: 2),
    void Function()? meanwhile,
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
    // The picture for the app switcher.
    for (final secret in [words, testPassphrase, 'anna']) {
      expect(
        find.text(secret).evaluate().where(Visibility.of),
        isEmpty,
        reason: 'in the picture',
      );
    }
    meanwhile?.call();
    _away += later;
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

  Future<AppTester> open(
    WidgetTester tester, {
    AccountState state = AccountState.signedOut,
    FakeSignUp? desk,
    Set<SignInMethod> methods = const {SignInMethod.password},
    void Function(FakeAccount account)? prepare,
    LockPolicy? policy,
  }) async {
    final app = await AppTester.create(tester);
    _useClock(app);
    await app.createVault();
    late FakeAccount account;
    account = FakeAccount(state: state)
      ..desk = desk
      ..methods = methods;
    prepare?.call(account);
    app
      ..suspendsInBackground = true
      ..policy = policy
      ..account = account
      ..newAccount = () => account = FakeAccount(state: account.state)
        ..desk = account.desk
        ..methods = account.methods
        ..browserSignIn = account.browserSignIn
        ..begunSignUp = account.begunSignUp
        ..ownIdentity.heldKey = account.ownIdentity.heldKey
        ..ownIdentity.status = account.ownIdentity.status;
    await app.start(size: const Size(390, 844));
    await app.unlock();
    return app;
  }

  testWidgets('the sign-in is where it was, without the password', (
    tester,
  ) async {
    final app = await open(tester);
    await app.signInAt('example.org');
    await tester.enterText(field(0), 'anna');
    await tester.enterText(field(1), words);
    await leave(app);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.textContaining('example.org'), findsOneWidget);
    expect(text(tester, 0), 'anna');
    expect(text(tester, 1), isEmpty);
    // The keyboard waits where the password goes.
    expect(
      tester.widget<EditableText>(field(1)).focusNode.hasPrimaryFocus,
      isTrue,
    );
    final asked = app.account.calls.length;
    await tester.enterText(field(1), words);
    await app.press('Sign in');
    expect(app.account.calls.skip(asked), ['signIn anna $words']);
    expect(app.account.state, AccountState.online);

    // Nothing of it is kept once somebody is signed in.
    expect(
      (app.phase as Unlocked).content.read(leftPlaceProvider).signIn,
      null,
    );
  }, variant: onPhone);

  testWidgets('every page on the way to a new account stays', (tester) async {
    final app = await open(tester, desk: FakeSignUp(SignUpNeed.values));
    await app.useProvider('example.org');
    await leave(app);
    expect(find.textContaining('example.org'), findsOneWidget);
    await app.press(make);
    await tester.enterText(field(0), 'friend');
    await leave(app);
    expect(text(tester, 0), 'friend');
    await app.press('Continue');
    await app.tap(find.text('I have read it and agree'));
    await leave(app);
    expect(find.text('What applies there'), findsOneWidget);
    await app.press('Continue');
    await tester.enterText(field(0), 'anna@example.org');
    await leave(app);
    expect(text(tester, 0), 'anna@example.org');
    await app.press('Send the mail');
    await leave(app);
    expect(find.text('Press the link in the mail'), findsOneWidget);
    expect(find.textContaining('anna@example.org'), findsOneWidget);
    await app.press('Continue');
    await tester.enterText(field(0), 'anna');
    await tester.enterText(field(1), words);
    await leave(app);
    expect([text(tester, 0), text(tester, 1)], ['anna', '']);
    await tester.enterText(field(1), words);
    await app.press(make);
    expect(app.account.state, AccountState.online);
  }, variant: onPhone);

  testWidgets('not for long, and not through a lock', (tester) async {
    final app = await open(tester);
    Future<void> type() async {
      await app.signInAt('example.org');
      await tester.enterText(field(0), 'anna');
    }

    void expectNothing() {
      expect(find.text('Your account'), findsOneWidget);
      expect(find.textContaining('example.org'), findsNothing);
    }

    await type();
    await leave(app, later: LeftPlace.patience);
    if (app.phase is Locked) await app.unlock();
    expectNothing();
    await app.press(have);
    expect(text(tester, 0), isEmpty);
    await app.tap(find.bySemanticsLabel('Back'));

    await type();
    await app.lock();
    await app.unlock();
    expectNothing();
  }, variant: onPhone);

  testWidgets('not for ever, also where the app locks late', (tester) async {
    final app = await open(
      tester,
      policy: const LockPolicy(Duration(hours: 1), countsSystemUse: false),
    );
    await app.signInAt('example.org');
    await leave(app, later: LeftPlace.patience - const Duration(minutes: 1));
    expect(app.phase, isA<Unlocked>());
    expect(find.text('Welcome back'), findsOneWidget);
    await leave(app, later: LeftPlace.patience);
    expect(app.phase, isA<Unlocked>());
    expect(find.text('Your account'), findsOneWidget);
    expect(find.textContaining('example.org'), findsNothing);
  }, variant: onPhone);

  testWidgets('a page in the browser goes on, whatever covers it', (
    tester,
  ) async {
    final app = await open(tester, methods: {SignInMethod.browser});
    await app.press(have);
    expect(app.browser.opened, hasLength(1));
    // To the password manager and back, with the page still open.
    await leave(app);
    expect(find.text('Continue in the browser'), findsOneWidget);
    expect(app.browser.isListening, isTrue);
    expect(app.browser.opened, hasLength(1));
    // And once more, and the page is done meanwhile.
    await leave(app, meanwhile: () => expect(app.browser.answer(), isTrue));
    expect(app.account.calls.last, startsWith('finishInBrowser '));
    expect(app.account.state, AccountState.online);
  }, variant: onPhone);

  testWidgets('the field for the recovery key waits for it', (tester) async {
    final app = await open(
      tester,
      state: AccountState.online,
      prepare: (account) => account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.unconfirmed,
        takesKey: true,
      ),
    );
    await app.press('Enter recovery key');
    await leave(app);
    expect(find.text('Your Matrix recovery key'), findsOneWidget);
    await tester.enterText(field(0), testRecoveryKey);
    await app.press('Confirm');
    expect(
      app.account.ownIdentity.calls.last,
      'confirmWithKey $testRecoveryKey',
    );
  }, variant: onPhone);

  testWidgets('a key that is put into a manager can be typed back', (
    tester,
  ) async {
    final app = await open(
      tester,
      state: AccountState.online,
      prepare: (account) => account.ownIdentity
        ..heldKey = testRecoveryKey
        ..status = allDone.copyWith(holdsKey: true),
    );
    await app.tap(find.text('Write down the key of your account'));
    await leave(app);
    expect(find.byType(AppKeySheet), findsOneWidget);
    await app.press('I have kept it');
    await tester.enterText(field(0), testRecoveryKey.substring(0, 9));
    await leave(app);
    expect(find.text('Type it from your copy'), findsOneWidget);
    // It is a key, and typed again or filled in at once.
    expect(text(tester, 0), isEmpty);
    await tester.enterText(field(0), testRecoveryKey);
    await app.press('Done');
    await app.arrive();
    await leave(app);
    expect(find.byType(AppKeySheet), findsNothing);
    expect(app.account.ownIdentity.heldKey, isNull);
  }, variant: onPhone);

  testWidgets('signing in again is asked once more', (tester) async {
    final app = await open(tester, state: AccountState.passwordNeeded);
    await app.press('Sign in again');
    await tester.enterText(find.byType(EditableText).last, words);
    await leave(app);
    expect(find.byType(AppDialog), findsOneWidget);
    expect(text(tester, find.byType(EditableText).evaluate().length - 1), '');
    // Whoever closes it is not asked again.
    await app.press('Cancel');
    await leave(app);
    expect(find.byType(AppDialog), findsNothing);
  }, variant: onPhone);

  testWidgets('the set-up stays as it is, but not for long', (tester) async {
    final app = await AppTester.create(tester);
    _useClock(app);
    app.suspendsInBackground = true;
    await app.start(size: const Size(390, 844));
    await app.press('Get started');
    await app.press('Protect now');
    await tester.enterText(field(0), testPassphrase);
    await leave(app);
    expect(text(tester, 0), testPassphrase);
    await app.press('Continue');
    if (text(tester, 0).isEmpty) {
      await tester.enterText(field(0), testPassphrase);
    }
    await app.press('Continue');
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await leave(app);
    expect(tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text, key);

    // Nobody finds the key or the passphrase of somebody who has gone.
    await leave(app, later: LeftPlace.patience);
    expect(find.byType(AppKeySheet), findsNothing);
    expect(find.textContaining('begins anew'), findsOneWidget);
    await app.press('Get started');
    await app.press('Protect now');
    expect(text(tester, 0), isEmpty);
  }, variant: onPhone);

  testWidgets('a passphrase in the lock does not wait for ever', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    _useClock(app);
    await app.createVault();
    app.suspendsInBackground = true;
    await app.start(size: const Size(390, 844));
    await tester.enterText(field(0), testPassphrase);
    await leave(app);
    expect(text(tester, 0), testPassphrase);
    await leave(app, later: LeftPlace.patience);
    expect(text(tester, 0), isEmpty);
  }, variant: onPhone);

  testWidgets('the device does not ask while a passphrase or key is fetched', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    _useClock(app);
    app.deviceKeys = TestDeviceKeys();
    await app.createVault(deviceSlot: true);
    app
      ..suspendsInBackground = true
      ..deviceKeys!.refuses = true;
    await app.start(size: const Size(390, 844));
    await app.until(
      () => find.text('Use the passphrase').evaluate().isNotEmpty,
    );
    await app.press('Use the passphrase');
    // From here on it would open the app if it was asked.
    app.deviceKeys!.refuses = false;
    await tester.enterText(field(0), 'half a pass');
    await leave(app);
    expect(app.phase, isA<Locked>());
    expect(text(tester, 0), 'half a pass');
    await app.press('Passphrase forgotten');
    await leave(app);
    expect(app.phase, isA<Locked>());
    expect(find.byType(AppKeyField), findsOneWidget);
    // On the page without a field it does ask.
    await app.tap(find.byType(BackCorner));
    await app.tap(find.byType(BackCorner));
    await leave(app);
    await app.until(() => app.phase is Unlocked);
  }, variant: onPhone);

  group('managers', () {
    Set<Object?> offered(WidgetTester tester) => {
      for (final f
          in tester.testTextInput.setClientArgs!['fields'] as List? ??
              const <Object?>[])
        for (final hint
            in ((f as Map)['autofill'] as Map?)?['hints'] as List? ??
                const <Object?>[])
          hint,
    };

    testWidgets('can fill and keep what opens the app', (tester) async {
      final app = await AppTester.create(tester);
      _useClock(app);
      await app.start(size: const Size(390, 844));
      await app.press('Get started');
      await app.press('Protect now');
      expect(offered(tester), {'username', 'newPassword'});
      // In one piece, as from a manager: nobody has to type it again.
      tester
          .state<EditableTextState>(field(0))
          .autofill(const TextEditingValue(text: testPassphrase));
      await tester.pump();
      await app.press('Continue');
      expect(find.text('Once more, to be safe'), findsOneWidget);
      expect(text(tester, 0), testPassphrase);
      expect(offered(tester), {'username', 'newPassword'});
      tester.testTextInput.log.clear();
      await app.press('Continue');
      expect(
        tester.testTextInput.log
            .where((c) => c.method == 'TextInput.finishAutofillContext')
            .first
            .arguments,
        isTrue,
      );
      await app.press('I have kept it');
      expect(offered(tester), {'username', 'password'});
    }, variant: onPhone);

    testWidgets('one that was typed is typed again', (tester) async {
      final app = await AppTester.create(tester);
      _useClock(app);
      await app.start(size: const Size(390, 844));
      await app.press('Get started');
      await app.press('Protect now');
      for (var i = 1; i <= testPassphrase.length; i++) {
        await tester.enterText(field(0), testPassphrase.substring(0, i));
      }
      await app.press('Continue');
      expect(text(tester, 0), isEmpty);
    }, variant: onPhone);

    testWidgets('get nothing of a device that somebody else manages', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      _useClock(app);
      await app.start(size: const Size(390, 844));
      await app.press('Somebody else manages this device');
      await app.press('Continue');
      expect(offered(tester), isEmpty);
      await tester.enterText(field(0), testPassphrase);
      await app.press('Continue');
      expect(offered(tester), isEmpty);
      if (text(tester, 0).isEmpty) {
        await tester.enterText(field(0), testPassphrase);
      }
      tester.testTextInput.log.clear();
      await app.press('Continue');
      expect(
        tester.testTextInput.log.where(
          (c) =>
              c.method == 'TextInput.finishAutofillContext' &&
              c.arguments == true,
        ),
        isEmpty,
      );
      await app.press('I have kept it');
      expect(offered(tester), isEmpty);
    }, variant: onPhone);

    testWidgets('can fill the lock, and are never asked to keep it', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      _useClock(app);
      await app.createVault();
      await app.start(size: const Size(390, 844));
      expect(offered(tester), {'username', 'password'});
      await app.press('Passphrase forgotten');
      expect(offered(tester), {'username', 'password'});
      tester.testTextInput.log.clear();
      await app.press('Use the passphrase');
      await app.unlock();
      expect(
        tester.testTextInput.log.where(
          (c) =>
              c.method == 'TextInput.finishAutofillContext' &&
              c.arguments == true,
        ),
        isEmpty,
      );
    }, variant: onPhone);
  });
}
