// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'bridge_text.dart';
import 'room_words.dart';
import 'safe_pattern.dart';

/// How the bot of a bridge says that a message did not get through, and what
/// its sentences and codes mean. Data from a profile.
final class DeliveryRules {
  const DeliveryRules({
    required this.refused,
    required this.unsure,
    this.trying,
    this.reasons = const [],
    this.codes = const {},
  });

  /// The whole notice, with the reason as its part `why`: when it is certain,
  /// and when it is not.
  final SafePattern refused;
  final SafePattern unsure;

  /// A reason that says that the bridge tries once more.
  final SafePattern? trying;

  /// The first one that describes a whole reason counts.
  final List<(SafePattern, ServiceFault)> reasons;
  final Map<String, ServiceFault> codes;

  ServiceFault? faultOf(String? why) {
    if (why == null) return null;
    for (final (pattern, fault) in reasons) {
      if (pattern.matches(why)) return fault;
    }
    return null;
  }
}

/// One thing that a bridge has said about a message or a change.
final class MessageWord {
  const MessageWord(
    this.kind, {
    required this.time,
    this.about,
    this.isCertain,
    this.fault,
    this.words,
  });

  /// A receipt of the bot: the service has taken this one message.
  const MessageWord.taken(this.time)
    : kind = MessageWordKind.taken,
      about = null,
      isCertain = null,
      fault = null,
      words = null;

  final MessageWordKind kind;

  /// By the clock of the server.
  final DateTime time;

  /// The event that it speaks of. Null where the relation says it otherwise.
  final String? about;

  /// Whether nothing has got to the service. Null if it does not say so.
  final bool? isCertain;
  final ServiceFault? fault;

  /// The reason in the words of the bridge.
  final String? words;

  /// The event for each message, whose name is in one set with older ones.
  static const statusTypes = {'com.beeper.message_send_status'};
  static const noticeType = 'm.room.message';

  static const _mostText = 2000;
  static const _mostWords = 300;
  static const _mostId = 255;

  /// From the [content] of an event of one of the [statusTypes].
  static MessageWord? readStatus(
    RoomContent content,
    DeliveryRules rules,
    DateTime time,
  ) {
    final about = content.part('m.relates_to')?.line('event_id', most: _mostId);
    final kind = switch (content.line('status')) {
      'SUCCESS' => MessageWordKind.taken,
      'PENDING' => MessageWordKind.trying,
      'FAIL_RETRIABLE' || 'FAIL_PERMANENT' => MessageWordKind.failed,
      _ => null,
    };
    if (about == null || kind == null) return null;
    if (kind == MessageWordKind.taken) {
      return MessageWord(kind, about: about, time: time);
    }
    final said = content.text('message', most: _mostText);
    final inside = content.text('internal_error', most: _mostText);
    return MessageWord(
      kind,
      about: about,
      time: time,
      isCertain: content.line('status') == 'FAIL_PERMANENT' ? true : null,
      fault:
          rules.faultOf(said) ??
          rules.faultOf(inside) ??
          rules.codes[content.line('reason')],
      words: _shown(said ?? inside),
    );
  }

  /// From the [content] of a message of the bot. Null if it is none about a
  /// message, or in words that are not known: then it stays a message.
  static MessageWord? readNotice(
    RoomContent content,
    DeliveryRules rules,
    DateTime time,
  ) {
    // No known one has words in a second form, which could say something else.
    if (content.line('msgtype') != 'm.notice' ||
        content.has('formatted_body')) {
      return null;
    }
    final body = content.text('body', most: _mostText);
    if (body == null) return null;
    final refused = rules.refused.read(body);
    final why = (refused ?? rules.unsure.read(body))?['why'];
    if (why == null) return null;
    final isTrying = rules.trying?.matches(why) ?? false;
    return MessageWord(
      isTrying ? MessageWordKind.trying : MessageWordKind.failed,
      about: content
          .part('m.relates_to')
          ?.part('m.in_reply_to')
          ?.line('event_id', most: _mostId),
      time: time,
      isCertain: refused != null,
      fault: rules.faultOf(why),
      words: _shown(why),
    );
  }

  static String? _shown(String? words) {
    if (words == null) return null;
    final text = BridgeText(words, max: _mostWords);
    return text.isEmpty ? null : text.value;
  }
}

enum MessageWordKind { taken, trying, failed }

/// What all [words] about one message make of it, and until when that holds.
///
/// Neither their order nor how often one came says anything: a server can give
/// them out late, twice and mixed up. Whatever has arrived stays there; an end
/// counts more than a new try before it; and only what nobody doubts is certain.
({ServiceReport report, DateTime? until})? whatBecameOf(
  Iterable<MessageWord> words, {
  required DateTime now,
}) {
  final all = [...words];
  if (all.isEmpty) return null;
  if (all.any((word) => word.kind == MessageWordKind.taken)) {
    return (report: const ServiceReport(ServiceAnswer.arrived), until: null);
  }
  final failed = [
    for (final word in all)
      if (word.kind == MessageWordKind.failed) word,
  ];
  if (failed.isNotEmpty) {
    final told = _clearest(failed);
    final isCertain =
        (told.fault?.neverLeft ?? false) ||
        failed.any((word) => word.isCertain ?? false) &&
            failed.every((word) => word.isCertain ?? true);
    return (
      report: ServiceReport(
        isCertain ? ServiceAnswer.refused : ServiceAnswer.unsure,
        fault: told.fault,
        words: told.words,
      ),
      until: null,
    );
  }
  final told = _clearest(all);
  final last = all
      .map((word) => word.time)
      .reduce((a, b) => a.isAfter(b) ? a : b);
  final until = last.add(bridgePatience);
  // One that is dated into the future would be tried for ever.
  final isOver = !until.isAfter(now) || last.isAfter(now.add(bridgePatience));
  return (
    report: ServiceReport(
      isOver ? ServiceAnswer.unsure : ServiceAnswer.trying,
      fault: told.fault,
      words: told.words,
    ),
    until: isOver ? null : until,
  );
}

/// How long a bridge that tries again may be silent. The known ones take less
/// than half a minute.
const bridgePatience = Duration(minutes: 2);

/// The same one, whatever the order.
MessageWord _clearest(List<MessageWord> words) => words.reduce((a, b) {
  final byFault = (a.fault?.index ?? ServiceFault.values.length).compareTo(
    b.fault?.index ?? ServiceFault.values.length,
  );
  if (byFault != 0) return byFault < 0 ? a : b;
  return (a.words ?? '').compareTo(b.words ?? '') >= 0 ? a : b;
});
