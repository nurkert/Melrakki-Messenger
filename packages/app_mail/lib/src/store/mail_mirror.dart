// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_limits.dart';
import 'mail_news.dart';
import 'mail_rows.dart';
import 'mail_values.dart';

/// What a transaction has changed so far. Told only once it is written.
final class Changes {
  var hasNewSettings = false;
  var hasNewFolders = false;
  final folders = <int>{};
  final mails = <int>{};
  final entries = <int>{};
  final conversations = <int>{};

  bool get isEmpty =>
      !hasNewSettings &&
      !hasNewFolders &&
      folders.isEmpty &&
      mails.isEmpty &&
      entries.isEmpty &&
      conversations.isEmpty;

  MailChange of(String accountId) => MailChange(
    accountId,
    hasNewSettings: hasNewSettings,
    hasNewFolders: hasNewFolders,
    folders: folders,
    mails: mails,
    entries: entries,
    conversations: conversations,
  );
}

/// The part of the vault that repeats what the server has: folders and the
/// places of mails. Works within a transaction of `MailBox`.
final class MailMirror {
  MailMirror(this._t, this._changes, this._now, {this._oldest});

  final Transaction _t;
  final Changes _changes;
  final DateTime _now;

  /// On a workplace device: what the server got before is not stored.
  final DateTime? _oldest;

  static const _portion = 500;
  static const _in = 'IN (SELECT value FROM json_each(?))';

