// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../content/head_reader.dart' show personOf;
import '../content/mail_head.dart' show MailDomain;
import '../talks/filing_rules.dart';
import '../talks/hidden_senders.dart' show hiddenSender, isHiddenAddress;
import 'mail_limits.dart';
import 'mail_mirror.dart';
import 'mail_rows.dart';
import 'mail_values.dart';
import 'written_to.dart';

/// What is known of a mail before its sender is looked at.
typedef MailToCheck = ({
  StoredMail mail,

  /// Its name server must not learn that it came.
  bool isSpam,

  /// Only in spam, trash or drafts.
  bool isHidden,

  /// There was no look yet, or one that something was missing for.
  bool isOpen,
});

/// What the store knows about senders: which mails wait for a look, and to whom
/// the user has written.
final class MailChecks {
  /// Only for `MailBox`.
  @internal
  const MailChecks(this._read, this._write, this._own);

  final Future<T> Function<T>(Future<T> Function(Database db) work) _read;
  final Future<T> Function<T>(
    Future<T> Function(Transaction t, Changes changes) work,
  )
  _write;
  final Set<String> Function() _own;

  /// The mails that can be looked at now. Those that say they are from the user
  /// come first: until then they stand on the user's side of a conversation.
  /// Then the newest.
  ///
  /// Without what counts as spam, and without [except]: a mail for which nothing
  /// can be done stays due, and must not keep others from their turn.
  Future<List<int>> due(
    DateTime now, {
    int limit = 50,
    Iterable<int> except = const [],
  }) => _read(
    (db) async => [
      for (final row in await db.rawQuery(
        'SELECT m.id FROM mails m LEFT JOIN filed f ON f.mail_id = m.id '
        'WHERE m.check_due <= ? AND m.is_hidden = 0 AND m.was_sent = 0 '
        'AND m.id NOT IN (SELECT value FROM json_each(?)) '
        'AND NOT EXISTS (SELECT 1 FROM places p WHERE p.mail_id = m.id '
        'AND p.shown_flags & ? <> 0) '
        'ORDER BY coalesce(f.is_own, 0) = 0, m.received_at DESC, m.id DESC '
        'LIMIT ?',
        [
          millisOf(now),
          idList(except),
          MailFlags(const [MailFlag.junk]).bits,
          limit.clamp(1, MailLimits.page),
        ],
      ))
        row['id']! as int,
    ],
  );

