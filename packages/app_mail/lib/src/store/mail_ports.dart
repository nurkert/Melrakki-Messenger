// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// The encrypted database files of the vault. This package knows no key.
abstract interface class MailDatabases {
  /// Opens the file [name], or makes it.
  Future<Database> open(String name);

  /// Opens the search index in the file [name], empty if it was damaged.
  Future<SearchIndex> openIndex(String name);

  /// Bytes that are free where the files lie. Null if nobody knows.
  int? freeSpace();

  /// Closes the file [name] and deletes it with its journals. Does nothing if
  /// there is none.
  Future<void> delete(String name);
}

/// The place in the vault for passwords and tokens. This package stores none
/// beside its mails.
abstract interface class MailSecrets {
  /// Nothing of the account stays. Also called again if the app ended meanwhile.
  Future<void> forget(String accountId);
}

/// Runs [work]. An error of the database names its statement and what it was
/// about to write, and the driver prints some of them. Neither gets out. A vault
/// that locks meanwhile answers with a [StateError].
Future<T> guarded<T>(Future<T> Function() work) => runZoned(() async {
  try {
    return await work();
  } on AccountException {
    rethrow;
  } on StateError {
    throw const AccountException(AccountFailure.wrongState);
  } on Exception {
    throw const AccountException(AccountFailure.unexpected);
  }
}, zoneSpecification: ZoneSpecification(print: (_, _, _, _) {}));
