// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Two things that need no second model. Whatever happens and is taken back in
// any order leaves everything as it was, with all numbers and names. And the
// same mails, brought into an empty mailbox in another order and in other
// portions, look the same there.
//     WORLDS=500 dart test test/talks/undo_test.dart
//     SEED=17 dart test test/talks/undo_test.dart
@Timeout(Duration(minutes: 60))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/talks/filing.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

typedef _Undo = (String, Future<void> Function());

final class _World {
  _World(this.seed) : random = Random(seed);

  final int seed;
  final Random random;
  final log = <String>[];
  late final MailStorage storage;
  late final MailStore store;
  late final MailBox box;
  late final Map<String, int> folders;
  final letters = <int, (Letter, DateTime)>{};
  final verdicts = <int, VerdictResult>{};
  var _uid = 0;

  bool chance(int percent) => random.nextInt(100) < percent;
  T one<T>(List<T> of) => of[random.nextInt(of.length)];

  static const _people = [
    'bob@example.net', 'BOB@example.net', 'Bob@Example.net', //
    'carol@example.net', 'noreply@shop.example', 'Help@shop.example',
    'help@shop.example', 'mallory@example.com',
  ];
  static const _mine = [
    'anna@example.org', 'Anna@example.org', 'work@example.com', //
    'ben@example.org',
  ];

  Letter _letter(int i) {
    String id() => '${random.nextInt(14)}@x';
    String person() => one(chance(35) ? _mine : _people);
    return Letter(
      from: chance(4) ? null : 'N${random.nextInt(3)} <${person()}>',
      to: chance(6)
          ? null
          : [for (var n = 0; n <= random.nextInt(3); n++) person()].join(', '),
      cc: chance(20) ? person() : null,
      replyTo: chance(25) ? person() : null,
      id: chance(85) ? id() : null,
      answers: [if (chance(35)) id()],
      references: [
        if (chance(45))
          for (var n = 0; n <= random.nextInt(3); n++) id(),
      ],
      list: chance(12) ? '<talk.example>' : null,
      post: chance(12) ? '<mailto:${person()}>' : null,
      subject: chance(40) ? 'same' : '$i',
    );
  }

  /// Many at the same time, and some that lie about it.
  DateTime _time() => switch (random.nextInt(12)) {
    0 => DateTime.utc(1970),
    1 => DateTime.utc(2099),
    _ => start.add(Duration(minutes: random.nextInt(12))),
  };

  static Future<MailBox> _fill(MailStore store) async {
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    for (final (path, role) in [
      ('INBOX', FolderRole.inbox), ('Archive', null), //
      ('Trash', FolderRole.trash), ('Junk', FolderRole.junk),
    ]) {
      await box.folder(path, role: role);
    }
    return box;
  }

  static Future<Map<String, int>> _foldersOf(MailBox box) async => {
    for (final folder in await box.folders()) folder.path: folder.id,
  };

  Future<void> open() async {
    storage = await MailStorage.temporary(isPlain: true);
    store = await storage.openStore(
      now: () => start.add(const Duration(days: 9)),
    );
    box = await _fill(store);
    folders = await _foldersOf(box);
    await storage.opened['mail_1']!.execute('PRAGMA synchronous = OFF');
  }

