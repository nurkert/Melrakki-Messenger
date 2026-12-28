// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The calmer conversation takes nothing from anybody: every fact that a message
// can say has a row in the table "What a message says, and where" of DESIGN.md,
// and every row is shown here.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// The rows of the table.
final List<String> _rows = () {
  final text = File('../DESIGN.md').readAsStringSync();
  final part = text
      .substring(text.indexOf('### What a message says, and where'))
      .split('\n## ')
      .first;
  return [
    for (final line in part.split('\n'))
      if (line.startsWith('| ') && !line.startsWith('| Fact'))
        line.split('|')[1].trim(),
  ];
}();

/// In which row each text of a message belongs. A new text needs one.
const _facts = {
  'clock': 'Time',
  'day': 'Day',
  'silence': 'Silence',
  'newMessages': 'New messages',
  'namesSender': 'Writer',
  'nameInBubble': 'ID of the writer',
  'senderIn': 'Writer',
  'you': 'Writer',
  'messageSpoken': 'Writer',
  'threadStartsHere': 'Beginning and end of a thread',
  'threadEndsHere': 'Beginning and end of a thread',
  'sending': 'Waiting to be sent',
  'attachmentSendingShare': 'Waiting to be sent',
  'readBy': 'Read by',
  'personNames': 'Read by',
  'laneSeenBy': 'Read up to here',
  'sendFailed': 'Not sent, and why',
  'sendProblem': 'Not sent, and why',
  'notReached': 'Not arrived',
  'serviceArrived': 'At the service',
  'reported': 'Not taken by the service',
  'editedMark': 'Edited',
  'editWaits': 'Edit waits',
  'changeProblem': 'A change was refused',
  'contentDeleted': 'Deleted',
  'lockedRun': 'Cannot be read here',
  'lockedBefore': 'Cannot be read here',
  'lockedMore': 'Cannot be read here',
  'personName': 'Cannot be read here',
  'issueNamesMore': 'Cannot be read here',
  'moment': 'Cannot be read here',
  'deleteWaits': 'Deleted',
  'messageUnencrypted':
      'Not encrypted, sender not confirmed, newer version hidden',
  'messageUnconfirmed':
      'Not encrypted, sender not confirmed, newer version hidden',
  'editHidden': 'Not encrypted, sender not confirmed, newer version hidden',
  'attachmentUnencrypted': 'Came without encryption',
  'backupStarts': 'From the backup',
  'messageRestored': 'From the backup',
  'quoted': 'Answered message',
  'author': 'Answered message',
  'quoteSpoken': 'Answered message',
  'linkPreview': 'Link preview',
  'reaction': 'Reactions',
  'reactors': 'Reactions',
  'reactionsMore': 'Reactions',
  'reactionWaits': 'Reaction waits',
};

/// The words themselves, and what can be done.
const _others = {
  'words',
  'album',
  'fileName',
  'fileFacts',
  'attachmentVoice',
  'spokenLength',
  'playUnheard',
  'retry',
  'takeBack',
  'sendSmaller',
  'changeDrop',
  'whyButton',
  'anotherService',
  'messageMenu',
  'playPlay',
  'attachmentOpen',
  'openLinkOf',
  'versionsTitle',
  'laneToFirst',
  'laneMainNext',
  'laneMainPrevious',
  'threadNext',
  'threadPrevious',
  'pollShow',
  'pollShowResult',
};

final _noon = () {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - 1, 12);
}();

Message _say(
  String text, {
  String by = ben,
  int at = 0,
  Protection protection = Protection.confirmed,
  Delivery? delivery,
  MessageContent? content,
  MessageReference? replyTo,
  String? threadId,
  String? id,
  MessageEdit? edit,
  List<Reaction> reactions = const [],
  List<ReadReceipt> readBy = const [],
  List<PendingChange> pending = const [],
  Unreached? unreached,
  ServiceReport? report,
  bool isNameShared = false,
}) => Message(
  id: id ?? text,
  senderId: by,
  senderName: person(by).name,
  isNameShared: isNameShared,
  time: _noon.add(Duration(minutes: at)),
  content: content ?? TextContent(text),
  protection: protection,
  delivery: delivery ?? (by == anna ? Delivery.sent : null),
  replyTo: replyTo,
  threadId: threadId,
  edit: edit,
  reactions: reactions,
  readBy: readBy,
  pending: pending,
  unreached: unreached,
  report: report,
);

