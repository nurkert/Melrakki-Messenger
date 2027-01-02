// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

/// One message, or the pictures of an album, with its place among its
/// neighbours.
final class MessageRow {
  const MessageRow(
    this.message, {
    this.album = const [],
    required this.startsDay,
    required this.isFirst,
    required this.isLast,
    this.joinsOlder = false,
    this.joinsNewer = false,
    this.silence,
    this.startsBackup = false,
    this.isLoneBackup = false,
  });

  /// Of an album the oldest one: it has the caption, and its key stays while
  /// more pictures arrive.
  final Message message;

  /// All messages of an album, or of a run that cannot be read, the oldest
  /// first. Empty for one alone.
  final List<Message> album;

  /// Whether these are messages without a key, for which one line stands.
  bool get isLocked =>
      album.isNotEmpty && message.content is UndecryptableContent;

  List<Message> get messages => album.isEmpty ? [message] : album;
  Message get newest => album.isEmpty ? message : album.last;

  bool contains(String? key) =>
      message.key == key || album.any((m) => m.key == key);

  /// The day is shown above.
  final bool startsDay;

  /// Whether a block of messages from one person begins or ends here.
  final bool isFirst;
  final bool isLast;

  /// Whether its bubble and that of the neighbour in the same block are drawn as
  /// one shape. Not beside a sticker, which has none.
  final bool joinsOlder;
  final bool joinsNewer;

  /// Messages from the backup begin here, after others. Said once, and again only
  /// after a day without any: people and devices change over one after the other.
  final bool startsBackup;

  /// From the backup, but further up stands one that is not, and no line above
  /// this one says so. Then the message says it itself.
  final bool isLoneBackup;

  /// How long nobody had written before this, if that was [longSilence] or more.
  /// Null above the oldest message that is loaded: there could be more.
  final Duration? silence;

  @override
  bool operator ==(Object other) =>
      other is MessageRow &&
      identical(other.message, message) &&
      listEquals(other.album, album) &&
      other.startsDay == startsDay &&
      other.isFirst == isFirst &&
      other.isLast == isLast &&
      other.joinsOlder == joinsOlder &&
      other.joinsNewer == joinsNewer &&
      other.startsBackup == startsBackup &&
      other.isLoneBackup == isLoneBackup &&
      other.silence == silence;

  @override
  int get hashCode => Object.hash(message, album.length, isFirst, isLast);

  /// The same between other neighbours, see `mergeWays`.
  MessageRow among({
    required bool startsDay,
    required bool startsBlock,
    required bool endsBlock,
  }) =>
      startsDay == this.startsDay &&
          (!startsBlock || isFirst) &&
          (!endsBlock || isLast)
      ? this
      : MessageRow(
          message,
          album: album,
          startsDay: startsDay,
          isFirst: isFirst || startsBlock,
          isLast: isLast || endsBlock,
          joinsOlder: joinsOlder && !startsBlock,
          joinsNewer: joinsNewer && !endsBlock,
          silence: silence,
          startsBackup: startsBackup,
          isLoneBackup: isLoneBackup,
        );
}

/// Lanes are dashed where nobody wrote in any of them for so long.
const longSilence = Duration(hours: 6);

/// Messages of one person within this time belong together.
const _together = Duration(minutes: 5);

