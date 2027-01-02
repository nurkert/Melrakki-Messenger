// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Another mailbox, and moves that are taken back, against real servers. Needs
// sh tool/with_mail_server.sh.
@Timeout(Duration(minutes: 2))
library;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

/// Both servers here have one name, and another port does not make another
/// mailbox. Another name of the user does, however the server takes it.
MailSettings _asAnother(String user, MailServer incoming) => MailSettings(
  userName: user.toUpperCase(),
  incoming: incoming,
  outgoing: server('SMTPS'),
);

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  late MailStorage storage;
  late VaultMailDesk desk;
  late String user;
  setUp(() async {
    user = someone('review');
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    desk = await openDesk(storage);
    addTearDown(() => desk.close());
  });
  Future<int> countAt(String folder, {String at = 'dovecot'}) async =>
      (await stateOf(user, folder, server: at)).length;
  Future<List<String>> subjectsAt(String folder, MailServer at) async {
    final session = await imap(user, at: at);
    final opened = await session.select(folder);
    final heads = opened.count == 0
        ? const <int, List<int>>{}
        : await session.heads([
            for (final one in await session.mailsAt(1, opened.count)) one.uid!,
          ], longest: 20000);
    session.close();
    return [
      for (final head in heads.values)
        RegExp(r'Subject: (.*)\r').firstMatch(String.fromCharCodes(head))![1]!,
    ];
  }

  test('after other servers no mail is touched that nobody has seen', () async {
    final old = server('OLD_IMAPS'), next = server('IMAPS');
    for (final at in [old, next]) {
      await makeFolders(user, ['Sent', 'Trash', 'Junk'], at: at);
    }
    await deliver(user, [
      inventedMail(to: user, subject: 'Advert', from: 'shop@example.net'),
    ], at: old);
    await deliver(user, [
      inventedMail(to: user, subject: 'Contract', from: 'boss@example.com'),
    ], at: next);
    for (final name in ['dovecot', 'old']) {
      await control('uidvalidity', {
        'user': user, 'folder': 'INBOX', 'value': 7, 'server': name, //
      });
    }
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user, incoming: old),
      confirmed: typedHere,
    );
    await comes('the advert', () => desk.talks.length == 1);
    await desk.changeServers(
      account.id,
      _asAnother(user, next),
      confirmed: typedHere,
    );
    await comes(
      'the connection',
      () => desk.accounts.single.state == MailAccountState.online,
    );
    await Future<void>.delayed(const Duration(seconds: 6));
    final seen = [for (final talk in desk.talks) talk.newest.subject];
    final advert = desk.talks
        .where((one) => one.newest.subject == 'Advert')
        .firstOrNull;
    if (advert != null) {
      final talk = await desk.openTalk(advert.id);
      await talk.putAway(MailShelf.trash);
      await Future<void>.delayed(const Duration(seconds: 6));
      await talk.close();
    }
    expect(
      await subjectsAt('INBOX', next),
      ['Contract'],
      reason:
          'the app showed $seen, the trash has '
          '${await subjectsAt('Trash', next)}',
    );
    expect(seen, contains('Contract'));
  });

  test(
    'undo after the move brings both copies back to their folders',
    () async {
      final at = server('IMAPS');
      await makeFolders(user, ['Sent', 'Trash', 'Junk', 'Work'], at: at);
      await deliver(user, [inventedMail(to: user, subject: 'Plan')], at: at);
      // Another program has copied it, as with a label.
      final session = await imap(user, at: at);
      await session.select('INBOX');
      await session.copy(1, 'Work');
      session.close();
      await desk.addAccount(
        address: user,
        password: password,
        settings: settingsOf(user, incoming: at),
        confirmed: typedHere,
      );
      await comes('the mail', () => desk.talks.length == 1);
      // Somebody has looked into the folder, so it is known there too.
      await desk.lookForFolders();
      final work = await desk.openFolder(
        (await desk.folders())
            .singleWhere((one) => one.kind == MailFolderKind.own)
            .id,
      );
      await comes('it there', () => work.mails.length == 1);
      final talk = await desk.openTalk(desk.talks.single.id);
      final step = await talk.putAway(MailShelf.trash);
      await comes('the trash', () async => await countAt('Trash') == 2);
      await step.takeBack();
      await comes('back', () async => await countAt('Trash') == 0);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect((await countAt('INBOX'), await countAt('Work')), (1, 1));
    },
  );

  /// With one mail in the inbox, read through [proxy].
  Future<(MailTalk, String)> begin(Fault proxy, String at) async {
    final real = server(at);
    await makeFolders(user, ['Sent', 'Trash', 'Junk', 'Archive'], at: real);
    await deliver(user, [inventedMail(to: user, subject: 'Plan')], at: real);
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user, incoming: serverAt(proxy.port)),
      confirmed: typedHere,
    );
    await comes('the mail', () => desk.talks.length == 1);
    await comes(
      'the trash',
      () async => (await desk.boxOf(account.id).folders()).any(
        (one) => one.role == FolderRole.trash && one.uidNext != null,
      ),
    );
    return (desk.talks.single, account.id);
  }

  for (final (at, name, verb) in [
    ('IMAPS', 'dovecot', 'MOVE'),
    ('OLD_IMAPS', 'old', 'COPY'),
  ]) {
    for (final (shelf, folder) in [
      (MailShelf.trash, 'Trash'),
      (MailShelf.spam, 'Junk'),
      (MailShelf.archive, 'Archive'),
    ]) {
      for (final isDone in [true, false]) {
        test('undo after the line broke: ${shelf.name} at $name, '
            '${isDone ? 'done' : 'not done'}', () async {
          final to = at == 'IMAPS' ? 'imaps' : 'oldImaps';
          final proxy = await Fault.open({'to': to});
          addTearDown(proxy.shut);
          final (talk, account) = await begin(proxy, at);
          final box = desk.boxOf(account);
          // From here on the answer to the move is lost, or the move itself.
          await proxy.change({'to': to, isDone ? 'muteOn' : 'cutOn': verb});
          await proxy.cut();
          await comes(
            'the connection',
            () => desk.accounts.single.state == MailAccountState.online,
          );
          final open = await desk.openTalk(talk.id);
          addTearDown(open.close);
          final step = await open.putAway(shelf);
          if (isDone) {
            await comes(
              'the move at the server',
              () async => await countAt(folder, at: name) == 1,
            );
          } else {
            await comes(
              'the lost move',
              () async => (await proxy.records()).any(
                (one) => '${one['heard']}'.contains(verb),
              ),
            );
          }
          // Nobody gets through while the user takes it back.
          await proxy.change({'to': to, 'cutDown': 1});
          await proxy.cut();
          await comes('that nobody knows it', () async {
            final entries = await box.entries();
            return entries.isNotEmpty &&
                entries.every((one) => one.state == EntryState.unknown);
          });
          await step.takeBack();
          expect((await box.entries()).length, 2);
          await proxy.change({'to': to});
          await comes(
            'the end of the queue',
            () async => (await box.entries()).isEmpty,
          );
          Future<List<List<String>>> there(String folder) async => [
            for (final flags in await stateOf(user, folder, server: name))
              if (!flags.any((one) => one.toLowerCase().contains('deleted')))
                flags,
          ];
          await comes(
            'it in the inbox',
            () async => (await there('INBOX')).length == 1,
          );
          expect(await there(folder), isEmpty);
          final flags = (await there('INBOX')).single;
          expect(flags.where((one) => one.contains('Junk')), isEmpty);
          await comes('it on the screen', () => desk.talks.length == 1);
        });
      }
    }
  }

  test('what waits finds its mail at the next server by its content', () async {
    final old = server('OLD_IMAPS'), next = server('IMAPS');
    final mails = [
      for (final subject in ['Keep', 'Throw'])
        inventedMail(to: user, subject: subject, from: '$subject@example.net'),
    ];
    for (final at in [old, next]) {
      await makeFolders(user, ['Sent', 'Trash', 'Junk'], at: at);
    }
    // The same numbers stand for the other mail.
    await deliver(user, mails, at: old);
    await deliver(user, mails.reversed.toList(), at: next);
    for (final name in ['dovecot', 'old']) {
      await control('uidvalidity', {
        'user': user, 'folder': 'INBOX', 'value': 7, 'server': name, //
      });
    }
    final proxy = await Fault.open({'to': 'oldImaps'});
    addTearDown(proxy.shut);
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user, incoming: serverAt(proxy.port)),
      confirmed: typedHere,
    );
    await comes('both', () => desk.talks.length == 2);
    final ids = {for (final talk in desk.talks) talk.id};
    await proxy.change({'to': 'oldImaps', 'cutDown': 1});
    await proxy.cut();
    await comes(
      'the end of the line',
      () => desk.accounts.single.state != MailAccountState.online,
    );
    final talk = await desk.openTalk(
      desk.talks.firstWhere((one) => one.newest.subject == 'Throw').id,
    );
    await talk.putAway(MailShelf.trash);
    await talk.close();
    await desk.changeServers(
      account.id,
      _asAnother(user, next),
      confirmed: typedHere,
    );
    await comes('it there', () async => await countAt('Trash') == 1);
    expect(await subjectsAt('Trash', next), ['Throw']);
    expect(await subjectsAt('INBOX', next), ['Keep']);
    await comes(
      'the end of the queue',
      () async => (await desk.boxOf(account.id).entries()).isEmpty,
    );
    // A reading that began before the move can still bring it for a moment.
    await comes('the other alone', () => desk.talks.length == 1);
    // The mail that stayed is the one that was there before.
    expect(ids, contains(desk.talks.single.id));
    expect(desk.talks.single.count, 1);
  });
}
