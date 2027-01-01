// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations and lanes against a slow model that knows no database.
//
// One test brings the same mails in many orders, in portions, with repetitions,
// verdicts and deletions on the way, and wants the same end each time. The other
// plays histories in which everything can happen, and compares after each step:
//     ORDERS=5000 dart test test/talks/random_test.dart
//     HISTORIES=500 dart test test/talks/random_test.dart
//     SEED=17 dart test test/talks/random_test.dart
@Timeout(Duration(minutes: 60))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talk_model.dart';
import '../support/talks.dart';

T _one<T>(Random random, List<T> of) => of[random.nextInt(of.length)];

const _people = [
  'bob@example.net', 'Bob@example.net', 'carol@example.net', //
  'dave+x@example.com', 'dave@example.com', 'noreply@shop.example.net',
  'help@example.net', 'news@mail.example.net', 'lea.berg@example.net',
  'lea.berg2@example.net',
  // A house of the user as soon as he has an address there.
  'noreply@example.com', 'help@mail.example.com',
];
const _names = [
  'Example', 'example.net', 'The Example', 'the  EXAMPLE', 'Lea Berg', //
  'Lantern', 'Info',
];
const _mine = ['anna@example.org', 'anna.work@example.com'];
const _lists = ['talk.example', 'news.example'];

/// Mails that name each other in every way, honest or not. Many have the same
/// Message-ID, some name themselves or each other in a circle, and some IDs
/// belong to no mail at all.
List<Letter> _letters(Random random, int count) {
  final ids = [for (var i = 0; i < count ~/ 4; i++) '$i@example.net'];
  bool chance(int percent) => random.nextInt(100) < percent;
  String author() => chance(35)
      ? _one(random, _mine)
      : chance(5)
      ? 'nobody'
      : _one(random, chance(50) ? _people.sublist(0, 1) : _people);
  String several(int most) => [
    for (var i = 0; i <= random.nextInt(most); i++)
      _one(
        random,
        chance(30)
            ? _mine
            : chance(40)
            ? _people.sublist(0, 1)
            : _people,
      ),
  ].join(', ');
  return [
    for (var i = 0; i < count; i++)
      Letter(
        from: chance(3)
            ? null
            : '${chance(5)
                      ? 'Name $i '
                      : chance(60)
                      ? '${_names[random.nextInt(_names.length)]} '
                      : ''}'
                  '<${author()}>',
        unsubscribe: chance(60) ? '<https://example.net/u>' : null,
        to: chance(5) ? null : several(3),
        cc: chance(25) ? several(2) : null,
        replyTo: chance(15) ? several(2) : null,
        id: chance(90) ? _one(random, ids) : null,
        answers: [if (chance(40)) _one(random, ids)],
        references: [
          if (chance(60))
            for (var j = 0; j <= random.nextInt(3); j++) _one(random, ids),
        ],
        list: chance(15) ? '<${_one(random, _lists)}>' : null,
        post: chance(10) ? '<mailto:${_one(random, _people)}>' : null,
        subject: chance(50) ? 'the same' : 'Subject $i',
        written: chance(50)
            ? 'Tue, 01 Dec 2026 10:00:00 +0000'
            : 'Tue, 01 Dec 2026 10:00:${10 + i % 50} +0000',
      ),
  ];
}

String? _addressOf(NewMail mail) => mail.from?.address;

/// What is stored of a mail and does not depend on when it came: its header
/// block has a number of its own.
String _tokenOf(NewMail mail) => '${mail.received.millisecondsSinceEpoch}';

/// The conversations and lanes that the store has, with tokens for mails.
Future<Map<String, Set<Set<String>>>> _storedLanes(MailBox box) async {
  final result = <String, Set<Set<String>>>{};
  for (final one in await conversationsOf(box)) {
    // That with himself and the unclear one have the same name here.
    final lanes = result[_nameOf({...one.addresses})] ??= {};
    for (final lane in await lanesOf(box, one.id)) {
      lanes.add({
        for (final filed in await filedIn(box, one.id, lane: lane.id)) ...[
          '${filed.mail.received.millisecondsSinceEpoch}',
          for (final copy in filed.copies) await _copyToken(box, copy),
        ],
      });
    }
  }
  return result;
}

/// Of a conversation, by all that are one in it.
String _nameOf(Set<String> keys) => (keys.toList()..sort()).join(' + ');

