// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The chats of one person as lanes of one conversation.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/services/service_dialog.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _start = DateTime(2026, 1, 8, 12);

String _contact(String service) => '@${service}_lena:example.test';

ChatBridge? _bridge(String service) => service.startsWith('matrix')
    ? null
    : ChatBridge(
        service: service.split('-').first,
        name: switch (service.split('-').first) {
          'whatsapp' => 'WhatsApp',
          'signal' => 'Signal',
          'telegram' => 'Telegram',
          'instagram' => 'Instagram',
          _ => 'Discord',
        },
        bot: Person('@${service}bot:example.test', 'Bot'),
      );

Message _say(
  String service,
  int minute, {
  String? thread,
  bool isMine = false,
}) => Message(
  id: '$service-$minute',
  senderId: isMine ? anna : _contact(service),
  senderName: isMine ? 'Anna' : 'Lena',
  content: TextContent('$service $minute'),
  time: _start.add(Duration(minutes: minute)),
  threadId: thread,
  protection: Protection.confirmed,
  delivery: isMine ? Delivery.sent : null,
);

/// Opens the first of [talks], which are joined in this order. Their messages
/// come with the oldest first.
Future<AppTester> _open(
  WidgetTester tester,
  Map<String, List<Message>> talks, {
  Size size = desktop,
  double textScale = 1,
  Locale locale = const Locale('en'),
  Map<String, int> unread = const {},
  Map<String, ChatBridge> bridges = const {},
  void Function(FakeAccount account)? prepare,
}) async {
  final app = await AppTester.create(tester);
  app.hasLaneTabs = true;
  await app.createVault();
  app.account = FakeAccount(
    chats: [
      for (final MapEntry(key: id, value: talk) in talks.entries)
        chat(
          id,
          name: 'Lena',
          contactId: _contact(id),
          bridge: bridges[id] ?? _bridge(id),
          last: talk.lastOrNull,
          unread: unread[id] ?? 0,
        ),
    ],
    messages: {
      for (final MapEntry(key: id, value: talk) in talks.entries)
        id: [...talk.reversed],
    },
  );
  prepare?.call(app.account);
  await app.account.joins.join([for (final id in talks.keys) _contact(id)]);
  await app.start(size: size, textScale: textScale, locale: locale);
  await app.unlock();
  await app.settle();
  (app.phase as Unlocked).content
      .read(openChatProvider.notifier)
      .open(talks.keys.first);
  await app.settle();
  return app;
}

AppLaneTabs _tabs(WidgetTester tester) =>
    tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
AppTimelineView _list(WidgetTester tester) =>
    tester.widget<AppTimelineView>(find.byType(AppTimelineView));
Finder _tab(String name) => find.descendant(
  of: find.byType(AppLaneTabs),
  matching: find.byWidgetPredicate(
    (w) => w is AppPressable && (w.label ?? '').contains(name),
  ),
);
String? _openId(AppTester app) =>
    (app.phase as Unlocked).content.read(openChatProvider);

