// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The screens with the real mail below them, a real vault and real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_server_test.dart'

import 'dart:convert';

import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart' show Database;

import '../../packages/app_mail/test/support/mail_servers.dart';
import 'support/app_tester.dart';

final class _Files implements MailDatabases {
  _Files(this._session);

  final VaultSession _session;

  @override
  Future<Database> open(String name) => _session.openDatabase(name);

  @override
  Future<void> delete(String name) => _session.deleteDatabase(name);
}

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
  matching: find.byType(EditableText),
);

Finder _said(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets(
    'an account is added, mails come, are answered and put away',
    (tester) async {
      final app = await AppTester.create(tester);
      app.openMail = (session) =>
          openDesk(_Files(session), undo: const Duration(seconds: 1));
      final anna = someone('anna');
      final ben = someone('ben');
      await tester.runAsync(() async {
        await makeFolders(anna, ['Sent', 'Trash', 'Archive']);
        await makeFolders(ben, ['Sent']);
        await deliver(anna, [
          inventedMail(
            from: 'Ben Brandt <$ben>',
            to: anna,
            subject: 'The hut',
            body: 'Who brings the cheese?\r\n',
          ),
        ]);
      });
      await app.createVault();
      await app.start();
      await app.unlock();
      await app.settle();

      // The account, with servers that nobody knows.
      await app.run(AppAction.openAccount);
      await app.settle();
      await tester.ensureVisible(find.byType(MailRow));
      await app.settle();
      await tester.tap(find.byType(MailRow));
      await app.settle();
      await tester.enterText(_field('Email address'), anna);
      await tester.enterText(_field('Password'), 'wrong');
      await tester.tap(find.text('Sign in'));
      await app.until(() => find.text('Enter by hand').evaluate().isNotEmpty);
      await tester.tap(find.text('Enter by hand'));
      await app.settle();
      String at(MailServer server) => '${server.host}:${server.port}';
      await tester.enterText(
        _field('Server for receiving (IMAP)'),
        at(server('IMAPS')),
      );
      await tester.enterText(
        _field('Server for sending (SMTP)'),
        at(server('SMTPS')),
      );
      await tester.tap(find.text('Sign in').last);
      await app.until(
        () =>
            _said('does not accept address and password').evaluate().isNotEmpty,
      );
      // Back to the password, twice.
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.bySemanticsLabel('Back').last);
        await app.settle();
      }
      await tester.enterText(_field('Password'), password);
      await tester.tap(find.text('Sign in'));
      await app.until(() => find.text('Enter by hand').evaluate().isNotEmpty);
      await tester.tap(find.text('Enter by hand'));
      await app.settle();
      await tester.enterText(
        _field('Server for receiving (IMAP)'),
        at(server('IMAPS')),
      );
      await tester.enterText(
        _field('Server for sending (SMTP)'),
        at(server('SMTPS')),
      );
      await tester.tap(find.text('Sign in').last);
      await app.until(
        () => find
            .descendant(
              of: find.byType(MailAccountsDialog),
              matching: find.text('Connected'),
            )
            .evaluate()
            .isNotEmpty,
      );
      await app.picture('mail-real-account');
      for (var i = 0; find.byType(AppDialog).evaluate().isNotEmpty; i++) {
        if (i > 4) fail('the dialogs do not close');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }

      // The mail is there as a conversation.
      await app.until(() => find.byType(MailTile).evaluate().isNotEmpty);
      await app.until(() => _said('Who brings').evaluate().isNotEmpty);
      await tester.tap(find.byType(MailTile));
      await app.until(
        () => find
            .descendant(
              of: find.byType(AppMailCard),
              matching: _said('Who brings the cheese?'),
            )
            .evaluate()
            .isNotEmpty,
      );
      // Most mail is only read, so the field comes with a press.
      await app.press('Answer');
      Future<List<String>> headsIn(String user, String folder) async =>
          (await tester.runAsync(() async {
            final session = await imap(user);
            try {
              final opened = await session.select(folder);
              final uids = await session.uidsBetween(1, opened.uidNext);
              if (uids.isEmpty) return const <String>[];
              final heads = await session.heads(uids, longest: 100000);
              return [for (final one in heads.values) utf8.decode(one)];
            } finally {
              session.close();
            }
          }))!;

      // The servers and the queue work in real time, the widgets do not.
      Future<List<String>> folderHolds(String user, String name, int n) async {
        var there = await headsIn(user, name);
        for (var i = 0; there.length != n && i < 150; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          there = await headsIn(user, name);
        }
        expect(there, hasLength(n), reason: '$name in the end');
        return there;
      }

      // An answer, which Ben gets in the same thread.
      await tester.enterText(
        find.descendant(
          of: find.byType(AppComposer),
          matching: find.byType(EditableText),
        ),
        'I bring it, Käse und alles',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.until(
        () => find.text('Goes out in a moment').evaluate().isNotEmpty,
      );
      await app.until(
        () =>
            find.byType(AppMailCard).evaluate().length == 2 &&
            find.text('Goes out in a moment').evaluate().isEmpty &&
            find.text('Is being sent').evaluate().isEmpty &&
            find.text('Waits for a connection').evaluate().isEmpty,
      );
      final got = await folderHolds(ben, 'INBOX', 1);
      expect(got.single, contains('Subject: Re: The hut'));
      expect(got.single.toLowerCase(), contains('in-reply-to:'));
      expect(find.text('Not sent'), findsNothing);
      await app.picture('mail-real-conversation');

      // The copy for Anna herself, which the app puts there.
      await folderHolds(anna, 'Sent', 1);

      // Closed and opened again, everything is where it was.
      await app.lock();
      await app.unlock();
      await app.settle();
      await app.until(() => find.byType(AppMailCard).evaluate().length == 2);

      // Ben answers, and the same conversation has it.
      await tester.runAsync(
        () => deliver(anna, [
          inventedMail(
            from: 'Ben Brandt <$ben>',
            to: anna,
            subject: 'Re: The hut',
            body: 'Wonderful\r\n',
          ),
        ]),
      );
      await app.until(() => find.byType(AppMailCard).evaluate().length == 3);
      expect(find.byType(MailTile), findsOneWidget);

      // All of it goes to the trash, on the server too.
      await tester.tap(find.byType(MailTile), buttons: 2);
      await app.settle();
      await tester.tap(find.text('Move to trash'));
      await app.settle();
      await app.until(() => find.byType(MailTile).evaluate().isEmpty);
      await folderHolds(anna, 'Trash', 3);
      expect(await headsIn(anna, 'INBOX'), isEmpty);
      // With the lock every connection ends, and nothing waits any more.
      await app.lock();
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
