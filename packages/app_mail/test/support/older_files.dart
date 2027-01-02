// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

/// Takes back what the steps behind [version] have made in the file of an
/// account, so that it is as an app of that time has left it. Not before 3.
Future<void> asOfVersion(Database db, int version) async {
  assert(version >= 3, 'the steps before that are not taken back here');
  if (version < 15) {
    for (final name in ['added', 'removed', 'said', 'filed', 'moved']) {
      await db.execute('DROP TRIGGER search_mail_$name');
    }
    for (final table in ['words', 'search_index', 'search_due']) {
      await db.execute('DROP TABLE $table');
    }
  }
  if (version < 14) {
    for (final (table, column) in [
      ('owner', 'mailbox'), ('entries', 'most'), ('entries', 'by_content'), //
    ]) {
      await db.execute('ALTER TABLE $table DROP COLUMN $column');
    }
  }
  if (version < 13) {
    for (final (table, column) in [
      ('mails', 'blind_people'),
      ('entries', 'about_mail'),
      ('entries', 'about_flags'),
      ('identities', 'is_retired'),
    ]) {
      await db.execute('ALTER TABLE $table DROP COLUMN $column');
    }
  }
  if (version < 12) {
    for (final table in [
      'order_facts', 'order_rules', 'order_hands', 'order_declined', //
    ]) {
      await db.execute('DROP TABLE $table');
    }
  }
  if (version < 11) {
    await db.execute('ALTER TABLE places DROP COLUMN is_looked');
  }
  if (version < 10) {
    await db.execute('DROP TABLE apart');
    await db.execute('DROP TABLE sides');
  }
  if (version < 9) {
    await db.execute('DROP INDEX filed_by_rules');
    await db.execute('ALTER TABLE filed DROP COLUMN rules');
    for (final index in [
      'filed_before ON filed (mail_id) WHERE is_plain IS NULL',
      'filed_by_caller ON filed (conversation_id, caller) '
          'WHERE state = 0 AND is_own = 0',
      'filed_plain ON filed (conversation_id) '
          'WHERE state = 0 AND is_own = 0 AND is_plain = 1',
    ]) {
      await db.execute('CREATE INDEX $index');
    }
  }
  if (version < 8) {
    for (final trigger in [
      'filed_added', 'filed_removed', 'filed_changed', 'conversation_gone', //
    ]) {
      await db.execute('DROP TRIGGER $trigger');
    }
    for (final index in [
      'filed_by_caller', 'filed_plain', 'filed_before', //
      'conversations_by_bond', 'conversations_by_caller',
      'conversations_by_talk', 'conversations_together',
    ]) {
      await db.execute('DROP INDEX $index');
    }
    for (final table in ['hands', 'talk_counts', 'unsettled']) {
      await db.execute('DROP TABLE $table');
    }
    for (final (table, column) in [
      ('links', 'is_machine_made'),
      ('filed', 'caller'),
      ('filed', 'is_plain'),
      ('conversations', 'side'),
      ('conversations', 'bond'),
      ('conversations', 'caller'),
      ('conversations', 'together'),
      ('conversations', 'talk_id'),
    ]) {
      await db.execute('ALTER TABLE $table DROP COLUMN $column');
    }
  }
  if (version < 7) await db.execute('DROP TABLE kept');
  if (version < 6) {
    for (final trigger in ['logo_talks_left', 'logos_left']) {
      await db.execute('DROP TRIGGER $trigger');
    }
    for (final table in ['logo_talks', 'logos']) {
      await db.execute('DROP TABLE $table');
    }
  }
  if (version < 5) await db.execute('DROP TABLE unsubscribed');
  if (version < 4) await db.execute('ALTER TABLE links DROP COLUMN read_with');
  await db.execute('PRAGMA user_version = $version');
}
