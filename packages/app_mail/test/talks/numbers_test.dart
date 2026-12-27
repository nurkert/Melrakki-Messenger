// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

const _anna = 'Anna <anna@example.org>';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox, trash;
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
    trash = await box.folder('Trash', role: FolderRole.trash);
    uid = 0;
  });

  Future<int> arrive(Letter letter) async {
    await box.arrive(inbox, {++uid: letter.toMail(uid)});
    return uid;
  }

  Future<int> toTrash(int mail) async =>
      (await box.enqueue([(mail, MoveWork(from: inbox, to: trash))])).single;

  Future<Map<String, (int, String?)>> lanes() async => {
    for (final one in await conversationsOf(box))
      for (final lane in await lanesOf(box, one.id))
        [
          for (final f in (await filedIn(box, one.id, lane: lane.id)).reversed)
            f.mail.subject,
        ].join(' '): (
          lane.id,
          lane.name,
        ),
  };

  test('lanes joined by the user are joined again after an undo', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    final two = await arrive(const Letter(id: '2@x', subject: '2'));
    final conversation = (await conversationsOf(box)).single.id;
    final [b, a] = await lanesOf(box, conversation);
    await box.conversations.joinLanes(a.id, b.id);
    await box.conversations.nameLane(a.id, 'Work');
    final before = await lanes();
    for (final mail in [one, two]) {
      final entry = await toTrash(mail);
      await box.cancel([entry]);
      expect(await lanes(), before, reason: '$mail');
    }
  });

  test('a mail that comes back has the number and name it had', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    await box.conversations.nameLane(1, 'Work');
    await arrive(const Letter(id: '2@x', subject: '2'));
    final before = await lanes();
    final both = await arrive(
      const Letter(references: ['1@x', '2@x'], subject: 'both'),
    );
    final entry = await toTrash(one);
    // What had joined the two was false.
    await box.saveVerdict(
      both,
      SenderVerdict(VerdictResult.failed, checked: start),
    );
    await box.cancel([entry]);
    expect((await lanes())..remove('both'), before);
  });

  test('a number that went through several comes back to the first', () async {
    for (final i in [1, 2, 3]) {
      await arrive(Letter(references: const ['1@x'], subject: '$i'));
    }
    final before = await dumpOf(storage.opened['mail_1']!);
    final entries = [await toTrash(1), await toTrash(2)];
    expect(await lanes(), {'3': (1, null)});
    // Both in one step.
    await box.cancel(entries);
    final after = await dumpOf(storage.opened['mail_1']!);
    for (final table in ['topics', 'loans', 'filed', 'lane_counts']) {
      expect(after[table], before[table], reason: table);
    }
  });

  test('a mail that is deleted for good gives back what was lent', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    await arrive(const Letter(answers: ['1@x'], subject: '2'));
    await box.conversations.nameLane(1, 'Work');
    final entry = await toTrash(one);
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 1, gone: [(2, 2)]),
    );
    await box.forgetLost(DateTime(2100));
    expect(await lanes(), isEmpty);
    await box.cancel([entry]);
    expect(await lanes(), {'1': (1, 'Work')});
  });

  test('a lane that shows keeps its number when a mail comes back', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    final two = await arrive(
      const Letter(id: '2@x', answers: ['1@x'], subject: '2'),
    );
    await arrive(const Letter(answers: ['2@x'], subject: '3'));
    final first = await toTrash(one);
    final second = await toTrash(two);
    expect(await lanes(), {'3': (1, null)});
    await box.cancel([first]);
    final apart = await lanes();
    expect(apart['3'], (1, null));
    expect(apart['1']!.$1, greaterThan(1));
    await box.cancel([second]);
    expect(await lanes(), {'1 2 3': (1, null)});
  });

  test('what the user joined holds only in that conversation', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    final two = await arrive(const Letter(id: '2@x', subject: '2'));
    await box.conversations.joinLanes(1, 2);
    final before = await lanes();
    for (final result in [VerdictResult.failed, VerdictResult.verified]) {
      for (final mail in [one, two]) {
        await box.saveVerdict(mail, SenderVerdict(result, checked: start));
      }
      if (result == VerdictResult.failed) {
        expect((await lanes()).keys, {'1', '2'});
      }
    }
    expect(await lanes(), before);
  });

  test('nor when both go elsewhere in one step', () async {
    for (final i in [1, 2]) {
      await arrive(
        Letter(
          from: 'work@example.com',
          to: 'bob@example.net',
          id: '$i@x',
          subject: '$i',
        ),
      );
    }
    await box.conversations.joinLanes(1, 2);
    final before = await lanes();
    final id = await box.saveIdentity(
      MailIdentity(address: 'work@example.com'),
    );
    expect(await talksOf(box), {
      'person bob@example.net': ['1', '2'],
    });
    await box.removeIdentity(id);
    expect(await lanes(), before);
  });

  test('joined lanes stay joined when the first mail of one goes', () async {
    await arrive(const Letter(id: '1@x', subject: '1'));
    final two = await arrive(const Letter(id: '2@x', subject: '2'));
    await arrive(const Letter(id: '3@x', answers: ['2@x'], subject: '3'));
    await box.conversations.joinLanes(1, 2);
    final before = await lanes();
    expect(before, {'1 2 3': (1, null)});
    final entry = await toTrash(two);
    expect(await lanes(), {'1 3': (1, null)});
    await box.cancel([entry]);
    expect(await lanes(), before);
  });

  test('what goes to another conversation takes nothing along', () async {
    final only = await arrive(const Letter(id: '1@x', subject: '1'));
    await box.conversations.nameLane(1, 'Work');
    final before = await lanes();
    final conversation = (await conversationsOf(box)).single.id;
    for (final result in [VerdictResult.failed, VerdictResult.verified]) {
      await box.saveVerdict(only, SenderVerdict(result, checked: start));
      final one = (await conversationsOf(box)).single;
      final lane = (await lanesOf(box, one.id)).single;
      if (result == VerdictResult.failed) {
        expect((one.kind, lane.name), (ConversationKind.unclear, null));
        expect(lane.id, isNot(1));
        // Whatever hangs on the lane still finds the mail.
        expect((await box.conversations.lane(1))!.id, lane.id);
      } else {
        expect(one.id, conversation);
      }
    }
    expect(await lanes(), before);
    // Once the mail is gone, nothing says that there was somebody.
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 1)]),
    );
    await box.forgetLost(DateTime(2100));
    final rows = await dumpOf(storage.opened['mail_1']!);
    expect([rows['conversations'], rows['topics']], [isEmpty, isEmpty]);
  });

  test('a name goes to the lane that shows, not with a number away', () async {
    final one = await arrive(const Letter(id: '1@x', subject: '1'));
    await arrive(const Letter(id: '2@x', subject: '2'));
    final both = await arrive(
      const Letter(references: ['1@x', '2@x'], subject: 'both'),
    );
    await toTrash(both);
    await box.cancel([(await box.entries()).single.id]);
    final entry = await toTrash(one);
    await box.saveVerdict(
      both,
      SenderVerdict(VerdictResult.failed, checked: start),
    );
    // Lane 1 shows only the second mail now.
    await box.conversations.nameLane(1, 'Second');
    await box.cancel([entry]);
    expect((await lanes())..remove('both'), {
      '1': (1, null),
      '2': (2, 'Second'),
    });
  });

  test('made anew in many portions, all numbers stay', () async {
    // The own answer comes long before what it answers, and its number with it.
    await arrive(
      const Letter(
        from: _anna,
        to: 'help@shop.example',
        references: ['h@x', 's@x'],
        subject: 'answer',
      ),
    );
    await box.arrive(inbox, {
      for (var i = 0; i < 500; i++) ++uid: Letter(subject: 'n$uid').toMail(uid),
    });
    await arrive(
      const Letter(
        from: 'noreply@shop.example',
        replyTo: 'help@shop.example',
        id: 's@x',
        subject: 'order',
      ),
    );
    await arrive(
      const Letter(
        from: 'help@shop.example',
        references: ['h@x'],
        subject: 'other',
      ),
    );
    final before = await dumpOf(storage.opened['mail_1']!);
    await box.conversations.rebuildConversations();
    final after = await dumpOf(storage.opened['mail_1']!);
    for (final table in ['filed', 'topics', 'lane_counts', 'conversations']) {
      expect(after[table], before[table], reason: table);
    }
  });
}
