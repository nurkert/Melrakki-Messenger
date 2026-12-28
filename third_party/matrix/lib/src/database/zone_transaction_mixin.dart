// SPDX-FileCopyrightText: 2019-Present Famedly GmbH
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

// we want transactions to lock, however NOT if transactoins are run inside of each other.
// to be able to do this, we use dart zones (https://dart.dev/articles/archive/zones).
// _transactionZones holds a set of all zones which are currently running a transaction.
// _transactionLock holds the lock.
mixin ZoneTransactionMixin {
  Completer<void>? _transactionLock;
  final _transactionZones = <Zone>{};

  /// Transactions inside of the running one that have not ended yet.
  final _innerTransactions = <Future<void>>{};

  /// [commit] stores what [action] has gathered. A transaction that work left
  /// behind by [action] begins from then on is one of its own, with its own turn.
  /// [rollback] follows if either of them fails.
  Future<void> zoneTransaction(
    Future<void> Function() action, {
    Future<void> Function()? commit,
    void Function()? rollback,
  }) async {
    // first we try to determine if we are inside of a transaction currently
    var isInTransaction = false;
    Zone? zone = Zone.current;
    // for that we keep on iterating to the parent zone until there is either no zone anymore
    // or we have found a zone inside of _transactionZones.
    while (zone != null) {
      if (_transactionZones.contains(zone)) {
        isInTransaction = true;
        break;
      }
      zone = zone.parent;
    }
    // if we are inside a transaction....just run the action
    if (isInTransaction) {
      final inner = action();
      _innerTransactions.add(inner);
      try {
        return await inner;
      } finally {
        _innerTransactions.remove(inner);
      }
    }
    // if we are *not* in a transaction, time to wait for the lock!
    while (_transactionLock != null) {
      await _transactionLock!.future;
    }
    // claim the lock
    final lock = Completer<void>();
    _transactionLock = lock;
    try {
      // run the action inside of a new zone
      await runZoned(() async {
        try {
          // don't forget to add the new zone to _transactionZones!
          _transactionZones.add(Zone.current);

          await action();
          return;
        } finally {
          // Also those that [action] has not waited for: their writes would
          // otherwise go out one by one, or into the transaction of others.
          while (_innerTransactions.isNotEmpty) {
            final inner = _innerTransactions.first;
            try {
              await inner;
            } catch (_) {
              // Whoever has begun it hears of that.
            }
            _innerTransactions.remove(inner);
          }
          // aaaand remove the zone from _transactionZones again
          _transactionZones.remove(Zone.current);
        }
      });
      await commit?.call();
    } catch (_) {
      rollback?.call();
      rethrow;
    } finally {
      // aaaand finally release the lock
      _transactionLock = null;
      lock.complete();
    }
  }
}
