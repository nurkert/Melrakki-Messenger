// SPDX-License-Identifier: AGPL-3.0-or-later
/// Reads every mail of the corpus. What its HTML shows is asked elsewhere: here
/// it has to come out exactly as it went in.
library;

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

import '../corpus/attacks.dart';
import '../corpus/corpus.dart';
import '../corpus/hostile.dart';
import '../corpus/ordinary.dart';
import '../support/reading.dart';

/// Markup that is only shown as source once it is looked at.
const _brokenAsHtml = {
  'one hundred thousand nested elements',
  'huge style sheet',
};

void main() {
  for (final (name, mails) in [('hostile', hostile), ('ordinary', ordinary)]) {
    test('$name: ${mails.length} mails', () {
      expect(mails.length, greaterThan(200));
      for (final mail in mails) {
        final read = readContent(mail.raw);
        if (mail.fallback && !_brokenAsHtml.contains(mail.name)) {
          expect(read, isA<SourceOnly>(), reason: mail.name);
          expect(read.head!.sender!.address, 'news@lantern.example');
          continue;
        }
        expect(read, isA<MailContent>(), reason: mail.name);
        final content = read as MailContent;
        expect(content.warnings, {
          if (mail.name == 'header injection in the subject')
            MailWarning.hiddenCharacters,
        }, reason: mail.name);
        if (mail.html case final html?) {
          expect(htmlOf(content), html, reason: mail.name);
        }
        if (mail.html == null) {
          for (final shown in mail.shows) {
            expect(shownWords(content), contains(shown), reason: mail.name);
          }
        }
      }
    });
  }

  test('the HTML of every probe comes out as it was', () {
    final all = attacks.values.expand((probes) => probes);
    expect(all.length, greaterThan(1000));
    for (final probe in all) {
      expect(htmlOf(readContent(mime(probe)) as MailContent), probe);
    }
  });

  Mail named(String name) =>
      [...hostile, ...ordinary].singleWhere((mail) => mail.name == name);

  test('the parts of the mails with more than one', () {
    MailContent read(String name) =>
        readContent(named(name).raw) as MailContent;

    expect(read('encoded subject').head.subject, 'Grüße aus Köln');
    expect(read('header injection in the subject').head.subject, 'Hi Bcc: spy');

    final alternative = read('alternative prefers HTML');
    expect(shownWords(alternative), isNot(contains('PLAIN')));
    expect(alternative.plain, 'PLAIN');
    expect(alternative.files, isEmpty);

    final picture = read('inline picture');
    expect(picture.pictureOf('pic@x')!.place, FilePlace.inText);

    final attached = read('attachment').files.single;
    expect((attached.name, attached.type), ('Invoice.pdf', 'application/pdf'));
    expect(attached.path, '2');

    final forwarded = read('forwarded mail as attachment').files.single;
    expect(forwarded.kind, FileKind.mail);

    final invitation = read('calendar invitation').invitations.single;
    expect(invitation.method, 'REQUEST');
    expect(invitation.data, 'BEGIN:VCALENDAR\nEND:VCALENDAR');
    expect(invitation.file.name, 'invite.ics');

    final path = read('attachment name with a path').files.single;
    expect(path.name, 'config');
    expect(path.hasOddName, isTrue);

    expect(read('svg as inline image').pictureOf('a'), isNull);
    expect(read('markup split over two parts').body, hasLength(2));
  });
}
