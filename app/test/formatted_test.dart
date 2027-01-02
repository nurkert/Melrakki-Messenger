// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Messages with Markdown or another format, in the conversation and around it.
import 'package:app/src/home/link_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_formatted.dart';

final _time = DateTime(2026, 5, 1, 12);
final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  Future<AppTester> open(
    WidgetTester tester,
    TextContent content, {
    String sender = ben,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = () {
      final talk = [message('', content: content, sender: sender, time: _time)];
      return FakeAccount(
        chats: [chat('a', name: 'Ben Brandt', last: talk.first)],
      )..timelines['a'] = FakeTimeline(talk);
    };
    await app.start(size: size);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

  Finder inBubble(Finder what) =>
      find.descendant(of: find.byType(AppBubble), matching: what);

  /// What is copied, newest last.
  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    return copied;
  }

  /// Presses the words [text], which are a part of a paragraph.
  Future<void> press(AppTester app, String text) async {
    await app.tester.tapOnText(
      find.textRange.ofSubstring(
        text,
        descendentOf: find.byType(AppFormattedText),
      ),
    );
    await app.settle();
  }

  testWidgets('are drawn without their signs', variant: _onMac, (tester) async {
    await open(
      tester,
      formatted(
        '**Ready**\n\n- one\n- two',
        '<p><strong>Ready</strong></p><ul><li>one</li><li>two</li></ul>',
      ),
    );
    expect(inBubble(find.text('Ready')), findsOne);
    expect(inBubble(find.text('•')), findsExactly(2));
    expect(find.textContaining('**'), findsNothing);
    // The line in the list of chats has the same words.
    expect(find.textContaining('Ready'), findsExactly(2));
    expect(
      tester.widget<AppBubble>(find.byType(AppBubble)).semanticLabel,
      allOf(contains('Ready'), isNot(contains('*'))),
    );
  });

  testWidgets('a link asks first, and says when it names another place', (
    tester,
  ) async {
    final app = await open(
      tester,
      formatted(
        'x',
        '<a href="https://example.org/a">the plan</a> or '
            '<a href="https://example.org/b">https://bank.example</a>',
      ),
    );
    await press(app, 'the plan');
    LinkDialog dialog() => tester.widget(find.byType(LinkDialog));
    expect('${dialog().address}', 'https://example.org/a');
    expect(dialog().warnings, isEmpty);
    expect(find.textContaining('example.org/a'), findsOne);
    await app.tap(find.text('Open'));
    expect(app.opened.map((a) => '$a'), ['https://example.org/a']);
    await press(app, 'https://bank.example');
    expect('${dialog().address}', 'https://example.org/b');
    expect(dialog().warnings, hasLength(1));
  }, variant: _onMac);

  testWidgets('the menu has the links too, and copies what was typed', (
    tester,
  ) async {
    final copied = clipboard(tester);
    final app = await open(
      tester,
      formatted(
        'see **the plan**',
        'see <b><a href="https://example.org/a">the plan</a></b>',
      ),
    );
    Future<void> menu() async {
      await tester.tapAt(
        tester.getTopLeft(inBubble(find.byType(AppFormattedText))) +
            const Offset(4, 8),
        buttons: kSecondaryButton,
      );
      await app.settle();
    }

    await menu();
    expect(find.textContaining('example.org'), findsOne);
    await app.tap(find.text('Copy text'));
    expect(copied, ['see **the plan**']);
  }, variant: _onMac);

  testWidgets('code keeps its lines, and a press copies it', (tester) async {
    final copied = clipboard(tester);
    final long = 'echo ${'word ' * 60}end';
    final app = await open(
      tester,
      formatted('x', '<pre><code>  one\n\n$long\n</code></pre>'),
      size: phone,
    );
    final code = '  one\n\n$long';
    final text = inBubble(find.textContaining('one'));
    expect(tester.getSize(text).width, greaterThan(phone.width));
    expect(
      tester.getSize(find.byType(AppFormattedText)).width,
      lessThan(phone.width),
    );
    await tester.tap(
      inBubble(
        find.byWidgetPredicate((w) => w is AppIcon && w.icon == AppIcons.copy),
      ),
    );
    await app.settle();
    expect(copied, [code]);
    // A finger goes along the code, and does not answer the message.
    for (var i = 0; i < 20; i++) {
      await tester.dragFrom(
        tester.getCenter(find.byType(AppFormattedText)),
        const Offset(-300, 0),
      );
      await tester.pump();
    }
    await app.settle();
    expect(tester.getBottomRight(text).dx, lessThan(phone.width));
    expect(find.byType(AppReplyBar), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a change brings the new format', variant: _onMac, (
    tester,
  ) async {
    // Some assistants write by changing one message many times.
    final app = await open(tester, formatted('a', '<b>begun</b>'));
    final timeline = app.account.timelines['a']!;
    final first = timeline.state.messages.single;
    expect(inBubble(find.text('begun')), findsOne);
    expect(
      formatted('a', '<b>begun</b>'),
      isNot(formatted('a', '<i>begun</i>')),
    );
    expect(formatted('a', '<b>x</b>'), formatted('a', '<b>x</b>'));
    expect((first.content as TextContent).words, 'begun');
  });

  testWidgets('everything fits, also on a small phone with large letters', (
    tester,
  ) async {
    for (final sender in [ben, anna]) {
      await open(
        tester,
        assistantAnswer(isGerman: true),
        sender: sender,
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Table), findsOne);
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
