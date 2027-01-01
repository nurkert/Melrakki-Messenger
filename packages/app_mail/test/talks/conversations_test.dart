// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/talks/filing_rules.dart' show isPersonalDomain;
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

const _anna = 'Anna <anna@example.org>';
const _bob = 'Bob <bob@example.net>';
const _carol = 'Carol <carol@example.net>';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox, sent, trash;
  var uid = 0, delivery = 0;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    store = await storage.openStore(
      now: () => start.add(const Duration(days: 9)),
    );
    addTearDown(() => store.close());
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
    sent = await box.folder('Sent', role: FolderRole.sent);
    trash = await box.folder('Trash', role: FolderRole.trash);
    uid = delivery = 0;
  });

  /// Returns the number of the mail.
  Future<int> arrive(
    Letter letter, {
    int? folder,
    MailFlags flags = MailFlags.none,
  }) async {
    final mail = letter.toMail(++delivery);
    await box.arrive(folder ?? inbox, {++uid: mail}, flags: flags);
    return (await box.allMails()).last.id;
  }

  Future<void> verdict(int mail, VerdictResult result) =>
      box.saveVerdict(mail, SenderVerdict(result, checked: start));

  Future<MailConversation> only() async => (await conversationsOf(box)).single;

  group('who a conversation is with', () {
    test('no two addresses are ever taken for one', () async {
      for (final (i, address) in [
        'bob@example.net', 'b.ob@example.net', 'bob+shop@example.net', //
        'bob@mail.example.net', 'bob@example.com',
        // Capitals of other alphabets are other letters.
        '\u00E4nne@example.net', '\u00C4nne@example.net',
        // So is the sign for Kelvin, which becomes a k elsewhere.
        'kim@example.net', '\u212Aim@example.net',
      ].indexed) {
        await arrive(Letter(from: 'Bob $i <$address>', subject: '$i'));
      }
      expect(await talksOf(box), hasLength(9));
    });

    test('capitals from A to Z are the same address', () async {
      await arrive(const Letter(from: 'BOB@example.net', id: '1@x'));
      await arrive(
        const Letter(from: _anna, to: 'bOb@example.net', answers: ['1@x']),
      );
      await arrive(
        const Letter(from: 'Bob <Bob@Example.NET>', answers: ['1@x']),
      );
      final one = await only();
      expect([one.key, one.count], ['bob@example.net', 3]);
      expect(await lanesOf(box, one.id), hasLength(1));
      expect(
        [for (final f in await filedIn(box, one.id)) f.mail.from!.address],
        ['Bob@Example.NET', 'anna@example.org', 'BOB@example.net'],
      );
      for (final address in ['bob@example.net', 'BoB@EXAMPLE.net']) {
        expect((await box.conversations.withPerson(address))!.id, one.id);
      }
      final thread = await box.conversations.thread(1);
      expect(
        [for (final m in thread.mails) m.isStranger],
        [
          false, false, false, //
        ],
      );
    });

    test('the newest mail of the person says how to write to it', () async {
      Future<String> address() async => (await only()).address;
      // Only the user has written so far.
      await arrive(
        const Letter(from: _anna, to: 'BOB@example.net'),
        folder: sent,
      );
      expect(await address(), 'BOB@example.net');
      final late = [
        for (final from in ['Bob@example.net', 'bob@example.net'])
          Letter(from: from).toMail(++delivery, received: start),
      ];
      // In the same moment, in either order.
      for (final order in [late, late.reversed]) {
        await box.arrive(inbox, {for (final mail in order) ++uid: mail});
        expect(await address(), 'Bob@example.net');
        await box.applyNews(
          FolderNews(folderId: inbox, uidValidity: 1, gone: [(uid - 1, uid)]),
        );
        await box.forgetLost(DateTime(2100));
      }
      await arrive(const Letter(from: 'boB@example.net'));
      // An older one that comes later changes nothing.
      await box.arrive(inbox, {++uid: late.first});
      expect(await address(), 'boB@example.net');
    });

    test('a domain is one however it is written', () async {
      for (final (i, address) in [
        'bob@b\u00FCcher.example', 'bob@B\u00DCCHER.example', //
        'bob@xn--bcher-kva.example', 'bob@XN--BCHER-KVA.EXAMPLE',
      ].indexed) {
        await arrive(Letter(from: 'Bob <$address>', subject: '$i'));
      }
      final one = await only();
      expect(one.key, 'bob@xn--bcher-kva.example');
      expect(
        [one.count, one.claimedNames],
        [
          4,
          ['Bob'],
        ],
      );
    });

    test('the name and the address for answers decide nothing', () async {
      await arrive(const Letter(from: _bob, subject: '1'));
      await arrive(
        const Letter(
          from: 'Bob <mallory@example.com>',
          replyTo: '$_bob\r\nSender: $_bob\r\nResent-From: $_bob',
          subject: '2',
        ),
      );
      await arrive(
        const Letter(
          from: '"bob@example.net" <mallory2@example.com>',
          subject: '3',
        ),
      );
      expect(await talksOf(box), {
        'person bob@example.net': ['1'],
        'person mallory@example.com': ['2'],
        'person mallory2@example.com': ['3'],
      });
    });

    test('several names of one address are all told, none is chosen', () async {
      await arrive(const Letter(from: 'Bob <notices@shop.example>'));
      await arrive(const Letter(from: 'Carol <notices@shop.example>'));
      await arrive(const Letter(from: 'notices@shop.example'));
      expect((await only()).claimedNames, ['Carol', 'Bob']);
    });

    test('without one clear sender a mail has its place', () async {
      await arrive(const Letter(from: _bob, id: 'a@x', subject: '1'));
      for (final (i, from) in [
        null, 'Bob <bob@example.net>, $_carol', 'Bob', //
        'Bob <bob@example.net>\r\nFrom: $_carol',
      ].indexed) {
        await arrive(
          Letter(from: from, references: const ['a@x'], subject: 'x$i'),
        );
      }
      // Each alone: nobody knows what any of them has to do with another.
      expect(await talksOf(box), {
        'person bob@example.net': ['1'],
        'unclear': ['x0', 'x1', 'x2', 'x3'],
      });
      final unclear = (await conversationsOf(box)).first;
      expect(
        [unclear.key, unclear.claimedNames, unclear.unread],
        ['', isEmpty, 4],
      );
      expect(unclear.newest!.from, isNull);
    });

    test('a mail found to be false leaves the person it names', () async {
      await arrive(const Letter(from: _bob, id: 'a@x', subject: '1'));
      final last = await arrive(
        const Letter(from: _bob, answers: ['a@x'], id: 'b@x', subject: '2'),
      );
      final before = await only();
      expect(await talksOf(box), {
        'person bob@example.net': ['1 2'],
      });
      await verdict(last, VerdictResult.unverified);
      expect(await talksOf(box), {
        'person bob@example.net': ['1 2'],
      });
      await verdict(last, VerdictResult.failed);
      expect(await talksOf(box), {
        'person bob@example.net': ['1'],
        'unclear': ['2'],
      });
      // Whoever looks at it is told that it came from no one known.
      expect((await box.conversations.mail(last))!.mail.verdict, isNotNull);
      await verdict(last, VerdictResult.verified);
      expect((await only()).id, before.id);
    });

    test('a list, and one of its authors writing privately', () async {
      await arrive(
        const Letter(
          from: _bob,
          to: 'talk@lists.example',
          list: '"Lantern Talk" <Talk.Lantern.Example>',
          id: 'a@x',
          subject: 'l1',
        ),
      );
      await arrive(
        const Letter(
          from: _carol,
          to: 'talk@lists.example',
          list: '<talk.lantern.example>',
          references: ['a@x'],
          subject: 'l2',
        ),
      );
      await arrive(
        const Letter(from: _bob, references: ['a@x'], subject: 'private'),
      );
      expect(await talksOf(box), {
        'list talk.lantern.example': ['l1 l2'],
        'person bob@example.net': ['private'],
      });
      final list = (await conversationsOf(box)).last;
      expect(list.claimedNames, ['Lantern Talk']);
      expect(
        [for (final m in await filedIn(box, list.id)) m.mail.from!.name],
        ['Carol', 'Bob'],
      );
    });
  });

  group('mails of the user', () {
    test('belong to the first recipient, the others are shown', () async {
      await arrive(
        const Letter(
          from: _anna,
          to: '$_anna, $_carol, $_bob',
          cc: 'dave@example.net',
          subject: '1',
        ),
        folder: sent,
        flags: MailFlags.seen,
      );
      expect(await talksOf(box), {
        'person carol@example.net': ['1'],
      });
      final one = await only();
      expect(
        [one.claimedNames, one.unread],
        [
          ['Carol'],
          0,
        ],
      );
      final [filed] = await filedIn(box, one.id);
      expect(filed.isOwn, isTrue);
      expect(filed.mail.to, hasLength(3));
      expect(filed.mail.cc.single.address, 'dave@example.net');
    });

    test('join the lane that they answer, before and after it came', () async {
      await arrive(
        const Letter(
          from: _anna,
          to: _bob,
          answers: ['b1@x'],
          id: 'a1@x',
          subject: 'mine',
        ),
        folder: sent,
      );
      await arrive(const Letter(from: _bob, id: 'b1@x', subject: 'his'));
      await arrive(const Letter(from: _bob, id: 'b2@x', subject: 'other'));
      expect(await talksOf(box), {
        'person bob@example.net': ['mine his', 'other'],
      });
    });

    test('stay with a mail that wants its answers elsewhere', () async {
      const answer = Letter(
        from: _anna,
        to: 'help@shop.example',
        references: ['s1@x'],
        id: 'a1@x',
        subject: 'answer',
      );
      await arrive(answer, folder: sent);
      expect(await talksOf(box), {
        'person help@shop.example': ['answer'],
      });
      final order = await arrive(
        const Letter(
          from: 'Shop <noreply@shop.example>',
          replyTo: 'Help <help@shop.example>',
          id: 's1@x',
          subject: 'order',
        ),
      );
      expect(await talksOf(box), {
        'person noreply@shop.example': ['answer order'],
      });
      // Without that mail nobody would know why it stands there.
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, gone: [(2, 2)]),
      );
      await box.forgetLost(DateTime(2100));
      expect(await box.mail(order), isNull);
      expect(await talksOf(box), {
        'person help@shop.example': ['answer'],
      });
    });

    test('an answer to a list, and one to its author alone', () async {
      await arrive(
        const Letter(
          from: _bob,
          to: 'talk@lists.example',
          list: '<talk.lantern.example>',
          post: '<mailto:talk@lists.example>',
          id: 'l1@x',
          subject: 'question',
        ),
      );
      await arrive(
        const Letter(
          from: _anna,
          to: _bob,
          cc: 'talk@lists.example',
          references: ['l1@x'],
          subject: 'to-all',
        ),
        folder: sent,
      );
      await arrive(
        const Letter(
          from: _anna,
          to: _bob,
          references: ['l1@x'],
          subject: 'to-him',
        ),
        folder: sent,
      );
      expect(await talksOf(box), {
        'list talk.lantern.example': ['question to-all'],
        'person bob@example.net': ['to-him'],
      });
    });

    test('an address for answers takes nothing from whom it names', () async {
      await arrive(const Letter(from: _bob, id: 'b1@x', subject: 'his'));
      // Mallory was a recipient and knows the ID.
      await arrive(
        const Letter(
          from: 'mallory@example.com',
          replyTo: _bob,
          id: 'b1@x',
          subject: 'trap',
        ),
      );
      await arrive(
        const Letter(
          from: _anna,
          to: _bob,
          answers: ['b1@x'],
          subject: 'secret',
        ),
        folder: sent,
      );
      expect(await talksOf(box), {
        'person bob@example.net': ['his secret'],
        'person mallory@example.com': ['trap'],
      });
    });

    test('to oneself: one mail, as sent and as it came', () async {
      const note = Letter(from: _anna, to: _anna, id: 'n@x', subject: 'note');
      final first = await arrive(note, folder: sent, flags: MailFlags.seen);
      final second = await arrive(note);
      expect(await talksOf(box), {
        'self': ['note'],
      });
      final one = await only();
      // It is read once both are.
      expect((one.count, one.unread), (1, 1));
      final [filed] = await filedIn(box, one.id);
      expect(
        [filed.mail.id, filed.copies],
        [
          first,
          [second],
        ],
      );
      expect((await box.conversations.mail(second))!.mail.id, first);
      await box.enqueue([(second, const FlagWork(add: MailFlags.seen))]);
      expect((await only()).unread, 0);
      // The first one goes, and the other one takes its place.
      await box.enqueue([(first, MoveWork(from: sent, to: trash))]);
      final [left] = await filedIn(box, one.id);
      expect(
        [left.mail.id, left.copies, left.laneId],
        [second, isEmpty, filed.laneId],
      );
    });

    test('mails that only look alike are all shown', () async {
      const mine = Letter(from: _anna, to: _bob, id: 'n@x', subject: 'offer');
      await arrive(mine, folder: sent);
      for (final other in const [
        Letter(from: _anna, to: _bob, id: 'n@x', subject: 'other'),
        Letter(from: _anna, to: _bob, id: 'm@x', subject: 'offer'),
        Letter(
          from: _anna,
          to: _bob,
          id: 'n@x',
          subject: 'offer',
          written: 'Tue, 01 Dec 2026 10:00:01 +0000',
        ),
        // From somebody else, two alike are two.
        Letter(from: _bob, id: 'n@x', subject: 'offer'),
        Letter(from: _bob, id: 'n@x', subject: 'offer'),
      ]) {
        await arrive(other);
      }
      expect((await only()).count, 6);
      // A forged one shows as soon as it is known not to be confirmed.
      final forged = await arrive(mine);
      expect((await only()).count, 6);
      await verdict(forged, VerdictResult.unverified);
      expect((await only()).count, 7);
    });

    test('every address of the user in every account counts', () async {
      const mail = Letter(
        from: 'anna.work@example.com',
        to: _bob,
        subject: '1',
      );
      await arrive(mail);
      await arrive(
        const Letter(
          from: _anna,
          to: 'Anna.Work@example.com, $_carol',
          subject: '2',
        ),
      );
      expect((await talksOf(box)).keys, {'person anna.work@example.com'});
      // It belongs to another account, which was never opened here.
      final other = await store.addAccount(inventedAccount('ben'));
      final id = await (await store.box(other.id))
          .saveIdentity(MailIdentity(address: 'ANNA.work@example.com'));
      const known = {
        'person bob@example.net': ['1'],
        'person carol@example.net': ['2'],
      };
      expect(await talksOf(box), known);
      await store.close();
      await storage.closeAll();
      store = await storage.openStore();
      box = await store.box((await store.accounts()).first.id);
      expect(await talksOf(box), known);
      await (await store.box(other.id)).removeIdentity(id);
      expect((await talksOf(box)).keys, {'person anna.work@example.com'});
    });

    test('a question that turns out to be the own one holds nothing', () async {
      await arrive(
        const Letter(
          from: 'anna.work@example.com',
          replyTo: 'help@shop.example',
          id: 'q@x',
          subject: 'question',
        ),
      );
      await arrive(
        const Letter(
          from: _anna,
          to: 'help@shop.example',
          answers: ['q@x'],
          subject: 'answer',
        ),
      );
      expect(await talksOf(box), {
        'person anna.work@example.com': ['question answer'],
      });
      final id = await box.saveIdentity(
        MailIdentity(address: 'anna.work@example.com'),
      );
      expect(await talksOf(box), {
        'self': ['question'],
        'person help@shop.example': ['answer'],
      });
      await box.removeIdentity(id);
      expect(await talksOf(box), {
        'person anna.work@example.com': ['question answer'],
      });
      // The same if nobody has confirmed the question.
      await verdict(1, VerdictResult.unverified);
      expect(await talksOf(box), hasLength(1));
      await box.saveIdentity(MailIdentity(address: 'anna.work@example.com'));
      expect(await talksOf(box), {
        'self': ['question'],
        'person help@shop.example': ['answer'],
      });
    });

    test('an account that is removed takes its addresses along', () async {
      await arrive(
        const Letter(from: 'ben@example.org', to: _bob, subject: '1'),
      );
      final other = await store.addAccount(inventedAccount('ben'));
      expect((await talksOf(box)).keys, {'person bob@example.net'});
      await store.removeAccount(other.id);
      expect((await talksOf(box)).keys, {'person ben@example.org'});
    });
  });

  test('an account that was closed hears of it when it opens', () async {
    await arrive(const Letter(from: 'ben@example.org', to: _bob, subject: '1'));
    final other = await store.addAccount(inventedAccount('ben'));
    expect((await talksOf(box)).keys, {'person bob@example.net'});
    final id = box.accountId;
    await store.close();
    await storage.closeAll();
    store = await storage.openStore();
    await store.removeAccount(other.id);
    // Not even here the address of a removed account stays.
    final rows = await dumpOf(storage.opened['mail']!);
    expect('$rows', isNot(contains('ben@')));
    box = await store.box(id);
    expect((await talksOf(box)).keys, {'person ben@example.org'});
  });

  group('lanes', () {
    test('hold together over mails that are missing', () async {
      await arrive(
        const Letter(id: '3@x', references: ['1@x', '2@x'], subject: '3'),
      );
      await arrive(const Letter(id: '4@x', references: ['1@x'], subject: '4'));
      await arrive(const Letter(id: '5@x', subject: '3'));
      expect(await talksOf(box), {
        'person bob@example.net': ['3', '3 4'],
      });
    });

    test('nobody gets into the lane of another person', () async {
      await arrive(const Letter(from: _bob, id: '1@x', subject: 'b'));
      await arrive(
        const Letter(
          from: 'Bob <mallory@example.com>',
          id: '1@x',
          references: ['1@x'],
          answers: ['1@x'],
          subject: 'b',
        ),
      );
      final all = await conversationsOf(box);
      expect(all, hasLength(2));
      expect(all.map((one) => one.count), [1, 1]);
    });

    test('a late mail joins two, and all that hangs on them stays', () async {
      final first = await arrive(const Letter(id: '1@x', subject: '1'));
      await arrive(const Letter(id: '3@x', answers: ['2@x'], subject: '3'));
      final conversation = (await only()).id;
      final [newer, older] = await lanesOf(box, conversation);
      expect(newer.id, greaterThan(older.id));
      await box.conversations.nameLane(newer.id, 'Holiday');
      final late = await arrive(
        const Letter(id: '2@x', answers: ['1@x'], subject: '2'),
      );
      final [both] = await lanesOf(box, conversation);
      expect((both.id, both.name, both.count), (older.id, 'Holiday', 3));
      // A draft that was begun in the other one still finds it.
      expect((await box.conversations.lane(newer.id))!.id, older.id);
      for (final id in [newer.id, older.id]) {
        expect(await filedIn(box, conversation, lane: id), hasLength(3));
      }
      expect(await filedIn(box, conversation, lane: 99), isEmpty);
      await box.conversations.nameLane(older.id, 'Work');
      expect((await box.conversations.lane(newer.id))!.name, 'Work');
      await box.conversations.nameLane(older.id, null);
      expect((await box.conversations.lane(newer.id))!.name, isNull);
      await box.conversations.nameLane(newer.id, 'Holiday');
      // Each has its own number again without it.
      await box.enqueue([(late, MoveWork(from: inbox, to: trash))]);
      expect(
        {for (final lane in await lanesOf(box, conversation)) lane.id},
        {older.id, newer.id},
      );
      // The first mail of a lane goes, its number and its name stay.
      await box.cancel([(await box.entries()).single.id]);
      await box.enqueue([(first, MoveWork(from: inbox, to: trash))]);
      final [left] = await lanesOf(box, conversation);
      expect((left.id, left.name, left.count), (older.id, 'Holiday', 2));
    });

    test('of which all is deleted come back as they were', () async {
      final mail = await arrive(const Letter(id: '1@x', subject: '1'));
      final before = await only();
      final [lane] = await lanesOf(box, before.id);
      await box.conversations.nameLane(lane.id, 'Work');
      final [entry] = await box.enqueue([
        (mail, MoveWork(from: inbox, to: trash)),
      ]);
      expect(await conversationsOf(box), isEmpty);
      expect(await box.conversations.lane(lane.id), isNull);
      expect(await box.conversations.mail(mail), isNull);
      await box.cancel([entry]);
      expect((await only()).id, before.id);
      expect((await lanesOf(box, before.id)).single.name, 'Work');
    });

    test('are joined and separated by the user', () async {
      for (var i = 1; i <= 3; i++) {
        await arrive(Letter(id: '$i@x', subject: '$i'));
      }
      final id = (await only()).id;
      final [third, second, first] = await lanesOf(box, id);
      await box.conversations.joinLanes(third.id, second.id);
      expect(await talksOf(box), {
        'person bob@example.net': ['1', '2 3'],
      });
      await arrive(const Letter(id: '4@x', references: ['3@x'], subject: '4'));
      await box.conversations.rebuildConversations();
      expect(await talksOf(box), {
        'person bob@example.net': ['1', '2 3 4'],
      });
      await box.conversations.separateLanes(third.id);
      expect(await talksOf(box), {
        'person bob@example.net': ['1', '2', '3 4'],
      });
      expect((await box.conversations.lane(third.id))!.id, third.id);
      await expectLater(
        box.conversations.joinLanes(first.id, first.id),
        refuses(),
      );
      await arrive(const Letter(from: _carol, subject: 'c'));
      final [other] = await lanesOf(box, (await conversationsOf(box)).first.id);
      await expectLater(
        box.conversations.joinLanes(first.id, other.id),
        refuses(),
      );
      await expectLater(
        box.conversations.joinLanes(first.id, 999),
        refuses(RefusalReason.notFound),
      );
    });
  });

  group('what is shown', () {
    test('nothing out of spam, trash and drafts', () async {
      final junk = await box.folder('Junk', role: FolderRole.archive);
      await arrive(const Letter(subject: '1'), folder: junk);
      await arrive(
        const Letter(subject: '2'),
        flags: MailFlags(const [MailFlag.draft]),
      );
      final id = await arrive(const Letter(subject: '3'));
      expect((await only()).count, 2);
      // The user says what the folder is for.
      await box.chooseRole(junk, FolderRole.junk);
      expect(await talksOf(box), {
        'person bob@example.net': ['3'],
      });
      await box.chooseRole(junk, null);
      expect((await only()).count, 2);
      // Archived: it goes from the inbox, not from the conversation.
      await box.enqueue([(id, MoveWork(from: inbox, to: sent))]);
      expect((await only()).count, 2);
      expect((await box.page(inbox)).mails, hasLength(1));
    });

    test('a mail that is being sent, and none that never was', () async {
      final mail = const Letter(
        from: _anna,
        to: _bob,
        subject: 'mine',
      ).toMail(50);
      Stream<List<int>> bytes() =>
          Stream.fromIterable([mail.head, List.filled(100, 65)]);
      final work = SendWork(
        sender: 'anna@example.org',
        recipients: ['bob@example.net'],
      );
      final first = await box.send(mail, bytes(), work);
      expect((await only()).newest!.id, first.mailId);
      await box.cancel([first.entryId]);
      expect(await conversationsOf(box), isEmpty);
      await box.forgetLost(DateTime(2100));

      final second = await box.send(mail, bytes(), work);
      await box.begin([second.entryId]);
      await box.settle(second.entryId, const EntryDone());
      // The folder for sent mails was not read yet.
      expect((await only()).newest!.id, second.mailId);
      await box.arrive(sent, {++uid: mail}, flags: MailFlags.seen);
      expect((await only()).count, 1);
      // One of which the bytes never came does not show for a moment.
      final seen = <int>[];
      final broken = box.send(
        const Letter(from: _anna, to: _carol).toMail(51),
        () async* {
          seen.add((await conversationsOf(box)).length);
          yield [1];
        }(),
        work,
      );
      await expectLater(broken, refuses());
      expect(seen, [1]);
    });

    test('pages go back and forth and miss nothing', () async {
      for (var i = 0; i < 23; i++) {
        // Some at the same time.
        await box.arrive(inbox, {
          ++uid: Letter(
            id: '$i@x',
            references: [if (i.isEven && i > 0) '0@x'],
            subject: '$i',
          ).toMail(++delivery, received: start.add(Duration(minutes: i ~/ 3))),
        });
      }
      final one = await only();
      final all = [
        for (final m in await filedIn(box, one.id, limit: 7)) m.mail.subject,
      ];
      expect(all, [for (var i = 22; i >= 0; i--) '$i']);
      final forth = <String>[];
      var from = (await filedIn(box, one.id)).last;
      forth.add(from.mail.subject);
      while (true) {
        final page = await box.conversations.mails(
          one.id,
          newer: from.cursor,
          limit: 5,
        );
        forth.addAll(page.mails.reversed.map((m) => m.mail.subject));
        from = page.mails.first;
        if (!page.hasNewer) break;
      }
      expect(forth, [for (var i = 0; i < 23; i++) '$i']);
      final lane = (await box.conversations.mail(1))!.laneId;
      expect(
        [
          for (final m in await filedIn(box, one.id, lane: lane, limit: 2))
            m.mail.subject,
        ],
        [for (var i = 22; i >= 0; i -= 2) '$i'],
      );
      await expectLater(
        box.conversations.mails(one.id, older: from.cursor, newer: from.cursor),
        refuses(),
      );
    });

    test('whoever stays is on one page, whatever happens between', () async {
      DateTime time(int i) => switch (i % 10) {
        0 => DateTime.utc(1970),
        // From far ahead: it would stay at the top for ever.
        1 => DateTime.utc(2099),
        _ => start.add(Duration(minutes: i ~/ 4)),
      };
      Letter letter(int i) => Letter(
        from: i < 40 ? _bob : 'user$i@example.net',
        id: '$i@x',
        subject: '$i',
      );
      await box.arrive(inbox, {
        for (var i = 0; i < 80; i++)
          ++uid: letter(i).toMail(i + 1, received: time(i)),
      });
      final bob = (await box.conversations.withPerson('bob@example.net'))!;
      final mails = <String>[], people = <String>[];
      MailCursor? older;
      ConversationCursor? after;
      for (var step = 0; step < 100; step++) {
        final page = await box.conversations.mails(
          bob.id,
          older: older,
          limit: 3,
        );
        mails.addAll(page.mails.map((one) => one.mail.subject));
        older = page.mails.lastOrNull?.cursor ?? older;
        if (step == 0 || after != null) {
          final list = await box.conversations.page(after: after, limit: 3);
          people.addAll(list.conversations.map((one) => one.key));
          after = list.next;
        }
        // The mail at which the next page begins goes, another one arrives, and
        // lanes that nobody has seen yet become one.
        if (step < 5) {
          await box.enqueue([
            (page.mails.last.mail.id, MoveWork(from: inbox, to: trash)),
          ]);
          await box.arrive(inbox, {
            ++uid: Letter(
              references: ['${20 + step}@x', '${30 + step}@x'],
              subject: 'new $step',
            ).toMail(100 + step, received: start.add(const Duration(days: 1))),
          });
        }
        if (!page.hasOlder && after == null) break;
      }
      expect(mails.toSet(), containsAll([for (var i = 0; i < 40; i++) '$i']));
      expect(mails.toSet(), hasLength(mails.length));
      expect(people.toSet(), hasLength(41));
      expect(people, hasLength(41));
      // What the server says about the future is not believed.
      final first = (await box.conversations.mails(bob.id)).mails.first;
      expect(first.mail.received.isAfter(DateTime.utc(2027, 2)), isFalse);
    });

    test('every change is told', () async {
      final heard = <Set<int>>[];
      store.changes.listen((change) => heard.add(change.conversations));
      final id = await arrive(const Letter(id: '1@x'));
      final one = (await only()).id;
      await verdict(id, VerdictResult.failed);
      await pumpEventQueue();
      final other = (await only()).id;
      expect(heard, [
        {one},
        {one, other},
      ]);
    });
  });

  group('names of the user', () {
    test('keep an empty conversation, and no other', () async {
      await arrive(const Letter(subject: '1'));
      final one = await only();
      await box.conversations.nameConversation(one.id, ' My\n friend ');
      expect((await only()).name, 'My friend');
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 1)]),
      );
      await box.forgetLost(DateTime(2100));
      expect(await conversationsOf(box), isEmpty);
      final kept = await box.conversations.withPerson('bob@EXAMPLE.net');
      expect((kept!.id, kept.count, kept.newest), (one.id, 0, null));
      await arrive(const Letter(subject: '2'));
      expect((await only()).id, one.id);
      await box.conversations.nameConversation(one.id, null);
      expect((await only()).name, isNull);
      await expectLater(
        box.conversations.nameConversation(one.id, ' \u200B '),
        refuses(),
      );
      await expectLater(
        box.conversations.nameConversation(99, 'x'),
        refuses(RefusalReason.notFound),
      );
      expect(await box.conversations.withPerson('nobody'), isNull);
      expect(await box.conversations.conversation(99), isNull);
    });
  });

  group('whom to join', () {
    Future<(List<String>, List<String>)> offered(
      String address, [
      String query = '',
    ]) async {
      final one = (await box.conversations.withPerson(address))!;
      final (:likely, :others) = await box.conversations.candidates(
        one.id,
        query: query,
      );
      return (
        [for (final one in likely) one.key],
        [for (final one in others) one.key],
      );
    }

    test('first the same house and the same name', () async {
      for (final from in [
        'Orders <orders.1234@shop.co.uk>', 'Lea <lea@mail.shop.co.uk>', //
        'other@else.co.uk', 'Lea <lea@gmail.com>', 'two@gmail.com',
        'Info <info@else.co.uk>', 'Info <info@shop.co.uk>',
        // Each user of a host has a part of its own.
        'a@anna.github.io', 'b@bob.github.io',
      ]) {
        await arrive(Letter(from: from));
      }
      final (likely, others) = await offered('lea@mail.shop.co.uk');
      expect(likely, [
        'info@shop.co.uk', 'lea@gmail.com', 'orders.1234@shop.co.uk', //
      ]);
      expect(others, [
        'b@bob.github.io', 'a@anna.github.io', 'info@else.co.uk', //
        'two@gmail.com', 'other@else.co.uk',
      ]);
      // Every other company has an "Info", and everybody can be at a provider.
      expect((await offered('info@else.co.uk')).$1, ['other@else.co.uk']);
      expect((await offered('two@gmail.com')).$1, isEmpty);
      expect((await offered('a@anna.github.io')).$1, isEmpty);
      // The search, without a meaning for signs.
      final (found, rest) = await offered('lea@mail.shop.co.uk', ' LEA ');
      expect(found, ['lea@gmail.com']);
      expect(rest, isEmpty);
      expect((await offered('lea@mail.shop.co.uk', 'github')).$2, hasLength(2));
      for (final nothing in ['%', '_', r'\', 'nobody']) {
        final (likely, others) = await offered('lea@mail.shop.co.uk', nothing);
        expect([...likely, ...others], isEmpty);
      }
    });

    test('the list of providers', () {
      for (final domain in [
        'gmail.com', 'gmx.de', 'web.de', 'proton.me', //
        // Our own ones.
        'gmx.ch', 'sfr.fr', 'btinternet.com', 'daum.net',
      ]) {
        expect(isPersonalDomain(domain), isTrue);
      }
      expect(isPersonalDomain('example.org'), isFalse);
      expect(isPersonalDomain(''), isFalse);
    });
  });

  group('the whole thread', () {
    Future<Map<String, bool>> threadOf(int mail) async => {
      for (final one in (await box.conversations.thread(mail)).mails)
        one.filed.mail.subject: one.isStranger,
    };

    test('goes through all conversations', () async {
      final first = await arrive(
        const Letter(
          from: _bob,
          to: '$_anna, $_carol',
          id: '1@x',
          subject: '1',
        ),
      );
      await arrive(
        const Letter(
          from: _carol,
          to: _bob,
          cc: '$_anna, dave@example.net',
          id: '2@x',
          answers: ['1@x'],
          subject: '2',
        ),
      );
      await arrive(
        const Letter(
          from: _anna,
          to: _carol,
          id: '3@x',
          answers: ['2@x'],
          subject: '3',
        ),
        folder: sent,
      );
      final last = await arrive(
        const Letter(
          from: 'dave@example.net',
          answers: ['3@x'],
          id: '4@x',
          subject: '4',
        ),
      );
      await arrive(const Letter(from: _bob, id: '9@x', subject: 'other'));
      expect(await talksOf(box), hasLength(3));
      for (final mail in [first, last]) {
        expect(await threadOf(mail), {
          '1': false,
          '2': false,
          '3': false,
          '4': false,
        });
      }
    });

    test('marks a stranger on a list too', () async {
      Letter onList(String from, String subject, {String? cc}) => Letter(
        from: from,
        to: 'talk@lists.example',
        cc: cc,
        list: '<talk.example>',
        references: const ['1@x'],
        subject: subject,
      );
      final first = await arrive(onList(_bob, '1', cc: _carol));
      await arrive(onList(_carol, '2'));
      await arrive(onList('Bob <mallory@example.com>', '3'));
      expect(await threadOf(first), {'1': false, '2': false, '3': true});
    });

    test('marks whoever hangs on without being asked', () async {
      final first = await arrive(
        const Letter(from: _bob, id: '1@x', subject: '1'),
      );
      await arrive(
        const Letter(
          from: 'mallory@example.com',
          to: '$_anna, eve@example.com',
          references: ['1@x', 'own@x'],
          id: '2@x',
          subject: 'm1',
        ),
      );
      // Her friend is brought in by nobody but her.
      await arrive(
        const Letter(
          from: 'eve@example.com',
          to: 'mallory@example.com',
          references: ['1@x'],
          subject: 'm2',
        ),
      );
      // What only she leads to is no part of it.
      await arrive(
        const Letter(
          from: 'carol@example.com',
          references: ['own@x'],
          subject: 'c',
        ),
      );
      final forged = await arrive(
        const Letter(
          from: _bob,
          to: '$_anna, mallory@example.com',
          references: ['1@x'],
          subject: 'forged',
        ),
      );
      await verdict(forged, VerdictResult.unverified);
      expect(await threadOf(first), {
        '1': false,
        'm1': true,
        'm2': true,
        'forged': false,
      });
      await expectLater(
        box.conversations.thread(99),
        refuses(RefusalReason.notFound),
      );
    });
  });
}
