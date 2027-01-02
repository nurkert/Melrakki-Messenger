// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails made to cost much, to hide something or to tear lanes apart. Times are
// not measured here, see benchmark/conversations_test.dart, but each of these
// would run into its limit if the work grew with the square.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

const _mallory = 'mallory@example.com';

/// Before all others in the alphabet.
const _first = 'aaa@example.com';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox;
  var uid = 0;

  setUp(() async {
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    store = await storage.openStore(
      now: () => start.add(const Duration(days: 90)),
    );
    addTearDown(() => store.close());
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX');
    uid = 0;
  });

  Future<void> arrive(Iterable<Letter> letters) => box.arrive(inbox, {
    for (final letter in letters) ++uid: letter.toMail(uid),
  });

  Future<int> rows(String table) async =>
      (await storage.opened['mail_1']!.rawQuery(
            'SELECT count(*) AS n FROM $table',
          )).single['n']!
          as int;

  Future<int> count(String table) => rows(table);

  test('of endless references the first and the last ones count', () async {
    await arrive([
      Letter(
        id: 'end@x',
        references: [for (var i = 0; i < 5000; i++) '$i@x'],
        subject: 'end',
      ),
      const Letter(id: '0@x', subject: 'first'),
      const Letter(id: '4999@x', subject: 'last'),
      const Letter(id: '2000@x', subject: 'middle'),
    ]);
    expect(await count('knots'), MailLimits.references + 4);
    expect(await talksOf(box), {
      'person bob@example.net': ['end first last', 'middle'],
    });
  });

  test('IDs that cannot be any are none', () async {
    await arrive([
      Letter(id: 'x' * 1000, subject: 'long'),
      Letter(references: ['x' * 1000], subject: 'long2'),
      const Letter(id: '', subject: 'empty'),
      const Letter(references: ['', ' '], subject: 'empty2'),
      const Letter(id: 'a b', subject: 'blank'),
      const Letter(references: ['a b'], subject: 'blank2'),
    ]);
    expect((await talksOf(box)).values.single, hasLength(6));
  });

  test('mails that name themselves and each other in a circle', () async {
    await arrive([
      const Letter(id: '1@x', references: ['1@x'], subject: '1'),
      const Letter(id: '2@x', answers: ['3@x'], subject: '2'),
      const Letter(id: '3@x', answers: ['4@x'], subject: '3'),
      const Letter(id: '4@x', answers: ['2@x'], subject: '4'),
    ]);
    expect(await talksOf(box), {
      'person bob@example.net': ['1', '2 3 4'],
    });
    expect((await box.conversations.thread(2)).mails, hasLength(3));
  });

  test(
    'quotes, signs of SQL and JSON in every name are only letters',
    () async {
      const odd = "o'x\"%_[]{}\\";
      await arrive([
        const Letter(from: "o'neil@example.net", id: odd, subject: '1'),
        const Letter(
          from: "o'neil@example.net",
          references: [odd],
          subject: '2',
        ),
        const Letter(from: 'x%@example.net', subject: '3'),
        const Letter(from: '"a b"@example.net', subject: '4'),
      ]);
      final talks = await talksOf(box);
      expect(talks["person o'neil@example.net"], ['1 2']);
      expect(talks, hasLength(3));
      for (final one in await conversationsOf(box)) {
        if (one.kind == ConversationKind.person) {
          expect((await box.conversations.withPerson(one.key))?.id, one.id);
        }
      }
    },
  );

  test('a forged list takes nothing from the real one or the person', () async {
    await arrive([
      const Letter(
        from: 'carol@example.net',
        list: 'Talk <talk.example>',
        id: 'l@x',
        subject: 'real',
      ),
      const Letter(id: 'b@x', subject: 'bob'),
      // It gets into the list, with its own address beside it.
      const Letter(
        from: 'Carol <$_mallory>',
        list: 'Talk <TALK.example>',
        post: '<mailto:bob@example.net>',
        references: ['l@x', 'b@x'],
        id: 'm@x',
        subject: 'forged',
      ),
      // What the user writes to Bob stays with Bob.
      const Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        references: ['b@x', 'm@x'],
        subject: 'mine',
      ),
    ]);
    expect(await talksOf(box), {
      'list talk.example': ['real forged'],
      'person bob@example.net': ['bob mine'],
    });
    final list = (await conversationsOf(box)).last;
    expect((await filedIn(box, list.id)).first.mail.from!.address, _mallory);
  });

  test('nobody takes a mail that answers a mail of the user', () async {
    await arrive([
      const Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        id: 'u@x',
        subject: 'offer',
      ),
      // Whoever got it knows the ID.
      const Letter(
        from: _first,
        replyTo: 'bob@example.net',
        id: 'u@x',
        subject: 'trap',
      ),
    ]);
    // Bob has not answered yet.
    await arrive([
      const Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        answers: ['u@x'],
        subject: 'secret',
      ),
    ]);
    const right = {
      'person bob@example.net': ['offer secret'],
      'person $_first': ['trap'],
    };
    expect(await talksOf(box), right);
    // Nobody knows that it is the ID of the user while that mail is away.
    final trash = await box.folder('Trash', role: FolderRole.trash);
    final [entry] = await box.enqueue([(1, MoveWork(from: inbox, to: trash))]);
    await box.cancel([entry]);
    expect(await talksOf(box), right);
    // Without the own one, only what is stored counts, at once and made anew.
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 1)]),
    );
    await box.forgetLost(DateTime(2100));
    final left = await talksOf(box);
    await box.conversations.rebuildConversations();
    expect(await talksOf(box), left);
  });

  test('of two with one ID that ask for an answer none gets it', () async {
    await arrive([
      const Letter(
        from: 'noreply@shop.example',
        replyTo: 'help@shop.example',
        id: 's@x',
        subject: 'order',
      ),
      const Letter(
        from: _first,
        replyTo: 'help@shop.example',
        id: 's@x',
        subject: 'trap',
      ),
      const Letter(
        from: 'anna@example.org',
        to: 'help@shop.example',
        answers: ['s@x'],
        subject: 'secret',
      ),
    ]);
    expect(await talksOf(box), {
      'person noreply@shop.example': ['order'],
      'person $_first': ['trap'],
      'person help@shop.example': ['secret'],
    });
  });

  test('an ID of more mails than are looked at leads nowhere', () async {
    Letter order(String from) => Letter(
      from: from,
      replyTo: 'help@shop.example',
      id: 's@x',
      subject: 'order',
    );
    // The last one would not be seen, so nobody knows whether all are one.
    await arrive([
      for (var i = 0; i <= MailLimits.sameId; i++)
        order('noreply@shop.example'),
      order(_first),
      const Letter(
        from: 'anna@example.org',
        to: 'help@shop.example',
        answers: ['s@x'],
        subject: 'mine',
      ),
    ]);
    expect((await talksOf(box))['person help@shop.example'], ['mine']);
  });

  test('who says to be the user is told apart by the verdict', () async {
    await arrive([
      const Letter(id: 'b@x', subject: 'bob'),
      const Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        references: ['b@x'],
        subject: 'forged',
      ),
    ]);
    final one = (await conversationsOf(box)).single;
    // It arrived, so it counts as unread like any other.
    expect(one.unread, 2);
    await box.saveVerdict(
      2,
      SenderVerdict(VerdictResult.failed, checked: start),
    );
    expect(await talksOf(box), {
      'person bob@example.net': ['bob'],
      'unclear': ['forged'],
    });
    final [forged] = await filedIn(box, (await conversationsOf(box)).first.id);
    expect(forged.isOwn, isFalse);
  });

  test('false mails are found by the address that they name', () async {
    await arrive([
      const Letter(id: 'b@x', subject: 'bob'),
      const Letter(from: 'Bob@EXAMPLE.net', subject: 'forged'),
      const Letter(from: 'eve@example.net', subject: 'of somebody else'),
      const Letter(from: 'bob@example.net', subject: 'forged again'),
    ]);
    Future<List<int>?> falseOf(String address) async =>
        (await box.conversations.falseFrom([address]))?.mails;
    expect(await falseOf('bob@example.net'), isNull);
    final failed = SenderVerdict(VerdictResult.failed, checked: start);
    for (final id in [2, 3, 4]) {
      await box.saveVerdict(id, failed);
    }
    expect(await falseOf('bob@example.net'), [4, 2]);
    expect(await falseOf('BOB@example.net'), [4, 2]);
    expect(await falseOf('somebody@example.net'), isNull);
    // They count nowhere with the person, and come back with another verdict.
    Future<int> unread() async =>
        (await conversationsOf(box))
            .firstWhere((one) => one.key == 'bob@example.net')
            .unread;
    expect(await unread(), 1);
    await box.saveVerdict(
      4,
      SenderVerdict(VerdictResult.unverified, checked: start),
    );
    expect(await falseOf('bob@example.net'), [2]);
    expect(await unread(), 2);
  });

  test('one ID in thousands of mails joins no two people', () async {
    for (var part = 0; part < 5; part++) {
      await arrive([
        for (var i = 0; i < 500; i++)
          Letter(
            from: 'user${part * 500 + i}@example.net',
            replyTo: 'bob@example.net',
            id: 'same@x',
            references: const ['same@x', 'other@x'],
          ),
      ]);
    }
    // So many mails have it that it says nothing about the answer.
    await arrive([
      const Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        references: ['same@x'],
        subject: 'mine',
      ),
    ]);
    expect(await count('conversations'), 2501);
    final bob = await box.conversations.withPerson('bob@example.net');
    expect(bob!.newest!.subject, 'mine');
    final thread = await box.conversations.thread(bob.newest!.id);
    expect(thread.isCut, isTrue);
    expect(
      thread.mails.where((one) => one.isStranger),
      hasLength(MailLimits.strangers),
    );
    // The own one is there, however many push in front of it.
    expect(thread.mails.last.filed.mail.subject, 'mine');
  });

  test('a lane of thousands, whose middle goes and comes back', () async {
    for (var part = 0; part < 6; part++) {
      await arrive([
        for (var i = 0; i < 500; i++)
          Letter(
            id: '${part * 500 + i}@x',
            // Two halves that one mail holds together.
            references: [if (part < 3) 'left@x' else 'right@x'],
          ),
      ]);
    }
    final id = (await conversationsOf(box)).single.id;
    expect(await lanesOf(box, id), hasLength(2));
    await arrive([
      const Letter(id: 'both@x', references: ['left@x', 'right@x']),
    ]);
    final [both] = await lanesOf(box, id);
    expect(both.count, 3001);
    for (var i = 0; i < 5; i++) {
      await box.saveVerdict(
        uid,
        SenderVerdict(
          i.isEven ? VerdictResult.failed : VerdictResult.verified,
          checked: start,
        ),
      );
    }
    expect(
      [for (final lane in await lanesOf(box, id)) lane.count],
      [1500, 1500],
    );
  });

  test('copies without end of an own mail are all shown', () async {
    const mine = Letter(
      from: 'anna@example.org',
      to: 'bob@example.net',
      id: 'n@x',
    );
    await arrive([for (var i = 0; i < 10; i++) mine]);
    final id = (await conversationsOf(box)).single.id;
    final [one] = await filedIn(box, id);
    expect(one.copies, hasLength(9));
    await arrive([for (var i = 0; i < 300; i++) mine]);
    expect(await filedIn(box, id), hasLength(310));
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 1, gone: [(6, 310)]),
    );
    await box.forgetLost(DateTime(2100));
    expect((await filedIn(box, id)).single.copies, hasLength(4));
  });

  test('no address, subject or name gets into an error or a text', () async {
    await arrive([const Letter(id: 'secret@x', subject: 'secret')]);
    final one = (await conversationsOf(box)).single;
    final filed = (await filedIn(box, one.id)).single;
    final lane = (await lanesOf(box, one.id)).single;
    final said = <Object>[
      one, filed, lane, await box.conversations.thread(1), //
      filed.mail, filed.mail.from!, MailLinks(references: ['secret@x']),
      const Letter(subject: 'secret', id: 'secret@x').toMail(1).links,
    ];
    await storage.opened['mail_1']!.execute(
      'CREATE TRIGGER broken BEFORE INSERT ON knots '
      "BEGIN SELECT raise(ABORT, 'secret'); END",
    );
    final printed = <String>[];
    for (final work in [
      () => arrive([
        const Letter(id: 'secret@x', subject: 'secret', references: ['b']),
      ]),
      () => box.conversations.nameLane(99, 'secret'),
      () => box.conversations.nameConversation(99, 'secret'),
      () => box.conversations.thread(99),
    ]) {
      try {
        await work();
        fail('it went well');
      } on AccountException catch (error) {
        said.add(error);
      }
    }
    for (final text in [...said.map((one) => '$one'), ...printed]) {
      expect(text, isNot(contains('secret')));
      expect(text, isNot(contains('@')));
    }
    // Nothing of the mail that failed is there.
    expect(await box.allMails(), hasLength(1));
  });

  test('a head of the longest kind is stored and read again', () async {
    final head = utf8.encode(
      'From: ${'x' * 60}@example.net\r\n'
      'List-Id: <${'l' * 250}>\r\n'
      'List-Post: <mailto:all@example.net>\r\n'
      'Reply-To: ${[for (var i = 0; i < 2000; i++) 'r$i@example.net'].join(', ')}\r\n'
      'References: ${[for (var i = 0; i < 90; i++) '<${'$i'.padRight(990, 'i')}>'].join(' ')}\r\n\r\n',
    );
    final raw = await readMail(head);
    await box.arrive(inbox, {
      1: raw.head!.toNewMail(head: head, size: head.length, received: start),
    });
    expect((await conversationsOf(box)).single.key, 'l' * 250);
    final [row] = await storage.opened['mail_1']!.query('links');
    expect(
      jsonDecode(row['answers_to']! as String),
      hasLength(MailLimits.answersTo),
    );
    stdout.writeln('${'${row['refs']}'.length} letters of references');
  });
}
