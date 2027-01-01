// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Notices of the system for new mail, in the whole app.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

FakeMailItem _mail(
  String subject, {
  SenderMark mark = SenderMark.none,
  Duration age = Duration.zero,
}) => FakeMailItem(
  'The words of it',
  subject: subject,
  time: DateTime.now().subtract(age),
  isUnread: true,
  mark: mark,
);

void main() {
  late FakeMailTalk lea, shop;
  late FakeMailDesk desk;
  setUp(() {
    lea = FakeMailTalk(
      'mail:one:1',
      'lea@example.net',
      name: 'Lea Lindner',
      mails: [_mail('From yesterday', age: const Duration(days: 1))],
    );
    shop = FakeMailTalk('mail:one:2', 'shop@example.com', mails: const []);
    desk = FakeMailDesk(talks: [lea]);
  });

  Future<AppTester> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    NoticeLevel level = NoticeLevel.neutral,
  }) async {
    final app = await AppTester.create(tester);
    app.mail = desk;
    await app.createVault();
    await app.start(size: desktop, locale: locale);
    await app.unlock();
    (app.phase as Unlocked).content
        .read(noticeLevelProvider.notifier)
        .set(level);
    await app.settle();
    return app;
  }

  Future<void> wait(AppTester app) async {
    await app.tester.pump(NoticeKeeper.pause);
    await app.settle();
  }

  String? openTalk(AppTester app) =>
      (app.phase as Unlocked).content.read(openChatProvider);

  testWidgets('say nothing about the mail by default', (tester) async {
    final app = await open(tester);
    await wait(app);
    expect(app.notices.shown, isEmpty, reason: 'it was there before');
    desk.arrive(lea, _mail('secret'));
    await wait(app);
    expect(app.notices.lines, ['New mail']);
    expect(app.notices.calls, ['loud']);
    final MapEntry(key: id, value: words) = app.notices.shown.entries.single;
    expect(id, matches(RegExp(r'^[0-9a-z]{8,14}$')));
    expect(words.plain, 'New mail');
    desk.arrive(lea, _mail('another'));
    await wait(app);
    expect(app.notices.lines, ['2 new mails']);
    expect(app.notices.shown.keys.single, id);
  });

  testWidgets('say it in German', (tester) async {
    final app = await open(tester, locale: const Locale('de'));
    desk.arrive(lea, _mail('secret'));
    await wait(app);
    expect(app.notices.lines, ['Neue Mail']);
    desk.arrive(lea, _mail('another'));
    await wait(app);
    expect(app.notices.lines, ['2 neue Mails']);
  });

  testWidgets('show a proven sender with the address, and the subject', (
    tester,
  ) async {
    final app = await open(tester, level: NoticeLevel.full);
    desk.arrive(lea, _mail('Hut <b>booked</b>\n\u202E!'));
    desk.arrive(shop, _mail('You won', mark: SenderMark.notConfirmed));
    await wait(app);
    expect(app.notices.lines, [
      '\u2068Lea Lindner\u2069 \u2068lea@example.net\u2069 '
          '| Hut <b>booked</b> !',
      'New mail',
    ]);
    expect(app.notices.shown.values.first.plain, 'New mail');
    // Somebody has looked at it meanwhile.
    shop.mails.first.mark = SenderMark.none;
    desk.tell();
    await app.settle();
    expect(app.notices.lines.last, '\u2068shop@example.com\u2069 | You won');
    shop.mails.first.mark = SenderMark.isFalse;
    desk.tell();
    await app.settle();
    expect(app.notices.shown, hasLength(1));
  });

  testWidgets('go once the mail was read or put away elsewhere', (
    tester,
  ) async {
    final app = await open(tester);
    desk.arrive(lea, _mail('one'));
    desk.arrive(shop, _mail('two'));
    await wait(app);
    expect(app.notices.shown, hasLength(2));
    lea.mails.first.isUnread = false;
    desk.tell();
    await app.settle();
    expect(app.notices.shown, hasLength(1));
    shop.mails = const [];
    desk.tell();
    await app.settle();
    expect(app.notices.shown, isEmpty);
  });

  testWidgets('are not for the open conversation, unless the app is behind', (
    tester,
  ) async {
    final app = await open(tester);
    (app.phase as Unlocked).content
        .read(openChatProvider.notifier)
        .open(lea.id);
    await app.settle();
    desk.arrive(lea, _mail('one'));
    await wait(app);
    expect(app.notices.shown, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    desk.arrive(lea, _mail('two'));
    await wait(app);
    expect(app.notices.lines, ['New mail']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await app.settle();
    expect(app.notices.shown, isEmpty);
  });

  testWidgets('lead to the conversation, also after the lock', (tester) async {
    final app = await open(tester);
    desk.arrive(shop, _mail('one'));
    await wait(app);
    app.notices.click('New mail');
    await app.settle();
    expect(openTalk(app), shop.id);

    desk.arrive(lea, _mail('two'));
    await wait(app);
    final id = app.notices.shown.keys.single;
    await app.lock();
    expect(app.notices.shown, isEmpty);
    app.notices.opened.value = id;
    app.mail = desk = FakeMailDesk(talks: [lea, shop]);
    await app.unlock();
    await app.settle();
    expect(openTalk(app), lea.id);
    await wait(app);
    expect(app.notices.shown, isEmpty, reason: 'nobody is told twice');
  });

  testWidgets('of a conversation that is gone only show the app', (
    tester,
  ) async {
    final app = await open(tester);
    desk.arrive(shop, _mail('one'));
    await wait(app);
    final id = app.notices.shown.keys.single;
    shop.mails = const [];
    desk.tell();
    app.notices.opened.value = id;
    await app.settle();
    expect(openTalk(app), isNull);
    expect(tester.takeException(), isNull);
  });
}