Future<String> _copyToken(MailBox box, int id) async =>
    'copy ${(await box.mail(id))!.received.millisecondsSinceEpoch}';

/// Sets in sets, as text that can be compared.
List<String> _said(Map<String, Set<Set<String>>> lanes) => [
  for (final MapEntry(key: name, value: some) in lanes.entries)
    for (final lane in some) '$name: ${(lane.toList()..sort()).join(' ')}',
]..sort();

/// The same from the model.
Map<String, Set<Set<String>>> _modelLanes(TalkModel model) {
  final copies = model.copies();
  final groups = <Object, (Set<String>, Set<Set<String>>)>{};
  for (final lane in model.lanes()) {
    final place = model.mails[lane.first]!.place!;
    final (keys, lanes) = groups.putIfAbsent(
      // All that are unclear have no key, as all that the user wrote to himself.
      model.groupOf(place),
      () => ({}, {}),
    );
    if (place.$2.isNotEmpty) keys.add(place.$2);
    lanes.add({
      for (final id in lane)
        '${copies.containsKey(id) ? 'copy ' : ''}'
            '${_tokenOf(model.mails[id]!.mail)}',
    });
  }
  return {
    for (final (keys, lanes) in groups.values)
      _nameOf(keys): {...?_nameless(groups, keys), ...lanes},
  };
}

/// The conversation with himself and the unclear one have the same name here.
Set<Set<String>>? _nameless(
  Map<Object, (Set<String>, Set<Set<String>>)> groups,
  Set<String> keys,
) => keys.isNotEmpty
    ? null
    : {
        for (final (others, lanes) in groups.values)
          if (others.isEmpty) ...lanes,
      };

/// What is different at the end of an order from its beginning.
typedef _World = ({
  List<Letter> letters,
  Map<int, String> folders,
  Map<int, VerdictResult> verdicts,
  Set<int> gone,
});

Future<void> _bringInOrder(MailBox box, _World world, Random random) async {
  final folders = {
    for (final path in ['INBOX', 'Sent', 'Trash', 'Junk', 'Archive'])
      path: await box.folder(
        path,
        role: FolderRole.values.asNameMap()[path.toLowerCase()],
      ),
  };
  final all = [for (var i = 0; i < world.letters.length; i++) i];
  switch (random.nextInt(4)) {
    case 0:
      // The newest first, as in a first sync.
      all.sort((a, b) => b.compareTo(a));
    case 1:
      // The last days, and later the older ones.
      final cut = random.nextInt(all.length);
      all
        ..sort((a, b) => (a < cut ? 1 : 0).compareTo(b < cut ? 1 : 0))
        ..setAll(0, [
          for (final i in all)
            if (i >= cut) i,
          for (final i in all)
            if (i < cut) i,
        ]);
    case _:
      all.shuffle(random);
  }
  final uids = <String, int>{};
  final places = <int, (String, int)>{};
  final stored = <int, int>{};
  Future<void> bring(List<int> some, String path) async {
    final mails = {
      for (final i in some)
        uids[path] = (uids[path] ?? 0) + 1: world.letters[i].toMail(i + 1),
    };
    await box.arrive(folders[path]!, mails);
    for (final (n, uid) in mails.keys.indexed) {
      places[some[n]] = (path, uid);
    }
  }

  for (var at = 0; at < all.length;) {
    final some = all.skip(at).take(1 + random.nextInt(8)).toList();
    at += some.length;
    for (final path in folders.keys) {
      final here = [
        for (final i in some)
          if ((world.folders[i] ?? 'INBOX') == path) i,
      ];
      if (here.isEmpty) continue;
      await bring(here, path);
      // Broken off, and told once more.
      if (random.nextInt(5) == 0) {
        await box.arrive(folders[path]!, {
          for (final i in here) places[i]!.$2: world.letters[i].toMail(i + 1),
        });
      }
    }
    for (final mail in await box.allMails()) {
      stored[mail.received.difference(start).inMinutes - 1] = mail.id;
    }
    // Moved there and back.
    if (random.nextInt(4) == 0) {
      final i = _one(random, all.take(at).toList());
      if (places[i] case (final path, final uid)
          when path != 'Trash' && !world.gone.contains(i)) {
        await box.applyNews(
          FolderNews(
            folderId: folders[path]!,
            uidValidity: 1,
            gone: [(uid, uid)],
          ),
        );
        await bring([i], random.nextBool() ? 'Trash' : 'Archive');
        final (between, there) = places[i]!;
        await bring([i], path);
        await box.applyNews(
          FolderNews(
            folderId: folders[between]!,
            uidValidity: 1,
            gone: [(there, there)],
          ),
        );
      }
    }
  }
  final later = [
    for (final MapEntry(key: i, value: result) in world.verdicts.entries)
      () async {
        if (await box.mail(stored[i]!) == null) return;
        await box.saveVerdict(
          stored[i]!,
          SenderVerdict(result, checked: start),
        );
      },
    for (final i in world.gone)
      () async {
        final (path, uid) = places[i]!;
        await box.applyNews(
          FolderNews(
            folderId: folders[path]!,
            uidValidity: 1,
            gone: [(uid, uid)],
          ),
        );
        await box.forgetLost(DateTime(2100));
      },
  ]..shuffle(random);
  for (final step in later) {
    await step();
  }
}

