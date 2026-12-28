// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/home/chat_list.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/people/request_rows.dart';
import 'package:app/src/people/requests.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _stranger = '@lena:elsewhere.example';

Invitation _from(
  String chatId, {
  String id = _stranger,
  String name = 'Lena',
  String? group,
}) => Invitation(
  chatId: chatId,
  inviter: Person(id, name),
  name: group,
  topic: null,
  isDirect: group == null,
  isEncrypted: true,
);

/// Requests as rows between the chats.
void main() {
  final now = clockTime();

  Future<AppTester> open(
    WidgetTester tester, {
    List<Invitation> invitations = const [],
    Size size = phone,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    int chats = 6,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat(
          'b',
          name: 'Ben',
          contactId: ben,
          last: message('hello', time: now.subtract(const Duration(hours: 1))),
        ),
        for (var i = 0; i < chats; i++)
          chat(
            'c$i',
            name: 'Chat $i',
            last: message('text', time: now.subtract(Duration(days: i + 1))),
          ),
      ],
    )..directory.entries = Entries(invitations: invitations);
    await app.start(size: size, textScale: textScale, brightness: brightness);
    await app.unlock();
    return app;
  }

  Finder request(String name) => find.widgetWithText(AppRequest, name);
  Finder tile(String name) => find.widgetWithText(AppConversationTile, name);
  Finder answer(String label, {String? of}) => find.descendant(
    of: of == null ? find.byType(AppRequest) : request(of),
    matching: find.byWidgetPredicate(
      (w) => w is AppPressable && w.label == label,
    ),
  );
  AppRequestLook lookOf(WidgetTester tester, String name) =>
      tester.widget<AppRequest>(request(name)).look;
  void arrive(AppTester app, List<Invitation> more) =>
      app.account.directory.entries = Entries(
        invitations: [...app.account.directory.entries.invitations, ...more],
      );

  testApp('stand between the chats and not above them', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    // Seen now, so before the chats of earlier.
    final first = tester.getRect(request('Lena'));
    final second = tester.getRect(tile('Ben'));
    expect(first.bottom, lessThanOrEqualTo(second.top));
    expect(first.left, second.left);
    expect(first.width, second.width);
    // Who it is can be seen without a press, and all of it after one.
    expect(find.textContaining('elsewhere.example'), findsOneWidget);
    await app.tap(find.text('Lena'));
    expect(find.byType(InvitationDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(InvitationDialog),
        matching: find.textContaining(_stranger),
      ),
      findsOneWidget,
    );
    expect(app.account.directory.calls, isEmpty);
    expect(app.account.pictures.calls, isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('keep their place by time, also after a lock', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    final entries = app.account.directory.entries;
    app.account.addChat(
      chat(
        'c3',
        name: 'Chat 3',
        last: message('later', time: DateTime(2100)),
      ),
    );
    await app.settle();
    double top(Finder finder) => tester.getRect(finder).top;
    expect(top(tile('Chat 3')), lessThan(top(request('Lena'))));
    expect(top(request('Lena')), lessThan(top(tile('Ben'))));
    final chats = app.account.chats;
    Arrivals arrivals() =>
        (app.phase as Unlocked).content.read(arrivalsProvider);
    final before = arrivals().times['i']!;
    app.newAccount = () =>
        FakeAccount(chats: chats)..directory.entries = entries;
    await app.lock();
    await app.unlock();
    final after = arrivals();
    expect(after.times['i']!.isAtSameMomentAs(before), isTrue);
    // It has not come now.
    expect(after.arriving, isNull);
  }, platform: TargetPlatform.iOS);

  testApp('only the answers stand out, and words can be read', (tester) async {
    await open(tester, invitations: [_from('i')]);
    final theme = AppTheme.of(tester.element(request('Lena')));
    Color? colorOf(String text) =>
        tester.widget<Text>(find.text(text)).style!.color;
    // Muted by a colour of its own and never by letting something through.
    expect(colorOf('Lena'), theme.colors.textMuted);
    expect(
      colorOf('Somebody new would like to write to you'),
      theme.colors.textMuted,
    );
    expect(
      find.ancestor(
        of: find.text('Lena'),
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
      ),
      findsNothing,
    );
    for (final label in ['Accept', 'Decline']) {
      final size = tester.getSize(answer(label));
      expect(size.shortestSide, greaterThanOrEqualTo(44));
    }
  }, platform: TargetPlatform.iOS);

  testApp('the ring turns once for one that comes', (tester) async {
    final app = await open(tester, invitations: [_from('old', name: 'Old')]);
    expect(lookOf(tester, 'Old'), AppRequestLook.waiting);
    arrive(app, [_from('i')]);
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.arriving);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(AppDurations.turn);
    await tester.pump(AppDurations.turn);
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    // Whoever looks at a chat and comes back sees no second turn.
    await app.tap(tile('Ben'));
    await app.tap(find.byType(BackCorner));
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
  }, platform: TargetPlatform.iOS);

  testApp('one that comes below a finger is not accepted by it', (
    tester,
  ) async {
    final app = await open(tester);
    arrive(app, [_from('i')]);
    await tester.pump();
    await tester.pump();
    await tester.tap(answer('Accept'), warnIfMissed: false);
    await tester.pump();
    expect(app.account.directory.calls, isEmpty);
    await tester.pump(AppDurations.hint);
    await tester.tap(answer('Accept'));
    await tester.pump();
    expect(app.account.directory.calls, ['accept i']);
    await tester.pump(AppDurations.joined);
    await tester.pump();
  }, platform: TargetPlatform.iOS);

  testApp('a stranger with the name of a friend is said to be new', (
    tester,
  ) async {
    await open(
      tester,
      invitations: [
        _from('i', id: '@ben:evil.example', name: 'Ben'),
        _from('j', id: ben, name: 'Ben', group: 'Hut'),
      ],
    );
    Finder says(String text) => find.textContaining(text);
    expect(says('Somebody new would like to write to you'), findsOneWidget);
    expect(says('evil.example'), findsOneWidget);
    expect(
      find.descendant(of: request('Hut'), matching: says('new to you')),
      findsNothing,
    );
  }, platform: TargetPlatform.iOS);

  testApp('several at once do not turn', (tester) async {
    final app = await open(tester);
    arrive(app, [_from('i'), _from('j', name: 'Oskar')]);
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    expect(lookOf(tester, 'Oskar'), AppRequestLook.waiting);
  }, platform: TargetPlatform.iOS);

  testApp('nothing turns with reduced motion', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final app = await open(tester);
    arrive(app, [_from('i')]);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(AppDurations.hint);
    await tester.tap(answer('Accept'));
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.accepted);
    await tester.pump(AppDurations.joined);
    await tester.pump();
    expect(tile('Lena'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('accepting says so only once the server has', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    final server = Completer<void>();
    app.account.directory.delay = server.future;
    await tester.tap(answer('Accept'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    expect(
      find.descendant(of: answer('Accept'), matching: find.byType(AppSpinner)),
      findsOneWidget,
    );
    // Not twice, and not the other way meanwhile.
    await tester.tap(answer('Accept'));
    await tester.tap(answer('Decline'));
    expect(app.account.directory.calls, ['accept i']);
    // It takes long, and that is said.
    expect(find.textContaining('taking its time'), findsNothing);
    await tester.pump(AppDurations.wait);
    expect(find.textContaining('taking its time'), findsOneWidget);
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);

    server.complete();
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.accepted);
    // One row for both, however early the chat is there.
    expect(tile('Lena'), findsNothing);
    expect(answer('Accept'), findsNothing);
    await tester.pump(AppDurations.joined);
    await tester.pump();
    expect(request('Lena'), findsNothing);
    expect(tile('Lena'), findsOneWidget);
    expect(find.byType(ConversationView), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('the chat can be there before the answer is', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    final server = Completer<void>();
    app.account.directory.delay = server.future;
    await tester.tap(answer('Accept'));
    await tester.pump();
    app.account.directory.entries = Entries();
    app.account.addChat(chat('i', name: 'Lena'));
    await tester.pump();
    await tester.pump();
    expect(tile('Lena'), findsNothing);
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    app.account.directory.entries = Entries(invitations: [_from('i')]);
    server.complete();
    await tester.pump();
    await tester.pump();
    expect(lookOf(tester, 'Lena'), AppRequestLook.accepted);
    await tester.pump(AppDurations.joined);
    await tester.pump();
    expect(tile('Lena'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('a chat that is there already is no request as well', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    app.account.addChat(chat('i', name: 'Lena'));
    await app.settle();
    expect(tester.takeException(), isNull);
    expect(tile('Lena'), findsOneWidget);
    expect(request('Lena'), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('a failure never looks like success', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    app.account.directory.failure = AccountFailure.unreachable;
    await app.tap(answer('Accept'));
    expect(lookOf(tester, 'Lena'), AppRequestLook.waiting);
    expect(
      find.descendant(
        of: request('Lena'),
        matching: find.textContaining('does not answer'),
      ),
      findsOneWidget,
    );
    // Once more, and it works.
    await app.tap(answer('Accept'));
    await tester.pump(AppDurations.joined);
    await tester.pump();
    expect(tile('Lena'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('one that is gone meanwhile says why it failed', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    final server = Completer<void>();
    app.account.directory
      ..delay = server.future
      ..failure = AccountFailure.unreachable;
    await tester.tap(answer('Accept'));
    await tester.pump();
    app.account.directory.entries = Entries();
    await tester.pump();
    server.complete();
    await app.settle();
    expect(find.byType(AppRequest), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppToast),
        matching: find.textContaining('does not answer'),
      ),
      findsOneWidget,
    );
  }, platform: TargetPlatform.iOS);

  testApp('a flood is one row, and whom one knows stands by themselves', (
    tester,
  ) async {
    final app = await open(
      tester,
      invitations: [
        for (var i = 0; i < 300; i++) _from('i$i', id: '@s$i:flood.example'),
        _from('friend', id: ben, name: 'Ben', group: 'Hut'),
      ],
    );
    expect(find.byType(AppRequest), findsNWidgets(2));
    expect(request('Hut'), findsOneWidget);
    expect(request('300 requests'), findsOneWidget);
    expect(tile('Chat 0').hitTestable(), findsOneWidget);
    // More of them change the number and nothing else.
    arrive(app, [_from('more')]);
    await app.settle();
    expect(request('301 requests'), findsOneWidget);
    expect(find.byType(AppRequest), findsNWidgets(2));
    await app.tap(find.text('301 requests'));
    expect(find.byType(RequestsDialog), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('three strangers are one row, three people one knows are not', (
    tester,
  ) async {
    final app = await open(
      tester,
      invitations: [
        for (final id in ['i', 'j', 'k']) _from(id, id: '@$id:other.example'),
      ],
    );
    expect(find.byType(AppRequest), findsOneWidget);
    expect(request('3 requests'), findsOneWidget);
    app.account.directory.entries = Entries(
      invitations: [
        for (final id in ['i', 'j', 'k'])
          _from(id, id: ben, name: 'Ben', group: 'Group $id'),
      ],
    );
    await app.settle();
    expect(find.byType(AppRequest), findsNWidgets(3));
  }, platform: TargetPlatform.iOS);

  testApp('a declined one closes its gap', (tester) async {
    final app = await open(tester, invitations: [_from('i')]);
    final below = tester.getRect(tile('Ben')).top;
    final whole = tester.getRect(request('Lena')).top;
    await tester.tap(answer('Decline'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final between = tester.getRect(tile('Ben')).top;
    expect(between, lessThan(below));
    expect(between, greaterThan(whole));
    await app.settle();
    expect(find.byType(AppRequest), findsNothing);
    expect(tester.getRect(tile('Ben')).top, closeTo(whole, 3));
  }, platform: TargetPlatform.iOS);

  testApp('is read aloud with who it is and both answers', (tester) async {
    await open(tester, invitations: [_from('i')]);
    final said = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        node.label,
    ];
    final at = said.indexWhere((s) => s.contains('Lena'));
    expect(at, isNonNegative, reason: '$said');
    expect(said[at], contains('Somebody new would like to write to you'));
    expect(said[at], contains('elsewhere.example'));
    expect(said.sublist(at + 1, at + 3), ['Decline', 'Accept']);
    expect(
      tester.getSemantics(answer('Accept')).getSemanticsData(),
      isSemantics(isButton: true, hasTapAction: true),
    );
  }, platform: TargetPlatform.iOS);

  for (final direction in TextDirection.values) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testApp('fits on 360 with text at $scale, ${direction.name}', (
        tester,
      ) async {
        final app = await open(
          tester,
          size: const Size(360, 780),
          textScale: scale,
          invitations: [
            _from('i', name: 'Maximiliane Oberhuber-Schmidtlein'),
            _from('j', id: '@${'m' * 200}:elsewhere.example', group: 'W ' * 45),
          ],
        );
        if (direction == TextDirection.rtl) {
          final focus = FocusNode();
          addTearDown(focus.dispose);
          await app.showMirrored(
            UncontrolledProviderScope(
              container: (app.phase as Unlocked).content,
              child: ActionScope(
                registry: ActionRegistry(),
                keymap: Keymap.defaults,
                child: ChatList(searchFocus: focus),
              ),
            ),
          );
        }
        expect(tester.takeException(), isNull);
        expect(find.byType(AppRequest), findsNWidgets(2));
        expect(answer('Accept').hitTestable(), findsWidgets);
      }, platform: TargetPlatform.iOS);
    }
  }
}
