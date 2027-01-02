// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../content/mail_reader.dart';
import '../content/stored_content.dart';
import '../server/imap.dart';
import '../server/wire.dart';
import '../store/mail_box.dart';
import '../store/mail_limits.dart';
import '../store/mail_news.dart';
import '../store/mail_values.dart';

/// Brings what the vault knows of the folders of an account up to what the
/// server has.
///
/// A folder is read from its newest mail down, by places and not by UIDs or
/// dates: UIDs can be far apart, and dates in any order. So between the oldest
/// mail that is known and `MailFolder.uidNext` none is ever missing, and whoever
/// is stopped goes on from where it was.
final class FolderReader {
  FolderReader(this._box, {DateTime Function()? now, this.oldest})
    : _now = now ?? DateTime.now;

  final MailBox _box;
  final DateTime Function() _now;

  /// On a workplace device: what the server got before is not loaded.
  final DateTime? oldest;

  /// Places asked for at once, and header blocks at once: thirty of the largest
  /// size stay below what one command may cost.
  static const _places = 200;
  static const _heads = 30;
  static const _longestHead = MailLimits.head + 1;

  /// UIDs that are compared at once.
  static const _portion = 5000;

  /// The folders in which the server has mails that are older than what is here.
  final _hasOlder = <int, bool>{};

  /// Whether the server may have older mails. Not known before the folder was
  /// read since the start.
  bool hasOlder(int folderId) => _hasOlder[folderId] ?? true;

  /// The folders are those of another mailbox now.
  void forget() => _hasOlder.clear();

  Future<MailFolder> _folder(int id) async =>
      (await _box.folders()).where((folder) => folder.id == id).firstOrNull ??
      (throw const AccountException.refused(RefusalReason.notFound));

  /// From now on [catchUp] brings what comes into a folder. What lies there
  /// already is not asked for.
  Future<void> beginAtEnd(ImapSession session, int folderId) async {
    final opened = await session.select((await _folder(folderId)).path);
    await _box.openFolder(folderId, opened.uidValidity);
    await _box.applyNews(
      FolderNews(
        folderId: folderId,
        uidValidity: opened.uidValidity,
        uidNext: opened.uidNext,
        modSeq: opened.modSeq,
      ),
    );
  }

  /// Learns everything that is new in a folder. The first time it reads back to
  /// [since]. [resyncs] says whether the server may be asked for all changes in
  /// one answer, which cannot be divided. With [isLook] no conversation hears of
  /// what comes, see [FolderNews.isLook]. Nothing is taken for known before
  /// every answer has come and could be read.
  Future<void> catchUp(
    ImapSession session,
    int folderId, {
    required DateTime since,
    bool resyncs = true,
    bool isLook = false,
  }) async {
    final folder = await _folder(folderId);
    final validity = folder.uidValidity, modSeq = folder.modSeq;
    final asksForAll =
        resyncs &&
        session.canResync &&
        validity != null &&
        folder.uidNext != null &&
        modSeq != null;
    final opened = await session.select(
      folder.path,
      since: asksForAll ? (uidValidity: validity, modSeq: modSeq) : null,
    );
    final isNew = await _box.openFolder(folderId, opened.uidValidity);
    final scan = _Scan(folderId, opened.uidValidity, isLook: isLook);
    final known = await _box.knownUids(folderId);
    final next = isNew ? null : folder.uidNext;
    if (next == null) {
      // Whoever was stopped before may have got further down than today.
      final stop = known.keys.firstOrNull;
      await _readDown(
        session,
        scan,
        known,
        from: opened.count,
        isEnough: (told) =>
            told.every((mail) => _isBefore(mail, since)) &&
            (stop == null || _lowest(told) <= stop),
      );
      // Down to there all were told, so the others are gone.
      scan.gone.addAll([
        for (final uid in known.keys)
          if (!scan.seen.contains(uid)) (uid, uid),
      ]);
    } else {
      if (asksForAll) {
        scan.gone.addAll(opened.gone);
        await _take(session, scan, known, opened.changed);
        // Somebody has taken back that they are deleted. This way of asking
        // tells marks only. Older ones come when it is their turn: otherwise
        // the mails between them and the others would never be asked for.
        final lowest = known.keys.firstOrNull ?? next;
        for (final mail in opened.changed) {
          final uid = mail.uid;
          if (uid == null || uid < lowest || uid >= next) continue;
          if (known.containsKey(uid)) continue;
          if (mail.flags?.has(MailFlag.deleted) ?? true) continue;
          await _take(
            session,
            scan,
            known,
            await session.mailsBetween(uid, uid),
          );
        }
      } else {
        await _compare(
          session,
          scan,
          known,
          next,
          isUnchanged: modSeq != null && opened.modSeq == modSeq,
          changedSince: opened.modSeq == null ? null : modSeq,
        );
      }
      if (opened.uidNext > next) {
        await _readDown(
          session,
          scan,
          known,
          from: opened.count,
          isEnough: (told) => _lowest(told) <= next,
        );
      }
    }
    await _box.applyNews(
      FolderNews(
        folderId: folderId,
        uidValidity: opened.uidValidity,
        gone: scan.gone,
        flags: scan.flags,
        uidNext: max(opened.uidNext, next ?? 1),
        modSeq: opened.modSeq,
      ),
    );
    final here = (await _box.knownUids(folderId)).length;
    _hasOlder[folderId] = opened.count - scan.deleted > here && !scan.isAtEnd;
  }

