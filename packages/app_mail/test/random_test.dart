// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Histories at random, compared after every step with a second model that knows
// no database. Each history can be played again by its seed:
//     HISTORIES=2000 dart test test/random_test.dart
//     SEED=17 dart test test/random_test.dart
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_model.dart';
import 'support/mail_storage.dart';

/// A list that is only read again when the store says that it has changed.
/// Whatever it does not say shows as a difference.
final class _Screen {
  final lists = <int, List<(int, bool)>>{};
  final mails = <int, String>{};
  final entries = <int, String>{};
  List<String> folders = [];

  Future<void> hear(MailBox box, MailChange change) async {
    final all = await box.folders();
    if (change.hasNewFolders) {
      folders = [for (final folder in all) _folder(folder)];
      lists.removeWhere((id, _) => !all.any((folder) => folder.id == id));
    }
    for (final id in change.folders) {
      if (all.any((folder) => folder.id == id)) lists[id] = await list(box, id);
    }
    for (final id in change.mails) {
      final mail = await box.mail(id);
      mail == null
          ? mails.remove(id)
          : mails[id] = await describe(box, mail.id);
    }
    if (change.entries.isEmpty) return;
    final queue = {for (final e in await box.entries()) e.id: e};
    for (final id in change.entries) {
      queue[id] == null ? entries.remove(id) : entries[id] = _entry(queue[id]!);
    }
  }

  static String _folder(MailFolder folder) => '${folder.id} ${folder.path}';

  static String _entry(MailEntry entry) =>
      '${entry.mailId} ${entry.state.name} ${entry.tries}';

  static Future<List<(int, bool)>> list(
    MailBox box,
    int folderId, {
    int limit = 200,
  }) async {
    final result = <(int, bool)>[];
    MailCursor? after;
    do {
      final page = await box.page(folderId, after: after, limit: limit);
      for (final one in page.mails) {
        result.add((one.mail.id, one.flags.has(MailFlag.seen)));
      }
      after = page.next;
    } while (after != null);
    return result;
  }

  static Future<String> describe(MailBox box, int id) async => [
    for (final p in await box.placesOf(id))
      '${p.folderId}/${p.uid} ${p.flags.bits} ${p.shownFlags.bits} '
          '${p.isLeaving}',
  ].join(', ');

  Future<void> expectRight(MailBox box) async {
    expect(folders, [for (final f in await box.folders()) _folder(f)]);
    for (final folder in await box.folders()) {
      expect(lists[folder.id] ?? [], await list(box, folder.id));
    }
    expect(mails, {
      for (final mail in await box.allMails())
        mail.id: await describe(box, mail.id),
    });
    expect(entries, {for (final e in await box.entries()) e.id: _entry(e)});
  }
}

final class _History {
  _History(this.seed) : _random = Random(seed);

  final int seed;
  final Random _random;
  final model = MailModel();
  final screen = _Screen();
  final log = <String>[];
  late final MailStorage storage;
  late MailStore store;
  late MailBox box;
  var now = start.add(const Duration(days: 30));
  final _uids = <int, int>{};

  /// Some differ in one thing only, and many have the same Message-ID.
  late final _pool = () {
    final hasProvider = _random.nextInt(3) == 0;
    return [
      for (var i = 0; i < 14; i++)
        inventedMail(
          i ~/ 2,
          subject: 'same',
          messageId: i.isEven ? '<a@example.net>' : null,
          size: 1000 + i % 3,
          received: start.add(Duration(minutes: _random.nextInt(4))),
          // Some servers give an ID to more than one.
          providerId: hasProvider ? 'p${i % 9}' : null,
        ),
    ];
  }();

  T _one<T>(List<T> of) => of[_random.nextInt(of.length)];
  bool _chance(int percent) => _random.nextInt(100) < percent;
  MailFlags get _flags => MailFlags.fromBits(_random.nextInt(8));

  Future<void> _open() async {
    store = await storage.openStore(now: () => now);
    final accounts = await store.accounts();
    final id = accounts.isEmpty
        ? (await store.addAccount(inventedAccount())).id
        : accounts.single.id;
    box = await store.box(id);
    store.changes.listen(_changes.add);
  }

