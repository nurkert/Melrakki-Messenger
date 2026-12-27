// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/l10n/generated/app_localizations_de.dart';
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/identity/identity_screen.dart';
import 'package:app/src/sharing/other_draft.dart';
import 'package:app/src/sharing/sharing_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show ProfileStore;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

void main() {
  testWidgets('what is shared goes out when the user looks away', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final sharing = app.account.sharing = FakeSharing();
    await app.start();
    await app.unlock();
    expect(sharing.hurries, 0);
    void look(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    look(AppLifecycleState.inactive);
    expect(sharing.hurries, 1);
    look(AppLifecycleState.resumed);
    look(AppLifecycleState.inactive);
    expect(sharing.hurries, 2);
    look(AppLifecycleState.resumed);
    // Nobody is told any more once it is locked.
    await app.lock();
    look(AppLifecycleState.inactive);
    look(AppLifecycleState.resumed);
    expect(sharing.hurries, 2);
  });

  test('the account of the tests shares like a real one', () async {
    final account = FakeAccount()..otherDrafts['a'] = const Draft('there');
    await account.saveDraft('a', const Draft('here'));
    final told = <String>[];
    account.draftChanges.listen(told.add);
    await account.swapDraft('a');
    expect(account.draftOf('a'), const Draft('there'));
    expect(account.otherDraftOf('a'), const Draft('here'));
    await account.swapDraft('a');
    expect(account.draftOf('a'), const Draft('here'));
    await account.dropOtherDraft('a');
    expect(account.otherDraftOf('a'), isNull);
    await pumpEventQueue();
    expect(told, ['a', 'a', 'a']);

    final sharing = FakeSharing();
    await sharing.turnOff(everywhere: true);
    expect(sharing.status.state, SharingState.offEverywhere);
    await expectLater(
      sharing.turnOn(recoveryKey: 'wrong'),
      throwsA(isA<AccountException>()),
    );
    await sharing.turnOn(recoveryKey: sharing.recoveryKey);
    expect(sharing.status.state, SharingState.active);
    sharing.receive(SharedKind.pins, 'a', {'order': 1});
    expect(sharing.valuesOf(SharedKind.pins), {
      'a': {'order': 1},
    });
  });

  Future<(AppTester, FakeSharing)> open(
    WidgetTester tester, {
    SharingStatus status = const SharingStatus(state: SharingState.active),
    Locale locale = const Locale('en'),
    Size size = desktop,
    double textScale = 1,
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat('a', name: 'Ben'),
        chat('b', name: 'Mira'),
      ],
      messages: {
        'a': [message('Hello')],
        'b': [message('Hi')],
      },
    );
    final sharing = app.account.sharing = FakeSharing()..status = status;
    prepare?.call(app.account);
    await app.start(locale: locale, size: size, textScale: textScale);
    await app.unlock();
    return (app, sharing);
  }

  Future<void> openAccount(AppTester app) async {
    await app.tap(find.bySemanticsLabel('Account').first);
    expect(find.byType(AccountDialog), findsOneWidget);
  }

  Future<void> openSharing(AppTester app) async {
    await openAccount(app);
    await app.tap(find.byType(SharingRow));
  }

  /// All that the dialog says.
  String said(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(SharingDialog),
        matching: find.byType(Text),
      ),
    ))
      text.data ?? '',
  ].join('\n');

  /// The field of a dialog, not the ones behind it.
  final keyField = find.descendant(
    of: find.byType(SharingDialog),
    matching: find.byType(EditableText),
  );
  final pageField = find.descendant(
    of: find.byType(IdentityScreen),
    matching: find.byType(EditableText),
  );

  final languages = <String, AppLocalizations>{
    'en': AppLocalizationsEn(),
    'de': AppLocalizationsDe(),
  };

  testWidgets('every state says what is so and what can be done', (
    tester,
  ) async {
    final (app, sharing) = await open(tester);
    await openSharing(app);
    final seen = <String>{};
    for (final state in SharingState.values) {
      sharing.status = SharingStatus(state: state);
      await app.settle();
      for (final texts in languages.values) {
        final (title, text) = texts.sharingState(
          tester.element(find.byType(SharingDialog)),
          sharing.status,
          isOffline: false,
        );
        expect(title.trim(), isNotEmpty);
        expect(text.trim(), isNotEmpty);
        expect(seen.add('$title $text'), isTrue, reason: 'two say the same');
        expect(texts.sharingShort(state).trim(), isNotEmpty);
      }
      final english = languages['en']!;
      final (title, text) = english.sharingState(
        tester.element(find.byType(SharingDialog)),
        sharing.status,
        isOffline: false,
      );
      expect(said(tester), contains(title));
      expect(said(tester), contains(text));
      // What the server can see, whatever the state is.
      expect(said(tester), contains(english.sharingServer));
      bool has(String label) =>
          find.widgetWithText(AppButton, label).evaluate().isNotEmpty;
      expect(
        (
          has('Turn on'),
          has('Enter the key'),
          has('See what to do'),
          has('Stop sharing'),
        ),
        switch (state) {
          SharingState.unknown => (false, false, false, false),
          SharingState.notConfirmed => (false, false, true, false),
          SharingState.off => (true, false, false, false),
          SharingState.offEverywhere ||
          SharingState.needsKey => (false, true, false, false),
          SharingState.waitingForDevice => (false, true, false, true),
          SharingState.active => (false, false, false, true),
        },
        reason: state.name,
      );
      // Nothing of this is an alarm.
      expect(
        tester
            .widgetList<AppNotice>(find.byType(AppNotice))
            .map((notice) => notice.tone),
        everyElement(AppNoticeTone.info),
      );
    }
  });

  testWidgets('what goes wrong with some of it names what it is about', (
    tester,
  ) async {
    final (app, sharing) = await open(tester);
    await openSharing(app);
    sharing.status = const SharingStatus(
      state: SharingState.active,
      full: {SharedKind.drafts},
      newer: {SharedKind.shortcuts},
      unreadable: {SharedKind.pins, SharedKind.drafts},
      isRecoverable: false,
    );
    await app.settle();
    expect(said(tester), contains('Drafts: what is new stays on this device'));
    expect(said(tester), contains('Shortcuts: not shared on this device'));
    expect(
      said(tester),
      contains('Drafts and Chats at the top: what your server shows'),
    );
    expect(said(tester), contains('Your recovery key has changed'));
    for (final texts in languages.values) {
      expect(
        texts.sharedKinds({...SharedKind.values}),
        allOf(
          contains(texts.sharedDrafts),
          contains(texts.pinnedChats),
          contains(texts.sharedShortcuts),
        ),
      );
    }
    await app.press('Enter the key');
    await tester.enterText(keyField, sharing.recoveryKey);
    await app.press('Continue');
    expect(sharing.status.isRecoverable, isTrue);
    expect(said(tester), isNot(contains('has changed')));
  });

  testWidgets('the time and the missing connection', (tester) async {
    final (app, sharing) = await open(tester);
    await openSharing(app);
    expect(said(tester), contains('being brought together'));
    final now = DateTime.now();
    sharing.status = SharingStatus(
      state: SharingState.active,
      lastDone: DateTime(now.year, now.month, now.day, 0, 1),
    );
    await app.settle();
    expect(said(tester), contains('Last synced: 12:01'));
    app.account.state = AccountState.offline;
    await app.settle();
    expect(find.byType(SharingDialog), findsOneWidget);
    expect(said(tester), contains('Without a connection'));
  });

  testWidgets('stopping asks where, and says what follows', (tester) async {
    final (app, sharing) = await open(tester);
    await openSharing(app);
    await app.press('Stop sharing');
    final stop = find.widgetWithText(AppButton, 'Stop sharing').last;
    expect(tester.widget<AppButton>(stop).onPressed, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    // The keyboard is on "Cancel".
    expect(sharing.status.state, SharingState.active);
    expect(find.byType(AppChoices<bool>), findsNothing);

    await app.press('Stop sharing');
    await app.tap(find.text('Only on this device'));
    await app.tap(find.widgetWithText(AppButton, 'Stop sharing').last);
    expect(sharing.status.state, SharingState.off);
    await app.press('Turn on');
    expect(sharing.status.state, SharingState.waitingForDevice);

    await app.press('Stop sharing');
    await app.tap(find.text('On all your devices'));
    sharing.failure = AccountFailure.unreachable;
    await app.tap(find.widgetWithText(AppButton, 'Stop sharing').last);
    expect(said(tester), contains('The server does not answer'));
    expect(sharing.status.state, SharingState.waitingForDevice);
    await app.tap(find.widgetWithText(AppButton, 'Stop sharing').last);
    expect(sharing.status.state, SharingState.offEverywhere);
  });

  testWidgets('a wrong key says so, and leads on once it is right', (
    tester,
  ) async {
    final (app, sharing) = await open(
      tester,
      status: const SharingStatus(state: SharingState.off),
    );
    await openSharing(app);
    // Nobody else can give the key.
    sharing.failure = AccountFailure.wrongState;
    await app.press('Turn on');
    expect(find.text('Your Matrix recovery key'), findsOneWidget);
    await app.press('Continue');
    expect(sharing.status.state, SharingState.off, reason: 'empty');
    await tester.enterText(keyField, 'wrong');
    await app.press('Continue');
    expect(said(tester), contains('does not open this account'));
    await tester.enterText(keyField, sharing.recoveryKey);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expect(sharing.status.state, SharingState.active);
    expect(keyField, findsNothing);
  });

  testWidgets('the dialog goes with the session', (tester) async {
    final (app, _) = await open(tester);
    await openSharing(app);
    app.account
      ..sharing = null
      ..state = AccountState.passwordNeeded;
    await app.settle();
    expect(find.byType(SharingDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without anything to share nobody hears of it', (tester) async {
    final (app, _) = await open(
      tester,
      prepare: (account) => account.sharing = null,
    );
    await openAccount(app);
    expect(find.text('Shared between devices'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.textContaining('also share'), findsNothing);
  });

  testWidgets('a workplace device says nothing of sharing', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault(
      fill: (db) =>
          ProfileStore.write(db, const WorkplaceProfile(KeptDays.seven)),
    );
    // Even if the account offered it.
    app.account = FakeAccount(chats: [chat('a', name: 'Ben')])
      ..sharing = FakeSharing();
    await app.start();
    await app.unlock();
    await openAccount(app);
    expect(find.byType(SharingRow), findsOneWidget);
    expect(find.text('Shared between devices'), findsNothing);
  });

  testWidgets('one sentence once the device is confirmed', (tester) async {
    final (app, sharing) = await open(
      tester,
      prepare: (account) => account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.unconfirmed,
        takesKey: true,
      ),
    );
    expect(find.textContaining('also share'), findsNothing);
    await app.press('Enter recovery key');
    await tester.enterText(pageField, 'key');
    await app.press('Confirm');
    expect(
      find.textContaining('Your devices also share drafts'),
      findsOneWidget,
    );
    sharing.status = const SharingStatus(state: SharingState.off);
    await app.settle();
    expect(find.textContaining('also share'), findsNothing);
  });

  group('another version of a text', () {
    Finder field() => find.descendant(
      of: find.byType(AppComposer),
      matching: find.byType(EditableText),
    );
    String typed(WidgetTester tester) =>
        tester.widget<EditableText>(field()).controller.text;
    final bar = find.text('There is another version of your text');

    Future<AppTester> openChat(
      WidgetTester tester, {
      Draft here = const Draft('from the phone'),
      Draft there = const Draft('from the laptop'),
      Size size = desktop,
      double textScale = 1,
    }) async {
      final (app, _) = await open(
        tester,
        size: size,
        textScale: textScale,
        prepare: (account) {
          account.otherDrafts['a'] = there;
          account.storedDrafts['@anna:example.org'] = {'a': here};
        },
      );
      await app.tap(find.text('Ben').first);
      return app;
    }

    testWidgets('swapping twice gives back the first state', (tester) async {
      const here = Draft('from the phone');
      const there = Draft('from the laptop');
      final app = await openChat(tester);
      final account = app.account;
      expect(bar, findsOneWidget);
      expect(find.text('from the laptop'), findsOneWidget);
      expect(typed(tester), 'from the phone');
      await app.press('Swap');
      expect(typed(tester), 'from the laptop');
      expect(find.text('from the phone'), findsOneWidget);
      expect((account.draftOf('a'), account.otherDraftOf('a')), (there, here));
      await app.press('Swap');
      expect(typed(tester), 'from the phone');
      expect((account.draftOf('a'), account.otherDraftOf('a')), (here, there));
      // The keyboard stays in the field.
      expect(tester.widget<EditableText>(field()).focusNode.hasFocus, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    test('an answer, a thread and an edit go along', () async {
      const first = Draft('here', threadId: 'root', replyTo: 'm1');
      const second = Draft(
        'changed',
        editOf: 'm2',
        behind: Draft('behind', threadId: 'other'),
      );
      final account = FakeAccount()..otherDrafts['a'] = second;
      await account.saveDraft('a', first);
      final drafts = Drafts(account);
      addTearDown(drafts.close);
      final states = <Object?>[];
      for (var i = 0; i < 3; i++) {
        states.add((
          drafts.of('a'),
          drafts.targetOf('a'),
          drafts.threadOf('a'),
          drafts.otherOf('a')?.text,
        ));
        drafts.swap('a');
      }
      expect(states[0], (
        'here',
        (use: DraftUse.reply, messageId: 'm1'),
        'root',
        'changed',
      ));
      expect(states[1], (
        'changed',
        (use: DraftUse.edit, messageId: 'm2'),
        'other',
        'here',
      ));
      expect(states[2], states[0]);

      // What is sent next goes where the text in the field went.
      await account.dropOtherDraft('a');
      drafts
        ..clearTarget('a')
        ..setThread('a', 'root');
      account.receiveOther('a', const Draft('in the conversation'));
      drafts.swap('a');
      await account.saveDraft('a', null);
      expect(drafts.threadOf('a'), isNull);
    });

    test(
      'a sent edit takes no text along that waits behind another one',
      () async {
        const edit = (use: DraftUse.edit, messageId: 'm1');
        const other = Draft(
          'Hello',
          editOf: 'm1',
          behind: Draft('begun there'),
        );
        final account = FakeAccount()..otherDrafts['a'] = other;
        await account.saveDraft('a', const Draft('Hello', editOf: 'm1'));
        final drafts = Drafts(account);
        addTearDown(drafts.close);
        drafts.onSent('a', 'Hello', edit);
        expect(drafts.of('a'), '');
        expect(drafts.otherOf('a'), other);
        // Nor is it lost where the session has ended.
        expect(drafts.all, ['Hello', 'begun there']);
        await account.saveDraft(
          'a',
          const Draft('Hello', editOf: 'm1', behind: Draft('begun there')),
        );
        drafts.onSent('a', 'Hello', edit);
        expect(drafts.otherOf('a'), isNull);
        expect(drafts.of('a'), 'begun there');
      },
    );

    testWidgets('it never goes by itself', (tester) async {
      final app = await openChat(tester);
      await tester.pump(const Duration(days: 31));
      expect(bar, findsOneWidget);
      // Typing, another chat, and a lock.
      await tester.enterText(field(), 'typed on');
      await app.settle();
      expect(bar, findsOneWidget);
      await app.tap(find.text('Mira').first);
      expect(bar, findsNothing);
      await app.tap(find.text('Ben').first);
      expect(bar, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(bar, findsOneWidget);
      await app.lock();
      await app.unlock();
      await app.tap(find.text('Ben').first);
      expect(bar, findsOneWidget);
    });

    testWidgets('sending leaves it, and it can go into the empty field', (
      tester,
    ) async {
      final app = await openChat(tester);
      await app.tap(field());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(typed(tester), '');
      expect(app.account.otherDraftOf('a'), const Draft('from the laptop'));
      expect(find.widgetWithText(AppButton, 'Swap'), findsNothing);
      await app.press('Put in the field');
      expect(typed(tester), 'from the laptop');
      expect(bar, findsNothing);
      expect(app.account.otherDraftOf('a'), isNull);
    });

    testWidgets('the same text is not offered after it was sent', (
      tester,
    ) async {
      final app = await openChat(tester);
      await tester.enterText(field(), 'from the laptop');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(typed(tester), '');
      expect(bar, findsNothing);
    });

    testWidgets('it is deleted only after all of it was shown', (tester) async {
      final long = 'A long text. ' * 80;
      final app = await openChat(tester, there: Draft(long, editOf: 'm0'));
      await app.press('Delete');
      final dialog = find.byType(OtherDraftDialog);
      expect(dialog, findsOneWidget);
      expect(find.text(long), findsOneWidget);
      expect(find.textContaining('It changes a message'), findsOneWidget);
      expect(app.account.otherDraftOf('a'), isNotNull);
      // Another device writes on while somebody reads.
      app.account.receiveOther('a', const Draft('newer'));
      await app.settle();
      expect(find.text('newer'), findsWidgets);
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(AppButton, 'Delete'),
        ),
      );
      await app.settle();
      expect(dialog, findsNothing);
      expect(bar, findsNothing);
      expect(app.account.otherDraftOf('a'), isNull);
      expect(typed(tester), 'from the phone');
    });

    testWidgets('the dialog goes when it was decided elsewhere', (
      tester,
    ) async {
      final app = await openChat(tester);
      await app.press('Delete');
      app.account.receiveOther('a', null);
      await app.settle();
      expect(find.byType(OtherDraftDialog), findsNothing);
      expect(bar, findsNothing);
    });

    testWidgets('with keys alone', (tester) async {
      final app = await openChat(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final swap = find.widgetWithText(AppButton, 'Swap');
      bool isAtSwap() =>
          Focus.maybeOf(tester.element(find.text('Swap')))?.hasPrimaryFocus ??
          false;
      for (var i = 0; i < 12 && !isAtSwap(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(swap, findsOneWidget);
      expect(isAtSwap(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(typed(tester), 'from the laptop');
    });

    testWidgets('where there is little room, one line leads to all of it', (
      tester,
    ) async {
      await openChat(tester, size: const Size(360, 400), textScale: 2).then((
        app,
      ) async {
        await app.tap(find.text('Other version'));
        expect(find.byType(OtherDraftDialog), findsOneWidget);
        expect(find.text('from the laptop'), findsWidgets);
        await app.press('Swap');
        expect(typed(tester), 'from the laptop');
      });
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a failure belongs to the text that was not sent', (
      tester,
    ) async {
      final app = await openChat(tester);
      app.account.timelines['a']!.failure = AccountFailure.unexpected;
      await app.tap(field());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.text('Not sent'), findsOneWidget);
      // Both can be seen, in their order.
      await app.tap(find.textContaining('+1'));
      expect(
        tester.getTopLeft(bar).dy,
        lessThan(tester.getTopLeft(find.text('Not sent')).dy),
      );
      await app.press('Swap');
      expect(find.text('Not sent'), findsNothing);
    });
  });

  group('a new recovery key', () {
    final page = find.byType(IdentityScreen);

    testWidgets('from the account to the end', (tester) async {
      final (app, _) = await open(tester);
      final identity = app.account.ownIdentity;
      await openAccount(app);
      await app.tap(find.text('New recovery key'));
      expect(page, findsOneWidget);
      expect(find.byType(AccountDialog), findsNothing);
      expect(identity.calls, isEmpty);
      await app.press('Continue');
      expect(identity.calls, isEmpty, reason: 'empty is no attempt');
      identity.failure = AccountFailure.wrongRecoveryKey;
      await tester.enterText(pageField, 'old');
      await app.press('Continue');
      expect(find.textContaining('does not open this account'), findsOneWidget);
      await app.press('Continue');
      // The key for this device stays as it is.
      expect(find.text('Keep the new key safe'), findsOneWidget);
      expect(find.textContaining('13 groups'), findsNothing);
      expect(find.textContaining('The old one still counts'), findsOneWidget);
      await app.press('I have written it down');
      // The old one is not kept on the way.
      expect(tester.widget<EditableText>(pageField).controller.text, isEmpty);
      identity.failure = AccountFailure.unreachable;
      await tester.enterText(pageField, testRecoveryKey);
      await app.press('Use the new key');
      expect(find.textContaining('Keep both keys for now'), findsOneWidget);
      // What was typed stays, in the groups of the field.
      expect(
        tester.widget<EditableText>(pageField).controller.text,
        testRecoveryKey.replaceAll(' ', '-'),
      );
      await app.press('Use the new key');
      expect(
        find.textContaining('Your new recovery key counts'),
        findsOneWidget,
      );
      expect(identity.calls, [
        'renewKey old',
        'renewKey old',
        'finish $testRecoveryKey',
        'finish $testRecoveryKey',
      ]);
      await app.press('Done');
      expect(page, findsNothing);
      expect(identity.status.shownKey, ShownKey.none);
      expect(find.textContaining('Your new recovery key counts'), findsNothing);
    });

    testWidgets('one that was finished later says so above the chats', (
      tester,
    ) async {
      final (app, _) = await open(
        tester,
        prepare: (account) => account.ownIdentity.status = allDone.copyWith(
          shownKey: ShownKey.replaced,
        ),
      );
      // It takes the screen from nobody.
      expect(page, findsNothing);
      expect(
        find.textContaining('Your new recovery key counts'),
        findsOneWidget,
      );
      await app.tap(find.text('Your new recovery key counts'));
      expect(page, findsOneWidget);
      expect(find.textContaining('Throw the old one away'), findsOneWidget);
      await app.press('Done');
      expect(find.textContaining('Your new recovery key counts'), findsNothing);
      expect(app.account.ownIdentity.status.shownKey, ShownKey.none);
    });

    testWidgets('one that was given up says that the old one counts', (
      tester,
    ) async {
      await open(
        tester,
        prepare: (account) => account.ownIdentity.status = allDone.copyWith(
          shownKey: ShownKey.worthless,
        ),
      );
      expect(page, findsOneWidget);
      expect(
        find.textContaining('The one from before counts, or a newer one'),
        findsOneWidget,
      );
    });

    testWidgets('leaving in the middle gives it up', (tester) async {
      final (app, _) = await open(tester);
      final identity = app.account.ownIdentity;
      await openAccount(app);
      await app.tap(find.text('New recovery key'));
      await tester.enterText(pageField, 'old');
      await app.press('Continue');
      await app.tap(find.bySemanticsLabel('Back'));
      expect(identity.calls, ['renewKey old', 'cancel']);
    });

    testWidgets('without the old one only a new identity helps', (
      tester,
    ) async {
      final (app, _) = await open(tester);
      await openAccount(app);
      await app.tap(find.text('New recovery key'));
      await app.tap(find.text('I do not have it any more'));
      expect(find.text('Create a new identity?'), findsOneWidget);
    });

    testWidgets('is offered after a device was signed out', (tester) async {
      final (app, _) = await open(
        tester,
        prepare: (account) => account.ownIdentity.known = const [
          OwnDevice(
            id: 'LOST',
            name: 'Phone',
            lastUse: null,
            isThis: false,
            isConfirmed: true,
            canCompare: true,
            isFull: true,
          ),
        ],
      );
      await openAccount(app);
      await app.press('Devices');
      expect(find.textContaining('Is that device lost'), findsNothing);
      final signOut = find.widgetWithText(AppButton, 'Sign out');
      await app.tap(signOut.last);
      await app.tap(signOut.last);
      expect(find.textContaining('Is that device lost'), findsOneWidget);
      await app.press('New recovery key');
      expect(page, findsOneWidget);
      expect(find.byType(AppDialog), findsNothing);
    });

    testWidgets('is not offered where it cannot work', (tester) async {
      final (app, _) = await open(
        tester,
        prepare: (account) => account.ownIdentity.status = allDone.copyWith(
          backup: BackupState.missing,
        ),
      );
      await openAccount(app);
      expect(find.text('New recovery key'), findsNothing);
    });
  });
}
