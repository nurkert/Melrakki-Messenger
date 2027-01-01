// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Several addresses as one conversation: by the rule, by the user, against
// attacks, and in files of an older version.
library;

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/older_files.dart';
import '../support/talks.dart';

const _relay = '24abcdefgh1998_1dc45c31@icloud.com';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox, trash;
  var delivery = 0;

  setUp(() async {
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    store = await storage.openStore(now: () => start);
    addTearDown(() => store.close());
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
    trash = await box.folder('Trash', role: FolderRole.trash);
    delivery = 0;
  });

  Future<int> arrive(Letter letter) async {
    delivery++;
    await box.arrive(inbox, {delivery: letter.toMail(delivery)});
    return (await box.allMails()).last.id;
  }

  Future<void> restart() async {
    await store.close();
    await storage.closeAll();
    store = await storage.openStore(now: () => start);
    box = await store.box((await store.accounts()).single.id);
    await box.regrouped;
  }

  /// The addresses that are one each time, the newest first.
  Future<List<String>> lines() async => [
    for (final one in await conversationsOf(box))
      (one.addresses.toList()..sort()).join(' '),
  ];

  Future<int> talkOf(String address) async =>
      (await box.conversations.withPerson(address))!.id;

  test('a service with several addresses is one line', () async {
    await arrive(
      const Letter(from: 'Example <no-reply@example.net>', id: '1@x'),
    );
    await arrive(const Letter(from: 'Lea <lea@example.net>', subject: 'Lea'));
    await arrive(
      const Letter(
        from: 'example <news@mail.example.net>',
        // Names the other one, and still has a lane of its own.
        references: ['1@x'],
        subject: 'News',
      ),
    );
    await arrive(
      const Letter(
        from: 'Example <noreply_at_account_example_net_$_relay>',
        subject: 'Code',
      ),
    );
    final [one, lea] = await conversationsOf(box);
    expect((one.count, one.unread, one.addresses.length), (3, 3, 3));
    expect(one.claimedNames, ['Example', 'example']);
    expect(one.address, 'noreply_at_account_example_net_$_relay');
    expect(one.newest!.subject, 'Code');
    expect(lea.addresses, ['lea@example.net']);
    // All mails in one order, whatever the size of the pages.
    for (final limit in [1, 2, 50]) {
      final mails = await filedIn(box, one.id, limit: limit);
      expect(
        [for (final f in mails) f.mail.subject],
        [
          'Code', 'News', 'Invented', //
        ],
      );
      expect({for (final f in mails) f.conversationId}, {one.id});
      final lanes = await lanesOf(box, one.id, limit: limit);
      expect(
        [for (final lane in lanes) lane.subject],
        [
          'Code', 'News', 'Invented', //
        ],
      );
      expect({for (final lane in lanes) lane.conversationId}, {one.id});
      // And forward again.
      final page = await box.conversations.mails(
        one.id,
        newer: mails.last.cursor,
        limit: limit,
      );
      expect(page.mails.last.mail.subject, 'News');
    }
    await restart();
    expect((await conversationsOf(box)).first.id, one.id);
  });

  test('what is one stays one, whatever comes later', () async {
    final first = await arrive(
      const Letter(from: 'Lantern <info@example.net>', id: '1@x'),
    );
    final lane = (await box.conversations.mail(first))!.laneId;
    await box.conversations.nameLane(lane, 'Mine');
    await arrive(const Letter(from: 'Lantern <support@example.net>'));
    const both = ['info@example.net support@example.net'];
    expect(await lines(), both);
    final other = await arrive(const Letter(from: 'Ben <support@example.net>'));
    expect(await lines(), both);
    // That mail goes to the trash and back.
    final [entry] = await box.enqueue([
      (other, MoveWork(from: inbox, to: trash)),
    ]);
    expect(await lines(), both);
    await box.cancel([entry]);
    expect(await lines(), both);
    final one = (await box.conversations.lane(lane))!;
    expect((one.id, one.name), (lane, 'Mine'));
  });

  test('what the user separated stays apart under another name too', () async {
    await arrive(const Letter(from: 'Lantern <info@example.net>'));
    await arrive(const Letter(from: 'Lantern <support@example.net>'));
    await box.conversations.separate(await talkOf('info@example.net'));
    expect(await lines(), hasLength(2));
    // They belong to the house now, with everything else of it.
    await arrive(const Letter(from: 'Example <info@example.net>'));
    await arrive(const Letter(from: 'Example <support@example.net>'));
    await arrive(const Letter(from: 'Example <news@example.net>'));
    await arrive(const Letter(from: 'Example <help@example.net>'));
    expect(await lines(), [
      'help@example.net news@example.net', //
      'support@example.net', 'info@example.net',
    ]);
  });

  test('people of one house with other names never meet', () async {
    for (final name in ['Lea Berg', 'Ben Tal', 'Uwe Gross']) {
      final local = name.split(' ').first.toLowerCase();
      await arrive(Letter(from: '$name <$local@example.net>'));
      // Each has used the name of the firm once.
      await arrive(Letter(from: '$name <$local@example.net>'));
      await arrive(Letter(from: 'Example <$local@example.net>'));
    }
    await arrive(const Letter(from: 'Example <info@example.net>'));
    expect(await lines(), hasLength(4));
    // One person with two addresses is one.
    await arrive(const Letter(from: 'Lea Berg <l.berg@example.net>'));
    expect(await lines(), hasLength(4));
  });

  test('is called by the short name that is used often', () async {
    for (final name in [
      'Example Tea Ireland Limited', 'Example Tea', 'Example Tea', //
      'Example Tea Ireland Limited', 'Example Tea Team', 'Lea via Example Tea',
    ]) {
      await arrive(Letter(from: '$name <info@example.net>'));
    }
    final one = (await conversationsOf(box)).single;
    expect(one.claimedNames.first, 'Example Tea');
    // What they really write stands there as well.
    expect(one.claimedNames, contains('Example Tea Ireland Limited'));
  });

  test('the whole domain is the own one from now on', () async {
    await arrive(const Letter(from: 'Hut <info@example.net>'));
    await arrive(const Letter(from: 'Hut <support@mail.example.net>'));
    expect(await lines(), hasLength(1));
    final id = await box.saveIdentity(MailIdentity(address: 'me@example.net'));
    expect(await lines(), hasLength(2));
    await box.removeIdentity(id);
    expect(await lines(), hasLength(1));
  });

  group('the user', () {
    setUp(() async {
      for (final from in [
        'Example <info@example.net>', 'Example <news@example.net>', //
        'Example <info@example.com>', 'Lea <lea@example.com>',
      ]) {
        await arrive(Letter(from: from));
      }
      expect(await lines(), [
        'lea@example.com', 'info@example.com', //
        'info@example.net news@example.net',
      ]);
    });

    const joined = 'info@example.com info@example.net news@example.net';

    test('joins houses, and who comes later belongs to it', () async {
      final one = await talkOf('news@example.net');
      final before = await box.conversations.join([
        one,
        await talkOf('info@example.com'),
      ]);
      expect(await lines(), ['lea@example.com', joined]);
      await restart();
      expect(await lines(), ['lea@example.com', joined]);
      await arrive(const Letter(from: 'Example <support@mail.example.com>'));
      await arrive(const Letter(from: 'Example <help@example.net>'));
      expect(await lines(), [
        'help@example.net $joined support@mail.example.com'
            .split(' ')
            .toSet()
            .toList()
            .sortedJoin,
        'lea@example.com',
      ]);
      // Undone, what came meanwhile belongs where the rule says.
      await box.conversations.restore(before);
      expect((await lines()).toSet(), {
        'help@example.net info@example.net news@example.net',
        'info@example.com support@mail.example.com',
        'lea@example.com',
      });
    });

    test(
      'separates first what he has joined, then what the rule has',
      () async {
        await box.conversations.join([
          await talkOf('lea@example.com'),
          await talkOf('info@example.net'),
        ]);
        expect(await lines(), [
          'info@example.net lea@example.com news@example.net',
          'info@example.com',
        ]);
        await box.conversations.separate(await talkOf('lea@example.com'));
        expect((await lines()).toSet(), {
          'info@example.net news@example.net',
          'lea@example.com',
          'info@example.com',
        });
        final before = await box.conversations.separate(
          await talkOf('info@example.net'),
        );
        expect(await lines(), hasLength(4));
        await restart();
        // Whoever comes later stands alone too.
        await arrive(const Letter(from: 'Example <help@example.net>'));
        expect(await lines(), hasLength(5));
        await box.conversations.restore(before);
        expect(
          await lines(),
          contains('help@example.net info@example.net news@example.net'),
        );
        await expectLater(
          box.conversations.separate(await talkOf('lea@example.com')),
          refuses(),
        );
      },
    );

    test('separates two houses again, also for who comes later', () async {
      await box.conversations.join([
        await talkOf('info@example.net'),
        await talkOf('info@example.com'),
      ]);
      expect(await lines(), contains(joined));
      await box.conversations.separate(await talkOf('info@example.com'));
      await arrive(const Letter(from: 'Example <help@example.com>'));
      expect((await lines()).toSet(), {
        'help@example.com info@example.com',
        'info@example.net news@example.net',
        'lea@example.com',
      });
    });

    test(
      'takes one address out and joins it elsewhere, without the others',
      () async {
        await arrive(const Letter(from: 'Example <help@example.net>'));
        final one = await talkOf('info@example.net');
        await box.conversations.rename(one, 'Mine');
        final before = await box.conversations.separateOne(
          one,
          'info@example.net',
        );
        expect((await lines()).toSet(), {
          'help@example.net news@example.net',
          'info@example.net',
          'info@example.com',
          'lea@example.com',
        });
        // The name stays with the group.
        String? nameOf(MailConversation? talk) => talk?.name;
        final conversations = box.conversations;
        expect(
          nameOf(await conversations.withPerson('news@example.net')),
          'Mine',
        );
        expect(
          nameOf(await conversations.withPerson('info@example.net')),
          null,
        );
        final joining = await conversations.join([
          await talkOf('info@example.net'),
          await talkOf('lea@example.com'),
        ]);
        await arrive(const Letter(from: 'Example <service@example.net>'));
        expect((await lines()).toSet(), {
          'help@example.net news@example.net service@example.net',
          'info@example.net lea@example.com',
          'info@example.com',
        });
        await conversations.restore(joining);
        await conversations.restore(before);
        expect(
          await lines(),
          contains(
            'help@example.net info@example.net news@example.net '
            'service@example.net',
          ),
        );
        expect(
          nameOf(await conversations.withPerson('help@example.net')),
          'Mine',
        );
        await expectLater(
          conversations.separateOne(await talkOf('lea@example.com'), 'x@x.x'),
          refuses(RefusalReason.notFound),
        );
      },
    );

    test('joins several at once, under the name that he gives them', () async {
      final ids = [
        for (final address in [
          'info@example.net', 'info@example.com', 'lea@example.com', //
        ])
          await talkOf(address),
      ];
      await box.conversations.rename(ids.last, 'Lea');
      final before = await box.conversations.join(ids, name: 'All of it');
      final one = (await conversationsOf(box)).single;
      expect((one.name, one.addresses.length), ('All of it', 4));
      // What the mails say is still known.
      expect(one.claimedNames, contains('Example'));
      await restart();
      expect((await conversationsOf(box)).single.name, 'All of it');
      await box.conversations.restore(before);
      expect(await lines(), hasLength(3));
      expect(
        (await box.conversations.withPerson('lea@example.com'))!.name,
        'Lea',
      );
      // Without an undo the other names come back too.
      await box.conversations.join(ids, name: 'All of it');
      await box.conversations.separate(ids.first);
      expect(
        (await box.conversations.withPerson('lea@example.com'))!.name,
        'Lea',
      );
      await expectLater(box.conversations.join([ids.first]), refuses());
    });

    test('joins what he kept at the end with what was in sight', () async {
      final end = await talkOf('info@example.com');
      final inSight = await talkOf('lea@example.com');
      await box.kept.keep(KeptPlace.end, {end: 1});
      final before = await box.conversations.join([inSight, end]);
      expect(await box.kept.all(), isEmpty);
      await box.conversations.restore(before);
      expect(await box.kept.all(), {end: (place: KeptPlace.end, number: 1)});
      // All of them were there, or one is at the top.
      await box.kept.keep(KeptPlace.end, {inSight: 2});
      await box.conversations.join([inSight, end]);
      final one = await talkOf('lea@example.com');
      expect((await box.kept.all())[one]!.place, KeptPlace.end);
      final other = await talkOf('info@example.net');
      await box.kept.keep(KeptPlace.top, {other: 3});
      await box.conversations.join([one, other]);
      expect((await box.kept.all()).values.single.place, KeptPlace.top);
    });

    test('whoever comes later goes where the others are kept', () async {
      await box.kept.keep(KeptPlace.end, {await talkOf('info@example.net'): 1});
      await arrive(const Letter(from: 'Example <help@example.net>'));
      expect((await box.kept.all()).values.single.place, KeptPlace.end);
    });

    test('joins again what he has separated, and takes that back', () async {
      await box.conversations.separate(await talkOf('info@example.net'));
      final apart = await lines();
      expect(apart, hasLength(4));
      final before = await box.conversations.join([
        await talkOf('info@example.net'),
        await talkOf('news@example.net'),
      ]);
      expect(await lines(), contains('info@example.net news@example.net'));
      await box.conversations.restore(before);
      expect(await lines(), apart);
      await box.conversations.join([
        await talkOf('info@example.net'),
        await talkOf('news@example.net'),
      ]);
      await box.conversations.separate(await talkOf('info@example.net'));
      expect(await lines(), apart);
    });

    test('joins neither one with itself nor the unclear ones', () async {
      await arrive(const Letter(from: 'a@example.net, b@example.net'));
      final unclear = (await conversationsOf(box)).first;
      expect(unclear.kind, ConversationKind.unclear);
      final one = await talkOf('info@example.net');
      for (final (a, b) in [
        (one, unclear.id),
        (unclear.id, one),
        (one, one),
        (one, await talkOf('news@example.net')),
      ]) {
        await expectLater(box.conversations.join([a, b]), refuses());
      }
      await expectLater(
        box.conversations.join([one, 99]),
        refuses(RefusalReason.notFound),
      );
    });

    test('has said it also when all mails are gone for a while', () async {
      await box.conversations.join([
        await talkOf('lea@example.com'),
        await talkOf('info@example.com'),
      ]);
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 4)]),
      );
      await box.forgetLost(DateTime(2100));
      expect(await lines(), isEmpty);
      await arrive(const Letter(from: 'Lea <lea@example.com>'));
      await arrive(const Letter(from: 'Example <info@example.com>'));
      expect(await lines(), ['info@example.com lea@example.com']);
    });

    test('a name holds for all, and goes with it', () async {
      final one = await talkOf('info@example.net');
      await box.conversations.nameConversation(one, 'Mine');
      await box.conversations.join([one, await talkOf('info@example.com')]);
      MailConversation? now = await box.conversations.conversation(one);
      expect(now!.name, 'Mine');
      await box.conversations.nameConversation(one, null);
      now = await box.conversations.conversation(one);
      expect(now!.name, isNull);
    });
  });

  group('what probably belongs together', () {
    Future<List<Set<String>>> proposed() async => [
      for (final (likeness: _, :talks) in await box.conversations.alike())
        {for (final talk in talks) ...talk.addresses},
    ];

    setUp(() async {
      for (final from in [
        // One house under two domains, and once called after both.
        'Example <info@example.net>', 'Example <news@example.net>',
        'Example <info@example.com>', 'noreply@example.edu',
        // One with a legal form, one without.
        'Lantern Tea Ltd <tea@gmail.com>', 'Lantern Tea <shop@gmx.de>',
        // A person at two places, two that only share the first name, and two
        // that only work at the same house.
        'Lea Berg <lea@gmail.com>', 'Lea Berg <l.berg@example.com>',
        'Max <max@gmail.com>', 'Max <max@gmx.de>',
        'Ben Tal <ben@example.net>', 'Uwe Gross <uwe@example.com>',
        // Every house has one of these.
        'Info <info@gmail.com>', 'Info <info@gmx.de>',
      ]) {
        await arrive(Letter(from: from));
      }
    });

    const example = {
      'info@example.net', 'news@example.net', 'info@example.com', //
      'noreply@example.edu',
    };
    const tea = {'tea@gmail.com', 'shop@gmx.de'};
    const lea = {'lea@gmail.com', 'l.berg@example.com'};

    test('is found by name and house, the largest first', () async {
      final all = await proposed();
      expect(all.first, example);
      expect(all.skip(1), unorderedEquals([tea, lea]));
    });

    test('is not proposed again once it is joined or kept apart', () async {
      final conversations = box.conversations;
      final groups = await conversations.alike();
      await conversations.join([
        for (final talk in groups.first.talks) talk.id,
      ]);
      expect(await proposed(), unorderedEquals([tea, lea]));
      final second = groups.firstWhere(
        (one) => one.likeness.contains('leaberg'),
      );
      final before = await conversations.keepApart(second.likeness);
      await restart();
      expect(await proposed(), [tea]);
      await arrive(const Letter(from: 'Lea Berg <lea@gmx.de>'));
      expect(await proposed(), [tea]);
      await box.conversations.restore(before);
      expect(await proposed(), contains(equals({...lea, 'lea@gmx.de'})));
    });

    test('what the user has separated is not proposed either', () async {
      final conversations = box.conversations;
      final tea = (await conversations.alike()).firstWhere(
        (one) => one.likeness.contains('lanterntea'),
      );
      final ids = [for (final talk in tea.talks) talk.id];
      await conversations.join(ids);
      final before = await conversations.separate(ids.first);
      expect(
        (await conversations.alike()).expand((one) => one.likeness),
        isNot(contains('lanterntea')),
      );
      await conversations.restore(before);
      expect(await talkOf('tea@gmail.com'), await talkOf('shop@gmx.de'));
    });
  });

  group('attacks:', () {
    test('a stranger with the same name stays outside', () async {
      await arrive(const Letter(from: 'Example <info@example.net>'));
      await arrive(const Letter(from: 'Example <news@example.net>'));
      for (final from in [
        'Example <info@example.net.example.com>',
        // Hosts and providers where anybody can be anything.
        'Example <info@github.io>',
        'Example <info@example.github.io>',
        'Example <info@gmail.com>',
        'Example <info_at_example_net@icloud.com>',
        'Example <info_at_example_net_$_relay.example.com>',
        // Letters that look alike.
        'Ex\u0430mple <support@example.net>',
      ]) {
        await arrive(Letter(from: from));
      }
      final all = await lines();
      // Two of them are at one house, but at that of the attacker.
      expect(all, hasLength(7));
      expect(all.last, 'info@example.net news@example.net');
    });

    test('what nobody sees in a name makes no second line', () async {
      await arrive(const Letter(from: 'Hut\u200B <info@example.net>'));
      await arrive(const Letter(from: '\u202Ehut\u202C <news@example.net>'));
      expect(await lines(), hasLength(1));
    });

    test(
      'a forged mail stays marked, and answers go where it is from',
      () async {
        await arrive(const Letter(from: 'Example <info@example.net>'));
        final forged = await arrive(
          const Letter(from: 'Example <support@example.net>'),
        );
        await box.saveVerdict(
          forged,
          SenderVerdict(VerdictResult.unverified, checked: start),
        );
        final [first, second] = await filedIn(
          box,
          (await conversationsOf(box)).single.id,
        );
        expect(first.mail.senderMark, SenderMark.notConfirmed);
        expect(second.mail.senderMark, SenderMark.notChecked);
        // One that is false is not in it at all.
        await box.saveVerdict(
          forged,
          SenderVerdict(VerdictResult.failed, checked: start),
        );
        expect(await lines(), ['', 'info@example.net']);
      },
    );

    test('a name that is not confirmed does not name the line', () async {
      await arrive(const Letter(from: 'Hut <info@example.net>'));
      final forged = await arrive(
        const Letter(from: 'Bank <info@example.net>'),
      );
      await box.saveVerdict(
        forged,
        SenderVerdict(VerdictResult.unverified, checked: start),
      );
      final one = (await conversationsOf(box)).single;
      expect(one.claimedNames, ['Hut', 'Bank']);
    });

    test('a thousand addresses with one name', () async {
      final watch = Stopwatch()..start();
      for (var at = 0; at < 1000; at += 50) {
        await box.arrive(inbox, {
          for (var i = at + 1; i <= at + 50; i++)
            i: Letter(
              from: 'Hut <info@n$i.example.net>',
              subject: '$i',
            ).toMail(i),
        });
      }
      stdout.writeln(
        '1,000 addresses filed in ${watch.elapsedMilliseconds} ms',
      );
      watch.reset();
      final one = (await conversationsOf(box)).single;
      expect((one.count, one.addresses.length), (1000, 1000));
      final mails = await filedIn(box, one.id);
      expect(
        [for (final f in mails) f.mail.subject],
        [for (var i = 1000; i > 0; i--) '$i'],
      );
      stdout.writeln('and read in ${watch.elapsedMilliseconds} ms');
      await box.conversations.separate(one.id);
      expect(await conversationsOf(box), hasLength(1000));
      // A limit in time would fail on a busy machine; what it may cost is that
      // of its own addresses only.
    });
  });

  group('a file of the version before', () {
    /// As that has filed them: newsletters as lists, and every address alone.
    Future<void> makeOlder([int version = 4]) async {
      await store.close();
      await storage.closeAll();
      await storage.inspect('mail_1', (db) async {
        await asOfVersion(db, version);
        await db.execute('UPDATE links SET read_with = 1');
        if (version < 8) return;
        // That one knew fewer signs, and joined less.
        for (final sql in [
          'UPDATE links SET is_machine_made = 0',
          'UPDATE filed SET is_plain = 1',
          'UPDATE conversations SET bond = NULL, together = NULL, talk_id = id',
          'DELETE FROM talk_counts',
          'INSERT INTO talk_counts SELECT conversation_id, mails, unread, '
              'newest_at, newest_id FROM conversation_counts',
        ]) {
          await db.execute(sql);
        }
      });
    }

    test('is filed anew, with its numbers, lanes, marks and work', () async {
      // That app would have made a list of these two.
      const weekly = Letter(
        from: 'Example Weekly <weekly@example.net>',
        list: 'x <8f3a.example.net>',
        isNewsletter: true,
        id: '1@x',
        subject: 'Weekly',
      );
      final first = await arrive(weekly);
      await arrive(const Letter(from: 'Example <info@example.net>'));
      final unread = await arrive(
        const Letter(from: 'Example <news@mail.example.net>', subject: 'New'),
      );
      await box.enqueue([
        (first, const FlagWork(add: MailFlags.seen)),
        (unread, MoveWork(from: inbox, to: trash)),
      ]);
      final wanted = await lines();
      final entries = await box.entries();
      final lane = (await box.conversations.mail(first))!.laneId;
      await box.conversations.nameLane(lane, 'Mine');
      final talk = (await box.conversations.mail(first))!.conversationId;
      await makeOlder();
      await storage.inspect('mail_1', (db) async {
        await db.execute(
          "UPDATE conversations SET kind = 'list', key = '8f3a.example.net', "
          'domain = NULL WHERE id = ?',
          [talk],
        );
        await db.execute(
          "UPDATE links SET list_id = '8f3a.example.net' WHERE mail_id = ?",
          [first],
        );
      });
      store = await storage.openStore(now: () => start);
      box = await store.box((await store.accounts()).single.id);
      // At once as before, and soon as now.
      expect(await conversationsOf(box), hasLength(2));
      await box.regrouped;
      expect(await lines(), wanted);
      final filed = (await box.conversations.mail(first))!;
      expect((filed.conversationId, filed.laneId), (talk, lane));
      expect(filed.flags.has(MailFlag.seen), isTrue);
      expect((await box.conversations.lane(lane))!.name, 'Mine');
      expect(
        [for (final one in await box.entries()) one.id],
        [for (final one in entries) one.id],
      );
      // Nothing is left to do.
      final db = storage.opened['mail_1']!;
      for (final (table, where) in [
        ('filed', 'is_plain IS NULL OR rules < 1'),
        ('links', 'read_with < 3'),
        ('unsettled', '1'),
        ('conversations', 'talk_id IS NULL'),
      ]) {
        expect(await db.query(table, where: where), isEmpty, reason: table);
      }
    });

    test('gives the same as if all had come now', () async {
      await box.arrive(inbox, {
        for (var i = 1; i <= 700; i++)
          i: Letter(
            from: switch (i % 9) {
              0 => 'Example <info@example.net>',
              1 => 'Example <noreply@mail.example.net>',
              2 => 'news@example.com',
              3 => 'Lea <lea@example.com>',
              4 => 'Hut <hut${i % 5}@example.com>',
              5 => 'noreply_at_example_com_$_relay',
              6 => 'Me <anna@example.org>',
              _ => 'Example Shop <shop${i % 3}@example.com>',
            },
            to: 'news@example.com',
            list: i % 4 == 0 ? '<l${i % 3}.example.com>' : null,
            isNewsletter: i % 8 == 0,
            references: ['${i ~/ 9}@x'],
            subject: '$i',
          ).toMail(i),
      });
      final wanted = await talksOf(box);
      final grouped = await lines();
      for (final version in [4, 8]) {
        await makeOlder(version);
        await restart();
        expect(await talksOf(box), wanted, reason: '$version');
        expect(await lines(), grouped, reason: '$version');
      }
      // Stopped on the way: it goes on the next time.
      await makeOlder();
      for (var i = 0; i < 5; i++) {
        store = await storage.openStore(now: () => start);
        box = await store.box((await store.accounts()).single.id);
        await Future<void>.delayed(Duration(milliseconds: 10 * i));
        await store.close();
        await box.regrouped;
        await storage.closeAll();
      }
      store = await storage.openStore(now: () => start);
      box = await store.box((await store.accounts()).single.id);
      await box.regrouped;
      expect(await talksOf(box), wanted);
      expect(await lines(), grouped);
    });
  });
}

extension on List<String> {
  String get sortedJoin => (this..sort()).join(' ');
}
