// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

const _ben = '@ben:example.org';
final _start = DateTime.utc(2026, 12, 24, 12);

/// A keeper, the chats it hears of, and what the system would show.
final class _Desk {
  _Desk(this.time, {NoticeLevel level = NoticeLevel.neutral}) {
    keeper = NoticeKeeper(
      now: () => now,
      show: (notice, alert) {
        shown[notice.key] = notice;
        log.add('${alert.name} ${notice.key} ${notice.count}');
      },
      withdraw: (key) {
        expect(shown.remove(key), isNotNull, reason: 'nothing to withdraw');
        log.add('gone $key');
      },
    )..level = level;
  }

  final FakeAsync time;
  late final NoticeKeeper keeper;
  final shown = <String, Notice>{};
  final log = <String>[];
  final chats = <String, Chat>{};
  final unread = <String, List<Message>>{};
  Duration clockError = Duration.zero;

  DateTime get now => _start.add(time.elapsed + clockError);

  Message message(
    String id, {
    String text = 'secret',
    MessageContent? content,
    Protection protection = Protection.confirmed,
    bool mentionsMe = false,
    Duration age = Duration.zero,
  }) => Message(
    id: id,
    senderId: _ben,
    senderName: 'Ben',
    time: now.subtract(age),
    content: content ?? TextContent(text),
    protection: protection,
    mentionsMe: mentionsMe,
  );

  /// What the account says after something happened in [chat].
  ChatNews about(
    String chat, {
    List<Message>? messages,
    Set<String> arrived = const {},
    ChatNotices? notices,
    bool isEncrypted = true,
    bool hasBridge = false,
    int? count,
  }) {
    final now = unread[chat] = messages ?? unread[chat] ?? [];
    final next = chats[chat] = Chat(
      id: chat,
      name: 'Chat $chat',
      people: const ['Ben'],
      isDirect: true,
      isEncrypted: isEncrypted,
      unread: count ?? now.length,
      mentions: now.where((m) => m.mentionsMe).length,
      notices: notices ?? chats[chat]?.notices ?? ChatNotices.all,
      lastMessage: null,
      bridge: hasBridge
          ? ChatBridge(
              service: 'whatsapp',
              name: 'WhatsApp',
              bot: const Person('@bot:example.test', 'Bot'),
            )
          : null,
    );
    return ChatNews(next, unread: now, arrived: arrived);
  }

  void take(List<ChatNews> news, [Arrival arrival = Arrival.live]) =>
      keeper.take(AccountNews(arrival, chats: news));

  /// New messages on top of those that are unread already.
  void arrive(
    String chat,
    List<Message> messages, {
    Arrival arrival = Arrival.live,
    ChatNotices? notices,
    bool isEncrypted = true,
    int? count,
  }) => take([
    about(
      chat,
      messages: [...messages.reversed, ...?unread[chat]],
      arrived: {for (final message in messages) message.id},
      notices: notices,
      isEncrypted: isEncrypted,
      count: count,
    ),
  ], arrival);

  void read(String chat) => take([about(chat, messages: [])]);

  void wait([Duration duration = NoticeKeeper.pause]) => time.elapse(duration);

  /// What has happened since the last time.
  List<String> get news {
    final result = [...log];
    log.clear();
    return result;
  }
}

ScheduledMessage _scheduled(
  String id, {
  ScheduleState state = ScheduleState.notSent,
  bool isTold = false,
}) => ScheduledMessage(
  id: id,
  chatId: 'a',
  time: _start,
  state: state,
  isFromHere: true,
  isTold: isTold,
);