/// The end of [world] by the model alone.
List<String> _endOf(_World world) {
  final model = TalkModel()..own.addAll(_mine);
  for (final (i, letter) in world.letters.indexed) {
    if (world.gone.contains(i)) continue;
    final mail = letter.toMail(i + 1);
    final folder = world.folders[i] ?? 'INBOX';
    model.mails[i] = ModelLetter(i, mail, _addressOf(mail))
      ..verdict = world.verdicts[i]
      ..isHidden = folder == 'Trash' || folder == 'Junk';
  }
  model.settle();
  return _said(_modelLanes(model));
}

final class _History {
  _History(this.seed) : _random = Random(seed);

  final int seed;
  final Random _random;
  final model = TalkModel()..own.add(_mine.first);
  final log = <String>[];
  late final MailStorage storage;
  late MailStore store;
  late MailBox box;
  final _uids = <int, int>{};
  late final _letters24 = _letters(_random, 24);
  final _conversations = <Place, int>{};
  final _said = <int>{};
  final _heard = <int>{};
  String? _alias;

  bool _chance(int percent) => _random.nextInt(100) < percent;

  Future<void> _open() async {
    store = await storage.openStore(
      now: () => start.add(const Duration(days: 9)),
    );
    final accounts = await store.accounts();
    final id = accounts.isEmpty
        ? (await store.addAccount(inventedAccount())).id
        : accounts.single.id;
    box = await store.box(id);
    store.changes.listen((change) => _heard.addAll(change.conversations));
  }

  Future<void> run(int steps) async {
    storage = await MailStorage.temporary(isPlain: true);
    try {
      await _open();
      for (final (path, role) in [
        ('INBOX', FolderRole.inbox),
        ('Archive', null),
        ('Trash', FolderRole.trash),
        ('Junk', FolderRole.junk),
        ('Drafts', FolderRole.drafts),
      ]) {
        await box.folder(path, role: role);
      }
      for (var i = 0; i < steps; i++) {
        final before = {for (final id in model.mails.keys) id};
        await _step();
        await _compare(before);
      }
      await store.close();
    } on Object {
      stdout.writeln('SEED=$seed\n${log.join('\n')}');
      rethrow;
    } finally {
      await storage.dispose();
    }
  }

  Future<List<MailFolder>> get _folders => box.folders();

