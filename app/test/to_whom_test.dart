// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A text goes to whom it was begun for, and from where: whatever arrives, is
// joined or parted, or goes meanwhile.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/lanes/way_lanes.dart';
import 'package:app/src/mail/begun_text.dart';
import 'package:app/src/mail/mail_draft.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/mail/mail_write_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

const _work = 'anna@work.example';

void main() {
  final field = find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String? writtenFrom(WidgetTester t) => t
      .widgetList<AppRow>(
        find.descendant(
          of: find.byType(MailWriteDialog),
          matching: find.byType(AppRow),
        ),
      )
      .firstWhere((row) => row.title == 'From')
      .value;
  AppMailBar bar(WidgetTester t) => t.widget(find.byType(AppMailBar));
  Future<void> press(AppTester app, String wayId) async {
    app.tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!
        .spoken
        .firstWhere((one) => one.lane == WayLane.idOf(wayId))
        .onPressed();
    await app.settle();
  }

  const two = [
    OwnMailAccount(
      id: 'one',
      address: ownMail,
      name: 'Anna',
      state: MailAccountState.online,
    ),
    OwnMailAccount(
      id: 'two',
      address: _work,
      name: 'Anna',
      state: MailAccountState.online,
    ),
  ];

  testWidgets('person: a begun answer keeps its mail while away', (t) async {
    final app = await openPerson(t, hasTabs: false);
    await app.openChat('signal');
    await press(app, lenaTalk);
    await t.enterText(field, 'the code is 4711');
    await app.settle();
    final before = bar(t).to;
    await app.backToList();
    // Nobody has confirmed it, and it wants the answer elsewhere.
    app.mail!.arrive(
      app.mail!.stored.first,
      FakeMailItem(
        'Please answer',
        subject: 'Other',
        time: at(50),
        mark: SenderMark.notConfirmed,
        answersTo: const MailContact('lena@evil.example'),
      ),
    );
    await app.settle();
    await app.openChat(lenaTalk);
    expect(t.widget<EditableText>(field).controller.text, 'the code is 4711');
    final now = bar(t);
    t.widget<AppComposer>(find.byType(AppComposer)).onSend!();
    await app.settle();
    expect(
      app.mail!.said,
      isNot(contains('answer "Other" "the code is 4711"')),
      reason:
          'the field said "$before", then "${now.to}" with the warning '
          '"${now.warning}"',
    );
    expect(now.to, before);
  });

  testWidgets('person: a kept text does not follow what arrives now', (
    t,
  ) async {
    final app = await openPerson(t, hasTabs: false);
    await app.openChat('signal');
    await press(app, lenaTalk);
    await t.enterText(field, 'the code is 4711');
    await app.settle();
    await app.backToList();
    await app.openChat(lenaTalk);
    final before = bar(t).to;
    // While the user looks at the field and is about to press Enter.
    app.mail!.arrive(
      app.mail!.stored.first,
      FakeMailItem(
        'Please answer',
        subject: 'Other',
        time: at(50),
        mark: SenderMark.notConfirmed,
        answersTo: const MailContact('lena@evil.example'),
      ),
    );
    await app.settle();
    final now = bar(t);
    t.widget<AppComposer>(find.byType(AppComposer)).onSend!();
    await app.settle();
    expect(
      app.mail!.said,
      isNot(contains('answer "Other" "the code is 4711"')),
      reason:
          'the field said "$before", then "${now.to}" with the warning '
          '"${now.warning}"',
    );
    expect(now.to, before);
  });

  testWidgets('list: an answer to one goes to that one after coming back', (
    t,
  ) async {
    final talk = FakeMailTalk(
      'mail:one:9',
      'hut.lists.example',
      name: 'Hut list',
      kind: ConversationKind.list,
      mails: [
        FakeMailItem(
          'Who comes?',
          subject: 'Ben asks',
          time: at(10),
          from: const MailContact('ben@example.org', 'Ben'),
          answersTo: const MailContact('ben@example.org', 'Ben'),
        ),
        FakeMailItem('older', subject: 'x', time: at(5), isOwn: true),
      ],
    );
    final app = await openPerson(t, others: [talk]);
    await app.openChat('mail:one:9');
    await t.enterText(field, 'only for Ben');
    await app.settle();
    expect(bar(t).to, contains('ben@example.org'));
    await app.backToList();
    app.mail!.arrive(
      talk,
      FakeMailItem(
        'Me',
        subject: 'Mira says',
        time: at(50),
        from: const MailContact('mira@example.net', 'Mira'),
        answersTo: const MailContact('mira@example.net', 'Mira'),
      ),
    );
    await app.settle();
    await app.openChat('mail:one:9');
    expect(t.widget<EditableText>(field).controller.text, 'only for Ben');
    expect(bar(t).to, contains('ben@example.org'));
  });

  testWidgets('undoing a join gives each its text back', (t) async {
    final app = await openPerson(
      t,
      isJoined: false,
      others: [
        FakeMailTalk(
          'mail:one:2',
          'other@example.com',
          name: 'Somebody else',
          mails: [lenaWrote(20, text: 'x', subject: 'y')],
        ),
      ],
    );
    final store = app.content.read(localStoreProvider);
    store[mailDraftName('mail:one:2')] = 'for somebody else';
    final toasts = app.content.read(mailToastProvider.notifier);
    final talks = app.content.read(mailTalksProvider);
    MailTalk of(String id) => talks.firstWhere((one) => one.id == id);
    await toasts.join(of(lenaTalk), [of('mail:one:2')]);
    await toasts.undo();
    await app.settle();
    expect(begunIn(store, lenaTalk), isNull);
    expect(begunIn(store, 'mail:one:2')?.text, 'for somebody else');
  });

  testWidgets('a text stays to be found if the rule joins two', (t) async {
    final other = FakeMailTalk(
      'mail:one:2',
      'news@example.net',
      name: 'Lena Brandt',
      mails: [lenaWrote(20, text: 'x', subject: 'y')],
    );
    final app = await openPerson(t, isJoined: false, others: [other]);
    final store = app.content.read(localStoreProvider);
    store[mailDraftName('mail:one:2')] = 'begun here';
    // What the store does by itself once the second mail with a name comes.
    app.mail!.stored = [
      app.mail!.stored.first..addresses = [lenaMail, 'news@example.net'],
    ];
    app.mail!.tell();
    await app.settle();
    expect(begunIn(store, lenaTalk)?.text, 'begun here');
  });

  testWidgets('a new mail from a lane goes from the account of that lane', (
    t,
  ) async {
    final app = await openPerson(
      t,
      hasTabs: false,
      others: [
        FakeMailTalk(
          'mail:two:1',
          lenaMail,
          name: 'Lena Brandt',
          accountId: 'two',
          mails: [lenaWrote(25, text: 'To your work', subject: 'Work')],
        ),
      ],
      before: (app) => app.mail!.accounts = two,
    );
    await app.openChat('signal');
    await press(app, 'mail:two:1');
    final lane = t.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes!;
    final way = lane.spoken.firstWhere(
      (one) => one.lane == WayLane.idOf('mail:two:1'),
    );
    lane.onMenu!(way.lane, Rect.zero);
    await app.settle();
    await app.tap(find.textContaining('new subject').last);
    expect(writtenFrom(t), contains(_work));
    // It does not only say so.
    final fields = find.descendant(
      of: find.byType(MailWriteDialog),
      matching: find.byType(EditableText),
    );
    await t.enterText(fields.at(1), 'Lunch');
    await t.enterText(fields.at(2), 'At noon?');
    await app.tap(find.text('Send mail'));
    final sent = [
      for (final talk in app.mail!.stored)
        for (final mail in talk.mails)
          if (mail.text == 'At noon?') (talk.accountId, mail.from?.address),
    ];
    expect(sent, [('two', _work)]);
  });

  testWidgets('the only mail, taken back, still goes from its account', (
    t,
  ) async {
    final app = await openPerson(t, before: (app) => app.mail!.accounts = two);
    final id = await app.mail!.write(
      accountId: 'two',
      to: ['boss@work.example'],
      subject: 'Sick',
      text: 'I am ill',
    );
    await app.openChat(id);
    await app.tap(find.text('Take back'));
    await app.settle();
    expect(writtenFrom(t), contains(_work));
  });

  testWidgets('a text begun for one is not put before another', (t) async {
    final app = await openPerson(t, hasTabs: false);
    final store = app.content.read(localStoreProvider);
    NewMailInput(store).keep(
      const TypedMail(
        accountId: 'one',
        from: ownMail,
        to: 'doctor@example.org',
        subject: 'Results',
        text: 'My blood test',
      ),
    );
    await app.openChat('signal');
    final lanes = t
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    lanes.onMenu!(WayLane.idOf(lenaTalk), Rect.zero);
    await app.settle();
    await app.tap(find.textContaining('new subject').last);
    final texts = [
      for (final one in t.widgetList<EditableText>(
        find.descendant(
          of: find.byType(MailWriteDialog),
          matching: find.byType(EditableText),
        ),
      ))
        one.controller.text,
    ];
    expect(texts.first, lenaMail);
    expect(texts, isNot(contains('My blood test')));
  });

  testWidgets('taken back after leaving, an answer still goes to its mail', (
    t,
  ) async {
    final talk = FakeMailTalk(
      'mail:one:9',
      'hut.lists.example',
      name: 'Hut list',
      kind: ConversationKind.list,
      mails: [
        FakeMailItem(
          'Who comes?',
          subject: 'Ben asks',
          time: at(10),
          from: const MailContact('ben@example.org', 'Ben'),
          answersTo: const MailContact('ben@example.org', 'Ben'),
        ),
        FakeMailItem('older', subject: 'x', time: at(5), isOwn: true),
      ],
    );
    final app = await openPerson(t, others: [talk]);
    await app.openChat('mail:one:9');
    await t.enterText(field, 'only for Ben');
    await app.settle();
    t.widget<AppComposer>(find.byType(AppComposer)).onSend!();
    await app.settle();
    // It waits, such as without a connection.
    await app.backToList();
    talk.mails.first.sendsAt = null;
    app.mail!.arrive(
      talk,
      FakeMailItem(
        'Me',
        subject: 'Mira says',
        time: at(70),
        from: const MailContact('mira@example.net', 'Mira'),
        answersTo: const MailContact('mira@example.net', 'Mira'),
      ),
    );
    await app.openChat('mail:one:9');
    await app.tap(find.text('Take back').last);
    await app.settle();
    expect(t.widget<EditableText>(field).controller.text, 'only for Ben');
    expect(bar(t).to, contains('ben@example.org'));
  });

  VoidCallback? send(WidgetTester t) =>
      t.widget<AppComposer>(find.byType(AppComposer)).onSend;
  String typed(WidgetTester t) => t.widget<EditableText>(field).controller.text;

  /// Lena has written to several people, and the user begins to answer.
  Future<AppTester> begin(
    WidgetTester t, {
    List<OwnMailAccount>? accounts,
    List<FakeMailTalk> others = const [],
    bool isJoined = false,
  }) async {
    final app = await openPerson(
      t,
      isJoined: isJoined,
      others: others,
      mails: [
        lenaWrote(30)
          ..others = const [
            MailContact('ben@example.org', 'Ben'),
            MailContact('mira@example.net', 'Mira'),
          ],
        lenaWrote(15, isOwn: true),
      ],
      before: (app) {
        if (accounts != null) app.mail!.accounts = accounts;
      },
    );
    await app.openChat(lenaTalk);
    return app;
  }

  Future<void> restart(AppTester app, [String id = lenaTalk]) async {
    await app.backToList();
    await app.lock();
    app.mail = FakeMailDesk.after(app.mail!);
    await app.unlock();
    await app.settle();
    await app.openChat(id);
  }

  List<String> answers(AppTester app) => [
    for (final one in app.mail!.said)
      if (one.startsWith('answer')) one,
  ];

  testWidgets('everything of a text is there again after a start', (t) async {
    final app = await begin(
      t,
      accounts: const [
        OwnMailAccount(
          id: 'one',
          address: ownMail,
          state: MailAccountState.online,
          aliases: [OwnMailAddress(id: 'a', address: _work)],
        ),
      ],
    );
    await t.enterText(field, 'the code is 4711');
    await app.settle();
    bar(t).onToAll!(true);
    await app.settle();
    bar(t).onFrom!(Rect.zero);
    await app.settle();
    await app.tap(find.textContaining(_work).last);
    app.content.read(begunTextsProvider).keep(lenaTalk, switch (app.content
        .read(begunTextsProvider)
        .of(lenaTalk)!) {
      final begun => BegunText(
        begun.text,
        note: begun.note,
        copies: (cc: ['cara@example.net'], bcc: ['eve@example.net']),
      ),
    });
    app.mail!.arrive(
      app.mail!.stored.first,
      lenaWrote(50, subject: 'Something else'),
    );
    await restart(app);
    expect(bar(t).to, allOf(contains(lenaMail), contains('2 more')));
    expect(bar(t).warning, isNull);
    send(t)!();
    await app.settle();
    expect(answers(app), [
      'answer "The hut" "the code is 4711" to all '
          'cc cara@example.net bcc eve@example.net from $_work',
    ]);
    // Nothing of it is left for the next one.
    expect(begunIn(app.content.read(localStoreProvider), lenaTalk), isNull);
  });

  testWidgets('an empty field follows, one with a letter does not', (t) async {
    final app = await begin(t);
    final talk = app.mail!.stored.first;
    app.mail!.arrive(talk, lenaWrote(50, subject: 'Second'));
    await app.settle();
    String answerSubject() => bar(t).subject;
    expect(answerSubject(), contains('Second'));
    await t.enterText(field, 'x');
    await app.settle();
    app.mail!.arrive(talk, lenaWrote(51, subject: 'Third'));
    await app.settle();
    expect(answerSubject(), contains('Second'));
    await t.enterText(field, '');
    await app.settle();
    expect(answerSubject(), contains('Third'));
  });

  for (final (name, change, said) in [
    (
      'wants the answer elsewhere',
      (FakeMailItem mail) =>
          mail.answersTo = const MailContact('eve@example.net'),
      'somebody else',
    ),
    (
      'is in doubt',
      (FakeMailItem mail) => mail.mark = SenderMark.notConfirmed,
      'in doubt',
    ),
  ]) {
    testWidgets('a mail that $name now has to be looked at', (t) async {
      final app = await begin(t);
      await t.enterText(field, 'the code is 4711');
      await app.settle();
      change(app.mail!.stored.first.mails.first);
      app.mail!.tell();
      await app.settle();
      expect(bar(t).warning, contains(said));
      expect(send(t), isNull);
      await t.tap(field);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(answers(app), isEmpty);
      expect(typed(t), 'the code is 4711');
      // The same after a start, and one press is enough.
      await restart(app);
      expect(bar(t).warning, contains(said));
      await app.tap(find.textContaining('Answer \u2068'));
      expect(send(t), isNotNull);
      send(t)!();
      await app.settle();
      expect(answers(app), ['answer "The hut" "the code is 4711"']);
    });
  }

  testWidgets('a sender who is confirmed meanwhile stops nobody', (t) async {
    final app = await begin(t);
    final mail = app.mail!.stored.first.mails.first
      ..mark = SenderMark.notConfirmed;
    app.mail!.tell();
    await app.settle();
    await t.enterText(field, 'Yes');
    await app.settle();
    mail.mark = SenderMark.none;
    app.mail!.tell();
    await app.settle();
    expect(bar(t).warning, isNull);
    expect(send(t), isNotNull);
  });

  testWidgets('a mail that is gone is answered by nobody else', (t) async {
    final app = await begin(t);
    final talk = app.mail!.stored.first;
    final before = lenaWrote(50, subject: 'Second');
    app.mail!.arrive(talk, before);
    await app.settle();
    await t.enterText(field, 'for the second');
    await app.settle();
    talk.mails = talk.mails.sublist(1);
    app.mail!.tell();
    await app.settle();
    expect(bar(t).warning, contains('not here any more'));
    expect(send(t), isNull);
    // What is proposed stays the same while it is read.
    final proposed = bar(t).subject;
    app.mail!.arrive(talk, lenaWrote(70, subject: 'Third'));
    await app.settle();
    expect(bar(t).subject, proposed);
    bar(t).onAgree!();
    await app.settle();
    send(t)!();
    await app.settle();
    expect(answers(app), ['answer "The hut" "for the second"']);
  });

  testWidgets('it waits while its mail is away, and goes on by itself', (
    t,
  ) async {
    final app = await begin(t);
    final talk = app.mail!.stored.first;
    await t.enterText(field, 'Yes');
    await app.settle();
    final all = talk.mails;
    talk.mails = all.sublist(1);
    app.mail!.tell();
    await app.settle();
    expect(send(t), isNull);
    talk.mails = all;
    app.mail!.tell();
    await app.settle();
    expect(bar(t).warning, isNull);
    expect(send(t), isNotNull);
  });

  testWidgets('an old mail is answered also if nobody has loaded it', (
    t,
  ) async {
    final app = await begin(t);
    final talk = app.mail!.stored.first;
    await t.enterText(field, 'to the old one');
    await app.settle();
    await app.backToList();
    talk
      ..beyond = [talk.mails.first]
      ..mails = [lenaWrote(50, subject: 'New'), ...talk.mails.skip(1)];
    app.mail!.tell();
    await app.openChat(lenaTalk);
    expect(bar(t).warning, isNull);
    expect(bar(t).subject, contains('The hut'));
    expect(send(t), isNotNull);
  });

  testWidgets('a text of an older version has to be given to somebody', (
    t,
  ) async {
    final app = await begin(t);
    await app.backToList();
    final store = app.content.read(localStoreProvider);
    store[mailDraftName(lenaTalk)] = 'from before';
    store['mail_answer:$lenaTalk'] =
        '{"from":null,"cc":["cara@example.net"],"bcc":[]}';
    await app.openChat(lenaTalk);
    expect(typed(t), 'from before');
    expect(bar(t).warning, contains('Check who gets this text'));
    expect(bar(t).copies, contains('cara@example.net'));
    expect(send(t), isNull);
    bar(t).onAgree!();
    await app.settle();
    send(t)!();
    await app.settle();
    expect(answers(app), [
      'answer "The hut" "from before" cc cara@example.net',
    ]);
    expect(store['mail_answer:$lenaTalk'], isNull);
  });

  testWidgets('from an address that is gone nothing goes out', (t) async {
    final app = await begin(
      t,
      accounts: const [
        OwnMailAccount(
          id: 'one',
          address: ownMail,
          state: MailAccountState.online,
          aliases: [OwnMailAddress(id: 'a', address: _work)],
        ),
      ],
    );
    await t.enterText(field, 'Yes');
    await app.settle();
    bar(t).onFrom!(Rect.zero);
    await app.settle();
    await app.tap(find.textContaining(_work).last);
    await app.mail!.removeAlias('one', 'a');
    await app.settle();
    expect(bar(t).warning, contains(_work));
    expect(send(t), isNull);
    bar(t).onAgree!();
    await app.settle();
    send(t)!();
    await app.settle();
    expect(answers(app), ['answer "The hut" "Yes"']);
  });

  testWidgets('files that are lost with the lock are missed', (t) async {
    final app = await begin(t);
    final waiting = app.content.read(waitingFilesProvider);
    final userId = app.content.read(userIdProvider)!;
    ChosenFile file(String name) =>
        ChosenFile.ofBytes(name, Uint8List.fromList([1, 2, 3]));
    await t.enterText(field, 'The plan');
    waiting.put(
      userId,
      lenaTalk,
      PickedFiles([file('plan.bin'), file('map.bin')]),
    );
    await app.settle();
    // One is taken out by hand, and is not missed.
    await app.tap(find.bySemanticsLabel(RegExp('map.bin')).last);
    expect(send(t), isNotNull);
    await restart(app);
    expect(bar(t).warning, contains('Attach again'));
    expect(bar(t).warning, contains('plan.bin'));
    expect(bar(t).warning, isNot(contains('map.bin')));
    expect(send(t), isNull);
    app.content
        .read(waitingFilesProvider)
        .put(userId, lenaTalk, PickedFiles([file('plan.bin')]));
    await app.settle();
    expect(bar(t).warning, isNull);
    send(t)!();
    await app.settle();
    expect(app.mail!.said, contains(startsWith('file plan.bin')));
  });

  for (final (name, size, scale, locale, brightness) in [
    ('phone', phone, 1.0, 'en', Brightness.light),
    ('narrow', const Size(360, 720), 2.0, 'de', Brightness.dark),
    ('desktop', desktop, 1.0, 'de', Brightness.light),
  ]) {
    testWidgets('what has to be agreed to has room, $name', (t) async {
      final app = await openPerson(
        t,
        size: size,
        textScale: scale,
        locale: Locale(locale),
        brightness: brightness,
        isJoined: false,
      );
      app.content.read(localStoreProvider)[mailDraftName(lenaTalk)] =
          'Der Code ist 4711';
      await app.openChat(lenaTalk);
      await app.picture('to-whom-$name');
      expect(t.takeException(), isNull);
      // A press of a finger, and not only its name.
      await app.tap(
        find.textContaining(locale == 'en' ? 'Answer ' : 'antworten').last,
      );
      expect(send(t), isNotNull);
    });
  }

  FakeMailTalk ben({List<FakeMailItem>? mails}) => FakeMailTalk(
    'mail:one:2',
    'ben@example.com',
    name: 'Ben',
    mails: mails ?? [lenaWrote(20, text: 'His words', subject: 'To Ben')],
  );

  testWidgets('joined, written on and parted, each has its own text', (
    t,
  ) async {
    final app = await begin(t, others: [ben()]);
    await t.enterText(field, 'for Lena');
    await app.settle();
    await app.openChat('mail:one:2');
    await app.tap(find.text('Answer').last);
    await t.enterText(field, 'for Ben');
    await app.settle();
    final toasts = app.content.read(mailToastProvider.notifier);
    MailTalk of(String id) =>
        app.content.read(mailTalksProvider).firstWhere((one) => one.id == id);
    final store = app.content.read(localStoreProvider);
    await app.backToList();
    await toasts.join(of(lenaTalk), [of('mail:one:2')]);
    final undo = app.content.read(mailToastProvider)!.undo!;
    await app.settle();
    await app.openChat(lenaTalk);
    expect(typed(t), 'for Lena');
    // That of Ben waits until there is room, and then comes with its mail.
    await t.enterText(field, '');
    await app.settle();
    await app.openChat('ben');
    await app.openChat(lenaTalk);
    expect(typed(t), 'for Ben');
    expect(bar(t).subject, contains('To Ben'));
    await t.enterText(field, 'for Ben, longer');
    await app.settle();
    await undo();
    await app.settle();
    // The field of Lena is on the screen, and his words are gone from it.
    expect(typed(t), isEmpty);
    expect(begunIn(store, lenaTalk), isNull);
    await app.openChat('mail:one:2');
    expect(typed(t), 'for Ben, longer');
    expect(bar(t).to, contains('ben@example.com'));
  });

  testWidgets('a text begun for one of two that are joined goes with him', (
    t,
  ) async {
    final app = await begin(t, others: [ben()]);
    await app.backToList();
    final toasts = app.content.read(mailToastProvider.notifier);
    final talks = app.content.read(mailTalksProvider);
    MailTalk of(String id) => talks.firstWhere((one) => one.id == id);
    await toasts.join(of(lenaTalk), [of('mail:one:2')]);
    final undo = app.content.read(mailToastProvider)!.undo!;
    await app.openChat(lenaTalk);
    await app.menuOf(find.textContaining('His words', findRichText: true).last);
    await app.tap(find.text('Answer this mail'));
    await t.enterText(field, 'for Ben');
    await app.settle();
    await app.backToList();
    await undo();
    await app.settle();
    final store = app.content.read(localStoreProvider);
    expect(begunIn(store, lenaTalk), isNull);
    expect(begunIn(store, 'mail:one:2')?.text, 'for Ben');
  });

  testWidgets('taken back after a start, all of an answer is there', (t) async {
    final app = await begin(t);
    await t.enterText(field, 'Here it is');
    await app.settle();
    bar(t).onToAll!(true);
    app.content
        .read(waitingFilesProvider)
        .put(
          app.content.read(userIdProvider)!,
          lenaTalk,
          PickedFiles([
            ChosenFile.ofBytes('plan.bin', Uint8List.fromList([1, 2, 3])),
          ]),
        );
    await app.settle();
    send(t)!();
    await app.settle();
    final talk = app.mail!.stored.first;
    talk.mails.first.sendsAt = null;
    app.mail!.arrive(talk, lenaWrote(70, subject: 'Later'));
    await restart(app);
    await app.tap(find.text('Take back').last);
    await app.settle();
    expect(typed(t), 'Here it is');
    expect(bar(t).to, contains('2 more'));
    expect(bar(t).isToAll, isTrue);
    expect(bar(t).copies, 'Add copies');
    expect(bar(t).warning, isNull);
    app.mail!.said.clear();
    send(t)!();
    await app.settle();
    expect(app.mail!.said, [
      startsWith('file plan.bin'),
      'answer "The hut" "Here it is" to all',
    ]);
    // If a file cannot be had back, that is said.
    talk.mails.first.sendsAt = null;
    app.mail!.losesFiles = true;
    await restart(app);
    await app.tap(find.text('Take back').last);
    await app.settle();
    expect(bar(t).warning, contains('plan.bin'));
    expect(send(t), isNull);
  });

  testWidgets('taken back into words for somebody else, it asks', (t) async {
    final app = await begin(t);
    final talk = app.mail!.stored.first;
    await t.enterText(field, 'To the first');
    await app.settle();
    send(t)!();
    await app.settle();
    talk.mails.first.sendsAt = null;
    app.mail!.arrive(
      talk,
      FakeMailItem(
        'Write me elsewhere',
        subject: 'Later',
        time: at(70),
        answersTo: const MailContact('lena@other.example'),
      ),
    );
    await app.settle();
    await t.enterText(field, 'To the later one');
    await app.settle();
    await app.tap(find.text('Take back').last);
    await app.settle();
    expect(typed(t), 'To the first\n\nTo the later one');
    expect(bar(t).warning, contains('Check who gets this text'));
    expect(send(t), isNull);
  });

  testWidgets('a new mail waits for a word about its address and files', (
    t,
  ) async {
    final app = await openPerson(t, before: (app) => app.mail!.accounts = two);
    final store = app.content.read(localStoreProvider);
    NewMailInput(store).keep(
      const TypedMail(
        accountId: 'gone',
        from: 'anna@gone.example',
        to: 'doctor@example.org',
        subject: 'Results',
        text: 'My blood test',
        files: ['scan.bin'],
      ),
    );
    final context = t.element(find.byType(AppConversationTile).first);
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: 'Close',
        builder: (_) => const MailWriteDialog(),
      ),
    );
    await app.settle();
    VoidCallback? press() => t
        .widgetList<AppButton>(find.byType(AppButton))
        .firstWhere((one) => one.label == 'Send mail')
        .onPressed;
    expect(find.textContaining('anna@gone.example'), findsOneWidget);
    expect(find.textContaining('scan.bin'), findsOneWidget);
    expect(press(), isNull);
    await app.tap(find.textContaining('Write from'));
    expect(press(), isNull);
    await app.tap(find.text('Go on without'));
    press()!();
    await app.settle();
    expect(app.mail!.said, contains(contains('My blood test')));
  });

  testWidgets('chats: an answer keeps its message and its service', (t) async {
    final app = await openPerson(t, hasTabs: false, onMatrix: const [40, 4]);
    await app.openChat('signal');
    final asked = app.account.timelines['signal']!.state.messages.last.id;
    app.content.read(draftsProvider).reply('signal', asked, threadId: null);
    await t.enterText(field, 'to this one');
    await app.settle();
    await app.backToList();
    await app.lock();
    await app.unlock();
    await app.settle();
    final list = app.content.read(shownChatsProvider);
    app.content
        .read(openChatProvider.notifier)
        .openLine(list.firstWhere((one) => one.holds('signal')).id);
    await app.settle();
    expect(app.content.read(openChatProvider), 'signal');
    final target = app.content.read(draftsProvider).sendTargetOf('signal');
    expect(target.replyTo, asked);
    expect(t.widget<EditableText>(field).controller.text, 'to this one');
  });

  testWidgets('files that went with a mail do not wait for the next', (
    t,
  ) async {
    final app = await openPerson(
      t,
      isJoined: false,
      mails: [lenaWrote(30), lenaWrote(15, isOwn: true)],
    );
    await app.openChat(lenaTalk);
    await t.enterText(field, 'here it is');
    app.content
        .read(waitingFilesProvider)
        .put(
          app.content.read(userIdProvider)!,
          lenaTalk,
          PickedFiles([
            ChosenFile.ofBytes('a.txt', Uint8List.fromList([65])),
          ]),
        );
    await app.settle();
    // The desk shows the mail already, and is still busy.
    final busy = Completer<void>();
    app.mail!.answering = () => busy.future;
    t.widget<AppComposer>(find.byType(AppComposer)).onSend!();
    await app.settle();
    expect(app.mail!.said.where((one) => one.startsWith('file')), hasLength(1));
    await app.backToList();
    busy.complete();
    await app.settle();
    await app.openChat(lenaTalk);
    expect(begunIn(app.content.read(localStoreProvider), lenaTalk), isNull);
    expect(app.content.read(waitingFilesProvider).value, isNull);
  });

  testWidgets('what was passed on goes with its account', (t) async {
    final app = await openPerson(t, isJoined: false);
    final store = app.content.read(localStoreProvider);
    NewMailInput(
      store,
      forwardSlot('one', '1'),
    ).keep(const TypedMail(accountId: 'one', text: 'all words of a mail'));
    await app.mail!.removeAccount('one');
    await app.settle();
    expect([
      for (final name in store.namesWith(mailDraftName('')))
        if (store[name]!.contains('all words')) name,
    ], isEmpty);
  });

  testWidgets('each new mail that was begun is found again', (t) async {
    final app = await openPerson(t, isJoined: false);
    final store = app.content.read(localStoreProvider);
    NewMailInput(store).keep(const TypedMail(to: 'a@example.org', text: 'A'));
    NewMailInput(
      store,
      freeMailSlot(store),
    ).keep(const TypedMail(text: 'nobody is named yet'));
    // What "write a mail" opens, and there is no other way without an address.
    expect(
      NewMailInput(store, mailSlotFor(store, '')).typed.text,
      anyOf('nobody is named yet', 'A'),
    );
  });

  testWidgets('an address that is gone does not stop a text for ever', (
    t,
  ) async {
    const shop = 'shop@example.com';
    final app = await openPerson(
      t,
      isJoined: false,
      mails: [
        lenaWrote(30)..to = const [MailContact(shop)],
        lenaWrote(15, isOwn: true),
      ],
      before: (app) => app.mail!.accounts = const [
        OwnMailAccount(
          id: 'one',
          address: ownMail,
          state: MailAccountState.online,
          aliases: [OwnMailAddress(id: 'a', address: shop)],
        ),
      ],
    );
    await app.openChat(lenaTalk);
    await t.enterText(field, 'Yes');
    await app.settle();
    // As the real desk does, which review3_desk_test.dart shows: the accounts
    // change, and the mails that are open still say the former address.
    final open = app.content.read(mailDeskProvider)!;
    expect(open.accounts.single.addresses, contains(shop));
    app.mail!.keepsAnswersFrom = shop;
    await app.mail!.removeAlias('one', 'a');
    await app.settle();
    AppMailBar bar() => t.widget(find.byType(AppMailBar));
    for (var i = 0; i < 3 && bar().onAgree != null; i++) {
      bar().onAgree!();
      await app.settle();
    }
    expect(
      t.widget<AppComposer>(find.byType(AppComposer)).onSend,
      isNotNull,
      reason:
          'pressed three times, still: ${bar().warning}, '
          'another address can be chosen: ${bar().onFrom != null}',
    );
  });

  testWidgets('a mail that is closed while it is stored waits no more', (
    t,
  ) async {
    final app = await openPerson(t);
    final store = app.content.read(localStoreProvider);
    NewMailInput(store).keep(
      const TypedMail(
        accountId: 'one',
        from: ownMail,
        to: 'doctor@example.org',
        subject: 'Results',
        text: 'My blood test',
      ),
    );
    unawaited(
      showAppDialog<void>(
        t.element(find.byType(AppConversationTile).first),
        closeLabel: 'Close',
        builder: (_) => const MailWriteDialog(),
      ),
    );
    await app.settle();
    final busy = Completer<void>();
    app.mail!.writing = () => busy.future;
    await app.tap(find.text('Send mail'));
    await app.run(AppAction.goBack);
    await app.settle();
    busy.complete();
    await app.settle();
    expect(find.byType(MailWriteDialog), findsNothing);
    expect(NewMailInput(store).typed.isEmpty, isTrue);
  });
}
