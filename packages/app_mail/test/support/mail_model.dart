// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';

/// What a `MailBox` should hold, kept in lists and found by looking at
/// everything. So simple that it can be compared with the plan by eye.
final class MailModel {
  final folders = <ModelFolder>[];
  final mails = <ModelMail>[];
  final entries = <ModelEntry>[];
  var _nextMail = 1;
  var _nextEntry = 1;

  ModelFolder folder(int id) => folders.firstWhere((f) => f.id == id);

  // The server

  /// False if the news are void. Then nothing changes.
  bool apply(FolderNews news, DateTime now) {
    final folder = this.folder(news.folderId);
    if (folder.uidValidity != news.uidValidity) return false;
    for (final (first, last) in news.gone) {
      folder.places.removeWhere((uid, _) => uid >= first && uid <= last);
    }
    for (final one in news.arrived) {
      if (folder.places[one.uid] case final place?) {
        final isSame = switch (one) {
          ArrivedCopy(:final mailId) => place.mail.id == mailId,
          ArrivedMail(:final mail) => _isCopy(place.mail.content, mail),
        };
        if (isSame) {
          place.flags = one.flags;
          continue;
        }
        folder.places.remove(one.uid);
      }
      final mail = switch (one) {
        ArrivedCopy(:final mailId) => mails.firstWhere((m) => m.id == mailId),
        ArrivedMail(:final mail) =>
          mails.where((m) => _isCopy(m.content, mail)).firstOrNull ??
              _add(mail, now),
      };
      folder.places[one.uid] = ModelPlace(mail, one.flags);
    }
    news.flags.forEach((uid, flags) => folder.places[uid]?.flags = flags);
    folder.uidNext = news.uidNext ?? folder.uidNext;
    folder.modSeq = news.modSeq ?? folder.modSeq;
    _noteLost(now);
    return true;
  }

  ModelMail _add(NewMail mail, DateTime now) {
    final added = ModelMail(_nextMail++, mail)..lostAt = now;
    mails.add(added);
    return added;
  }

  static bool _isCopy(NewMail a, NewMail b) =>
      (a.providerId == null ||
          b.providerId == null ||
          a.providerId == b.providerId) &&
      a.size == b.size &&
      '${a.head}' == '${b.head}';

  bool _hasPlace(ModelMail mail) =>
      folders.any((f) => f.places.values.any((p) => p.mail == mail));

  void _noteLost(DateTime now) {
    for (final mail in mails) {
      mail.lostAt = _hasPlace(mail) ? null : mail.lostAt ?? now;
    }
  }

  void open(int folderId, int uidValidity, DateTime now) {
    final folder = this.folder(folderId);
    if (folder.uidValidity == uidValidity) return;
    folder
      ..uidValidity = uidValidity
      ..uidNext = null
      ..modSeq = null
      ..places.clear();
    _noteLost(now);
  }

  /// [listed] with the numbers that the store has given.
  void setFolders(Map<String, int> listed, DateTime now) {
    final gone = {
      for (final folder in folders)
        if (!listed.containsValue(folder.id)) folder.id,
    };
    folders.removeWhere((folder) => gone.contains(folder.id));
    listed.forEach((path, id) {
      final known = folders.where((f) => f.id == id).firstOrNull;
      if (known == null) {
        folders.add(ModelFolder(id, path));
      } else {
        known.path = path;
      }
    });
    for (final entry in entries) {
      if (entry.work case MoveWork(:final from, :final to)
          when gone.contains(from) || gone.contains(to)) {
        entry.work = MoveWork(
          from: gone.contains(from) ? null : from,
          to: gone.contains(to) ? null : to,
        );
        if (entry.state == EntryState.waiting) entry.state = EntryState.failed;
      }
    }
    _noteLost(now);
  }

  // The queue

  List<int> enqueue(List<(int, EntryWork)> changes, DateTime due) => [
    for (final (mailId, work) in changes)
      () {
        entries.add(ModelEntry(_nextEntry, mailId, work, due));
        return _nextEntry++;
      }(),
  ];

  ModelEntry entry(int id) => entries.firstWhere((e) => e.id == id);

  bool isReady(ModelEntry entry, DateTime now) =>
      entry.state == EntryState.waiting &&
      !entry.due.isAfter(now) &&
      !entries.any(
        (e) =>
            e.id < entry.id &&
            e.mailId == entry.mailId &&
            e.state != EntryState.failed,
      );