  Future<void> begin() async {
    for (var i = 0; i < 24;) {
      final some = <int, NewMail>{};
      for (var n = random.nextInt(4); n >= 0 && i < 24; n--, i++) {
        final letter = _letter(i), time = _time();
        letters[i + 1] = (letter, time);
        some[++_uid] = letter.toMail(i + 1, received: time);
      }
      // One place for each mail, and the number of the mail is that of its UID.
      await box.arrive(
        folders[chance(85) ? 'INBOX' : one(['Trash', 'Archive'])]!,
        some,
        flags: chance(50) ? MailFlags.seen : MailFlags.none,
      );
    }
    for (final mail in await box.allMails()) {
      if (chance(40)) {
        verdicts[mail.id] = one(VerdictResult.values);
        await _judge(mail.id, verdicts[mail.id]!);
      }
    }
    // From here on everything is to stay, so no lane begins with a number that
    // belongs to a mail somewhere else.
    final db = storage.opened['mail_1']!;
    await db.execute('DELETE FROM loans');
    await db.execute(
      'DELETE FROM topics WHERE NOT EXISTS (SELECT 1 FROM filed f '
      'WHERE f.mail_id = topics.mail_id AND f.lane_id IS NOT NULL '
      'AND f.conversation_id = topics.conversation_id)',
    );
    await box.conversations.rebuildConversations();
    for (var i = 0; i < 6; i++) {
      final all = await conversationsOf(box);
      final talk = one(all);
      if (chance(30)) {
        await box.conversations.nameConversation(talk.id, 'talk $i');
      }
      final lanes = await lanesOf(box, talk.id);
      // Those of two addresses cannot be joined.
      final homes = {
        for (final row in await storage.opened['mail_1']!.query('topics'))
          row['id']: row['conversation_id'],
      };
      lanes.shuffle(random);
      final first = lanes.first;
      lanes
        ..removeWhere((lane) => homes[lane.id] != homes[first.id])
        ..sort((a, b) => a == first ? -1 : (b == first ? 1 : 0));
      if (lanes.length > 1 && chance(70)) {
        log.add('joined ${lanes[0].id} ${lanes[1].id}');
        await box.conversations.joinLanes(lanes[0].id, lanes[1].id);
      }
      if (chance(70)) {
        await box.conversations.nameLane(one(lanes).id, 'lane $i');
      }
    }
  }

  Future<void> _judge(int mail, VerdictResult result) =>
      box.saveVerdict(mail, SenderVerdict(result, checked: start));

  /// Does something and returns how it is taken back.
  Future<_Undo?> _do(Set<int> touched) async {
    final mail = one([...letters.keys]);
    switch (random.nextInt(10)) {
      case < 5 when touched.add(mail):
        final from = (await box.placesOf(mail)).single.folderId;
        final to = one([...folders.values]);
        if (from == to) return null;
        final [entry] = await box.enqueue([
          (mail, MoveWork(from: from, to: to)),
        ]);
        return ('move $mail from $from to $to', () => box.cancel([entry]));
      case < 7 when verdicts.containsKey(mail) && touched.add(-mail):
        final result = one(VerdictResult.values);
        await _judge(mail, result);
        return (
          'verdict $mail ${result.name}',
          () => _judge(mail, verdicts[mail]!),
        );
      case 7 when touched.add(-100):
        final id = await box.saveIdentity(
          MailIdentity(address: 'Work@example.com'),
        );
        return ('alias', () => box.removeIdentity(id));
      case 8 when touched.add(-101):
        final other = await store.addAccount(inventedAccount('ben'));
        return ('account', () => store.removeAccount(other.id));
      case 9 when touched.add(-102):
        final role = one([FolderRole.junk, FolderRole.archive]);
        await box.chooseRole(folders['Archive']!, role);
        return (
          'role ${role.name}',
          () => box.chooseRole(folders['Archive']!, null),
        );
      case _:
        return null;
    }
  }

  /// All that anybody can see, with every number.
  static Future<List<String>> view(MailBox box) async => [
    for (final one in await conversationsOf(box, limit: 3)) ...[
      '${one.id} ${one.kind.name} ${one.key} ${one.address} "${one.name}" '
          '${one.claimedNames} ${one.count}/${one.unread} ${one.newest?.id}',
      for (final lane in await lanesOf(box, one.id, limit: 2)) ...[
        '  ${lane.id} "${lane.name}" ${lane.subject} '
            '${lane.count}/${lane.unread} ${lane.newest}',
        for (final f in await filedIn(box, one.id, lane: lane.id, limit: 3))
          '    ${f.mail.id} own ${f.isOwn} copies ${f.copies} ${f.flags.bits}',
      ],
    ],
  ];