/// By the clock of this device.
bool isSameDay(Message a, Message b) {
  final (x, y) = (a.time.toLocal(), b.time.toLocal());
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// Its file came without encryption into a chat that has it.
bool _isOpenSticker(MessageContent content) => switch (content) {
  StickerContent(:final picture) => picture.cameUnencrypted,
  _ => false,
};

/// Something below the message needs its own line.
bool _isExplained(Message message) =>
    message.delivery == Delivery.failed ||
    message.unreached != null ||
    (message.report?.answer ?? ServiceAnswer.arrived) !=
        ServiceAnswer.arrived ||
    (message.edit?.hidesNewer ?? false) ||
    // A file says it on itself.
    _isOpenSticker(message.content) ||
    message.pending.any((p) => p.delivery == Delivery.failed);

/// What a message warns of. Where its key came from is no warning, and what is
/// deleted or locked says itself what is wrong.
Protection? _doubt(Message message) => switch (message.protection) {
  Protection.none || Protection.unconfirmed
      when message.content is! RedactedContent &&
          message.content is! UndecryptableContent =>
    message.protection,
  _ => null,
};

// What has to be explained about a message stands below it, so the block ends
// there. The same for a change in what is known about the sender. Two messages
// of different lanes never share one: the first of a block says its thread.
bool _belong(Message older, Message newer) =>
    older.content is! CallContent &&
    newer.content is! CallContent &&
    older.senderId == newer.senderId &&
    older.threadId == newer.threadId &&
    isSameDay(older, newer) &&
    newer.time.difference(older.time).abs() <= _together &&
    _doubt(older) == _doubt(newer) &&
    older.isBridgeUnsigned == newer.isBridgeUnsigned &&
    !_isExplained(older) &&
    // One that is on its way joins the others at once. If it is refused, it
    // stands alone with the reason.
    newer.delivery != Delivery.failed;

/// What a message says about the backup. [restored] is covered by a line above.
enum _Backup { none, restored, starts, alone }

/// Another line comes only after so long without a message from the backup.
const _backupPause = Duration(days: 1);

/// For each of the [messages], which begin with the newest. It depends on all
/// before it, so it is worked out for all at once.
List<_Backup> _backups(List<Message> messages) {
  final found = List.filled(messages.length, _Backup.none);
  // Before the oldest one nobody knows what began.
  var before = _Backup.restored;
  DateTime? last;
  for (var i = messages.length - 1; i >= 0; i--) {
    final Message(:content, :protection, :time) = messages[i];
    if (content is RedactedContent || content is UndecryptableContent) {
      // It says something else about itself, and ends nothing.
      if (i == messages.length - 1) before = _Backup.none;
      continue;
    }
    if (protection != Protection.restored) {
      before = _Backup.none;
      continue;
    }
    before = found[i] = switch (before) {
      _Backup.none =>
        last == null || time.difference(last) > _backupPause
            ? _Backup.starts
            : _Backup.alone,
      _Backup.starts => _Backup.restored,
      _ => before,
    };
    last = time;
  }
  return found;
}

MessageRow _row(List<Message> messages, List<_Backup> backups, int i) {
  final message = messages[i];
  final older = i + 1 < messages.length ? messages[i + 1] : null;
  final newer = i > 0 ? messages[i - 1] : null;
  final silence = older == null ? null : message.time.difference(older.time);
  bool isLone(int i) => backups[i] == _Backup.alone;
  // The block has one origin.
  bool splits(int older, int newer) =>
      backups[newer] == _Backup.starts || isLone(older) != isLone(newer);
  final isFirst = older == null || splits(i + 1, i) || !_belong(older, message);
  final isLast = newer == null || splits(i, i - 1) || !_belong(message, newer);
  bool hasBubble(Message m) => m.content is! StickerContent;
  return MessageRow(
    message,
    startsDay: older == null || !isSameDay(older, message),
    isFirst: isFirst,
    isLast: isLast,
    joinsOlder: !isFirst && hasBubble(message) && hasBubble(older),
    joinsNewer: !isLast && hasBubble(message) && hasBubble(newer),
    startsBackup: backups[i] == _Backup.starts,
    isLoneBackup: isLone(i),
    silence: silence != null && silence >= longSilence ? silence : null,
  );
}

/// The rows for [messages]; both begin with the newest.
List<MessageRow> timelineRows(List<Message> messages) {
  final backups = _backups(messages);
  return [for (var i = 0; i < messages.length; i++) _row(messages, backups, i)];
}

/// The most pictures in one album.
const _mostInAlbum = 10;

/// See [continuesAlbum]. Whatever is said about a message is said about the
/// whole album, so nothing may differ in what is known about the sender.
bool _joins(Message older, Message newer) =>
    continuesAlbum(older, newer) &&
    older.protection == newer.protection &&
    older.isBridgeUnsigned == newer.isBridgeUnsigned &&
    older.unreached == newer.unreached &&
    older.report == newer.report &&
    isSameDay(older, newer);

/// Whether both cannot be read, so that one line says it for them, whoever wrote
/// them and on whichever day. What came since the device is there never stands in
/// the line for what is older: somebody may just have sent it.
bool _areLocked(Message older, Message newer) =>
    _isBareLocked(older) &&
    _isBareLocked(newer) &&
    older.content == newer.content &&
    older.threadId == newer.threadId;

/// Nothing else is said about it.
bool _isBareLocked(Message message) =>
    message.content is UndecryptableContent &&
    !_isExplained(message) &&
    message.reactions.isEmpty &&
    message.pending.isEmpty &&
    message.replyTo == null;

/// The rows of a conversation and their stable names. With thousands of
/// messages only those are worked out again that have changed.
final class TimelineRows {
  factory TimelineRows(List<Message> messages) =>
      TimelineRows._(messages, timelineRows(messages), null);

  factory TimelineRows._(
    List<Message> messages,
    List<MessageRow> single,
    TimelineRows? before,
  ) {
    final albums = <String, MessageRow>{};
    final cuts = <String>{};
    final rows = _grouped(messages, single, before, albums, cuts);
    final isSame =
        before != null &&
        before.rows.length == rows.length &&
        !rows.indexed.any((r) => before.keys[r.$1] != r.$2.message.key);
    return TimelineRows._made(
      messages,
      single,
      rows,
      isSame ? before.keys : [for (final row in rows) row.message.key],
      albums,
      cuts,
    );
  }

  TimelineRows._made(
    this._messages,
    this._single,
    this.rows,
    this.keys,
    this._albums,
    this._cuts,
  );

  final List<Message> _messages;

  /// Newest first.
  List<Message> get messages => _messages;

  /// Every message on its own.
  final List<MessageRow> _single;
  final List<MessageRow> rows;

  /// The same list as long as no row comes or goes.
  final List<String> keys;

  /// The row of each message in an album.
  final Map<String, MessageRow> _albums;

  /// Messages at which an album begins although the one before would fit in.
  final Set<String> _cuts;

  /// The key of the row in which a message stands.
  String rowOf(String messageKey) =>
      _albums[messageKey]?.message.key ?? messageKey;

  /// Puts the pictures of albums together. They are counted from the oldest
  /// one, so that a new picture never moves the others into another album.
  /// Older ones that are loaded later join the first album if all of it fits,
  /// and otherwise stay apart: what is on the screen keeps its place.
  static List<MessageRow> _grouped(
    List<Message> messages,
    List<MessageRow> single,
    TimelineRows? before,
    Map<String, MessageRow> albums,
    Set<String> cuts,
  ) {
    final oldest = before?._messages.lastOrNull?.key;
    List<MessageRow>? rows;
    var i = messages.length - 1;
    while (i >= 0) {
      var end = i;
      while (end > 0 && _areLocked(messages[end], messages[end - 1])) {
        end--;
      }
      while (end > 0 &&
          i - end + 1 < _mostInAlbum &&
          _joins(messages[end], messages[end - 1])) {
        final next = messages[end - 1].key;
        final known = next == oldest ? before!._albums[next] : null;
        if (before != null &&
            (before._cuts.contains(next) ||
                next == oldest &&
                    i - end + 1 + (known?.album.length ?? 1) > _mostInAlbum)) {
          cuts.add(next);
          break;
        }
        end--;
      }
      if (end < i) {
        // From the oldest on, turned round at the end.
        rows ??= [for (var j = messages.length - 1; j > i; j--) single[j]];
        final album = [for (var j = i; j >= end; j--) messages[j]];
        final made = MessageRow(
          album.first,
          album: List.unmodifiable(album),
          startsDay: single[i].startsDay,
          isFirst: single[i].isFirst,
          isLast: single[end].isLast,
          joinsOlder: single[i].joinsOlder,
          joinsNewer: single[end].joinsNewer,
          silence: single[i].silence,
          startsBackup: single[i].startsBackup,
          isLoneBackup: single[i].isLoneBackup,
        );
        final row = before?._known(made) ?? made;
        rows.add(row);
        for (final message in album) {
          albums[message.key] = row;
        }
      } else {
        rows?.add(single[i]);
      }
      i = end - 1;
    }
    return rows == null ? single : List.unmodifiable(rows.reversed);
  }

  /// The same row from before, if there is one.
  MessageRow? _known(MessageRow row) {
    final known = _albums[row.message.key];
    return known != null &&
            identical(known.message, row.message) &&
            known.startsDay == row.startsDay &&
            known.isFirst == row.isFirst &&
            known.isLast == row.isLast &&
            known.joinsOlder == row.joinsOlder &&
            known.joinsNewer == row.joinsNewer &&
            known.silence == row.silence &&
            known.startsBackup == row.startsBackup &&
            known.isLoneBackup == row.isLoneBackup &&
            sameItems(known.album, row.album)
        ? known
        : null;
  }

  /// For the state after the one these rows were made from.
  TimelineRows next(TimelineState state) =>
      _follow(state.messages, state.changes);

  /// For other [messages], such as those of the lanes that are shown.
  TimelineRows showing(List<Message> messages) => identical(messages, _messages)
      ? this
      : _follow(messages, changesBetween(_messages, messages));

  TimelineRows _follow(List<Message> messages, List<MessageChange> changes) {
    if (identical(messages, _messages)) return this;
    final rows = <MessageRow?>[..._single];
    for (final change in changes) {
      final at = change.index;
      switch (change) {
        case MessageUpdated():
          break;
        case MessagesInserted(:final count) when at <= rows.length:
          rows.insertAll(at, List.filled(count, null));
        case MessagesRemoved(:final count) when at + count <= rows.length:
          rows.removeRange(at, at + count);
          // The neighbours are new to each other.
          if (at < rows.length) rows[at] = null;
          if (at > 0) rows[at - 1] = null;
        // It follows another state.
        default:
          return TimelineRows(messages);
      }
    }
    if (rows.length != messages.length) return TimelineRows(messages);
    // A key that comes late can change this far away.
    final backups = _backups(messages);
    final fresh = [
      for (final (i, message) in messages.indexed)
        if (rows[i] case final row?
            when identical(row.message, message) &&
                row.startsBackup == (backups[i] == _Backup.starts) &&
                row.isLoneBackup == (backups[i] == _Backup.alone))
          // As before.
          ...const <int>[]
        else
          i,
    ];
    for (final i in fresh) {
      for (final j in [i - 1, i, i + 1]) {
        if (j >= 0 && j < messages.length) rows[j] = _row(messages, backups, j);
      }
    }
    return TimelineRows._(messages, List.from(rows, growable: false), this);
  }
}

/// The messages of [next] that were in [last] as well and are not the same any
/// more, as they were and as they are. Each list is gone through once: both can
/// have many thousands.
Iterable<(Message before, Message now)> changedMessages(
  List<Message> last,
  List<Message> next,
) sync* {
  Map<String, Message>? byKey;
  final same = Set<Message>.identity()..addAll(last);
  for (final message in next) {
    if (same.contains(message)) continue;
    byKey ??= {
      // The first one counts, and its key more than the ID of another one.
      for (final one in last.reversed) one.id: one,
      for (final one in last.reversed) one.key: one,
    };
    if (byKey[message.key] case final before?) yield (before, message);
  }
}
