// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/stored.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// The steps of the three kinds of databases. New ones go to the end of a list,
/// and their numbers are given at the merge.
abstract final class MailSteps {
  /// The one file that knows which accounts there are.
  static const accounts = <SchemaStep>[
    _createAccounts,
    _createOwnAddresses,
    _createKnownServers,
    _createAnswered,
  ];

  /// A file for each account.
  static const box = <SchemaStep>[
    _createBox,
    _createConversations,
    _createChecks,
    _createHeadRules,
    _createUnsubscribed,
    _createLogos,
    _createKept,
    _createTalks,
    _createFilingRules,
    _createApart,
    _createLooked,
    _createOrders,
    _createWriting,
    _createMailbox,
    _createWords,
  ];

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

  /// The addresses that the user writes from, copied out of the files of the
  /// accounts: each account has to know those of the others.
  static Future<void> _createOwnAddresses(Transaction t) async {
    await t.execute(
      'CREATE TABLE own_addresses (account_id TEXT NOT NULL, '
      'address TEXT NOT NULL, PRIMARY KEY (account_id, address)) WITHOUT ROWID',
    );
    // With which addresses the mails of an account were filed. It stands here,
    // so that no file of an account has the addresses of another one. One that
    // is not certain was about to come or to go when something stopped it.
    await t.execute(
      'CREATE TABLE filed_with (account_id TEXT NOT NULL, '
      'address TEXT NOT NULL, is_certain INTEGER NOT NULL, '
      'PRIMARY KEY (account_id, address)) WITHOUT ROWID',
    );
  }

  /// What has worked for each domain. It outlives the accounts and names none.
  static Future<void> _createKnownServers(Transaction t) async {
    await t.execute('ALTER TABLE accounts ADD COLUMN out_user_name TEXT');
    await t.execute(
      'CREATE TABLE known_servers (number INTEGER PRIMARY KEY AUTOINCREMENT, '
      'domain TEXT NOT NULL UNIQUE, in_host TEXT NOT NULL, '
      'in_port INTEGER NOT NULL, in_security TEXT NOT NULL, in_user TEXT, '
      'out_host TEXT NOT NULL, out_port INTEGER NOT NULL, '
      'out_security TEXT NOT NULL, out_user TEXT)',
    );
  }

  /// What the user has said about servers that check senders, and whether there
  /// are verdicts from before the last change of whom he trusts.
  static Future<void> _createAnswered(Transaction t) async {
    await t.execute(
      'ALTER TABLE accounts ADD COLUMN answered_servers TEXT NOT NULL '
      "DEFAULT '[]'",
    );
    await t.execute(
      'ALTER TABLE accounts ADD COLUMN has_old_verdicts INTEGER NOT NULL '
      'DEFAULT 0',
    );
  }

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

