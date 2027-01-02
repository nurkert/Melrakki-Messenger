// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The sign on the pictures of chats of Matrix itself.

import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/shared/matrix_sign.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');

Chat _ben() => chat('ben', name: 'Ben', contactId: ben, last: message('Hi'));

Chat _lena() => chat(
  'lena',
  name: 'Lena',
  last: message('See you'),
  bridge: ChatBridge(
    service: 'whatsapp',
    name: 'WhatsApp',
    bot: _bot,
    hidden: const [_bot],
    own: const {},
    people: const {},
    botChatId: null,
  ),
);

Future<AppTester> _open(
  WidgetTester tester,
  List<Chat> chats, {
  FakeMailDesk? mail,
}) async {
  final app = await AppTester.create(tester);
  app.mail = mail;
  await app.createVault();
  app.account = FakeAccount(
    chats: chats,
    messages: {
      for (final chat in chats) chat.id: [chat.lastMessage!],
    },
  );
  await app.start();
  await app.unlock();
  return app;
}

ServiceLook? _signOf(WidgetTester tester, String name) => tester
    .widget<AppAvatar>(
      find.descendant(
        of: find.widgetWithText(AppConversationTile, name),
        matching: find.byType(AppAvatar),
      ),
    )
    .service;

void main() {
  testApp('tells chats of Matrix from those of a service', (tester) async {
    final app = await _open(tester, [_ben(), _lena()]);
    expect(_signOf(tester, 'Ben'), ServiceLook.matrix);
    expect(_signOf(tester, 'Lena'), ServiceLook.whatsapp);
    await app.tap(find.widgetWithText(AppConversationTile, 'Ben'));
    final title = find.descendant(
      of: find.byType(AppTitlePill),
      matching: find.byType(AppAvatar),
    );
    expect(tester.widget<AppAvatar>(title).service, ServiceLook.matrix);
  });

  testApp('is not there where all chats are of Matrix', (tester) async {
    await _open(tester, [_ben()]);
    expect(_signOf(tester, 'Ben'), isNull);
  });

  testApp('is there beside mails', (tester) async {
    await _open(tester, [_ben()], mail: FakeMailDesk());
    expect(_signOf(tester, 'Ben'), ServiceLook.matrix);
  });

  testApp('goes with its switch, for good', (tester) async {
    final app = await _open(tester, [_ben(), _lena()]);
    await app.run(AppAction.openAccount);
    final row = find.descendant(
      of: find.byType(AccountDialog),
      matching: find.widgetWithText(AppSwitchRow, 'Sign for Matrix chats'),
    );
    await tester.ensureVisible(row);
    await app.settle();
    expect(tester.widget<AppSwitchRow>(row).value, isTrue);
    await app.tap(row);
    expect(tester.widget<AppSwitchRow>(row).value, isFalse);
    expect(_signOf(tester, 'Ben'), isNull);
    expect(_signOf(tester, 'Lena'), ServiceLook.whatsapp);

    await app.lock();
    await app.unlock();
    expect((app.phase as Unlocked).content.read(matrixSignProvider), isFalse);
    expect(_signOf(tester, 'Ben'), isNull);
  });
}