  final _changes = <MailChange>[];

  Future<void> run(int steps) async {
    storage = await MailStorage.temporary();
    try {
      await _open();
      await _setFolders();
      for (var i = 0; i < steps; i++) {
        now = now.add(Duration(seconds: _random.nextInt(3)));
        await _step();
        await _compare();
      }
      await store.close();
    } on Object {
      stdout.writeln('SEED=$seed\n${log.join('\n')}');
      rethrow;
    } finally {
      await storage.dispose();
    }
  }

  /// Both do it, or both refuse.
  Future<void> _both(
    String name,
    bool Function() ofModel,
    Future<void> Function() ofStore,
  ) async {
    log.add(name);
    final isRight = ofModel();
    try {
      await ofStore();
      expect(isRight, isTrue, reason: 'the store did it');
    } on AccountException {
      expect(isRight, isFalse, reason: 'the store refused');
    }
  }

  FolderNews _news(ModelFolder folder) {
    final known = [...folder.places.keys];
    final next = _uids[folder.id] ??= 1;
    final count = _random.nextInt(5);
    _uids[folder.id] = next + count;
    return FolderNews(
      folderId: folder.id,
      uidValidity: folder.uidValidity! + (_chance(4) ? 1 : 0),
      gone: [if (known.isNotEmpty && _chance(50)) (_one(known), _one(known))]
          .map((r) => (min(r.$1, r.$2), max(r.$1, r.$2)))
          .toList(),
      arrived: [
        for (var i = 0; i < count; i++)
          model.mails.isNotEmpty && _chance(15)
              ? ArrivedCopy(next + i, _flags, _one(model.mails).id)
              : ArrivedMail(next + i, _flags, _one(_pool)),
        if (known.isNotEmpty && _chance(10))
          ArrivedMail(_one(known), _flags, _one(_pool)),
      ],
      flags: {
        for (final uid in known)
          if (_chance(20)) uid: _flags,
      },
      uidNext: _chance(50) ? next + count : null,
      modSeq: _chance(50) ? _random.nextInt(1000) : null,
    );
  }

  Future<void> _setFolders() async {
    final paths = ['INBOX', 'Archive', 'Trash', 'Old']
      ..removeWhere((path) => path != 'INBOX' && _chance(15));
    log.add('folders $paths');
    await box.setFolders([for (final p in paths) ListedFolder(path: p)]);
    model.setFolders({
      for (final folder in await box.folders()) folder.path: folder.id,
    }, now);
    for (final folder in [...model.folders]) {
      if (folder.uidValidity != null) continue;
      await box.openFolder(folder.id, 1);
      model.open(folder.id, 1, now);
    }
  }