  /// The same without numbers, which another mailbox has given. [names] says
  /// which letter a mail is.
  static Future<List<String>> look(MailBox box, Map<int, int> names) async {
    final result = <String>[];
    for (final one in await conversationsOf(box)) {
      final lanes = [
        for (final lane in await lanesOf(box, one.id))
          '${lane.count}/${lane.unread} ${[
            for (final f in await filedIn(box, one.id, lane: lane.id))
              // Which of two copies is shown at the same time is left to chance.
              '${([f.mail.id, ...f.copies].map((id) => names[id]!).toList()..sort())}',
          ]..sort()}',
      ]..sort();
      result.add(
        // Which of several addresses came first is left to chance as well.
        '${one.kind.name} ${[...one.addresses]..sort()} ${one.address} '
        '${one.count}/${one.unread} $lanes',
      );
    }
    return result..sort();
  }

  Future<void> run() async {
    await open();
    try {
      await begin();
      final before = await view(box);
      for (var round = 0; round < 4; round++) {
        log.add('round $round');
        final undo = <_Undo>[];
        final touched = <int>{};
        for (var i = 0; i < 9; i++) {
          final done = await _do(touched);
          if (done == null) continue;
          log.add(done.$1);
          undo.add(done);
          if (chance(10)) await box.conversations.rebuildConversations();
          if (undo.length > 1 && chance(25)) {
            final back = undo.removeAt(random.nextInt(undo.length));
            log.add('back: ${back.$1}');
            await back.$2();
          }
        }
        for (final back in undo..shuffle(random)) {
          log.add('back: ${back.$1}');
          await back.$2();
        }
        expect(await view(box), before);
        await box.conversations.rebuildConversations();
        expect(await view(box), before, reason: 'made anew');
      }
      await _elsewhere();
      await store.close();
    } on Object {
      stdout.writeln('SEED=$seed\n${log.join('\n')}');
      rethrow;
    } finally {
      await storage.dispose();
    }
  }

  /// The same mails in another mailbox. What the user has joined is not there,
  /// so here it is taken apart first.
  Future<void> _elsewhere() async {
    for (final one in await conversationsOf(box)) {
      for (final lane in await lanesOf(box, one.id)) {
        await box.conversations.separateLanes(lane.id);
      }
    }
    final wanted = await look(box, {for (final id in letters.keys) id: id});
    final other = await MailStorage.temporary(isPlain: true);
    try {
      final store = await other.openStore(
        now: () => start.add(const Duration(days: 9)),
      );
      final box = await _fill(store);
      final folders = await _foldersOf(box);
      var uid = 0;
      final names = <int, int>{};
      for (final i in [...letters.keys]..shuffle(random)) {
        final place = (await this.box.placesOf(i)).single;
        final path = this.folders.entries
            .firstWhere((one) => one.value == place.folderId)
            .key;
        final (letter, time) = letters[i]!;
        await box.arrive(folders[path]!, {
          ++uid: letter.toMail(i, received: time),
        }, flags: place.flags);
        final id = (await box.allMails()).last.id;
        names[id] = i;
        if (verdicts[i] case final result?) {
          await box.saveVerdict(id, SenderVerdict(result, checked: start));
        }
      }
      expect(await look(box, names), wanted, reason: 'elsewhere');
      await store.close();
    } finally {
      await other.dispose();
    }
  }
}

void main() {
  final environment = Platform.environment;
  final seed = int.tryParse(environment['SEED'] ?? '');
  final from = int.parse(environment['FROM'] ?? '0');
  final count = int.parse(environment['WORLDS'] ?? '25');

  tearDown(() => Filing.portion = 500);

  test('what is taken back leaves no trace, in any order', () async {
    for (final one in [
      if (seed == null)
        for (var i = from; i < from + count; i++) i
      else
        seed,
    ]) {
      // A step of a few mails has to end like one of all.
      Filing.portion = one.isEven ? 500 : 2;
      await _World(one).run();
    }
  });
}