  /// Conversations and their lanes. The first tables hold what cannot be worked
  /// out again: what the mails claim, the numbers of conversations and lanes, and
  /// what the user has named or joined. The others are derived and can be made
  /// anew at any time, see `Filing`.
  static Future<void> _createConversations(Transaction t) async {
    // Whether it is in spam, trash or drafts, and unread. For a mail that is in
    // no folder at the moment these say how it was before.
    await t.execute(
      'ALTER TABLE mails ADD COLUMN is_hidden INTEGER NOT NULL DEFAULT 0',
    );
    await t.execute(
      'ALTER TABLE mails ADD COLUMN is_unread INTEGER NOT NULL DEFAULT 0',
    );
    // Whether conversations leave out what is in it.
    await t.execute(
      'ALTER TABLE folders ADD COLUMN hides INTEGER NOT NULL DEFAULT 0',
    );
    // A mail without a row here was stored before this table.
    await t.execute(
      'CREATE TABLE links (mail_id INTEGER PRIMARY KEY REFERENCES mails (id), '
      'refs TEXT NOT NULL, list_id TEXT, list_name TEXT NOT NULL, '
      'answers_to TEXT NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE conversations (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'kind TEXT NOT NULL, key TEXT NOT NULL, domain TEXT, name TEXT, '
      'UNIQUE (kind, key))',
    );
    await t.execute(
      'CREATE INDEX conversations_by_domain ON conversations (domain) '
      'WHERE domain IS NOT NULL',
    );
    // The number of a lane in one conversation. It is with a mail of that lane,
    // so it finds it again wherever that goes. A lane with several has the
    // smallest.
    await t.execute(
      'CREATE TABLE topics (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'conversation_id INTEGER NOT NULL REFERENCES conversations (id), '
      'mail_id INTEGER NOT NULL REFERENCES mails (id), name TEXT)',
    );
    await t.execute(
      'CREATE INDEX topics_by_mail ON topics (mail_id, conversation_id)',
    );
    await t.execute(
      'CREATE INDEX topics_by_conversation ON topics (conversation_id)',
    );
    // The mails that had a number before the one that has it now, the first one
    // first. Each of them is hidden or somewhere else, and gets it back.
    await t.execute(
      'CREATE TABLE loans (id INTEGER PRIMARY KEY, '
      'topic_id INTEGER NOT NULL REFERENCES topics (id), '
      'mail_id INTEGER NOT NULL REFERENCES mails (id))',
    );
    await t.execute('CREATE INDEX loans_by_topic ON loans (topic_id)');
    await t.execute('CREATE INDEX loans_by_mail ON loans (mail_id)');
    // What the user has joined.
    await t.execute(
      'CREATE TABLE joined (topic_id INTEGER NOT NULL REFERENCES topics (id), '
      'other_id INTEGER NOT NULL REFERENCES topics (id), '
      'PRIMARY KEY (topic_id, other_id)) WITHOUT ROWID',
    );
    await t.execute('CREATE INDEX joined_by_other ON joined (other_id)');

    // Derived from here on.
    await t.execute(
      'CREATE TABLE filed (mail_id INTEGER PRIMARY KEY REFERENCES mails (id), '
      'conversation_id INTEGER NOT NULL REFERENCES conversations (id), '
      // Null while it is hidden.
      'lane_id INTEGER REFERENCES topics (id), state INTEGER NOT NULL, '
      'received_at INTEGER NOT NULL, is_unread INTEGER NOT NULL, '
      'is_own INTEGER NOT NULL)',
    );
    await t.execute(
      'CREATE INDEX filed_by_conversation '
      'ON filed (conversation_id, state, received_at, mail_id)',
    );
    await t.execute(
      'CREATE INDEX filed_by_lane '
      'ON filed (lane_id, state, received_at, mail_id)',
    );
    // Who wrote the newest one, to choose among several ways to write an address.
    await t.execute(
      'CREATE INDEX filed_by_author '
      'ON filed (conversation_id, is_own, received_at) WHERE state = 0',
    );
    // Every Message-ID by the mails that have or name it.
    await t.execute(
      'CREATE TABLE knots (ref TEXT NOT NULL, kind INTEGER NOT NULL, '
      'conversation_id INTEGER NOT NULL REFERENCES conversations (id), '
      'mail_id INTEGER NOT NULL REFERENCES mails (id), '
      'PRIMARY KEY (ref, kind, conversation_id, mail_id)) WITHOUT ROWID',
    );
    for (final (table, id) in [
      ('conversation_counts', 'conversation_id'),
      ('lane_counts', 'lane_id'),
    ]) {
      await _createCounts(t, table, id);
    }
    await t.execute(
      'CREATE INDEX conversation_counts_by_time '
      'ON conversation_counts (newest_at, conversation_id)',
    );
    await t.execute(
      'CREATE INDEX lane_counts_by_time '
      'ON lane_counts (conversation_id, newest_at, lane_id)',
    );
  }

