// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Somebody in several ways looks like one chat and behaves like one: whatever
// is done with a message is done at once, and goes to the way of that message.
import 'dart:math';

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/home/message_dialogs.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/media/attachment_dialog.dart';
import 'package:app/src/shared/failure_text.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/calm_ways.dart';
import 'support/fake_account.dart';
import 'support/person_mail.dart';
import 'support/sample_polls.dart';

final _en = AppLocalizationsEn();

/// Without the marks that keep names apart in both directions of writing.
String _plain(String? said) =>
    (said ?? '').replaceAll(RegExp('[\u2066-\u2069]'), '');

Finder _here(String words) => find.descendant(
  of: find.byType(AppTimelineView),
  matching: find.text(words, findRichText: true),
);
Finder _entry(String label) => find.descendant(
  of: find.byType(AppMenuEntries),
  matching: find.text(label),
);
Finder get _words => find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);
String _field(WidgetTester tester) =>
    _plain(tester.widget<AppComposer>(find.byType(AppComposer)).label);

extension on AppTester {
  FakeTimeline way(String id) => account.timelines[id]!;
  String? get open => content.read(openChatProvider);

  /// What was asked of each way, without the loading of messages.
  List<String> asked(String id) => [
    for (final call in way(id).calls)
      if (!call.startsWith(RegExp('load|threads'))) call,
  ];

  Future<void> rightClick(String words) async {
    await tester.tap(_here(words), buttons: kSecondaryButton);
    await settle();
  }

  Future<void> choose(String words, String label) async {
    await rightClick(words);
    await tap(_entry(label));
  }

  Message said(String way, String words) => this
      .way(way)
      .state
      .messages
      .firstWhere(
        (m) =>
            m.content is TextContent &&
            (m.content as TextContent).text == words,
      );
}

const _theirs = 'I bring the soup';
const _mine = 'Yes, gladly';

