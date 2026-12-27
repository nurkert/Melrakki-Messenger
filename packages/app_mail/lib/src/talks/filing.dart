// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';

import '../store/mail_limits.dart';
import '../store/mail_mirror.dart';
import '../store/mail_rows.dart';
import '../store/mail_values.dart';
import 'filing_rules.dart';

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
  Filing(this._t, this._changes);

  final Transaction _t;
  final Changes _changes;
  final _identities = Identities();

  static const _portion = 500;
  static const _in = 'IN (SELECT value FROM json_each(?))';

  late final Future<Set<String>> _own = () async {
    final rows = await _t.query('own_addresses');
    return {for (final row in rows) row['address']! as String};
  }();

  /// Files [mails] anew, also those that were never filed. Whatever else has to
  /// follow them does. Mails that do not exist are left out.
  Future<void> refile(Iterable<int> mails) async {
    final all = mails.toSet().toList()..sort();
    for (var at = 0; at < all.length; at += _portion) {
      await _refile([...all.skip(at).take(_portion)]);
    }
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
    final all = written.toList()..sort();
    for (var at = 0; at < all.length; at += _portion) {
      // Read again, because their lanes can have other numbers by now.
      final some = await _placed([...all.skip(at).take(_portion)]);
      await _followAnswered(some);
      await _write(some);
    }
  }

  Future<List<_Mail>> _placed(List<int> ids) async {
    final mails = await _load(ids);
    final own = await _own;
    for (final mail in mails) {
      _placeOf(mail, own);
    }
    return mails;
  }

  /// Takes [mails] out before they are deleted, with everything that only they
  /// have led to. A conversation without a mail goes too, unless the user has
  /// named it. [forGood] takes the named ones as well.
  Future<void> remove(Set<int> mails, {bool forGood = false}) async {
    if (mails.isEmpty) return;
    final gone = await _placed([...mails]);
    await _leave([
      for (final mail in gone)
        if (mail.oldLane != null) mail,
    ]);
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
    final waiting =
        await _answersTo({
            for (final mail in gone)
              if (!mail.isOwn) ?mail.messageId,
          })
          ..removeAll(mails);
    await refile(waiting);
    await _removeEmpty({
      for (final mail in gone) ?mail.oldConversation,
    }, forGood: forGood);
  }

  Future<void> _removeEmpty(
    Set<int> conversations, {
    bool forGood = false,
  }) async {
    if (conversations.isEmpty) return;
    _changes.conversations.addAll(conversations);
    await _t.rawDelete(
      'DELETE FROM conversations WHERE id $_in '
      '${forGood ? '' : 'AND name IS NULL '}'
      'AND NOT EXISTS (SELECT 1 FROM filed '
      'WHERE conversation_id = conversations.id)',
      [idList(conversations)],
    );
  }

  /// On a workplace device a name of the user does not outlast the mails.
  Future<void> removeEmptyForGood() async {
    final rows = await _t.rawQuery(
      'SELECT id FROM conversations WHERE NOT EXISTS '
      '(SELECT 1 FROM filed WHERE conversation_id = conversations.id)',
    );
    await _removeEmpty({
      for (final row in rows) row['id']! as int,
    }, forGood: true);
  }

  /// Throws everything derived away and makes it again. Conversations and lanes
  /// keep their numbers.
  Future<void> rebuild() async {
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
        limit: _portion,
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
  }

  /// Notes the addresses of the user, those of all accounts, and files anew what
  /// they decide about.
  Future<void> setOwn(Set<String> addresses) async {
    final before = await _own;
    final after = {
      for (final address in addresses)
        if (_identities.of(address) case final identity?) folded(identity),
    };
    final changed = {...after.difference(before), ...before.difference(after)};
    if (changed.isEmpty) return;
    await _t.delete('own_addresses');
    for (final address in after) {
      await _t.insert('own_addresses', {'address': address});
    }
    before
      ..clear()
      ..addAll(after);
    final mails = <int>{};
    for (final address in changed) {
      // The domain can be written in other ways, so only the part before it is
      // looked for. LIKE takes no notice of capitals from A to Z.
      final local = address.substring(0, address.lastIndexOf('@'));
      final pattern = RegExp(r'^[a-z0-9.+=-]+$').hasMatch(local)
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
    await refile(mails);
  }

  Future<List<_Mail>> _load(List<int> ids) async {
    final list = idList(ids);
    final mails = {
      for (final row in await _t.rawQuery(
        'SELECT m.id, m.received_at, m.message_id, m.from_address, '
        'm.to_people, m.cc_people, m.verdict, m.is_hidden, m.is_unread, '
        'l.refs, l.list_id, l.answers_to, f.conversation_id, f.lane_id, '
        'f.state, f.received_at AS filed_at, f.is_unread AS filed_unread, '
        'f.is_own FROM mails m LEFT JOIN links l ON l.mail_id = m.id '
        'LEFT JOIN filed f ON f.mail_id = m.id WHERE m.id $_in ORDER BY m.id',
        [list],
      ))
        row['id']! as int: _Mail(row),
    };
    for (final row in await _t.rawQuery(
      'SELECT p.mail_id, p.folder_id, p.shown_flags, f.hides FROM places p '
      'JOIN folders f ON f.id = p.folder_id WHERE p.mail_id $_in',
      [list],
    )) {
      final mail = mails[row['mail_id']]!;
      final flags = MailFlags.fromBits(row['shown_flags']! as int);
      final hides = row['hides'] == 1;
      mail.folders[row['folder_id']! as int] = hides;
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
  void _placeOf(_Mail mail, Set<String> own) {
    final author = switch (mail.from) {
      null => null,
      final from => _identities.of(from),
    };
    mail.isOwn = author != null && own.contains(folded(author));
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
              when !own.contains(folded(identity)))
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
  /// addresses others have asked to be answered at.
  Future<void> _followAnswered(List<_Mail> mails) async {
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
    final own = await _own;
    final answered = <String, List<(TalkPlace, Set<String>)>>{};
    for (final (i, rows) in (await lookups.commit()).indexed) {
      final found = rows! as List<Object?>;
      if (found.isEmpty || found.length > MailLimits.sameId) continue;
      answered[refs[i]] = [
        for (final row in found.cast<Map<Object?, Object?>>())
          if (_placeIn(row) case final place
              when place != unclearPlace &&
                  (place.kind == ConversationKind.list ||
                      !own.contains(
                        folded(_identities.of(row['from_address']! as String)!),
                      )))
            (
              place,
              {for (final one in textsIn(row['answers_to'])) folded(one)},
            ),
      ];
    }
    for (final mail in asking) {
      final found = [for (final ref in mail.references) ...?answered[ref]];
      if (found.any((one) => one.$1 == mail.place)) continue;
      final to = {for (final one in mail.recipients) folded(one)};
      // The last one is what the mail answers.
      for (final ref in mail.references.reversed) {
        final places = [
          for (final (place, answersTo)
              in answered[ref] ?? const <(TalkPlace, Set<String>)>[])
            if (answersTo.any(to.contains) ||
                place.kind == ConversationKind.person &&
                    folded(place.key) == folded(mail.place.key))
              place,
        ];
        if (places.isEmpty) continue;
        mail.place = places.reduce((a, b) => _compare(a, b) <= 0 ? a : b);
        break;
      }
    }
  }

  static int _compare(TalkPlace a, TalkPlace b) => a.kind == b.kind
      ? a.key.compareTo(b.key)
      : a.kind.index.compareTo(b.kind.index);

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
          'is_unread = ?, is_own = ? WHERE mail_id = ?',
          [mail.receivedAt, mail.isUnread ? 1 : 0, mail.ownNumber, mail.id],
        );
      }
      if (!mail.isHidden && mail.wasTrusted != mail.isTrusted) {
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
    'received_at, is_unread, is_own) VALUES (?, ?, ?, ?, ?, ?, ?) '
    'ON CONFLICT (mail_id) DO UPDATE SET '
    'conversation_id = excluded.conversation_id, lane_id = excluded.lane_id, '
    'state = excluded.state, received_at = excluded.received_at, '
    'is_unread = excluded.is_unread, is_own = excluded.is_own',
    [
      mail.id,
      mail.conversation,
      lane,
      lane == null ? FiledState.hidden : FiledState.shown,
      mail.receivedAt,
      mail.isUnread ? 1 : 0,
      mail.ownNumber,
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
    for (final ref in [?mail.messageId, ...mail.references]) {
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
            ? ownerOf(place.key)
            : null,
      });
    }
    await rows.commit(noResult: true);
    return find();
  }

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

  /// The numbers of a lane stay with what is left of it: with the mail that was
  /// here first. If it falls apart, each part has the smallest of the numbers
  /// that are with its mails, or a new one.
  Future<void> _shrink(int lane, List<_Mail> gone) async {
    // If nothing is left, the numbers stay with the mails that have left, for
    // when they are back or somewhere else.
    await _t.rawUpdate(
      'UPDATE topics SET mail_id = '
      'coalesce((SELECT min(mail_id) FROM filed WHERE lane_id = ?), mail_id) '
      'WHERE mail_id $_in',
      [lane, idList(gone.map((mail) => mail.id))],
    );
    await divide(lane);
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
      'SELECT kind FROM conversations WHERE id = '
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
      'JOIN topics t ON t.mail_id = f.mail_id WHERE f.lane_id = ? '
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
          ids[group] ?? await _t.insert('topics', {'mail_id': mails.first});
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

    /// A place among the groups for each lane that is there already.
    final lanes = <int, int>{};
    void joinLane(_Mail mail, int lane) =>
        groups.join(mail.group, lanes.putIfAbsent(lane, groups.add));

    final firstWith = <(int, String), _Mail>{};
    for (final mail in mails) {
      if (mail.place == unclearPlace) continue;
      for (final ref in [?mail.messageId, ...mail.references]) {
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
        'f.lane_id, f.conversation_id FROM joined j '
        'JOIN topics a ON a.id = j.topic_id JOIN topics b ON b.id = j.other_id '
        'LEFT JOIN filed f ON f.mail_id = $other.mail_id '
        'WHERE $one.mail_id $_in',
        [list],
      )) {
        final mail = byId[row['mail']]!;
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
      'SELECT id, mail_id FROM topics WHERE mail_id $_in',
      [list],
    )) {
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
      topics.insert('topics', {'mail_id': mail.id});
    }
    if (fresh.isNotEmpty) {
      for (final (i, id) in (await topics.commit()).indexed) {
        ids[fresh[i]] = id! as int;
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

  /// Without the own ID, which some programs name too.
  late final List<String> references = [
    for (final ref in textsIn(_row['refs']))
      if (ref != messageId) ref,
  ];

  bool get wasHidden => _row['is_hidden'] == 1;
  bool get wasUnread => _row['is_unread'] == 1;
  int? get oldConversation => _row['conversation_id'] as int?;
  int? get oldLane => _row['lane_id'] as int?;
  bool get wasOwn => _row['is_own'] != null && _row['is_own'] != 0;
  bool get wasTrusted => _row['is_own'] == 1;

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
      (_row['state'] == FiledState.hidden) == isHidden;
}