  /// The numbers of each conversation, or each lane, and its newest mail. SQLite
  /// itself keeps them right with every row that comes, changes or goes.
  static Future<void> _createCounts(
    Transaction t,
    String table,
    String id,
  ) async {
    final isLane = id == 'lane_id';
    await t.execute(
      'CREATE TABLE $table ($id INTEGER PRIMARY KEY, '
      '${isLane ? 'conversation_id INTEGER NOT NULL, ' : ''}'
      'mails INTEGER NOT NULL, unread INTEGER NOT NULL, '
      'newest_at INTEGER NOT NULL, newest_id INTEGER NOT NULL)',
    );
    final add =
        'INSERT INTO $table VALUES (new.$id, '
        '${isLane ? 'new.conversation_id, ' : ''}'
        '1, new.is_unread, new.received_at, new.mail_id) '
        'ON CONFLICT ($id) DO UPDATE SET mails = mails + 1, '
        'unread = unread + excluded.unread, '
        'newest_id = CASE WHEN (excluded.newest_at, excluded.newest_id) > '
        '(newest_at, newest_id) THEN excluded.newest_id ELSE newest_id END, '
        'newest_at = max(newest_at, excluded.newest_at);';
    String newest(String column) =>
        '(SELECT $column FROM filed WHERE $id = old.$id AND state = 0 '
        'ORDER BY received_at DESC, mail_id DESC LIMIT 1)';
    final remove =
        'DELETE FROM $table WHERE $id = old.$id AND mails = 1; '
        'UPDATE $table SET mails = mails - 1, unread = unread - old.is_unread '
        'WHERE $id = old.$id; '
        'UPDATE $table SET newest_at = ${newest('received_at')}, '
        'newest_id = ${newest('mail_id')} '
        'WHERE $id = old.$id AND newest_id = old.mail_id;';
    await t.execute(
      'CREATE TRIGGER ${table}_added AFTER INSERT ON filed '
      'WHEN new.state = 0 BEGIN $add END',
    );
    await t.execute(
      'CREATE TRIGGER ${table}_removed AFTER DELETE ON filed '
      'WHEN old.state = 0 BEGIN $remove END',
    );
    final differs =
        '(old.$id IS NOT new.$id OR old.state <> new.state '
        'OR old.received_at <> new.received_at '
        'OR old.is_unread <> new.is_unread)';
    // Two of them, because one trigger cannot do its halves by conditions. The
    // new row is there already for both, so the order does not matter.
    await t.execute(
      'CREATE TRIGGER ${table}_left AFTER UPDATE ON filed '
      'WHEN old.state = 0 AND $differs BEGIN $remove END',
    );
    await t.execute(
      'CREATE TRIGGER ${table}_entered AFTER UPDATE ON filed '
      'WHEN new.state = 0 AND $differs BEGIN $add END',
    );
  }

  /// For the look at senders: why a verdict is as it is, which mails wait for
  /// one, and whom the user knows.
  static Future<void> _createChecks(Transaction t) async {
    for (final column in [
      'verdict_reasons TEXT',
      'verdict_covered TEXT',
      // From when on it can be looked at. Null if there is nothing to do.
      'check_due INTEGER DEFAULT 0',
      'was_sent INTEGER NOT NULL DEFAULT 0',
    ]) {
      await t.execute('ALTER TABLE mails ADD COLUMN $column');
    }
    await t.execute(
      'ALTER TABLE folders ADD COLUMN is_sent INTEGER NOT NULL DEFAULT 0',
    );
    await t.execute(
      'CREATE INDEX mails_to_check ON mails (check_due) '
      'WHERE check_due IS NOT NULL',
    );
    // The recipients of the mails of the user. Each goes with its mail.
    await t.execute(
      'CREATE TABLE written_to (mail_id INTEGER NOT NULL REFERENCES mails (id), '
      'person TEXT NOT NULL, name_look TEXT, name_look2 TEXT, domain TEXT, '
      'domain_look TEXT, PRIMARY KEY (mail_id, person)) WITHOUT ROWID',
    );
    for (final column in ['person', 'name_look', 'name_look2', 'domain_look']) {
      await t.execute(
        'CREATE INDEX written_to_by_$column ON written_to ($column)',
      );
    }
  }

  /// By which rules each header block was read, see `headRules`.
  static Future<void> _createHeadRules(Transaction t) => t.execute(
    'ALTER TABLE links ADD COLUMN read_with INTEGER NOT NULL DEFAULT 0',
  );

  /// From which lists the user has unsubscribed, and by which mail, if by one.
  /// That mail can be gone by now, and its number is never given again.
  static Future<void> _createUnsubscribed(Transaction t) => t.execute(
    'CREATE TABLE unsubscribed (sender TEXT NOT NULL, list TEXT NOT NULL, '
    'ended_at INTEGER NOT NULL, mail_id INTEGER, '
    'PRIMARY KEY (sender, list)) WITHOUT ROWID',
  );