void main() {
  testWidgets('a menu opens at once, and the field stays where it is', (
    tester,
  ) async {
    final app = await openCalm(tester);
    await app.rightClick(_theirs);
    expect(find.byType(AppMenuEntries), findsOneWidget);
    expect(find.textContaining('WhatsApp'), findsWidgets);
    expect(app.open, 'signal');
    await app.tap(_entry(_en.menuDetails));
    final details = tester.widget<MessageDetailsDialog>(
      find.byType(MessageDetailsDialog),
    );
    expect(details.chatId, 'whatsapp');
    expect(app.open, 'signal');
  });

  testWidgets('by a finger too', (tester) async {
    final app = await openCalm(tester, size: phone);
    await tester.longPress(_here(_theirs));
    await app.settle();
    expect(_entry(_en.actionReply), findsOneWidget);
    expect(app.open, 'signal');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('pin, delete and bring back, report and react go to its way', (
    tester,
  ) async {
    final app = await openCalm(tester);
    final theirs = app.said('whatsapp', _theirs).id;
    final mine = app.said('whatsapp', _mine).id;
    await app.choose(_theirs, _en.menuPin);
    expect(app.asked('whatsapp'), ['pin $theirs']);
    await app.choose(_theirs, _en.menuUnpin);
    expect(app.asked('whatsapp').last, 'unpin $theirs');
    // A heart, by two quick presses of the mouse.
    final at = tester.getCenter(_here(_theirs));
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await app.settle();
    expect(app.asked('whatsapp').last, startsWith('react $theirs'));
    // And taken back at the reaction itself.
    await app.tap(
      find.descendant(
        of: find.byType(AppTimelineView),
        matching: find.byType(AppReactions),
      ),
    );
    expect(app.asked('whatsapp').last, startsWith('takeBackReaction $theirs'));
    // Own ones go at once, and can be brought back.
    await app.choose(_mine, _en.menuDelete);
    expect(_here(_mine), findsNothing);
    await app.run(AppAction.undo);
    expect(_here(_mine), findsOneWidget);
    await app.choose(_mine, _en.menuDelete);
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(app.asked('whatsapp').last, startsWith('delete $mine'));
    await app.choose(_theirs, _en.menuReport);
    expect(find.byType(ReasonDialog), findsOneWidget);
    expect(
      tester.widget<ReasonDialog>(find.byType(ReasonDialog)).chatId,
      'whatsapp',
    );
    expect(app.asked('signal'), isEmpty);
    expect(app.open, 'signal');
  });

  testWidgets('deleted in two ways, one undo brings both back', (tester) async {
    final app = await openCalm(tester);
    await app.choose(_mine, _en.menuDelete);
    await app.choose('My lips are sealed', _en.menuDelete);
    expect(find.text(_en.deleteDone(2)), findsOneWidget);
    await app.run(AppAction.undo);
    expect(_here(_mine), findsOneWidget);
    expect(_here('My lips are sealed'), findsOneWidget);
    expect([...app.asked('whatsapp'), ...app.asked('signal')], isEmpty);
  });

  testWidgets('an answer takes the field along, and no begun text', (
    tester,
  ) async {
    final app = await openCalm(tester);
    await tester.enterText(_words, 'Half a thought');
    final tops = tester.getTopLeft(_here('Do not tell Ben'));
    await app.choose(_theirs, _en.actionReply);
    expect(app.open, 'whatsapp');
    expect(_field(tester), 'Message on WhatsApp');
    expect(tester.widget<EditableText>(_words).controller.text, '');
    // It waits where it was begun, and that is said.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is AppToast &&
            _plain(w.text) ==
                'Your message on Signal waits. '
                    'You are writing a message on WhatsApp now.',
      ),
      findsOneWidget,
    );
    final drafts = app.content.read(draftsProvider);
    expect(drafts.of('signal'), 'Half a thought');
    expect(drafts.targetOf('whatsapp')?.use, DraftUse.reply);
    expect(tester.getTopLeft(_here('Do not tell Ben')).dx, tops.dx);
    await tester.enterText(_words, 'Gladly');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    final sent = app.said('whatsapp', 'Gladly');
    expect(sent.replyTo?.id, app.said('whatsapp', _theirs).id);
    expect(app.asked('signal'), isEmpty);
    // Back there, all of it is there.
    await app.choose('Do not tell Ben', _en.actionReply);
    expect(app.open, 'signal');
    expect(
      tester.widget<EditableText>(_words).controller.text,
      'Half a thought',
    );
    expect(drafts.targetOf('signal')?.use, DraftUse.reply);
  });

  testWidgets('a pull with the finger answers too', (tester) async {
    final app = await openCalm(tester, size: phone);
    await tester.drag(_here(_theirs), const Offset(140, 0));
    await app.settle();
    expect(app.open, 'whatsapp');
    expect(
      app.content.read(draftsProvider).targetOf('whatsapp')?.messageId,
      app.said('whatsapp', _theirs).id,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('an own message is changed where it is', (tester) async {
    final app = await openCalm(tester);
    await app.choose(_mine, _en.menuEditMessage);
    expect(app.open, 'whatsapp');
    expect(tester.widget<EditableText>(_words).controller.text, _mine);
    await tester.enterText(_words, 'Yes, of course');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(app.asked('whatsapp').last, startsWith('edit '));
    expect(app.asked('signal'), isEmpty);
  });

  testWidgets('what its service cannot do is not offered, only there', (
    tester,
  ) async {
    final app = await openCalm(tester);
    app.way('whatsapp').abilities = const ChatAbilities(
      source: AbilitySource.bridge,
      service: 'WhatsApp',
      reaction: Support.refused,
      edit: Support.refused,
    );
    await app.settle();
    await app.rightClick(_mine);
    expect(_entry(_en.menuEditMessage), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await app.rightClick('My lips are sealed');
    expect(_entry(_en.menuEditMessage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    // One that has ended can be read, and nothing more.
    app.way('whatsapp').isMember = false;
    await app.settle();
    await app.rightClick(_theirs);
    expect(_entry(_en.actionReply), findsNothing);
    expect(_entry(_en.menuReport), findsNothing);
    expect(_entry(_en.copyText), findsOneWidget);
  });

  testWidgets('what was not sent is sent again there', (tester) async {
    final app = await openCalm(tester);
    final failed = message(
      'Lost on the way',
      sender: anna,
      name: 'Anna',
      time: at(62),
      delivery: Delivery.failed,
    );
    app.way('whatsapp').receive(failed);
    await app.settle();
    await app.choose('Lost on the way', _en.retry);
    expect(app.asked('whatsapp'), ['retry ${failed.id}']);
    app
        .way('whatsapp')
        .receive(
          message(
            'And this',
            sender: anna,
            name: 'Anna',
            time: at(63),
            delivery: Delivery.failed,
          ),
        );
    await app.settle();
    await app.run(AppAction.retryFailed);
    expect(app.asked('whatsapp').last, startsWith('retry'));
    expect(app.asked('signal'), isEmpty);
    // What the server says about it is said here.
    app.way('whatsapp').failure = AccountFailure.offline;
    await app.choose(_theirs, _en.menuPin);
    expect(find.text(_en.failure(AccountFailure.offline)), findsOneWidget);
  });

  testWidgets('a poll of another way is voted on with a press', (tester) async {
    final app = await openCalm(tester);
    final poll = message(
      '',
      sender: calmContact('whatsapp'),
      name: 'Lena',
      time: at(65),
      content: samplePoll('Soup or bread?', [
        'Soup',
        'Bread',
      ]).counted(const []),
    );
    app.way('whatsapp').receive(poll);
    await app.settle();
    await app.tap(find.text('Bread'));
    expect(app.asked('whatsapp'), ['vote ${poll.id} b']);
    // By the keyboard as well.
    await app.run(AppAction.previousMessage);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await app.settle();
    expect(app.asked('whatsapp').last, 'vote ${poll.id} a');
    expect(app.asked('signal'), isEmpty);
    expect(app.open, 'signal');
  });

  testWidgets('pictures and files open where they stand', (tester) async {
    final app = await openCalm(tester, hasMedia: true);
    await app.tap(find.textContaining('packing-list', findRichText: true));
    final dialog = tester.widget<AttachmentDialog>(
      find.byType(AttachmentDialog),
    );
    expect(dialog.chatId, 'telegram');
    expect(app.open, 'signal');
  });

  testWidgets('the keyboard goes through all of them as in one chat', (
    tester,
  ) async {
    final app = await openCalm(tester);
    final theirs = app.said('whatsapp', _theirs).id;
    // The newest two: Signal, then WhatsApp.
    await app.run(AppAction.previousMessage);
    await app.run(AppAction.previousMessage);
    await app.run(AppAction.pinMessage);
    expect(app.asked('whatsapp'), ['pin $theirs']);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(_entry(_en.actionReply), findsOneWidget);
    expect(app.open, 'signal');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await app.run(AppAction.reply);
    expect(app.open, 'whatsapp');
    expect(app.asked('signal'), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a quote leads to its message, and the field stays', (
    tester,
  ) async {
    final app = await openCalm(tester, more: 20);
    app
        .way('whatsapp')
        .receive(
          message(
            'That one',
            sender: calmContact('whatsapp'),
            name: 'Lena',
            time: at(66),
            replyTo: MessageReference(
              app.said('whatsapp', 'Earlier 4').id,
              ReferenceState.notLoaded,
            ),
          ),
        );
    await app.settle();
    await app.choose('That one', _en.copyText);
    await app.tap(find.byType(AppQuote).last);
    expect(_here('Earlier 4').hitTestable(), findsOneWidget);
    expect(app.open, 'signal');
  });

  testWidgets('what is seen of another way counts as read there', (
    tester,
  ) async {
    final app = await openCalm(tester);
    final came = message(
      'Are you there?',
      sender: calmContact('whatsapp'),
      name: 'Lena',
      time: at(67),
    );
    app.way('whatsapp').receive(came);
    app.account.chats = [
      for (final one in app.account.chats)
        one.id == 'whatsapp'
            ? chat(
                one.id,
                name: 'Lena',
                people: ['Lena'],
                contactId: one.contactId,
                bridge: one.bridge,
                unread: 1,
                last: came,
              )
            : one,
    ];
    await app.settle();
    expect(
      app.account.calls,
      contains(startsWith('markRead whatsapp ${came.id}')),
    );
  });

  for (final seed in [1, 2, 3]) {
    testWidgets('whatever is pressed acts on that message and its way: $seed', (
      tester,
    ) async {
      final random = Random(seed);
      // All of them are in sight.
      final app = await openCalm(tester, size: const Size(1280, 1200));
      if (seed.isEven) await app.run(AppAction.toggleGraph);
      final texts = {
        for (final id in ['whatsapp', 'signal'])
          id: [
            for (final m in app.way(id).state.messages)
              if (m.content case TextContent(:final text)) text,
          ],
      };
      // What was written and waits in each.
      final begun = {'whatsapp': '', 'signal': ''};
      for (var step = 0; step < 40; step++) {
        final way = random.nextBool() ? 'whatsapp' : 'signal';
        final other = way == 'signal' ? 'whatsapp' : 'signal';
        final words = texts[way]![random.nextInt(texts[way]!.length)];
        final reason = 'seed $seed, step $step: "$words" on $way';
        final there = app.asked(other).length;
        final here = app.asked(way).length;
        final openBefore = app.open!;
        switch (random.nextInt(5)) {
          case 0:
            final view = app.content.read(timelineProvider(way));
            final isPinned = view.isPinned(app.said(way, words));
            await app.choose(words, isPinned ? _en.menuUnpin : _en.menuPin);
            expect(
              app.asked(way).last,
              '${isPinned ? 'unpin' : 'pin'} ${app.said(way, words).id}',
              reason: reason,
            );
            expect(app.open, openBefore, reason: reason);
          case 1:
            await app.choose(words, _en.actionReply);
            expect(app.open, way, reason: reason);
            expect(
              app.content.read(draftsProvider).targetOf(way)?.messageId,
              app.said(way, words).id,
              reason: reason,
            );
            expect(app.asked(way), hasLength(here), reason: reason);
          case 2:
            await app.choose(words, _en.menuDetails);
            final dialog = tester.widget<MessageDetailsDialog>(
              find.byType(MessageDetailsDialog),
            );
            expect(
              (dialog.chatId, dialog.messageKey),
              (way, app.said(way, words).key),
              reason: reason,
            );
            Navigator.of(tester.element(find.byType(MessageDetailsDialog)))
                .pop();
            await app.settle();
          case 3:
            final at = tester.getCenter(_here(words));
            for (var i = 0; i < 2; i++) {
              await tester.tapAt(at, kind: PointerDeviceKind.mouse);
              await tester.pump(const Duration(milliseconds: 50));
            }
            await app.settle();
            expect(
              app.asked(way).last,
              contains(app.said(way, words).id),
              reason: reason,
            );
          default:
            begun[app.open!] = 'text $step';
            await tester.enterText(_words, 'text $step');
            await app.settle();
        }
        expect(app.asked(other), hasLength(there), reason: reason);
        // No text goes along with the field, and none is lost.
        expect(
          tester.widget<EditableText>(_words).controller.text,
          begun[app.open],
          reason: reason,
        );
        expect(
          _field(tester),
          'Message on ${app.open == 'signal' ? 'Signal' : 'WhatsApp'}',
          reason: reason,
        );
        expect(find.byType(MessageView), findsNWidgets(9), reason: reason);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
