// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');
const _lena = '@whatsapp_1:example.org';
const _self = '@whatsapp_9:example.org';

/// What is said about who has written a message that a bridge has brought:
/// never more than is known, and not again and again.
void main() {
  setUpAll(loadPictureFont);

  const unconfirmed = 'Sender not confirmed';
  // Cut off it still says what is wrong.
  const once = 'Unconfirmed senders';

  Message hers(
    String words, {
    Protection protection = Protection.bridged,
    bool isBridgeUnsigned = false,
    int minute = 0,
  }) => message(
    words,
    sender: _lena,
    name: 'Lena',
    protection: protection,
    isBridgeUnsigned: isBridgeUnsigned,
    time: DateTime.now().subtract(Duration(minutes: 60 - minute * 10)),
  );

  /// [messages] with the newest first.
  Future<AppTester> open(
    WidgetTester tester,
    List<Message> messages, {
    BridgeTrust trust = BridgeTrust.signed,
    String? service = 'WhatsApp',
    Look? look,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final account = app.account = FakeAccount(
      chats: [
        chat(
          'lena',
          name: 'Lena',
          people: ['Lena'],
          contactId: _lena,
          last: messages.first,
        ),
      ],
      messages: {'lena': messages},
    );
    account.timelines['lena']!
      ..bridge = BridgeCheck(
        bot: _bot,
        service: service,
        trust: trust,
        encrypts: true,
      )
      ..unreached = trust.getsKeys ? null : Unreached.everybody;
    look == null
        ? await app.start()
        : await app.start(
            locale: look.locale,
            size: look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    await app.tap(find.widgetWithText(AppConversationTile, 'Lena'));
    return app;
  }

  /// All that stands in the open chat, below the messages too.
  bool says(String words) =>
      find.textContaining(words, findRichText: true).evaluate().isNotEmpty;

  Future<void> details(AppTester app, String words) async {
    await app.tester.longPress(
      find.textContaining(words, findRichText: true).last,
    );
    await app.settle();
    await app.tap(find.text('Details').last);
    await app.settle();
  }

  testApp('nothing stands below what came through the bridge', (tester) async {
    final app = await open(tester, [hers('Hello')]);
    expect(says('Hello'), isTrue);
    expect(says(unconfirmed), isFalse);
    expect(says(once), isFalse);
    expect(says('from the backup'), isFalse);
    await details(app, 'Hello');
    expect(
      says(
        'It came through your connection to WhatsApp. It is encrypted up to '
        'there, and the connection can read it.',
      ),
      isTrue,
    );
    // Never as if the person themself was proven.
    expect(says('the sender is confirmed'), isFalse);
    expect(says('end-to-end'), isFalse);
  });

  testApp('a bridge that does not identify itself is said once', (
    tester,
  ) async {
    await open(tester, [
      for (var i = 5; i > 0; i--)
        hers(
          'Hello $i',
          protection: Protection.unconfirmed,
          isBridgeUnsigned: true,
          minute: i,
        ),
      hers('Forged', protection: Protection.unconfirmed),
    ], trust: BridgeTrust.unsigned);
    expect(find.text(once), findsOneWidget);
    // The open lock would say that the chat is not encrypted.
    expect(
      tester.widget<AppTitlePill>(find.byType(AppTitlePill)).warnIcon,
      AppIcons.warning,
    );
    // Something else is missing there.
    expect(find.textContaining(unconfirmed), findsOneWidget);
  });

  testApp('without that line each message says it', (tester) async {
    for (final (trust, service) in [
      (BridgeTrust.signed, 'WhatsApp'),
      (BridgeTrust.noDevice, 'WhatsApp'),
      (BridgeTrust.unsigned, null),
    ]) {
      await open(
        tester,
        [
          hers(
            'Hello',
            protection: Protection.unconfirmed,
            isBridgeUnsigned: true,
          ),
        ],
        trust: trust,
        service: service,
      );
      expect(says(once), isFalse, reason: '$trust $service');
      expect(says(unconfirmed), isTrue, reason: '$trust $service');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testApp('what the user wrote on their phone', (tester) async {
    final app = await open(tester, [
      message(
        'By me',
        sender: _self,
        protection: Protection.bridged,
        isAtService: true,
        delivery: Delivery.sent,
      ),
    ]);
    expect(tester.widget<AppBubble>(find.byType(AppBubble)).isMine, isTrue);
    expect(says(unconfirmed), isFalse);
    await tester.longPress(find.text('By me', findRichText: true).last);
    await app.settle();
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    await app.tap(find.text('Details').last);
    await app.settle();
    expect(says('Written in WhatsApp. It came through'), isTrue);
  });

  testApp('a forged message on the side of the user says so', (tester) async {
    await open(tester, [
      message(
        'By me?',
        sender: _self,
        protection: Protection.unconfirmed,
        isAtService: true,
        delivery: Delivery.sent,
      ),
    ]);
    expect(says(unconfirmed), isTrue);
  });

  testApp('an own message that was changed at the service', (tester) async {
    final app = await open(tester, [
      message(
        'New words',
        sender: anna,
        protection: Protection.bridged,
        edit: MessageEdit(DateTime.now(), isBridged: true),
      ),
    ]);
    expect(says('changed in WhatsApp'), isTrue);
    await details(app, 'New words');
    expect(
      says('You wrote this here, and it was changed in WhatsApp.'),
      isTrue,
    );
  });

  test('blocks of messages', () {
    List<bool> ends(Message older, Message newer) => [
      for (final row in timelineRows([newer, older]).reversed) row.isLast,
    ];
    final now = DateTime.utc(2026, 1, 1, 12);
    Message mine(Protection level, {bool isUnsigned = false}) => message(
      'x',
      sender: anna,
      protection: level,
      isBridgeUnsigned: isUnsigned,
      time: now,
    );
    const together = [false, true];
    const apart = [true, true];
    // What came through the bridge cuts no more than what is confirmed.
    const bridged = Protection.bridged;
    const confirmed = Protection.confirmed;
    expect(ends(mine(bridged), mine(confirmed)), together);
    expect(ends(mine(confirmed), mine(bridged)), together);
    expect(ends(mine(bridged), mine(Protection.unconfirmed)), apart);
    for (final other in Protection.values) {
      expect(
        ends(mine(bridged), mine(other)),
        ends(mine(confirmed), mine(other)),
        reason: other.name,
      );
      expect(
        ends(mine(other), mine(bridged)),
        ends(mine(other), mine(confirmed)),
        reason: other.name,
      );
    }
    expect(
      ends(
        mine(Protection.unconfirmed, isUnsigned: true),
        mine(Protection.unconfirmed),
      ),
      apart,
    );
  });

  for (final look in looks) {
    testApp('the details look right: ${look.name}', (tester) async {
      final app = await open(tester, [
        message(
          'New words',
          sender: anna,
          protection: Protection.bridged,
          edit: MessageEdit(DateTime.now(), isBridged: true),
        ),
        hers('Hello'),
      ], look: look);
      final timeline = app.account.timelines['lena']!;
      timeline.setVersions(timeline.state.messages.first.key, [
        MessageVersion(
          const TextContent('Old words'),
          DateTime.now(),
          Protection.confirmed,
        ),
        MessageVersion(
          const TextContent('New words'),
          DateTime.now(),
          Protection.bridged,
        ),
      ]);
      for (final words in ['Hello', 'New words']) {
        await tester.longPress(
          find.textContaining(words, findRichText: true).last,
        );
        await app.settle();
        await app.tap(find.text('Details').last);
        await app.settle();
        expect(tester.takeException(), isNull);
        await app.picture('details-$words-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
    });
  }

  // With PICTURES=<folder> to look at.
  for (final look in looks) {
    testApp('looks right: ${look.name}', (tester) async {
      final app = await open(
        tester,
        [
          message(
            'From my phone',
            sender: _self,
            protection: Protection.bridged,
            isAtService: true,
            delivery: Delivery.sent,
          ),
          message(
            'New words',
            sender: anna,
            protection: Protection.bridged,
            edit: MessageEdit(DateTime.now(), isBridged: true),
          ),
          hers(
            'Hello',
            protection: Protection.unconfirmed,
            isBridgeUnsigned: true,
          ),
        ],
        trust: BridgeTrust.unsigned,
        look: look,
      );
      expect(tester.takeException(), isNull);
      await app.picture('proof-${look.name}');
    });
  }
}
