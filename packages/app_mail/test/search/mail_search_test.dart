// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' hide TextMark;
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/search_world.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

void main() {
  late SearchWorld world;

  Future<void> begin({List<String> people = const ['anna']}) async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    world = await SearchWorld.begin(storage, people: people);
    addTearDown(() => world.desk.close());
  }

  /// A found text with its marks in brackets.
  String lit(String text, List<TextMark> marks) {
    var result = text;
    for (final mark in marks.reversed) {
      result = result.replaceRange(mark.end, mark.end, ']');
      result = result.replaceRange(mark.start, mark.start, '[');
    }
    return result;
  }

  test(
    'finds a mail by its subject, its sender, its words and its files',
    () async {
      await begin();
      await world.mail(
        'The garden in spring',
        words: 'Please bring the ladder, the plums are ripe.',
        from: 'Lea Berg <lea@garden.example>',
        files: ['Pflanzplan-2026.pdf'],
      );
      await world.mail('Nothing of it', words: 'Something else');
      await world.ready();
      for (final (text, place, shown) in [
        ('gard', MailFoundPlace.sender, 'lea@[gard]en.example'),
        (
          'ladder',
          MailFoundPlace.words,
          'Please bring the [ladder], the plums are ripe.',
        ),
        ('lea', MailFoundPlace.sender, '[Lea] Berg'),
        ('pflanz', MailFoundPlace.file, '[Pflanz]plan-2026.pdf'),
        (
          'spring',
          MailFoundPlace.words,
          'Please bring the ladder, the plums are ripe.',
        ),
        // Each word somewhere else.
        (
          'spring berg ladder',
          MailFoundPlace.words,
          'Please bring the [ladder], the plums are ripe.',
        ),
      ]) {
        final [hit] = await world.hits(text);
        expect(hit.mail.subject, 'The garden in spring', reason: text);
        expect(hit.found.place, place, reason: text);
        expect(lit(hit.found.text, hit.found.marks), shown, reason: text);
      }
      final [hit] = await world.hits('gard');
      expect(
        lit(hit.mail.subject, hit.found.subjectMarks),
        'The [gard]en in spring',
      );
      expect(hit.talk.address, 'lea@garden.example');
      expect(hit.talk.newest.id, hit.mail.id);
      expect(await world.found('ladder nothing'), isEmpty);
    },
  );

  test('another mailbox takes along what was only in the former one', () async {
    await begin();
    await world.mail('Kept', words: 'a ladder');
    final thrown = await world.mail('Thrown', words: 'a plum', path: 'Trash');
    await world.ready();
    final box = world.box();
    final trash = await world.desk.openFolder(
      '${world.desk.accounts.single.id}:${await world.folder('Trash')}',
    );
    addTearDown(trash.close);
    await trash.find(SearchQuery('plum'));
    expect([for (final mail in trash.mails) mail.subject], ['Thrown']);

    expect(await box.belongTo('another mailbox'), isTrue);
    await comes('nothing of it is in the folder', () => trash.mails.isEmpty);
    expect(await world.found('ladder'), ['Kept']);
    // The mail comes from there too, and is one.
    for (final path in ['INBOX', 'Trash', 'Junk']) {
      await box.folder(path);
    }
    await box.arrive(await world.folder('INBOX'), {
      77: const Letter(
        from: 'Bob <bob@example.net>',
        subject: 'Kept',
      ).toMail(1),
    });
    await world.ready();
    expect(await world.found('ladder'), ['Kept']);

    await box.forgetLost(DateTime.now().add(const Duration(minutes: 1)));
    await world.ready();
    expect(await world.found('ladder'), ['Kept']);
    expect(await box.words.said([thrown]), isEmpty);
    await world.close();
    await world.storage.inspect('mail_1', (db) async {
      expect(
        [for (final row in await db.query('words')) row['text']],
        ['a ladder'],
      );
    });
    await world.open();
  });

  test('a long mail shows the place of the word', () async {
    await begin();
    await world.mail('Long', words: '${'word ' * 1500}needle ${'more ' * 300}');
    await world.ready();
    final [hit] = await world.hits('needle');
    expect(hit.found.text.length, lessThan(310));
    expect(lit(hit.found.text, hit.found.marks), startsWith('…word word '));
    expect(lit(hit.found.text, hit.found.marks), contains('[needle] more'));
  });

  test('a mail is found at once by its head, and by its words once they are '
      'read', () async {
    await begin();
    final mail = await world.mail('Subject only', isRead: false);
    await world.ready();
    expect(await world.found('subject'), ['Subject only']);
    expect(await world.found('ladder'), isEmpty);
    await world.box().saveContent(mail, preview: '', words: 'a ladder');
    await world.ready();
    expect(await world.found('ladder'), ['Subject only']);
  });

  test('what was read before there was an index gets its words from the bytes '
      'that are here', () async {
    await begin();
    final box = world.box();
    final mail = await world.mail('From before', isRead: false);
    final head = (await box.head(mail))!;
    await box.saveRaw(
      mail,
      Stream.value([
        ...head,
        ...utf8.encode(
          'My own ladder\r\n\r\nOn Monday Ann wrote:\r\n> a secret plum\r\n',
        ),
      ]),
    );
    await box.saveContent(mail, preview: 'My own');
    final absent = await world.mail('Without bytes', words: 'unused');
    await world.ready();
    await world.close();
    await world.storage.inspect('mail_1', (db) async {
      await db.execute('DELETE FROM words');
      await db.execute('DELETE FROM search_index');
    });
    await world.open();
    await world.ready();
    expect(await world.found('ladder'), ['From before']);
    expect(await world.found('secret'), isEmpty, reason: 'only quoted');
    expect(await world.found('without'), ['Without bytes']);
    expect((await world.box().words.said([absent]))[absent]!.words, isNull);
  });

  test(
    'spam, the trash and false mails are found in their place only',
    () async {
      await begin();
      final box = world.box();
      await world.mail('Kept plum');
      await world.mail('Spam plum', path: 'Junk');
      await world.mail('Trash plum', path: 'Trash');
      final bad = await world.mail(
        'False plum',
        from: 'Bank <info@bank.example>',
      );
      await box.saveVerdict(
        bad,
        SenderVerdict(VerdictResult.failed, checked: DateTime.now()),
      );
      await world.ready();
      expect(await world.found('plum'), ['Kept plum']);
      for (final (path, subject) in [
        ('Junk', 'Spam plum'),
        ('Trash', 'Trash plum'),
      ]) {
        final id =
            '${world.desk.accounts.single.id}:${await world.folder(path)}';
        final open = await world.desk.openFolder(id);
        await world.mail('Other $path', path: path);
        await world.ready();
        await open.find(SearchQuery('plum'));
        expect([for (final mail in open.mails) mail.subject], [subject]);
        expect(open.foundIn(open.mails.single.id)!.subjectMarks, hasLength(1));
        expect(open.hasOlder, isFalse, reason: 'no server is asked');
        await open.find(null);
        expect(open.mails, hasLength(2));
        expect(open.foundIn(open.mails.first.id), isNull);
        await open.close();
      }
      final unclear = (await box.conversations.mail(bad))!.conversationId;
      final talk =
          '${MailTalk.idPrefix}${world.desk.accounts.single.id}:$unclear';
      final inTalk = await world.search.findIn(talk, SearchQuery('plum'));
      expect([for (final one in inTalk.mails) one.id], ['$bad']);
    },
  );

  test('a conversation finds its own mails, also after it was joined and '
      'separated', () async {
    await begin();
    final one = await world.mail('A plum', from: 'Lea <lea@a.example>');
    final other = await world.mail('B plum', from: 'Kim <kim@b.example>');
    await world.mail('C plum', from: 'Max <max@c.example>');
    await world.ready();
    await world.desk.readNow();
    String talkOf(String address) => world.desk.talks
        .firstWhere((talk) => talk.addresses.contains(address))
        .id;
    Future<List<String>> inTalk(String id) async => [
      for (final mail in (await world.search.findIn(
        id,
        SearchQuery('plum'),
      )).mails)
        mail.id,
    ];
    expect(await inTalk(talkOf('lea@a.example')), ['$one']);
    final back = await world.desk.joinTalks([
      talkOf('lea@a.example'),
      talkOf('kim@b.example'),
    ]);
    // Nothing had to be written anew for it.
    expect(await inTalk(talkOf('kim@b.example')), ['$other', '$one']);
    await back();
    expect(await inTalk(talkOf('kim@b.example')), ['$other']);
  });

  test('one of very many addresses finds the same', () async {
    await begin();
    final ids = <String>[];
    for (var i = 0; i < 30; i++) {
      ids.add(
        '${await world.mail('T$i', words: i.isEven ? 'plum' : 'pear', from: 'Shop <info$i@example.com>')}',
      );
      await world.mail('O$i', words: 'plum', from: 'P$i <p$i@other.example>');
    }
    await world.ready();
    await world.desk.readNow();
    final talk = world.desk.talks.firstWhere((one) => one.addresses.length > 9);
    final found = await world.search.findIn(talk.id, SearchQuery('plum'));
    expect(
      [for (final one in found.mails) one.id],
      [for (var i = 28; i >= 0; i -= 2) ids[i]],
    );
    final reach = await world.search.reachOf(talk.id);
    expect(reach.since, found.mails.last.time);
  });

  test(
    'a mail that turns out to be false leaves its conversation here too',
    () async {
      await begin();
      final box = world.box();
      await world.mail('A plum', from: 'Lea <lea@a.example>');
      final bad = await world.mail('B plum', from: 'Lea <lea@a.example>');
      await world.ready();
      Future<List<String>> inTalkOf(int mail) async {
        final talk = (await box.conversations.mail(mail))!.conversationId;
        final found = await world.search.findIn(
          '${MailTalk.idPrefix}${world.desk.accounts.single.id}:$talk',
          SearchQuery('plum'),
        );
        return [for (final one in found.mails) one.id];
      }

      expect(await inTalkOf(bad), hasLength(2));
      await box.saveVerdict(
        bad,
        SenderVerdict(VerdictResult.failed, checked: DateTime.now()),
      );
      await world.ready();
      expect(await inTalkOf(bad), ['$bad']);
      expect(await inTalkOf(bad - 1), ['${bad - 1}']);
    },
  );

  test('pages of several accounts have every mail once, by time', () async {
    await begin(people: ['anna', 'ben']);
    final random = Random(20270102);
    final start = DateTime.utc(2026, 12);
    for (var i = 0; i < 90; i++) {
      await world.mail(
        'plum $i',
        account: random.nextInt(5) == 0 ? 1 : 0,
        // Often several in one moment.
        received: start.add(Duration(minutes: random.nextInt(40))),
        path: random.nextInt(4) == 0 ? 'Junk' : 'INBOX',
      );
    }
    await world.ready();
    for (final limit in [1, 7, 30, 200]) {
      final all = <MailHit>[];
      MailSearchCursor? after;
      do {
        final page = await world.search.find(
          SearchQuery('plum'),
          after: after,
          limit: limit,
        );
        all.addAll(page.hits);
        after = page.next;
      } while (after != null);
      final shown = [
        for (var account = 0; account < 2; account++)
          ...await world
              .box(account)
              .subjects(await world.folder('INBOX', account: account)),
      ];
      expect(
        [for (final hit in all) hit.mail.subject]..sort(),
        shown..sort(),
        reason: '$limit at once',
      );
      for (var i = 1; i < all.length; i++) {
        expect(all[i].mail.time.isAfter(all[i - 1].mail.time), isFalse);
      }
    }
  });

  test('much spam in one account does not let older mails of another one come '
      'first', () async {
    await begin(people: ['anna', 'ben']);
    DateTime at(int minute) =>
        DateTime.utc(2026, 12).add(Duration(minutes: minute));
    for (var i = 0; i < 45; i++) {
      await world.mail('plum', path: 'Junk', received: at(100 + i));
    }
    await world.mail('the newer plum', received: at(50));
    await world.mail('the older plum', account: 1, received: at(10));
    await world.ready();
    final found = <String>[];
    MailSearchCursor? after;
    do {
      final page = await world.search.find(
        SearchQuery('plum'),
        after: after,
        limit: 1,
      );
      found.addAll([for (final hit in page.hits) hit.mail.subject]);
      after = page.next;
    } while (after != null);
    expect(found, ['the newer plum', 'the older plum']);
  });

  test(
    'a mail that changed after the index saw it is never shown wrongly',
    () async {
      await begin();
      final mail = await world.mail('Old plum', words: 'ladder');
      await world.ready();
      final id = (await world.hits('ladder')).single.talk.id;
      final found = <Object>[];
      final saved = world.box().saveContent(mail, preview: '', words: 'other');
      await saved;
      found
        ..addAll(await world.found('ladder'))
        ..addAll((await world.search.findIn(id, SearchQuery('ladder'))).mails);
      expect(found, isEmpty);
      await world.delete({mail});
      expect(await world.found('plum'), isEmpty);
    },
  );

  test('a damaged index is made again, and mail goes on without one', () async {
    await begin();
    await world.mail('A plum', words: 'ladder');
    await world.ready();
    await world.close();
    for (final name in world.storage.fileNames) {
      if (!name.startsWith('mail_1_search')) continue;
      await world.storage.overwrite(name);
    }
    await world.open();
    await comes(
      'found again',
      () async => (await world.found('ladder')).length == 1,
    );
  });

  test('the newest notes come first, and a closed desk leaves the rest for the '
      'next time', () async {
    await begin();
    for (var i = 0; i < 60; i++) {
      await world.mail('plum $i');
    }
    await world.close();
    await world.open();
    await world.ready();
    expect(await world.found('plum'), hasLength(30));
    final page = await world.search.find(SearchQuery('plum'), limit: 100);
    expect(page.hits, hasLength(60));
    expect(page.next, isNull);
  });
}
