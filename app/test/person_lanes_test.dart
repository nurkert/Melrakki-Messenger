// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The chats of one person as lanes of one conversation.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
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
          bridge: _bridge(id),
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
    expect(find.text('Only Matrix'), findsOneWidget);
    await app.tap(find.text('Show all'));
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
    expect(
      find.descendant(of: find.byType(AppTitlePill), matching: find.text('+3')),
      findsOneWidget,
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
        expect(find.byType(AppLaneBar), findsOneWidget);
      },
    );
  }
}
