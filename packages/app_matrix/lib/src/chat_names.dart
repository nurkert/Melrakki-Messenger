// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:isolate';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_settings.dart' show maxName;
import 'message_index.dart' show nameFrom;
import 'untrusted.dart';

/// The chats in the answer to a sync, only by their names. Everything in it is
/// what others have written, so what is odd is left out.
Future<List<ChatName>> readChatNames(List<int> body, String ownId) =>
    Isolate.run(() {
      final answer = jsonDecode(utf8.decode(body));
      final direct = _directIn(answer);
      return [
        if (answer case {'rooms': {'join': final Map<String, Object?> chats}})
          for (final MapEntry(key: id, value: chat) in chats.entries)
            ?_nameOf(id, chat, direct[id], ownId),
      ];
    });

/// With whom each chat with one person is.
Map<String, String> _directIn(Object? answer) => {
  if (answer case {'account_data': {'events': final List<Object?> events}})
    for (final event in events)
      if (event case {
        'type': 'm.direct',
        'content': final Map<String, Object?> content,
      })
        for (final MapEntry(key: person, value: chats) in content.entries)
          if (isUserId(person) && chats is List)
            for (final chat in chats)
              if (chat is String) chat: person,
};

ChatName? _nameOf(String id, Object? chat, String? contact, String ownId) {
  if (!isChatId(id)) return null;
  final events = [
    if (chat case {'state': {'events': final List<Object?> events}}) ...events,
    if (chat case {'timeline': {'events': final List<Object?> events}})
      ...events,
  ];
  String? name;
  String? address;
  // Null for whoever has no name.
  final people = <String, String?>{};
  for (final event in events) {
    if (event case {
      'type': final String type,
      'state_key': final String key,
      'content': final Map<String, Object?> content,
    }) {
      switch (type) {
        case EventTypes.RoomCreate
            when content['type'] == RoomCreationTypes.mSpace:
          return null;
        case EventTypes.RoomName when key.isEmpty:
          name = cleanName(cleanText(content['name'], maxName));
        case EventTypes.RoomCanonicalAlias when key.isEmpty:
          address = isChatAddress(content['alias'])
              ? content['alias']! as String
              : null;
        case EventTypes.RoomMember
            when key != ownId &&
                isUserId(key) &&
                const {'join', 'invite'}.contains(content['membership']):
          final chosen = content['displayname'];
          people[key] = chosen is String && cleanName(chosen).isNotEmpty
              ? nameFrom(chosen, key)
              : null;
      }
    }
  }
  final sorted = {if (contact != null) contact: people[contact], ...people};
  return ChatName(
    id,
    name: name == null || name.isEmpty ? address : name,
    people: [...sorted.values.nonNulls.take(5)],
    others: _othersIn(chat) ?? (sorted.isEmpty ? null : sorted.length),
    isDirect: contact != null && people.keys.every((id) => id == contact),
  );
}

/// The server names only a few of them, but counts all.
int? _othersIn(Object? chat) => switch (chat) {
  {
    'summary': {
      'm.joined_member_count': final int joined,
      'm.invited_member_count': final int invited,
    },
  }
      when joined > 0 && invited >= 0 =>
    joined + invited - 1,
  _ => null,
};