  /// The logos of those who write, by the owner of a domain. Here and not in a
  /// file for all accounts, so that they go with the account.
  static Future<void> _createLogos(Transaction t) async {
    await t.execute(
      'CREATE TABLE logos (domain TEXT PRIMARY KEY, '
      // Null if there was none that is fit.
      'picture BLOB, loaded_at INTEGER, asked_at INTEGER NOT NULL, '
      'due_at INTEGER NOT NULL) WITHOUT ROWID',
    );
    await t.execute(
      'CREATE TABLE logo_talks (conversation_id INTEGER PRIMARY KEY, '
      'domain TEXT NOT NULL)',
    );
    await t.execute('CREATE INDEX logo_talks_by_domain ON logo_talks (domain)');
    // A logo goes with the last conversation that could show it, whatever
    // deletes that.
    await t.execute(
      'CREATE TRIGGER logo_talks_left AFTER DELETE ON conversations BEGIN '
      'DELETE FROM logo_talks WHERE conversation_id = old.id; END',
    );
    await t.execute(
      'CREATE TRIGGER logos_left AFTER DELETE ON logo_talks '
      'WHEN NOT EXISTS (SELECT 1 FROM logo_talks WHERE domain = old.domain) '
      'BEGIN DELETE FROM logos WHERE domain = old.domain; END',
    );
  }

  /// Where the user holds a conversation in the list, see `KeptTalks`.
  static Future<void> _createKept(Transaction t) => t.execute(
    'CREATE TABLE kept (conversation_id INTEGER PRIMARY KEY '
    'REFERENCES conversations (id), place TEXT NOT NULL, '
    'number INTEGER NOT NULL)',
  );

  /// Several addresses as one conversation, see `Together`.
  static Future<void> _createTalks(Transaction t) async {
    await t.execute(
      'ALTER TABLE links ADD COLUMN is_machine_made INTEGER NOT NULL DEFAULT 0',
    );
    // By which name its sender calls itself, and whether a person may have sent
    // it. Null until the mail is filed by these rules.
    await t.execute('ALTER TABLE filed ADD COLUMN caller TEXT');
    await t.execute('ALTER TABLE filed ADD COLUMN is_plain INTEGER');
    await t.execute(
      'CREATE INDEX filed_by_caller ON filed (conversation_id, caller) '
      'WHERE state = 0 AND is_own = 0',
    );
    await t.execute(
      'CREATE INDEX filed_plain ON filed (conversation_id) '
      'WHERE state = 0 AND is_own = 0 AND is_plain = 1',
    );
    await t.execute(
      'CREATE INDEX filed_before ON filed (mail_id) WHERE is_plain IS NULL',
    );
    for (final column in [
      // Chosen by the user.
      'side INTEGER',
      // Derived from here on. The last one is never null after a step.
      'bond TEXT',
      'caller TEXT',
      'together TEXT',
      'talk_id INTEGER',
    ]) {
      await t.execute('ALTER TABLE conversations ADD COLUMN $column');
    }
    await t.execute('UPDATE conversations SET talk_id = id');
    for (final column in ['bond', 'caller']) {
      await t.execute(
        'CREATE INDEX conversations_by_$column ON conversations ($column) '
        'WHERE $column IS NOT NULL',
      );
    }
    await t.execute(
      'CREATE INDEX conversations_by_talk ON conversations (talk_id)',
    );
    await t.execute(
      'CREATE INDEX conversations_together ON conversations (together, talk_id) '
      'WHERE together IS NOT NULL',
    );
    // What the user wants of all that have a bond: where they belong, or null
    // if each stands alone.
    await t.execute(
      'CREATE TABLE hands (bond TEXT PRIMARY KEY, side INTEGER) WITHOUT ROWID',
    );
    await t.execute('CREATE INDEX hands_by_side ON hands (side)');
    await t.execute(
      'CREATE TABLE talk_counts (talk_id INTEGER PRIMARY KEY, '
      'mails INTEGER NOT NULL, unread INTEGER NOT NULL, '
      'newest_at INTEGER NOT NULL, newest_id INTEGER NOT NULL)',
    );
    await t.execute(
      'INSERT INTO talk_counts SELECT conversation_id, mails, unread, '
      'newest_at, newest_id FROM conversation_counts',
    );
    await t.execute(
      'CREATE INDEX talk_counts_by_time ON talk_counts (newest_at, talk_id)',
    );
    // Whose mails have changed in this step. Empty after it.
    await t.execute(
      'CREATE TABLE unsettled (conversation_id INTEGER PRIMARY KEY)',
    );
    String note(String row) =>
        'INSERT INTO unsettled SELECT $row.conversation_id WHERE NOT EXISTS '
        '(SELECT 1 FROM unsettled WHERE conversation_id = $row.conversation_id);';
    await t.execute(
      'CREATE TRIGGER filed_added AFTER INSERT ON filed '
      'BEGIN ${note('new')} END',
    );
    await t.execute(
      'CREATE TRIGGER filed_removed AFTER DELETE ON filed '
      'BEGIN ${note('old')} END',
    );
    await t.execute(
      'CREATE TRIGGER filed_changed AFTER UPDATE ON filed WHEN '
      'old.conversation_id <> new.conversation_id OR old.state <> new.state '
      'OR old.received_at <> new.received_at '
      'OR old.is_unread <> new.is_unread OR old.is_own <> new.is_own '
      'OR old.caller IS NOT new.caller OR old.is_plain IS NOT new.is_plain '
      'BEGIN ${note('old')} ${note('new')} END',
    );
    // If it stood for others, one of those brings all of them along.
    await t.execute(
      'CREATE TRIGGER conversation_gone AFTER DELETE ON conversations BEGIN '
      'DELETE FROM talk_counts WHERE talk_id = old.id; '
      'INSERT OR IGNORE INTO unsettled SELECT id FROM conversations '
      'WHERE together = old.together ORDER BY id LIMIT 1; END',
    );
  }

