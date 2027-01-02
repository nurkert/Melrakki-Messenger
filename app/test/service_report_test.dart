// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/reach_note.dart';
import 'package:app/src/home/service_report.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _refused = ServiceReport(
  ServiceAnswer.refused,
  fault: ServiceFault.noKeys,
  words: "the bridge hasn't received the decryption keys",
);
const _unsure = ServiceReport(
  ServiceAnswer.unsure,
  fault: ServiceFault.unreachable,
);
const _trying = ServiceReport(ServiceAnswer.trying, fault: ServiceFault.noKeys);
const _arrived = ServiceReport(ServiceAnswer.arrived);

/// What a service has made of a message stands at the message.
void main() {
  setUpAll(loadPictureFont);

  const ghost = '@whatsapp_4915550100:example.org';
  final day = DateTime(2026, 6, 1, 12);
  late FakeAccount account;
  FakeTimeline timeline() => account.timelines['lena']!;

  Message own(
    String text,
    int minute, {
    ServiceReport? report,
    Delivery? delivery,
    MessageContent? content,
    List<PendingChange> pending = const [],
  }) => message(
    text,
    sender: anna,
    time: day.add(Duration(minutes: minute)),
    report: report,
    delivery: delivery,
    content: content,
    pending: pending,
  );

  /// Newest first.
  Future<AppTester> open(
    WidgetTester tester,
    List<Message> messages, {
    BridgeTrust trust = BridgeTrust.signed,
    Unreached? unreached,
    Look? look,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    account = app.account = FakeAccount(
      chats: [
        chat('lena', name: 'Lena', people: ['Lena'], last: messages.first),
      ],
      messages: {
        'lena': [
          ...messages,
          message('Shall we meet?', sender: ghost, name: 'Lena', time: day),
        ],
      },
    );
    timeline()
      ..bridge = BridgeCheck(
        bot: const Person('@whatsappbot:example.org', 'WhatsApp bridge bot'),
        service: 'WhatsApp',
        trust: trust,
        encrypts: true,
      )
      ..unreached = unreached;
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

  AppBubble bubble(WidgetTester tester, String text) =>
      tester.widget<AppBubble>(find.widgetWithText(AppBubble, text));
  Finder link(String text) => find.widgetWithText(AppTextLink, text);
  List<String> sends() => [
    for (final call in timeline().calls)
      if (call.startsWith('sendAgain') || call.startsWith('retry')) call,
  ];

  testApp('each state has its sign and its words', (tester) async {
    final app = await open(tester, [own('One', 1)]);
    void show(ServiceReport? report) =>
        timeline().messages = [own('One', 1, report: report)];

    // One check mark, whether the service has said anything or not.
    expect(bubble(tester, 'One').corner.sign, AppBubbleSign.sent);
    expect(bubble(tester, 'One').semanticLabel, isNot(contains('WhatsApp')));
    show(_arrived);
    await app.settle();
    expect(bubble(tester, 'One').corner.sign, AppBubbleSign.sent);
    expect(
      bubble(tester, 'One').semanticLabel,
      contains('arrived at WhatsApp'),
    );
    expect(find.byType(AppMessageNote), findsNothing);
    show(_trying);
    await app.settle();
    expect(bubble(tester, 'One').corner.sign, AppBubbleSign.waiting);
    expect(find.text('Is being passed on to WhatsApp …'), findsOneWidget);
    expect(link('Why?'), findsNothing);
    expect(link('Send again'), findsNothing);
    show(_unsure);
    await app.settle();
    expect(bubble(tester, 'One').corner.sign, AppBubbleSign.problem);
    expect(find.text('Perhaps not sent to WhatsApp'), findsOneWidget);
    expect(link('Send again'), findsNothing, reason: 'it could be there');
    show(_refused);
    await app.settle();
    expect(bubble(tester, 'One').corner.sign, AppBubbleSign.problem);
    expect(find.text('Not sent to WhatsApp'), findsOneWidget);
    expect(
      bubble(tester, 'One').semanticLabel,
      contains('Not sent to WhatsApp'),
    );
    expect(sends(), isEmpty, reason: 'only by a tap');
    await app.tap(link('Send again'));
    expect(sends(), hasLength(1));
    expect(find.text('Not sent to WhatsApp'), findsNothing);
    expect(find.widgetWithText(AppBubble, 'One'), findsOneWidget);
  });

  testApp('Why? says what helps, and the words of the bridge last', (
    tester,
  ) async {
    final app = await open(tester, [own('One', 1, report: _refused)]);
    await app.tap(link('Why?'));
    expect(find.byType(ServiceReportDialog), findsOneWidget);
    expect(find.textContaining('did not get the key'), findsOneWidget);
    expect(find.text('Technical'), findsOneWidget);
    expect(find.text(_refused.words!), findsOneWidget);
    await app.press('Send again');
    expect(find.byType(ServiceReportDialog), findsNothing);
    expect(sends(), hasLength(1));
  });

  testApp('what may be there already is looked for first', (tester) async {
    final app = await open(tester, [own('One', 1, report: _unsure)]);
    await app.tap(link('Why?'));
    expect(find.textContaining('did not answer'), findsOneWidget);
    expect(find.textContaining('could stand there twice'), findsOneWidget);
    expect(sends(), isEmpty);
    await app.press('Send again');
    expect(sends(), hasLength(1));
  });

  testApp('without the keys nothing is sent again, but it says what to do', (
    tester,
  ) async {
    final app = await open(
      tester,
      [own('One', 1, report: _refused), own('Two', 2, report: _refused)],
      trust: BridgeTrust.unsigned,
      unreached: Unreached.everybody,
    );
    expect(link('Send again'), findsNothing);
    expect(find.textContaining('were not sent'), findsNothing);
    await app.tap(link('Why?').first);
    expect(
      find.descendant(
        of: find.byType(ServiceReportDialog),
        matching: find.text('Send again'),
      ),
      findsNothing,
    );
    await app.tap(
      find.descendant(
        of: find.byType(ServiceReportDialog),
        matching: find.text('What to do'),
      ),
    );
    expect(find.byType(ReachDialog), findsOneWidget);
  });

  testApp('several are one line, and go in order, each once', (tester) async {
    const large = ServiceReport(
      ServiceAnswer.refused,
      fault: ServiceFault.tooLarge,
    );
    final messages = [
      own('Four', 40, report: _unsure),
      own('Large', 30, report: large),
      own('Three', 20, report: _refused),
      own('Two', 10, report: _refused),
      own('One', 1, report: _refused),
    ];
    final app = await open(tester, messages);
    expect(
      find.text('3 messages were not sent to WhatsApp'),
      findsOneWidget,
      reason: 'neither what may be there nor what would be refused again',
    );
    await app.press('Send again');
    expect(sends(), [
      for (final text in ['One', 'Two', 'Three'])
        'sendAgain ${messages.firstWhere((m) => m.content == TextContent(text)).id}',
    ]);
    expect(find.textContaining('were not sent'), findsNothing);
  });

  testApp('what failed before others went through is an old matter', (
    tester,
  ) async {
    final app = await open(tester, [
      own('Three', 50),
      own('Two', 40, report: _refused),
      own('One', 30, report: _refused),
      own('Gone', 20),
      own('Older', 10, report: _refused),
      own('Oldest', 1, report: _refused),
    ]);
    // The newest one can still get its word.
    expect(find.text('2 messages were not sent to WhatsApp'), findsOneWidget);
    timeline().messages = [
      own('Three', 50, report: _arrived),
      own('Two', 40, report: _refused),
      own('One', 30, report: _refused),
    ];
    await app.settle();
    expect(find.textContaining('were not sent'), findsNothing);
    expect(link('Send again'), findsNWidgets(2), reason: 'each says it still');
  });

  testApp('what is not certain is not said as if it were', (tester) async {
    final app = await open(tester, [
      own(
        'New words',
        2,
        report: _arrived,
        pending: const [
          PendingChange(
            id: r'$edit',
            kind: ChangeKind.edit,
            delivery: Delivery.failed,
            text: 'New words',
            report: ServiceReport(ServiceAnswer.unsure),
          ),
        ],
      ),
      own(
        '',
        1,
        content: const RedactedContent(),
        report: const ServiceReport(ServiceAnswer.unsure),
      ),
    ]);
    expect(find.text('Perhaps still there at WhatsApp'), findsOneWidget);
    await app.tap(link('Why?').first);
    expect(find.textContaining('may have arrived all the same'), findsOne);
    expect(find.textContaining('did not take'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await app.tap(link('Why?').last);
    expect(find.textContaining('nobody has confirmed'), findsOneWidget);
    expect(find.textContaining('did not take'), findsNothing);
  });

  testApp('a change and a deletion that were refused', (tester) async {
    final app = await open(tester, [
      own(
        'New words',
        2,
        report: _arrived,
        pending: const [
          PendingChange(
            id: r'$edit',
            kind: ChangeKind.edit,
            delivery: Delivery.failed,
            text: 'New words',
            report: ServiceReport(
              ServiceAnswer.refused,
              fault: ServiceFault.changeTooLate,
            ),
          ),
        ],
      ),
      own(
        '',
        1,
        content: const RedactedContent(),
        report: const ServiceReport(ServiceAnswer.refused),
      ),
    ]);
    expect(find.text('The change is not at WhatsApp'), findsOneWidget);
    expect(find.text('Still there at WhatsApp'), findsOneWidget);
    expect(link('Send again'), findsNothing, reason: 'it is too late');
    expect(link('Leave it'), findsOneWidget);
    await app.tap(link('Why?').first);
    expect(find.textContaining('too old to be changed'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await app.tap(link('Why?').last);
    expect(find.textContaining('did not take the deletion'), findsOneWidget);
  });

  testApp('what the keys say comes first', (tester) async {
    await open(tester, [
      message(
        'One',
        sender: anna,
        time: day,
        unreached: Unreached.everybody,
        report: _refused,
      ),
    ]);
    expect(find.textContaining('Did not reach WhatsApp'), findsOneWidget);
    expect(find.textContaining('Not sent'), findsNothing);
  });

  const doubled = (
    name: 'phone-doubled',
    locale: Locale('de'),
    size: Size(360, 640),
    scale: 2.0,
    brightness: Brightness.dark,
  );
  for (final Look look in [...looks, doubled]) {
    testApp('drawn: ${look.name}', (tester) async {
      final app = await open(tester, [
        own('Until then!', 50, report: _trying),
        own('I bring the tickets', 40, report: _refused),
        own('And the map', 30, report: _refused),
        own('At the station?', 20, report: _unsure),
        own('Yes, at eight', 10, report: _arrived),
      ], look: look);
      await app.picture('report-${look.name}');
      final why = look.locale.languageCode == 'de' ? 'Warum?' : 'Why?';
      await app.tap(link(why).first);
      await app.picture('why-${look.name}');
    });
  }
}