  /// With [canBeVoid] news about a folder that is gone or has another
  /// UIDVALIDITY by now are left out instead of refused.
  Future<void> apply(FolderNews news, {bool canBeVoid = false}) async {
    final id = news.folderId;
    final rows = await _t.query(
      'folders',
      columns: ['uid_validity'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (rows.isEmpty) {
      if (canBeVoid) return;
      refuse(RefusalReason.notFound);
    }
    if (rows.single['uid_validity'] != news.uidValidity) {
      if (canBeVoid) return;
      // The UIDs could mean other mails by now.
      throw const AccountException(AccountFailure.wrongState);
    }
    await _remove(id, news.gone);
    for (var at = 0; at < news.arrived.length; at += _portion) {
      final end = min(at + _portion, news.arrived.length);
      await _arrive(news, news.arrived.sublist(at, end));
    }
    await _mark(id, news.flags);
    if (news.uidNext != null || news.modSeq != null) {
      await _t.rawUpdate(
        'UPDATE folders SET uid_next = coalesce(?, uid_next), '
        'mod_seq = coalesce(?, mod_seq) WHERE id = ?',
        [news.uidNext, news.modSeq, id],
      );
      _changes.folders.add(id);
    }
  }

  Future<void> _remove(int folderId, List<UidRange> gone) async {
    for (var at = 0; at < gone.length; at += _portion) {
      const where = 'folder_id = ? AND uid BETWEEN ? AND ?';
      final found = _t.batch(), removed = _t.batch();
      for (final (a, b) in gone.skip(at).take(_portion)) {
        final args = [folderId, min(a, b), max(a, b)];
        found.query(
          'places',
          columns: ['mail_id'],
          where: where,
          whereArgs: args,
        );
        removed.delete('places', where: where, whereArgs: args);
      }
      final mails = {
        for (final rows in await found.commit())
          for (final row in rows! as List<Object?>)
            (row! as Map<Object?, Object?>)['mail_id']! as int,
      };
      if (mails.isEmpty) continue;
      await removed.commit(noResult: true);
      _changes.folders.add(folderId);
      await _leftPlaces(mails);
    }
  }

  /// Notes which of [mails] are in no folder any more. They stay for a while:
  /// a mail that somebody moves leaves one folder before it comes to another.
  Future<void> _leftPlaces(Set<int> mails) async {
    _changes.mails.addAll(mails);
    await _t.rawUpdate(
      'UPDATE mails SET lost_at = ? WHERE id $_in AND lost_at IS NULL '
      'AND NOT EXISTS (SELECT 1 FROM places WHERE mail_id = mails.id)',
      [millisOf(_now), idList(mails)],
    );
  }

  Future<void> _arrive(FolderNews news, List<FolderArrival> arrived) async {
    final folderId = news.folderId;
    final known = {
      for (final row in await _t.rawQuery(
        'SELECT uid FROM places WHERE folder_id = ? AND uid $_in',
        [folderId, idList(arrived.map((one) => one.uid))],
      ))
        row['uid']! as int,
    };
    // A UID always means the same mail, so whoever tells it again, such as after
    // a kill, only has newer marks. A server that is wrong about it must not
    // hide the new mail behind the old one.
    final others = await _otherMails(folderId, [
      for (final one in arrived)
        if (known.contains(one.uid)) one,
    ]);
    if (others.isNotEmpty) {
      await _remove(folderId, [for (final uid in others) (uid, uid)]);
    }
    final marks = <int, MailFlags>{};
    final fresh = <int, FolderArrival>{};
    for (final one in arrived) {
      if (known.contains(one.uid) && !others.contains(one.uid)) {
        marks[one.uid] = one.flags;
      } else {
        fresh.putIfAbsent(one.uid, () => one);
      }
    }
    await _mark(folderId, marks);
    if (!news.isLook && marks.isNotEmpty) {
      await show(folderId, marks.keys);
    }
    final mailIds = await _mailsOf([...fresh.values]);
    if (mailIds.isEmpty) return;
    final places = _t.batch();
    for (final MapEntry(key: uid, value: mailId) in mailIds.entries) {
      final flags = fresh[uid]!.flags.bits;
      places.rawInsert(
        'INSERT INTO places (folder_id, uid_validity, uid, mail_id, '
        'received_at, flags, shown_flags, is_leaving, is_looked) '
        'SELECT ?, ?, ?, id, received_at, ?, ?, 0, ? FROM mails WHERE id = ?',
        [
          folderId,
          news.uidValidity,
          uid,
          flags,
          flags,
          news.isLook ? 1 : 0,
          mailId,
        ],
      );
    }
    await places.commit(noResult: true);
    final mails = mailIds.values.toSet();
    await _t.rawUpdate(
      'UPDATE mails SET lost_at = NULL WHERE lost_at IS NOT NULL AND id $_in',
      [idList(mails)],
    );
    _changes
      ..folders.add(folderId)
      ..mails.addAll(mails);
    await showWithEntries(mails);
  }

  /// What was only looked at before stands in its conversations from now on.
  /// Returns whether there was any.
  Future<bool> show(int folderId, Iterable<int> uids) async {
    final rows = await _t.rawQuery(
      'SELECT mail_id FROM places WHERE folder_id = ? AND is_looked = 1 '
      'AND uid $_in',
      [folderId, idList(uids)],
    );
    if (rows.isEmpty) return false;
    await _t.rawUpdate(
      'UPDATE places SET is_looked = 0 WHERE folder_id = ? AND uid $_in',
      [folderId, idList(uids)],
    );
    _changes.mails.addAll([for (final row in rows) row['mail_id']! as int]);
    return true;
  }

  /// The UIDs of [arrived], all of them known, that stand for another mail now.
  Future<Set<int>> _otherMails(
    int folderId,
    List<FolderArrival> arrived,
  ) async {
    if (arrived.isEmpty) return const {};
    final lookups = _t.batch();
    for (final one in arrived) {
      switch (one) {
        case ArrivedCopy(:final uid, :final mailId):
          lookups.rawQuery(
            'SELECT 1 FROM places WHERE folder_id = ? AND uid = ? '
            'AND mail_id = ?',
            [folderId, uid, mailId],
          );
        case ArrivedMail(:final uid, :final mail):
          lookups.rawQuery(
            'SELECT 1 FROM places p JOIN mails m ON m.id = p.mail_id '
            'JOIN heads h ON h.mail_id = m.id '
            'WHERE p.folder_id = ?1 AND p.uid = ?2 AND m.size = ?3 '
            'AND h.size = ?4 AND h.bytes = ?5 AND (?6 IS NULL '
            'OR m.provider_id IS NULL OR m.provider_id = ?6)',
            [
              folderId,
              uid,
              mail.size,
              mail.headSize,
              Uint8List.fromList(mail.head),
              mail.providerId,
            ],
          );
      }
    }
    final same = await lookups.commit();
    return {
      for (final (i, one) in arrived.indexed)
        if ((same[i]! as List<Object?>).isEmpty) one.uid,
    };
  }

  /// The mail of each UID, stored now unless it was there. What is too old is
  /// left out.
  Future<Map<int, int>> _mailsOf(List<FolderArrival> arrived) async {
    final result = <int, int>{};
    final copies = {
      for (final one in arrived)
        if (one is ArrivedCopy) one.mailId,
    };
    if (copies.isNotEmpty) {
      final [count] = await _t.rawQuery(
        'SELECT count(*) AS n FROM mails WHERE id $_in',
        [idList(copies)],
      );
      if (count['n'] != copies.length) refuse(RefusalReason.notFound);
      for (final one in arrived) {
        if (one is ArrivedCopy) result[one.uid] = one.mailId;
      }
    }
    final whole = [
      for (final one in arrived)
        if (one is ArrivedMail) one,
    ];
    if (whole.isEmpty) return result;
    final stored = await _storedCopies([for (final one in whole) one.mail]);
    // Several copies of the same new mail can come at once.
    final added = <(NewMail, List<int>)>[];
    final alike = <(int, String?), List<int>>{};
    final sameProvider = <(String, int), List<int>>{};
    for (final (i, one) in whole.indexed) {
      final mail = one.mail;
      if (stored[i] case final id?) {
        result[one.uid] = id;
        continue;
      }
      if (_oldest case final oldest? when mail.received.isBefore(oldest)) {
        continue;
      }
      final group = alike[(mail.size, mail.messageId)] ??= [];
      final provided = switch (mail.providerId) {
        final id? => sameProvider[(id, mail.size)] ??= [],
        null => null,
      };
      final same = [
        ...?provided?.take(MailLimits.candidates),
        ...group.take(MailLimits.candidates),
      ].where((other) => _isSame(added[other].$1, mail)).firstOrNull;
      if (same != null) {
        added[same].$2.add(one.uid);
        continue;
      }
      group.add(added.length);
      provided?.add(added.length);
      added.add((mail, [one.uid]));
    }
    final ids = await addMails([for (final (mail, _) in added) mail]);
    for (final (i, (_, uids)) in added.indexed) {
      for (final uid in uids) {
        result[uid] = ids[i];
      }
    }
    return result;
  }

  /// Whether two mails are copies of one: size and header block are the same,
  /// and the provider does not say that they are two. The server that takes a
  /// mail writes into the block when and how it came, usually with a number that
  /// it gives once, so a sender cannot make two that are equal. A Message-ID
  /// alone says nothing. In doubt there are two.
  static bool _isSame(NewMail a, NewMail b) {
    final isSaid = a.providerId != null && b.providerId != null;
    if (isSaid && a.providerId != b.providerId ||
        a.size != b.size ||
        a.headSize != b.headSize ||
        // Of a header block that was cut nobody else knows the rest.
        !isSaid && a.headSize != a.head.length ||
        a.messageId != b.messageId) {
      return false;
    }
    for (var i = 0; i < a.head.length; i++) {
      if (a.head[i] != b.head[i]) return false;
    }
    return true;
  }

  /// For each of [mails] the stored one that it is a copy of, by the rule of
  /// [_isSame]. The Message-ID only shortens the search.
  Future<List<int?>> _storedCopies(List<NewMail> mails) async {
    String candidates(String times) =>
        'SELECT * FROM (SELECT id, provider_id FROM mails '
        'WHERE size = ?1 AND message_id IS ?2 AND received_at $times ?3 '
        'ORDER BY received_at, id LIMIT ${MailLimits.candidates})';
    final byProvider = _t.batch(), byHead = _t.batch();
    for (final mail in mails) {
      final head = Uint8List.fromList(mail.head);
      byProvider.rawQuery(
        'SELECT m.id FROM (SELECT id FROM mails WHERE provider_id = ?1 '
        'AND size = ?2 ORDER BY id LIMIT ${MailLimits.candidates}) m '
        'JOIN heads h ON h.mail_id = m.id '
        'WHERE h.size = ?3 AND h.bytes = ?4 ORDER BY m.id LIMIT 1',
        [mail.providerId, mail.size, mail.headSize, head],
      );
      // A copy nearly always has the same time, so these are looked at first.
      byHead.rawQuery(
        'SELECT m.id FROM (${candidates('=')} UNION ALL ${candidates('<>')}) m '
        'JOIN heads h ON h.mail_id = m.id '
        'WHERE h.size = ?4 AND h.bytes = ?5 '
        'AND (?6 IS NULL OR m.provider_id IS NULL) ORDER BY m.id LIMIT 1',
        [
          mail.size,
          mail.messageId,
          _receivedAt(mail),
          // Of a header block that was cut nobody knows the rest.
          mail.headSize == mail.head.length ? mail.headSize : -1,
          head,
          mail.providerId,
        ],
      );
    }
    int? idIn(Object? rows) => switch (rows) {
      [final Map<Object?, Object?> row] => row['id']! as int,
      _ => null,
    };
    final first = await byProvider.commit(), second = await byHead.commit();
    return [
      for (var i = 0; i < mails.length; i++) idIn(first[i]) ?? idIn(second[i]),
    ];
  }

  /// A time from far ahead would keep a mail at the top for ever.
  int _receivedAt(NewMail mail) =>
      mail.received.isAfter(_now.add(MailLimits.ahead))
      ? millisOf(_now)
      : millisOf(mail.received);

  /// Without a place yet.
  Future<List<int>> addMails(List<NewMail> mails) async {
    final rows = _t.batch();
    for (final mail in mails) {
      rows.insert('mails', {
        ...rowOfMail(mail, _receivedAt(mail)),
        'lost_at': millisOf(_now),
      });
    }
    final ids = [for (final id in await rows.commit()) id! as int];
    final heads = _t.batch();
    for (final (i, mail) in mails.indexed) {
      heads.insert('heads', {
        'mail_id': ids[i],
        'size': mail.headSize,
        // A copy: it can be a view of much more.
        'bytes': Uint8List.fromList(mail.head),
      });
    }
    await heads.commit(noResult: true);
    final links = _t.batch();
    for (final (i, mail) in mails.indexed) {
      links.insert('links', rowOfLinks(ids[i], mail.links));
    }
    await links.commit(noResult: true);
    return ids;
  }

  Future<void> _mark(int folderId, Map<int, MailFlags> flags) async {
    if (flags.isEmpty) return;
    final updates = _t.batch();
    final uids = [...flags.keys];
    for (final uid in uids) {
      final bits = flags[uid]!.bits;
      updates.rawUpdate(
        'UPDATE places SET flags = ?1, shown_flags = ?1 '
        'WHERE folder_id = ?2 AND uid = ?3 AND flags <> ?1',
        [bits, folderId, uid],
      );
    }
    final counts = await updates.commit();
    final changed = [
      for (final (i, count) in counts.indexed)
        if (count == 1) uids[i],
    ];
    if (changed.isEmpty) return;
    final mails = {
      for (final row in await _t.rawQuery(
        'SELECT mail_id FROM places WHERE folder_id = ? AND uid $_in',
        [folderId, idList(changed)],
      ))
        row['mail_id']! as int,
    };
    _changes
      ..folders.add(folderId)
      ..mails.addAll(mails);
    await showWithEntries(mails);
  }

  /// Puts what waits in the queue over what the server has said, in the places
  /// of [mails]. Everything but what the server has refused counts, because
  /// the user has seen it happen.
  ///
  /// With [wasChanged] the entries of [mails] are other ones than before.
  Future<void> showWithEntries(
    Set<int> mails, {
    bool wasChanged = false,
  }) async {
    final entries = await _t.rawQuery(
      'SELECT mail_id, kind, from_folder, add_flags, remove_flags '
      "FROM entries WHERE mail_id $_in AND state <> 'failed' "
      "AND kind IN ('${EntryKind.flags}', '${EntryKind.move}') ORDER BY id",
      [idList(mails)],
    );
    final touched = wasChanged
        ? mails
        : {for (final row in entries) row['mail_id']! as int};
    if (touched.isEmpty) return;
    final updates = _t.batch()
      ..rawUpdate(
        'UPDATE places SET shown_flags = flags, is_leaving = 0 '
        'WHERE mail_id $_in',
        [idList(touched)],
      );
    for (final row in entries) {
      if (row['kind'] == EntryKind.move) {
        updates.rawUpdate(
          'UPDATE places SET is_leaving = 1 WHERE mail_id = ? AND folder_id = ?',
          [row['mail_id'], row['from_folder']],
        );
      } else {
        updates.rawUpdate(
          'UPDATE places SET shown_flags = (shown_flags | ?) & ~? '
          'WHERE mail_id = ?',
          [row['add_flags'], row['remove_flags'], row['mail_id']],
        );
      }
    }
    await updates.commit(noResult: true);
    if (!wasChanged) return;
    _changes.mails.addAll(mails);
    for (final row in await _t.rawQuery(
      'SELECT DISTINCT folder_id FROM places WHERE mail_id $_in',
      [idList(mails)],
    )) {
      _changes.folders.add(row['folder_id']! as int);
    }
  }

  /// Everything the server ever said about the places in [folderId] is void.
  Future<void> forgetPlaces(int folderId) async {
    final mails = {
      for (final row in await _t.query(
        'places',
        columns: ['mail_id'],
        where: 'folder_id = ?',
        whereArgs: [folderId],
      ))
        row['mail_id']! as int,
    };
    _changes.folders.add(folderId);
    if (mails.isEmpty) return;
    await _t.delete('places', where: 'folder_id = ?', whereArgs: [folderId]);
    await _leftPlaces(mails);
  }

  /// Everything that the server ever said about folders and places is void: the
  /// account reads from another mailbox. The mails stay, and are recognised by
  /// what they are when they come. None is taken for lost, as nobody knows how
  /// much of the former mailbox is in the new one. Only what nobody saw any more
  /// goes, such as what lay in the trash.
  Future<void> forgetServer() async {
    final mails = {
      for (final row in await _t.rawQuery(
        'SELECT mail_id FROM places UNION '
        "SELECT mail_id FROM entries WHERE kind IN ('${EntryKind.flags}', "
        "'${EntryKind.move}')",
      ))
        row['mail_id']! as int,
    };
    await _t.delete('places');
    await _t.rawUpdate(
      'UPDATE folders SET uid_validity = NULL, uid_next = NULL, '
      'mod_seq = NULL, server_id = NULL',
    );
    await _t.rawUpdate('UPDATE mails SET provider_id = NULL');
    await _t.rawUpdate(
      'UPDATE mails SET lost_at = ? WHERE id $_in AND is_hidden = 1 '
      'AND lost_at IS NULL',
      [millisOf(_now), idList(mails)],
    );
    // What was under way can have been done at the former server only. Here each
    // looks for its mail.
    await _t.rawUpdate(
      'UPDATE entries SET by_content = 1, places = NULL, '
      "problem = CASE state WHEN 'failed' THEN problem END, "
      "state = CASE state WHEN 'failed' THEN state ELSE 'waiting' END "
      "WHERE kind IN ('${EntryKind.flags}', '${EntryKind.move}')",
    );
    _changes
      ..hasNewFolders = true
      ..mails.addAll(mails);
  }

  /// The inbox can be written in any way, all others only in one (RFC 3501).
  static String _pathOf(String path) =>
      path.toUpperCase() == _inbox ? _inbox : path;
  static const _inbox = 'INBOX';

  /// [listed] is the whole list of the server. Folders keep their numbers as
  /// long as they are the same.
  Future<void> setFolders(List<ListedFolder> listed) async {
    if (listed.length > MailLimits.folders) refuse(RefusalReason.tooLong);
    final rows = await _t.query('folders', orderBy: 'id');
    final byServerId = {
      for (final row in rows)
        if (row['server_id'] case final String id) id: row,
    };
    final byPath = {for (final row in rows) row['path']! as String: row};
    final folders = <String, ListedFolder>{
      for (final folder in listed.reversed) _pathOf(folder.path): folder,
    };
    // Every account has an inbox. A list without it is not whole, and to believe
    // it would take away folders, their roles and what waits for them.
    if (rows.isNotEmpty && folders.isEmpty ||
        byPath.containsKey(_inbox) && !folders.containsKey(_inbox)) {
      refuse();
    }
    final rowOf = <String, Row>{};
    final staying = <int>{};
    for (final MapEntry(key: path, value: folder) in folders.entries) {
      if (byServerId[folder.serverId] case final row?
          when staying.add(row['id']! as int)) {
        rowOf[path] = row;
      }
    }
    for (final MapEntry(key: path, value: folder) in folders.entries) {
      if (rowOf.containsKey(path)) continue;
      // With another ID of the server it is another folder of the same name.
      if (byPath[path] case final row?
          when (row['server_id'] == null || folder.serverId == null) &&
              staying.add(row['id']! as int)) {
        rowOf[path] = row;
      }
    }
    for (final row in rows) {
      final id = row['id']! as int;
      if (!staying.contains(id)) await _removeFolder(id);
    }
    // Two folders can have changed their names with each other.
    for (final MapEntry(key: path, value: row) in rowOf.entries) {
      if (row['path'] == path) continue;
      await _t.rawUpdate('UPDATE folders SET path = ? WHERE id = ?', [
        '\u0001${row['id']}',
        row['id'],
      ]);
    }
    for (final MapEntry(key: path, value: folder) in folders.entries) {
      final values = {
        'path': path,
        'delimiter': folder.delimiter,
        'role': folder.role?.name,
        'server_id': folder.serverId ?? rowOf[path]?['server_id'],
        'can_open': folder.canOpen ? 1 : 0,
      };
      final row = rowOf[path];
      if (row == null) {
        await _t.insert('folders', values);
      } else if (values.entries.any((one) => row[one.key] != one.value)) {
        await _t.update(
          'folders',
          values,
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      } else {
        continue;
      }
      _changes.hasNewFolders = true;
    }
  }

  Future<void> _removeFolder(int id) async {
    _changes.hasNewFolders = true;
    await forgetPlaces(id);
    // What was to go there or away from there cannot be done any more. What is
    // on its way or unknown may have been done, so that stays as it is.
    final entries = await _t.query(
      'entries',
      columns: ['id', 'mail_id'],
      where: 'from_folder = ?1 OR to_folder = ?1',
      whereArgs: [id],
    );
    if (entries.isNotEmpty) {
      await _t.rawUpdate(
        "UPDATE entries SET state = 'failed', problem = 'folderGone' "
        "WHERE (from_folder = ?1 OR to_folder = ?1) AND state = 'waiting'",
        [id],
      );
      for (final column in ['from_folder', 'to_folder']) {
        await _t.rawUpdate(
          'UPDATE entries SET $column = NULL WHERE $column = ?',
          [id],
        );
      }
      _changes.entries.addAll(entries.map((row) => row['id']! as int));
      await showWithEntries({
        for (final row in entries) row['mail_id']! as int,
      }, wasChanged: true);
    }
    await _t.delete('folders', where: 'id = ?', whereArgs: [id]);
  }
}
