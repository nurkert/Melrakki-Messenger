// SPDX-License-Identifier: AGPL-3.0-or-later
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