  Future<void> _step() async {
    final folder = _one(model.folders);
    final entry = model.entries.isEmpty ? null : _one(model.entries);
    switch (_random.nextInt(100)) {
      case < 30:
        final news = _news(folder);
        // A pool of one server never has two IDs of a provider in one news
        // that the model would order otherwise.
        await _both(
          'news ${folder.id} gone ${news.gone} '
          'arrived ${[for (final a in news.arrived) a.uid]}',
          () => model.apply(news, now),
          () => box.applyNews(news),
        );
      case < 34:
        final validity = folder.uidValidity! + _random.nextInt(2);
        if (validity != folder.uidValidity) _uids[folder.id] = 1;
        log.add('open ${folder.id} $validity');
        model.open(folder.id, validity, now);
        await box.openFolder(folder.id, validity);
      case < 37:
        await _setFolders();
      case < 57:
        if (model.mails.isEmpty) return;
        final changes = <(int, EntryWork)>[
          for (var i = 0; i <= _random.nextInt(3); i++)
            (
              _one(model.mails).id,
              model.folders.length > 1 && _chance(40)
                  ? _move()
                  : FlagWork(
                      add: MailFlags.fromBits(1 + _random.nextInt(3)),
                      remove: MailFlags.fromBits(4 * _random.nextInt(2)),
                    ),
            ),
        ];
        final due = now.add(Duration(seconds: _random.nextInt(4)));
        log.add('enqueue ${[for (final (id, w) in changes) '$id $w']}');
        expect(
          await box.enqueue(changes, due: due),
          model.enqueue(changes, due),
        );
      case < 70 when entry != null:
        await _both(
          'begin ${entry.id}',
          () => model.begin(entry.id, now),
          () => box.begin([entry.id]),
        );
      case < 82 when entry != null:
        // Void ones are left out.
        final news = [if (_chance(50)) _news(folder)];
        final end = switch (_random.nextInt(5)) {
          0 => EntryPostponed(
            now.add(Duration(seconds: _random.nextInt(3))),
            EntryProblem.noConnection,
            news: news,
          ),
          1 => EntryFailed(EntryProblem.refused, news: news),
          2 => EntryUnknown(EntryProblem.noConnection, news: news),
          _ => EntryDone(news: news),
        };
        await _both(
          'settle ${entry.id} $end',
          () => model.settle(entry.id, end, now),
          () => box.settle(entry.id, end),
        );
      case < 87 when entry != null:
        await _both(
          'cancel ${entry.id}',
          () => model.cancel(entry.id, now),
          () => box.cancel([entry.id]),
        );
      case < 91 when entry != null:
        final mayRepeat = _chance(50);
        await _both(
          'retry ${entry.id}',
          () => model.retry(entry.id, now, mayRepeat: mayRepeat),
          () => box.retry(entry.id, mayRepeat: mayRepeat),
        );
      case < 96:
        final before = now.subtract(Duration(seconds: _random.nextInt(5)));
        log.add('forget');
        model.forgetLost(before);
        await box.forgetLost(before);
      case _:
        log.add('restart');
        await store.close();
        await storage.closeAll();
        await _open();
        model.restart();
        // A new screen reads everything.
        screen
          ..folders = []
          ..lists.clear()
          ..mails.clear()
          ..entries.clear();
        _changes
          ..clear()
          ..add(
            MailChange(
              box.accountId,
              hasNewFolders: true,
              folders: {for (final f in await box.folders()) f.id},
              mails: {for (final m in await box.allMails()) m.id},
              entries: {for (final e in await box.entries()) e.id},
            ),
          );
    }
  }

  MoveWork _move() {
    final [from, to, ...] = [...model.folders]..shuffle(_random);
    return MoveWork(from: from.id, to: to.id);
  }

  Future<void> _compare() async {
    final folders = {for (final f in await box.folders()) f.id: f};
    expect(folders.length, model.folders.length);
    for (final folder in model.folders) {
      final wanted = model.list(folder.id);
      expect(
        await _Screen.list(box, folder.id, limit: 1 + _random.nextInt(5)),
        wanted,
        reason: folder.path,
      );
      final stored = folders[folder.id]!;
      expect(
        (stored.count, stored.unread, stored.uidValidity, stored.uidNext),
        (
          wanted.length,
          wanted.where((one) => !one.$2).length,
          folder.uidValidity,
          folder.uidNext,
        ),
      );
      expect(stored.modSeq, folder.modSeq);
      expect(await box.knownUids(folder.id), {
        for (final MapEntry(key: uid, value: place) in folder.places.entries)
          uid: place.flags,
      });
    }
    expect(
      [for (final mail in await box.allMails()) mail.id],
      [for (final mail in model.mails) mail.id],
    );
    expect(
      [for (final e in await box.entries()) (e.id, e.mailId, e.state)],
      [for (final e in model.entries) (e.id, e.mailId, e.state)],
    );
    expect(
      [for (final e in await box.readyEntries()) e.id],
      [
        for (final e in model.entries)
          if (model.isReady(e, now)) e.id,
      ],
    );
    await pumpEventQueue(times: 2);
    for (final change in _changes) {
      await screen.hear(box, change);
    }
    _changes.clear();
    await screen.expectRight(box);
  }
}

void main() {
  final environment = Platform.environment;
  final seed = int.tryParse(environment['SEED'] ?? '');
  final count = int.parse(environment['HISTORIES'] ?? '60');

  test('${seed ?? count} histories end as in the model', () async {
    for (final one in [
      if (seed == null)
        for (var i = 0; i < count; i++) i
      else
        seed,
    ]) {
      await _History(one).run(60);
    }
  });
}
