// SPDX-License-Identifier: AGPL-3.0-or-later
// The smallest mirror of a folder that shows whether a change was lost.
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' hide MailException;

import 'imap.dart';
import 'wire.dart';

/// The three ways of asking what changed, the best first.
enum Asking { qresync, condstore, compare }

class Mirror {
  int? validity, modSequence;
  var flags = <int, Set<String>>{};

  /// Whole mails, and those of which a part is here.
  final bytes = <int, Uint8List>{};
  final parts = <int, BytesBuilder>{};

  static const _portion = 5000;

  /// Learns what changed. Nothing is kept unless every answer came and could be read.
  Future<void> update(ImapSession session, Asking asking) async {
    session.takeChanges();
    final known = validity != null && modSequence != null;
    final quick = asking == Asking.qresync && known;
    final box = await session.run((c) => c.selectInbox(
          enableCondStore: asking == Asking.condstore,
          qresync: quick ? QResyncParameters(validity, modSequence) : null,
        ));
    final changes = session.takeChanges();
    if (box.uidValidity == null) throw const MailFault(MailProblem.unreadable);
    final same = box.uidValidity == validity;
    final next = same ? {...flags} : <int, Set<String>>{};
    if (quick && same) {
      for (final change in changes) {
        switch (change) {
          case Vanished(:final uids):
            next.removeWhere((uid, _) => uids.any((r) => uid >= r.from && uid <= r.to));
          case Flagged(:final uid?, :final flags):
            next[uid] = flags;
          case _:
        }
      }
    } else {
      final present = <int>{};
      final last = (box.uidNext ?? 1) - 1;
      for (var from = 1; from <= last; from += _portion) {
        final to = from + _portion - 1;
        final found = await session.run((c) => c.uidSearchMessages(searchCriteria: 'UID $from:$to'));
        present.addAll(found.matchingSequence?.toList() ?? const []);
        final since = asking == Asking.condstore && same ? modSequence : null;
        final told = await session.run((c) => c.uidFetchMessages(
            MessageSequence.fromRange(from, to, isUidSequence: true), '(UID FLAGS)',
            changedSinceModSequence: since));
        for (final mail in told.messages) {
          if ((mail.uid, mail.flags) case (final uid?, final flags?)) next[uid] = {...flags};
        }
      }
      next.removeWhere((uid, _) => !present.contains(uid));
      // A mail that is there but was not told about would stay unknown for ever.
      if (!next.keys.toSet().containsAll(present)) throw const MailFault(MailProblem.unreadable);
    }
    if (!same) {
      bytes.clear();
      parts.clear();
    }
    flags = next;
    validity = box.uidValidity;
    modSequence = box.highestModSequence;
    bytes.removeWhere((uid, _) => !next.containsKey(uid));
    parts.removeWhere((uid, _) => !next.containsKey(uid));
  }

  /// Fetches what is missing, in portions, and goes on where it stopped the last time.
  Future<void> download(ImapSession session, {int portion = 4096}) async {
    for (final uid in flags.keys.toList()) {
      if (bytes.containsKey(uid)) continue;
      final here = parts[uid] ??= BytesBuilder();
      while (true) {
        final piece = await session.bytes(uid, offset: here.length, length: portion);
        if (piece == null) break; // Gone meanwhile; the next update says so.
        here.add(piece);
        if (piece.length < portion) {
          bytes[uid] = here.takeBytes();
          parts.remove(uid);
          break;
        }
      }
    }
  }
}