  /// One thing that can happen.
  Future<void> _step() async {
    final folders = await _folders;
    final folder = _one(_random, folders);
    final mail = model.mails.isEmpty
        ? null
        : _one(_random, [...model.mails.keys]);
    MailFlags flags() => MailFlags.fromBits(
      _random.nextInt(2) + (_chance(5) ? MailFlag.draft.bit : 0),
    );
    switch (_random.nextInt(100)) {
      case < 35:
        final some = {
          for (var i = 0; i <= _random.nextInt(4); i++)
            _random.nextInt(_letters24.length),
        };
        final to = _chance(60)
            ? folders.firstWhere((f) => f.path == 'INBOX')
            : folder;
        log.add('arrive $some in ${to.path}');
        await box.applyNews(
          FolderNews(
            folderId: to.id,
            uidValidity: 1,
            arrived: [
              for (final i in some)
                ArrivedMail(
                  _uids[to.id] = (_uids[to.id] ?? 0) + 1,
                  flags(),
                  _letters24[i].toMail(i + 1),
                ),
            ],
          ),
        );
      case < 50:
        final known = [...(await box.knownUids(folder.id)).keys];
        if (known.isEmpty) return;
        final uid = _one(_random, known);
        log.add('gone $uid from ${folder.path}');
        await box.applyNews(
          FolderNews(folderId: folder.id, uidValidity: 1, gone: [(uid, uid)]),
        );
      case < 58:
        final known = [...(await box.knownUids(folder.id)).keys];
        if (known.isEmpty) return;
        final uid = _one(_random, known);
        log.add('marks of $uid in ${folder.path}');
        await box.applyNews(
          FolderNews(
            folderId: folder.id,
            uidValidity: 1,
            flags: {uid: flags()},
          ),
        );
      case < 68 when mail != null:
        final places = await box.placesOf(mail);
        if (places.isEmpty) return;
        final from = _one(_random, places).folderId;
        final to = _one(_random, folders).id;
        if (from == to) return;
        log.add('move $mail from $from to $to');
        await box.enqueue([(mail, MoveWork(from: from, to: to))]);
      case < 73:
        final entries = await box.entries();
        if (entries.isEmpty) return;
        final entry = _one(_random, entries);
        if (entry.state == EntryState.waiting && _chance(50)) {
          final ready = await box.readyEntries();
          if (!ready.any((one) => one.id == entry.id)) return;
          await box.begin([entry.id]);
          final fails = _chance(50);
          log.add('entry ${entry.id} ${fails ? 'fails' : 'is done'}');
          await box.settle(
            entry.id,
            fails ? const EntryFailed(EntryProblem.refused) : const EntryDone(),
          );
        } else {
          log.add('cancel ${entry.id}');
          await box.cancel([entry.id]);
        }
      case < 80 when mail != null:
        final result = _one(_random, VerdictResult.values);
        log.add('verdict $mail ${result.name}');
        await box.saveVerdict(mail, SenderVerdict(result, checked: start));
        model.mails[mail]!.verdict = result;
      case < 84:
        log.add('forget');
        await box.forgetLost(DateTime(2100));
      case < 86:
        final path = _one(_random, ['Archive', 'Trash']);
        final role = _one(_random, [null, FolderRole.junk, FolderRole.archive]);
        log.add('role of $path: ${role?.name}');
        await box.chooseRole(
          folders.firstWhere((f) => f.path == path).id,
          role,
        );
      case < 89:
        log.add('alias ${_alias == null ? 'comes' : 'goes'}');
        if (_alias case final id?) {
          await box.removeIdentity(id);
          model.own.remove(_mine.last);
          _alias = null;
        } else {
          // Capitals are no other address of the user.
          _alias = await box.saveIdentity(
            MailIdentity(address: 'Anna.Work@example.com'),
          );
          model.own.add(_mine.last);
        }
      case < 91:
        await _joinOrPart();
      case < 93:
        await _joinOrPartTalks();
      case < 95:
        await _name();
      case < 97:
        log.add('rebuild');
        final before = await _tables();
        await box.conversations.rebuildConversations();
        expect(await _tables(), before);
      case _:
        log.add('restart');
        await store.close();
        await storage.closeAll();
        await _open();
    }
  }

  Future<void> _joinOrPart() async {
    final all = await conversationsOf(box);
    if (all.isEmpty) return;
    final every = await lanesOf(box, _one(_random, all).id);
    // Lanes of two addresses cannot be joined.
    final place = model.mails[_laneOf(_one(_random, every).id).first]!.place;
    final lanes = [
      for (final lane in every)
        if (model.mails[_laneOf(lane.id).first]!.place == place) lane,
    ];
    if (lanes.length < 2 || _chance(30)) {
      final lane = _one(_random, lanes).id;
      log.add('part $lane');
      await box.conversations.separateLanes(lane);
      final numbers = model.numbersIn(_laneOf(lane));
      model.joined.removeWhere(
        (pair) => numbers.contains(pair.$1) && numbers.contains(pair.$2),
      );
    } else {
      final [one, other, ...] = [for (final lane in lanes) lane.id]
        ..shuffle(_random);
      log.add('join $one $other');
      await box.conversations.joinLanes(one, other);
      model.joined.add((one, other));
    }
  }

