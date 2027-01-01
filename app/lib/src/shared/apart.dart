// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show ServiceLook;
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import 'chat_texts.dart';
import 'failure_text.dart';

/// What tells a chat from others that are called the same.
///
/// Never the ID of a chat, which says nothing to a person, and never the name of
/// somebody in it: whoever sends an invitation could take that of a friend.
sealed class Apart {
  const Apart();
}

/// The service, if only one of them came through it. The user has confirmed the
/// bridge that says so.
final class ApartByService extends Apart {
  const ApartByService(this.name);

  final String name;
}

/// The person of a private chat, by more than their name.
final class ApartByPerson extends Apart {
  const ApartByPerson(this.person);

  final Person person;
}

/// How many people are in it, when something was last written there, and if even
/// that is the same, a number.
final class ApartByLook extends Apart {
  const ApartByLook({this.count, this.last, this.number});

  final int? count;
  final DateTime? last;
  final int? number;
}

/// What tells each of [chats] from the others among them, by their ID.
Map<String, Apart> tellApart(List<Chat> chats) {
  final services = <String, int>{};
  final contacts = <String, int>{};
  for (final chat in chats) {
    if (chat.bridge case final bridge?) {
      services.update(bridge.name, (n) => n + 1, ifAbsent: () => 1);
    }
    if (chat.contactId case final id?) {
      contacts.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final result = <String, Apart>{};
  final left = <Chat>[];
  for (final chat in chats) {
    if (chat.bridge case final bridge? when services[bridge.name] == 1) {
      result[chat.id] = ApartByService(bridge.name);
    } else if (chat.contactId case final id? when contacts[id] == 1) {
      result[chat.id] = ApartByPerson(
        Person(id, '', mark: chat.contactMark ?? chat.nameless.firstOrNull),
      );
    } else {
      left.add(chat);
    }
  }
  // Always in the same order, whatever is written where.
  left.sort((a, b) => a.id.compareTo(b.id));
  bool tells(Object? Function(Chat chat) by) =>
      left.map(by).nonNulls.toSet().length == left.length;
  final byCount = tells((chat) => chat.count);
  final byBoth = tells((chat) => (chat.count, _minuteOf(chat)));
  for (final (i, chat) in left.indexed) {
    result[chat.id] = ApartByLook(
      count: chat.count,
      last: byCount && left.length > 1 ? null : _minuteOf(chat),
      number: byCount || byBoth ? null : i + 1,
    );
  }
  return result;
}

/// As exactly as it is shown.
DateTime? _minuteOf(Chat chat) => switch (chat.lastMessage?.time.toLocal()) {
  null => null,
  final time => DateTime(
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
  ),
};

/// Whether the sign at the picture of [chat] says through which service it
/// comes. All services without a sign of their own share a neutral one.
bool signSaysService(Chat chat) => switch (chat.bridge) {
  null => false,
  final bridge => ServiceLook.named(bridge.service) != ServiceLook.other,
};

extension ApartTexts on AppLocalizations {
  /// The same beside the picture of [chat]: what its sign says already is not
  /// said twice. A screen reader gets [apart].
  String? apartFromSign(Chat chat, Apart? value) =>
      value is ApartByService && signSaysService(chat) ? null : apart(value);

  /// One line below the name of a chat, or beside it. Null for null.
  String? apart(Apart? apart) => switch (apart) {
    null => null,
    ApartByService(:final name) => foreignName(name),
    ApartByPerson(:final person) => personAddress(person),
    ApartByLook(:final count, :final last, :final number) => [
      if (count != null) membersCount(count),
      if (last != null)
        apartLast(DateFormat.yMMMd(localeName).add_jm().format(last)),
      if (number != null) apartNumber(number),
    ].join(' · '),
  };
}
