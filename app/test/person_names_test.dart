// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How people are called in every place of the app. Nobody here has a name, and
// their IDs are those that programs make: whatever shows one of them fails.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/identity_dialog.dart';
import 'package:app/src/home/message_dialogs.dart';
import 'package:app/src/home/new_chat_dialog.dart';
import 'package:app/src/home/threads_dialog.dart';
import 'package:app/src/home/unreaders_dialog.dart';
import 'package:app/src/messages/forward_dialog.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/people/contact_dialog.dart';
import 'package:app/src/people/requests.dart';
import 'package:app/src/polls/votes_dialog.dart';
import 'package:app/src/shared/apart.dart';
import 'package:app/src/shared/chat_texts.dart';
import 'package:app/src/shared/people_texts.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

const _lid = '@whatsapp_lid-91827364551234:example.org';
const _uuid = '@signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d79999:example.org';
final _raw = RegExp('lid-|91827364551234|whatsapp_|signal_|0a1b2c3d');

final _en = lookupAppLocalizations(const Locale('en'));
final _de = lookupAppLocalizations(const Locale('de'));

/// The words of the app without the marks around what others chose.
String _plain(String text) => text.replaceAll(RegExp('[\u2066-\u2069]'), '');

void main() {
  setUpAll(loadPictureFont);

  const bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');

  /// Everything that is on the screen or read aloud, except in an [AppFact]:
  /// those are the technical lines, which name the whole ID.
  List<String> shown(WidgetTester tester) => [
    for (final element in find.byType(RichText).evaluate())
      if (element.findAncestorWidgetOfExactType<AppFact>() == null)
        (element.widget as RichText).text.toPlainText(),
    for (final widget in tester.widgetList<Semantics>(find.byType(Semantics)))
      ?widget.properties.label,
    for (final widget in tester.widgetList<AppAvatar>(find.byType(AppAvatar)))
      widget.name,
  ];

  for (final service in ['WhatsApp', null]) {
    final what = service == null ? 'of nobody knows whom' : 'at a service';
    final lid = Person(_lid, '', mark: PersonMark('1234', service: service));
    final uuid = Person(_uuid, '', mark: PersonMark('9999', service: service));
    final said = service == null
        ? 'Person without a name ·1234'
        : 'Person on WhatsApp ·1234';

    testApp('no place shows a raw ID $what', (tester) async {
      Message by(
        Person person,
        String text, {
        MessageContent? content,
        MessageReference? replyTo,
        List<Reaction> reactions = const [],
        List<ReadReceipt> readBy = const [],
      }) => message(
        text,
        sender: person.id,
        name: person.name,
        mark: person.mark,
        content: content,
        replyTo: replyTo,
        reactions: reactions,
        readBy: readBy,
      );
      final hello = by(
        lid,
        'zebra one',
        reactions: [
          Reaction('👍', [uuid, lid], isMine: false),
        ],
        readBy: [ReadReceipt(uuid, DateTime.now())],
      );
      final answer = by(
        uuid,
        'zebra two',
        replyTo: MessageReference(hello.id, ReferenceState.found, hello),
      );
      final poll = by(
        lid,
        '',
        content: samplePoll('Soup?', [
          'Yes',
          'No',
        ]).counted([sampleVote(_lid, 'a'), sampleVote(_uuid, 'a')]),
      );
      final deleted = by(
        lid,
        '',
        content: RedactedContent(byId: _uuid, byName: '', byMark: uuid.mark),
      );
      final sticker = by(
        lid,
        '',
        content: StickerContent(
          name: 'Fox',
          picture: AttachmentContent(kind: AttachmentKind.picture, name: 'Fox'),
        ),
      );
      final all = [answer, sticker, deleted, poll, hello];
      final bridge = service == null
          ? null
          : ChatBridge(
              service: 'whatsapp',
              name: service,
              bot: bot,
              hidden: const [bot],
              people: const {_lid, _uuid},
            );
      final direct = chat(
        'dm',
        people: const [],
        nameless: [lid.mark!],
        contactMark: lid.mark,
        contactId: _lid,
        bridge: bridge,
        unread: 1,
        last: by(lid, 'zebra'),
      );
      final group = chat(
        'g',
        people: const [],
        nameless: [lid.mark!, uuid.mark!],
        isDirect: false,
        bridge: bridge,
        last: answer,
      );
      final timeline = FakeTimeline(all)
        ..typing = [lid]
        ..called.addAll({_lid: lid, _uuid: uuid})
        ..issues = [
          RecipientIssue(
            _lid,
            RecipientProblem.unconfirmedDevices,
            name: '',
            mark: lid.mark,
          ),
          RecipientIssue(
            _uuid,
            RecipientProblem.identityChanged,
            name: '',
            mark: uuid.mark,
            identity: 'invented key',
          ),
        ]
        ..threadPages[null] = ThreadPage([
          ThreadSummary(
            rootId: hello.id,
            root: hello,
            last: answer,
            answers: 2,
            people: [lid, uuid],
          ),
        ]);
      final app = await AppTester.create(tester);
      await app.createVault();
      final account = app.account = FakeAccount(chats: [direct, group])
        ..timelines['g'] = timeline;
      account
        ..directory.people = [lid, uuid]
        ..directory.entries = Entries(
          invitations: [
            Invitation(
              chatId: 'i',
              inviter: lid,
              name: null,
              topic: null,
              isDirect: true,
              isEncrypted: true,
            ),
          ],
        )
        ..ignoredPeople = {'@telegram_4917139200:example.org'};
      account.search.hits = [
        SearchHit(
          chatId: 'g',
          messageId: hello.id,
          senderId: _lid,
          senderName: '',
          senderMark: lid.mark,
          time: DateTime.now(),
          text: 'zebra one',
        ),
      ];
      for (final one in [direct, group]) {
        account.settings[one.id] = FakeSettings(account, one)
          ..state = ChatSettingsState(
            isEncrypted: true,
            access: ChatAccess.invited,
            memberCount: 3,
            members: [
              for (final person in [lid, uuid])
                ChatMember(
                  person: person,
                  state: MemberState.joined,
                  role: ChatRole.member,
                  isMe: false,
                  reason: null,
                  canInvite: false,
                  canRemove: true,
                  canBan: true,
                  canUnban: false,
                  roles: const {},
                ),
            ],
            hasAllMembers: true,
          )
          ..others = const [];
      }
      await app.start();
      await app.unlock();

      var looked = 0;
      void expectClean(String where, {bool isNamed = true}) {
        looked++;
        final texts = shown(tester).map(_plain);
        for (final text in texts) {
          expect(text, isNot(matches(_raw)), reason: '$where: $text');
        }
        if (isNamed) {
          expect(texts.any((t) => t.contains(said)), isTrue, reason: where);
        }
      }

      expectClean('the list', isNamed: false);
      expect(find.text('Person ·\u20681234\u2069'), findsOneWidget);
      final field = find.byType(EditableText).first;
      await tester.enterText(field, 'zebra');
      await app.settle();
      expect(find.byType(AppSearchHit), findsOneWidget);
      expectClean('the search');
      await tester.enterText(field, '');
      await app.settle();
      await app.run(AppAction.openPalette);
      expectClean('the palette');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();

      final content = (app.phase as Unlocked).content;
      Future<void> look(String where, Widget child) async {
        await app.showAlone(
          UncontrolledProviderScope(
            container: content,
            child: ActionScope(
              registry: ActionRegistry(),
              keymap: Keymap.defaults,
              child: child,
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: where);
        expectClean(where);
      }

      content.read(openChatProvider.notifier).open('dm');
      await app.settle();
      await look('the private chat', const ConversationView(chatId: 'dm'));
      content.read(openChatProvider.notifier).open('g');
      await app.settle();
      await look('the group', const ConversationView(chatId: 'g'));
      await look('the info of the chat', const ChatDialog(chatId: 'dm'));
      await look('the info of the group', const ChatDialog(chatId: 'g'));
      await app.tap(find.widgetWithText(AppRow, 'People'));
      expectClean('the members');
      await app.tap(find.byType(AppPersonRow).first);
      expectClean('one of them');
      expect(find.text(_en.technical), findsOneWidget);
      expect(
        tester.widgetList<AppFact>(find.byType(AppFact)).map((f) => f.value),
        contains(contains(_lid)),
        reason: 'the whole ID stands there',
      );
      for (final (key, where) in [(hello.key, 'read'), (deleted.key, 'gone')]) {
        await look(
          'the details of a message, $where',
          MessageDetailsDialog(chatId: 'g', messageKey: key),
        );
      }
      await look('votes', VotesDialog(chatId: 'g', messageKey: poll.key));
      await look('the threads', ThreadsDialog(chatId: 'g', onShow: (_) {}));
      await look('who cannot read', const UnreadersDialog(chatId: 'g'));
      await app.showAlone(
        UncontrolledProviderScope(
          container: content,
          child: const IdentityDialog(chatId: 'g', userId: _uuid),
        ),
      );
      expectClean('a new identity', isNamed: false);
      await look(
        'forwarding',
        ForwardDialog(chatId: 'g', messageKey: sticker.key),
      );
      await look('a new chat', const NewChatDialog());
      await look('somebody', ContactDialog(person: lid));
      await look(
        'an invitation',
        InvitationDialog(
          invitation: account.directory.entries.invitations.single,
        ),
      );
      await app.showAlone(
        UncontrolledProviderScope(
          container: content,
          child: const IgnoredDialog(),
        ),
      );
      expectClean('who is ignored', isNamed: false);
      expect(find.textContaining('without a name'), findsWidgets);
      expect(looked, 20);

      for (final (texts, name) in [(_en, 'en'), (_de, 'de')]) {
        final notices = [
          for (final one in [direct, group])
            ChatNotice(one.id, 1, chat: one, message: hello),
          const InvitationNotice(1, inviterId: _lid),
        ];
        for (final notice in notices) {
          final words = texts.notice(notice, const {});
          expect('${words.title}${words.text}', isNot(matches(_raw)));
        }
        final ending = ChatEnding(
          chatId: 'x',
          kind: EndingKind.removed,
          name: null,
          by: lid,
          reason: null,
          time: DateTime(2026),
        );
        for (final text in [
          texts.ending(ending),
          texts.typing([lid], isDirect: false)!,
          texts.typing([lid, uuid], isDirect: false)!,
          texts.reaction(hello.reactions.single, ownId: anna),
          texts.person(lid),
          texts.personAddress(lid),
          texts.personName(lid, isShared: true),
        ]) {
          expect(text, isNot(matches(_raw)), reason: name);
          expect(text, contains('1234'));
        }
      }
    });
  }

  group('words for somebody', () {
    const mark = PersonMark('1234', service: 'WhatsApp');
    String name(Person person, {bool isShared = false}) =>
        _plain(_en.personName(person, isShared: isShared));

    test('with a name that others have too', () {
      expect(name(const Person(_lid, 'Lena', mark: mark)), 'Lena');
      expect(
        name(const Person(_lid, 'Lena', mark: mark), isShared: true),
        'Lena ·1234',
      );
      // Whoever only looks like it is never written the same way.
      expect(
        name(
          const Person('@whatsapp_lid-91827364551234:evil.example', 'Lena'),
          isShared: true,
        ),
        'Lena (@…1234:evil.example)',
      );
      expect(
        name(const Person('@lena:evil.example', 'Lena'), isShared: true),
        'Lena (@lena:evil.example)',
      );
    });

    test('who call themselves like a number or like our own words', () {
      expect(
        name(const Person('@mallory:evil.example', '“+49 171 3920012”')),
        '“+49 171 3920012” (@mallory:evil.example)',
      );
      expect(
        name(const Person(_lid, '“+49 171 392 0012”', mark: mark)),
        '“+49 171 392 0012”',
        reason: 'only stated',
      );
      expect(
        name(const Person(_lid, '+49 171 392 0012', mark: mark)),
        '+49 171 392 0012',
        reason: 'the bridge has said so',
      );
      expect(
        name(const Person('@mallory:evil.example', 'Lena ·1234')),
        'Lena -1234',
      );
    });

    test('above a bubble', () {
      (String, String?) above(Person person, {bool isShared = false}) {
        final (:name, :id) = _en.nameInBubble(
          null,
          message(
            'Hi',
            sender: person.id,
            name: person.name,
            mark: person.mark,
            isNameShared: isShared,
          ),
        );
        return (_plain(name), id == null ? null : _plain(id));
      }

      const lena = Person(_lid, 'Lena', mark: mark);
      expect(above(lena), ('Lena', null));
      expect(above(lena, isShared: true), ('Lena ·1234', null));
      expect(above(const Person(_lid, '', mark: mark)), (
        'Person on WhatsApp ·1234',
        null,
      ));
      expect(above(const Person(_lid, '')), (
        'Person without a name ·1234',
        null,
      ));
      expect(above(const Person(_lid, 'Lena'), isShared: true), (
        'Lena',
        '@…1234:example.org',
      ));
      expect(above(const Person('@mallory:x.org', '“+49 171 3920012”')), (
        '“+49 171 3920012”',
        '@mallory:x.org',
      ));
      // Nobody at a service passes for the user.
      expect(above(const Person(_lid, 'You', mark: mark)), ('You ·1234', null));
      expect(above(const Person('@ben:x.org', '')), ('', '@ben:x.org'));
    });

    test('whose ID is odd', () {
      expect(_plain(_en.personAddress(const Person('@1234567', ''))), '@…4567');
      expect(
        _plain(_en.personAddress(const Person('@1234567:[2001:db8::7]:1', ''))),
        '@…4567:[2001:db8::7]:1',
      );
    });

    test('in both languages', () {
      const nobody = Person(_lid, '', mark: mark);
      expect(_plain(_de.personName(nobody)), 'Person bei WhatsApp ·1234');
      expect(
        _plain(_de.personName(const Person(_lid, ''))),
        'Person ohne Namen ·1234',
      );
      expect(_plain(_en.personAddress(nobody)), 'WhatsApp ·1234');
    });

    test('what does and does not happen at the service', () {
      final bridge = ChatBridge(service: 'x', name: 'WhatsApp', bot: bot);
      final direct = chat('a', bridge: bridge);
      final group = chat('a', bridge: bridge, isDirect: false);
      final plain = chat('a');
      for (final texts in [_en, _de]) {
        for (final said in [
          texts.leaveText(ChatAccess.invited, direct),
          texts.leaveText(ChatAccess.everybody, group),
          texts.noticesText(ChatNotices.none, group)!,
          texts.ignoreTextService('WhatsApp'),
        ]) {
          expect(said, contains('WhatsApp'));
        }
        expect(
          texts.leaveText(ChatAccess.invited, plain),
          isNot(contains('WhatsApp')),
        );
        expect(
          texts.noticesText(ChatNotices.none, plain),
          texts.noticesNoneText,
        );
      }
    });
  });

  testApp('the page about somebody says that a number is only stated', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: []);
    await app.start();
    await app.unlock();
    for (final (name, isStated) in [
      ('“+49 171 392 0012”', true),
      ('+49 171 392 0012', false),
      ('Lena', false),
    ]) {
      await app.showAlone(
        UncontrolledProviderScope(
          container: (app.phase as Unlocked).content,
          child: ContactDialog(
            person: Person(
              _lid,
              name,
              mark: const PersonMark('1234', service: 'WhatsApp'),
            ),
          ),
        ),
      );
      expect(
        find.textContaining('has not been checked'),
        isStated ? findsOneWidget : findsNothing,
        reason: name,
      );
    }
  });

  group('chats of the same name are told apart', () {
    Map<String, String> told(List<Chat> chats) => {
      for (final MapEntry(:key, :value) in tellApart(chats).entries)
        key: _plain(_en.apart(value)!),
    };
    Chat hut(String id, {int? count, int? minute}) => chat(
      '!$id:example.org',
      name: 'Hut',
      isDirect: false,
      count: count,
      last: minute == null
          ? null
          : message('Hi', time: DateTime(2026, 3, 1, 9, minute)),
    );

    test('by how many are in them, by the time, and never by an ID', () {
      expect(told([hut('a', count: 3), hut('b', count: 5)]).values, [
        '3 people',
        '5 people',
      ]);
      final byTime = told([
        hut('a', count: 3, minute: 1),
        hut('b', count: 3, minute: 2),
      ]);
      expect(byTime.values.toSet(), hasLength(2));
      expect(byTime.values.first, contains('last message Mar 1, 2026'));
      final alike = told([hut('b', count: 3), hut('a', count: 3)]);
      expect(alike, {
        '!a:example.org': '3 people · no. 1',
        '!b:example.org': '3 people · no. 2',
      });
      expect(told([hut('b'), hut('a')]).values, ['no. 1', 'no. 2']);
    });

    test('by their service, or by the person', () {
      final bridge = ChatBridge(service: 'x', name: 'WhatsApp', bot: bot);
      expect(
        told([
          chat('a', name: 'Ben', contactId: _lid, bridge: bridge),
          chat('b', name: 'Ben', contactId: '@ben:example.org'),
        ]),
        {'a': 'WhatsApp', 'b': '@ben:example.org'},
      );
      expect(
        told([
          chat(
            'a',
            name: 'Ben',
            contactId: _lid,
            contactMark: const PersonMark('1234', service: 'WhatsApp'),
            bridge: bridge,
          ),
          chat(
            'b',
            name: 'Ben',
            contactId: _uuid,
            contactMark: const PersonMark('9999', service: 'WhatsApp'),
            bridge: bridge,
          ),
        ]),
        {'a': 'WhatsApp ·1234', 'b': 'WhatsApp ·9999'},
      );
    });

    test('in every mixture, and nobody reads an ID', () {
      for (var seed = 0; seed < 500; seed++) {
        final chats = [
          for (var i = 0; i < 2 + seed % 5; i++)
            hut(
              'raw$i',
              count: (seed >> i) % 3 == 0 ? null : (seed >> i) % 3,
              minute: (seed >> (2 * i)) % 4 == 0 ? null : (seed >> i) % 2,
            ),
        ];
        final words = told(chats);
        expect(words.values.toSet(), hasLength(chats.length), reason: '$words');
        expect(words.values.join(), isNot(contains('raw')));
      }
    });
  });
}
