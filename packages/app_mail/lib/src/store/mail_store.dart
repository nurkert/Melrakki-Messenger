// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_box.dart';
import 'mail_limits.dart';
import 'mail_news.dart';
import 'mail_ports.dart';
import 'mail_rows.dart';
import 'mail_steps.dart';
import 'mail_values.dart';

/// The mail accounts of a vault. What is in one of them is behind [box].
///
/// Each account has database files of its own. So no query can mix two
/// accounts, and whatever an account has left anywhere in its files goes with
/// them when it is removed.
final class MailStore {
  MailStore._(
    this._databases,
    this._secrets,
    this._db,
    this._budget,
    this._oldest,
    this._now,
  );

  /// Bytes of mails that are kept for each account. They can be loaded again.
  static const standardBudget = 1000 * 1000 * 1000;

  /// On a device that is not to keep much.
  static const smallBudget = 200 * 1000 * 1000;

  /// The file that knows the accounts. The others are named after it.
  static const databaseName = 'mail';
  static String boxName(int number) => '${databaseName}_$number';
  static String rawName(int number) => '${boxName(number)}_raw';

  final MailDatabases _databases;
  final MailSecrets _secrets;
  final Database _db;
  final int _budget;
  final DateTime Function() _now;
  DateTime? _oldest;

  final _boxes = <String, Future<MailBox>>{};
  final _leaving = <String>{};
  final _removals = <String, Future<void>>{};
  Future<void> _tidying = Future.value();
  final _changes = StreamController<MailChange>.broadcast();
  var _isClosed = false;