  /// Loads older mails of a folder that was caught up with. Returns false once
  /// there are no more.
  Future<bool> readOlder(
    ImapSession session,
    int folderId, {
    bool isLook = false,
  }) async {
    final folder = await _folder(folderId);
    final opened = await session.select(folder.path);
    if (opened.uidValidity != folder.uidValidity || folder.uidNext == null) {
      // It has to be caught up with first.
      return true;
    }
    final known = await _box.knownUids(folderId);
    final scan = _Scan(folderId, opened.uidValidity, isLook: isLook);
    var from = opened.count;
    if (known.keys.firstOrNull case final first?) {
      final told = await session.mailsBetween(first, first);
      final place = told.where((mail) => mail.uid == first).firstOrNull?.place;
      // It has gone, which the next round finds out.
      if (place == null) return true;
      from = place - 1;
    }
    final isMore = await _readDown(
      session,
      scan,
      known,
      from: from,
      isEnough: (_) => true,
    );
    return _hasOlder[folderId] = isMore;
  }

  bool _isBefore(ToldMail mail, DateTime day) =>
      mail.received?.isBefore(day) ?? false;

  static int _lowest(List<ToldMail> told) =>
      told.fold(MailLimits.uid, (least, mail) => min(least, mail.uid!));

  /// Reads the folder from the place [from] down until it [isEnough]. Each
  /// portion is stored at once, the newest first. Returns whether there are more
  /// below.
  Future<bool> _readDown(
    ImapSession session,
    _Scan scan,
    Map<int, MailFlags> known, {
    required int from,
    required bool Function(List<ToldMail> told) isEnough,
  }) async {
    var last = from;
    while (last > 0) {
      // A mail that goes meanwhile moves the others down, so one can come twice
      // but none is passed over.
      final first = max(1, last - _places + 1);
      final told = await session.mailsAt(first, last);
      _requireWhole(told);
      await _take(session, scan, known, told);
      last = first - 1;
      if (told.isNotEmpty) {
        if (isEnough(told)) break;
        if (oldest case final oldest?
            when told.every((mail) => _isBefore(mail, oldest))) {
          scan.isAtEnd = true;
          break;
        }
      }
    }
    if (last <= 0) scan.isAtEnd = true;
    return !scan.isAtEnd;
  }

  static void _requireWhole(List<ToldMail> told) {
    for (final mail in told) {
      if (mail.uid == null || mail.flags == null || mail.size == null) {
        throw const MailFault(MailProblem.unreadable);
      }
    }
  }