  /// By which rules each mail was filed, see `Filing.rules`.
  static Future<void> _createFilingRules(Transaction t) async {
    await t.execute(
      'ALTER TABLE filed ADD COLUMN rules INTEGER NOT NULL DEFAULT 0',
    );
    await t.execute('DROP INDEX filed_before');
    await t.execute('CREATE INDEX filed_by_rules ON filed (rules, mail_id)');
    for (final index in ['filed_by_caller', 'filed_plain']) {
      await t.execute('DROP INDEX $index');
    }
  }

  /// By what the user does not want conversations to be taken for one.
  static Future<void> _createApart(Transaction t) async {
    await t.execute(
      'CREATE TABLE apart (likeness TEXT PRIMARY KEY) WITHOUT ROWID',
    );
    // Gives the numbers of what the user joins, none of them twice. Until now it
    // was that of a conversation in it.
    await t.execute(
      'CREATE TABLE sides (id INTEGER PRIMARY KEY AUTOINCREMENT)',
    );
    await t.execute(
      'INSERT INTO sides SELECT coalesce(max(id), 0) + 1 FROM conversations',
    );
    await t.execute('DELETE FROM sides');
    // One that was kept at the end before it was joined has taken all others
    // there with it. What the user kept since then has the number of the group.
    await t.execute(
      "DELETE FROM kept WHERE place = 'end' AND conversation_id IN "
      '(SELECT id FROM conversations WHERE talk_id <> id)',
    );
  }

  /// Whether a mail is known there only because somebody has looked into the
  /// folder. Conversations do not change by that.
  static Future<void> _createLooked(Transaction t) => t.execute(
    'ALTER TABLE places ADD COLUMN is_looked INTEGER NOT NULL DEFAULT 0',
  );