  Map<int, Place> _rows = const {};

  /// The rows of all conversations, also of those that show nothing.
  Future<Map<int, Place>> _readRows() async => {
    for (final row in await storage.opened['mail_1']!.query('conversations'))
      row['id']! as int: (
        ConversationKind.values.byName(row['kind']! as String),
        row['key']! as String,
      ),
  };

  /// All that are one with [id].
  Set<Place> _groupOf(int id) {
    final group = model.groupOf(_rows[id]!);
    return {
      for (final place in _rows.values)
        if (model.groupOf(place) == group) place,
    };
  }

  Future<void> _joinOrPartTalks() async {
    _rows = await _readRows();
    final all = [
      for (final one in await conversationsOf(box))
        if (const {
          ConversationKind.person, ConversationKind.list, //
        }.contains(one.kind))
          one,
    ];
    final sides = {...model.sides}, hands = {...model.hands};
    final HandsBefore before;
    final joined = [
      for (final one in all)
        if (one.addresses.length > 1) one,
    ];
    if (joined.isNotEmpty && _chance(50)) {
      final id = _one(_random, joined).id;
      final group = _groupOf(id);
      log.add('separate $id');
      before = await box.conversations.separate(id);
      final gone = {
        for (final place in group) ?model.sides.remove(place),
        for (final place in group) ?model.hands[model.bondOf(place)],
      };
      model.hands.removeWhere((_, side) => gone.contains(side));
      // Nothing that the user had joined: then the rule was it.
      if ({for (final place in group) model.groupOf(place)}.length == 1) {
        model.hands[model.bondOf(group.first)!] = null;
      }
    } else if (all.length > 1) {
      final [one, other, ...] = [for (final one in all) one.id]
        ..shuffle(_random);
      log.add('join $one $other');
      final group = {..._groupOf(one), ..._groupOf(other)};
      before = await box.conversations.join([one, other]);
      final old = {for (final place in group) ?model.sides[place]};
      final side = model.nextSide++;
      model.hands.updateAll((_, at) => old.contains(at) ? side : at);
      for (final place in group) {
        if (model.bondOf(place) case final bond?
            when _rows.values.every(
              (one) => group.contains(one) || model.bondOf(one) != bond,
            )) {
          model.hands.putIfAbsent(bond, () => side);
        }
        model.sides[place] = side;
      }
    } else {
      return;
    }
    if (_chance(40)) {
      log.add('undo');
      await box.conversations.restore(before);
      model.sides
        ..clear()
        ..addAll(sides);
      model.hands
        ..clear()
        ..addAll(hands);
    }
  }

  Future<void> _name() async {
    final all = await conversationsOf(box);
    if (all.isEmpty) return;
    final name = _chance(70) ? 'name ${log.length}' : null;
    final lane = _one(_random, await lanesOf(box, _one(_random, all).id)).id;
    log.add('name of $lane: $name');
    await box.conversations.nameLane(lane, name);
    model.nameLane(_laneOf(lane), name);
  }

  Set<int> _laneOf(int number) => model.lanes().firstWhere(
    (mails) => mails.any((id) => model.numbers[id]?.contains(number) ?? false),
  );

  /// The tables that are derived, and the numbers of lanes.
  Future<Map<String, List<String>>> _tables() async => {
    for (final MapEntry(:key, :value) in (await dumpOf(
      storage.opened['mail_1']!,
    )).entries)
      if (const {
        'filed', 'knots', 'conversations', 'conversation_counts', //
        'lane_counts', 'topics', 'joined', 'hands', 'talk_counts',
      }.contains(key))
        key: value,
  };

  /// Whether a mail is hidden or unread, from its places as anybody can ask
  /// for them.
  Future<void> _look(ModelLetter mail, List<MailFolder> folders) async {
    bool hides(int id) {
      final folder = folders.firstWhere((f) => f.id == id);
      return folder.path != 'INBOX' &&
          const {
            null, FolderRole.junk, FolderRole.trash, FolderRole.drafts, //
            FolderRole.flagged,
          }.contains(folder.role);
    }

    final places = await box.placesOf(mail.id);
    if (places.isEmpty) return;
    final seen = {for (final place in places) place.folderId};
    for (final entry in await box.entries(mailId: mail.id)) {
      if (entry.work case MoveWork(:final from, :final to?)
          when entry.state != EntryState.failed && seen.remove(from)) {
        seen.add(to);
      }
    }
    mail
      ..isHidden =
          seen.every(hides) ||
          places.any((place) => place.shownFlags.has(MailFlag.draft))
      ..isUnread = places.any(
        (place) =>
            !hides(place.folderId) && !place.shownFlags.has(MailFlag.seen),
      );
  }

