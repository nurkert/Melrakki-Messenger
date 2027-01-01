// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Names of chats and of the people in them, as they may be shown.
extension ChatNames on Chat {
  /// The name somebody gave the chat, empty without one. Nobody can call a
  /// chat like the ID of a person who is not in it.
  /// Somebody in the address book is called as there.
  String get shownName => switch (entry) {
    null => serviceName,
    final entry => cleanPersonName(entry.name, contactId),
  };

  /// The same without the address book, for everything that leaves the app.
  String get serviceName => cleanPersonName(name ?? '', contactId);

  /// Everything that the chat and its person are called.
  Iterable<String> get allNames => [?entry?.name, ?name, ...people];

  /// The names of the others, without one that poses as an ID.
  List<String> get shownPeople => [
    for (final person in people)
      if (cleanPersonName(person, contactId) case final name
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