void main() {
  testWidgets('another way changes only where the text goes', (tester) async {
    final app = await _open(tester, {
      'whatsapp': [for (var i = 0; i < 60; i += 2) _say('whatsapp', i)],
      'signal': [for (var i = 1; i < 60; i += 2) _say('signal', i)],
    });
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 900));
    await app.settle();
    Map<String, double> places() => {
      for (final view in find.byType(MessageView).evaluate())
        (view.widget as MessageView).row.message.key: tester
            .getTopLeft(find.byWidget(view.widget))
            .dy,
    };
    final before = places();
    expect(before.length, greaterThan(5));
    final ids = _list(tester).ids;
    await tester.tap(_tab('Signal'));
    // In no frame anything jumps.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = places();
      for (final MapEntry(:key, :value) in before.entries) {
        expect(now[key], closeTo(value, 0.5), reason: '$key, frame $i');
      }
    }
    await app.settle();
    expect(_openId(app), 'signal');
    expect(_list(tester).ids, ids);
    // Each way has its own draft.
    final field = find.descendant(
      of: find.byType(AppComposer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'for Signal');
    await app.tap(_tab('WhatsApp'));
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);
    await app.tap(_tab('Signal'));
    expect(tester.widget<EditableText>(field).controller.text, 'for Signal');
  });

  testWidgets('what is new begins with the oldest of all ways, and stays', (
    tester,
  ) async {
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1), _say('whatsapp', 30)],
        'signal': [_say('signal', 10), _say('signal', 20)],
      },
      unread: {'whatsapp': 1, 'signal': 2},
    );
    Finder above(String key) => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is MessageView && w.row.message.key == key,
      ),
      matching: find.text('New messages'),
    );
    expect(above('signal-10'), findsOneWidget);
    expect(find.text('New messages'), findsOneWidget);
    await app.tap(_tab('Signal'));
    expect(above('signal-10'), findsOneWidget);
    expect(find.text('New messages'), findsOneWidget);
    expect(app.account.chats.map((chat) => chat.unread), [0, 0]);
  });

  testWidgets('it waits for all ways before it shows the first', (
    tester,
  ) async {
    final slow = Completer<void>();
    final app = await _open(tester, {
      'whatsapp': [_say('whatsapp', 1)],
      'signal': [_say('signal', 2)],
    }, prepare: (account) => account.opening['signal'] = slow.future);
    expect(find.byType(MessageView), findsNothing);
    slow.complete();
    await app.settle();
    expect(find.byType(MessageView), findsNWidgets(2));
  });

  for (final missing in ['whatsapp', 'signal']) {
    testWidgets('one that does not come, $missing, holds up no other', (
      tester,
    ) async {
      final never = Completer<void>();
      final app = await _open(
        tester,
        {
          'whatsapp': [_say('whatsapp', 1), _say('whatsapp', 30)],
          'signal': [_say('signal', 2), _say('signal', 40)],
        },
        unread: {missing: 2},
        prepare: (account) => account.opening[missing] = never.future,
      );
      final other = missing == 'signal' ? 'whatsapp' : 'signal';
      expect(find.byType(MessageView), findsNothing);
      await tester.pump(AppDurations.moment);
      await app.settle();
      expect(_list(tester).ids, [
        for (final minute in [if (other == 'signal') 40 else 30])
          '$other-$minute',
        other == 'signal' ? 'signal-2' : 'whatsapp-1',
      ]);
      // Its line and its tab are there, and it is said quietly.
      expect(_list(tester).lanes!.columns, [0, 1]);
      expect(_tabs(tester).tabs, hasLength(2));
      final bar = find.byType(AppLaneBar);
      expect(
        tester.widget<AppLaneBar>(bar).title,
        allOf(
          contains('Not here yet'),
          contains(missing == 'signal' ? 'Signal' : 'WhatsApp'),
        ),
      );
      // Nothing turns meanwhile.
      await tester.pump(const Duration(seconds: 5));
      expect(tester.hasRunningAnimations, isFalse);
      // Another way changes nothing about it, and never hides what was there.
      for (final name in ['Signal', 'WhatsApp']) {
        await tester.tap(_tab(name));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(find.byType(MessageView), findsNWidgets(2));
        }
        await app.settle();
        expect(bar, findsOneWidget);
      }
      // A try that does not end either, and then one that does.
      await app.tap(find.text('Try again'));
      expect(find.byType(MessageView), findsNWidgets(2));
      await tester.pump(AppDurations.moment);
      await app.settle();
      expect(bar, findsOneWidget);
      unawaited(app.account.opening.remove(missing));
      await app.tap(find.text('Try again'));
      expect(bar, findsNothing);
      expect(_list(tester).ids, [
        'signal-40', 'whatsapp-30', 'signal-2', 'whatsapp-1', //
      ]);
      // What is new there is seen, although the others were there before.
      expect(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) =>
                w is MessageView &&
                w.row.message.key ==
                    (missing == 'signal' ? 'signal-2' : 'whatsapp-1'),
          ),
          matching: find.text('New messages'),
        ),
        findsOneWidget,
      );
      // The first try ends after all. It is not needed any more.
      never.complete();
      await app.settle();
      expect(_list(tester).ids, hasLength(4));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('nothing moves where somebody reads when one comes late', (
    tester,
  ) async {
    final gate = Completer<void>();
    final app = await _open(
      tester,
      {
        'whatsapp': [for (var i = 0; i < 80; i += 2) _say('whatsapp', i)],
        'signal': [for (var i = 1; i < 80; i += 2) _say('signal', i)],
      },
      size: phone,
      prepare: (account) => account.opening['signal'] = gate.future,
    );
    await tester.pump(AppDurations.moment);
    await app.settle();
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
    await app.settle();
    Map<String, double> places() => {
      for (final view in find.byType(MessageView).evaluate())
        (view.widget as MessageView).row.message.key:
            // Of its words: the row can get a gap above its bubble.
            tester
                .getTopLeft(
                  find
                      .descendant(
                        of: find.byWidget(view.widget),
                        matching: find.byType(AppTextWithCorner),
                      )
                      .first,
                )
                .dy,
    };
    final before = places();
    gate.complete();
    final frames = <Map<String, double>>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      frames.add(places());
    }
    expect(_list(tester).ids, hasLength(80));
    // One close to the middle stays all the time.
    final kept = [
      for (final MapEntry(:key, :value) in before.entries)
        if (frames.every((now) => ((now[key] ?? -99) - value).abs() < 1)) value,
    ];
    expect(kept, isNotEmpty);
    expect(kept.first, inInclusiveRange(200, 650));
  });

  testWidgets('one that cannot be opened holds up no other', (tester) async {
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1)],
        'signal': [_say('signal', 2)],
      },
      prepare: (account) =>
          account.openFailures['whatsapp'] = AccountFailure.unexpected,
    );
    expect(_list(tester).ids, ['signal-2']);
    expect(find.textContaining('Not here yet'), findsOneWidget);
    // Alone it has the same words in the middle.
    await app.tap(_tab('WhatsApp'));
    expect(find.byType(MessageView), findsNothing);
    app.account.openFailures.clear();
    await app.tap(find.text('Try again').first);
    expect(_list(tester).ids, ['whatsapp-1']);
    await app.run(AppAction.showAllLanes);
    expect(_list(tester).ids, ['signal-2', 'whatsapp-1']);
  });

  group('of every way, with its service:', () {
    Future<AppTester> two(WidgetTester tester) => _open(tester, {
      'whatsapp': [_say('whatsapp', 1)],
      'signal': [_say('signal', 2), _say('signal', 3)],
    });

    testWidgets('who is writing', (tester) async {
      final app = await two(tester);
      // The service stands beside the orb.
      Finder bubble(String text) => find.descendant(
        of: find.byType(AppWritingBubble),
        matching: find.textContaining(text),
      );
      final there = app.account.timelines['signal']!;
      final here = app.account.timelines['whatsapp']!;
      there.typing = [Person(_contact('signal'), 'Lena')];
      await app.settle();
      expect(bubble('Signal'), findsOneWidget);
      expect(bubble('WhatsApp'), findsNothing);
      here.typing = [Person(_contact('whatsapp'), 'Lena')];
      await app.settle();
      expect(bubble('WhatsApp'), findsOneWidget);
      there.typing = const [];
      await app.settle();
      expect(bubble('Signal'), findsNothing);
      here.typing = const [];
      await app.settle();
      expect(find.byType(AppWritingBubble).hitTestable(), findsNothing);
    });

    testWidgets('what is pinned', (tester) async {
      final app = await two(tester);
      expect(find.byType(AppCountButton), findsNothing);
      app.account.timelines['signal']!.pins = ['signal-2'];
      await app.settle();
      expect(
        tester.widget<AppCountButton>(find.byType(AppCountButton)).count,
        1,
      );
      app.account.timelines['whatsapp']!.pins = ['whatsapp-1'];
      await app.settle();
      await app.tap(find.byType(AppCountButton));
      Finder inDialog(Finder finder) =>
          find.descendant(of: find.byType(AppDialog), matching: finder);
      expect(inDialog(find.textContaining('WhatsApp')), findsOneWidget);
      expect(inDialog(find.textContaining('Signal')), findsOneWidget);
      expect(inDialog(find.byType(AppPersonRow)), findsNWidgets(2));
      // Each leads to its message, in the way in which it stands.
      await app.tap(inDialog(find.text('signal 2')));
      expect(find.byType(AppDialog), findsNothing);
      expect(_openId(app), 'signal');
      expect(_list(tester).ids, hasLength(3));
    });
  });

  testWidgets('a service that has signed the user out keeps its lane', (
    tester,
  ) async {
    ChatBridge bridge(String id, String name) => ChatBridge(
      id: id,
      account: '17',
      service: id,
      name: name,
      bot: Person('@${id}bot:example.test', 'Bot'),
    );
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1)],
        'signal': [_say('signal', 2)],
      },
      bridges: {
        'whatsapp': bridge('whatsapp', 'WhatsApp'),
        'signal': bridge('signal', 'Signal'),
      },
      prepare: (account) {
        account.services
          ..shown = const [
            ShownService(
              id: 'signal',
              service: 'signal',
              name: 'Signal',
              bot: '@signalbot:example.test',
              canSignIn: true,
              hasAccounts: true,
            ),
          ]
          ..out = {
            'signal': AccountsOut(
              const {'17'},
              isAll: true,
              since: {'17': _start},
            ),
          };
        account.connections.all['signal'] = FakeConnection(
          logins: [login('17', name: 'anna')],
        );
      },
    );
    expect(_list(tester).lanes!.columns, [0, 1]);
    expect(_list(tester).ids, ['signal-2', 'whatsapp-1']);
    final tab = _tabs(tester).tabs.last;
    expect(tab.label, contains('Not connected'));
    expect(tab.name, contains('Not connected'));
    expect(_tabs(tester).tabs.first.label, isNot(contains('Not connected')));
    // The field of the other one says nothing about it.
    expect(find.byType(AppNoticeLine), findsNothing);
    await app.tap(_tab('Signal'));
    await tester.enterText(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.byType(EditableText),
      ),
      'Later',
    );
    await app.settle();
    await app.tap(
      find.descendant(
        of: find.byType(AppNoticeLine),
        matching: find.textContaining('is not connected'),
      ),
    );
    expect(find.byType(ServiceDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.text('Later'),
      ),
      findsOneWidget,
    );
    // Connected again: nothing is left of it.
    app.account.services.out = const {};
    await app.settle();
    expect(_tabs(tester).tabs.last.label, isNot(contains('Not connected')));
  });

  for (final (from, to) in [('whatsapp', 'signal'), ('signal', 'whatsapp')]) {
    testWidgets(
      'the keyboard stays, and each text with its way, from $from',
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      (tester) async {
        final app = await _open(tester, {
          from: [_say(from, 1)],
          to: [_say(to, 2)],
        }, size: phone);
        final field = find.descendant(
          of: find.byType(AppComposer),
          matching: find.byType(EditableText),
        );
        await app.tap(field);
        await tester.enterText(field, 'for $from');
        await app.settle();
        final names = {'whatsapp': 'WhatsApp', 'signal': 'Signal'};
        for (final (way, text) in [(to, ''), (from, 'for $from')]) {
          tester.testTextInput.log.clear();
          await tester.tap(_tab(names[way]!));
          await app.settle();
          expect(tester.testTextInput.isVisible, isTrue);
          // It does not go and come back either.
          final told = [
            for (final call in tester.testTextInput.log) call.method,
          ];
          expect(told, contains('TextInput.show'));
          expect(told, isNot(contains('TextInput.hide')));
          expect(tester.widget<EditableText>(field).controller.text, text);
        }
      },
    );
  }

  testWidgets('whoever looks at the end reads also after a change', (
    tester,
  ) async {
    final app = await _open(tester, {
      'whatsapp': [_say('whatsapp', 1)],
      'signal': [_say('signal', 2)],
    });
    await app.tap(_tab('Signal'));
    app.account.timelines['signal']!.receive(_say('signal', 3));
    app.account.tell('signal', [_say('signal', 3)]);
    await app.settle();
    expect(
      app.account.chats.where((chat) => chat.id == 'signal').single.unread,
      0,
    );
  });

  testWidgets('a way that is loaded less far says so, and loads on', (
    tester,
  ) async {
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1), _say('whatsapp', 100)],
        'signal': [_say('signal', 90)],
      },
      prepare: (account) =>
          account.timelines['signal']!.older = [_say('signal', 50)],
    );
    expect(_list(tester).ids, [
      'whatsapp-100', 'signal-90', 'signal-50', 'whatsapp-1', //
    ]);
    expect(find.textContaining('Older messages on'), findsNothing);
    expect(app.account.timelines['signal']!.state.hasOlder, isFalse);
  });

  testWidgets('a server that always has one more empty page is left alone', (
    tester,
  ) async {
    var pages = 0;
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1), _say('whatsapp', 100)],
        'signal': [_say('signal', 90)],
      },
      prepare: (account) => account.timelines['signal']!.endless = () {
        pages++;
        return const [];
      },
    );
    await app.settle();
    expect(pages, 4);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    expect(pages, 4);
    // Nothing turns or asks for frames any more.
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await app.tap(find.textContaining('Older messages on', findRichText: true));
    await app.settle();
    expect(pages, 8);
  });

  testWidgets('nothing is drawn at rest', (tester) async {
    final app = await _open(tester, {
      'whatsapp': [_say('whatsapp', 1), _say('whatsapp', 3)],
      'signal': [_say('signal', 2)],
    });
    for (final name in ['', 'Signal', 'Signal', 'Signal']) {
      if (name.isNotEmpty) await app.tap(_tab(name));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 10));
      }
      expect(tester.hasRunningAnimations, isFalse);
    }
  });

  testWidgets('threads keep their line, and lanes where a way is alone', (
    tester,
  ) async {
    // Threads rest after three days.
    otherClock = () => _start.add(const Duration(hours: 1));
    addTearDown(() => otherClock = null);
    final app = await _open(tester, {
      'matrix': [
        _say('matrix', 1),
        _say('matrix', 2, thread: 'matrix-1'),
        _say('matrix', 3, thread: 'matrix-1'),
        _say('matrix', 5),
      ],
      'signal': [_say('signal', 4)],
    });
    expect(_list(tester).lanes!.columns, [0, 1]);
    expect(_tabs(tester).tabs.map((tab) => tab.id), ['matrix', 'signal']);
    expect(find.textContaining('Thread: '), findsOneWidget);
    await app.tap(_tab('Matrix'));
    // Its own lanes now, and the way back above them.
    expect(_tabs(tester).tabs.map((tab) => tab.name).first, 'Conversation');
    expect(_tabs(tester).tabs, hasLength(2));
    expect(
      tester.widget<AppWayFoldButton>(find.byType(AppWayFoldButton)).hint,
      contains('Only'),
    );
    await app.run(AppAction.showAllLanes);
    expect(_tabs(tester).tabs.map((tab) => tab.id), ['matrix', 'signal']);
    expect(_list(tester).ids, hasLength(5));
  });

  testWidgets('a thread that is over takes no tab from the ways', (
    tester,
  ) async {
    final app = await _open(tester, {
      'matrix': [
        _say('matrix', 1),
        _say('matrix', 2, thread: 'matrix-1'),
        _say('matrix', 3, thread: 'matrix-1'),
      ],
      'signal': [_say('signal', 4)],
    });
    await app.tap(_tab('Matrix'));
    expect(_tabs(tester).tabs.map((tab) => tab.id), ['matrix', 'signal']);
    await app.tap(_tab('Matrix'));
    expect(_list(tester).ids, hasLength(4));
  });

  testWidgets('where nothing can be written another way can be chosen', (
    tester,
  ) async {
    final app = await _open(
      tester,
      {
        'whatsapp': [_say('whatsapp', 1)],
        'signal': [_say('signal', 2)],
      },
      prepare: (account) =>
          account.timelines['whatsapp']!.rights = const ChatRights(),
    );
    expect(find.byType(AppComposer), findsNothing);
    await app.tap(_tab('Signal'));
    expect(find.byType(AppComposer), findsOneWidget);
  });

  testWidgets('two of one service have numbers, and many share a place', (
    tester,
  ) async {
    await _open(tester, {
      for (final (i, id) in [
        'whatsapp', 'whatsapp-2', 'signal', 'telegram', 'instagram', //
      ].indexed)
        id: [_say(id, i)],
    });
    final names = [
      for (final tab in _tabs(tester).tabs)
        tab.name.replaceAll(RegExp('[\u2068\u2069]'), ''),
    ];
    expect(names, ['WhatsApp 1', 'WhatsApp 2', 'Signal']);
    expect(_tabs(tester).rest!.text, '+2');
    expect(_list(tester).lanes!.columns, [0, 1, 2, 3]);
    // Those at the shared place say which one they are.
    expect(find.byType(AppWayLabel), findsNWidgets(2));
    final title = tester.widget<AppAvatar>(
      find.descendant(
        of: find.byType(AppTitlePill),
        matching: find.byType(AppAvatar),
      ),
    );
    expect(title.service, ServiceLook.whatsapp);
    expect(title.others, hasLength(4));
    // Both accounts of one service are one part of the ring.
    expect(
      tester
          .widget<AppServiceRing>(
            find.descendant(
              of: find.byType(AppTitlePill),
              matching: find.byType(AppServiceRing),
            ),
          )
          .services,
      [
        ServiceLook.whatsapp, ServiceLook.signal, //
        ServiceLook.telegram, ServiceLook.instagram,
      ],
    );
  });

  testWidgets('a screen reader hears through what a message came', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, {
      'whatsapp': [_say('whatsapp', 1)],
      'signal': [_say('signal', 2)],
    });
    expect(
      find.bySemanticsLabel(RegExp('Signal.*signal 2', dotAll: true)),
      findsWidgets,
    );
    expect(
      find.bySemanticsLabel(RegExp('WhatsApp.*whatsapp 1', dotAll: true)),
      findsWidgets,
    );
    semantics.dispose();
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'has room at 360 and 200 %, ${direction.name}',
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      (tester) async {
        final app = await _open(
          tester,
          {
            for (final (i, id) in ['whatsapp', 'signal', 'telegram'].indexed)
              id: [_say(id, i), _say(id, 10 + i, isMine: true)],
          },
          size: const Size(360, 740),
          textScale: 2,
          locale: const Locale('de'),
        );
        if (direction == TextDirection.rtl) {
          await app.showMirrored(
            UncontrolledProviderScope(
              container: (app.phase as Unlocked).content,
              child: ActionScope(
                registry: ActionRegistry(),
                keymap: Keymap.defaults,
                child: const ConversationPage(chatId: 'whatsapp'),
              ),
            ),
          );
        }
        expect(tester.takeException(), isNull);
        await app.tap(_tab('WhatsApp'));
        expect(tester.takeException(), isNull);
        expect(find.byType(AppLaneBar), findsNothing);
        expect(
          tester.widget<AppWayFoldButton>(find.byType(AppWayFoldButton)).only,
          isNotNull,
        );
      },
    );
  }
}
