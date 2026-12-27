// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/brand.g.dart';
import 'package:app/src/sign_in/sign_in_controller.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show ProfileStore;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

const have = 'I have one';
const make = 'Create an account';
const words = 'an invented password';

void main() {
  final platform = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<AppTester> open(
    WidgetTester tester, {
    FakeSignUp? desk,
    Set<SignInMethod> methods = const {SignInMethod.password},
    void Function(FakeAccount account)? prepare,
    Size? size,
    DeviceProfile? profile,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault(
      fill: profile == null
          ? null
          : (main) => ProfileStore.write(main, profile),
    );
    late FakeAccount account;
    account = FakeAccount(state: AccountState.signedOut)
      ..desk = desk
      ..methods = methods;
    prepare?.call(account);
    app
      ..account = account
      ..newAccount = () => account = FakeAccount(state: account.state)
        ..desk = account.desk
        ..methods = account.methods
        ..begunSignUp = account.begunSignUp
        ..ownIdentity.failure = account.ownIdentity.failure
        ..ownIdentity.interruption = account.ownIdentity.interruption
        ..ownIdentity.heldKey = account.ownIdentity.heldKey
        ..ownIdentity.status = account.ownIdentity.status;
    await app.start(size: size ?? const Size(1280, 800));
    await app.unlock();
    return app;
  }

  Finder field(int i) => find.byType(EditableText).at(i);
  String text(WidgetTester tester, int i) =>
      tester.widget<EditableText>(field(i)).controller.text;
  Iterable<String> calls(AppTester app, String start) =>
      app.account.calls.where((c) => c.startsWith(start));

  Future<void> pause(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
  }

  group('the provider', () {
    testWidgets(
      'is set, can be seen, and is not asked before somebody '
      'chooses',
      variant: platform,
      (tester) async {
        final app = await open(tester);
        expect(find.textContaining(Brand.provider), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('homeserver')), findsNothing);
        expect(app.account.calls, isEmpty);
        await app.press(have);
        expect(app.account.calls, ['findServer ${Brand.provider}']);
        expect(find.textContaining(Brand.provider), findsWidgets);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        await app.press('Sign in');
        expect(app.account.calls.last, 'signIn anna $words');
      },
    );

    testWidgets(
      'a whole ID brings its provider and its name',
      variant: platform,
      (tester) async {
        final app = await open(tester);
        await app.signInAt('@berta:example.org');
        expect(app.account.calls.last, 'findServer example.org');
        expect(text(tester, 0), '@berta:example.org');
        expect(
          tester.widget<EditableText>(field(1)).focusNode.hasPrimaryFocus,
          isTrue,
        );
      },
    );

    testWidgets('stays when another one cannot be reached', variant: platform, (
      tester,
    ) async {
      final app = await open(tester);
      app.account.failure = AccountFailure.unreachable;
      await app.useProvider('nowhere.example');
      expect(find.textContaining('Is the address right?'), findsOneWidget);
      await app.tap(find.bySemanticsLabel('Back'));
      expect(find.textContaining(Brand.provider), findsOneWidget);
    });

    testWidgets(
      'says where a password goes that leads elsewhere',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        app.account.host = 'evil.example';
        for (final way in [have, make]) {
          await app.press(way);
          expect(find.textContaining('evil.example'), findsOneWidget);
          await app.tap(find.bySemanticsLabel('Back'));
        }
        app.account.host = null;
        await app.press(have);
        expect(find.textContaining('answers at'), findsNothing);
      },
    );
  });

  group('signing in', () {
    testWidgets(
      'with an ID of another provider asks once more',
      variant: platform,
      (tester) async {
        final app = await open(tester);
        await app.press(have);
        await tester.enterText(field(0), '@berta:other.example');
        await tester.enterText(field(1), words);
        app.account
          ..failure = AccountFailure.refused
          ..reason = RefusalReason.otherServer;
        await app.press('Sign in');
        expect(app.account.calls.last, 'findServer other.example');
        expect(find.textContaining('This account is at'), findsOneWidget);
        expect(find.textContaining('other.example'), findsWidgets);
        expect(app.account.state, AccountState.signedOut);
        // What was typed is still there, and only the next press sends it.
        await app.press('Sign in');
        expect(app.account.calls.last, 'signIn @berta:other.example $words');
        expect(app.account.state, AccountState.online);
      },
    );

    testWidgets('says why not, and what else there is', variant: platform, (
      tester,
    ) async {
      final app = await open(tester);
      await app.press(have);
      Future<void> sign(
        AccountFailure failure,
        String says, {
        RefusalReason? reason,
      }) async {
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        app.account
          ..failure = failure
          ..reason = reason;
        await app.press('Sign in');
        expect(find.textContaining(says), findsOneWidget, reason: says);
      }

      await sign(AccountFailure.wrongCredentials, 'password is not right');
      expect(find.textContaining('Google'), findsNothing);
      await sign(
        AccountFailure.refused,
        'locked or closed',
        reason: RefusalReason.accountLocked,
      );
      await sign(AccountFailure.unreachable, 'cannot be reached');
      app.account.wait = const Duration(seconds: 90);
      await sign(AccountFailure.tooManyAttempts, 'in 2 minutes');
      app.account.wait = const Duration(milliseconds: 1500);
      await sign(AccountFailure.tooManyAttempts, 'in 2 seconds');
      await sign(AccountFailure.tooManyAttempts, 'Wait a few minutes');
      expect(find.text('In the browser instead'), findsNothing);
      await sign(
        AccountFailure.refused,
        'takes no password',
        reason: RefusalReason.passwordNotTaken,
      );
      expect(find.text('Sign in'), findsOneWidget);
    });

    testWidgets(
      'leads to the browser where the password is refused',
      variant: platform,
      (tester) async {
        final app = await open(tester, methods: SignInMethod.values.toSet());
        await app.press(have);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        app.account.failure = AccountFailure.wrongCredentials;
        await app.press('Sign in');
        expect(find.textContaining('Google, Apple'), findsOneWidget);
        app.account
          ..failure = AccountFailure.refused
          ..reason = RefusalReason.passwordNotTaken;
        await app.press('Sign in');
        expect(find.textContaining('takes no password here'), findsOneWidget);
        expect(find.text('Sign in'), findsNothing);
        await app.press('Sign in with the browser');
        expect(app.browser.opened, hasLength(1));
      },
    );

    testWidgets('by keys alone, and fast', variant: platform, (tester) async {
      final app = await open(tester);
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await app.settle();
      }

      await key(LogicalKeyboardKey.tab);
      await key(LogicalKeyboardKey.tab);
      await key(LogicalKeyboardKey.enter);
      // A program types a letter each two milliseconds.
      Future<void> type(int i, String all) async {
        for (var n = 1; n <= all.length; n++) {
          tester.testTextInput.enterText(all.substring(0, n));
          await tester.pump(const Duration(milliseconds: 2));
        }
        expect(text(tester, i), all);
      }

      await type(0, 'anna');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      await type(1, words);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      expect(app.account.calls.last, 'signIn anna $words');
    });

    testWidgets(
      'a password manager fills both, and keeps what worked',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        List<Object?> hints() => [
          for (final f in tester.widgetList<EditableText>(
            find.byType(EditableText),
          ))
            ...?f.autofillHints,
        ];
        await app.press(make);
        expect(hints(), [
          // The first one is all that an iPhone reads.
          AutofillHints.username,
          AutofillHints.newUsername,
          AutofillHints.newPassword,
        ]);
        await app.tap(find.bySemanticsLabel('Back'));
        await app.press(have);
        expect(hints(), [AutofillHints.username, AutofillHints.password]);
        tester.testTextInput.log.clear();
        // Both at once, whichever has the keyboard.
        await tester.tap(field(1));
        await tester.pump();
        final group = tester.state<AutofillGroupState>(
          find.byType(AutofillGroup),
        );
        for (final (client, value) in [
          (group.autofillClients.last, words),
          (group.autofillClients.first, 'anna'),
        ]) {
          client.autofill(
            TextEditingValue(
              text: value,
              selection: TextSelection.collapsed(offset: value.length),
            ),
          );
        }
        await tester.pump();
        expect([text(tester, 0), text(tester, 1)], ['anna', words]);
        app.account.failure = AccountFailure.wrongCredentials;
        await app.press('Sign in');
        Iterable<Object?> finished() => tester.testTextInput.log
            .where((c) => c.method == 'TextInput.finishAutofillContext')
            .map((c) => c.arguments);
        expect(finished(), isEmpty);
        await app.press('Sign in');
        expect(finished().first, isTrue);
      },
    );

    for (final (reason, profile, methods) in [
      (
        'a password manager keeps nothing where somebody else manages the device',
        const WorkplaceProfile(KeptDays.seven),
        const {SignInMethod.password},
      ),
      (
        'a password manager keeps nothing that the browser has done instead',
        const PersonalProfile(),
        const {SignInMethod.password, SignInMethod.browser},
      ),
    ]) {
      testWidgets(reason, variant: platform, (tester) async {
        final app = await open(tester, methods: methods, profile: profile);
        await app.press(have);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        tester.testTextInput.log.clear();
        if (methods.contains(SignInMethod.browser)) {
          await app.press('In the browser instead');
          expect(app.browser.answer(), isTrue);
          await app.settle();
        } else {
          await app.press('Sign in');
        }
        expect(app.account.state, AccountState.online);
        final finished = tester.testTextInput.log
            .where((c) => c.method == 'TextInput.finishAutofillContext')
            .map((c) => c.arguments);
        expect(finished, isNotEmpty);
        expect(finished, isNot(contains(true)));
      });
    }

    testWidgets('no password outlives its page', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, desk: FakeSignUp());
      for (final way in [have, make]) {
        await app.press(way);
        await tester.enterText(field(1), words);
        await app.tap(find.bySemanticsLabel('Back'));
        await app.press(way);
        expect(text(tester, 1), isEmpty);
        await app.tap(find.bySemanticsLabel('Back'));
      }
      // Nor does the state know it.
      await app.press(have);
      await tester.enterText(field(0), 'anna');
      await tester.enterText(field(1), words);
      app.account.failure = AccountFailure.wrongCredentials;
      await app.press('Sign in');
      final state = (app.phase as Unlocked).content.read(signInProvider);
      expect(state.user, isNot(contains(words)));
      app.controller!.lock().ignore();
      await tester.pump();
      expect(find.byType(EditableText).evaluate().length, 1);
      expect(find.text(words), findsNothing);
      await app.lock();
    });
  });

  group('a new account', () {
    testWidgets(
      'needs a name and a password, and nothing else',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        await app.press(make);
        expect(app.account.calls.last, 'beginSignUp ${Brand.provider}');
        expect(find.textContaining(Brand.provider), findsWidgets);
        await tester.enterText(field(0), 'Anna');
        expect(text(tester, 0), 'anna');
        await tester.enterText(field(1), words);
        await app.press(make);
        expect(app.account.calls, contains('create anna $words'));
        // The identity comes by itself. Then the key, now or later.
        expect(app.account.ownIdentity.calls, ['setUpNew']);
        expect(find.text('So that you lose nothing'), findsOneWidget);
        expect(find.byType(AppKeySheet), findsOneWidget);
        await app.press('Later');
        await app.arrive();
        expect(find.text('New chats appear here.'), findsOneWidget);
        const reminder = 'Write down the key of your account';
        expect(find.text(reminder), findsOneWidget);

        // Another day it is still there, and does not come by itself.
        await app.lock();
        await app.unlock();
        expect(find.byType(AppKeySheet), findsNothing);
        await app.tap(find.text(reminder));
        expect(find.byType(AppKeySheet), findsOneWidget);
        await app.press('I have written it down');
        await tester.enterText(
          find.byType(EditableText),
          testRecoveryKey.replaceFirst('5rr1', '5rr2'),
        );
        await app.press('Done');
        expect(find.textContaining('not the key shown'), findsOneWidget);
        await tester.enterText(find.byType(EditableText), testRecoveryKey);
        await app.press('Done');
        await app.arrive();
        expect(find.text(reminder), findsNothing);
        expect(app.account.ownIdentity.heldKey, isNull);
      },
    );

    testWidgets(
      'leads to the browser where no app can make one',
      variant: platform,
      (tester) async {
        final app = await open(tester, methods: SignInMethod.values.toSet());
        await app.press(make);
        expect(app.account.calls.last, endsWith(' new'));
        expect(app.browser.opened, hasLength(1));
        expect(find.text('Create your account'), findsOneWidget);
        await app.press('Cancel');
        expect(find.text(make), findsOneWidget);
        // An account that is there is signed in to here all the same.
        await app.press(have);
        expect(find.byType(EditableText), findsNWidgets(2));
      },
    );

    testWidgets('says where nobody can make one from here', variant: platform, (
      tester,
    ) async {
      final app = await open(tester);
      await app.press(make);
      expect(find.textContaining('lets no app create'), findsOneWidget);
      expect(find.textContaining(Brand.provider), findsOneWidget);
      await app.press('Choose another server');
      expect(find.text('Another provider'), findsOneWidget);
    });

    testWidgets('a name is looked at while it is typed', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, desk: FakeSignUp());
      await app.press(make);
      for (final part in ['m', 'mi', 'mir', 'mira']) {
        await tester.enterText(field(0), part);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(calls(app, 'checkName'), isEmpty);
      await pause(tester);
      expect(calls(app, 'checkName'), ['checkName mira']);
      expect(find.textContaining('This name is taken'), findsOneWidget);
      await tester.enterText(field(0), 'mira2');
      await tester.pump();
      expect(find.textContaining('This name is taken'), findsNothing);
      await pause(tester);
      expect(find.textContaining('is free'), findsOneWidget);

      // What cannot be a name is not asked about, and says so at once.
      for (final (name, says) in [
        ('jörg', 'Only the letters'),
        ('an na', 'Only the letters'),
        ('_anna', 'Begin with'),
        ('2026', 'Add a letter'),
        ('a' * 65, 'Too long'),
      ]) {
        await tester.enterText(field(0), name);
        await pause(tester);
        expect(find.textContaining(says), findsOneWidget, reason: name);
      }
      expect(calls(app, 'checkName'), hasLength(2));

      // An answer that comes late says nothing about the next name.
      final slow = Completer<void>();
      app.account.delay = slow.future;
      await tester.enterText(field(0), 'mira');
      await pause(tester);
      await tester.enterText(field(0), 'miriam');
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('This name is taken'), findsNothing);
      await pause(tester);
      expect(find.textContaining('is free'), findsOneWidget);
    });

    testWidgets('names are not asked about without end', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, desk: FakeSignUp());
      await app.press(make);
      app.account
        ..failure = AccountFailure.tooManyAttempts
        ..wait = const Duration(minutes: 5);
      await tester.enterText(field(0), 'anna');
      await pause(tester);
      // The server wants a pause: nothing is said, and nothing is asked.
      expect(find.byType(AppNotice), findsNothing);
      await tester.enterText(field(0), 'berta');
      await pause(tester);
      expect(calls(app, 'checkName'), hasLength(1));
      await app.tap(find.bySemanticsLabel('Back'));
      await app.lock();
      await app.unlock();
      await app.press(make);
      for (var i = 0; i < 60; i++) {
        await tester.enterText(field(0), 'name$i');
        await pause(tester);
      }
      expect(calls(app, 'checkName').length, lessThanOrEqualTo(40));
    });

    testWidgets(
      'says what is missing or refused, at its field',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        await app.press(make);
        await app.press(make);
        expect(find.text('Choose a user name.'), findsOneWidget);
        expect(find.textContaining('Too short'), findsOneWidget);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), 'short');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await app.settle();
        expect(find.textContaining('Too short'), findsOneWidget);
        expect(calls(app, 'create'), isEmpty);
        await tester.enterText(field(1), words);
        for (final (reason, says) in [
          (RefusalReason.nameTaken, 'This name is taken'),
          (RefusalReason.nameNotAllowed, 'does not allow this name'),
          (RefusalReason.weakPassword, 'too weak'),
          (RefusalReason.awaitsApproval, 'has to approve it'),
        ]) {
          app.account
            ..failure = AccountFailure.refused
            ..reason = reason;
          await app.press(make);
          expect(find.textContaining(says), findsOneWidget, reason: says);
          expect(text(tester, 1), words);
        }
      },
    );

    testWidgets('asks one thing after the other', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, desk: FakeSignUp(SignUpNeed.values));
      await app.press(make);
      expect(find.text('Your invitation code'), findsOneWidget);
      app.account
        ..failure = AccountFailure.refused
        ..reason = RefusalReason.wrongCode;
      await tester.enterText(field(0), 'enemy');
      await app.press('Continue');
      expect(find.textContaining('This code does not work'), findsOneWidget);
      await tester.enterText(field(0), 'friend');
      await app.press('Continue');

      expect(find.text('What applies there'), findsOneWidget);
      await app.press('Continue');
      expect(find.textContaining('Without your consent'), findsOneWidget);
      // A press shows where it leads, and only the next one opens it.
      await app.tap(find.textContaining('Terms of use'));
      expect(find.byType(AppDialog), findsOneWidget);
      expect(find.textContaining('https://example.org/en/terms'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      await app.tap(find.text('I have read it and agree'));
      expect(find.textContaining('Without your consent'), findsNothing);
      await app.press('Continue');

      expect(find.text('Your email address'), findsOneWidget);
      await tester.enterText(field(0), 'anna@example.org');
      await app.press('Send the mail');
      expect(find.text('Press the link in the mail'), findsOneWidget);
      await app.press('Send it again');
      expect(calls(app, 'sendMail'), hasLength(2));
      expect(find.text('Sent again'), findsOneWidget);
      await app.press('Another address');
      await tester.enterText(field(0), 'berta@example.org');
      await app.press('Send the mail');
      expect(find.textContaining('berta@example.org'), findsOneWidget);
      await app.press('Continue');

      app.account.desk!.isConfirmed = false;
      await tester.enterText(field(0), 'anna');
      await tester.enterText(field(1), words);
      await app.press(make);
      expect(find.textContaining('has not been opened'), findsOneWidget);
      app.account.desk!.isConfirmed = true;
      await app.press('Continue');
      expect(text(tester, 0), 'anna');
      expect(text(tester, 1), isEmpty);
      await tester.enterText(field(1), words);
      await app.press(make);
      expect(app.account.state, AccountState.online);
    });

    testWidgets('goes on after a lock where it was', variant: platform, (
      tester,
    ) async {
      final desk = FakeSignUp(const [SignUpNeed.mail]);
      final app = await open(tester, desk: desk);
      await app.press(make);
      await tester.enterText(field(0), 'anna@example.org');
      await app.press('Send the mail');
      app.account.begunSignUp = const BegunSignUp(
        server: 'example.org',
        mail: 'anna@example.org',
      );
      await app.lock();
      await app.unlock();
      expect(find.text('Go on with your account'), findsOneWidget);
      expect(find.textContaining('example.org'), findsOneWidget);
      await app.press('Go on');
      expect(find.text('Press the link in the mail'), findsOneWidget);
      await app.press('Continue');
      await tester.enterText(field(0), 'anna');
      await tester.enterText(field(1), words);
      await app.press(make);
      expect(app.account.state, AccountState.online);
    });

    testWidgets('can be begun anew', variant: platform, (tester) async {
      final app = await open(
        tester,
        desk: FakeSignUp(const [SignUpNeed.code]),
        prepare: (account) =>
            account.begunSignUp = const BegunSignUp(server: 'example.org'),
      );
      expect(find.textContaining('You began an account'), findsOneWidget);
      await app.press('Begin anew');
      expect(app.account.calls.last, 'forgetSignUp');
      expect(find.text(make), findsOneWidget);
    });

    testWidgets(
      'after a lost answer stays as it is until it is clear',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        await app.press(make);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        app.account
          ..failure = AccountFailure.unreachable
          ..begunSignUp = const BegunSignUp(
            server: Brand.provider,
            name: 'anna',
          );
        await app.press(make);
        expect(find.textContaining('never be a second one'), findsOneWidget);
        for (final f in tester.widgetList<AppTextField>(
          find.byType(AppTextField),
        )) {
          expect(f.enabled, isFalse);
        }
        app.account
          ..failure = AccountFailure.tooManyAttempts
          ..wait = const Duration(seconds: 3);
        await app.press(make);
        expect(
          tester.widget<AppTextField>(find.byType(AppTextField).first).enabled,
          isFalse,
        );
        await app.press(make);
        expect(calls(app, 'create').toSet(), {'create anna $words'});
        expect(app.account.state, AccountState.online);
      },
    );

    testWidgets(
      'that perhaps is there is named after a lock',
      variant: platform,
      (tester) async {
        final app = await open(
          tester,
          prepare: (account) => account.begunSignUp = const BegunSignUp(
            server: 'example.org',
            name: 'anna',
          ),
        );
        expect(find.textContaining('may be there already'), findsOneWidget);
        await app.press(have);
        expect(app.account.calls, ['findServer example.org']);
        expect(text(tester, 0), 'anna');
      },
    );

    testWidgets('a hasty second press makes nothing twice', variant: platform, (
      tester,
    ) async {
      final app = await open(tester, desk: FakeSignUp());
      Future<void> twice(String label) async {
        final button = find.widgetWithText(AppButton, label);
        await tester.tap(button);
        await tester.tap(button, warnIfMissed: false);
        await app.settle();
        expect(tester.takeException(), isNull);
      }

      await twice(make);
      expect(find.text('New account'), findsOneWidget);
      expect(find.text('Choose a user name.'), findsNothing);
      await tester.enterText(field(0), 'anna');
      await tester.enterText(field(1), words);
      await twice(make);
      expect(calls(app, 'create'), hasLength(1));
    });
  });

  group('the identity of a new account', () {
    Future<AppTester> made(
      WidgetTester tester, {
      void Function(FakeIdentity identity)? prepare,
    }) => open(
      tester,
      prepare: (account) {
        account
          ..state = AccountState.online
          ..ownIdentity.status = const IdentityStatus(isNewAccount: true);
        prepare?.call(account.ownIdentity);
      },
    );

    testWidgets('that could not be made is offered again', variant: platform, (
      tester,
    ) async {
      final app = await made(
        tester,
        prepare: (identity) => identity.failure = AccountFailure.unreachable,
      );
      expect(find.textContaining('This is not finished'), findsOneWidget);
      await app.press('Try again');
      expect(find.text('So that you lose nothing'), findsOneWidget);
      expect(app.account.ownIdentity.calls, ['setUpNew', 'setUpNew']);
    });

    testWidgets(
      'can wait, and does not come back by itself',
      variant: platform,
      (tester) async {
        final app = await made(
          tester,
          prepare: (identity) => identity.failure = AccountFailure.unreachable,
        );
        await app.press('Later');
        app.account.ownIdentity.status = const IdentityStatus(
          state: IdentityState.missing,
          isNewAccount: true,
        );
        await app.settle();
        expect(find.byType(AppSheetOpened), findsOneWidget);
        expect(find.textContaining('cannot write to you'), findsOneWidget);
        await app.press('See what to do');
        expect(find.text('So that you lose nothing'), findsOneWidget);
      },
    );

    testWidgets('is asked about once there is another one', variant: platform, (
      tester,
    ) async {
      final app = await made(
        tester,
        prepare: (identity) => identity.interruption = (
          AccountFailure.identityExists,
          const IdentityStatus(
            state: IdentityState.unconfirmed,
            takesKey: true,
          ),
        ),
      );
      await app.settle();
      expect(find.text('Confirm this device'), findsOneWidget);
      expect(app.account.ownIdentity.calls, ['setUpNew']);
    });

    testWidgets(
      'whoever signs out before keeping the key is led to it',
      variant: platform,
      (tester) async {
        final app = await open(tester, desk: FakeSignUp());
        await app.press(make);
        await tester.enterText(field(0), 'anna');
        await tester.enterText(field(1), words);
        await app.press(make);
        await app.until(
          () => find.text('So that you lose nothing').evaluate().isNotEmpty,
        );
        await app.press('Later');
        await app.tap(find.bySemanticsLabel('Account'));
        await app.press('Sign out');
        app.account.failure = AccountFailure.keysNotBackedUp;
        await app.press('Sign out');
        expect(find.textContaining('only on this device'), findsOneWidget);
        await app.press('Write down the key');
        await app.settle();
        expect(find.byType(AppDialog), findsNothing);
        expect(find.byType(AppKeySheet), findsOneWidget);
        expect(app.account.state, AccountState.online);
      },
    );

    testWidgets('its key goes with the lock', variant: platform, (
      tester,
    ) async {
      final app = await made(tester);
      final group = testRecoveryKey.split(' ').first;
      expect(find.text(group), findsOneWidget);
      app.controller!.lock().ignore();
      await tester.pump();
      expect(find.text(group), findsNothing);
      await app.lock();
    });

    testWidgets('another key can come only after this one', variant: platform, (
      tester,
    ) async {
      final app = await made(tester);
      await app.press('Later');
      await app.arrive();
      await app.tap(find.bySemanticsLabel('Account'));
      await app.tap(find.text('New recovery key'));
      expect(find.byType(AppKeySheet), findsOneWidget);
    });
  });
}
