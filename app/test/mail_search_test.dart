// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails in the search: above the list, in a conversation, in a folder, and at
// the provider.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_folders_dialog.dart';
import 'package:app/src/mail/mail_hit.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/search/chat_finder.dart';
import 'package:app/src/search/search_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

const _teaTalk = 'mail:one:2';

final _listField = find.descendant(
  of: find.byType(AppSearchField),
  matching: find.byType(EditableText),
);
final _findField = find.descendant(
  of: find.byType(AppFindBar),
  matching: find.byType(EditableText),
);

/// What is marked below [within].
List<String> _marked(WidgetTester tester, Finder within) {
  final found = <String>[];
  for (final element
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate()) {
    (element.widget as RichText).text.visitChildren((span) {
      if (span is TextSpan &&
          span.text != null &&
          span.style?.backgroundColor == AppColors.light.mark) {
        found.add(span.text!);
      }
      return true;
    });
  }
  return found;
}

FakeMailTalk _tea({List<FakeMailItem>? mails, List<FakeMailItem>? older}) =>
    FakeMailTalk(
      _teaTalk,
      'news@lantern.example',
      name: 'Lantern Tea',
      mails:
          mails ??
          [
            FakeMailItem('Nothing here', subject: 'Spring', time: at(50)),
            FakeMailItem(
              'A ladder of teas, and more',
              subject: 'Winter',
              time: at(25),
            ),
          ],
      older: older ?? const [],
    );

Future<AppTester> _open(
  WidgetTester tester, {
  Size size = desktop,
  List<FakeMailItem>? mails,
  List<FakeMailTalk>? others,
  void Function(AppTester app)? before,
}) => openPerson(
  tester,
  size: size,
  mails:
      mails ??
      [
        lenaWrote(30, text: 'The ladder is in the shed'),
        lenaWrote(15, text: 'Something else'),
      ],
  others: others ?? [_tea()],
  before: (app) {
    app.account.search.hits = [
      for (final (minute, text) in [
        (40, 'I need a ladder'),
        (20, 'which ladder?'),
      ])
        hit(text, chatId: 'signal', time: at(minute)),
    ];
    before?.call(app);
  },
);

