// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How people look who stand in the contacts of the device. All are invented.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/address_book/contacts_dialog.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/people/same_person_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_contacts.dart';
import 'support/sample_faces.dart';

Chat _chat(
  String id,
  String service, {
  required String called,
  required String tail,
  String? number,
}) => chat(
  id,
  people: [called],
  contactId: '@$id:example.org',
  contactMark: PersonMark(tail, service: service),
  number: number,
  bridge: ChatBridge(
    service: service.toLowerCase(),
    name: service,
    bot: Person('@${service.toLowerCase()}bot:example.org', 'Bot'),
    ownNumber: service == 'WhatsApp' ? '+4915550100900' : null,
  ),
  last: message('See you on Saturday', sender: '@$id:example.org'),
);

void main() {
  setUpAll(loadPictureFont);

  Future<void> show(WidgetTester tester, Look look, String name) async {
    final contacts = FakeContacts()
      ..picture = await tester.runAsync(() => facePng(Face.lena))
      ..entries = [
        FakeContacts.entry(
          'lena',
          'Lena Brandt',
          numbers: ['01555 0100200', '+49 1555 0100300'],
          addresses: ['lena.brandt@example.org'],
          hasPicture: true,
        ),
        FakeContacts.entry('flower', 'Flora Winter', numbers: ['212']),
      ];
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        _chat('insta', 'Instagram', called: 'len_on_tour 🌊', tail: '4917'),
        _chat(
          'wa',
          'WhatsApp',
          called: 'Lena B.',
          tail: '0200',
          number: '+4915550100200',
        ),
        _chat(
          'signal',
          'Signal',
          called: 'lena',
          tail: 'e8f9',
          number: '+4915550100300',
        ),
        _chat('discord', 'Discord', called: 'lena.brandt_92', tail: '5521'),
        _chat('linkedin', 'LinkedIn', called: 'Lena B.', tail: '9031'),
        _chat('mira', 'Messenger', called: 'Mira Vogt', tail: '1188'),
        _chat('flora', 'Telegram', called: 'Flora Winter', tail: '7733'),
      ],
    );
    await app.account.joins.join(['@insta:example.org', '@wa:example.org']);
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.settle();
    final inside = ProviderScope.containerOf(
      tester.element(find.byType(AppSplit)),
    );
    BuildContext context() => tester.element(find.byType(AppSplit));
    final texts = AppLocalizations.of(context());

    openContacts(context()).ignore();
    await app.settle();
    await app.picture('$name-before');
    await app.tap(find.widgetWithText(AppSwitchRow, texts.contactsUse));
    await app.until(
      () =>
          inside.read(chatsProvider).any((chat) => chat.entry?.picture != null),
    );
    await app.pictures();
    await app.picture('$name-on');
    expect(find.byType(WayToChoose), findsNWidgets(2));
    Navigator.pop(context());
    await app.settle();
    await app.pictures();
    await app.picture('$name-list');

    for (final (id, rest) in [
      ('wa', 'person'),
      ('signal', 'likely'),
      ('flora', 'alike'),
    ]) {
      openSamePerson(context(), id).ignore();
      await app.settle();
      await app.pictures();
      await app.picture('$name-$rest');
      if (rest == 'alike') {
        expect(find.text(texts.contactsSameName), findsOneWidget);
        await app.tap(find.text(texts.contactsChoose));
        await app.picture('$name-choose');
        await app.tap(find.text('Flora Winter').last);
        await app.picture('$name-question');
      }
      Navigator.pop(context());
      await app.settle();
    }

    contacts.access = 'permanentlyDenied';
    contacts.change();
    await tester.pump(const Duration(seconds: 2));
    await app.settle();
    openContacts(context()).ignore();
    await app.settle();
    await app.picture('$name-denied');
    expect(find.text(texts.contactsDeniedTitle), findsOneWidget);
    expect(inside.read(chatsProvider).any((c) => c.entry != null), isFalse);
    expect(tester.takeException(), isNull);
  }

  const huge = (
    name: 'phone-huge',
    locale: Locale('de'),
    size: Size(360, 720),
    scale: 2.0,
    brightness: Brightness.light,
  );
  for (final look in [...looks, huge]) {
    testWidgets(
      'the contacts of the device, ${look.name}',
      (tester) => show(tester, look, 'contacts-${look.name}'),
      variant: TargetPlatformVariant.only(
        look.size.width < 600 ? TargetPlatform.iOS : TargetPlatform.macOS,
      ),
    );
  }
}
