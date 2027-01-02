// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../content/mail_head.dart';
import '../content/mail_reader.dart';
import '../content/stored_content.dart';
import '../talks/filing.dart';
import '../talks/filing_rules.dart';
import '../talks/kept_talks.dart';
import '../talks/mail_conversations.dart';
import '../talks/together.dart';
import 'mail_checks.dart';
import 'mail_entries.dart';
import 'mail_limits.dart';
import 'mail_logos.dart';
import 'mail_mirror.dart';
import 'mail_news.dart';
import 'mail_orders.dart';
import 'mail_ports.dart';
import 'mail_rows.dart';
import 'mail_steps.dart';
import 'mail_values.dart';
import 'mail_words.dart';
import 'raw_store.dart';
import 'unsubscribed.dart';
import 'written_to.dart';

/// Takes the addresses of one account and returns those of all of them. With
/// [isOpen] the mails of all open accounts are filed with them before it ends.
typedef TakeAddresses = Future<Set<String>> Function(
  Set<String> own, {
  required bool isOpen,
});

/// All that the vault holds of one mail account. It lies in database files of
/// its own, so nothing here can reach the mails of another account.
///
/// Every method that writes does so in one transaction: whoever is stopped has
/// all of it or nothing. Methods throw only [AccountException].
final class MailBox {
  MailBox._(
    this.accountId,
    this._db,
    this._raw,
    this._composed,
    this._tell,
    this._now,
    this._takeAddresses,
  );

  final String accountId;
  final Database _db;
  final RawStore _raw;
  final void Function(MailChange change) _tell;
  final DateTime Function() _now;

  final TakeAddresses _takeAddresses;

  /// The addresses of the user in all accounts, see [ownIn].
  Set<String> _own = const {};

  /// The mails by the people and lists they are from, instead of by folders.
  late final conversations = MailConversations(_read, _write, () => _own);

  /// What can be found of the mails.
  late final words = MailWords(_read, _raw);

  /// Those that the user keeps at the top or at the end of the list.
  late final kept = KeptTalks(_read, _write);

  /// Which mails wait for a look at their sender, and whom the user knows.
  late final checks = MailChecks(_read, _write, () => _own);

  /// From which lists the user has unsubscribed.
  late final unsubscribed = Unsubscribed(_read, _write, _now);

  /// The logos of those who write.
  late final logos = MailLogos(_read, () => _own, checks);

  /// What mails say about orders, and the rules of the user for them.
  late final orders = MailOrders(accountId, _read, _write, () => _own);

  /// On a workplace device: mails from before are neither stored nor kept.
  DateTime? _oldest;

  /// Mails that are being put together to be sent. Their entry comes last.
  final Set<int> _composed;

  var _isClosed = false;

  /// Only for `MailStore`, which hands in the databases.
  @internal
  static Future<MailBox> open({
    required String accountId,
    required Database box,
    required Database raw,
    required int budget,
    required DateTime? oldest,
    required void Function(MailChange change) tell,
    required DateTime Function() now,
    required TakeAddresses takeAddresses,
  }) async {
    await bringForward(box);
    await checkOwner(box, accountId);
    // The app ended while the server was told: nobody knows what it has done.
    await box.rawUpdate(
      "UPDATE entries SET state = 'unknown', problem = 'interrupted' "
      "WHERE state = 'onItsWay'",
    );
    final composed = <int>{};
    final files = await RawStore.open(
      raw,
      accountId: accountId,
      budget: budget,
      heldMails: () async => {
        ...composed,
        for (final row in await box.rawQuery(
          'SELECT DISTINCT mail_id FROM entries '
          "WHERE kind IN ('${EntryKind.send}', '${EntryKind.upload}')",
        ))
          row['mail_id']! as int,
      },
    );
    // Whoever was stopped between the two files leaves bytes without a mail.
    final stored = await files.mailIds();
    if (stored.isNotEmpty) {
      final known = {
        for (final row in await box.rawQuery(
          'SELECT id FROM mails WHERE id IN (SELECT value FROM json_each(?))',
          [idList(stored)],
        ))
          row['id']! as int,
      };
      final orphans = stored.difference(known);
      await (oldest == null
          ? files.removeMails(orphans)
          : files.removeForGood(orphans));
    }
    final result = MailBox._(
      accountId,
      box,
      files,
      composed,
      tell,
      now,
      takeAddresses,
    );
    result._own = ownIn(
      await takeAddresses(await result._addresses(), isOpen: false),
    );
    if (oldest != null) await result.dropOld(oldest);
    await result._fileOlder();
    await result._findAuthors();
    await result._noteOlderFolders();
    result.regrouped = result._regroup();
    return result;
  }

  /// The steps of the file, and the settings that they and everything after them
  /// need.
  static Future<void> bringForward(Database box) async {
    // These hold for this connection and cannot be set within a transaction.
    await box.execute('PRAGMA foreign_keys = ON');
    // Apple's disks otherwise only promise to write. After a power cut a mail
    // that was on its way would wait again and go out a second time.
    await box.execute('PRAGMA fullfsync = ON');
    await takeSteps(box, MailSteps.box);
  }

  /// Files the mails that were stored before there were conversations, in the
  /// order of their numbers and before any new one comes. Whoever is stopped goes
  /// on from there the next time.
  Future<void> _fileOlder() async {
    while (true) {
      final rows = await _read(
        (db) => db.rawQuery(
          'SELECT m.id, h.bytes FROM mails m JOIN heads h ON h.mail_id = m.id '
          'WHERE m.id > (SELECT coalesce(max(mail_id), 0) FROM links) '
          'ORDER BY m.id LIMIT 200',
        ),
      );
      if (rows.isEmpty) return;
      final heads = await readHeadsInTime([
        for (final row in rows) row['bytes']! as Uint8List,
      ]);
      await _write((t, changes) async {
        final links = t.batch();
        for (final (i, row) in rows.indexed) {
          final id = row['id']! as int;
          links.insert('links', rowOfLinks(id, heads[i].links));
          changes.mails.add(id);
        }
        await links.commit(noResult: true);
        // The folders do not know yet which of them hide something.
        changes.hasNewFolders = true;
      });
    }
  }

