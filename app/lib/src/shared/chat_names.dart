// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Names of chats and of the people in them, as they may be shown.
extension ChatNames on Chat {
  /// The name somebody gave the chat, empty without one. Nobody can call a
  /// chat like the ID of a person who is not in it.
  /// What the user calls it, then the address book, then the service.
  String get shownName => switch ((givenName, entry)) {
    (final name?, _) => cleanName(name),
    (_, final entry?) => cleanPersonName(entry.name, personId),
    _ => serviceName,
  };

  /// The same as the service says it, whatever it is called here.
  String get serviceName => cleanPersonName(name ?? '', personId);

  /// What the service calls the person of a chat with one. Null without a name.
  String? get saidName =>
      serviceName.isNotEmpty ? serviceName : shownPeople.firstOrNull;

  /// Everything that the chat and its person are called.
  Iterable<String> get allNames => [?givenName, ?entry?.name, ?name, ...people];

  /// The names of the others, without one that poses as an ID.
  List<String> get shownPeople => [
    for (final person in people)
      if (cleanPersonName(person, personId) case final name
          when name.isNotEmpty)
        name,
  ];

  /// The person of a chat with one.
  Person? get contact => switch (contactId) {
    null => null,
    final id => Person(
      id,
      people.firstOrNull ?? '',
      mark: contactMark ?? nameless.firstOrNull,
      pictureId: pictureId,
    ),
  };
}
