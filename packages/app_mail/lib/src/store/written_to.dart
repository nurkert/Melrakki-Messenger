// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_mail_native/app_mail_native.dart' show Looks;
import 'package:sqflite_common/sqlite_api.dart';

import '../talks/filing_rules.dart';
import 'mail_checks.dart';
import 'mail_mirror.dart' show Changes;
import 'mail_rows.dart';
import 'mail_values.dart';

final _wordBorder = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

/// Names of offices, not of people: every other company has one of each, so they
/// say nothing about who is meant.
const _offices = {
  'info', 'service', 'support', 'team', 'office', 'admin', 'contact', 'help', //
  'news', 'newsletter', 'noreply', 'no reply', 'donotreply', 'do not reply',
  'sales', 'billing', 'orders', 'shop', 'customer service', 'notifications',
  'kontakt', 'hilfe', 'verwaltung', 'buchhaltung', 'rechnung', 'vertrieb',
  'bestellung', 'kundenservice', 'kundendienst', 'empfang', 'sekretariat',
};

/// How the name of a person looks, whatever stands between its words and in
/// which order they are: two ways, see [Looks]. Empty if [name] says too little.
List<String> looksOfName(String name) {
  final words = name.split(_wordBorder).where((word) => word.isNotEmpty);
  final text = words.join(' ');
  // Shorter ones are initials.
  if (text.replaceAll(' ', '').length < 3) return const [];
  if (_offices.contains(text.toLowerCase())) return const [];
  return [for (final look in _both(text)) (look.split(' ')..sort()).join(' ')];
}

/// How a domain looks to people. [unicode] is in the letters that they see.
String lookOfDomain(String unicode) => Looks.of(unicode).skeletons.first;

List<String> _both(String text) => switch (Looks.of(text).skeletons) {
  [final one] => [one, one],
  final two => two,
};

/// To whom the user has written. Only a mail that was sent from here, or that
/// lies in the folder for sent ones, counts: any other could only say that it is
/// from the user.
final class WrittenTo {
  const WrittenTo(this._t, this._changes, this._own);

  final Transaction _t;
  final Changes _changes;
  final Set<String> _own;

  /// Notes it for those of [mails] where that is news. Whose name or domain only
  /// seemed odd because the user did not know them is looked at again.
  Future<void> note(Iterable<int> mails) async {
    final rows = await _t.rawQuery(
      'SELECT m.id, m.from_address, m.to_people, m.cc_people FROM mails m '
      'WHERE m.id IN (SELECT value FROM json_each(?)) AND m.was_sent = 0 '
      'AND (EXISTS (SELECT 1 FROM places p JOIN folders f '
      'ON f.id = p.folder_id WHERE p.mail_id = m.id AND f.is_sent = 1) '
      'OR EXISTS (SELECT 1 FROM entries e WHERE e.mail_id = m.id '
      "AND e.kind = '${EntryKind.send}'))",
      [idList(mails)],
    );
    if (rows.isEmpty) return;
    final identities = Identities();
    final people = <String>{};
    final written = _t.batch();
    for (final row in rows) {
      // Whatever a rule of the server has put there from somebody else.
      final from = row['from_address'] as String?;
      if (from == null || !_own.contains(identities.of(from))) continue;
      final id = row['id']! as int;
      written.rawUpdate(
        'UPDATE mails SET was_sent = 1, check_due = NULL WHERE id = ?',
        [id],
      );
      for (final person in peopleIn(
        row['to_people'],
      ).followedBy(peopleIn(row['cc_people']))) {
        final identity = identities.of(person.address);
        if (identity == null || _own.contains(identity)) continue;
        people.add(identity);
        final looks = looksOfName(person.name);
        final domain = registrableOf(person.address);
        written.insert('written_to', {
          'mail_id': id,
          'person': identity,
          'name_look': looks.firstOrNull,
          'name_look2': looks.lastOrNull,
          'domain': domain?.ascii,
          'domain_look': domain == null ? null : lookOfDomain(domain.unicode),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    await written.commit(noResult: true);
    await _lookAgainAt(people);
  }

  Future<void> _lookAgainAt(Set<String> people) async {
    final rows = await _t.rawQuery(
      'SELECT m.id FROM conversations c JOIN filed f ON f.conversation_id = c.id '
      "JOIN mails m ON m.id = f.mail_id WHERE c.kind = 'person' "
      'AND c.key IN (SELECT value FROM json_each(?)) AND m.was_sent = 0 '
      "AND m.verdict = 'unverified' AND (m.verdict_reasons LIKE ? "
      'OR m.verdict_reasons LIKE ?) ORDER BY m.id DESC LIMIT 200',
      [
        jsonEncode([...people]),
        '%"${VerdictReason.knownName.name}"%',
        '%"${VerdictReason.lookalikeDomain.name}"%',
      ],
    );
    if (rows.isEmpty) return;
    await MailChecks.forgetIn(_t, _changes, [
      for (final row in rows) row['id']! as int,
    ]);
  }
}