void main() {
  Future<void> search(AppTester app, String text) async {
    await app.tester.enterText(_listField, text);
    await app.settle();
  }

  testWidgets('messages and mails are one list by their time', (tester) async {
    final app = await _open(tester);
    await search(app, 'ladder');
    expect(find.text('Messages and mails'), findsOneWidget);
    final hits = find.byType(AppSearchHit);
    expect(
      [
        for (final hit in tester.widgetList<AppSearchHit>(hits))
          [?hit.title, hit.text].join(': '),
      ],
      [
        'I need a ladder',
        'The hut: The ladder is in the shed',
        'Winter: A ladder of teas, and more',
        'which ladder?',
      ],
    );
    expect(_marked(tester, hits), List.filled(4, 'ladder'));
    // Whoever has chats as well is called the same here as in the list.
    final ofLena = tester.widget<AppSearchHit>(hits.at(1));
    expect(ofLena.name, 'Lena Brandt');
    expect(ofLena.address, contains(lenaMail));
    expect(ofLena.label, contains('Mail'));
  });

  testWidgets('a press goes to the mail in its conversation', (tester) async {
    final app = await _open(
      tester,
      others: [
        _tea(
          mails: [
            for (var i = 0; i < 40; i++)
              FakeMailItem(
                i == 31 ? 'the ladder' : 'some tea $i',
                subject: 'Tea $i',
                time: at(-i),
              ),
          ],
        ),
      ],
    );
    await search(app, 'ladder');
    await app.tap(find.byType(MailHitTile).last);
    await app.settle();
    expect(app.content.read(openChatProvider), _teaTalk);
    expect(find.textContaining('the ladder', findRichText: true), findsWidgets);
    expect(
      find
          .descendant(
            of: find.byType(AppTimelineView),
            matching: find.textContaining('the ladder', findRichText: true),
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(app.content.read(chatSearchProvider), 'ladder');
  });

  testWidgets('also to that of a person, between the messages', (tester) async {
    final app = await _open(
      tester,
      mails: [
        for (var i = 0; i < 40; i++)
          lenaWrote(-i, text: i == 33 ? 'the ladder' : 'mail number $i'),
      ],
      others: [],
    );
    await search(app, 'ladder');
    await app.tap(find.byType(MailHitTile).first);
    await app.settle();
    expect(app.content.read(openChatProvider), 'signal');
    expect(app.content.read(mailWayProvider), lenaTalk);
    expect(
      find
          .descendant(
            of: find.byType(MailItemView),
            matching: find.textContaining('the ladder', findRichText: true),
          )
          .hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('false mails are not among what was found', (tester) async {
    final app = await _open(
      tester,
      others: [
        _tea(
          mails: [
            FakeMailItem(
              'a ladder for your bank',
              time: at(50),
              mark: SenderMark.isFalse,
            ),
          ],
        ),
      ],
    );
    await search(app, 'bank');
    expect(find.byType(MailHitTile), findsNothing);
    expect(find.text('Nothing on this device matches.'), findsOneWidget);
  });

  testWidgets('a page that ends holds back what is older of the other kind', (
    tester,
  ) async {
    final app = await _open(
      tester,
      others: [
        _tea(
          mails: [
            for (var i = 0; i < 70; i++)
              FakeMailItem('ladder $i', subject: 'T$i', time: at(-i)),
          ],
        ),
      ],
      before: (app) => app.account.search.hits = [
        hit('the oldest ladder', chatId: 'signal', time: at(-1000)),
      ],
    );
    await search(app, 'ladder');
    // Also not further down, where the list has not built it yet.
    expect(
      app.content.read(searchResultsProvider).hits,
      everyElement(isA<MailResult>()),
    );
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(AppCoveredList), const Offset(0, -900));
      await app.settle();
    }
    final last = tester
        .widgetList<AppSearchHit>(find.byType(AppSearchHit))
        .last;
    expect(last.text, 'the oldest ladder');
  });

  testWidgets('a search in mails that fails leaves the messages', (
    tester,
  ) async {
    final app = await _open(tester);
    app.mail!.search.failure = MailFailure.unexpected;
    await search(app, 'ladder');
    expect(find.byType(AppSearchHit), findsNWidgets(2));
    expect(
      find.textContaining('search in mails does not work'),
      findsOneWidget,
    );
    app.mail!.search
      ..failure = null
      ..status = const SearchStatus(SearchReadiness.preparing);
    await search(app, 'ladde');
    expect(find.byType(AppSearchHit), findsNWidgets(4));
    expect(find.textContaining('still being prepared'), findsOneWidget);
  });

  group('at the provider', () {
    final ask = find.text('Search older mails at the provider');

    testWidgets('nothing is asked before a press, and nothing stays', (
      tester,
    ) async {
      final app = await _open(
        tester,
        before: (app) => app.mail!.search.atServers = {
          'one': [
            FakeMailItem(
              'A ladder from long ago',
              subject: 'Old times',
              time: at(-90000),
              from: const MailContact('kim@b.example', 'Kim'),
            ),
          ],
        },
      );
      await search(app, 'ladder');
      expect(app.mail!.said.where((one) => one.startsWith('ask')), isEmpty);
      await tester.ensureVisible(ask);
      expect(find.text('It learns what you are looking for.'), findsOneWidget);
      await app.tap(ask);
      await app.settle();
      expect(app.mail!.said, contains('ask one for ladder'));
      expect(find.textContaining('nothing of them is stored'), findsOneWidget);
      await app.tap(find.textContaining('Kim'));
      await app.until(
        () => find
            .textContaining('A ladder from long ago', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      expect(app.mail!.said, contains('source at the server'));
    });

    testWidgets('without older mails nothing is offered', (tester) async {
      final app = await _open(tester);
      await search(app, 'ladder');
      expect(ask, findsNothing);
    });

    testWidgets('one that fails says so, and can be asked again', (
      tester,
    ) async {
      final app = await _open(
        tester,
        before: (app) => app.mail!.search
          ..atServers = {'one': []}
          ..serverFailures['one'] = MailFailure.noConnection,
      );
      await search(app, 'ladder');
      await tester.ensureVisible(ask);
      await app.tap(ask);
      await app.settle();
      app.mail!.search.serverFailures.clear();
      await app.tap(find.text('Try again'));
      await app.settle();
      expect(find.text('The provider found no older mail.'), findsOneWidget);
    });
  });

  group('in a conversation', () {
    FinderView finder(AppTester app) => app.content.read(chatFinderProvider)!;

    Future<void> findIn(AppTester app, String chatId, String text) async {
      await app.openChat(chatId);
      app.content.read(chatFinderProvider.notifier).open(chatId);
      await app.settle();
      await app.tester.enterText(_findField, text);
      await app.settle();
    }

    testWidgets('of somebody with chats it goes through the mails too', (
      tester,
    ) async {
      final messages = [
        message('I need a ladder', sender: lenaThere, time: at(40)),
        message('which ladder?', sender: lenaThere, time: at(20)),
      ];
      final app = await openPerson(
        tester,
        messages: messages,
        mails: [
          lenaWrote(30, text: 'The ladder is in the shed'),
          lenaWrote(15, text: 'Something else'),
        ],
        before: (app) => app.account.search.hits = [
          for (final one in messages)
            hit(
              (one.content as TextContent).text,
              chatId: 'signal',
              messageId: one.id,
              time: one.time,
            ),
        ],
      );
      await findIn(app, 'signal', 'ladder');
      expect(
        [for (final one in finder(app).hits) one.wayId],
        ['signal', lenaTalk, 'signal'],
      );
      // The mails stay, whatever is being searched.
      expect(find.byType(MailItemView), findsNWidgets(2));
      expect(find.text('1 of 3'), findsOneWidget);
      app.content.read(chatFinderProvider.notifier).older();
      await app.until(
        () => _marked(tester, find.byType(MailItemView)).isNotEmpty,
      );
      expect(_marked(tester, find.byType(MailItemView)), ['ladder']);
      final rings = tester
          .widgetList<AppMailCard>(find.byType(AppMailCard))
          .map((card) => card.isCurrentHit);
      expect(rings.where((one) => one), hasLength(1));
      // The same mail, with another word of it.
      await tester.enterText(_findField, 'shed');
      await app.settle();
      expect(_marked(tester, find.byType(MailItemView)), ['shed']);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(find.byType(AppFindBar), findsNothing);
      expect(_marked(tester, find.byType(MailItemView)), isEmpty);
    });

    testWidgets('by mail it goes from hit to hit, into a long mail', (
      tester,
    ) async {
      final app = await _open(
        tester,
        others: [
          _tea(
            mails: [
              FakeMailItem('a ladder', subject: 'New', time: at(9)),
              FakeMailItem(
                '${[for (var i = 0; i < 60; i++) 'Line $i of a long letter.'].join('\n\n')}'
                '\n\nAt last the ladder.\n\nAnd an end.',
                subject: 'Long',
                time: at(3),
              ),
              // Enough that nobody is near the oldest one, where more come by
              // themselves.
              for (var i = 0; i < 40; i++)
                FakeMailItem('some tea $i', subject: 'T$i', time: at(-i)),
            ],
            older: [
              FakeMailItem('an old ladder', subject: 'Old', time: at(-99)),
            ],
          ),
        ],
      );
      await findIn(app, _teaTalk, 'ladder');
      expect(find.text('1 of 2'), findsOneWidget);
      // How far it went stands there once there is no older one.
      expect(find.text('Load older'), findsNothing);
      app.content.read(chatFinderProvider.notifier).older();
      await app.until(
        () => find
            .textContaining('At last the ladder.', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find
            .textContaining('At last the ladder.', findRichText: true)
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        find.textContaining('Line 3 of', findRichText: true),
        findsNothing,
      );
      await app.tap(find.text('Load older'));
      await app.settle();
      expect(finder(app).hits, hasLength(3));
      expect(find.text('2 of 3'), findsOneWidget);
    });

    testWidgets('a key opens it, and the menu of the title', (tester) async {
      final app = await _open(tester);
      await app.openChat(_teaTalk);
      await app.tap(find.byType(AppTitlePill));
      await app.tap(find.text('Search this chat'));
      await app.settle();
      expect(find.byType(AppFindBar), findsOneWidget);
      expect(finder(app).chatId, _teaTalk);
      await app.openChat('ben');
      expect(app.content.read(chatFinderProvider), isNull);
    });
  });

  testWidgets('a folder finds its own mails', (tester) async {
    final app = await _open(
      tester,
      before: (app) => app.mail!.folderList = [
        FakeMailFolder(
          MailFolderKind.spam,
          mails: [
            FakeMailItem(
              'win a ladder',
              subject: 'You won',
              time: at(5),
              from: const MailContact('x@y.example', 'Prize'),
            ),
            FakeMailItem(
              'cheap pills',
              subject: 'Offer',
              time: at(4),
              from: const MailContact('z@y.example', 'Shop'),
            ),
          ],
        ),
      ],
    );
    await search(app, 'pills');
    expect(find.byType(MailHitTile), findsNothing);
    await search(app, '');
    unawaited(openMailFolders(tester.element(find.byType(AppSplit))));
    await app.settle();
    await app.tap(find.text('Spam'));
    await app.settle();
    final field = find.descendant(
      of: find.byType(AppDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'pills');
    await app.settle();
    expect(find.textContaining('Prize'), findsNothing);
    final hits = find.descendant(
      of: find.byType(AppDialog),
      matching: find.byType(AppSearchHit),
    );
    expect(tester.widget<AppSearchHit>(hits).address, contains('z@y.example'));
    expect(
      find.text('Only mails on this device were searched.'),
      findsOneWidget,
    );
    await tester.enterText(field, 'nowhere');
    await app.settle();
    expect(find.text('No mail on this device matches.'), findsOneWidget);
  });
}
