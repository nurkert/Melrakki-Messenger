// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

import '../support/random_mails.dart';
import '../support/reading.dart';

void main() {
  test('the headers as the store keeps them', () {
    final raw = mailOf(
      'From: Ann <ann@example.org>\nTo: b@example.org, nobody\nCc: c@example.org\n'
      'Subject: Hi\nDate: Tue, 01 Dec 2026 10:00:00 +0100\nMessage-ID: <1@example.org>\n\n',
    );
    final mail = readHeadOnly(raw)!.toNewMail(
      head: raw,
      size: 1000,
      received: DateTime.utc(2026, 12, 2),
      providerId: '7',
    );
    expect(mail.from, MailAddress.of('ann@example.org', 'Ann'));
    expect(mail.to, [MailAddress.of('b@example.org')]);
    expect(mail.cc, [MailAddress.of('c@example.org')]);
    expect(
      (mail.subject, mail.messageId, mail.size),
      ('Hi', '1@example.org', 1000),
    );
    expect(mail.written, DateTime.utc(2026, 12, 1, 9));
    final two = mailOf('From: a@example.org\nFrom: b@example.net\n\n');
    expect(
      readHeadOnly(two)!
          .toNewMail(head: two, size: 1, received: DateTime.utc(2026))
          .from,
      isNull,
    );
  });

  test('what decides about the lane of a mail', () {
    MailLinks links(String headers) =>
        readHeadOnly(mailOf('From: ann@example.org\n$headers\n\n'))!.links;
    final answer = links(
      'References: <1@x> <2@x> <1@x>\nIn-Reply-To: <3@x>\n'
      'Reply-To: ann@EXAMPLE.org, Help <help@B\u00DCCHER.example>, nobody\n'
      'List-Id: Talk <talk.example>\nList-Post: <mailto:talk@lists.example>',
    );
    // The last place of an ID counts.
    expect(answer.references, ['2@x', '1@x', '3@x']);
    expect((answer.listId, answer.listName), ('talk.example', 'Talk'));
    // The sender is known already.
    expect(answer.answersTo, [
      'help@xn--bcher-kva.example',
      'talk@lists.example',
    ]);
    final none = links('Subject: x');
    expect([...none.references, ...none.answersTo, ?none.listId], isEmpty);
    final many = links(
      'References:${[for (var i = 0; i < 300; i++) ' <$i@x>'].join('\n')}\n'
      'Reply-To: ${[for (var i = 0; i < 30; i++) '$i@example.net'].join(', ')}',
    );
    expect(many.references, hasLength(MailLimits.references));
    expect((many.references.first, many.references.last), ('0@x', '299@x'));
    expect(many.answersTo, hasLength(MailLimits.answersTo));
    expect(
      MailLinks(listId: 'x' * 256, references: ['', 'a\nb']).listId,
      isNull,
    );
  });

  test('the first words are those of the sender', () {
    String? preview(String mail) => contentOf(mail).preview;
    expect(
      preview('Subject: x\n\nAnn wrote:\n> Lunch?\nYes\n-- \nBob')!.trim(),
      'Yes',
    );
    expect(preview('Subject: x\n\n> only a quote')!.trim(), '> only a quote');
    expect(preview('Content-Type: text/html\n\n<p>x</p>'), isNull);
    expect(
      preview('Subject: x\n\n${'word ' * 100000}')!.length,
      lessThan(4 * MailLimits.preview),
    );
  });

  test('every file of a mail at random can be stored', () {
    for (var seed = 0; seed < 2000; seed++) {
      final read = readContent(randomMail(seed));
      read.head?.toNewMail(
        head: randomMail(seed),
        size: 1,
        received: DateTime.utc(2026),
      );
      if (read is! MailContent) continue;
      expect(read.parts, hasLength(read.files.length));
      for (final (i, part) in read.parts.indexed) {
        expect(part.name, read.files[i].name, reason: 'seed $seed');
        expect(part.path, read.files[i].path);
      }
      read.preview;
    }
  });
}
