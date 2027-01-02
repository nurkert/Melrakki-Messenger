// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common/sqlite_api.dart';

import '../store/mail_limits.dart';
import '../store/mail_mirror.dart';
import '../store/mail_rows.dart';
import '../store/mail_values.dart';
import 'filing_rules.dart';
import 'hidden_senders.dart';
import 'sender_names.dart';
import 'together.dart';

/// Puts mails into conversations and lanes. Works within a transaction of
/// `MailBox`, right after whatever has changed the mails.
///
/// Where a mail belongs follows only from the mails that are stored, from the
/// addresses of the user, and from what the user has joined. The order in which
/// the mails came plays no part, so everything here could be thrown away and
/// made again.
///
/// The mails of a conversation that have or name a common Message-ID are one
/// lane, also if the mail with that ID is not here. No Message-ID reaches from
/// one conversation into another: whoever names a mail of somebody else stays in
/// the own conversation.
final class Filing {
  Filing(this._t, this._changes, this._own);

  /// Counts up when mails have to be filed once more: for a new rule in
  /// `bondOf`, or in what it is given.
  static const rules = 1;

  /// So many mails are looked at together. Only tests change it.
  static var portion = 500;

  final Transaction _t;
  final Changes _changes;
  final _identities = Identities();

  /// The addresses of the user in all accounts, see [ownIn].
  final Set<String> _own;

  /// While all is made again the mails pass through lanes that are not whole
  /// yet. The numbers wait where they are until then.
  var _isRebuilding = false;

  /// The numbers of lanes that this step has made.
  final _made = <int>{};

  static const _in = 'IN (SELECT value FROM json_each(?))';

  /// Files [mails] anew, also those that were never filed. Whatever else has to
  /// follow them does. Mails that do not exist are left out.
  Future<void> refile(Iterable<int> mails) async {
    final all = mails.toSet().toList()..sort();
    for (var at = 0; at < all.length; at += portion) {
      await _refile([...all.skip(at).take(portion)]);
    }
    await _forgetUnseen();
  }

  /// Numbers that were made on the way through this step and that no lane has at
  /// its end. Nobody has seen them, so they must not count later.
  Future<void> _forgetUnseen() async {
    if (_made.isEmpty || _isRebuilding) return;
    const unseen =
        'id $_in AND NOT EXISTS '
        '(SELECT 1 FROM filed WHERE lane_id = topics.id)';
    final list = idList(_made);
    _made.clear();
    final rows = await _t.rawQuery(
      'SELECT id, conversation_id FROM topics WHERE $unseen',
      [list],
    );
    if (rows.isEmpty) return;
    final gone = [
      idList([for (final row in rows) row['id']! as int]),
    ];
    await _t.rawDelete('DELETE FROM loans WHERE topic_id $_in', gone);
    await _t.rawDelete('DELETE FROM topics WHERE id $_in', gone);
    await _removeEmpty({
      for (final row in rows) row['conversation_id']! as int,
    });
  }

  Future<void> _refile(List<int> ids) async {
    final others = <_Mail>[];
    final written = <int>{};
    // What the user has answered can have come after the answer, or gone, or
    // turn out to be the user's own.
    final answered = <String>{};
    for (final mail in await _placed(ids)) {
      if (mail.isOwn) {
        written.add(mail.id);
        if (mail.oldLane != null && !mail.wasOwn) {
          answered.addAll([?mail.messageId]);
        }
      } else {
        others.add(mail);
      }
    }
    answered.addAll(await _write(others));
    written.addAll(await _answersTo(answered));
    // Which IDs are the user's is known before anything is placed, so that no
    // mail moves twice.
    final gained = <String>{}, lost = <String>{};
    final losing = <int>{};
    await _inPortions(written, (some) async {
      for (final mail in some) {
        final has = mail.isTrusted && !mail.isHidden;
        final had = mail.oldNumber == 1 && mail.oldLane != null;
        if (has == had) continue;
        (has ? gained : lost).addAll([?mail.messageId]);
        if (had) losing.add(mail.id);
      }
    });
    written.addAll(await _answersTo(await _alsoOfOthers({...gained, ...lost})));
    await _inPortions(written, (some) async {
      await _followAnswered(some, gained: gained, losing: losing);
      await _write(some);
    });
  }

  /// Read again each time, because their lanes can have other numbers by now.
  Future<void> _inPortions(
    Set<int> mails,
    Future<void> Function(List<_Mail> some) work,
  ) async {
    final all = mails.toList()..sort();
    for (var at = 0; at < all.length; at += portion) {
      await work(await _placed([...all.skip(at).take(portion)]));
    }
  }