  /// Mails that had no clear sender by older rules can have one by those of now.
  /// Each is read once more, from what is stored of it. Whoever is stopped goes on
  /// from there the next time.
  Future<void> _findAuthors() async {
    while (true) {
      final rows = await _read(
        (db) => db.rawQuery(
          'SELECT m.id, h.bytes FROM mails m JOIN links l ON l.mail_id = m.id '
          'JOIN heads h ON h.mail_id = m.id '
          'WHERE l.read_with = 0 AND m.from_address IS NULL LIMIT 200',
        ),
      );
      if (rows.isEmpty) return;
      final heads = await readHeadsInTime([
        for (final row in rows) row['bytes']! as Uint8List,
      ]);
      await _write((t, changes) async {
        final found = <int>[];
        final updates = t.batch();
        for (final (i, row) in rows.indexed) {
          final id = row['id']! as int;
          final (:head, :isLate) = heads[i];
          final author = switch (head?.author) {
            null => null,
            final one => MailAddress.of(one.address, one.name),
          };
          updates.update(
            'links',
            author == null
                ? {'read_with': isLate ? -lateTries : headRules}
                : rowOfLinks(id, head!.links),
            where: 'mail_id = ?',
            whereArgs: [id],
          );
          if (author == null) continue;
          found.add(id);
          updates.update(
            'mails',
            {'from_address': author.address, 'from_name': author.name},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        await updates.commit(noResult: true);
        // What was said of nobody says nothing of the one who is found.
        await MailChecks.forgetIn(t, changes, found);
      });
    }
  }

  /// Completes when all mails are filed by the rules of now, or the box closes.
  /// Nothing waits for it: until then they stand as before.
  late final Future<void> regrouped;

  /// Brings mails of an older version of the app to where they belong now, a few
  /// at a time, so that everything else goes on. Whoever is stopped does the rest
  /// the next time.
  Future<void> _regroup() async {
    try {
      await _showUnshown();
      await _readHeadsAgain();
      await _write(
        (t, changes) => Filing(t, changes, _own).renameNewsletters(),
      );
      for (var after = 0; ;) {
        final mails = await _read(
          (db) async => [
            for (final row in await db.rawQuery(
              'SELECT mail_id FROM filed WHERE rules < ${Filing.rules} '
              'AND mail_id > ? ORDER BY mail_id LIMIT 100',
              [after],
            ))
              row['mail_id']! as int,
          ],
        );
        if (mails.isEmpty) return;
        after = mails.last;
        await _write((t, changes) async {
          await Filing(t, changes, _own).refile(mails);
          await Together(t, changes, _own).lookAgainAt(mails);
        });
      }
    } on AccountException {
      // It closes, or fails altogether.
    }
  }

  Future<void> _readHeadsAgain() async {
    while (true) {
      final rows = await _read(
        (db) => db.rawQuery(
          'SELECT m.id, h.bytes FROM links l JOIN mails m ON m.id = l.mail_id '
          'JOIN heads h ON h.mail_id = m.id '
          'WHERE l.read_with BETWEEN 0 AND ${headRules - 1} LIMIT 200',
        ),
      );
      if (rows.isEmpty) return;
      final heads = await readHeadsInTime([
        for (final row in rows) row['bytes']! as Uint8List,
      ]);
      await _write((t, changes) async {
        final updates = t.batch();
        for (final (i, row) in rows.indexed) {
          final id = row['id']! as int;
          final (:head, :isLate) = heads[i];
          updates.update(
            'links',
            head == null
                ? {'read_with': isLate ? -lateTries : headRules}
                : rowOfLinks(id, head.links),
            where: 'mail_id = ?',
            whereArgs: [id],
          );
        }
        await updates.commit(noResult: true);
      });
    }
  }

  /// Tries again to read the headers that could not be read in time, each
  /// [lateTries] times in all and never more: a mail can be made so that it
  /// always takes too long. Completes when each was tried once.
  Future<void> readLate({
    @visibleForTesting
    Future<List<HeadInTime>> Function(List<Uint8List> raw) read =
        readHeadsInTime,
  }) async {
    for (var after = 0; ;) {
      final rows = await _read(
        (db) => db.rawQuery(
          'SELECT m.id, m.size, m.received_at, l.read_with, h.bytes '
          'FROM links l JOIN mails m ON m.id = l.mail_id '
          'JOIN heads h ON h.mail_id = m.id '
          'WHERE l.read_with < 0 AND m.id > ? ORDER BY m.id LIMIT 50',
          [after],
        ),
      );
      if (rows.isEmpty) return;
      after = rows.last['id']! as int;
      final heads = await read([
        for (final row in rows) row['bytes']! as Uint8List,
      ]);
      await _write((t, changes) async {
        final found = <int>[];
        for (final (i, row) in rows.indexed) {
          final id = row['id']! as int;
          final (:head, :isLate) = heads[i];
          // Somebody else can have read it meanwhile.
          final count = await t.update(
            'links',
            head != null
                ? rowOfLinks(id, head.links)
                : {
                    'read_with': isLate && row['read_with'] != -1
                        ? (row['read_with']! as int) + 1
                        : headRules,
                  },
            where: 'mail_id = ? AND read_with = ?',
            whereArgs: [id, row['read_with']],
          );
          if (count == 0 || head == null) continue;
          final mail = head.toNewMail(
            head: row['bytes']! as Uint8List,
            size: row['size']! as int,
            received: timeOf(row['received_at']! as int),
          );
          await t.update(
            'mails',
            // By what the server has said of it, it stays as it is.
            rowOfMail(mail, row['received_at']! as int)..remove('provider_id'),
            where: 'id = ?',
            whereArgs: [id],
          );
          found.add(id);
        }
        await MailChecks.forgetIn(t, changes, found);
      });
    }
  }

  /// Looks once for what the user has sent before anybody took note of it.
  Future<void> _noteOlderFolders() async {
    final isDone = await _read((db) async {
      final rows = await db.query('folders', orderBy: 'path');
      final roles = rolesIn(rows);
      return !rows.any(
        (row) => roles[row['id']] == FolderRole.sent && row['is_sent'] == 0,
      );
    });
    if (isDone) return;
    await _write((t, changes) async => changes.hasNewFolders = true);
  }

  /// The user has these addresses, in all accounts together. [changed] are those
  /// that came or went since the mails were filed. Can be many mails, so other
  /// steps come between; whoever is stopped has to do it once more.
  @internal
  Future<void> setOwnAddresses(
    Set<String> addresses,
    Set<String> changed,
  ) async {
    // Whatever comes from here on is filed with them.
    _own = ownIn(addresses);
    final mails = [
      ...await _write((t, changes) async {
        await Together(t, changes, _own).ownChanged(changed);
        return Filing(t, changes, _own).decidedBy(changed);
      }),
    ]..sort();
    // Small ones: a page asks several times, and waits for one each time.
    final portion = min(Filing.portion, 50);
    for (var at = 0; at < mails.length; at += portion) {
      final some = mails.skip(at).take(portion);
      await _write((t, changes) async {
        await WrittenTo(t, changes, _own).note(some);
        await Filing(t, changes, _own).refile(some);
      });
    }
  }

  Future<Set<String>> _addresses() async => {
    for (final row in await _read((db) => db.query('identities')))
      row['address']! as String,
  };

  /// What is going on in the database, also what only reads: several questions at
  /// once (`Database.batch`) are a transaction that keeps others from writing.
  final _running = <Future<void>>{};

  Future<T> _read<T>(Future<T> Function(Database db) work) {
    final step = _whileOpen(work);
    final end = step.then<void>((_) {}, onError: (_) {});
    _running.add(end);
    unawaited(end.whenComplete(() => _running.remove(end)));
    return step;
  }

  /// The same for what also waits for the network. The end does not wait for it.
  Future<T> _whileOpen<T>(Future<T> Function(Database db) work) => guarded(() {
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    return work(_db);
  });

  Future<T> _write<T>(
    Future<T> Function(Transaction t, Changes changes) work,
  ) => _read((db) async {
    final changes = Changes();
    final result = await db.transaction((t) async {
      final result = await work(t, changes);
      // In the same step, so that no list ever disagrees with the mails.
      final mails = {
        ...changes.mails,
        if (changes.hasNewFolders) ...await _noteHiding(t),
      };
      await WrittenTo(t, changes, _own).note(mails);
      await Filing(t, changes, _own).refile({...mails, ...changes.mails});
      await Together(t, changes, _own).settle();
      return result;
    });
    if (!changes.isEmpty) _tell(changes.of(accountId));
    return result;
  });

  MailMirror _mirror(Transaction t, Changes changes) =>
      MailMirror(t, changes, _now(), oldest: _oldest);

  // Identities

  Future<List<MailIdentity>> identities() => _read(
    (db) async => [
      for (final row in await db.query(
        'identities',
        where: 'is_retired = 0',
        orderBy: 'rowid',
      ))
        identityIn(row),
    ],
  );

  /// Adds one without an ID, otherwise changes the one with it. The first one
  /// is the default until another one is saved as it.
  Future<String> saveIdentity(MailIdentity identity) async {
    final id = await _saveIdentity(identity);
    await _takeAddresses(await _addresses(), isOpen: true);
    return id;
  }

  Future<String> _saveIdentity(MailIdentity identity) => _write((
    t,
    changes,
  ) async {
    final values = rowOfIdentity(identity);
    final String id;
    final former = identity.id.isEmpty
        ? await _retiredLike(t, identity.address)
        : null;
    if (former != null) {
      id = former;
      await t.update(
        'identities',
        {...values, 'is_retired': 0},
        where: 'id = ?',
        whereArgs: [id],
      );
    } else if (identity.id.isEmpty) {
      final [row] = await t.rawQuery('SELECT count(*) AS n FROM identities');
      final count = row['n']! as int;
      if (count >= MailLimits.identities) refuse(RefusalReason.tooLong);
      final number = await t.insert('identities', {
        ...values,
        'is_default': count == 0 ? 1 : 0,
      });
      final [added] = await t.query(
        'identities',
        columns: ['id'],
        where: 'rowid = ?',
        whereArgs: [number],
      );
      id = added['id']! as String;
    } else {
      id = identity.id;
      final count = await t.update(
        'identities',
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (count == 0) refuse(RefusalReason.notFound);
    }
    if (identity.isDefault) {
      await t.rawUpdate('UPDATE identities SET is_default = (id = ?)', [id]);
    }
    changes.hasNewSettings = true;
    return id;
  });

  static Future<String?> _retiredLike(Transaction t, String address) async {
    final identities = Identities();
    final wanted = identities.of(address);
    for (final row in await t.query('identities', where: 'is_retired = 1')) {
      if (identities.of(row['address']! as String) == wanted) {
        return row['id']! as String;
      }
    }
    return null;
  }

  /// Nothing is written from it any more. As long as there are mails that were,
  /// its address stays one of the user: otherwise they would stand in a
  /// conversation with somebody else.
  Future<void> removeIdentity(String id) async {
    await _removeIdentity(id);
    await _takeAddresses(await _addresses(), isOpen: true);
  }

  Future<void> _removeIdentity(String id) => _write((t, changes) async {
    const which = 'id = ? AND is_retired = 0';
    final rows = await t.query('identities', where: which, whereArgs: [id]);
    if (rows.isEmpty) return;
    final identities = Identities();
    final address = identities.of(rows.single['address']! as String);
    final writers = await t.rawQuery(
      'SELECT DISTINCT from_address FROM mails '
      'WHERE was_sent = 1 AND from_address IS NOT NULL',
    );
    if (writers.any(
      (row) => identities.of(row['from_address']! as String) == address,
    )) {
      await t.update(
        'identities',
        {'is_retired': 1, 'is_default': 0},
        where: which,
        whereArgs: [id],
      );
    } else {
      await t.delete('identities', where: which, whereArgs: [id]);
    }
    await t.rawUpdate(
      'UPDATE identities SET is_default = 1 '
      'WHERE rowid = (SELECT min(rowid) FROM identities WHERE is_retired = 0) '
      'AND NOT EXISTS (SELECT 1 FROM identities WHERE is_default = 1)',
    );
    changes.hasNewSettings = true;
  });

  // Folders

  /// By their paths. To count looks at every mail, so whoever asks often and
  /// needs no numbers says [isCounted] false.
  Future<List<MailFolder>> folders({bool isCounted = true}) => _read((
    db,
  ) async {
    final rows = await db.query('folders', orderBy: 'path');
    final counts = {
      if (isCounted)
        for (final row in await db.rawQuery(
          // In the order of the index, so that nothing has to be sorted.
          'SELECT id, (SELECT count(*) FROM (SELECT DISTINCT mail_id '
          'FROM places WHERE folder_id = folders.id AND is_leaving = 0)) AS n, '
          '(SELECT count(*) FROM (SELECT DISTINCT mail_id '
          'FROM places WHERE folder_id = folders.id AND is_leaving = 0 '
          'AND shown_flags & 1 = 0)) AS unread FROM folders',
        ))
          row['id']! as int: (row['n']! as int, row['unread']! as int),
    };
    final roles = rolesIn(rows);
    return [
      for (final row in rows)
        MailFolder(
          id: row['id']! as int,
          path: row['path']! as String,
          delimiter: row['delimiter'] as String?,
          role: roles[row['id']],
          isRoleChosen: row['chosen_role'] != null,
          canOpen: row['can_open'] == 1,
          uidValidity: row['uid_validity'] as int?,
          uidNext: row['uid_next'] as int?,
          modSeq: row['mod_seq'] as int?,
          count: counts[row['id']]?.$1 ?? 0,
          unread: counts[row['id']]?.$2 ?? 0,
        ),
    ];
  });

  /// What is only in one of these stands in no conversation. Those without a role
  /// are the user's own: nobody reads them before somebody looks there, and a
  /// look changes nothing.
  static const _hiding = {
    null, FolderRole.junk, FolderRole.trash, FolderRole.drafts, //
    FolderRole.flagged,
  };

  /// Notes for each folder whether it hides its mails and whether it holds what
  /// the user has sent, and returns the mails of those where one is different now.
  static Future<Set<int>> _noteHiding(Transaction t) async {
    final rows = await t.query('folders', orderBy: 'path');
    final roles = rolesIn(rows);
    final changed = <int>[];
    for (final row in rows) {
      final id = row['id']! as int;
      // An inbox is one, whether or not anybody has said so.
      final isInbox = (row['path']! as String).toUpperCase() == 'INBOX';
      final hides = !isInbox && _hiding.contains(roles[id]) ? 1 : 0;
      final isSent = roles[id] == FolderRole.sent ? 1 : 0;
      if (row['hides'] == hides && row['is_sent'] == isSent) continue;
      await t.rawUpdate(
        'UPDATE folders SET hides = ?, is_sent = ? WHERE id = ?',
        [hides, isSent, id],
      );
      changed.add(id);
    }
    if (changed.isEmpty) return const {};
    return {
      for (final row in await t.rawQuery(
        'SELECT mail_id FROM places '
        'WHERE folder_id IN (SELECT value FROM json_each(?1)) '
        'UNION SELECT mail_id FROM entries '
        'WHERE to_folder IN (SELECT value FROM json_each(?1))',
        [idList(changed)],
      ))
        row['mail_id']! as int,
    };
  }

  /// The whole list of the server. Folders that are not in it go, with their
  /// places. Refused if it cannot be whole: it is empty, or the inbox is missing.
  Future<void> setFolders(List<ListedFolder> listed) =>
      _write((t, changes) => _mirror(t, changes).setFolders(listed));

  /// What the user says a folder is for; null leaves it to the server again.
  /// Another folder loses the role.
  Future<void> chooseRole(int folderId, FolderRole? role) =>
      _write((t, changes) async {
        await t.rawUpdate(
          'UPDATE folders SET chosen_role = NULL WHERE chosen_role = ?',
          [role?.name],
        );
        final count = await t.update(
          'folders',
          {'chosen_role': role?.name},
          where: 'id = ?',
          whereArgs: [folderId],
        );
        if (count == 0) refuse(RefusalReason.notFound);
        changes.hasNewFolders = true;
      });

  /// Has to be called with the [mailbox] from which the account reads, before
  /// anything is asked of it and when it has become another one. Returns whether
  /// it has: then nothing holds any more that the former one has said, see
  /// [MailMirror.forgetServer].
  Future<bool> belongTo(String mailbox) => _write((t, changes) async {
    final before = (await t.query('owner')).single['mailbox'];
    if (before == mailbox) return false;
    await t.update('owner', {'mailbox': mailbox});
    // Of a file that is older than this.
    if (before == null) return false;
    await _mirror(t, changes).forgetServer();
    return true;
  });

  /// Has to be called with what the server says when a folder is opened, before
  /// any [FolderNews]. With another UIDVALIDITY than before all UIDs of the
  /// folder are void, and this is true: it has to be read again from the
  /// beginning. The mails stay meanwhile, and are recognised when they come. What
  /// waits for the server finds them in the same way, see
  /// [MailEntry.isByContent].
  Future<bool> openFolder(int folderId, int uidValidity) =>
      _write((t, changes) async {
        checkUid(uidValidity);
        final rows = await t.query(
          'folders',
          columns: ['uid_validity'],
          where: 'id = ?',
          whereArgs: [folderId],
        );
        if (rows.isEmpty) refuse(RefusalReason.notFound);
        if (rows.single['uid_validity'] == uidValidity) return false;
        // What was decided about a number here is about the mail itself now.
        if (rows.single['uid_validity'] != null) {
          await t.rawUpdate(
            'UPDATE entries SET by_content = 1, places = NULL '
            "WHERE kind IN ('${EntryKind.flags}', '${EntryKind.move}') "
            "AND state IN ('waiting', 'unknown') AND places IS NOT NULL "
            'AND EXISTS (SELECT 1 FROM json_each(places) p '
            r"WHERE json_extract(p.value, '$[0]') = ?)",
            [folderId],
          );
        }
        await _mirror(t, changes).forgetPlaces(folderId);
        await t.update(
          'folders',
          {'uid_validity': uidValidity, 'uid_next': null, 'mod_seq': null},
          where: 'id = ?',
          whereArgs: [folderId],
        );
        return true;
      });

  /// Fails with [AccountFailure.wrongState] if the folder has another
  /// UIDVALIDITY by now, see [openFolder].
  Future<void> applyNews(FolderNews news) =>
      _write((t, changes) => _mirror(t, changes).apply(news));

  /// Mails of the folder [folderId] that only somebody who looked into it has
  /// brought here, the newest first.
  Future<List<int>> looked(int folderId, {int limit = 200}) => _read(
    (db) async => [
      for (final row in await db.query(
        'places',
        columns: ['uid'],
        where: 'folder_id = ? AND is_looked = 1',
        whereArgs: [folderId],
        orderBy: 'uid DESC',
        limit: limit,
      ))
        row['uid']! as int,
    ],
  );

  /// The mails with [uids] stand in their conversations from now on.
  Future<void> showLooked(int folderId, List<int> uids) =>
      _write((t, changes) => _mirror(t, changes).show(folderId, uids));

  /// What is known of the server, by UID.
  Future<Map<int, MailFlags>> knownUids(int folderId) => _read(
    (db) async => {
      for (final row in await db.query(
        'places',
        columns: ['uid', 'flags'],
        where: 'folder_id = ?',
        whereArgs: [folderId],
        orderBy: 'uid',
      ))
        row['uid']! as int: MailFlags.fromBits(row['flags']! as int),
    },
  );

  /// Which of these mails are stored, by the IDs that the provider gives them,
  /// each with the size that the server says. They come as [ArrivedCopy], and
  /// nothing of them has to be loaded.
  Future<Map<String, int>> mailsOfProvider(Map<String, int> sizes) =>
      _read((db) async {
        final asked = [...sizes.keys];
        final lookups = db.batch();
        for (final id in asked) {
          lookups.rawQuery(
            'SELECT id FROM mails WHERE provider_id = ? AND size = ? '
            'ORDER BY id LIMIT 1',
            [id, sizes[id]],
          );
        }
        final rows = asked.isEmpty ? const <Object?>[] : await lookups.commit();
        return {
          for (final (i, found) in rows.indexed)
            if (found case [final Map<Object?, Object?> row])
              asked[i]: row['id']! as int,
        };
      });

  // Mails

  /// The newest mails of a folder, or those [after] the last one of the page
  /// before. Ordered by the time at which the server got them, because a sender
  /// can write any date.
  Future<MailPage> page(int folderId, {MailCursor? after, int limit = 50}) =>
      _read((db) async {
        final count = limit.clamp(1, MailLimits.page);
        final found = await db.rawQuery(
          'SELECT DISTINCT received_at, mail_id FROM places '
          'WHERE folder_id = ? AND is_leaving = 0 '
          '${after == null ? '' : 'AND (received_at, mail_id) < (?, ?) '}'
          'ORDER BY received_at DESC, mail_id DESC LIMIT ?',
          [
            folderId,
            if (after != null) ...[after.time, after.id],
            count + 1,
          ],
        );
        final shown = found.take(count).toList();
        final ids = idList(shown.map((row) => row['mail_id']! as int));
        final mails = {
          for (final row in await db.rawQuery(
            'SELECT * FROM mails WHERE id IN (SELECT value FROM json_each(?))',
            [ids],
          ))
            row['id']! as int: mailIn(row),
        };
        // Usually one for each. Of two in the same folder an unread one counts.
        final flags = <int, MailFlags>{};
        for (final row in await db.rawQuery(
          'SELECT mail_id, shown_flags FROM places '
          'WHERE mail_id IN (SELECT value FROM json_each(?)) '
          'AND folder_id = ? AND is_leaving = 0',
          [ids, folderId],
        )) {
          final id = row['mail_id']! as int;
          final one = MailFlags.fromBits(row['shown_flags']! as int);
          flags[id] = switch (flags[id]) {
            null => one,
            final other => bothFlags(other, one),
          };
        }
        return (
          mails: [
            for (final row in shown)
              // A sync can have been faster than the second question.
              if ((mails[row['mail_id']], flags[row['mail_id']]) case (
                final mail?,
                final flags?,
              ))
                (mail: mail, flags: flags),
          ],
          next: found.length > count
              ? (
                  time: shown.last['received_at']! as int,
                  id: shown.last['mail_id']! as int,
                )
              : null,
        );
      });

  /// Every mail in the order in which they were stored, also those in no
  /// folder, for whoever derives something from all of them. Begins behind the
  /// mail with the ID [after].
  Future<List<StoredMail>> allMails({int after = 0, int limit = 200}) => _read(
    (db) async => [
      for (final row in await db.query(
        'mails',
        where: 'id > ?',
        whereArgs: [after],
        orderBy: 'id',
        limit: limit.clamp(1, MailLimits.page),
      ))
        mailIn(row),
    ],
  );

  /// The newest mails that nobody has read yet, see [saveContent], without those
  /// that are larger than [most] bytes or only in spam, trash or drafts.
  Future<List<StoredMail>> unreadContents({
    required int most,
    int limit = 20,
    Iterable<int> except = const [],
  }) => _read(
    (db) async => [
      for (final row in await db.rawQuery(
        'SELECT * FROM mails WHERE attachments IS NULL AND is_hidden = 0 '
        'AND size <= ? AND id NOT IN (SELECT value FROM json_each(?)) '
        'AND EXISTS (SELECT 1 FROM places WHERE mail_id = mails.id) '
        'ORDER BY received_at DESC, id DESC LIMIT ?',
        [most, idList(except), limit.clamp(1, MailLimits.page)],
      ))
        mailIn(row),
    ],
  );

  /// Null if it is gone.
  Future<StoredMail?> mail(int id) => _read((db) async {
    final rows = await db.query('mails', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : mailIn(rows.single);
  });

  /// The mails in a folder that were stored after the one with the ID [after],
  /// and the last ID that was given so far. A mail that only came back has an
  /// older one.
  Future<({Set<int> mails, int last})> storedAfter(int folderId, int after) =>
      _read((db) async {
        final [row] = await db.rawQuery('SELECT max(id) AS last FROM mails');
        final last = row['last'] as int? ?? 0;
        final rows = await db.rawQuery(
          'SELECT DISTINCT mail_id FROM places '
          'WHERE folder_id = ? AND mail_id > ? AND mail_id <= ?',
          [folderId, after, last],
        );
        return (
          mails: {for (final row in rows) row['mail_id']! as int},
          last: max(last, after),
        );
      });

  Future<List<MailPlace>> placesOf(int mailId) =>
      _read((db) => _placesOf(db, mailId));

  static Future<List<MailPlace>> _placesOf(
    DatabaseExecutor db,
    int mailId,
  ) async => [
    for (final row in await db.query(
      'places',
      where: 'mail_id = ?',
      whereArgs: [mailId],
      orderBy: 'folder_id, uid',
    ))
      placeIn(row),
  ];

  /// The same for many mails. Those in no folder are left out.
  Future<Map<int, List<MailPlace>>> placesOfAll(Iterable<int> mails) =>
      _read((db) => _placesOfAll(db, mails));

  static Future<Map<int, List<MailPlace>>> _placesOfAll(
    DatabaseExecutor db,
    Iterable<int> mails,
  ) async {
    final places = <int, List<MailPlace>>{};
    for (final row in await db.rawQuery(
      'SELECT * FROM places WHERE mail_id IN (SELECT value FROM json_each(?)) '
      'ORDER BY mail_id, folder_id, uid',
      [idList(mails)],
    )) {
      (places[row['mail_id']! as int] ??= []).add(placeIn(row));
    }
    return places;
  }

  /// The header block as it came, or its beginning if it was longer than
  /// [MailLimits.head].
  Future<Uint8List?> head(int mailId) => _read((db) async {
    final rows = await db.query(
      'heads',
      columns: ['bytes'],
      where: 'mail_id = ?',
      whereArgs: [mailId],
    );
    return rows.isEmpty ? null : rows.single['bytes']! as Uint8List;
  });

  /// The same for many mails, those that are there.
  Future<Map<int, Uint8List>> heads(Iterable<int> mails) => _read(
    (db) async => {
      for (final row in await db.rawQuery(
        'SELECT mail_id, bytes FROM heads '
        'WHERE mail_id IN (SELECT value FROM json_each(?))',
        [idList(mails)],
      ))
        row['mail_id']! as int: row['bytes']! as Uint8List,
    },
  );

  Future<List<MailPart>> partsOf(int mailId) => _read(
    (db) async => [
      for (final row in await db.query(
        'parts',
        where: 'mail_id = ?',
        whereArgs: [mailId],
        orderBy: 'position',
      ))
        partIn(row),
    ],
  );

  /// What reading the mail has shown: its first words, all that can be found of
  /// it, its files, and what it says about [orders] if somebody has looked.
  Future<void> saveContent(
    int mailId, {
    required String preview,
    String words = '',
    List<MailPart> parts = const [],
    List<OrderFacts>? orders,
  }) => _write((t, changes) async {
    await MailWords.keep(t, {mailId: words});
    await _change(t, changes, mailId, {
      'preview': cleanName(preview, longest: MailLimits.preview),
      'attachments': parts.where((part) => !part.isInline).length,
    });
    await t.delete('parts', where: 'mail_id = ?', whereArgs: [mailId]);
    final rows = t.batch();
    for (final (i, part) in parts.take(MailLimits.parts).indexed) {
      rows.insert('parts', rowOfPart(mailId, i, part));
    }
    await rows.commit(noResult: true);
    if (orders != null) await MailOrders.note(t, mailId, orders);
  });

  /// With [again] the mail is looked at once more then, see [MailChecks.due].
  Future<void> saveVerdict(
    int mailId,
    SenderVerdict verdict, {
    DateTime? again,
  }) => _write(
    (t, changes) =>
        _change(t, changes, mailId, rowOfVerdict(verdict, again: again)),
  );

  /// The same for a look that began when [before] was known. False, and nothing
  /// is stored, if another one has ended since.
  Future<bool> saveVerdictAfter(
    SenderVerdict? before,
    int mailId,
    SenderVerdict verdict, {
    DateTime? again,
  }) => _write((t, changes) async {
    final rows = await t.query(
      'mails',
      columns: ['verdict', 'verdict_at'],
      where: 'id = ?',
      whereArgs: [mailId],
    );
    if (rows.isEmpty) refuse(RefusalReason.notFound);
    final row = rows.single;
    final isSame = before == null
        ? row['verdict'] == null
        : row['verdict'] == before.result.name &&
              row['verdict_at'] == millisOf(before.checked);
    if (!isSame) return false;
    await _change(t, changes, mailId, rowOfVerdict(verdict, again: again));
    return true;
  });

  static Future<void> _change(
    Transaction t,
    Changes changes,
    int mailId,
    Row values,
  ) async {
    final count = await t.update(
      'mails',
      values,
      where: 'id = ?',
      whereArgs: [mailId],
    );
    if (count == 0) refuse(RefusalReason.notFound);
    changes.mails.add(mailId);
    for (final place in await _placesOf(t, mailId)) {
      changes.folders.add(place.folderId);
    }
  }

  // Bytes

  /// Stores the whole mail as it came. Fails if it does not begin with the
  /// header block that is stored: then these are the bytes of another mail.
  /// With [isSame] the caller has found out that they are not, see `isSameMail`.
  Future<void> saveRaw(
    int mailId,
    Stream<List<int>> bytes, {
    bool isSame = false,
  }) => _saveRaw(mailId, bytes, isOnlyCopy: false, isSame: isSame);

  Future<void> _saveRaw(
    int mailId,
    Stream<List<int>> bytes, {
    required bool isOnlyCopy,
    bool isSame = false,
  }) => _whileOpen((db) async {
    final rows = await db.query(
      'heads',
      where: 'mail_id = ?',
      whereArgs: [mailId],
    );
    if (rows.isEmpty) refuse(RefusalReason.notFound);
    final head = rows.single['bytes']! as Uint8List;
    await _saveBytes(
      mailId,
      RawStore.wholeMail,
      isSame ? bytes : _beginsWith(head, bytes),
      isOnlyCopy: isOnlyCopy,
    );
    await checks.lookAgain(mailId);
  });

  /// Stores one part of a mail that is too large to be loaded whole, as it came
  /// from the server.
  Future<void> savePart(int mailId, String path, Stream<List<int>> bytes) =>
      _whileOpen((db) async {
        if (nameOrRefuse(path, 400) == RawStore.wholeMail) refuse();
        await _requireMail(db, mailId);
        await _saveBytes(mailId, path, bytes);
      });

  Future<void> _saveBytes(
    int mailId,
    String part,
    Stream<List<int>> bytes, {
    bool isOnlyCopy = false,
  }) async {
    await _raw.add(mailId, part, bytes, now: _now(), isOnlyCopy: isOnlyCopy);
    // It can have gone meanwhile, before its bytes could be found.
    if (_isClosed) return;
    final rows = await _db.query(
      'mails',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [mailId],
    );
    if (rows.isNotEmpty) return;
    await _raw.removeMails({mailId});
    refuse(RefusalReason.notFound);
  }

  static Stream<List<int>> _beginsWith(
    Uint8List head,
    Stream<List<int>> bytes,
  ) async* {
    var seen = 0;
    await for (final chunk in bytes) {
      final end = min(chunk.length, head.length - seen);
      for (var i = 0; i < end; i++) {
        if (chunk[i] != head[seen + i]) refuse();
      }
      if (end > 0) seen += end;
      yield chunk;
    }
    if (seen < head.length) refuse();
  }

  static Future<void> _requireMail(DatabaseExecutor db, int mailId) async {
    final rows = await db.query(
      'mails',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [mailId],
    );
    if (rows.isEmpty) refuse(RefusalReason.notFound);
  }

  /// The mail as it came, or null: then it has to be loaded from the server.
  Future<MailBytes?> raw(int mailId) => _bytes(mailId, RawStore.wholeMail);

  Future<MailBytes?> part(int mailId, String path) => _bytes(mailId, path);

  Future<MailBytes?> _bytes(int mailId, String part) => _read((_) async {
    final file = await _raw.find(mailId, part);
    if (file == null) return null;
    await _raw.markUsed(file, _now());
    return MailBytes._(this, file);
  });

  // The queue

  /// The whole queue, the oldest first.
  Future<List<MailEntry>> entries({int? mailId}) => _read(
    (db) async => [
      for (final row in await db.query(
        'entries',
        where: mailId == null ? null : 'mail_id = ?',
        whereArgs: mailId == null ? null : [mailId],
        orderBy: 'id',
      ))
        entryIn(row),
    ],
  );

  /// As long as something earlier about the same mail is open, nothing later
  /// may overtake it.
  static const _isFree =
      'NOT EXISTS (SELECT 1 FROM entries e WHERE e.mail_id = entries.mail_id '
      "AND e.id < entries.id AND e.state <> 'failed')";

  /// Mails that are to be sent, or that were not sent, the oldest first. The
  /// queue can be long, and a list asks for these each time.
  Future<List<MailEntry>> sends() => _read(
    (db) async => [
      for (final row in await db.query(
        'entries',
        where: "kind = '${EntryKind.send}'",
        orderBy: 'id',
      ))
        entryIn(row),
    ],
  );

  /// Those of which nobody knows what became, the oldest first.
  Future<List<MailEntry>> unknownEntries() => _read(
    (db) async => [
      for (final row in await db.query(
        'entries',
        where: "state = 'unknown'",
        orderBy: 'id',
      ))
        entryIn(row),
    ],
  );

  static String _ofKind(bool? ofSending) => switch (ofSending) {
    null => '',
    true => "AND kind = '${EntryKind.send}' ",
    false => "AND kind <> '${EntryKind.send}' ",
  };

  /// When the next entry is due that is a mail to be sent, or that is none.
  Future<DateTime?> nextDue({required bool ofSending}) => _read((db) async {
    final [row] = await db.rawQuery(
      'SELECT min(due_at) AS due FROM entries '
      "WHERE state = 'waiting' ${_ofKind(ofSending)}",
    );
    final due = row['due'] as int?;
    return due == null ? null : timeOf(due);
  });

  /// What can be done now, the oldest first. With [ofSending] only mails to be
  /// sent, or only the rest: neither may keep the other from its turn.
  Future<List<MailEntry>> readyEntries({int limit = 100, bool? ofSending}) =>
      _read(
        (db) async => [
          for (final row in await db.rawQuery(
            "SELECT * FROM entries WHERE state = 'waiting' AND due_at <= ? "
            '${_ofKind(ofSending)}AND $_isFree ORDER BY id LIMIT ?',
            [millisOf(_now()), limit.clamp(1, MailLimits.page)],
          ))
            entryIn(row),
        ],
      );

  /// Adds changes to mails, all or none. They show at once, but with very many
  /// the rest of them shows soon, see [_showLater]. Until [due] they can be taken
  /// back without a trace, see [undo].
  Future<List<int>> enqueue(
    List<(int mailId, EntryWork work)> changes, {
    DateTime? due,
  }) async {
    var rest = const <int>{};
    final ids = await _write((t, told) async {
      final folders = <int>{};
      for (final (_, work) in changes) {
        switch (work) {
          case FlagWork(:final add, :final remove):
            if ((add.bits | remove.bits) == 0) refuse();
          case MoveWork(:final from, :final to):
            if (from == null || to == null || from == to) refuse();
            folders.addAll([from, to]);
          // These need the bytes of the mail, see [send].
          case SendWork() || UploadWork():
            refuse();
        }
      }
      final mails = {for (final (mailId, _) in changes) mailId};
      await _requireAll(t, 'mails', mails);
      await _requireAll(t, 'folders', folders);
      final ids = await _addEntries(t, changes, due ?? _now(), isDecided: true);
      told.entries.addAll(ids);
      rest = await _showFirst(t, told, mails);
      return ids;
    });
    _showLater(rest);
    return ids;
  }

  static Future<void> _requireAll(
    Transaction t,
    String table,
    Set<int> ids,
  ) async {
    final [found] = await t.rawQuery(
      'SELECT count(*) AS n FROM $table '
      'WHERE id IN (SELECT value FROM json_each(?))',
      [idList(ids)],
    );
    if (found['n'] != ids.length) refuse(RefusalReason.notFound);
  }

  /// So many mails show what is in the queue for them within the step that puts
  /// it there, and in each one after it. More would hold up everybody who reads.
  /// Only tests change it.
  @visibleForTesting
  static var shownAtOnce = 500;

  /// Shows the queue at the first of [mails], and returns the others.
  Future<Set<int>> _showFirst(
    Transaction t,
    Changes changes,
    Set<int> mails,
  ) async {
    await _mirror(
      t,
      changes,
    ).showWithEntries(mails.take(shownAtOnce).toSet(), wasChanged: true);
    return mails.skip(shownAtOnce).toSet();
  }

  /// Mails that do not show yet what is in the queue for them.
  final _unshown = <int>{};
  Future<void>? _showing;

  /// Has [mails] show what is in the queue for them by then, a few at a time. The
  /// queue has all of it already, so nothing is lost if the vault closes: the
  /// next start finds them, see [_showUnshown].
  void _showLater(Iterable<int> mails) {
    _unshown.addAll(mails);
    if (_unshown.isNotEmpty) _showing ??= _showAll();
  }

  Future<void> _showAll() async {
    try {
      while (_unshown.isNotEmpty) {
        final some = _unshown.take(shownAtOnce).toSet();
        // Before they are read: if they change once more, they come again.
        _unshown.removeAll(some);
        await _write(
          (t, changes) =>
              _mirror(t, changes).showWithEntries(some, wasChanged: true),
        );
      }
    } on AccountException {
      // It closes, or fails altogether.
    } finally {
      _showing = null;
    }
  }

  /// Completes when every mail shows what is in the queue.
  @visibleForTesting
  Future<void> get allShown => _showing ?? Future.value();

  /// What the last time did not get to, see [_showLater].
  Future<void> _showUnshown() async => _showLater(
    await _read(
      (db) async => [
        for (final row in await db.rawQuery(
          'SELECT e.mail_id FROM entries e JOIN places p ON p.mail_id = e.mail_id '
          "WHERE e.state <> 'failed' AND (e.kind = '${EntryKind.move}' "
          'AND p.folder_id = e.from_folder AND p.is_leaving = 0 '
          "OR e.kind = '${EntryKind.flags}' AND p.shown_flags <> "
          '((p.shown_flags | e.add_flags) & ~e.remove_flags)) '
          'UNION SELECT p.mail_id FROM places p WHERE p.is_leaving = 1 '
          'AND NOT EXISTS (SELECT 1 FROM entries e WHERE e.mail_id = p.mail_id '
          "AND e.kind = '${EntryKind.move}' AND e.state <> 'failed' "
          'AND e.from_folder = p.folder_id)',
        ))
          row['mail_id']! as int,
      ],
    ),
  );

  /// Whether every folder that [work] needs is still there.
  static Future<bool> _hasFolders(Transaction t, EntryWork work) async {
    final folders = switch (work) {
      MoveWork(:final from, :final to) => {from, to},
      UploadWork(:final to) => {to},
      FlagWork() || SendWork() => const <int?>{},
    };
    if (folders.contains(null)) return false;
    final [found] = await t.rawQuery(
      'SELECT count(*) AS n FROM folders '
      'WHERE id IN (SELECT value FROM json_each(?))',
      [idList(folders.nonNulls)],
    );
    return found['n'] == folders.length;
  }

  /// The same for what the user has decided about the mail where it is now.
  static Future<int> _addDecided(
    Transaction t,
    int mailId,
    EntryWork work,
    DateTime due, {
    bool isByContent = false,
  }) async => (await _addEntries(
    t,
    [(mailId, work)],
    due,
    isByContent: isByContent,
    isDecided: true,
  )).single;

  static Future<int> _addEntry(
    Transaction t,
    int mailId,
    EntryWork work,
    DateTime due, {
    bool isByContent = false,
  }) async => (await _addEntries(
    t,
    [(mailId, work)],
    due,
    isByContent: isByContent,
  )).single;

  static Future<List<int>> _addEntries(
    Transaction t,
    List<(int mailId, EntryWork work)> entries,
    DateTime due, {
    bool isByContent = false,
    bool isDecided = false,
  }) async {
    final ids = <int>[];
    for (var at = 0; at < entries.length; at += _atOnce) {
      final some = [...entries.skip(at).take(_atOnce)];
      final notes = isDecided && !isByContent;
      final places = notes
          ? await _placesOfAll(t, {for (final (mailId, _) in some) mailId})
          : const <int, List<MailPlace>>{};
      final rows = t.batch();
      for (final (mailId, work) in some) {
        rows.insert('entries', {
          'mail_id': mailId,
          ...rowOfWork(work),
          'state': EntryState.waiting.name,
          'due_at': millisOf(due),
          'tries': 0,
          'by_content': isByContent ? 1 : 0,
          'places': notes
              ? placesText([
                  for (final place in places[mailId] ?? const <MailPlace>[])
                    if (work is! MoveWork || place.folderId == work.from) place,
                ])
              : null,
        });
      }
      ids.addAll((await rows.commit()).cast<int>());
    }
    return ids;
  }

  /// Stores a mail of the user and has it sent. It waits only once all of it is
  /// in the vault; whoever is stopped before has nothing to send. That [blind] get
  /// a copy is known here only.
  Future<({int mailId, int entryId})> send(
    NewMail mail,
    Stream<List<int>> bytes,
    SendWork work, {
    List<MailAddress> blind = const [],
    DateTime? due,
  }) async {
    final mailId = await _write((t, changes) async {
      final [id] = await _mirror(t, changes).addMails([mail]);
      _composed.add(id);
      changes.mails.add(id);
      if (blind.isNotEmpty) {
        await t.update(
          'mails',
          {'blind_people': peopleText(blind)},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      // Until it waits to be sent it stands nowhere.
      await _hide(t, [id]);
      return id;
    });
    try {
      await _saveRaw(mailId, bytes, isOnlyCopy: true);
      // By its size too the copy in the sent folder will be recognised.
      if ((await raw(mailId))?.length != mail.size) refuse();
      final entryId = await _write((t, changes) async {
        final id = await _addEntry(t, mailId, work, due ?? _now());
        changes
          ..entries.add(id)
          ..mails.add(mailId);
        return id;
      });
      return (mailId: mailId, entryId: entryId);
    } on Object {
      _composed.remove(mailId);
      if (!_isClosed) await _forgetMails({mailId});
      rethrow;
    } finally {
      _composed.remove(mailId);
    }
  }

  /// Those of [ids] that are in no folder although all were looked through stand
  /// in no conversation any more. Not what the user has written: that can be the
  /// only copy. If one is found later it comes back.
  Future<void> hideLost(Set<int> ids) => _write((t, changes) async {
    final rows = await t.rawQuery(
      'SELECT id FROM mails WHERE id IN (SELECT value FROM json_each(?)) '
      'AND lost_at IS NOT NULL AND is_hidden = 0 AND was_sent = 0 '
      'AND NOT EXISTS (SELECT 1 FROM entries WHERE mail_id = mails.id)',
      [idList(ids.difference(_composed))],
    );
    if (rows.isEmpty) return;
    final gone = [for (final row in rows) row['id']! as int];
    await _hide(t, gone);
    changes.mails.addAll(gone);
  });

  /// The mails [ids] stand in no conversation as long as they are in no folder.
  static Future<void> _hide(Transaction t, Iterable<int> ids) => t.rawUpdate(
    'UPDATE mails SET is_hidden = 1 '
    'WHERE id IN (SELECT value FROM json_each(?)) '
    'AND NOT EXISTS (SELECT 1 FROM places WHERE mail_id = mails.id)',
    [idList(ids)],
  );

  /// Mails that wait for their time to be sent do not wait any longer. Returns
  /// how many there are.
  Future<int> sendWithoutWaiting() => _write((t, changes) async {
    final rows = await t.rawQuery(
      'SELECT id FROM entries '
      "WHERE kind = '${EntryKind.send}' AND state = 'waiting' AND tries = 0",
    );
    final ids = [for (final row in rows) row['id']! as int];
    await t.rawUpdate(
      'UPDATE entries SET due_at = min(due_at, ?) '
      'WHERE id IN (SELECT value FROM json_each(?))',
      [millisOf(_now()), idList(ids)],
    );
    changes.entries.addAll(ids);
    return ids.length;
  });

  /// Writes down that the server is about to be told. Only after this may the
  /// first byte leave. All of [ids] or none: fails with
  /// [AccountFailure.wrongState] if one of them does not wait, is not due, or
  /// has to stand behind another one.
  Future<List<MailEntry>> begin(List<int> ids) => _write((t, changes) async {
    final begun = <MailEntry>[];
    for (final id in ids) {
      final count = await t.rawUpdate(
        "UPDATE entries SET state = 'onItsWay', tries = tries + 1, "
        'problem = NULL WHERE id = ? AND '
        "state = 'waiting' AND due_at <= ? AND $_isFree",
        [id, millisOf(_now())],
      );
      if (count == 0) await _refuseEntry(t, id);
      final [row] = await t.query('entries', where: 'id = ?', whereArgs: [id]);
      final places = _stillThere(
        row,
        await _placesOf(t, row['mail_id']! as int),
      );
      final text = placesText(places);
      await t.update(
        'entries',
        {'places': text},
        where: 'id = ?',
        whereArgs: [id],
      );
      begun.add(entryIn({...row, 'places': text}));
    }
    changes.entries.addAll(ids);
    return begun;
  });

  /// Those of [now], where the mail is, that the entry [row] is about.
  ///
  /// A mark is about the mail, wherever we have read it: nothing is lost by it,
  /// and it is the same row. A move takes something away, so another copy that
  /// came since the user decided is left alone.
  static List<MailPlace> _stillThere(Row row, List<MailPlace> now) {
    final isSearched =
        row['kind'] == EntryKind.flags ||
        row['most'] != null ||
        row['by_content'] == 1;
    // Of an older version nobody has written down where it was.
    if (isSearched || row['places'] == null) return now;
    final decided = {
      for (final place in entryIn(row).places)
        (place.folderId, place.uidValidity, place.uid),
    };
    return [
      for (final place in now)
        if (decided.contains((place.folderId, place.uidValidity, place.uid)))
          place,
    ];
  }

  static Future<Never> _refuseEntry(Transaction t, int id) async {
    final rows = await t.query('entries', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) refuse(RefusalReason.notFound);
    throw const AccountException(AccountFailure.wrongState);
  }

  /// Writes down what became of an entry that was begun, also of one that was
  /// unknown until now. Of a mail that may have been sent nobody can say later
  /// that it was not: only [retry] makes it wait again.
  ///
  /// What the server has done cannot be refused. News that are void by now are
  /// left out, and a next step whose folder is gone fails by itself.
  Future<void> settle(int id, EntryEnd end) => settleAll({id: end});

  /// The same for several that the server was told at once.
  Future<void> settleAll(Map<int, EntryEnd> ends) => _write((t, changes) async {
    final mails = <int>{};
    for (final MapEntry(key: id, value: end) in ends.entries) {
      mails.addAll(await _settle(t, changes, id, end));
    }
    await _mirror(t, changes).showWithEntries(mails, wasChanged: true);
  });

  /// Returns the mails that it was about.
  Future<Set<int>> _settle(
    Transaction t,
    Changes changes,
    int id,
    EntryEnd end,
  ) async {
    final rows = await t.query('entries', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) refuse(RefusalReason.notFound);
    final row = rows.single;
    final mailId = row['mail_id']! as int;
    final isUnknown = row['state'] == EntryState.unknown.name;
    if (!isUnknown && row['state'] != EntryState.onItsWay.name ||
        isUnknown &&
            row['kind'] == EntryKind.send &&
            (end is EntryPostponed || end is EntryFailed)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    changes.entries.add(id);
    final marked = <int>{};
    switch (end) {
      case EntryDone(:final next):
        if (entryIn(row).work case SendWork(:final about?)) {
          if (await _markAbout(t, about, _now()) case final id?) {
            changes.entries.add(id);
            marked.add(about.mailId);
          }
        }
        for (final work in next) {
          // Nothing leads to a second time.
          final next = switch (work) {
            SendWork() => refuse(),
            UploadWork(:final flags) when !await _hasFolders(t, work) =>
              UploadWork(to: null, flags: flags),
            MoveWork() when !await _hasFolders(t, work) => const MoveWork(
              from: null,
              to: null,
            ),
            _ => work,
          };
          final nextId = await _addEntry(t, mailId, next, _now());
          changes.entries.add(nextId);
          if (!await _hasFolders(t, next)) await _failWithoutFolder(t, nextId);
        }
        await _removeEntries(t, [id], {mailId});
      case EntryPostponed() || EntryFailed()
          when end.news.isEmpty && await _meetsUndo(t, changes, row):
        // The server has not done it, and the user has taken it back.
        await _removeEntries(t, [id], {mailId});
      case EntryPostponed(:final until, :final problem):
        await _setState(t, id, EntryState.waiting, problem, until);
        if (!await _hasFolders(t, entryIn(row).work)) {
          await _failWithoutFolder(t, id);
        }
      case EntryFailed(:final problem):
        await _setState(t, id, EntryState.failed, problem);
      case EntryUnknown(:final problem):
        await _setState(t, id, EntryState.unknown, problem);
    }
    final mirror = _mirror(t, changes);
    for (final news in end.news) {
      await mirror.apply(news, canBeVoid: true);
    }
    return {mailId, ...marked};
  }

  /// Whether the way back of the move [row] waits behind it. That is not needed
  /// any more then, but for the marks that may have changed.
  Future<bool> _meetsUndo(Transaction t, Changes changes, Row row) async {
    if (row['kind'] != EntryKind.move) return false;
    final rows = await t.query(
      'entries',
      where:
          'mail_id = ? AND id > ? AND kind = ? AND from_folder = ? '
          "AND to_folder = ? AND state = 'waiting'",
      whereArgs: [
        row['mail_id'],
        row['id'],
        EntryKind.move,
        row['to_folder'],
        row['from_folder'],
      ],
      orderBy: 'id',
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final back = entryIn(rows.single);
    await t.delete('entries', where: 'id = ?', whereArgs: [back.id]);
    changes.entries.add(back.id);
    final MoveWork(:add, :remove) = back.work as MoveWork;
    if (add.bits | remove.bits != 0) {
      changes.entries.add(
        await _addDecided(
          t,
          back.mailId,
          FlagWork(add: add, remove: remove),
          _now(),
          isByContent: back.isByContent,
        ),
      );
    }
    return true;
  }

  /// Has the mail of [about] marked, if it is still somewhere. Returns the entry.
  static Future<int?> _markAbout(
    Transaction t,
    ({int mailId, MailFlags flags}) about,
    DateTime now,
  ) async {
    final (:mailId, :flags) = about;
    final places = await _placesOf(t, mailId);
    return places.every((place) => place.flags + flags == place.flags)
        ? null
        : await _addDecided(t, mailId, FlagWork(add: flags), now);
  }

  static Future<void> _failWithoutFolder(Transaction t, int id) =>
      _setState(t, id, EntryState.failed, EntryProblem.folderGone);

  static Future<void> _setState(
    Transaction t,
    int id,
    EntryState state,
    EntryProblem? problem, [
    DateTime? due,
  ]) => t.update(
    'entries',
    {
      'state': state.name,
      'problem': problem?.name,
      if (due != null) 'due_at': millisOf(due),
    },
    where: 'id = ?',
    whereArgs: [id],
  );

  /// The mails stay for a while: the sent folder has not been read yet.
  Future<void> _removeEntries(
    Transaction t,
    List<int> ids,
    Set<int> mails,
  ) async {
    await t.rawDelete(
      'DELETE FROM entries WHERE id IN (SELECT value FROM json_each(?))',
      [idList(ids)],
    );
    await t.rawUpdate(
      'UPDATE mails SET lost_at = ? '
      'WHERE id IN (SELECT value FROM json_each(?)) AND lost_at IS NOT NULL',
      [millisOf(_now()), idList(mails)],
    );
  }

  /// Tries again what has failed. What is unknown may happen twice then, which
  /// the user has to be told before: only with [mayRepeat].
  Future<void> retry(int id, {bool mayRepeat = false}) => _write((
    t,
    changes,
  ) async {
    final count = await t.rawUpdate(
      "UPDATE entries SET state = 'waiting', due_at = ? WHERE id = ? "
      "AND (state = 'failed'${mayRepeat ? " OR state = 'unknown'" : ''}) "
      // Its folder is gone.
      "AND (kind <> '${EntryKind.move}' OR from_folder IS NOT NULL) "
      "AND (kind NOT IN ('${EntryKind.move}', '${EntryKind.upload}') "
      'OR to_folder IS NOT NULL)',
      [millisOf(_now()), id],
    );
    if (count == 0) await _refuseEntry(t, id);
    changes.entries.add(id);
    final [row] = await t.query('entries', where: 'id = ?', whereArgs: [id]);
    await _mirror(
      t,
      changes,
    ).showWithEntries({row['mail_id']! as int}, wasChanged: true);
  });

  /// Takes back moves, all at once. What had not begun, or was certainly not
  /// done, has never happened. Of everything else the way back comes behind it:
  /// if nobody knows what has become of a move, that is found out first. With
  /// [isByContent] the moves were begun at another mailbox.
  Future<void> undo(
    List<({int id, int mail, MoveWork back})> moves, {
    bool isByContent = false,
  }) async {
    var rest = const <int>{};
    await _write((t, changes) async {
      final never = <int>[];
      final backs = <(int, EntryWork)>[];
      for (var at = 0; at < moves.length; at += _atOnce) {
        final some = [...moves.skip(at).take(_atOnce)];
        final states = {
          for (final row in await t.rawQuery(
            'SELECT id, state FROM entries '
            'WHERE id IN (SELECT value FROM json_each(?))',
            [idList(some.map((one) => one.id))],
          ))
            row['id']: row['state'],
        };
        for (final (:id, :mail, :back) in some) {
          changes.entries.add(id);
          if (states[id] case 'waiting' || 'failed') {
            never.add(id);
          } else {
            backs.add((mail, back));
          }
        }
      }
      if (backs.isNotEmpty) {
        final folders = <int>{};
        for (final (_, work) in backs) {
          final MoveWork(:from, :to) = work as MoveWork;
          if (from == null || to == null) refuse(RefusalReason.notFound);
          folders.addAll([from, to]);
        }
        await _requireAll(t, 'mails', {for (final (mail, _) in backs) mail});
        await _requireAll(t, 'folders', folders);
        changes.entries.addAll(
          await _addEntries(t, backs, _now(), isByContent: isByContent),
        );
      }
      final mails = {for (final (id: _, :mail, back: _) in moves) mail};
      if (never.isNotEmpty) await _removeEntries(t, never, mails);
      rest = await _showFirst(t, changes, mails);
    });
    _showLater(rest);
  }

  /// Takes entries out of the queue, all of [ids] or none. What had not begun
  /// has never happened. Not possible while one is on its way.
  Future<void> cancel(List<int> ids) => _write((t, changes) async {
    final mails = <int>{}, unsent = <int>{};
    for (final id in ids) {
      final rows = await t.query('entries', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty || rows.single['state'] == EntryState.onItsWay.name) {
        await _refuseEntry(t, id);
      }
      final mail = rows.single['mail_id']! as int;
      mails.add(mail);
      if (rows.single['kind'] == EntryKind.send) unsent.add(mail);
    }
    await _hide(t, unsent);
    await Unsubscribed.forgetIn(t, unsent);
    await _removeEntries(t, ids, mails);
    changes.entries.addAll(ids);
    await _mirror(t, changes).showWithEntries(mails, wasChanged: true);
  });

  // Deleting

  /// The mails that are in no folder. Those that wait to be sent are among them.
  Future<Set<int>> lost() => _read(
    (db) async => {
      for (final row in await db.query(
        'mails',
        columns: ['id'],
        where: 'lost_at IS NOT NULL',
      ))
        row['id']! as int,
    },
  );

  /// Deletes the mails that have been in no folder since [before]. To be called
  /// after all folders were compared: until then a mail that was moved
  /// elsewhere is only on its way. What is in the queue stays.
  ///
  /// Does nothing as long as nobody knows how far some folder is known, see
  /// [MailFolder.uidNext]: what is missing could still come there.
  Future<void> forgetLost(DateTime before) => _read((db) async {
    final lost = {
      for (final row in await db.query(
        'mails',
        columns: ['id'],
        where:
            'lost_at IS NOT NULL AND lost_at <= ? AND NOT EXISTS '
            '(SELECT 1 FROM folders WHERE can_open = 1 '
            'AND uid_validity IS NOT NULL AND uid_next IS NULL)',
        whereArgs: [millisOf(before)],
      ))
        row['id']! as int,
    };
    await _forgetMails(lost);
  });

  /// Deletes those of [mails] that are in no folder and not in the queue.
  Future<void> _forgetMails(Set<int> mails) async {
    final all = [...mails.difference(_composed)];
    for (var at = 0; at < all.length; at += _atOnce) {
      final gone = await _write((t, changes) async {
        final free = {
          for (final row in await t.rawQuery(
            'SELECT id FROM mails WHERE id IN (SELECT value FROM json_each(?)) '
            'AND NOT EXISTS (SELECT 1 FROM places WHERE mail_id = mails.id) '
            'AND NOT EXISTS (SELECT 1 FROM entries WHERE mail_id = mails.id)',
            [idList(all.skip(at).take(_atOnce))],
          ))
            row['id']! as int,
        };
        await _deleteMails(t, changes, free);
        return free;
      });
      await _raw.removeMails(gone);
    }
  }

  /// Of an entry: nothing would be lost with it but a word about what failed.
  static const _isIdle =
      "(state = 'failed' AND kind IN ('${EntryKind.flags}', '${EntryKind.move}'))";

  /// Mails in one transaction when many go.
  static const _atOnce = 1000;

  Future<void> _deleteMails(
    Transaction t,
    Changes changes,
    Set<int> mails,
  ) async {
    if (mails.isEmpty) return;
    await Filing(t, changes, _own).remove(mails);
    for (final table in [
      'words',
      'written_to',
      'parts',
      'heads',
      'order_facts',
      'order_hands',
      'mails', //
    ]) {
      await t.rawDelete(
        'DELETE FROM $table WHERE ${table == 'mails' ? 'id' : 'mail_id'} '
        'IN (SELECT value FROM json_each(?))',
        [idList(mails)],
      );
    }
    changes.mails.addAll(mails);
  }

  /// For `MailStore` on a workplace device: deletes every mail that the server
  /// got before [oldest], for good, and takes none any more. What waits in the
  /// queue stays with its mail, but a mark or a move that the server has refused
  /// keeps none.
  @internal
  Future<void> dropOld(DateTime oldest) => _read((db) async {
    _oldest = oldest;
    final time = millisOf(oldest);
    final changes = Changes();
    final gone = <int>{};
    await deleteForGood(db, () async {
      while (true) {
        final some = await db.transaction((t) async {
          final rows = await t.rawQuery(
            'SELECT id FROM mails WHERE received_at < ? AND NOT EXISTS '
            '(SELECT 1 FROM entries WHERE mail_id = mails.id AND NOT $_isIdle) '
            'LIMIT $_atOnce',
            [time],
          );
          final mails = {for (final row in rows) row['id']! as int}
            ..removeAll(_composed);
          for (final row in await t.rawQuery(
            'SELECT DISTINCT folder_id FROM places '
            'WHERE mail_id IN (SELECT value FROM json_each(?))',
            [idList(mails)],
          )) {
            changes.folders.add(row['folder_id']! as int);
          }
          await t.rawDelete(
            'DELETE FROM places '
            'WHERE mail_id IN (SELECT value FROM json_each(?))',
            [idList(mails)],
          );
          for (final row in await t.rawQuery(
            'SELECT id FROM entries '
            'WHERE mail_id IN (SELECT value FROM json_each(?))',
            [idList(mails)],
          )) {
            changes.entries.add(row['id']! as int);
          }
          await t.rawDelete(
            'DELETE FROM entries '
            'WHERE mail_id IN (SELECT value FROM json_each(?))',
            [idList(mails)],
          );
          await _deleteMails(t, changes, mails);
          await Together(t, changes, _own).settle();
          return mails;
        });
        if (some.isEmpty) break;
        gone.addAll(some);
      }
      // Written while the clock was ahead. From here on they grow old.
      final now = millisOf(_now());
      final latest = now + MailLimits.ahead.inMilliseconds;
      await db.transaction((t) async {
        await Filing(t, changes, _own).removeEmptyForGood();
        await Unsubscribed.dropOld(t, time);
        await MailOrders.removeEmptyForGood(t);
        final early = {
          for (final row in await t.rawQuery(
            'SELECT id FROM mails WHERE received_at > ?',
            [latest],
          ))
            row['id']! as int,
        };
        for (final row in await t.rawQuery(
          'SELECT DISTINCT folder_id FROM places WHERE received_at > ?',
          [latest],
        )) {
          changes.folders.add(row['folder_id']! as int);
        }
        for (final table in ['mails', 'places']) {
          await t.rawUpdate(
            'UPDATE $table SET received_at = ? WHERE received_at > ?',
            [now, latest],
          );
        }
        await Filing(t, changes, _own).refile(early);
        await Together(t, changes, _own).settle();
      });
    });
    await _raw.removeForGood(gone);
    if (!changes.isEmpty) _tell(changes.of(accountId));
  });

  /// Nothing more is read or written. Ends after what is going on: until then the
  /// file can belong to that step, and whoever opens it again is refused. Bytes
  /// that still come from the network are not waited for.
  /// The databases are closed by their owner, who need not wait for this.
  @internal
  Future<void> close() async {
    _isClosed = true;
    await Future.wait([_raw.close(), ..._running]);
  }

  @visibleForTesting
  RawStore get rawStore => _raw;
}

/// The bytes of a mail or of one part. They can go at any time to make room;
/// then reading fails with [RefusalReason.notFound].
final class MailBytes {
  const MailBytes._(this._box, this._file);

  final MailBox _box;
  final StoredBytes _file;

  int get length => _file.size;

  /// Fewer bytes at the end.
  Future<Uint8List> read(int start, int length) => _box._read(
    (_) async =>
        await _box._raw.read(_file, start, length) ??
        refuse(RefusalReason.notFound),
  );

  /// All of them, piece by piece.
  Stream<Uint8List> pieces() async* {
    for (var at = 0; at < length; at += RawStore.pieceSize) {
      yield await read(at, RawStore.pieceSize);
    }
  }
}