  /// A workplace device names the [oldest] day of which it may keep mails, by a
  /// clock that it trusts. Older ones are gone before this completes. An account
  /// where that fails does not open, see [box], and does not keep the others from
  /// it.
  static Future<MailStore> open({
    required MailDatabases databases,
    required MailSecrets secrets,
    required DeviceProfile profile,
    DateTime? oldest,
    int? budget,
    DateTime Function() now = DateTime.now,
  }) => guarded(() async {
    final isWorkplace = profile is WorkplaceProfile;
    if (isWorkplace != (oldest != null)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final db = await databases.open(databaseName);
    await takeSteps(db, MailSteps.accounts);
    final store = MailStore._(
      databases,
      secrets,
      db,
      budget ?? (isWorkplace ? smallBudget : standardBudget),
      oldest,
      now,
    );
    await store._finishRemovals();
    if (isWorkplace) {
      for (final account in await store.accounts()) {
        try {
          await store.box(account.id);
        } on AccountException {
          // Whoever asks for it hears it, and it can be removed.
        }
      }
    }
    return store;
  });

  /// Everything that changes, in every account. See [MailChange].
  Stream<MailChange> get changes => _changes.stream;

  void _tell(MailChange change) {
    if (!_changes.isClosed) _changes.add(change);
  }

  Future<T> _run<T>(Future<T> Function() work) => guarded(() {
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    return work();
  });

  /// In the order in which they were added.
  Future<List<MailAccount>> accounts() => _run(
    () async => [
      for (final row in await _db.query(
        'accounts',
        where: 'is_leaving = 0',
        orderBy: 'number',
      ))
        accountIn(row),
    ],
  );

  /// Returns it with its ID.
  Future<MailAccount> addAccount(MailAccount account) => _run(() async {
    if (account.id.isNotEmpty) refuse();
    final row = await _db.transaction((t) async {
      final [count] = await t.rawQuery('SELECT count(*) AS n FROM accounts');
      if (count['n']! as int >= MailLimits.accounts) {
        refuse(RefusalReason.tooLong);
      }
      final number = await t.insert('accounts', rowOfAccount(account));
      final [row] = await t.query(
        'accounts',
        where: 'number = ?',
        whereArgs: [number],
      );
      return row;
    });
    final added = accountIn(row);
    _tell(MailChange(added.id, hasNewSettings: true));
    return added;
  });

  Future<void> saveAccount(MailAccount account) => _run(() async {
    final count = await _db.update(
      'accounts',
      rowOfAccount(account),
      where: 'id = ? AND is_leaving = 0',
      whereArgs: [account.id],
    );
    if (count == 0) refuse(RefusalReason.notFound);
    _tell(MailChange(account.id, hasNewSettings: true));
  });

  /// The mails of an account. Always the same object until the account is
  /// removed or the store closes.
  Future<MailBox> box(String accountId) => _run(() async {
    final rows = await _db.query(
      'accounts',
      columns: ['number'],
      where: 'id = ? AND is_leaving = 0',
      whereArgs: [accountId],
    );
    // One that is leaving is not opened, also if it was asked for before.
    if (rows.isEmpty || _leaving.contains(accountId)) {
      refuse(RefusalReason.notFound);
    }
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    final number = rows.single['number']! as int;
    return _boxes[accountId] ??= _open(accountId, number);
  });

  Future<MailBox> _open(String accountId, int number) async {
    try {
      return await MailBox.open(
        accountId: accountId,
        box: await _databases.open(boxName(number)),
        raw: await _databases.open(rawName(number)),
        budget: _budget,
        oldest: _oldest,
        tell: _tell,
        now: _now,
      );
    } on Object {
      unawaited(_boxes.remove(accountId));
      rethrow;
    }
  }

  /// Deletes an account with everything that is stored of it here: its secrets,
  /// its mails, also those that were not sent, and its settings. On the server
  /// nothing changes. It is gone for the user at once. If the app ends before
  /// all is deleted, the rest follows when the store opens again; if this fails,
  /// it can be called once more.
  Future<void> removeAccount(String accountId) => _run(
    () => _removals[accountId] ??= _removeAccount(accountId).whenComplete(() {
      unawaited(_removals.remove(accountId));
    }),
  );

  Future<void> _removeAccount(String accountId) async {
    _leaving.add(accountId);
    try {
      final count = await _db.rawUpdate(
        'UPDATE accounts SET is_leaving = 1 WHERE id = ?',
        [accountId],
      );
      if (count == 0) refuse(RefusalReason.notFound);
    } on Object {
      _leaving.remove(accountId);
      rethrow;
    }
    _tell(MailChange(accountId, hasNewSettings: true));
    try {
      await (await _boxes.remove(accountId))?.close();
    } on Object {
      // It could not be opened. It still goes.
    }
    await _finishRemoval(accountId);
  }

  Future<void> _finishRemovals() async {
    for (final row in await _db.query(
      'accounts',
      columns: ['id'],
      where: 'is_leaving = 1',
    )) {
      final id = row['id']! as String;
      _leaving.add(id);
      try {
        await guarded(() => _finishRemoval(id));
      } on AccountException {
        // It stays marked, and nobody sees it. The next start tries again.
      }
    }
    // The last removal was stopped while the file was written anew.
    final [mark] = await _db.rawQuery('PRAGMA application_id');
    if (mark.values.single != 0) await deleteForGood(_db, () async {});
  }

  /// Can be repeated from the beginning after every step. The row goes last,
  /// because without it nobody would know what is left.
  Future<void> _finishRemoval(String accountId) async {
    final [row] = await _db.query(
      'accounts',
      columns: ['number'],
      where: 'id = ?',
      whereArgs: [accountId],
    );
    final number = row['number']! as int;
    await _secrets.forget(accountId);
    await _databases.delete(rawName(number));
    await _databases.delete(boxName(number));
    // One after the other: the end of one would take away the mark of the next.
    final tidying = _tidying.then(
      (_) => deleteForGood(_db, () async {
        await _db.delete('accounts', where: 'id = ?', whereArgs: [accountId]);
      }, isSmall: true),
    );
    _tidying = tidying.onError((_, _) {});
    await tidying;
  }

  /// For a workplace device, when a day has passed while it is open. Goes
  /// through all accounts, also if it fails for one, and says so at the end.
  Future<void> dropOld(DateTime oldest) => _run(() async {
    if (_oldest == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    _oldest = oldest;
    AccountException? failure;
    for (final account in await accounts()) {
      final MailBox box;
      try {
        box = await this.box(account.id);
      } on AccountException {
        // It shows nothing, and drops them if it ever opens.
        continue;
      }
      try {
        await box.dropOld(oldest);
      } on AccountException catch (error) {
        failure = error;
      }
    }
    if (failure != null) throw failure;
  });

  /// Ends after the steps that are running. The databases are closed by the
  /// vault.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    for (final box in [..._boxes.values]) {
      try {
        await (await box).close();
      } on Object {
        // It was never open.
      }
    }
    await _changes.close();
  }
}