  /// Null if it is gone.
  Future<MailToCheck?> toCheck(int mailId) => _read((db) async {
    final rows = await db.query('mails', where: 'id = ?', whereArgs: [mailId]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final roles = rolesIn(await db.query('folders', orderBy: 'path'));
    // Also where the user has just put it.
    final places = await db.rawQuery(
      'SELECT folder_id AS folder, shown_flags AS flags FROM places '
      'WHERE mail_id = ?1 UNION ALL SELECT to_folder, 0 FROM entries '
      "WHERE mail_id = ?1 AND kind = '${EntryKind.move}' AND state <> 'failed'",
      [mailId],
    );
    return (
      mail: mailIn(row),
      isSpam: places.any(
        (place) =>
            roles[place['folder']] == FolderRole.junk ||
            MailFlags.fromBits(place['flags']! as int).has(MailFlag.junk),
      ),
      isHidden: row['is_hidden'] == 1,
      isOpen: row['verdict'] == null || row['check_due'] != null,
    );
  });

  /// Nothing is done with the mail by itself until the user opens it, or
  /// something new is known of it.
  Future<void> rest(int mailId) => _setDue(mailId, null);

  /// The rest of the mail is here now, so it can be looked at again.
  Future<void> lookAgain(int mailId) => _setDue(mailId, 0);

  /// Only as long as there is no verdict. Nobody has to hear of it.
  Future<void> _setDue(int mailId, int? due) async {
    const where =
        'id = ? AND verdict IS NULL AND was_sent = 0 AND check_due IS NOT ?';
    final isNews = await _read(
      (db) async => (await db.query(
        'mails',
        columns: ['id'],
        where: where,
        whereArgs: [mailId, due],
      )).isNotEmpty,
    );
    if (!isNews) return;
    await _write(
      (t, _) => t.update(
        'mails',
        {'check_due': due},
        where: where,
        whereArgs: [mailId, due],
      ),
    );
  }

  /// All that rests on the word of a server, and all that is not confirmed, is
  /// looked at again. To be called when the trusted servers of the account have
  /// changed. Whoever is stopped goes on by calling it again.
  Future<void> forgetVerdicts() async {
    while (true) {
      final count = await _write((t, changes) async {
        final rows = await t.rawQuery(
          'SELECT id FROM mails WHERE verdict IS NOT NULL AND was_sent = 0 '
          "AND NOT (verdict = 'verified' AND verdict_basis = 'ownCheck') "
          'LIMIT 200',
        );
        final ids = [for (final row in rows) row['id']! as int];
        await forgetIn(t, changes, ids);
        return ids.length;
      });
      if (count == 0) return;
    }
  }

  /// The newest mails that rest without a verdict are looked at again: now there
  /// is a word that says something about them without asking anybody.
  Future<void> wakeResting({int most = 2000}) => _write(
    (t, _) => t.rawUpdate(
      'UPDATE mails SET check_due = 0 WHERE id IN (SELECT id FROM mails '
      'WHERE verdict IS NULL AND check_due IS NULL AND was_sent = 0 '
      'AND is_hidden = 0 ORDER BY received_at DESC, id DESC LIMIT ?)',
      [most],
    ),
  );

  /// The same as [forgetVerdicts] for [ids] within a step.
  static Future<void> forgetIn(
    Transaction t,
    Changes changes,
    List<int> ids,
  ) async {
    await t.rawUpdate(
      'UPDATE mails SET verdict = NULL, verdict_basis = NULL, '
      'verdict_domain = NULL, verdict_reasons = NULL, '
      'verdict_covered = NULL, verdict_at = NULL, verdict_asked_for = NULL, '
      'check_due = 0 WHERE id IN (SELECT value FROM json_each(?))',
      [idList(ids)],
    );
    changes.mails.addAll(ids);
    for (final row in await t.rawQuery(
      'SELECT DISTINCT folder_id FROM places '
      'WHERE mail_id IN (SELECT value FROM json_each(?))',
      [idList(ids)],
    )) {
      changes.folders.add(row['folder_id']! as int);
    }
  }

  /// Whether [address] is one of the user, in any account.
  bool isOfUser(String address) => _own().contains(Identities().of(address));

  /// Whether the user has written to [address].
  Future<bool> hasWrittenTo(String address) => _read((db) async {
    final person = Identities().of(address);
    return person != null && await _knows(db, person);
  });

  /// To whom the newest mails from others went that stand in a conversation, each
  /// address once, where the sender says that it is one of "Hide My Email".
  Future<List<String>> hiddenRecipients({int among = 2000}) => _read((
    db,
  ) async {
    final identities = Identities();
    final found = <String, String>{};
    for (final row in await db.rawQuery(
      'SELECT m.from_address, m.to_people, m.cc_people FROM mails m '
      'JOIN filed f ON f.mail_id = m.id '
      'WHERE f.state = 0 AND f.is_own = 0 '
      // Ours to narrow it down only; the names are looked at below.
      "AND (m.to_people LIKE '%hide my email%' "
      "OR m.cc_people LIKE '%hide my email%') "
      'ORDER BY m.received_at DESC, m.id DESC LIMIT ?',
      [among],
    )) {
      // Apple also hides the sender of whatever it passes on.
      if (hiddenSender(row['from_address'] as String? ?? '') == null) continue;
      for (final text in [row['to_people'], row['cc_people']]) {
        for (final person in peopleIn(text)) {
          if (!isHiddenAddress(person.address, person.name)) continue;
          if (identities.of(person.address) case final one?
              when !_own().contains(one)) {
            found[one] ??= person.address;
          }
        }
      }
    }
    return [...found.values];
  });

  /// The newest mails in spam that nobody has read and that came after [since],
  /// from an address to which the user has written or that is one of [people].
  Future<List<StoredMail>> knownInSpam(
    DateTime since, {
    Set<String> people = const {},
  }) => _read((db) async {
    final identities = Identities();
    final known = {for (final one in people) ?identities.of(one)};
    final junk = rolesIn(await db.query('folders', orderBy: 'path')).entries
        .where((entry) => entry.value == FolderRole.junk)
        .firstOrNull
        ?.key;
    if (junk == null) return const [];
    final rows = await db.rawQuery(
      'SELECT * FROM mails WHERE id IN (SELECT mail_id FROM places '
      'WHERE folder_id = ? AND is_leaving = 0 AND received_at > ? '
      'AND shown_flags & ${MailFlags.seen.bits} = 0 '
      'ORDER BY received_at DESC LIMIT 200) AND from_address IS NOT NULL '
      'ORDER BY received_at DESC, id DESC',
      [junk, millisOf(since)],
    );
    final found = <StoredMail>[];
    for (final row in rows) {
      final person = identities.of(row['from_address']! as String);
      if (person == null || _own().contains(person)) continue;
      if (known.contains(person) || await _knows(db, person)) {
        found.add(mailIn(row));
      }
    }
    return found;
  });

  /// The domains of everybody to whom the user has written, and the user's own.
  Future<Set<String>> knownDomains() => _read(
    (db) async => {
      for (final own in _own()) ?registrableOf(own)?.ascii,
      for (final row in await db.rawQuery(
        'SELECT DISTINCT domain FROM written_to WHERE domain IS NOT NULL '
        'LIMIT 1000',
      ))
        row['domain']! as String,
    },
  );

  static Future<bool> _knows(Database db, String person) async =>
      (await db.query(
        'written_to',
        columns: ['person'],
        where: 'person = ?',
        whereArgs: [person],
        limit: 1,
      )).isNotEmpty;

  /// What speaks against the name and the domain of [from], by those to whom the
  /// user has written and by the user's own. [ownNames] are more names of the
  /// user than those of the identities.
  Future<Set<VerdictReason>> oddNames(
    MailAddress from, {
    Iterable<String> ownNames = const [],
  }) => _read((db) async {
    final person = Identities().of(from.address);
    final domain = registrableOf(from.address);
    if (person == null || domain == null) return const {};
    final own = _own();
    if (own.contains(person)) return const {};
    // The user has written there: whoever it is, it is the one who is meant.
    if (await _knows(db, person)) return const {};
    final reasons = <VerdictReason>{};
    final ownDomains = [for (final one in own) ?registrableOf(one)];

    if (looksOfName(from.name) case final looks when looks.isNotEmpty) {
      final namesakes = await db.rawQuery(
        'SELECT DISTINCT domain FROM written_to '
        'WHERE name_look = ? OR name_look2 = ?',
        [looks.first, looks.last],
      );
      final namesOfUser = [
        ...ownNames,
        for (final row in await db.query('identities', columns: ['name']))
          row['name']! as String,
      ].map(looksOfName);
      bool isElsewhere(Object? other) =>
          other != domain.ascii || isPersonalDomain(domain.ascii);
      final isOfUser =
          namesOfUser.any(
            (own) =>
                own.isNotEmpty &&
                (own.first == looks.first || own.last == looks.last),
          ) &&
          (ownDomains.isEmpty ||
              ownDomains.every((one) => isElsewhere(one.ascii)));
      // Another address at the same company is no surprise.
      if (isOfUser ||
          namesakes.isNotEmpty &&
              namesakes.every((row) => isElsewhere(row['domain']))) {
        reasons.add(VerdictReason.knownName);
      }
    }

    final look = lookOfDomain(domain.unicode);
    final alike = await db.query(
      'written_to',
      columns: ['domain'],
      distinct: true,
      where: 'domain_look = ?',
      whereArgs: [look],
      limit: 10,
    );
    final known = await _isKnownDomain(db, domain.ascii, ownDomains);
    if (!known &&
        (alike.isNotEmpty ||
            ownDomains.any((one) => lookOfDomain(one.unicode) == look) ||
            await _beginsLikeKnown(db, from.address, ownDomains))) {
      reasons.add(VerdictReason.lookalikeDomain);
    }
    return reasons;
  });

  static Future<bool> _isKnownDomain(
    Database db,
    String domain,
    List<({String ascii, String unicode})> own,
  ) async =>
      own.any((one) => one.ascii == domain) ||
      (await db.query(
        'written_to',
        columns: ['domain'],
        where: 'domain_look = ? AND domain = ?',
        whereArgs: [
          lookOfDomain(MailDomain.of(domain).unicode ?? domain),
          domain,
        ],
        limit: 1,
      )).isNotEmpty;

  /// Whether the beginning of a longer domain is one that the user knows, as in
  /// `example.org.mail.example.net`: only its end says whose it is.
  static Future<bool> _beginsLikeKnown(
    Database db,
    String address,
    List<({String ascii, String unicode})> own,
  ) async {
    final domain = personOf('', address).domain;
    final labels = (domain.unicode ?? domain.ascii ?? '').split('.');
    final ownLooks = {for (final one in own) lookOfDomain(one.unicode)};
    for (var start = 0; start < labels.length; start++) {
      // What belongs to somebody has two to four parts.
      for (var end = start + 2; end <= start + 4; end++) {
        if (end >= labels.length) break;
        final look = lookOfDomain(labels.sublist(start, end).join('.'));
        if (ownLooks.contains(look)) return true;
        final found = await db.query(
          'written_to',
          columns: ['person'],
          where: 'domain_look = ?',
          whereArgs: [look],
          limit: 1,
        );
        if (found.isNotEmpty) return true;
      }
      // Longer ones exist only to cost time.
      if (start == 8) break;
    }
    return false;
  }

  /// Header blocks of the newest mails that others have sent, to learn how the
  /// server of the account marks them.
  Future<List<Uint8List>> newestHeads({int limit = 200}) => _read(
    (db) async => [
      for (final row in await db.rawQuery(
        'SELECT h.bytes FROM mails m JOIN heads h ON h.mail_id = m.id '
        // What the user has sent from elsewhere has passed no such server.
        'WHERE m.id IN (SELECT m.id FROM mails m '
        'LEFT JOIN filed f ON f.mail_id = m.id WHERE m.is_hidden = 0 '
        'AND m.was_sent = 0 AND coalesce(f.is_own, 0) = 0 '
        'ORDER BY m.received_at DESC, m.id DESC LIMIT ?)',
        [limit.clamp(1, MailLimits.page)],
      ))
        row['bytes']! as Uint8List,
    ],
  );
}