void main() {
  test('every text of a message has its row', () {
    final used = {
      for (final file in ['message_view.dart', 'locked_line.dart'])
        for (final match in RegExp(r'\btexts\s*\.(\w+)').allMatches(
          // Without the dialogs below the lines.
          File('lib/src/home/$file').readAsStringSync().split('void show')[0],
        ))
          match[1]!,
    };
    expect(used, isNotEmpty);
    expect(
      used.where(
        (text) =>
            !_facts.containsKey(text) &&
            !_others.contains(text) &&
            !text.startsWith('action'),
      ),
      isEmpty,
      reason: 'say in DESIGN.md where it stands, then add it here',
    );
    expect(_rows, containsAll(_facts.values.toSet()));
  });

  final shown = <String>{};

  /// Shows [talk], the oldest first, and looks for the fact [row].
  void fact(
    String row,
    List<Message> talk,
    void Function(WidgetTester tester) look, {
    bool isDirect = false,
    String? note,
    Future<void> Function(AppTester app)? act,
  }) {
    shown.add(row);
    testWidgets(
      '$row${note == null ? '' : ', $note'}',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        final handle = tester.ensureSemantics();
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = FakeAccount(
          chats: [chat('a', name: 'Lake', isDirect: isDirect, last: talk.last)],
        )..timelines['a'] = FakeTimeline([...talk.reversed]);
        await app.start();
        await app.unlock();
        await app.tap(find.text('Lake'));
        await act?.call(app);
        look(tester);
        expect(tester.takeException(), isNull);
        handle.dispose();
      },
    );
  }

  Finder bubble(String text) =>
      find.byWidgetPredicate((w) => w is AppBubble && w.text == text);
  Finder within(String text, Finder what) =>
      find.descendant(of: bubble(text), matching: what);
  AppBubbleCorner corner(WidgetTester tester, String text) =>
      tester.widget<AppBubble>(bubble(text)).corner;
  String spoken(WidgetTester tester, String text) =>
      tester.widget<AppBubble>(bubble(text)).semanticLabel;
  Finder inNote(String text) => find.descendant(
    of: find.byType(AppMessageNote),
    matching: find.textContaining(text),
  );
  Future<void> openMenu(AppTester app, String text) async {
    await app.tester.tap(
      within(text, find.byType(AppBubbleLook)),
      buttons: kSecondaryButton,
    );
    await app.settle();
  }

  final two = [_say('one'), _say('two', at: 1)];
  fact('Time', two, (tester) {
    expect(within('two', find.text('12:01\u202FPM')), findsOneWidget);
    expect(within('one', find.text('12:00\u202FPM')), findsNothing);
    expect(spoken(tester, 'one'), contains('12:00\u202FPM'));
  });
  fact(
    'Time',
    note: 'by the mouse and in the menu',
    two,
    (tester) => expect(find.text('Yesterday, 12:00\u202FPM'), findsOneWidget),
    act: (app) async {
      final mouse = await app.tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(
        location: app.tester.getCenter(
          within('one', find.byType(AppBubbleLook)),
        ),
      );
      await app.tester.pump();
      expect(within('one', find.text('12:00\u202FPM')), findsOneWidget);
      await mouse.removePointer();
      await app.tester.pump();
      await openMenu(app, 'one');
    },
  );
  fact(
    'Day',
    two,
    (tester) => expect(find.byType(AppDayLabel), findsOneWidget),
  );
  fact('Writer', two, (tester) {
    expect(within('one', find.textContaining('Ben')), findsOneWidget);
    expect(within('two', find.textContaining('Ben')), findsNothing);
    expect(within('one', find.byType(AppAvatar)), findsNothing);
    expect(within('two', find.byType(AppAvatar)), findsOneWidget);
    expect(spoken(tester, 'two'), contains('Ben'));
  });
  fact(
    'Writer',
    note: 'nobody in a chat with one person',
    isDirect: true,
    two,
    (tester) {
      expect(find.byType(AppBubble), findsNWidgets(2));
      expect(within('one', find.textContaining('Ben')), findsNothing);
      expect(within('two', find.byType(AppAvatar)), findsNothing);
    },
  );
  fact(
    'ID of the writer',
    [_say('one', isNameShared: true)],
    (tester) => expect(within('one', find.textContaining(ben)), findsOneWidget),
  );
  fact(
    'Waiting to be sent',
    [
      _say('one', by: anna),
      _say('two', by: anna, at: 1, delivery: Delivery.sending),
      _say('three', by: anna, at: 2),
    ],
    (tester) {
      // Also in the middle of a block.
      expect(corner(tester, 'two').sign, AppBubbleSign.waiting);
      expect(spoken(tester, 'two'), contains('Waiting to be sent'));
      expect(corner(tester, 'one').isEmpty, isTrue);
    },
  );
  fact('Sent', [_say('one', by: anna)], (tester) {
    expect(corner(tester, 'one').sign, AppBubbleSign.sent);
    expect(find.textContaining('12:00\u202FPM · sent'), findsOneWidget);
  }, act: (app) => openMenu(app, 'one'));
  fact(
    'Read by',
    [
      _say('one', by: anna, readBy: [ReadReceipt(person(ben), _noon)]),
    ],
    (tester) => expect(
      within('one', find.bySemanticsLabel(RegExp('Read by .*Ben'))),
      findsOneWidget,
    ),
  );
  fact(
    'Not sent, and why',
    [_say('one', by: anna, delivery: Delivery.failed)],
    (tester) {
      expect(corner(tester, 'one').sign, AppBubbleSign.problem);
      expect(corner(tester, 'one').time, '12:00\u202FPM');
      expect(inNote('Not sent'), findsOneWidget);
      expect(find.text('Send again'), findsOneWidget);
      expect(spoken(tester, 'one'), contains('Not sent'));
    },
  );
  fact('Not arrived', [_say('one', by: anna, unreached: Unreached.everybody)], (
    tester,
  ) {
    // Never a check mark.
    expect(corner(tester, 'one').sign, AppBubbleSign.problem);
    expect(inNote('Nobody else can read this'), findsOneWidget);
  });
  fact(
    'At the service',
    [_say('one', by: anna, report: const ServiceReport(ServiceAnswer.arrived))],
    (tester) {
      expect(corner(tester, 'one').sign, AppBubbleSign.arrived);
      expect(spoken(tester, 'one'), contains('arrived at'));
    },
  );
  fact(
    'Not taken by the service',
    [_say('one', by: anna, report: const ServiceReport(ServiceAnswer.refused))],
    (tester) {
      expect(corner(tester, 'one').sign, AppBubbleSign.problem);
      expect(inNote('Not sent to'), findsOneWidget);
      expect(find.text('Why?'), findsOneWidget);
      expect(spoken(tester, 'one'), contains('Not sent to'));
    },
  );
  fact(
    'Edited',
    [_say('one', edit: MessageEdit(_noon)), _say('two', at: 1)],
    (tester) {
      expect(corner(tester, 'one').time, isNull);
      expect(find.byType(AppDialog), findsOneWidget);
    },
    // Its own press leads to all versions.
    act: (app) => app.tap(within('one', find.text('edited'))),
  );
  const change = PendingChange(
    id: 'c',
    kind: ChangeKind.edit,
    delivery: Delivery.sending,
    text: 'one',
  );
  fact('Edit waits', [
    _say('one', by: anna, edit: MessageEdit(_noon), pending: [change]),
  ], (tester) => expect(corner(tester, 'one').mark, isNot('edited')));
  fact('A change was refused', [
    _say(
      'one',
      by: anna,
      pending: const [
        PendingChange(
          id: 'c',
          kind: ChangeKind.delete,
          delivery: Delivery.failed,
        ),
      ],
    ),
  ], (tester) => expect(find.byType(AppMessageNote), findsOneWidget));
  fact(
    'Deleted',
    [
      _say(
        'gone',
        by: anna,
        content: const RedactedContent(),
        pending: const [
          PendingChange(
            id: 'c',
            kind: ChangeKind.delete,
            delivery: Delivery.sending,
          ),
        ],
      ),
    ],
    (tester) {
      final said = tester.widget<AppBubble>(find.byType(AppBubble));
      expect(said.corner.sign, AppBubbleSign.waiting);
      expect(said.corner.time, 'Being deleted');
    },
  );
  const doubts = 'Not encrypted, sender not confirmed, newer version hidden';
  for (final (name, message, words) in [
    ('open', _say('one', protection: Protection.none), 'Was not encrypted'),
    (
      'a stranger',
      _say('one', protection: Protection.unconfirmed),
      'Sender not confirmed',
    ),
    (
      'hidden',
      _say('one', edit: MessageEdit(_noon, hidesNewer: true)),
      'newer',
    ),
  ]) {
    fact(doubts, note: name, [message, _say('two', at: 1)], (tester) {
      final note = tester.widget<AppMessageNote>(find.byType(AppMessageNote));
      expect(note.warns, isTrue);
      expect(note.text, contains(words));
      expect(spoken(tester, 'one'), contains(note.text));
    });
  }
  Message closed(String id, {String by = ben, bool isBefore = true}) => _say(
    id,
    by: by,
    protection: Protection.unconfirmed,
    content: UndecryptableContent(isBeforeDevice: isBefore),
  );
  fact(
    'Cannot be read here',
    [closed('a'), closed('b', by: anna), closed('c'), _say('one', at: 1)],
    (tester) {
      expect(find.textContaining('3 messages cannot be read'), findsOneWidget);
      expect(find.textContaining('before this device was'), findsOneWidget);
      expect(find.text('What helps'), findsOneWidget);
      expect(find.textContaining('decrypted'), findsNothing);
      expect(bubble('one'), findsOneWidget);
    },
  );
  fact(
    'Cannot be read here',
    note: 'what came since is not hidden among them, and says from whom',
    [
      closed('a'),
      closed('b'),
      closed('c', isBefore: false),
      closed('d', by: anna, isBefore: false),
      _say('one', at: 1),
    ],
    (tester) {
      expect(
        find.textContaining('2 messages cannot be read'),
        findsNWidgets(2),
      );
      expect(find.textContaining('before this device was'), findsOneWidget);
      expect(find.textContaining(RegExp('Ben.*, You · ')), findsOneWidget);
    },
  );
  fact(
    'Cannot be read here',
    note: 'one alone says it itself',
    [closed('a'), _say('one', at: 1)],
    (tester) =>
        expect(find.textContaining('cannot be decrypted here'), findsOneWidget),
  );
  final backup = [
    _say('one'),
    _say('two', at: 1, protection: Protection.restored),
    _say('three', at: 2, protection: Protection.restored),
    _say('four', at: 3),
    _say('five', at: 4, protection: Protection.restored),
  ];
  fact('From the backup', backup, (tester) {
    // Once, however often it changes. One that stands alone among others says it.
    expect(corner(tester, 'five').time, startsWith('from the backup · 12:04'));
    expect(corner(tester, 'three').time, isNull);
    expect(corner(tester, 'four').time, startsWith('12:03'));
    expect(spoken(tester, 'five'), contains('from the backup'));
    expect(find.textContaining('Messages from the backup'), findsOneWidget);
    expect(find.byType(AppMessageNote), findsNothing);
    expect(find.textContaining('from the backup'), findsNWidgets(3));
    final line = tester.getRect(
      find.textContaining('Messages from the backup'),
    );
    expect(line.top, greaterThan(tester.getRect(bubble('one')).top));
    expect(line.bottom, lessThan(tester.getRect(bubble('two')).bottom));
  }, act: (app) => openMenu(app, 'three'));
  fact(
    'From the backup',
    note: 'from the beginning of the chat',
    [_say('one', protection: Protection.restored), _say('two', at: 1)],
    (tester) =>
        expect(find.textContaining('Messages from the backup'), findsOneWidget),
  );
  fact('Answered message', [
    _say(
      'one',
      replyTo: MessageReference(
        'x',
        ReferenceState.found,
        _say('before', by: mira),
      ),
    ),
  ], (tester) => expect(within('one', find.byType(AppQuote)), findsOneWidget));
  Reaction like(String symbol) =>
      Reaction(symbol, [person(mira)], isMine: false);
  fact(
    'Reactions',
    [
      _say('one', reactions: [for (var i = 0; i < 11; i++) like('s$i')]),
    ],
    (tester) {
      expect(find.text('s7'), findsOneWidget);
      expect(find.text('+3'), findsOneWidget);
    },
  );
  fact(
    'Reaction waits',
    [
      _say(
        'one',
        reactions: [
          Reaction('x', [person(anna)], isMine: true),
        ],
        pending: const [
          PendingChange(
            id: 'c',
            kind: ChangeKind.reaction,
            delivery: Delivery.sending,
            text: 'x',
          ),
        ],
      ),
    ],
    (tester) => expect(
      tester
          .widget<AppReactions>(find.byType(AppReactions))
          .reactions
          .single
          .isPending,
      isTrue,
    ),
  );

  // These have tests of their own, by the name of the file.
  const elsewhere = {
    'Silence': 'lane_lines_test.dart',
    'New messages': 'home_test.dart',
    'Thread': 'lane_lines_test.dart',
    'Beginning and end of a thread': 'screen_reader_test.dart',
    'Read up to here': 'single_lanes_test.dart',
    'Came without encryption': 'stickers_test.dart',
    'Link preview': 'link_test.dart',
    'Pinned, scheduled': 'pins_test.dart',
  };
  test('every row of the table is shown', () {
    expect(_rows.toSet(), {...shown, ...elsewhere.keys});
    for (final file in elsewhere.values) {
      expect(File('test/$file').existsSync(), isTrue);
    }
  });
}