  Future<void> _compare(Set<int> before) async {
    final folders = await _folders;
    final stored = {for (final mail in await box.allMails()) mail.id: mail};
    for (final mail in stored.values) {
      model.mails.putIfAbsent(mail.id, () {
        final i = mail.received.difference(start).inMinutes - 1;
        final letter = _letters24[i].toMail(i + 1);
        return ModelLetter(mail.id, letter, _addressOf(letter));
      });
    }
    before.difference(stored.keys.toSet()).forEach(model.delete);
    for (final mail in model.mails.values) {
      await _look(mail, folders);
    }
    model.settle(deleted: before.difference(stored.keys.toSet()));

    _rows = await _readRows();
    model.keepHands(_rows);
    model.sides.removeWhere((place, _) => !_rows.containsValue(place));
    // Who stands for each group: the oldest one.
    final heads = <Object, int>{};
    for (final MapEntry(key: id, value: place) in _rows.entries) {
      heads.update(
        model.groupOf(place),
        (other) => min(id, other),
        ifAbsent: () => id,
      );
      // Its number is the same as long as it is there.
      expect(
        _conversations.putIfAbsent(place, () {
          expect(_said.add(id), isTrue, reason: 'a number given twice');
          return id;
        }),
        id,
      );
    }
    final wanted = <int, List<(int, bool)>>{};
    for (final MapEntry(key: place, value: mails)
        in model.conversations().entries) {
      (wanted[heads[model.groupOf(place)]!] ??= []).addAll(mails);
    }
    for (final mails in wanted.values) {
      mails.sort(
        (a, b) => TalkModel.byTime(model.mails[b.$1]!, model.mails[a.$1]!),
      );
    }
    final found = await conversationsOf(box, limit: 1 + _random.nextInt(4));
    expect({for (final one in found) one.id}, wanted.keys.toSet());
    final times = [for (final one in found) one.newest!.received];
    expect(times, [...times]..sort((a, b) => b.compareTo(a)));
    final copies = model.copies();
    final lanes = {
      for (final lane in model.lanes())
        for (final id in lane) id: lane,
    };
    final numbered = <Set<int>, int>{};
    for (final one in found) {
      final mails = wanted[one.id]!;
      expect(one.addresses.toSet(), {
        for (final place in _groupOf(one.id))
          if (place.$2.isNotEmpty && model.conversations().containsKey(place))
            place.$2,
      });
      // Every number of the group leads to it.
      for (final MapEntry(key: id, value: place) in _rows.entries) {
        if (heads[model.groupOf(place)] != one.id) continue;
        expect((await box.conversations.conversation(id))!.id, one.id);
      }
      final filed = await filedIn(box, one.id, limit: 1 + _random.nextInt(4));
      expect([for (final f in filed) f.mail.id], [for (final m in mails) m.$1]);
      expect(
        (one.count, one.unread, one.newest!.id),
        (mails.length, mails.where((m) => m.$2).length, mails.first.$1),
      );
      for (final f in filed) {
        final lane = lanes[f.mail.id]!;
        expect(numbered.putIfAbsent(lane, () => f.laneId), f.laneId);
        expect(f.copies.toSet(), {
          for (final MapEntry(:key, :value) in copies.entries)
            if (value == f.mail.id) key,
        });
        expect(f.isOwn, () {
          final author = model.mails[f.mail.id]!.author;
          return author != null &&
              model.own.contains(author.toLowerCase()) &&
              model.mails[f.mail.id]!.verdict != VerdictResult.failed;
        }());
      }
      final listed = await lanesOf(box, one.id, limit: 1 + _random.nextInt(3));
      final times = [for (final lane in listed) lane.newest];
      expect(times, [...times]..sort((a, b) => b.compareTo(a)));
      expect(
        {for (final lane in listed) lane.id: (lane.count, lane.unread)},
        {
          for (final id in {for (final f in filed) f.laneId})
            id: (
              filed.where((f) => f.laneId == id).length,
              mails.where((m) => m.$2 && numbered[lanes[m.$1]!] == id).length,
            ),
        },
      );
    }
    expect(numbered.length, model.lanes().length);
    expect(numbered.values.toSet().length, numbered.length);
    // In the order of the mails, so that several new ones are told apart.
    for (final MapEntry(key: lane, value: number)
        in numbered.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value))) {
      final [topic] = await storage.opened['mail_1']!.query(
        'topics',
        where: 'id = ?',
        whereArgs: [number],
      );
      expect(
        model.wrongNumber(lane, number, topic['mail_id']! as int),
        isNull,
        reason: '$lane',
      );
    }
    for (final MapEntry(key: lane, value: number) in numbered.entries) {
      expect(
        (await box.conversations.lane(number))!.name,
        model.nameOf(lane),
        reason: 'the name of $number',
      );
    }
    // Every number that a lane ever had still leads to it.
    for (final MapEntry(key: id, value: numbers) in model.numbers.entries) {
      for (final number in numbers) {
        final now = await box.conversations.lane(number);
        final lane = lanes[id];
        expect(now?.id, lane == null ? null : numbered[lane]);
      }
    }
    // One whose mails are all hidden is still there, and one without a mail is
    // forgotten.
    _conversations.removeWhere((_, id) => !_rows.containsKey(id));
    final [kept] = await storage.opened['mail_1']!.rawQuery(
      'SELECT count(*) AS n FROM conversations c '
      'WHERE c.side IS NULL AND NOT EXISTS '
      '(SELECT 1 FROM filed WHERE conversation_id = c.id) AND NOT EXISTS '
      '(SELECT 1 FROM topics WHERE conversation_id = c.id)',
    );
    expect(kept['n'], 0);
  }
}