  /// What mails say about orders, and what the user wants of it. The cards are
  /// worked out from this each time, see `MailOrders`.
  static Future<void> _createOrders(Transaction t) async {
    // A mail without a row here was not looked at yet.
    await t.execute(
      'CREATE TABLE order_facts (mail_id INTEGER PRIMARY KEY '
      'REFERENCES mails (id), facts TEXT)',
    );
    await t.execute(
      'CREATE TABLE order_rules (domain TEXT PRIMARY KEY, '
      'reads_data INTEGER NOT NULL, words TEXT NOT NULL, pattern TEXT, '
      'is_on INTEGER NOT NULL) WITHOUT ROWID',
    );
    // By mail, so that no number of an order outlives its mails.
    await t.execute(
      'CREATE TABLE order_hands (mail_id INTEGER NOT NULL '
      'REFERENCES mails (id), domain TEXT NOT NULL, number TEXT NOT NULL, '
      'hand TEXT NOT NULL, PRIMARY KEY (mail_id, domain, number)) '
      'WITHOUT ROWID',
    );
    await t.execute(
      'CREATE TABLE order_declined (domain TEXT PRIMARY KEY) WITHOUT ROWID',
    );
  }

  /// What belongs to writing a mail and stands nowhere in it.
  static Future<void> _createWriting(Transaction t) async {
    for (final (table, column) in const [
      // Who got a blind copy of a mail that was written here. Nobody else has it
      // any more once the mail is out.
      ('mails', 'blind_people TEXT'),
      // Another mail that gets marks once this one is out, such as the one that
      // it passes on. It can go meanwhile, so nothing ties them.
      ('entries', 'about_mail INTEGER'),
      ('entries', 'about_flags INTEGER'),
      // Nothing is written from it any more, but mails were: they stay those of
      // the user.
      ('identities', 'is_retired INTEGER NOT NULL DEFAULT 0'),
    ]) {
      await t.execute('ALTER TABLE $table ADD COLUMN $column');
    }
  }

  /// At which mailbox the numbers of the server hold, and how what waits for it
  /// finds its mails.
  static Future<void> _createMailbox(Transaction t) async {
    for (final (table, column) in const [
      // Null until the account was opened once with this step.
      ('owner', 'mailbox TEXT'),
      // Of a move: how many copies in the folder it takes. Null for all.
      ('entries', 'most INTEGER'),
      // It was begun at another mailbox, so only the mail itself counts.
      ('entries', 'by_content INTEGER NOT NULL DEFAULT 0'),
    ]) {
      await t.execute('ALTER TABLE $table ADD COLUMN $column');
    }
  }

  /// The own words of each mail, and what the index of the search has to look at
  /// again, see `MailWords`.
  static Future<void> _createWords(Transaction t) async {
    // Apart from the rows that a list reads, as the header blocks are.
    await t.execute(
      'CREATE TABLE words (mail_id INTEGER PRIMARY KEY REFERENCES mails (id), '
      'text TEXT NOT NULL)',
    );
    // For which index the notes are: another one knows nothing yet. And when both
    // files were written anew for the last time.
    await t.execute(
      'CREATE TABLE search_index (id TEXT NOT NULL, rewritten_at INTEGER)',
    );
    // A mail that changes again gets a new number, so that whoever has looked at
    // it meanwhile takes away the old one only.
    await t.execute(
      'CREATE TABLE search_due (number INTEGER PRIMARY KEY AUTOINCREMENT, '
      'mail_id INTEGER NOT NULL)',
    );
    await t.execute('CREATE INDEX search_due_by_mail ON search_due (mail_id)');
    String note(String mail) =>
        'DELETE FROM search_due WHERE mail_id = $mail; '
        'INSERT INTO search_due (mail_id) VALUES ($mail);';
    for (final (name, event, mail) in [
      ('search_mail_added', 'INSERT ON mails', 'new.id'),
      ('search_mail_removed', 'DELETE ON mails', 'old.id'),
      (
        // The preview is written whenever the words of a mail were read.
        'search_mail_said',
        'UPDATE OF subject, from_address, from_name, preview ON mails',
        'new.id',
      ),
      ('search_mail_filed', 'INSERT ON filed', 'new.mail_id'),
      (
        'search_mail_moved',
        'UPDATE OF conversation_id ON filed '
            'WHEN old.conversation_id <> new.conversation_id',
        'new.mail_id',
      ),
    ]) {
      await t.execute(
        'CREATE TRIGGER $name AFTER $event BEGIN ${note(mail)} END',
      );
    }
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
