// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/stored.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_box.dart';
import 'mail_passwords.dart';
import 'mail_steps.dart';
import 'mail_store.dart';

final _box = RegExp('^${MailStore.databaseName}_[0-9]+\$');
final _raw = RegExp('^${MailStore.databaseName}_[0-9]+_raw\$');

/// How much this version of the app knows of the database file [name]: a
/// statement that reads a number, and the highest one it can work with. Null if
/// it is none of those in which mail is kept.
Map<String, int>? mailSchema(String name) {
  final steps = switch (name) {
    MailStore.databaseName => MailSteps.accounts,
    MailPasswords.databaseName => MailPasswords.steps,
    _ when _box.hasMatch(name) => MailSteps.box,
    _ when _raw.hasMatch(name) => MailSteps.raw,
    _ => null,
  };
  return steps == null ? null : {'PRAGMA user_version': steps.length};
}

/// Has the file [name] take every step that is missing, as its first opening
/// would. Nothing here knows a server, so nothing connects.
Future<void> bringMailForward(String name, Database db) => switch (name) {
  mailMarked => takeSteps(db, MailSteps.accounts, isCopied: true),
  MailPasswords.databaseName => takeSteps(db, MailPasswords.steps),
  _ when _box.hasMatch(name) => MailBox.bringForward(db),
  _ when _raw.hasMatch(name) => takeSteps(db, MailSteps.raw),
  _ => throw ArgumentError('no mail is in it'),
};

/// The file that gets the [markOfCopy] for the others of [mailFamily]. Every
/// version looks at its number before it opens an account.
const mailMarked = MailStore.databaseName;

/// Of the files [all], those that have to fit to the ones that are [behind]: the
/// accounts, their passwords and what each of them holds. The bytes of the mails
/// are large and can be loaded again, so they are among them only if they are
/// behind themselves.
Set<String> mailFamily(Set<String> behind, Set<String> all) =>
    behind.any((name) => mailSchema(name) != null)
    ? {
        for (final name in all)
          if (mailSchema(name) != null &&
              (!_raw.hasMatch(name) || behind.contains(name)))
            name,
      }
    : const {};