  bool begin(int id, DateTime now) {
    if (!isReady(entry(id), now)) return false;
    entry(id).state = EntryState.onItsWay;
    return true;
  }

  bool settle(int id, EntryEnd end, DateTime now) {
    final entry = this.entry(id);
    if (entry.state != EntryState.onItsWay &&
        entry.state != EntryState.unknown) {
      return false;
    }
    switch (end) {
      case EntryDone():
        _remove(entry, now);
      case EntryPostponed(:final until):
        entry
          ..state = _isWhole(entry) ? EntryState.waiting : EntryState.failed
          ..due = until;
      case EntryFailed():
        entry.state = EntryState.failed;
      case EntryUnknown():
        entry.state = EntryState.unknown;
    }
    for (final news in end.news) {
      apply(news, now);
    }
    return true;
  }

  void _remove(ModelEntry entry, DateTime now) {
    entries.remove(entry);
    final mail = mails.firstWhere((m) => m.id == entry.mailId);
    if (mail.lostAt != null) mail.lostAt = now;
  }

  bool cancel(int id, DateTime now) {
    if (entry(id).state == EntryState.onItsWay) return false;
    _remove(entry(id), now);
    return true;
  }

  bool retry(int id, DateTime now, {required bool mayRepeat}) {
    final entry = this.entry(id);
    if (!_isWhole(entry) ||
        entry.state != EntryState.failed &&
            !(mayRepeat && entry.state == EntryState.unknown)) {
      return false;
    }
    entry
      ..state = EntryState.waiting
      ..due = now;
    return true;
  }

  static bool _isWhole(ModelEntry entry) => switch (entry.work) {
    MoveWork(:final from, :final to) => from != null && to != null,
    _ => true,
  };

  void restart() {
    for (final entry in entries) {
      if (entry.state == EntryState.onItsWay) entry.state = EntryState.unknown;
    }
  }

  void forgetLost(DateTime before) {
    if (folders.any((folder) => folder.uidNext == null)) return;
    mails.removeWhere(
      (mail) =>
          mail.lostAt != null &&
          !mail.lostAt!.isAfter(before) &&
          !entries.any((entry) => entry.mailId == mail.id),
    );
  }

  // What a user sees

  MailFlags shownFlags(ModelPlace place) {
    var flags = place.flags;
    for (final entry in entries) {
      if (entry.mailId != place.mail.id || entry.state == EntryState.failed) {
        continue;
      }
      if (entry.work case FlagWork(:final add, :final remove)) {
        flags = flags + add - remove;
      }
    }
    return flags;
  }

  bool isLeaving(ModelFolder folder, ModelPlace place) => entries.any(
    (entry) =>
        entry.mailId == place.mail.id &&
        entry.state != EntryState.failed &&
        switch (entry.work) {
          MoveWork(:final from) => from == folder.id,
          _ => false,
        },
  );

  /// The mails of a folder, the newest first, with whether each is read.
  List<(int, bool)> list(int folderId) {
    final folder = this.folder(folderId);
    final shown = <ModelMail, bool>{};
    for (final place in folder.places.values) {
      if (isLeaving(folder, place)) continue;
      final isSeen = shownFlags(place).has(MailFlag.seen);
      shown[place.mail] = isSeen && (shown[place.mail] ?? true);
    }
    final mails = [...shown.keys]
      ..sort((a, b) {
        final byTime = b.content.received.compareTo(a.content.received);
        return byTime != 0 ? byTime : b.id.compareTo(a.id);
      });
    return [for (final mail in mails) (mail.id, shown[mail]!)];
  }
}

final class ModelFolder {
  ModelFolder(this.id, this.path);

  final int id;
  String path;
  int? uidValidity;
  int? uidNext;
  int? modSeq;
  final places = <int, ModelPlace>{};
}

final class ModelPlace {
  ModelPlace(this.mail, this.flags);

  final ModelMail mail;
  MailFlags flags;
}

final class ModelMail {
  ModelMail(this.id, this.content);

  final int id;
  final NewMail content;
  DateTime? lostAt;
}

final class ModelEntry {
  ModelEntry(this.id, this.mailId, this.work, this.due);

  final int id;
  final int mailId;
  EntryWork work;
  DateTime due;
  EntryState state = EntryState.waiting;
}
