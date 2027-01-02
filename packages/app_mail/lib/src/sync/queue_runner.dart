// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../server/imap.dart';
import '../server/smtp.dart';
import '../server/wire.dart';
import '../store/mail_box.dart';
import '../store/mail_entries.dart';
import '../store/mail_limits.dart';
import '../store/mail_news.dart';
import '../store/mail_values.dart';

/// Tells the server what the user has done: marks, moves, mails to be sent and
/// their copies. Each is written down before it begins, so none happens twice,
/// wherever the app or the connection ends.
final class QueueRunner {
  QueueRunner(this._box, this._account, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final MailBox _box;
  final Future<MailAccount> Function() _account;
  final DateTime Function() _now;

  /// How often something is tried that a server refuses for now.
  static const _tries = 10;

  /// How long a server has to put a copy of what it has sent into the folder for
  /// it, before the app does.
  static const copyTime = Duration(minutes: 2);

  DateTime _later(MailEntry entry) =>
      _now().add(Duration(seconds: 5 << entry.tries.clamp(0, 9)));

  static bool _isSending(MailEntry entry) => entry.work is SendWork;

  /// When the next entry is due that is a mail to be sent, or that is none.
  Future<DateTime?> nextDue({required bool ofSending}) async {
    DateTime? next;
    for (final entry in await _box.entries()) {
      if (entry.state != EntryState.waiting ||
          _isSending(entry) != ofSending ||
          next != null && !entry.due.isBefore(next)) {
        continue;
      }
      next = entry.due;
    }
    return next;
  }

  /// Does what is due first, with all that can go in one step with it. Returns
  /// the folders that are different now, or null if nothing was due.
  Future<Set<int>?> doNext(ImapSession session) async {
    final ready = [
      for (final entry in await _box.readyEntries(limit: 200))
        if (!_isSending(entry)) entry,
    ];
    if (ready.isEmpty) return null;
    final first = ready.first;
    switch (first.work) {
      case FlagWork(:final add, :final remove):
        final mails = <int>{};
        return _mark(session, add, remove, [
          for (final entry in ready)
            if (entry.work case FlagWork(add: final a, remove: final r)
                when a == add && r == remove && mails.add(entry.mailId))
              entry.id,
        ]);
      case MoveWork():
        return _move(session, first.id);
      case UploadWork():
        return _upload(session, first.id);
      case SendWork():
        return null;
    }
  }

  /// How often a step waits for a folder to be read, in about two minutes.
  /// After that the mail is nowhere that we know of, and the step is over.
  static const _reads = 6;

  /// Nobody knows yet where the mail is: its folder has other numbers than
  /// before, or it has just moved. It waits until that was read.
  EntryEnd _untilRead(MailEntry entry, {List<FolderNews> news = const []}) =>
      entry.tries > _reads
      ? EntryDone(news: news)
      : EntryPostponed(
          _now().add(Duration(seconds: 1 << entry.tries)),
          EntryProblem.noConnection,
          news: news,
        );

  Future<Map<int, MailFolder>> _folders() async => {
    for (final folder in await _box.folders()) folder.id: folder,
  };

  /// Opens [folder] unless it is open, for the mails with [uids]. False if the
  /// UIDs of [uidValidity] mean nothing there any more.
  static Future<bool> open(
    ImapSession session,
    MailFolder folder,
    int uidValidity,
    Iterable<int> uids,
  ) async {
    if (session.selected?.path != folder.path) {
      await session.select(folder.path);
    }
    if (session.selected?.uidValidity != uidValidity) return false;
    await session.reach(uids.fold(0, max));
    return true;
  }

  Future<Set<int>> _mark(
    ImapSession session,
    MailFlags add,
    MailFlags remove,
    List<int> ids,
  ) async {
    final begun = await _box.begin(ids);
    final folders = await _folders();
    final places = <int, Map<int, MailPlace>>{};
    for (final entry in begun) {
      for (final place in entry.places) {
        (places[place.folderId] ??= {})[place.uid] = place;
      }
    }
    final news = <FolderNews>[];
    final renumbered = <int, int>{};
    final gone = <(int, int)>{};
    MailFault? fault;
    try {
      for (final MapEntry(key: id, value: byUid) in places.entries) {
        final folder = folders[id];
        final validity = byUid.values.first.uidValidity;
        if (folder == null) continue;
        if (!await open(session, folder, validity, byUid.keys)) {
          renumbered[folder.id] = session.selected!.uidValidity;
          continue;
        }
        // Some servers keep no marks but their own, and nothing is lost by it.
        if (add.has(MailFlag.forwarded) && !session.keeps(add)) continue;
        final told = await session.mark(
          [...byUid.keys],
          add: add,
          remove: remove,
        );
        // To mark what is not there is no fault for a server, and it says
        // nothing. Some also say nothing where no mark was new.
        final silent = byUid.keys.toSet().difference({
          for (final mail in told) ?mail.uid,
        });
        final missing = silent.isEmpty
            ? const <int>{}
            : silent.difference(
                (await session.uidsBetween(
                  silent.reduce(min),
                  silent.reduce(max),
                )).toSet(),
              );
        for (final uid in missing) {
          gone.add((id, uid));
        }
        news.add(
          FolderNews(
            folderId: id,
            uidValidity: validity,
            gone: [for (final uid in missing) (uid, uid)],
            flags: {
              for (final MapEntry(key: uid, value: place) in byUid.entries)
                if (!missing.contains(uid)) uid: place.flags + add - remove,
              // What the server says counts, and the last word most.
              for (final mail in told)
                if (byUid.containsKey(mail.uid)) ?mail.uid: ?mail.flags,
            },
          ),
        );
      }
    } on MailFault catch (error) {
      fault = error;
    }
    for (final (i, entry) in begun.indexed) {
      final told = i == 0 ? news : const <FolderNews>[];
      // To mark twice does no harm, so nothing of this is ever unknown.
      await _box.settle(entry.id, switch (fault?.problem) {
        null
            when entry.places.every(
                  (one) => gone.contains((one.folderId, one.uid)),
                ) ||
                entry.places.any(
                  (one) => renumbered.containsKey(one.folderId),
                ) =>
          _untilRead(entry, news: told),
        null => EntryDone(news: told),
        MailProblem.refused => const EntryFailed(EntryProblem.refused),
        _ => EntryPostponed(_later(entry), EntryProblem.noConnection),
      });
    }
    await _noteRenumbered(renumbered);
    if (fault != null && !session.isOpen) throw fault;
    return places.keys.toSet();
  }

  /// From now on nothing of these folders is known by its old number, and they
  /// are read from the beginning.
  Future<void> _noteRenumbered(Map<int, int> folders) async {
    for (final MapEntry(key: id, value: validity) in folders.entries) {
      await _box.openFolder(id, validity);
    }
  }

  Future<Set<int>> _move(ImapSession session, int id) async {
    final [entry] = await _box.begin([id]);
    final MoveWork(:from, :to, :add, :remove, :most) = entry.work as MoveWork;
    final folders = await _folders();
    final source = folders[from], target = folders[to];
    final places = [
      for (final place in entry.places)
        if (place.folderId == from) place,
    ];
    if (source == null || target == null) {
      await _box.settle(id, const EntryFailed(EntryProblem.folderGone));
      return const {};
    }
    final news = <FolderNews>[];
    var isBegun = false;
    try {
      if (_isSearched(entry) && places.length < (most ?? 1)) {
        // A server that did not say where it has put them leaves them unknown.
        places
          ..clear()
          ..addAll(
            await _findIn(
              session,
              source,
              entry.mailId,
              most: await _waysBack(entry, source),
            ),
          );
      }
      if (most != null && places.length > most) {
        places
          ..sort((a, b) => b.uid - a.uid)
          ..length = most;
      }
      for (final place in places) {
        if (!await open(session, source, place.uidValidity, [place.uid])) {
          // It waits first, so that it loses its old number with the others.
          final validity = session.selected!.uidValidity;
          await _box.settle(id, _untilRead(entry, news: news));
          await _noteRenumbered({source.id: validity});
          return {source.id};
        }
        isBegun = true;
        final flags = await _markMoving(session, place, add, remove);
        news.addAll(
          await _moveOne(session, entry.mailId, source, target, place, flags),
        );
        isBegun = false;
      }
    } on MailFault catch (fault) {
      // Whether the server has done it, the next connection finds out.
      await _box.settle(id, switch (fault.problem) {
        MailProblem.refused => EntryFailed(EntryProblem.refused, news: news),
        _ when isBegun => EntryUnknown(EntryProblem.noConnection, news: news),
        _ => EntryPostponed(
          _later(entry),
          EntryProblem.noConnection,
          news: news,
        ),
      });
      if (!session.isOpen) rethrow;
      return {source.id};
    }
    // If it is not there, somebody else has moved it already.
    await _box.settle(id, EntryDone(news: news));
    return {source.id, target.id};
  }

  /// So many mails at the end of a folder are looked at for one that has no name.
  static const _lookedThrough = 50;

  /// Whether the mail may be looked for where nobody knows its number: to take
  /// back a move of our own, and at another mailbox than when it was decided.
  /// Everything else is about a place by its number, or it is over.
  static bool _isSearched(MailEntry entry) =>
      entry.isByContent ||
      switch (entry.work) {
        MoveWork(:final most) => most != null,
        _ => false,
      };

  /// How many copies of its mail we have put into [folder] and take out again,
  /// with those of [entry].
  Future<int> _waysBack(MailEntry entry, MailFolder folder) async {
    var all = 0;
    for (final one in await _box.entries(mailId: entry.mailId)) {
      if (one.state == EntryState.failed) continue;
      if (one.work case MoveWork(:final from, :final most?)
          when from == folder.id) {
        all += most;
      }
    }
    return max(all, 1);
  }

  /// Where a mail is in [folder] that nobody here knows by its number there: the
  /// one with the same size and header block. Nothing if more than [most] are
  /// like it, as then nobody can know which are meant. The Message-ID only
  /// shortens the search: anybody can take it, and lists and copies have the
  /// same one.
  Future<List<MailPlace>> _findIn(
    ImapSession session,
    MailFolder folder,
    int mailId, {
    int most = 1,
  }) async {
    final mail = await _box.mail(mailId);
    if (mail == null) return const [];
    final opened = await session.select(folder.path);
    final id = mail.messageId;
    final told = <ToldMail>[];
    if (id != null) {
      final uids = await session.uidsWithId(id);
      for (final uid in uids.reversed.take(_lookedThrough)) {
        told.addAll(
          (await session.mailsBetween(uid, uid)).where((one) => one.uid == uid),
        );
      }
    } else if (opened.count > 0) {
      told.addAll(
        (await session.mailsAt(
          max(1, opened.count - _lookedThrough + 1),
          opened.count,
        )).reversed,
      );
    }
    final here = [
      for (final one in told)
        if (one.uid != null &&
            one.flags != null &&
            !one.flags!.has(MailFlag.deleted))
          one,
    ];
    final same = await _alike(session, mail, here);
    if (same.length > most) return const [];
    return [
      for (final one in same)
        MailPlace(
          folderId: folder.id,
          uidValidity: opened.uidValidity,
          uid: one.uid!,
          flags: one.flags!,
          shownFlags: one.flags!,
          isLeaving: false,
        ),
    ];
  }

  /// Those of [told] that are copies of [mail].
  Future<List<ToldMail>> _alike(
    ImapSession session,
    StoredMail mail,
    List<ToldMail> told,
  ) async {
    final head = await _box.head(mail.id);
    final some = [
      for (final one in told)
        if (one.size == mail.size) one,
    ];
    if (head == null || some.isEmpty) return const [];
    final heads = await session.heads([
      for (final one in some) one.uid!,
    ], longest: MailLimits.head + 1);
    bool isSame(Uint8List? other) {
      if (other == null) return false;
      // One without any header is stored with an empty line.
      final bytes = other.isEmpty ? const [13, 10] : other;
      if (bytes.length < head.length ||
          bytes.length > head.length && head.length < MailLimits.head) {
        return false;
      }
      for (var i = 0; i < head.length; i++) {
        if (bytes[i] != head[i]) return false;
      }
      return true;
    }

    return [
      for (final one in some)
        if (isSame(heads[one.uid])) one,
    ];
  }

  Future<List<FolderNews>> _moveOne(
    ImapSession session,
    int mailId,
    MailFolder source,
    MailFolder target,
    MailPlace place,
    MailFlags flags,
  ) async {
    final CopiedMail? copied;
    if (session.canMove) {
      copied = await session.move(place.uid, target.path);
    } else {
      copied = await session.copy(place.uid, target.path);
      await _remove(session, place.uid);
    }
    return [
      FolderNews(
        folderId: source.id,
        uidValidity: place.uidValidity,
        gone: [(place.uid, place.uid)],
      ),
      if (copied != null) ?await _arrived(target, mailId, copied, flags),
    ];
  }

  /// Marks a mail before it moves, and returns the marks that go with it. They
  /// only help the server to learn, so one that wants none is no fault.
  static Future<MailFlags> _markMoving(
    ImapSession session,
    MailPlace place,
    MailFlags add,
    MailFlags remove,
  ) async {
    var flags = place.flags;
    for (final (more, less) in [
      (add - flags, MailFlags.none),
      (MailFlags.none, MailFlags.fromBits(remove.bits & flags.bits)),
    ]) {
      if (more.bits | less.bits == 0) continue;
      if (more.bits != 0 && !session.keeps(more)) continue;
      try {
        await session.mark([place.uid], add: more, remove: less);
        flags = flags + more - less;
      } on MailFault catch (fault) {
        if (fault.problem != MailProblem.refused || !session.isOpen) rethrow;
      }
    }
    return flags;
  }

  /// Without UIDPLUS it stays marked as deleted: to empty the folder would also
  /// take what others have marked.
  static Future<void> _remove(ImapSession session, int uid) async {
    await session.mark([uid], add: MailFlags(const [MailFlag.deleted]));
    if (session.canExpungeOne) await session.expunge(uid);
  }

  /// That a mail is in [folder] now, by the word of the server.
  Future<FolderNews?> _arrived(
    MailFolder folder,
    int mailId,
    CopiedMail copied,
    MailFlags flags,
  ) async {
    final isFollowed = const {
      FolderRole.inbox, FolderRole.sent, FolderRole.archive, //
      FolderRole.junk,
    }.contains(folder.role);
    // One of these that was not read yet finds the mail when it is.
    if (isFollowed && folder.uidNext == null) return null;
    await _box.openFolder(folder.id, copied.uidValidity);
    return FolderNews(
      folderId: folder.id,
      uidValidity: copied.uidValidity,
      arrived: [ArrivedCopy(copied.uid, flags, mailId)],
      // Of another folder only what comes from here on is known.
      uidNext: folder.uidNext == null ? copied.uid : null,
    );
  }

  Future<Uint8List?> _bytesOf(int mailId) async {
    final raw = await _box.raw(mailId);
    return raw == null ? null : await raw.read(0, raw.length);
  }

  Future<Set<int>> _upload(ImapSession session, int id) async {
    final [entry] = await _box.begin([id]);
    final UploadWork(:to, :flags) = entry.work as UploadWork;
    final folder = (await _folders())[to];
    final mail = await _box.mail(entry.mailId);
    final bytes = await _bytesOf(entry.mailId);
    if (folder == null || mail == null || bytes == null) {
      await _box.settle(id, const EntryFailed(EntryProblem.folderGone));
      return const {};
    }
    var isBegun = false;
    try {
      await session.select(folder.path);
      // Many servers keep a copy by themselves, whatever anybody has set.
      final isThere =
          mail.messageId != null &&
          (await session.uidsWithId(mail.messageId!)).isNotEmpty;
      if (isThere) {
        await _box.settle(id, const EntryDone());
        return {folder.id};
      }
      final until = mail.received.add(copyTime);
      if ((await _account()).sentCopy == SentCopy.server &&
          _now().isBefore(until)) {
        await _box.settle(
          id,
          EntryPostponed(
            _now().add(const Duration(seconds: 20)),
            EntryProblem.noConnection,
          ),
        );
        return const {};
      }
      isBegun = true;
      final copied = await session.append(bytes, folder.path, flags: flags);
      await _box.settle(
        id,
        EntryDone(
          news: [
            if (copied != null)
              ?await _arrived(folder, entry.mailId, copied, flags),
          ],
        ),
      );
    } on MailFault catch (fault) {
      await _box.settle(id, switch (fault.problem) {
        MailProblem.refused when entry.tries >= _tries => const EntryFailed(
          EntryProblem.refused,
        ),
        _ when isBegun && fault.problem != MailProblem.refused =>
          const EntryUnknown(EntryProblem.noConnection),
        _ => EntryPostponed(_later(entry), EntryProblem.noConnection),
      });
      if (!session.isOpen) rethrow;
    }
    return {folder.id};
  }

  /// Finds out what became of everything that nobody knows about, by looking
  /// what is there. A mail whose sending is unknown is never sent again here: it
  /// only counts as sent if it is found.
  Future<Set<int>> resolve(ImapSession session) async {
    final changed = <int>{};
    final folders = await _folders();
    final sent = folders.values
        .where((folder) => folder.role == FolderRole.sent)
        .firstOrNull;
    for (final entry in await _box.entries()) {
      if (entry.state != EntryState.unknown) continue;
      switch (entry.work) {
        case FlagWork() || UploadWork():
          await _box.settle(
            entry.id,
            EntryPostponed(_now(), EntryProblem.noConnection),
          );
        case MoveWork(:final from, :final to):
          final source = folders[from], target = folders[to];
          if (source == null || target == null) {
            await _box.settle(
              entry.id,
              const EntryFailed(EntryProblem.folderGone),
            );
            continue;
          }
          changed.addAll({source.id, target.id});
          await _box.settle(
            entry.id,
            await _resolveMove(session, entry, source, target),
          );
        case SendWork():
          final id = (await _box.mail(entry.mailId))?.messageId;
          if (sent == null || id == null) continue;
          await session.select(sent.path);
          if ((await session.uidsWithId(id)).isEmpty) continue;
          changed.add(sent.id);
          await _box.settle(entry.id, const EntryDone());
      }
    }
    return changed;
  }

  Future<EntryEnd> _resolveMove(
    ImapSession session,
    MailEntry entry,
    MailFolder source,
    MailFolder target,
  ) async {
    final news = <FolderNews>[];
    var isRenumbered = false;
    for (final place in entry.places) {
      if (place.folderId == source.id &&
          !await open(session, source, place.uidValidity, [place.uid])) {
        isRenumbered = true;
      }
    }
    if (isRenumbered) {
      await _noteRenumbered({source.id: session.selected!.uidValidity});
    }
    final wasFound =
        isRenumbered ||
        _isSearched(entry) &&
            entry.places.every((one) => one.folderId != source.id);
    if (wasFound &&
        (await _findIn(
          session,
          source,
          entry.mailId,
          most: await _waysBack(entry, source),
        )).isNotEmpty) {
      // By what it is, as nobody has its number. It is still there.
      return EntryPostponed(_now(), EntryProblem.noConnection);
    }
    for (final place in entry.places) {
      if (place.folderId != source.id ||
          !await open(session, source, place.uidValidity, [place.uid])) {
        continue;
      }
      final told = await session.mailsBetween(place.uid, place.uid);
      final here = told.where((mail) => mail.uid == place.uid).firstOrNull;
      if (here != null && !(here.flags?.has(MailFlag.deleted) ?? false)) {
        // A server that moves in one step has not done it. With the others the
        // copy may be there already, and a second one is not wanted.
        final mail = await _box.mail(entry.mailId);
        if (session.canMove) {
          return EntryPostponed(_now(), EntryProblem.noConnection, news: news);
        }
        if (mail?.messageId == null) {
          return EntryFailed(EntryProblem.interrupted, news: news);
        }
        // By its content: to remove the only copy because another mail has its
        // name would lose it.
        final isCopied = (await _findIn(
          session,
          target,
          entry.mailId,
          most: _lookedThrough,
        )).isNotEmpty;
        if (!isCopied) {
          return EntryPostponed(_now(), EntryProblem.noConnection, news: news);
        }
        await session.select(source.path);
        await _remove(session, place.uid);
      }
      news.add(
        FolderNews(
          folderId: source.id,
          uidValidity: place.uidValidity,
          gone: [(place.uid, place.uid)],
        ),
      );
    }
    return EntryDone(news: news);
  }

  /// The mails that are to be sent now.
  Future<List<MailEntry>> toSend() async => [
    for (final entry in await _box.readyEntries(limit: 200))
      if (_isSending(entry)) entry,
  ];

  /// Sends one mail. Only after [session] has signed in, so that as little as
  /// possible can become unknown.
  Future<void> send(SmtpSession session, int id) async {
    final List<MailEntry> begun;
    try {
      begun = await _box.begin([id]);
    } on AccountException catch (error) {
      // The user has just taken it back.
      if (error.reason == RefusalReason.notFound) return;
      rethrow;
    }
    final entry = begun.single;
    final SendWork(:sender, :recipients) = entry.work as SendWork;
    final bytes = await _bytesOf(entry.mailId);
    if (bytes == null) {
      await _box.settle(id, const EntryFailed(EntryProblem.interrupted));
      return;
    }
    final (sending, fault) = await session.send(
      latin1.decode(bytes),
      from: sender,
      to: recipients,
    );
    final sent = (await _folders()).values
        .where((folder) => folder.role == FolderRole.sent)
        .firstOrNull;
    await _box.settle(id, switch (sending) {
      // Also where the server keeps a copy: this looks for it first, and the one
      // here would else be the only one.
      Sending.sent => EntryDone(next: [UploadWork(to: sent?.id)]),
      Sending.unknown => const EntryUnknown(EntryProblem.noConnection),
      Sending.notSent => _notSent(entry, fault),
    });
  }

  EntryEnd _notSent(MailEntry entry, MailFault? fault) {
    final code = fault?.code ?? '';
    final problem = switch (fault?.problem) {
      _ when code == '552' || code == '523' => EntryProblem.tooLarge,
      MailProblem.recipientRefused => EntryProblem.recipientRefused,
      MailProblem.senderRefused => EntryProblem.senderRefused,
      MailProblem.refused => EntryProblem.refused,
      _ => EntryProblem.noConnection,
    };
    final isForNow =
        problem == EntryProblem.noConnection ||
        code.startsWith('4') && entry.tries < _tries;
    return isForNow
        ? EntryPostponed(_later(entry), problem)
        : EntryFailed(problem);
  }
}
