// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'shared_record.dart';

/// How large one kind may be on the server, in bytes before it is encrypted. It
/// goes there as a whole with every change, so this decides how much a day of
/// writing sends. See docs/prototypes/12-sharing.md.
const maxShared = 12 * 1024;

/// If there is no room, deletions go earlier than after `deletionsKept`, but
/// never sooner than this. Until then two devices that write at the same moment
/// may still have to find out what became of a record.
const deletionsKeptAtLeast = Duration(days: 1);

/// How many bytes [state] has.
int sizeOfShared(SharedState state) =>
    utf8.encode(jsonEncode(state.toJson())).length;

/// The part of [toWrite] that has room in [most] bytes. [remote] is what the
/// server has, and without [isNew] nothing of the part is news to it.
///
/// Old deletions go first. If that is not enough, what is new stays out, but for
/// the latest that has room, and what is changed stays as the server has it.
/// Nothing that is shared already is pushed out, and a deletion always gets
/// there. The keys of what was left out are in [leftOut]; it did not arrive.
({SharedState state, Set<String> leftOut, bool isNew}) fitShared(
  SharedState toWrite,
  SharedState remote, {
  required DateTime now,
  int most = maxShared,
}) {
  final records = {...toWrite.records};
  var horizon = toWrite.horizon;
  final leftOut = <String>{};
  var size = sizeOfShared(toWrite);
  int sizeOf(SharedRecord record) =>
      utf8.encode(jsonEncode(record.toJson())).length + 1; // the comma

  if (size > most) {
    // The latest first.
    final changed = [
      for (final record in records.values)
        if (!record.isDeleted &&
            remote.records[record.key]?.stamp != record.stamp)
          record,
    ]..sort((a, b) => b.compareTo(a));

    // Only what others could already see. The horizon stays before everything
    // that is new, or that would count as deleted if this write got lost.
    final time = math.min(
      now.subtract(deletionsKeptAtLeast).millisecondsSinceEpoch,
      changed.lastOrNull?.stamp.time ?? Stamp.latest,
    );
    final deletions = [
      for (final record in records.values)
        if (record.isDeleted &&
            record.stamp.time < time &&
            remote.records[record.key]?.stamp == record.stamp &&
            remote.records[record.key]!.isDeleted)
          record,
    ]..sort();
    for (final record in deletions) {
      if (size <= most) break;
      records.remove(record.key);
      size -= sizeOf(record);
      horizon = math.max(horizon, record.stamp.time);
    }

    // First without anything new, then with what has room.
    int more(SharedRecord record) => switch (remote.records[record.key]) {
      null => sizeOf(record),
      final before => sizeOf(record) - sizeOf(before),
    };
    for (final record in changed) {
      size -= more(record);
    }
    for (final record in changed) {
      final next = size + more(record);
      if (next <= most || more(record) <= 0) {
        size = next;
      } else {
        leftOut.add(record.key);
        final before = remote.records[record.key];
        before == null
            ? records.remove(record.key)
            : records[record.key] = before;
      }
    }
  }

  return (
    state: SharedState(
      horizon: horizon,
      records: records,
      unknown: toWrite.unknown,
    ),
    leftOut: leftOut,
    isNew: records.values.any(
      (record) => switch (remote.records[record.key]) {
        null => true,
        final before => before.compareTo(record) != 0,
      },
    ),
  );
}
