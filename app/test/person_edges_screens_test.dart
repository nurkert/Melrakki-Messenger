// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What is said where one of the ways to a person is not as the others, in the
// sizes and looks of the app.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

const _small = Size(360, 740);

void _signOut(AppTester app) => app.account.services
  ..shown = const [
    ShownService(
      id: '',
      service: 'signal',
      name: 'Signal',
      bot: '@signalbot:example.test',
      canSignIn: true,
      hasAccounts: true,
    ),
  ]
  ..out = {
    '': AccountsOut(const {'17'}, isAll: true),
  };

Future<void> _mirror(AppTester app, String chatId) => app.showMirrored(
  UncontrolledProviderScope(
    container: app.content,
    child: ActionScope(
      registry: ActionRegistry(),
      keymap: Keymap.defaults,
      child: ConversationPage(chatId: chatId),
    ),
  ),
);

/// In whatever size, the empty field says through which service it goes.
void _namesService(WidgetTester tester, String name) {
  final words = find.descendant(
    of: find.byType(AppTextInput),
    matching: find.textContaining(name),
  );
  final text = tester.widget<Text>(words.first);
  final context = tester.element(words.first);
  final painter = TextPainter(
    text: TextSpan(
      text: text.data,
      style: DefaultTextStyle.of(context).style.merge(text.style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  expect(
    painter.width,
    lessThanOrEqualTo(tester.getSize(words.first).width + 1),
  );
  painter.dispose();
}

void main() {
  setUpAll(loadPictureFont);

  for (final (name, size, scale, brightness, locale) in const [
    ('phone-light', phone, 1.0, Brightness.light, 'en'),
    ('phone-dark', phone, 1.0, Brightness.dark, 'de'),
    ('small-200-light', _small, 2.0, Brightness.light, 'de'),
    ('small-200-dark', _small, 2.0, Brightness.dark, 'en'),
    ('desktop-light', desktop, 1.0, Brightness.light, 'de'),
    ('desktop-dark', desktop, 1.3, Brightness.dark, 'en'),
  ]) {
    for (final hasTabs in [false, true]) {
      testWidgets(
        'nothing is cut: $name${hasTabs ? ' with tabs' : ''}',
        variant: TargetPlatformVariant.only(
          size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
        ),
        (tester) async {
          final look = '$name${hasTabs ? '-tabs' : ''}';
          final app = await openPerson(
            tester,
            size: size,
            textScale: scale,
            brightness: brightness,
            locale: Locale(locale),
            hasTabs: hasTabs,
            onMatrix: const [25, 12],
            before: (app) =>
                app.account.opening['signal'] = Completer<void>().future,
          );
          await app.openChat('matrix');
          await tester.pump(AppDurations.moment);
          await app.pictures();
          expect(find.byType(AppLaneBar), findsOneWidget);
          expect(tester.takeException(), isNull);
          _namesService(tester, 'Matrix');
          await app.picture('$look-late', isCut: true);
          unawaited(app.account.opening.remove('signal'));
          final bar = tester.widget<AppLaneBar>(find.byType(AppLaneBar));
          bar.onAction();
          await app.settle();
          expect(find.byType(AppLaneBar), findsNothing);
          app.account.timelines['signal']!
            ..typing = const [Person(lenaThere, 'Lena')]
            ..pins = [app.account.timelines['signal']!.state.messages.last.id];
          app.account.timelines['matrix']!.pins = [
            app.account.timelines['matrix']!.state.messages.last.id,
          ];
          await app.settle();
          expect(tester.takeException(), isNull);
          await app.picture('$look-typing', isCut: true);
          await app.tap(find.byType(AppCountButton));
          expect(tester.takeException(), isNull);
          await app.picture('$look-pins', isCut: true);
          await tester.closeDialog();
          await app.settle();
          _signOut(app);
          await app.openChat('signal');
          expect(tester.takeException(), isNull);
          expect(find.byType(AppNoticeLine), findsWidgets);
          _namesService(tester, 'Signal');
          await app.picture('$look-out', isCut: true);
        },
      );
    }
  }

  for (final (name, size, scale, brightness, locale) in const [
    ('accounts-phone', phone, 1.0, Brightness.light, 'de'),
    ('accounts-small-200', _small, 2.0, Brightness.dark, 'de'),
    ('accounts-desktop', desktop, 1.0, Brightness.light, 'en'),
  ]) {
    testWidgets(
      'two own mail accounts are told apart: $name',
      variant: TargetPlatformVariant.only(
        size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final app = await openPerson(
          tester,
          size: size,
          textScale: scale,
          brightness: brightness,
          locale: Locale(locale),
          others: [
            FakeMailTalk(
              'mail:two:1',
              lenaMail,
              name: 'Lena Brandt',
              accountId: 'two',
              mails: [lenaWrote(40, text: 'To your work', subject: 'Work')],
            ),
          ],
          before: (app) => app.mail!.accounts = const [
            OwnMailAccount(
              id: 'one',
              address: ownMail,
              state: MailAccountState.online,
            ),
            OwnMailAccount(
              id: 'two',
              address: 'anna@work.example',
              state: MailAccountState.online,
            ),
          ],
        );
        await app.openChat('signal');
        await app.pictures();
        app.content.read(mailWayProvider.notifier).choose('mail:two:1');
        await app.settle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AppComposer),
            matching: find.byType(EditableText),
          ),
          'I send it tomorrow',
        );
        await app.settle();
        expect(tester.takeException(), isNull);
        expect(
          find
              .textContaining('anna@work.example', findRichText: true)
              .hitTestable(),
          findsWidgets,
        );
        await app.picture(name, isCut: true);
      },
    );
  }

  testWidgets('from right to left', (tester) async {
    final app = await openPerson(
      tester,
      size: phone,
      onMatrix: const [25, 12],
      before: (app) => app.account.opening['signal'] = Completer<void>().future,
    );
    await app.openChat('matrix');
    await tester.pump(AppDurations.moment);
    await _mirror(app, 'matrix');
    await tester.pump(AppDurations.moment);
    await app.pictures();
    expect(tester.takeException(), isNull);
    expect(find.byType(AppLaneBar), findsOneWidget);
    await app.picture('mirrored-late', isCut: true);
  });
}

extension on WidgetTester {
  /// Closes the dialog that is open.
  Future<void> closeDialog() async {
    Navigator.of(element(find.byType(AppDialog))).pop();
    await pump();
  }
}