  /// Those of [messageIds] that a mail of somebody else has too.
  Future<Set<String>> _alsoOfOthers(Set<String> messageIds) async => {
    if (messageIds.isNotEmpty)
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT ref FROM knots '
        'WHERE ref $_in AND kind = ${KnotKind.id}',
        [
          jsonEncode([...messageIds]),
        ],
      ))
        row['ref']! as String,
  };

  Future<List<_Mail>> _placed(List<int> ids) async {
    final mails = await _load(ids);
    mails.forEach(_placeOf);
    return mails;
  }

  /// Takes [mails] out before they are deleted, with everything that only they
  /// have led to. A conversation without a mail goes too, unless the user has
  /// named it. It stays while a mail is only somewhere else for now, such as with
  /// the unclear senders, so that everything is as before if that comes back.
  Future<void> remove(Set<int> mails) async {
    if (mails.isEmpty) return;
    final gone = await _placed([...mails]);
    await _leave([
      for (final mail in gone)
        if (mail.oldLane != null) mail,
    ]);
    final numbered = await _t.rawQuery(
      'SELECT DISTINCT conversation_id FROM topics WHERE mail_id $_in',
      [idList(mails)],
    );
    await _t.rawDelete('DELETE FROM loans WHERE mail_id $_in', [idList(mails)]);
    // A number that was only lent goes back to who had it last.
    for (final row in await _t.rawQuery(
      'SELECT max(l.id) AS id, l.topic_id, l.mail_id FROM topics t '
      'JOIN loans l ON l.topic_id = t.id WHERE t.mail_id $_in '
      'GROUP BY l.topic_id',
      [idList(mails)],
    )) {
      await _t.rawUpdate('UPDATE topics SET mail_id = ? WHERE id = ?', [
        row['mail_id'],
        row['topic_id'],
      ]);
      await _t.delete('loans', where: 'id = ?', whereArgs: [row['id']]);
    }
    for (final sql in [
      'DELETE FROM filed WHERE mail_id $_in',
      for (final column in ['topic_id', 'other_id'])
        'DELETE FROM joined WHERE $column IN '
            '(SELECT id FROM topics WHERE mail_id $_in)',
      'DELETE FROM topics WHERE mail_id $_in',
      'DELETE FROM links WHERE mail_id $_in',
    ]) {
      await _t.rawDelete(sql, [idList(mails)]);
    }
    await _showCopies(gone);
    final waiting = await _answersTo({for (final mail in gone) ?mail.messageId})
      ..removeAll(mails);
    await refile(waiting);
    await _removeEmpty({
      for (final mail in gone) ?mail.oldConversation,
      for (final row in numbered) row['conversation_id']! as int,
    });
  }

  Future<void> _removeEmpty(
    Set<int> conversations, {
    bool forGood = false,
  }) async {
    if (conversations.isEmpty) return;
    _changes.conversations.addAll(conversations);
    const empty =
        'NOT EXISTS (SELECT 1 FROM filed '
        'WHERE conversation_id = conversations.id) '
        'AND NOT EXISTS (SELECT 1 FROM topics '
        'WHERE conversation_id = conversations.id)';
    if (forGood) {
      await _t.rawDelete(
        'DELETE FROM kept WHERE conversation_id IN '
        '(SELECT id FROM conversations WHERE id $_in AND $empty)',
        [idList(conversations)],
      );
    }
    await _t.rawDelete(
      'DELETE FROM conversations WHERE id $_in '
      // What the user has said of it, or given a place, holds also if nothing is
      // left for now.
      '${forGood ? '' : 'AND name IS NULL AND side IS NULL AND id NOT IN '
                '(SELECT conversation_id FROM kept) '}'
      'AND $empty',
      [idList(conversations)],
    );
  }

  /// On a workplace device neither a name of the user nor a place in the list
  /// outlasts the mails.
  Future<void> removeEmptyForGood() async {
    final rows = await _t.rawQuery(
      'SELECT id FROM conversations WHERE NOT EXISTS '
      '(SELECT 1 FROM filed WHERE conversation_id = conversations.id)',
    );
    await _removeEmpty({
      for (final row in rows) row['id']! as int,
    }, forGood: true);
    await _t.rawDelete(
      'DELETE FROM hands WHERE bond NOT IN '
      '(SELECT bond FROM conversations WHERE bond IS NOT NULL)',
    );
    final left = Together.likenessesOf(
      await _t.query(
        'conversations',
        columns: ['id', 'kind', 'key', 'caller', 'bond'],
      ),
    );
    await _t.rawDelete('DELETE FROM apart WHERE NOT likeness $_in', [
      jsonEncode([...left.values.expand((some) => some).toSet()]),
    ]);
  }

  /// Throws everything derived away and makes it again. Conversations and lanes
  /// keep their numbers.
  Future<void> rebuild() async {
    _isRebuilding = true;
    final [last] = await _t.rawQuery('SELECT max(id) AS id FROM topics');
    for (final table in [
      'filed', 'knots', 'conversation_counts', 'lane_counts', //
    ]) {
      await _t.delete(table);
    }
    for (var after = 0; ;) {
      final rows = await _t.query(
        'mails',
        columns: ['id'],
        where: 'id > ?',
        whereArgs: [after],
        orderBy: 'id',
        limit: portion,
      );
      if (rows.isEmpty) break;
      after = rows.last['id']! as int;
      await _refile([for (final row in rows) row['id']! as int]);
    }
    // Lanes that were halves only until the rest of them came.
    await _t.rawDelete(
      'DELETE FROM topics WHERE id > ? AND NOT EXISTS '
      '(SELECT 1 FROM filed WHERE lane_id = topics.id)',
      [last['id'] ?? 0],
    );
    final rows = await _t.query('conversations', columns: ['id']);
    await _removeEmpty({for (final row in rows) row['id']! as int});
    _isRebuilding = false;
  }

  /// Once, before mails are filed by newer rules: a conversation that was a list,
  /// but holds only the newsletters of one sender, is now the one with this
  /// sender. So it keeps its number, and its lanes do too. Domains behind relays
  /// were not known then either.
  Future<void> renameNewsletters() async {
    final isBefore = await _t.rawQuery(
      'SELECT 1 FROM filed WHERE is_plain IS NULL LIMIT 1',
    );
    if (isBefore.isEmpty) return;
    for (final row in await _t.rawQuery(
      'SELECT c.id, min(m.from_address) AS first, max(m.from_address) AS last '
      'FROM conversations c JOIN filed f ON f.conversation_id = c.id '
      'AND f.is_own = 0 JOIN mails m ON m.id = f.mail_id '
      'JOIN links l ON l.mail_id = f.mail_id '
      "WHERE c.kind = 'list' GROUP BY c.id HAVING count(l.list_id) = 0 "
      'ORDER BY c.id',
    )) {
      final sender = _identities.of(row['first'] as String? ?? '');
      if (sender == null ||
          _own.contains(sender) ||
          sender != _identities.of(row['last']! as String)) {
        continue;
      }
      await _t.update(
        'conversations',
        {'kind': ConversationKind.person.name, 'key': sender},
        where: 'id = ?',
        whereArgs: [row['id']],
        // The sender has one already.
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    for (final row in await _t.query(
      'conversations',
      columns: ['id', 'key', 'domain'],
      where: "kind = 'person'",
    )) {
      final domain = _domainOf(row['key']! as String);
      if (domain == row['domain']) continue;
      await _t.update(
        'conversations',
        {'domain': domain},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  /// The mails that addresses of the user decide about, if [changed] are those
  /// that came or went: from them, and own mails to them. An empty one stands for
  /// any address.
  Future<Set<int>> decidedBy(Set<String> changed) async {
    final mails = <int>{};
    for (final address in changed) {
      // The domain can be written in other ways, so only the part before it is
      // looked for. LIKE takes no notice of capitals from A to Z, and _ stands
      // for any letter: it may find too many.
      final local = address.substring(0, max(address.lastIndexOf('@'), 0));
      final pattern = RegExp(r'^[A-Za-z0-9.+=_-]+$').hasMatch(local)
          ? '$local@'
          : '%@';
      for (final row in await _t.rawQuery(
        'SELECT id FROM mails WHERE from_address LIKE ?1 UNION '
        'SELECT f.mail_id FROM filed f JOIN mails m ON m.id = f.mail_id '
        'WHERE f.is_own <> 0 '
        'AND (m.to_people LIKE ?2 OR m.cc_people LIKE ?2)',
        ['$pattern%', '%$pattern%'],
      )) {
        mails.add(row['id']! as int);
      }
    }
    return mails;
  }

  Future<List<_Mail>> _load(List<int> ids) async {
    final list = idList(ids);
    final mails = {
      for (final row in await _t.rawQuery(
        'SELECT m.id, m.received_at, m.message_id, m.from_address, '
        'm.to_people, m.cc_people, m.verdict, m.is_hidden, m.is_unread, '
        'm.from_name, l.refs, l.list_id, l.answers_to, l.is_machine_made, '
        'f.caller, f.is_plain, f.rules, f.conversation_id, f.lane_id, '
        'f.state, f.received_at AS filed_at, f.is_unread AS filed_unread, '
        'f.is_own FROM mails m LEFT JOIN links l ON l.mail_id = m.id '
        'LEFT JOIN filed f ON f.mail_id = m.id WHERE m.id $_in ORDER BY m.id',
        [list],
      ))
        row['id']! as int: _Mail(row),
    };
    for (final row in await _t.rawQuery(
      'SELECT p.mail_id, p.folder_id, p.shown_flags, '
      'max(f.hides, p.is_looked) AS hides FROM places p '
      'JOIN folders f ON f.id = p.folder_id WHERE p.mail_id $_in',
      [list],
    )) {
      final mail = mails[row['mail_id']]!;
      final flags = MailFlags.fromBits(row['shown_flags']! as int);
      final hides = row['hides'] == 1;
      final folder = row['folder_id']! as int;
      // It can be there twice.
      mail.folders[folder] = hides && (mail.folders[folder] ?? true);
      mail.isDraft |= flags.has(MailFlag.draft);
      mail.isUnreadNow |= !hides && !flags.has(MailFlag.seen);
    }
    for (final row in await _t.rawQuery(
      'SELECT e.mail_id, e.kind, e.from_folder, e.to_folder, f.hides '
      'FROM entries e LEFT JOIN folders f ON f.id = e.to_folder '
      "WHERE e.mail_id $_in AND (e.kind = '${EntryKind.send}' OR "
      "e.kind = '${EntryKind.move}' AND e.state <> 'failed') ORDER BY e.id",
      [list],
    )) {
      final mail = mails[row['mail_id']]!;
      if (row['kind'] == EntryKind.send) {
        mail.isSending = true;
      } else if (row['to_folder'] case final int to
          when mail.folders.remove(row['from_folder']) != null) {
        // The user has seen it go there.
        mail.folders[to] = row['hides'] == 1;
      }
    }
    for (final mail in mails.values) {
      mail.settle();
    }
    await _remember(mails.values);
    return [...mails.values];
  }

  /// For the time when they are in no folder.
  Future<void> _remember(Iterable<_Mail> mails) async {
    final rows = _t.batch();
    for (final mail in mails) {
      if (mail.isHidden == mail.wasHidden && mail.isUnread == mail.wasUnread) {
        continue;
      }
      rows.rawUpdate(
        'UPDATE mails SET is_hidden = ?, is_unread = ? WHERE id = ?',
        [mail.isHidden ? 1 : 0, mail.isUnread ? 1 : 0, mail.id],
      );
    }
    await rows.commit(noResult: true);
  }

  /// Decides about everything but what the user has answered.
  void _placeOf(_Mail mail) {
    final author = switch (mail.from) {
      null => null,
      final from => _identities.of(from),
    };
    mail.isOwn = author != null && _own.contains(author);
    if (author == null) {
      mail.place = unclearPlace;
    } else if (mail.listId case final list?) {
      mail.place = (kind: ConversationKind.list, key: list);
      mail.isOwn = false;
    } else if (mail.verdict == VerdictResult.failed.name) {
      mail.place = unclearPlace;
      mail.isOwn = false;
    } else if (!mail.isOwn) {
      mail.place = (kind: ConversationKind.person, key: author);
    } else {
      mail.recipients = {
        for (final person in peopleIn(mail.to).followedBy(peopleIn(mail.cc)))
          if (_identities.of(person.address) case final identity?
              when !_own.contains(identity))
            identity,
      };
      mail.place = switch (mail.recipients.firstOrNull) {
        null => selfPlace,
        final first => (kind: ConversationKind.person, key: first),
      };
    }
  }

  /// An own mail belongs to its first recipient. Only if it went where a mail
  /// wanted its answers, to another address or to a list, it stays with that
  /// mail. An answer to somebody who has written is never put elsewhere, whatever
  /// addresses others have asked to be answered at. Everybody who got a mail can
  /// send another one with its Message-ID. So an ID says nothing if a mail of the
  /// user has it, or if it leads to several conversations.
  ///
  /// [gained] are the IDs that become the user's in this step, and [losing] the
  /// mails whose IDs are not any more.
  Future<void> _followAnswered(
    List<_Mail> mails, {
    required Set<String> gained,
    required Set<int> losing,
  }) async {
    final asking = [
      for (final mail in mails)
        if (mail.isTrusted && mail.recipients.isNotEmpty && !mail.isHidden)
          mail,
    ];
    final refs = {for (final mail in asking) ...mail.references}.toList();
    if (refs.isEmpty) return;
    final lookups = _t.batch();
    for (final ref in refs) {
      lookups.rawQuery(
        'SELECT c.kind, c.key, l.answers_to, m.from_address FROM knots k '
        'JOIN mails m ON m.id = k.mail_id '
        'JOIN conversations c ON c.id = k.conversation_id '
        'JOIN links l ON l.mail_id = k.mail_id '
        'WHERE k.ref = ? AND k.kind = ${KnotKind.id} '
        'LIMIT ${MailLimits.sameId + 1}',
        [ref],
      );
    }
    final mine = {
      ...gained,
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT ref FROM knots '
        'WHERE ref $_in AND kind = ${KnotKind.ownId} '
        'AND NOT mail_id IN (SELECT value FROM json_each(?))',
        [jsonEncode(refs), idList(losing)],
      ))
        row['ref']! as String,
    };
    final answered = <String, List<(TalkPlace, Set<String>)>>{};
    for (final (i, rows) in (await lookups.commit()).indexed) {
      final found = rows! as List<Object?>;
      if (found.isEmpty || found.length > MailLimits.sameId) continue;
      answered[refs[i]] = [
        for (final row in found.cast<Map<Object?, Object?>>())
          if (_placeIn(row) case final place
              when place != unclearPlace &&
                  (place.kind == ConversationKind.list ||
                      !_own.contains(
                        _identities.of(row['from_address']! as String),
                      )))
            (
              place,
              {
                for (final one in textsIn(row['answers_to']))
                  ?_identities.of(one),
              },
            ),
      ];
    }
    for (final mail in asking) {
      final found = [for (final ref in mail.references) ...?answered[ref]];
      if (found.any((one) => one.$1 == mail.place)) continue;
      // The last one is what the mail answers.
      for (final ref in mail.references.reversed) {
        if (mine.contains(ref)) continue;
        final places = {
          for (final (place, answersTo)
              in answered[ref] ?? const <(TalkPlace, Set<String>)>[])
            if (answersTo.any(mail.recipients.contains)) place,
        };
        if (places.length != 1) continue;
        mail.place = places.single;
        break;
      }
    }
  }

  static TalkPlace _placeIn(Map<Object?, Object?> row) => (
    kind: ConversationKind.values.byName(row['kind']! as String),
    key: row['key']! as String,
  );

  /// The mails of the user that name one of [messageIds].
  Future<Set<int>> _answersTo(Set<String> messageIds) async => {
    if (messageIds.isNotEmpty)
      for (final row in await _t.rawQuery(
        'SELECT DISTINCT mail_id FROM knots '
        'WHERE ref $_in AND kind = ${KnotKind.ownReference}',
        [
          jsonEncode([...messageIds]),
        ],
      ))
        row['mail_id']! as int,
  };

  /// Brings [mails] to where they belong. Returns the Message-IDs of which it
  /// matters to answers that they came, went or moved.
  Future<Set<String>> _write(List<_Mail> mails) async {
    if (mails.isEmpty) return const {};
    final conversations = await _conversationsOf(mails);
    final left = <int>{};
    final leaving = <_Mail>[], entering = <_Mail>[], staying = <_Mail>[];
    final answered = <String>{};
    for (final mail in mails) {
      mail.conversation = conversations[mail.place]!;
      _changes.conversations.add(mail.conversation);
      final hasMoved = mail.hasMoved;
      if (mail.oldConversation case final old? when hasMoved) left.add(old);
      final isIn = mail.oldLane != null;
      if (isIn && (mail.isHidden || hasMoved)) leaving.add(mail);
      if (!mail.isHidden && (!isIn || hasMoved)) {
        entering.add(mail);
      } else {
        staying.add(mail);
      }
      if (isIn == mail.isHidden || hasMoved) answered.addAll([?mail.messageId]);
    }
    await _leave(leaving);
    final rows = _t.batch();
    for (final mail in staying) {
      if (mail.isHidden) {
        if (mail.hasMoved || !mail.isFiledRight) _file(rows, mail, null);
      } else if (!mail.isFiledRight) {
        // Not its lane, which can have another number by now.
        rows.rawUpdate(
          'UPDATE filed SET state = ${FiledState.shown}, received_at = ?, '
          'is_unread = ?, is_own = ?, caller = ?, is_plain = ?, '
          'rules = $rules '
          'WHERE mail_id = ?',
          [
            mail.receivedAt,
            mail.isUnread ? 1 : 0,
            mail.ownNumber,
            mail.caller,
            mail.isPlain ? 1 : 0,
            mail.id,
          ],
        );
      }
      if (!mail.isHidden && mail.oldNumber != mail.ownNumber) {
        _untie(rows, mail);
        _tie(rows, mail);
      }
    }
    await rows.commit(noResult: true);
    await _enter(entering);
    await _showCopies(mails);
    await _removeEmpty(left);
    return answered;
  }

  static void _file(Batch rows, _Mail mail, int? lane) => rows.rawInsert(
    'INSERT INTO filed (mail_id, conversation_id, lane_id, state, '
    'received_at, is_unread, is_own, caller, is_plain, rules) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, $rules) '
    'ON CONFLICT (mail_id) DO UPDATE SET '
    'conversation_id = excluded.conversation_id, lane_id = excluded.lane_id, '
    'state = excluded.state, received_at = excluded.received_at, '
    'is_unread = excluded.is_unread, is_own = excluded.is_own, '
    'caller = excluded.caller, is_plain = excluded.is_plain, '
    'rules = excluded.rules',
    [
      mail.id,
      mail.conversation,
      lane,
      lane == null ? FiledState.hidden : FiledState.shown,
      mail.receivedAt,
      mail.isUnread ? 1 : 0,
      mail.ownNumber,
      mail.caller,
      mail.isPlain ? 1 : 0,
    ],
  );

  static void _tie(Batch rows, _Mail mail) {
    final isMine = mail.isTrusted;
    final isOthers = !mail.isOwn;
    for (final (ref, kind) in [
      if (mail.messageId case final id?)
        (
          id,
          isMine
              ? KnotKind.ownId
              : isOthers
              ? KnotKind.id
              : KnotKind.other,
        ),
      for (final ref in mail.references)
        (ref, isMine ? KnotKind.ownReference : KnotKind.other),
    ]) {
      rows.insert('knots', {
        'ref': ref,
        'kind': kind,
        'conversation_id': mail.conversation,
        'mail_id': mail.id,
      });
    }
  }

  static void _untie(Batch rows, _Mail mail) {
    for (final ref in mail.ids) {
      rows.rawDelete(
        'DELETE FROM knots WHERE ref = ? '
        'AND kind IN (${KnotKind.all.join(', ')}) '
        'AND conversation_id = ? AND mail_id = ?',
        [ref, mail.oldConversation, mail.id],
      );
    }
  }

  Future<Map<TalkPlace, int>> _conversationsOf(List<_Mail> mails) async {
    final places = {for (final mail in mails) mail.place}.toList();
    Future<Map<TalkPlace, int>> find() async => {
      for (final row in await _t.rawQuery(
        'SELECT c.id, c.kind, c.key FROM json_each(?) j '
        "JOIN conversations c ON c.kind = json_extract(j.value, '\$[0]') "
        "AND c.key = json_extract(j.value, '\$[1]')",
        [
          jsonEncode([
            for (final place in places) [place.kind.name, place.key],
          ]),
        ],
      ))
        _placeIn(row): row['id']! as int,
    };
    final known = await find();
    if (known.length == places.length) return known;
    final rows = _t.batch();
    for (final place in places) {
      if (known.containsKey(place)) continue;
      rows.insert('conversations', {
        'kind': place.kind.name,
        'key': place.key,
        'domain': place.kind == ConversationKind.person
            ? _domainOf(place.key)
            : null,
      });
    }
    await rows.commit(noResult: true);
    return find();
  }

  /// Who owns the domain of [address], also behind a relay.
  static String? _domainOf(String address) => switch (hiddenSender(address)) {
    null => ownerOf(address),
    final hidden => ownerOf('x@${hidden.domain}'),
  };

  /// Takes [mails] out of their lanes. What is left of a lane can fall apart.
  Future<void> _leave(List<_Mail> mails) async {
    if (mails.isEmpty) return;
    final rows = _t.batch();
    final lanes = <int, List<_Mail>>{};
    for (final mail in mails) {
      _untie(rows, mail);
      (lanes[mail.oldLane!] ??= []).add(mail);
    }
    rows.rawUpdate(
      'UPDATE filed SET lane_id = NULL, state = ${FiledState.hidden} '
      'WHERE mail_id $_in',
      [idList(mails.map((mail) => mail.id))],
    );
    await rows.commit(noResult: true);
    for (final MapEntry(key: lane, value: gone) in lanes.entries) {
      await _shrink(lane, gone);
    }
  }

  /// The numbers of a lane stay with what is left of it: they are lent to other
  /// mails of it, see [_bringHome]. If the lane falls apart, each part has the
  /// smallest of the numbers that are with its mails, or a new one.
  ///
  /// A number belongs to one conversation. While its mail is in another one, it
  /// leads there, but the lane there has a number of its own.
  Future<void> _shrink(int lane, List<_Mail> gone) async {
    final [left] = await _t.rawQuery(
      'SELECT min(mail_id) AS id FROM filed WHERE lane_id = ?',
      [lane],
    );
    // If nothing is left, the numbers stay with the mails that have left, for
    // when they are back.
    final first = left['id'] as int?;
    if (first == null || await _staysWhole(gone)) return;
    if (!_isRebuilding) await _lend(lane, gone, first);
    await divide(lane);
  }

  /// Each number of [gone] goes to a mail that hangs together with the one that
  /// had it, or else to the [first] one of the lane. What the user has joined
  /// holds by the numbers, so it has to stay on its side.
  Future<void> _lend(int lane, List<_Mail> gone, int first) async {
    final conversation = gone.first.oldConversation;
    final numbers = await _t.rawQuery(
      'SELECT id, mail_id FROM topics '
      'WHERE mail_id $_in AND conversation_id = ? ORDER BY id',
      [idList(gone.map((mail) => mail.id)), conversation],
    );
    if (numbers.isEmpty) return;
    // Those that have left together can have held each other.
    final groups = Groups();
    final at = {for (final mail in gone) mail.id: groups.add()};
    final firstWith = <String, int>{};
    for (final mail in gone) {
      for (final ref in mail.ids) {
        groups.join(
          at[mail.id]!,
          firstWith.putIfAbsent(ref, () => at[mail.id]!),
        );
      }
    }
    final heirs = <int, int>{};
    for (final row in numbers) {
      final group = groups.of(at[row['mail_id']]!);
      if (heirs.containsKey(group)) continue;
      final [near] = await _t.rawQuery(
        'SELECT min(k.mail_id) AS id FROM json_each(?) j '
        'JOIN knots k ON k.ref = j.value '
        'AND k.kind IN (${KnotKind.all.join(', ')}) AND k.conversation_id = ? '
        'JOIN filed f ON f.mail_id = k.mail_id WHERE f.lane_id = ?',
        [
          jsonEncode([
            for (final MapEntry(:key, :value) in firstWith.entries)
              if (groups.of(value) == group) key,
          ]),
          conversation,
          lane,
        ],
      );
      heirs[group] = near['id'] as int? ?? first;
    }
    final rows = _t.batch();
    for (final row in numbers) {
      rows
        ..insert('loans', {'topic_id': row['id'], 'mail_id': row['mail_id']})
        ..rawUpdate('UPDATE topics SET mail_id = ? WHERE id = ?', [
          heirs[groups.of(at[row['mail_id']]!)],
          row['id'],
        ]);
    }
    await rows.commit(noResult: true);
  }

  /// Whether what is left of a lane is certain to hold together without [gone],
  /// so that nobody has to read it all: they had no number, and what they had in
  /// common with the others is in a few mails that hang together. That is so for
  /// nearly every mail of an honest thread, because an answer names those before.
  Future<bool> _staysWhole(List<_Mail> gone) async {
    final conversation = gone.first.oldConversation;
    final numbers = await _t.rawQuery(
      'SELECT 1 FROM topics WHERE mail_id $_in AND conversation_id = ? LIMIT 1',
      [idList(gone.map((mail) => mail.id)), conversation],
    );
    if (numbers.isNotEmpty) return false;
    final ids = {for (final mail in gone) ...mail.ids};
    if (ids.length > MailLimits.references + 1) return false;
    final where =
        'kind IN (${KnotKind.all.join(', ')}) AND conversation_id = ?';
    final common = [
      for (final row in await _t.rawQuery(
        'SELECT value FROM json_each(?) WHERE EXISTS (SELECT 1 FROM knots '
        'WHERE ref = value AND $where)',
        [
          jsonEncode([...ids]),
          conversation,
        ],
      ))
        row['value']! as String,
    ];
    if (common.length < 2) return true;
    // Its answers have the first one, and what it has answered has the last one.
    final rows = await _t.rawQuery(
      'SELECT m.message_id, l.refs FROM ('
      'SELECT * FROM (SELECT mail_id FROM knots WHERE ref = ? AND $where '
      'LIMIT $_enough) UNION '
      'SELECT * FROM (SELECT mail_id FROM knots WHERE ref = ? AND $where '
      'LIMIT $_enough)) k JOIN mails m ON m.id = k.mail_id '
      'JOIN links l ON l.mail_id = k.mail_id',
      [common.first, conversation, common.last, conversation],
    );
    final groups = Groups();
    final firstWith = <String, int>{};
    for (final row in rows) {
      final at = groups.add();
      for (final ref in [
        ?row['message_id'] as String?,
        ...textsIn(row['refs']),
      ]) {
        groups.join(at, firstWith.putIfAbsent(ref, () => at));
      }
    }
    return {
          for (final ref in common)
            if (firstWith[ref] case final at?) groups.of(at) else null,
        }.length ==
        1;
  }

  static const _enough = 10;

  /// Numbers of lanes that were lent while their mail was away go back to it
  /// before [mails] enter their lanes. With them comes what the user has joined
  /// and named, as if the mail had never been away. Only the last number of a
  /// lane stays with it, unless the mail comes into that lane anyway: a lane that
  /// the user sees never gets another number for that. The mail gets one then.
  Future<void> _bringHome(Map<int, _Mail> mails) async {
    if (_isRebuilding) return;
    // By the number of the lane: who had it first of those that come back.
    final back = <int, Row>{};
    for (final row in await _t.rawQuery(
      'SELECT l.id, l.topic_id, l.mail_id, t.conversation_id, f.lane_id '
      'FROM loans l JOIN topics t ON t.id = l.topic_id '
      'LEFT JOIN filed f ON f.mail_id = t.mail_id '
      'AND f.conversation_id = t.conversation_id '
      'WHERE l.mail_id $_in ORDER BY l.id',
      [idList(mails.keys)],
    )) {
      if (mails[row['mail_id']]!.conversation == row['conversation_id']) {
        back.putIfAbsent(row['topic_id']! as int, () => row);
      }
    }
    if (back.isEmpty) return;
    final fromLanes = <int, List<int>>{};
    for (final MapEntry(key: topic, value: row) in back.entries) {
      if (row['lane_id'] case final int lane) {
        (fromLanes[lane] ??= []).add(topic);
      }
    }
    for (final MapEntry(key: lane, value: topics) in fromLanes.entries) {
      final others = await _t.rawQuery(
        'SELECT 1 FROM filed f CROSS JOIN topics t ON t.mail_id = f.mail_id '
        'AND t.conversation_id = f.conversation_id '
        'WHERE f.lane_id = ? AND t.id NOT $_in LIMIT 1',
        [lane, idList(topics)],
      );
      final first = topics.reduce(min);
      if (others.isNotEmpty) continue;
      final home = mails[back[first]!['mail_id']]!;
      if (await _comesInto(lane, home, mails.values, back)) continue;
      final kept = back.remove(first)!;
      await _t.delete('loans', where: 'id = ?', whereArgs: [kept['id']]);
    }
    final rows = _t.batch();
    for (final MapEntry(key: topic, value: row) in back.entries) {
      rows
        ..rawUpdate('UPDATE topics SET mail_id = ? WHERE id = ?', [
          row['mail_id'],
          topic,
        ])
        ..rawDelete('DELETE FROM loans WHERE topic_id = ? AND id >= ?', [
          topic,
          row['id'],
        ]);
    }
    await rows.commit(noResult: true);
    for (final lane in fromLanes.keys) {
      await divide(lane);
    }
  }

  /// Whether [mail] will be in [lane], by itself or through others of those that
  /// are [entering]. [back] has the numbers that they get back.
  Future<bool> _comesInto(
    int lane,
    _Mail mail,
    Iterable<_Mail> entering,
    Map<int, Row> back,
  ) async {
    if (mail.place == unclearPlace) return false;
    final near = [
      for (final one in entering)
        if (one.conversation == mail.conversation) one,
    ];
    final groups = Groups();
    final at = {for (final one in near) one.id: groups.add()};
    final firstWith = <String, int>{};
    for (final one in near) {
      for (final ref in one.ids) {
        groups.join(at[one.id]!, firstWith.putIfAbsent(ref, () => at[one.id]!));
      }
    }
    for (final row in await _t.rawQuery(
      'SELECT topic_id, other_id FROM joined '
      'WHERE topic_id $_in AND other_id $_in',
      [idList(back.keys), idList(back.keys)],
    )) {
      if ((
            at[back[row['topic_id']]!['mail_id']],
            at[back[row['other_id']]!['mail_id']],
          )
          case (final one?, final other?)) {
        groups.join(one, other);
      }
    }
    final group = groups.of(at[mail.id]!);
    final rows = await _t.rawQuery(
      'SELECT 1 FROM json_each(?) j JOIN knots k ON k.ref = j.value '
      'AND k.kind IN (${KnotKind.all.join(', ')}) AND k.conversation_id = ? '
      'JOIN filed f ON f.mail_id = k.mail_id WHERE f.lane_id = ? LIMIT 1',
      [
        jsonEncode([
          for (final MapEntry(:key, :value) in firstWith.entries)
            if (groups.of(value) == group) key,
        ]),
        mail.conversation,
        lane,
      ],
    );
    return rows.isNotEmpty;
  }

  /// Joins two lanes, as the user wants it. That they stay joined is noted
  /// elsewhere.
  Future<void> joinLanes(int one, int other) => _t.rawUpdate(
    'UPDATE filed SET lane_id = ? WHERE lane_id = ?',
    one < other ? [one, other] : [other, one],
  );

  /// Lets a lane fall apart if nothing holds its mails together any more.
  Future<void> divide(int lane) async {
    final left = await _t.rawQuery(
      'SELECT f.mail_id, m.message_id, l.refs FROM filed f '
      'JOIN mails m ON m.id = f.mail_id '
      'LEFT JOIN links l ON l.mail_id = f.mail_id '
      'WHERE f.lane_id = ? ORDER BY f.mail_id',
      [lane],
    );
    if (left.isEmpty) return;
    final [conversation] = await _t.rawQuery(
      'SELECT id, kind FROM conversations WHERE id = '
      '(SELECT conversation_id FROM filed WHERE mail_id = ?)',
      [left.first['mail_id']],
    );
    final isUnclear = conversation['kind'] == ConversationKind.unclear.name;
    final groups = Groups();
    final numbers = <int, int>{}, firstWith = <String, int>{};
    for (final row in left) {
      final at = numbers[row['mail_id']! as int] = groups.add();
      if (isUnclear) continue;
      for (final ref in [
        ?row['message_id'] as String?,
        ...textsIn(row['refs']),
      ]) {
        groups.join(at, firstWith.putIfAbsent(ref, () => at));
      }
    }
    for (final row in await _t.rawQuery(
      'SELECT a.mail_id AS one, b.mail_id AS other FROM filed f '
      'JOIN topics a ON a.mail_id = f.mail_id '
      'AND a.conversation_id = f.conversation_id '
      'JOIN joined j ON j.topic_id = a.id '
      'JOIN topics b ON b.id = j.other_id WHERE f.lane_id = ?',
      [lane],
    )) {
      if ((numbers[row['one']], numbers[row['other']]) case (
        final one?,
        final other?,
      )) {
        groups.join(one, other);
      }
    }
    final ids = <int, int>{};
    for (final row in await _t.rawQuery(
      'SELECT t.id, t.mail_id FROM filed f '
      'JOIN topics t ON t.mail_id = f.mail_id '
      'AND t.conversation_id = f.conversation_id WHERE f.lane_id = ? '
      'ORDER BY t.id',
      [lane],
    )) {
      ids.putIfAbsent(
        groups.of(numbers[row['mail_id']]!),
        () => row['id']! as int,
      );
    }
    final parts = <int, List<int>>{};
    for (final MapEntry(key: mail, value: at) in numbers.entries) {
      (parts[groups.of(at)] ??= []).add(mail);
    }
    for (final MapEntry(key: group, value: mails) in parts.entries) {
      final id =
          ids[group] ??
          await _t.insert('topics', {
            'conversation_id': conversation['id'],
            'mail_id': mails.first,
          });
      if (!ids.containsKey(group)) _made.add(id);
      if (id == lane) continue;
      await _t.rawUpdate('UPDATE filed SET lane_id = ? WHERE mail_id $_in', [
        id,
        idList(mails),
      ]);
    }
  }

  /// Finds the lanes of [mails], which are in none, and joins lanes that belong
  /// together through them.
  Future<void> _enter(List<_Mail> mails) async {
    if (mails.isEmpty) return;
    final groups = Groups();
    for (final mail in mails) {
      mail.group = groups.add();
    }
    final byId = {for (final mail in mails) mail.id: mail};
    await _bringHome(byId);

    /// A place among the groups for each lane that is there already.
    final lanes = <int, int>{};
    void joinLane(_Mail mail, int lane) =>
        groups.join(mail.group, lanes.putIfAbsent(lane, groups.add));

    final firstWith = <(int, String), _Mail>{};
    for (final mail in mails) {
      if (mail.place == unclearPlace) continue;
      for (final ref in mail.ids) {
        final first = firstWith.putIfAbsent((
          mail.conversation,
          ref,
        ), () => mail);
        groups.join(mail.group, first.group);
      }
    }
    final asked = [...firstWith.keys];
    if (asked.isNotEmpty) {
      for (final row in await _t.rawQuery(
        // All mails with the same one are in one lane, so one of them will do.
        'SELECT j.i, f.lane_id FROM (SELECT key AS i, (SELECT mail_id '
        "FROM knots WHERE ref = json_extract(value, '\$[1]') "
        'AND kind IN (${KnotKind.all.join(', ')}) '
        "AND conversation_id = json_extract(value, '\$[0]') LIMIT 1) AS mail "
        'FROM json_each(?)) j JOIN filed f ON f.mail_id = j.mail',
        [
          jsonEncode([
            for (final (conversation, ref) in asked) [conversation, ref],
          ]),
        ],
      )) {
        joinLane(firstWith[asked[row['i']! as int]]!, row['lane_id']! as int);
      }
    }
    // What the user has joined, wherever the other one is by now.
    final list = idList(byId.keys);
    for (final (one, other) in [('a', 'b'), ('b', 'a')]) {
      for (final row in await _t.rawQuery(
        'SELECT $one.mail_id AS mail, $other.mail_id AS other, '
        'f.lane_id, f.conversation_id, a.conversation_id AS wanted_in '
        'FROM joined j '
        'JOIN topics a ON a.id = j.topic_id JOIN topics b ON b.id = j.other_id '
        'LEFT JOIN filed f ON f.mail_id = $other.mail_id '
        'WHERE $one.mail_id $_in',
        [list],
      )) {
        final mail = byId[row['mail']]!;
        if (row['wanted_in'] != mail.conversation) continue;
        if (byId[row['other']] case final other?) {
          if (other.conversation == mail.conversation) {
            groups.join(mail.group, other.group);
          }
        } else if (row['lane_id'] case final int lane
            when row['conversation_id'] == mail.conversation) {
          joinLane(mail, lane);
        }
      }
    }
    final ids = <int, int>{};
    void offer(int group, int id) {
      final known = ids[group];
      if (known == null || id < known) ids[group] = id;
    }

    for (final MapEntry(key: lane, value: at) in lanes.entries) {
      offer(groups.of(at), lane);
    }
    for (final row in await _t.rawQuery(
      'SELECT id, mail_id, conversation_id FROM topics WHERE mail_id $_in',
      [list],
    )) {
      if (row['conversation_id'] != byId[row['mail_id']]!.conversation) {
        continue;
      }
      offer(groups.of(byId[row['mail_id']]!.group), row['id']! as int);
    }
    final fresh = <int>[];
    final topics = _t.batch();
    for (final mail in mails) {
      final group = groups.of(mail.group);
      if (ids.containsKey(group)) continue;
      // Kept free until the numbers are there.
      ids[group] = 0;
      fresh.add(group);
      topics.insert('topics', {
        'conversation_id': mail.conversation,
        'mail_id': mail.id,
      });
    }
    if (fresh.isNotEmpty) {
      for (final (i, id) in (await topics.commit()).indexed) {
        ids[fresh[i]] = id! as int;
        _made.add(id as int);
      }
    }
    final rows = _t.batch();
    for (final MapEntry(key: lane, value: at) in lanes.entries) {
      final id = ids[groups.of(at)]!;
      if (id == lane) continue;
      rows.rawUpdate('UPDATE filed SET lane_id = ? WHERE lane_id = ?', [
        id,
        lane,
      ]);
    }
    for (final mail in mails) {
      _file(rows, mail, ids[groups.of(mail.group)]);
      _tie(rows, mail);
    }
    await rows.commit(noResult: true);
  }

  /// The same own mail can be here several times: as it was sent and as it came
  /// back, to the user or through a copy. Only the first one is shown then, and
  /// it is unread as long as one of them is. They have to be alike in all that
  /// the author writes into the head, and none may have been found unconfirmed.
  Future<void> _showCopies(List<_Mail> mails) async {
    final asked = {
      for (final mail in mails)
        if (mail.isOwn || mail.wasOwn)
          if (mail.messageId case final id?)
            for (final conversation in {
              ?mail.oldConversation,
              ?mail.conversationOrNull,
            })
              (conversation, id),
    }.toList();
    if (asked.isEmpty) return;
    final lookups = _t.batch();
    for (final (conversation, id) in asked) {
      lookups.rawQuery(
        'SELECT f.mail_id, f.state, f.is_unread AS filed_unread, m.is_unread, '
        'f.received_at, m.from_address, m.written_at, m.subject FROM knots k '
        'JOIN filed f ON f.mail_id = k.mail_id '
        'JOIN mails m ON m.id = k.mail_id '
        'WHERE k.ref = ? AND k.kind = ${KnotKind.ownId} '
        'AND k.conversation_id = ? LIMIT ${MailLimits.copies + 1}',
        [id, conversation],
      );
    }
    final updates = _t.batch();
    for (final found in await lookups.commit()) {
      final rows = [
        for (final row in found! as List<Object?>)
          row! as Map<Object?, Object?>,
      ];
      final areFew = rows.length <= MailLimits.copies;
      final alike = <Object, List<Map<Object?, Object?>>>{};
      for (final row in rows) {
        (alike[areFew
                    ? (row['from_address'], row['written_at'], row['subject'])
                    : row['mail_id']!] ??=
                [])
            .add(row);
      }
      for (final same in alike.values) {
        same.sort(_firstReceived);
        final isUnread = same.any((row) => row['is_unread'] == 1) ? 1 : 0;
        for (final (i, row) in same.indexed) {
          final state = i == 0 ? FiledState.shown : FiledState.copy;
          if (row['state'] == state && row['filed_unread'] == isUnread) {
            continue;
          }
          updates.rawUpdate(
            'UPDATE filed SET state = ?, is_unread = ? WHERE mail_id = ?',
            [state, isUnread, row['mail_id']],
          );
        }
      }
    }
    await updates.commit(noResult: true);
  }

  static int _firstReceived(Map<Object?, Object?> a, Map<Object?, Object?> b) {
    final byTime = (a['received_at']! as int).compareTo(
      b['received_at']! as int,
    );
    return byTime != 0
        ? byTime
        : (a['mail_id']! as int).compareTo(b['mail_id']! as int);
  }
}

/// A mail while it is filed: what is stored of it, where it was and where it is
/// to be.
final class _Mail {
  _Mail(this._row);

  final Row _row;

  int get id => _row['id']! as int;
  int get receivedAt => _row['received_at']! as int;
  String? get messageId => _row['message_id'] as String?;
  String? get from => _row['from_address'] as String?;
  Object? get to => _row['to_people'];
  Object? get cc => _row['cc_people'];
  Object? get verdict => _row['verdict'];
  String? get listId => _row['list_id'] as String?;

  /// What its sender says of itself, for `Together`.
  late final String? caller = from == null
      ? null
      : callerOf(_row['from_name'] as String? ?? '', from!);

  /// A person may have sent it.
  bool get isPlain => _row['is_machine_made'] != 1;

  /// Without the own ID, which some programs name too.
  late final List<String> references = [
    for (final ref in textsIn(_row['refs']))
      if (ref != messageId) ref,
  ];

  /// Those by which it belongs to a lane.
  Iterable<String> get ids => [?messageId, ...references];

  bool get wasHidden => _row['is_hidden'] == 1;
  bool get wasUnread => _row['is_unread'] == 1;
  int? get oldConversation => _row['conversation_id'] as int?;
  int? get oldLane => _row['lane_id'] as int?;
  bool get wasOwn => (oldNumber ?? 0) != 0;
  int? get oldNumber => _row['is_own'] as int?;

  /// The folders in which the user sees it, and whether each hides it.
  final folders = <int, bool>{};
  var isDraft = false;
  var isSending = false;
  var isUnreadNow = false;

  late final bool isHidden;
  late final bool isUnread;

  void settle() {
    if (isSending) {
      isHidden = false;
      isUnread = isUnreadNow;
    } else if (folders.isEmpty) {
      isHidden = wasHidden;
      isUnread = wasUnread;
    } else {
      isHidden = isDraft || folders.values.every((hides) => hides);
      isUnread = isUnreadNow;
    }
  }

  /// It says that the user wrote it. Not of a mail from a list or of one that
  /// was found to be false.
  var isOwn = false;

  /// Nothing speaks against that.
  bool get isTrusted => isOwn && verdict != VerdictResult.unverified.name;
  int get ownNumber => !isOwn ? 0 : (isTrusted ? 1 : 2);

  /// To whom an own mail went, in the order of the mail and without the user.
  Set<String> recipients = const {};
  late TalkPlace place;

  int? conversationOrNull;
  int get conversation => conversationOrNull!;
  set conversation(int id) => conversationOrNull = id;

  /// Also if it was in none.
  bool get hasMoved => conversation != oldConversation;

  late int group;

  bool get isFiledRight =>
      _row['filed_at'] == receivedAt &&
      (_row['filed_unread'] == 1) == isUnread &&
      _row['is_own'] == ownNumber &&
      (_row['state'] == FiledState.hidden) == isHidden &&
      _row['rules'] == Filing.rules &&
      _row['caller'] == caller &&
      _row['is_plain'] == (isPlain ? 1 : 0);
}
