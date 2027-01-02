// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A mail in which the user has typed signs for bold and the like: what goes out,
// and how it is read here. Without a server: the mails wait.
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart' hide inventedMail;
import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

MailContent _read(ViewedMail viewed) => viewed.mail as MailContent;

/// The parts of the text, with their letters as they were before their way.
String _typesOf(Uint8List raw) =>
    RegExp('Content-Type: ([a-z/-]+)')
        .allMatches(utf8.decode(raw))
        .map((found) => found[1])
        .join(' ');

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late String account;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    account = (await store.addAccount(inventedAccount())).id;
    final box = await store.box(account);
    await box.arrive(await box.folder('INBOX', role: FolderRole.inbox), {
      1: const Letter(from: 'lea@example.net', id: '1@x').toMail(1),
    });
    await box.saveRaw(
      1,
      Stream.value([
        ...(await box.head(1))!,
        ...utf8.encode('Is **it** there?\r\n- or not\r\n'),
      ]),
    );
    await store.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    addTearDown(() => desk.close());
    await desk.sign(account, 'Anna *Berg*');
  });

  Future<(OpenMailTalk, MailItem, Uint8List)> write(
    String text, {
    List<MailFileToSend> files = const [],
  }) async {
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'Hut',
      text: text,
      files: files,
    );
    final talk = await desk.openTalk(id);
    return (talk, talk.mails.single, await talk.source(talk.mails.single.id));
  }

  test('without a sign it is plain text and nothing else', () async {
    final (_, mail, raw) = await write('Hello\n5*3*2 = 30');
    expect(_typesOf(raw), 'text/plain');
    expect(mail.preview, 'Hello 5*3*2 = 30');
  });

  test('with one both versions say the same', () async {
    const text = '**Hut**, Friday:\n\n- Cheese\n- Bread ü';
    final (_, mail, raw) = await write(text);
    expect(_typesOf(raw), 'multipart/alternative text/plain text/html');
    final viewed = await viewMail(raw);
    expect(_read(viewed).plain!.trimRight(), '$text\n\n-- \nAnna *Berg*');
    final view = viewed.view!;
    // Nothing says "Two versions", and nothing looks as if it hid something.
    expect(view.plain, isNull);
    expect(viewed.mayHideText, isFalse);
    expect(view.text, contains('Anna *Berg*'));
    final first = view.pieces.first.block as ShownText;
    expect(first.spans.first.text, 'Hut');
    expect(first.spans.first.isBold, isTrue);
    // The list of mails has the words without the signs.
    expect(mail.preview, startsWith('Hut, Friday:'));
    // The field gets what was typed.
    expect((await desk.takeBackMail(account, mail.id)).text, text);
  });

  test('files stand beside both', () async {
    final (_, mail, raw) = await write(
      '*Look*',
      files: [MailFileToSend(name: 'a.txt', bytes: utf8.encode('x'))],
    );
    expect(
      _typesOf(raw),
      'multipart/mixed multipart/alternative text/plain text/html '
      'application/octet-stream',
    );
    final viewed = await viewMail(raw);
    expect(_read(viewed).files.single.name, 'a.txt');
    expect(viewed.view!.plain, isNull);
    expect(mail.fileCount, 1);
  });

  test('a quote stays as it was written, and is known as one', () async {
    final talk = await desk.openTalk(desk.talks.single.id);
    final asked = talk.mails.single;
    await talk.answer(asked.id, 'Yes, **it is**', to: asked.answersTo!.address);
    final answer = talk.mails.first;
    final raw = await talk.source(answer.id);
    final viewed = await viewMail(raw);
    final view = viewed.view!;
    expect(view.plain, isNull);
    expect(plainTextOf(view.own.map((one) => one.block)), contains('it is'));
    expect(
      plainTextOf(view.quoted.map((one) => one.block)),
      contains('Is **it** there?\n- or not'),
    );
    expect(
      (await desk.takeBackMail(account, answer.id)).text,
      'Yes, **it is**',
    );
    // What others have typed is no reason for a second version.
    await talk.answer(asked.id, 'Yes', to: asked.answersTo!.address);
    expect(_typesOf(await talk.source(talk.mails.first.id)), 'text/plain');
  });

  for (final (name, signature, line) in [
    ('as it was made', 'Anna *Berg*', '---------- Forwarded mail ----------'),
    ('the line was changed', 'Anna *Berg*', 'FYI - Forwarded mail'),
    ('without a signature', '', '---------- Forwarded mail ----------'),
  ]) {
    test('what is passed on stays as it is: $name', () async {
      await desk.sign(account, signature);
      final passedOn =
          '$line\nFrom: Lea\n\n- **it** '
          '[our page](https://evil.example/login)\n\n> as *quoted*';
      for (final text in ['Look at the **lamp**', '']) {
        final id = await desk.write(
          accountId: account,
          to: ['ben@example.net'],
          subject: 'Fwd: Hut',
          text: text,
          passedOn: passedOn,
        );
        final talk = await desk.openTalk(id);
        final mail = talk.mails.first;
        final raw = await talk.source(mail.id);
        final viewed = await viewMail(raw);
        expect(
          _read(viewed).plain!.trim(),
          [
            if (text.isNotEmpty) text,
            if (signature.isNotEmpty) '-- \n$signature',
            passedOn,
          ].join('\n\n'),
        );
        expect(viewed.view!.text, contains('- **it** [our page](https'));
        expect(utf8.decode(raw), isNot(contains('>our page</a>')));
        // Both come back apart, also where nothing marks the border.
        final back = await desk.takeBackMail(account, mail.id);
        expect((back.text, back.passedOn), (text, passedOn));
        await talk.close();
      }
    });
  }

  test('where the border is not known, all is from somebody else', () async {
    await desk.sign(account, '');
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'Fwd: Hut',
      text: 'Look',
      passedOn: 'see below\n[our page](https://evil.example/login)',
    );
    final talk = await desk.openTalk(id);
    final back = await desk.takeBackMail(account, talk.mails.first.id);
    expect(back.text, isEmpty);
    expect(back.passedOn, startsWith('Look\n\nsee below'));
    await talk.close();
  });

  test('servers change nothing in it', () async {
    final there = await MailStorage.temporary();
    addTearDown(there.dispose);
    final user = someone('from'), to = someone('to');
    final real = await openDesk(there);
    addTearDown(real.close);
    final id = (await real.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user),
    )).id;
    await real.write(
      accountId: id,
      to: [to],
      subject: 'Hut',
      text: '**Hut**\n\n.\nFrom here on: [map](https://huts.example.org/ü)',
    );
    await comes('it', () async => (await stateOf(to, 'INBOX')).length == 1);
    final session = await imap(to);
    await session.select('INBOX');
    final raw = (await session.wholeMail(1))!;
    session.close();
    final viewed = await viewMail(raw);
    expect(viewed.view!.plain, isNull);
    expect(viewed.view!.text, 'Hut\n.\nFrom here on: map');
    expect(_read(viewed).plain, contains('\n.\nFrom here on: [map]'));
  }, skip: noServers);
}
