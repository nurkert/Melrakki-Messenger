// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How people of a service look, with a name, a number and neither.
import 'package:app/src/people/chat_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');

Person _at(String id, String name, String tail) => Person(
  '@whatsapp_$id:example.org',
  name,
  mark: PersonMark(tail, service: 'WhatsApp'),
);

final _nobody = _at('lid-91827364551234', '', '1234');
final _number = _at('491713920012', '+49 171 392 0012', '0012');
final _stated = _at('lid-55500061111', '“+49 171 392 0044”', '1111');
final _lena = _at('lid-55500069876', 'Lena', '9876');
final _otherLena = _at('lid-55500065432', 'Lena', '5432');
const _unknown = Person(
  '@signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d79999:x.org',
  '',
);

ChatBridge _bridge(List<Person> people) => ChatBridge(
  service: 'whatsapp',
  name: 'WhatsApp',
  bot: _bot,
  hidden: const [_bot],
  people: {for (final person in people) person.id},
);

Message _by(Person person, String text, {bool isShared = false}) => message(
  text,
  sender: person.id,
  name: person.name,
  mark: person.mark,
  isNameShared: isShared,
);

Chat _with(String id, Person person, String text, {bool isKnown = true}) =>
    chat(
      id,
      people: [if (person.name.isNotEmpty) person.name],
      nameless: [if (person.name.isEmpty) person.mark!],
      contactId: person.id,
      contactMark: person.mark,
      bridge: isKnown ? _bridge([person]) : null,
      unread: 1,
      last: _by(person, text),
    );

FakeAccount _account() {
  final talk = [
    _by(_otherLena, 'Then I bring the ropes', isShared: true),
    _by(_lena, 'I can drive', isShared: true),
    _by(_number, 'Is there room for one more?'),
    _by(_nobody, 'Saturday at nine at the wall?'),
  ];
  final group = chat(
    'g',
    name: 'Climbing',
    people: ['+49 171 392 0012', 'Lena', 'Lena'],
    nameless: [_nobody.mark!],
    isDirect: false,
    count: 5,
    bridge: _bridge([_nobody, _number, _lena, _otherLena]),
    last: talk[3],
  );
  Chat hut(String id, int count) => chat(
    id,
    name: 'Hut',
    isDirect: false,
    count: count,
    last: message('Who has the key?'),
  );
  final account = FakeAccount(
    chats: [
      _with('a', _nobody, 'Hello, is this still your number?'),
      _with('b', _number, 'The parcel is at my place'),
      _with('s', _stated, 'Are you coming too?'),
      _with('c', _unknown, 'Hi there', isKnown: false),
      group,
      hut('h1', 3),
      hut('h2', 12),
    ],
  )..timelines['g'] = FakeTimeline(talk);
  account.settings['g'] = FakeSettings(account, group)
    ..state = ChatSettingsState(
      name: 'Climbing',
      isEncrypted: true,
      access: ChatAccess.invited,
      memberCount: 6,
      members: [
        for (final person in [
          _stated,
          _nobody,
          _number,
          _lena,
          _otherLena,
          _unknown,
        ])
          ChatMember(
            person: person,
            state: MemberState.joined,
            role: ChatRole.member,
            isMe: false,
            reason: null,
            canInvite: false,
            canRemove: false,
            canBan: false,
            canUnban: false,
            roles: const {},
          ),
      ],
      hasAllMembers: true,
    )
    ..others = const [];
  return account;
}

void main() {
  setUpAll(loadPictureFont);

  for (final look in <Look>[
    ...looks,
    (
      name: 'phone-largest',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2,
      brightness: Brightness.dark,
    ),
  ]) {
    testWidgets(
      'pictures ${look.name}',
      (tester) async {
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = _account();
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        final german = look.locale.languageCode == 'de';
        Future<void> picture(String name) async {
          await app.picture('names $name ${look.name}', isCut: true);
          expect(tester.takeException(), isNull, reason: name);
        }

        Finder row(String english, String deutsch) =>
            find.widgetWithText(AppRow, german ? deutsch : english);
        await picture('list');
        await app.tap(find.widgetWithText(AppConversationTile, 'Climbing'));
        await picture('group');
        await app.tap(find.byType(AppTitlePill));
        expect(find.byType(ChatDialog), findsOneWidget);
        await app.tap(row('People', 'Leute'));
        await picture('members');
        await app.tap(find.byType(AppPersonRow).first);
        await picture('person');
        await tester.scrollUntilVisible(
          find.byType(AppFact),
          200,
          scrollable: find
              .descendant(
                of: find.byType(AppDialog),
                matching: find.byType(Scrollable),
              )
              .last,
        );
        await app.settle();
        await picture('person-end');
        for (var i = 0; i < 2; i++) {
          await app.tap(find.bySemanticsLabel(german ? 'Zurück' : 'Back').last);
        }
        await app.tap(row('Notifications', 'Benachrichtigungen'));
        await picture('muted');
      },
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
    );
  }
}