void main() {
  void check(
    String name,
    void Function(_Desk desk) body, {
    NoticeLevel level = NoticeLevel.neutral,
  }) => test(name, () {
    fakeAsync((time) {
      body(_Desk(time, level: level));
      expect(time.pendingTimers, isEmpty);
    });
  });

  group('chats of a bridge', () {
    const bot = '@bridgebot:example.org';
    const own = '@bridge_9:example.org';
    Message by(_Desk d, String id, String sender) => Message(
      id: id,
      senderId: sender,
      senderName: 'Somebody',
      time: d.now,
      content: TextContent('from $sender'),
      protection: Protection.confirmed,
    );
    void arrive(
      _Desk d,
      String chat,
      List<Message> messages, {
      bool isHidden = true,
      bool isWithBot = false,
    }) => d.take([
      ChatNews(
        Chat(
          id: chat,
          name: 'Ben',
          people: const ['Ben'],
          isDirect: isHidden,
          contactId: isHidden ? _ben : null,
          isEncrypted: true,
          unread: messages.length,
          lastMessage: null,
          isWithBot: isWithBot,
          bridge: ChatBridge(
            service: 'example',
            name: 'Example',
            bot: const Person(bot, 'Bot'),
            hidden: [
              if (isHidden) ...const [Person(bot, 'Bot'), Person(own, 'Anna')],
            ],
            own: {if (isHidden) own},
          ),
        ),
        unread: [...messages.reversed],
        arrived: {for (final message in messages) message.id},
      ),
    ]);

    check('are told of by their people alone, also in the count', (d) {
      arrive(d, 'a', [
        by(d, '1', _ben),
        by(d, '2', own),
        by(d, '3', _ben),
        by(d, '4', bot),
      ]);
      d.wait();
      expect(d.news, ['loud a 2']);
      final notice = d.shown['a']! as ChatNotice;
      expect(notice.message!.id, '3');
      expect(notice.chat!.namesSenderOf(notice.message!), isFalse);
      expect(d.keeper.newestIn('a'), '3');
    }, level: NoticeLevel.full);

    check('say nothing if only the bot has written', (d) {
      arrive(d, 'a', [by(d, '1', bot)]);
      arrive(d, 'b', [by(d, '1', bot)], isWithBot: true, isHidden: false);
      d.wait();
      expect(d.news, isEmpty);
    });

    test('never tell the user what they have written there themself', () {
      // Beside a stranger nobody is hidden, and they know their words anyway.
      final chat = Chat(
        id: 'a',
        name: 'Hiking',
        people: const ['Ben'],
        isDirect: false,
        isEncrypted: true,
        unread: 1,
        lastMessage: null,
        bridge: ChatBridge(
          service: 'example',
          name: 'Example',
          bot: const Person(bot, 'Bot'),
          own: const {own},
        ),
      );
      Message from(String sender) => Message(
        id: '1',
        senderId: sender,
        senderName: 'Somebody',
        time: _start,
        content: const TextContent('Hi'),
        protection: Protection.confirmed,
      );
      expect(chat.tellsOf(from(own)), isFalse);
      expect(chat.tellsOf(from(bot)), isTrue);
      expect(chat.tellsOf(from(_ben)), isTrue);
    });

    check('count without the bot where many share one notice', (d) {
      for (var i = 0; i <= NoticeKeeper.mostChats; i++) {
        arrive(d, '$i', [by(d, '1', _ben), by(d, '2', bot)]);
      }
      d.wait();
      final many = d.shown[ManyNotice.only]! as ManyNotice;
      expect((many.count, many.chats), (6, 6));
    });

    check('tell of everybody where nobody is hidden', (d) {
      arrive(d, 'a', [by(d, '1', _ben), by(d, '2', bot)], isHidden: false);
      d.wait();
      final notice = d.shown['a']! as ChatNotice;
      expect(notice.count, 2);
      expect(notice.chat!.namesSenderOf(notice.message!), isTrue);
      // The notice that is there follows, once the bridge is known.
      d.news.clear();
      arrive(d, 'a', [by(d, '1', _ben), by(d, '2', bot)]);
      d.wait();
      expect((d.shown['a']! as ChatNotice).count, 1);
    }, level: NoticeLevel.full);
  });

  group('scheduled messages that did not go out', () {
    check('are told once, beside the messages', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..keeper.scheduled = [_scheduled('x')]
        ..wait();
      expect(d.news, ['loud +scheduled 1', 'loud a 1']);
      d
        ..keeper.scheduled = [_scheduled('x', isTold: true)]
        ..wait();
      expect(d.news, isEmpty);
      d
        ..keeper.scheduled = [_scheduled('x', isTold: true), _scheduled('y')]
        ..wait();
      expect(d.news, ['quiet +scheduled 2']);
      d.keeper.scheduled = const [];
      expect(d.news, ['gone +scheduled']);
    });

    check('are not told again after a restart', (d) {
      d
        ..keeper.scheduled = [_scheduled('x', isTold: true)]
        ..wait();
      expect(d.news, isEmpty);
    });

    check('are over once the notice is put away', (d) {
      d
        ..keeper.scheduled = [_scheduled('x')]
        ..wait()
        ..keeper.dismissed(ScheduledNotice.only)
        ..keeper.scheduled = [_scheduled('x', isTold: true)]
        ..wait();
      expect(d.news, ['loud +scheduled 1']);
    });

    check('say when all of them only went out too early', (d) {
      bool areEarly() =>
          (d.shown[ScheduledNotice.only]! as ScheduledNotice).areEarly;
      final early = _scheduled('x', state: ScheduleState.sentEarly);
      d
        ..keeper.scheduled = [early]
        ..wait();
      expect(areEarly(), isTrue);
      d
        ..keeper.scheduled = [early, _scheduled('y')]
        ..wait();
      expect(areEarly(), isFalse);
    });

    check('are not told without notices, also not later', (d) {
      d
        ..keeper.scheduled = [_scheduled('x')]
        ..wait()
        ..keeper.level = NoticeLevel.full
        ..wait();
      expect(d.news, isEmpty);
    }, level: NoticeLevel.off);
  });

  group('news', () {
    check('is a message that arrives', (d) {
      d.arrive('a', [d.message('1')]);
      expect(d.news, isEmpty, reason: 'it waits for a moment');
      d.wait();
      expect(d.news, ['loud a 1']);
    });

    check('is not what was there after opening', (d) {
      d
        ..arrive('a', [d.message('1')], arrival: Arrival.first)
        ..wait();
      expect(d.news, isEmpty);
      // And it is not counted later either.
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is only what is recent after a lost connection', (d) {
      d
        ..arrive('a', [
          d.message('old', age: const Duration(minutes: 6)),
        ], arrival: Arrival.late)
        ..arrive('b', [
          d.message('older', age: const Duration(hours: 1)),
          d.message('new', age: const Duration(minutes: 4)),
        ], arrival: Arrival.late)
        ..wait();
      expect(d.news, ['loud b 1']);
    });

    check('is not a history that a bridge brings along', (d) {
      d
        ..arrive('a', [
          for (var i = 2; i < 50; i++) d.message('$i', age: Duration(days: i)),
        ])
        ..wait();
      expect(d.news, isEmpty);
      // A server that was away for some hours delivers late.
      d
        ..arrive('a', [d.message('1', age: const Duration(hours: 3))])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is not a reaction, an edit or an own message', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      // None of them is among the unread messages.
      d
        ..take([
          d.about('a', arrived: {'reaction', 'edit', 'own'}),
        ])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('is not in the chat somebody looks at', (d) {
      d.keeper.watch('a');
      d
        ..arrive('a', [d.message('1')])
        ..arrive('b', [d.message('2')])
        ..wait();
      expect(d.news, ['loud b 1']);
      d.keeper.watch(null);
      d.wait();
      expect(d.news, isEmpty);
      d
        ..arrive('a', [d.message('3')])
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('is what an open chat hides, until that is shown', (d) {
      final hidden = {'1', '3'};
      bool hides(Message message) => hidden.contains(message.id);
      d.keeper.watch('a', hides: hides);
      d
        ..arrive('a', [d.message('1'), d.message('2')])
        ..wait();
      expect(d.news, ['loud a 1']);
      expect(d.keeper.newestIn('a'), '1');
      hidden.remove('1');
      d.keeper.watch('a', hides: hides);
      expect(d.news, ['gone a']);
      // What was seen once is no news when it is hidden afterwards.
      hidden.addAll({'1', '2'});
      d.keeper.watch('a', hides: hides);
      d.wait();
      expect(d.news, isEmpty);
      d
        ..arrive('a', [d.message('3')])
        ..wait();
      expect(d.news, ['quiet a 1']);
    });

    check('is not what only seemed to be hidden when it came', (d) {
      var isHidden = true;
      d.keeper.watch('a', hides: (_) => isHidden);
      d.arrive('a', [d.message('1')]);
      isHidden = false;
      d.wait();
      expect(d.news, isEmpty);
      isHidden = true;
      d.keeper.watch('a', hides: (_) => isHidden);
      d.wait();
      expect(d.news, isEmpty);
    });

    check('is not what the server does not count, as for bots', (d) {
      d
        ..arrive('a', [d.message('1')], count: 0)
        ..wait();
      expect(d.news, isEmpty);
    });
  });

  group('a chat that is', () {
    check('muted says nothing, also afterwards', (d) {
      d
        ..arrive('a', [
          d.message('1', mentionsMe: true),
        ], notices: ChatNotices.none)
        ..wait()
        ..take([d.about('a', notices: ChatNotices.all)])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('muted now loses its notice', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news
        ..about('a', notices: ChatNotices.none);
      d.keeper.chats = [...d.chats.values];
      expect(d.news, ['gone a']);
      d.about('a', notices: ChatNotices.all);
      d.keeper.chats = [...d.chats.values];
      d.wait();
      expect(d.news, isEmpty);
    });

    check('for mentions only tells about those', (d) {
      d
        ..arrive('a', [
          d.message('1'),
          d.message('2', mentionsMe: true),
          d.message('3'),
        ], notices: ChatNotices.mentions)
        ..wait();
      expect(d.news, ['loud a 1']);
    });

    check('for mentions only waits for the key of a message', (d) {
      const locked = UndecryptableContent();
      d
        ..arrive('a', [
          d.message('1', content: locked),
          d.message('2', content: locked),
        ], notices: ChatNotices.mentions)
        ..wait();
      expect(d.news, isEmpty);
      d
        ..take([
          d.about(
            'a',
            messages: [d.message('2'), d.message('1', mentionsMe: true)],
          ),
        ])
        ..wait();
      expect(d.news, ['quiet a 1']);
    });

    check('gone takes its notice along', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      d.keeper.chats = [];
      expect(d.news, ['gone a']);
    });
  });

  group('a notice', () {
    check('stands for all new messages of its chat', (d) {
      d
        ..arrive('a', [d.message('1'), d.message('2')])
        ..arrive('b', [d.message('3')])
        ..arrive('a', [d.message('4')])
        ..wait();
      expect(d.news, ['loud a 3', 'loud b 1']);
      d
        ..arrive('b', [d.message('5')])
        ..wait();
      expect(d.news, ['quiet b 2']);
    });

    check('goes when its chat is read, here or elsewhere', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..read('a');
      expect(d.news, ['loud a 1', 'gone a']);
    });

    check('goes when its chat is opened', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      d.keeper.watch('a');
      expect(d.news, ['loud a 1', 'gone a']);
    });

    check('never comes for what is read or deleted at once', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait(const Duration(milliseconds: 500))
        ..read('a')
        ..wait();
      expect(d.news, isEmpty);
    });

    check('changes without a sound when a message is deleted', (d) {
      final first = d.message('1');
      d
        ..arrive('a', [first, d.message('2')])
        ..wait()
        ..take([
          d.about('a', messages: [first]),
        ]);
      expect(d.news, ['loud a 2', 'update a 1']);
    });

    check('that was put away comes back only with something new', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      d.keeper.dismissed('a');
      d
        ..shown.clear()
        ..take([d.about('a')])
        ..wait();
      expect(d.news, ['loud a 1']);
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['quiet a 1']);
      d.keeper.dismissed('unknown');
      expect(d.news, isEmpty);
    });

    check('of each kind goes on lock and sign-out, for good', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..arrive('b', [d.message('2')]);
      d.keeper.clear();
      d.wait();
      expect(d.news, ['loud a 1', 'gone a']);
      d
        ..take([d.about('a'), d.about('b')])
        ..wait();
      expect(d.news, isEmpty);
    });
  });

  check('nothing comes after the end', (d) {
    d
      ..arrive('a', [d.message('1')])
      ..wait()
      ..arrive('b', [d.message('2')])
      ..news;
    d.keeper.close();
    d
      ..wait()
      ..arrive('a', [d.message('3')])
      ..wait();
    expect(d.news, isEmpty);
  });

  group('many', () {
    check('messages of one chat make a sound now and then', (d) {
      for (var i = 0; i < 12; i++) {
        d
          ..arrive('a', [d.message('$i')])
          ..wait(const Duration(seconds: 2));
      }
      final news = d.news;
      expect(news, hasLength(12));
      expect(news.where((n) => n.startsWith('loud')), hasLength(3));
      expect(news.last, 'quiet a 12');
    });

    check('chats share one notice, and get their own back', (d) {
      for (var i = 0; i < NoticeKeeper.mostChats; i++) {
        d.arrive('$i', [d.message('m$i')]);
      }
      d.wait();
      expect(d.news, hasLength(NoticeKeeper.mostChats));
      d
        ..arrive('x', [d.message('y')])
        ..wait();
      expect(d.shown.keys, [ManyNotice.only]);
      expect(d.news.last, 'loud ${ManyNotice.only} 6');
      expect((d.shown.values.single as ManyNotice).chats, 6);
      d
        ..read('0')
        ..wait();
      expect(d.shown, hasLength(5));
      expect(
        d.news,
        everyElement(anyOf(startsWith('quiet'), startsWith('gone'))),
      );
    });

    check('chats are put away together', (d) {
      for (var i = 0; i < 9; i++) {
        d.arrive('$i', [d.message('m$i')]);
      }
      d
        ..wait()
        ..news;
      d.keeper.dismissed(ManyNotice.only);
      d
        ..take([d.about('1')])
        ..wait();
      expect(d.news, isEmpty);
    });

    check('chats in turn cannot make a noise without an end', (d) {
      for (var i = 0; i < 40; i++) {
        d
          ..arrive('${i % 5}', [d.message('$i')])
          ..wait(const Duration(seconds: 1));
      }
      expect(
        d.news.where((n) => n.startsWith('loud')).length,
        lessThanOrEqualTo(6),
      );
    });

    check('sounds are possible again after the clock was set back', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..clockError = const Duration(days: -30)
        ..arrive('a', [d.message('2')])
        ..wait();
      expect(d.news, ['loud a 1', 'loud a 2']);
    });
  });

  group('content', () {
    check('is not in a neutral notice', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait();
      final notice = d.shown['a']! as ChatNotice;
      expect(notice.chat, isNull);
      expect(notice.message, isNull);
    });

    check('is in a full one, and follows the message', (d) {
      d
        ..arrive('a', [d.message('1'), d.message('2', text: 'before')])
        ..wait();
      var notice = d.shown['a']! as ChatNotice;
      expect(notice.chat!.name, 'Chat a');
      expect(notice.message!.content, const TextContent('before'));
      d
        ..news
        ..take([
          d.about(
            'a',
            messages: [
              d.message('2', text: 'after'),
              d.message('1'),
            ],
          ),
        ]);
      notice = d.shown['a']! as ChatNotice;
      expect(notice.message!.content, const TextContent('after'));
      expect(d.news, ['update a 2']);
      // The same again says nothing.
      d.take([d.about('a')]);
      expect(d.news, isEmpty);
    }, level: NoticeLevel.full);

    check('quotes what a bridge has brought only while it holds', (d) {
      final hello = d.message('1', protection: Protection.bridged);
      ChatNews news({required bool hasBridge}) =>
          d.about('a', messages: [hello], arrived: {'1'}, hasBridge: hasBridge);
      MessageContent? quoted() =>
          (d.shown['a']! as ChatNotice).message?.content;
      d
        ..take([news(hasBridge: true)])
        ..wait();
      expect(quoted(), const TextContent('secret'));
      // The list hears first that it has stopped. The messages are looked at
      // again a moment later.
      d.keeper.chats = [news(hasBridge: false).chat];
      expect(quoted(), isNull);

      // Also if the notice was only about to appear.
      d
        ..read('a')
        ..take([news(hasBridge: true)]);
      d.keeper.chats = [news(hasBridge: false).chat];
      d.wait();
      expect(quoted(), isNull);
    }, level: NoticeLevel.full);

    check('leaves out a text that would need a warning', (d) {
      for (final protection in Protection.values) {
        d
          ..arrive('a', [d.message(protection.name, protection: protection)])
          ..wait();
        expect(
          (d.shown['a']! as ChatNotice).message,
          // No bridge has made this chat.
          protection == Protection.confirmed ? isNotNull : isNull,
          reason: protection.name,
        );
      }
      d
        ..arrive('b', [
          d.message('1', protection: Protection.none),
        ], isEncrypted: false)
        ..arrive('c', [d.message('2', content: const UnsupportedContent())])
        ..wait();
      expect((d.shown['b']! as ChatNotice).message, isNotNull);
      expect((d.shown['c']! as ChatNotice).message, isNull);
    }, level: NoticeLevel.full);

    check('goes at once when the setting changes', (d) {
      d
        ..arrive('a', [d.message('1')])
        ..wait()
        ..news;
      d.keeper.level = NoticeLevel.neutral;
      expect(d.news, ['update a 1']);
      expect((d.shown['a']! as ChatNotice).chat, isNull);
      d.keeper.level = NoticeLevel.off;
      expect(d.news, ['gone a']);
      d
        ..arrive('a', [d.message('2')])
        ..wait();
      d.keeper.level = NoticeLevel.neutral;
      d.wait();
      expect(d.news, isEmpty, reason: 'what came while it was off is old');
    }, level: NoticeLevel.full);
  });

  group('invitations', () {
    Invitation invitation(String chat, {String by = _ben}) => Invitation(
      chatId: chat,
      inviter: Person(by, 'Your bank'),
      name: 'Win money',
      topic: null,
      isDirect: false,
      isEncrypted: true,
    );
    void invite(_Desk d, Set<String> chats, [Arrival arrival = Arrival.live]) {
      d.keeper.take(AccountNews(arrival, invitations: chats));
    }

    check('share one notice until they are answered', (d) {
      d.keeper.invitations = [invitation('old'), invitation('a')];
      invite(d, {'old'}, Arrival.first);
      invite(d, {'a'}, Arrival.late);
      d.wait();
      expect(d.news, ['loud +invitations 1']);
      final many = [for (var i = 0; i < 30; i++) invitation('$i')];
      d.keeper.invitations = [invitation('a'), ...many];
      invite(d, {for (final i in many) i.chatId});
      d.wait();
      expect(d.news, ['quiet +invitations 31']);
      d.keeper.invitations = const [];
      expect(d.news, ['gone +invitations']);
    });

    check('of ignored people are none', (d) {
      invite(d, {'a'});
      d.wait();
      expect(d.news, isEmpty);
    });

    check('name only the ID, and only if that is wanted', (d) {
      d.keeper.invitations = [invitation('a'), invitation('b')];
      invite(d, {'a'});
      d.wait();
      InvitationNotice shown() =>
          d.shown[InvitationNotice.only]! as InvitationNotice;
      expect(shown().inviterId, isNull);
      d.keeper.level = NoticeLevel.full;
      expect(shown().inviterId, _ben);
      invite(d, {'b'});
      d.wait();
      expect(shown().inviterId, isNull);
      d.keeper.dismissed(InvitationNotice.only);
      d
        ..news
        ..wait();
      expect(d.news, isEmpty);
    });
  });

  group('mails', () {
    const lea = 'mail:one:1';
    MailItem mail(
      _Desk d,
      String id, {
      SenderMark mark = SenderMark.none,
      Duration age = Duration.zero,
      String subject = 'secret',
    }) => MailItem(
      id: id,
      laneId: '1',
      subject: subject,
      time: d.now.subtract(age),
      size: 1,
      from: const MailContact('lea@example.net', 'Lea'),
      isOwn: false,
      isUnread: true,
      mark: mark,
    );
    void take(
      _Desk d,
      List<MailItem> unread, {
      Set<String> arrived = const {},
      String talk = lea,
      Arrival arrival = Arrival.live,
    }) => d.keeper.takeMail(
      MailNews(arrival, [MailTalkNews(talk, unread: unread, arrived: arrived)]),
    );

    check('of somebody who is muted tell nobody, and never later', (d) {
      take(d, [mail(d, '1')], arrived: {'1'});
      d.wait();
      d.keeper.mutedMails = {lea};
      expect(d.shown, isEmpty);
      take(d, [mail(d, '2'), mail(d, '1')], arrived: {'2'});
      d.keeper.mutedMails = {};
      d.wait();
      expect(d.news, ['loud $lea 1', 'gone $lea']);
      take(d, [mail(d, '3'), mail(d, '2')], arrived: {'3'});
      d.wait();
      expect(d.news.last, contains('$lea 1'));
    });

    check('of one conversation share a notice, and go when they are read', (d) {
      final one = mail(d, '1');
      take(d, [one], arrived: {'1'});
      d.wait();
      final two = mail(d, '2');
      take(d, [two, one], arrived: {'2'});
      d.wait();
      expect(d.news, ['loud $lea 1', 'quiet $lea 2']);
      expect((d.shown[lea]! as MailNotice).mail, isNull);
      take(d, [two]);
      expect(d.news, ['update $lea 1']);
      take(d, const []);
      expect(d.news, ['gone $lea']);
    });

    check('that are read within the second are never told', (d) {
      take(d, [mail(d, '1')], arrived: {'1'});
      take(d, const []);
      d.wait();
      expect(d.news, isEmpty);
    });

    check('that nobody has delivered just now are none', (d) {
      take(d, [mail(d, '1')]);
      take(d, [mail(d, '2')], arrived: {'2'}, arrival: Arrival.first);
      take(
        d,
        [mail(d, '3', age: const Duration(minutes: 6))],
        arrived: {'3'},
        arrival: Arrival.late,
      );
      take(d, [mail(d, '4', age: const Duration(days: 2))], arrived: {'4'});
      d.wait();
      expect(d.news, isEmpty);
      take(
        d,
        [mail(d, '5', age: const Duration(minutes: 4))],
        arrived: {'5'},
        arrival: Arrival.late,
      );
      d.wait();
      expect(d.news, ['loud $lea 1']);
    });

    check('are no news in the open conversation, nor once it was open', (d) {
      d.keeper.watch(lea);
      final one = mail(d, '1');
      take(d, [one], arrived: {'1'});
      d.wait();
      d.keeper.watch(null);
      take(d, [one]);
      d.wait();
      expect(d.news, isEmpty);
      take(d, [mail(d, '2'), one], arrived: {'2'});
      d.wait();
      expect(d.news, ['loud $lea 1']);
      d.keeper.watch(lea);
      expect(d.news, ['gone $lea']);
    });

    check('show who wrote only if all of them are proven', (d) {
      final open = mail(d, '1', mark: SenderMark.notChecked);
      take(d, [open], arrived: {'1'});
      d.wait();
      expect((d.shown[lea]! as MailNotice).mail, isNull);
      final proven = mail(d, '1');
      take(d, [proven]);
      expect((d.shown[lea]! as MailNotice).mail, proven);
      expect(d.news, ['loud $lea 1', 'update $lea 1']);
      take(
        d,
        [proven, mail(d, '2', mark: SenderMark.notConfirmed)],
        arrived: {'2'},
      );
      d.wait();
      expect((d.shown[lea]! as MailNotice).mail, isNull);
    }, level: NoticeLevel.full);

    check('count with the chats, and go with everything', (d) {
      for (var i = 1; i < NoticeKeeper.mostChats; i++) {
        d.arrive('$i', [d.message('$i')]);
      }
      take(d, [mail(d, '1')], arrived: {'1'});
      d.keeper.chats = [...d.chats.values];
      d.wait();
      expect(d.shown, hasLength(NoticeKeeper.mostChats));
      expect(d.keeper.newestIn(lea), isNull);
      take(d, [mail(d, '2')], arrived: {'2'}, talk: 'mail:one:2');
      d.wait();
      final many = d.shown[ManyNotice.only]! as ManyNotice;
      expect((many.count, many.chats), (6, 6));
      // The system has taken it away itself.
      d.shown.clear();
      d.keeper.dismissed(ManyNotice.only);
      take(d, [mail(d, '1')]);
      d.wait();
      expect(d.shown, isEmpty);
      take(d, [mail(d, '3')], arrived: {'3'});
      d.wait();
      d.keeper.clear();
      expect(d.shown, isEmpty);
    });

    check('say nothing while notices are off, nor afterwards', (d) {
      take(d, [mail(d, '1')], arrived: {'1'});
      d.keeper.level = NoticeLevel.neutral;
      take(d, [mail(d, '1')]);
      d.wait();
      expect(d.news, isEmpty);
    }, level: NoticeLevel.off);
  });
}
