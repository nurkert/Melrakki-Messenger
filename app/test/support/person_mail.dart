// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_tester.dart';
import 'fake_account.dart';
import 'fake_mail.dart';

const lenaThere = '@signal_lena:example.test';
const lenaHere = '@lena:example.test';
const lenaMail = 'lena@example.net';
const lenaTalk = 'mail:one:1';
final start = DateTime(2026, 1, 8, 12);

ChatBridge throughSignal() => ChatBridge(
  service: 'signal',
  name: 'Signal',
  bot: const Person('@signalbot:example.test', 'Bot'),
);

DateTime at(int minute) => start.add(Duration(minutes: minute));

/// A mail of Lena, or an answer of the user.
FakeMailItem lenaWrote(
  int minute, {
  String? text,
  String subject = 'The hut',
  bool isOwn = false,
  bool isUnread = false,
  SenderMark mark = SenderMark.none,
  FakeMailItem? answers,
}) => FakeMailItem(
  text ?? 'By mail $minute',
  subject: subject,
  time: at(minute),
  isOwn: isOwn,
  isUnread: isUnread,
  mark: mark,
  answers: answers,
);

/// Lena writes on Signal at [chatAt] and by mail at [mailAt], the newest first,
/// and Ben on Matrix. With [onMatrix] she is there too.
Future<AppTester> openPerson(
  WidgetTester tester, {
  bool isJoined = true,
  List<int> chatAt = const [20, 10],
  List<int> mailAt = const [30, 15],
  List<int>? onMatrix,
  List<FakeMailItem>? mails,
  List<Message>? messages,
  List<FakeMailItem> olderMails = const [],
  List<FakeMailTalk> others = const [],
  int? mailPin,
  bool mailIsOld = false,
  int moreChats = 0,
  bool hasTabs = true,
  bool hasGraph = true,
  Size size = desktop,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  void Function(AppTester app)? before,
}) async {
  final app = await AppTester.create(tester);
  app
    ..hasLaneTabs = hasTabs
    ..hasGraph = hasGraph;
  await app.createVault();
  List<Message> said(String way, String sender, List<int> minutes) => [
    for (final minute in minutes)
      message('From $way $minute', sender: sender, time: at(minute)),
  ];
  final signal = messages ?? said('Signal', lenaThere, chatAt);
  final matrix = said('Matrix', lenaHere, onMatrix ?? const []);
  app.account = FakeAccount(
    chats: [
      chat(
        'signal',
        name: 'Lena',
        people: ['Lena'],
        contactId: lenaThere,
        bridge: throughSignal(),
        unread: 2,
        last: signal.firstOrNull,
      ),
      if (onMatrix != null)
        chat(
          'matrix',
          name: 'Lena Brandt',
          people: ['Lena Brandt'],
          contactId: lenaHere,
          last: matrix.firstOrNull,
        ),
      chat(
        'ben',
        name: 'Ben',
        contactId: '@ben:example.test',
        last: message('hello', time: at(5)),
      ),
      for (var i = 0; i < moreChats; i++)
        chat(
          'more$i',
          name: 'More $i',
          last: message('x', time: at(-i)),
        ),
    ],
    messages: {
      'signal': signal,
      'matrix': matrix,
      'ben': [message('hello', time: at(5))],
    },
  );
  final talk = FakeMailTalk(
    lenaTalk,
    lenaMail,
    name: 'Lena Brandt',
    pinOrder: mailPin,
    mails:
        mails ??
        [
          for (final (i, minute) in mailAt.indexed)
            lenaWrote(minute, isUnread: i == 0),
        ],
    older: olderMails,
  );
  app.mail = FakeMailDesk(
    talks: [if (!mailIsOld) talk, ...others],
    now: () => at(60),
  );
  if (mailIsOld) {
    app.mail!
      ..older = [talk]
      ..hasMoreTalks = true;
  }
  if (isJoined) {
    await app.account.joins.join([
      if (onMatrix != null) lenaHere,
      lenaThere,
      mailContact(lenaMail),
    ]);
  }
  before?.call(app);
  await app.start(
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
  );
  await app.unlock();
  await app.settle();
  return app;
}

extension PersonTester on AppTester {
  ProviderContainer get content => (phase as Unlocked).content;

  Future<void> openChat(String id) async {
    content.read(openChatProvider.notifier).open(id);
    await settle();
  }

  Future<void> backToList() async {
    content.read(openChatProvider.notifier).open(null);
    await settle();
  }

  Future<void> menuOf(Finder finder) async {
    await tester.tap(finder, buttons: kSecondaryButton);
    await settle();
  }

  /// What stands in the conversation, the newest first.
  List<String> get shownIds =>
      tester.widget<AppTimelineView>(find.byType(AppTimelineView)).ids;
}