  /// Without QRESYNC: which are still there, and which have other marks.
  Future<void> _compare(
    ImapSession session,
    _Scan scan,
    Map<int, MailFlags> known,
    int next, {
    required bool isUnchanged,
    required int? changedSince,
  }) async {
    final uids = [...known.keys]..sort();
    for (var at = 0; at < uids.length; at += _portion) {
      final some = uids.sublist(at, min(at + _portion, uids.length));
      // Whatever is there between two that are known is asked about as well.
      final end = at + _portion < uids.length
          ? uids[at + _portion] - 1
          : max(next - 1, some.last);
      final present = (await session.uidsBetween(some.first, end)).toSet();
      for (final uid in some) {
        if (!present.contains(uid)) scan.gone.add((uid, uid));
      }
      if (isUnchanged) continue;
      final told = await session.mailsBetween(
        some.first,
        end,
        changedSince: changedSince,
      );
      // A mail that is there but was not told about would stay as it is for
      // ever.
      if (changedSince == null) {
        final heard = {for (final mail in told) mail.uid};
        if (!heard.containsAll(present)) {
          throw const MailFault(MailProblem.unreadable);
        }
      }
      await _take(session, scan, known, told);
    }
  }

  /// Notes what the server said of some mails, and stores those that are not
  /// here yet.
  Future<void> _take(
    ImapSession session,
    _Scan scan,
    Map<int, MailFlags> known,
    List<ToldMail> told,
  ) async {
    final missing = <ToldMail>[];
    for (final mail in told) {
      final uid = mail.uid, flags = mail.flags;
      if (uid == null || flags == null) continue;
      // Other programs hide what is marked as deleted, and so does this one. It
      // comes back if the mark goes.
      if (flags.has(MailFlag.deleted)) {
        if (scan.seen.add(uid)) scan.deleted++;
        if (known.containsKey(uid)) scan.gone.add((uid, uid));
        continue;
      }
      scan.seen.add(uid);
      if (known[uid] case final before?) {
        if (before != flags) scan.flags[uid] = flags;
      } else if (mail.size != null) {
        missing.add(mail);
      }
    }
    missing.sort((a, b) => b.uid!.compareTo(a.uid!));
    for (var at = 0; at < missing.length; at += _heads) {
      final some = missing.sublist(at, min(at + _heads, missing.length));
      await _store(session, scan, known, some);
    }
  }

  Future<void> _store(
    ImapSession session,
    _Scan scan,
    Map<int, MailFlags> known,
    List<ToldMail> some,
  ) async {
    final heads = await session.heads([
      for (final mail in some) mail.uid!,
    ], longest: _longestHead);
    // Those that are missing went meanwhile.
    final here = [
      for (final mail in some)
        if (heads[mail.uid] case final head?) (mail, head),
    ];
    if (here.isEmpty) return;
    final read = await readHeads([for (final (_, head) in here) head]);
    final arrived = <FolderArrival>[];
    for (final (i, (mail, head)) in here.indexed) {
      // Every mail is stored, also one without any header.
      final bytes = head.isEmpty ? _noHead : head;
      final received = mail.received ?? _now();
      arrived.add(
        ArrivedMail(
          mail.uid!,
          mail.flags!,
          read[i]?.toNewMail(
                head: bytes,
                size: mail.size!,
                received: received,
              ) ??
              NewMail(head: bytes, size: mail.size!, received: received),
        ),
      );
    }
    await _box.applyNews(
      FolderNews(
        folderId: scan.folderId,
        uidValidity: scan.uidValidity,
        arrived: arrived,
        isLook: scan.isLook,
      ),
    );
    for (final one in arrived) {
      known[one.uid] = one.flags;
    }
  }

  static final _noHead = Uint8List.fromList(const [13, 10]);
}

/// What one round has found out.
final class _Scan {
  _Scan(this.folderId, this.uidValidity, {required this.isLook});

  final int folderId;
  final int uidValidity;

  /// See [FolderNews.isLook].
  final bool isLook;
  final gone = <UidRange>[];
  final flags = <int, MailFlags>{};
  final seen = <int>{};
  var deleted = 0;
  var isAtEnd = false;
}
