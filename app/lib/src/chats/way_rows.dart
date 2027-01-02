// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../mail/mail_doings.dart' show startsSubject;
import '../mail/mail_origin.dart';
import 'timeline_controller.dart';
import 'timeline_rows.dart';

/// What somebody has written in one of the ways in which they are reached.
typedef WayView = ({Chat chat, TimelineView view});

/// The same by mail. [id] is that of the conversation, and the newest mail is
/// the first.
typedef MailWayView = ({String id, List<MailItem> mails, bool hasOlder});

/// A mail among the rows of a conversation with somebody. What is said about it
/// is worked out only once it can be seen.
final class MailRow {
  MailRow(
    this.talkId,
    this.mail, {
    required this.startsDay,
    required this._before,
    required this._startsBlock,
    required this._byMessageId,
  });

  /// The conversation by mail in which it stands.
  final String talkId;
  final MailItem mail;
  final bool startsDay;

  /// The one before it in the same conversation.
  final MailItem? _before;
  final bool _startsBlock;
  final Map<String, MailItem> Function() _byMessageId;

  /// It is about something else than the mail before it.
  late final bool showsSubject = startsSubject(mail, _before);

  /// From where it came, if that has to be said above it. Null for an own one.
  late final MailOrigin? origin = switch (MailOrigin.of(mail)) {
    final own?
        when _startsBlock || _before == null || MailOrigin.of(_before) != own =>
      own,
    _ => null,
  };

  /// The mail that it answers, if that is here.
  late final MailItem? answered = switch (mail.answeredId) {
    null => null,
    final id => switch (_byMessageId()[id]) {
      final one? when one.id != mail.id => one,
      _ => null,
    },
  };

  String get key => keyOf(talkId, mail.id);

  /// What it is called among the rows. No message can have the same name.
  static String keyOf(String talkId, String mailId) => '$talkId/$mailId';
}

/// A row among those of other ways to the same person: a message or a mail.
final class WayRow {
  const WayRow(
    MessageRow this.message, {
    this.way,
    this.startsWay = false,
    this.lacksOlder = false,
  }) : mail = null;

  const WayRow.byMail(
    MailRow this.mail, {
    this.startsWay = false,
    this.lacksOlder = false,
  }) : message = null,
       way = null;

  /// Null for a mail, and the other way round.
  final MessageRow? message;
  final MailRow? mail;

  /// The same as [message], where it is known to be one.
  MessageRow get row => message!;

  /// Null for the chat that is open, and for a mail.
  final WayView? way;

  /// Another way goes on here than in the row above.
  final bool startsWay;

  /// Further up stand messages of other ways, and those of this one that belong
  /// between them are not loaded. It has to be said here.
  final bool lacksOlder;

  String get key => mail?.key ?? message!.message.key;
  DateTime get time => mail?.mail.time ?? message!.message.time;
  bool get startsDay => mail?.startsDay ?? message!.startsDay;
}

/// One of the ways while they are put together.
abstract class _Source {
  const _Source(this.hasOlder);

  final bool hasOlder;
  int get length;
  DateTime timeOf(int i);
  String keyOf(int i);
}

final class _Messages extends _Source {
  const _Messages(this.way, this.rows, super.hasOlder);

  final WayView? way;
  final List<MessageRow> rows;

  @override
  int get length => rows.length;
  @override
  DateTime timeOf(int i) => rows[i].newest.time;
  @override
  String keyOf(int i) => rows[i].newest.key;
}

final class _Mails extends _Source {
  _Mails(this.way) : super(way.hasOlder);

  final MailWayView way;

  /// The oldest one of two that say they are the same.
  late final byMessageId = {
    for (final mail in way.mails)
      if (mail.messageId case final id?) id: mail,
  };

  @override
  int get length => way.mails.length;
  @override
  DateTime timeOf(int i) => way.mails[i].time;
  @override
  String keyOf(int i) => MailRow.keyOf(way.id, way.mails[i].id);
}

/// The rows of one conversation with somebody over several ways, newest first.
///
/// All that is loaded of each way is there, whichever is open, so nothing moves
/// when another one is chosen. Where one is loaded less far than the others,
/// [WayRow.lacksOlder] says so. In each way the order stays as it is there,
/// whatever the clocks of the services say. Of two that were written in the same
/// moment their names decide.
///
/// [own] are those of the open chat. Without them only the others are shown.
List<WayRow> mergeWays(
  List<MessageRow>? own,
  Iterable<WayView> others, {
  required bool hasOlder,
  Iterable<MailWayView> mails = const [],
}) {
  final ways = <_Source>[
    if (own != null) _Messages(null, own, hasOlder),
    for (final way in others)
      _Messages(way, way.view.rows.rows, way.view.hasOlder),
    for (final way in mails) _Mails(way),
  ];
  final at = List.filled(ways.length, 0);
  bool isNewer(int a, int b) {
    final (one, other) = (ways[a], ways[b]);
    return switch (one.timeOf(at[a]).compareTo(other.timeOf(at[b]))) {
      0 => one.keyOf(at[a]).compareTo(other.keyOf(at[b])) > 0,
      final by => by > 0,
    };
  }

  final found = <(_Source, int)>[];
  while (true) {
    int? newest;
    for (var i = 0; i < ways.length; i++) {
      if (at[i] == ways[i].length) continue;
      if (newest == null || isNewer(i, newest)) newest = i;
    }
    if (newest == null) break;
    found.add((ways[newest], at[newest]++));
  }
  return [
    for (final (i, (source, at)) in found.indexed)
      _between(
        source,
        at,
        newer: i == 0 ? null : found[i - 1],
        older: found.elementAtOrNull(i + 1),
      ),
  ];
}

bool _isSameDay(DateTime a, DateTime b) {
  final (x, y) = (a.toLocal(), b.toLocal());
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

WayRow _between(
  _Source source,
  int at, {
  required (_Source, int)? newer,
  required (_Source, int)? older,
}) {
  final startsWay = older == null || !identical(older.$1, source);
  final lacksOlder =
      source.hasOlder && at == source.length - 1 && older != null;
  DateTime timeOf((_Source, int) one) => switch (one) {
    // Of an album the first one stands for all.
    (final _Messages messages, final at) => messages.rows[at].message.time,
    (final source, final at) => source.timeOf(at),
  };
  final startsDay =
      older == null || !_isSameDay(timeOf(older), timeOf((source, at)));
  switch (source) {
    case _Messages(:final way, :final rows):
      return WayRow(
        rows[at].among(
          startsDay: startsDay,
          startsBlock: startsWay,
          endsBlock: newer != null && !identical(newer.$1, source),
        ),
        way: way,
        startsWay: startsWay,
        lacksOlder: lacksOlder,
      );
    case final _Mails mails:
      return WayRow.byMail(
        MailRow(
          mails.way.id,
          mails.way.mails[at],
          startsDay: startsDay,
          before: mails.way.mails.elementAtOrNull(at + 1),
          startsBlock: startsWay || startsDay,
          byMessageId: () => mails.byMessageId,
        ),
        startsWay: startsWay,
        lacksOlder: lacksOlder,
      );
    default:
      throw ArgumentError.value(source);
  }
}
