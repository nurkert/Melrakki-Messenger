// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/stored.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// The steps of the three kinds of databases. New ones go to the end of a list,
/// and their numbers are given at the merge.
abstract final class MailSteps {
  /// The one file that knows which accounts there are.
  static const accounts = <SchemaStep>[_createAccounts];

  /// A file for each account.
  static const box = <SchemaStep>[_createBox];

  /// The bytes of its mails, in a file of their own.
  static const raw = <SchemaStep>[_createRaw];

  static const _randomId =
      'TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16))))';

  static Future<void> _createAccounts(Transaction t) => t.execute(
    // The number names the files of the account. AUTOINCREMENT never gives one
    // a second time.
    'CREATE TABLE accounts (number INTEGER PRIMARY KEY AUTOINCREMENT, '
    'id TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16)))), '
    'address TEXT NOT NULL, name TEXT NOT NULL, user_name TEXT NOT NULL, '
    'in_host TEXT NOT NULL, in_port INTEGER NOT NULL, '
    'in_security TEXT NOT NULL, out_host TEXT NOT NULL, '
    'out_port INTEGER NOT NULL, out_security TEXT NOT NULL, '
    'sign_in TEXT NOT NULL, sent_copy TEXT NOT NULL, '
    'trusted_servers TEXT NOT NULL, checks_senders INTEGER NOT NULL, '
    'is_leaving INTEGER NOT NULL DEFAULT 0)',
  );

  static Future<void> _createBox(Transaction t) async {
    // Whose file this is. Another account never opens it.
    await t.execute('CREATE TABLE owner (account_id TEXT NOT NULL)');
    await t.execute(
      'CREATE TABLE identities (id $_randomId, address TEXT NOT NULL, '
      'name TEXT NOT NULL, reply_to TEXT, signature TEXT NOT NULL, '
      'is_default INTEGER NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE folders (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'path TEXT NOT NULL UNIQUE, delimiter TEXT, role TEXT, '
      'chosen_role TEXT UNIQUE, server_id TEXT, can_open INTEGER NOT NULL, '
      'uid_validity INTEGER, uid_next INTEGER, mod_seq INTEGER, '
      'UNIQUE (id, uid_validity))',
    );
    // The number of a mail is never given again: its bytes lie in another file.
    await t.execute(
      'CREATE TABLE mails (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'received_at INTEGER NOT NULL, written_at INTEGER, '
      'size INTEGER NOT NULL, message_id TEXT, provider_id TEXT, '
      'from_address TEXT, from_name TEXT, to_people TEXT NOT NULL, '
      'cc_people TEXT NOT NULL, people_count INTEGER NOT NULL, '
      'subject TEXT NOT NULL, preview TEXT, attachments INTEGER, '
      'verdict TEXT, verdict_basis TEXT, verdict_domain TEXT, '
      'verdict_at INTEGER, verdict_asked_for INTEGER, '
      // Since when it is in no folder.
      'lost_at INTEGER)',
    );
    await t.execute(
      'CREATE INDEX mails_alike ON mails (size, message_id, received_at)',
    );
    await t.execute(
      'CREATE INDEX mails_by_provider ON mails (provider_id, size) '
      'WHERE provider_id IS NOT NULL',
    );
    await t.execute(
      'CREATE INDEX mails_lost ON mails (lost_at) WHERE lost_at IS NOT NULL',
    );
    // Apart from the rows that a list reads, because they are much longer.
    await t.execute(
      'CREATE TABLE heads (mail_id INTEGER PRIMARY KEY REFERENCES mails (id), '
      'size INTEGER NOT NULL, bytes BLOB NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE parts (mail_id INTEGER NOT NULL REFERENCES mails (id), '
      'position INTEGER NOT NULL, path TEXT NOT NULL, type TEXT NOT NULL, '
      'name TEXT NOT NULL, size INTEGER NOT NULL, content_id TEXT, '
      'is_inline INTEGER NOT NULL, PRIMARY KEY (mail_id, position)) '
      'WITHOUT ROWID',
    );
    // SQLite itself refuses a place that counts under another UIDVALIDITY than
    // its folder.
    await t.execute(
      'CREATE TABLE places (folder_id INTEGER NOT NULL, '
      'uid_validity INTEGER NOT NULL, uid INTEGER NOT NULL, '
      'mail_id INTEGER NOT NULL REFERENCES mails (id), '
      // As in the mail, so that a list needs one index only.
      'received_at INTEGER NOT NULL, '
      'flags INTEGER NOT NULL, shown_flags INTEGER NOT NULL, '
      'is_leaving INTEGER NOT NULL, PRIMARY KEY (folder_id, uid), '
      'FOREIGN KEY (folder_id, uid_validity) '
      'REFERENCES folders (id, uid_validity)) WITHOUT ROWID',
    );
    await t.execute(
      'CREATE INDEX places_by_time ON places '
      '(folder_id, received_at, mail_id) WHERE is_leaving = 0',
    );
    await t.execute(
      'CREATE INDEX places_counted ON places '
      '(folder_id, mail_id, shown_flags) WHERE is_leaving = 0',
    );
    await t.execute('CREATE INDEX places_by_mail ON places (mail_id)');
    await t.execute(
      'CREATE TABLE entries (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'mail_id INTEGER NOT NULL REFERENCES mails (id), kind TEXT NOT NULL, '
      'state TEXT NOT NULL, due_at INTEGER NOT NULL, tries INTEGER NOT NULL, '
      'problem TEXT, from_folder INTEGER REFERENCES folders (id), '
      'to_folder INTEGER REFERENCES folders (id), '
      'add_flags INTEGER NOT NULL, remove_flags INTEGER NOT NULL, '
      'sender TEXT, recipients TEXT, places TEXT)',
    );
    await t.execute('CREATE INDEX entries_by_mail ON entries (mail_id, id)');
  }

  static Future<void> _createRaw(Transaction t) async {
    await t.execute('CREATE TABLE owner (account_id TEXT NOT NULL)');
    await t.execute(
      'CREATE TABLE files (id INTEGER PRIMARY KEY, mail_id INTEGER NOT NULL, '
      // Empty for the whole mail.
      'part TEXT NOT NULL, size INTEGER NOT NULL, used_at INTEGER NOT NULL, '
      'UNIQUE (mail_id, part))',
    );
    await t.execute('CREATE INDEX files_by_use ON files (used_at)');
    await t.execute(
      'CREATE TABLE pieces (file_id INTEGER NOT NULL, '
      'position INTEGER NOT NULL, data BLOB NOT NULL, '
      'UNIQUE (file_id, position))',
    );
    // Files of which not all pieces are here, or only pieces are left. It also
    // gives out the numbers, none of them twice.
    await t.execute(
      'CREATE TABLE unfinished (id INTEGER PRIMARY KEY AUTOINCREMENT)',
    );
  }
}