void main() {
  final environment = Platform.environment;
  final seed = int.tryParse(environment['SEED'] ?? '');
  final orders = int.parse(environment['ORDERS'] ?? '1000');
  final count = int.parse(environment['HISTORIES'] ?? '40');

  test('$orders orders of the same mails give the same lanes', () async {
    const worlds = 20;
    var lanes = 0, joined = 0;
    for (var w = 0; w < worlds; w++) {
      final random = Random(w);
      final world = (
        letters: _letters(random, 30),
        folders: {
          for (var i = 0; i < 30; i++)
            if (random.nextInt(4) == 0)
              i: _one(random, ['Sent', 'Trash', 'Junk', 'Archive']),
        },
        verdicts: {
          for (var i = 0; i < 30; i++)
            if (random.nextInt(4) == 0) i: _one(random, VerdictResult.values),
        },
        gone: {
          for (var i = 0; i < 30; i++)
            if (random.nextInt(8) == 0) i,
        },
      );
      final end = _endOf(world);
      lanes += end.length;
      joined += end.where((lane) => lane.split(' ').length > 4).length;
      final storage = await MailStorage.temporary(isPlain: true);
      try {
        final store = await storage.openStore(
          now: () => start.add(const Duration(days: 9)),
        );
        for (var order = 0; order < (orders / worlds).ceil(); order++) {
          final account = await store.addAccount(inventedAccount('anna'));
          final box = await store.box(account.id);
          // Nothing is killed here, so nothing has to reach the disk.
          for (final db in storage.opened.values) {
            await db.execute('PRAGMA synchronous = OFF');
          }
          await box.saveIdentity(MailIdentity(address: _mine.last));
          await _bringInOrder(box, world, Random(w * 100000 + order));
          expect(
            _said(await _storedLanes(box)),
            end,
            reason: 'world $w, order $order',
          );
          await store.removeAccount(account.id);
        }
        await store.close();
      } finally {
        await storage.dispose();
      }
    }
    stdout.writeln('$lanes lanes, $joined of three mails or more');
    // The worlds are not too simple.
    expect(lanes, greaterThan(150));
    expect(joined, greaterThan(25));
  }, skip: seed != null);

  test('${seed ?? count} histories are as in the model', () async {
    var surprises = 0;
    for (final one in [
      if (seed == null)
        for (var i = 0; i < count; i++) i
      else
        seed,
    ]) {
      final history = _History(one);
      await history.run(60);
      surprises += history.model.surprises;
    }
    stdout.writeln('$surprises numbers were not foreseen');
  });
}
