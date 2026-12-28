// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:isolate';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_settings.dart' show maxName;
import 'untrusted.dart';

/// A chat with what tells how it is called. [people] holds everybody but the
/// user, and null for whoever has no name.
typedef ReadChat = ({
  String id,
  String? name,
  String? namedBy,
  String? address,
  String? contact,
  Map<String, String?> people,
  int? others,
});

/// The chats in the answer to a sync, only by their names. Everything in it is
/// what others have written, so what is odd is left out.
Future<List<ReadChat>> readChatNames(List<int> body, String ownId) =>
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

ReadChat? _nameOf(String id, Object? chat, String? contact, String ownId) {
  if (!isChatId(id)) return null;
  final events = [
    if (chat case {'state': {'events': final List<Object?> events}}) ...events,
    if (chat case {'timeline': {'events': final List<Object?> events}})
      ...events,
  ];
  String? name;
  String? namedBy;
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
          namedBy = event['sender'] is String
              ? event['sender']! as String
              : null;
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
              ? cleanName(chosen)
              : null;
      }
    }
  }
  return (
    id: id,
    name: name == null || name.isEmpty ? null : name,
    namedBy: namedBy,
    address: address,
    contact: contact,
    people: {if (contact != null) contact: people[contact], ...people},
    others: _othersIn(chat),
  );
}

/// [chat] as somebody chooses it. [personOf] says how people are called, and
/// [isBot] who only passes messages on and is not shown.
ChatName chatNameOf(
  ReadChat chat, {
  required Person Function(String id, List<Object?> said) personOf,
  required bool Function(String id) isBot,
}) {
  final (:id, :name, :namedBy, :address, :contact, :people, :others) = chat;
  final shown = {
    for (final MapEntry(:key, :value) in people.entries)
      if (!isBot(key)) key: value,
  };
  final hidden = people.length - shown.length;
  // A bridge calls the private chat after the person.
  final isOfPerson =
      hidden == 1 && shown.length == 1 && namedBy != null && isBot(namedBy);
  final names = [
    for (final MapEntry(key: user, value: said) in shown.entries)
      if (said != null || isOfPerson)
        personOf(user, [said, if (isOfPerson) name]).name,
  ].where((name) => name.isNotEmpty);
  return ChatName(
    id,
    name: isOfPerson && names.isNotEmpty
        ? null
        : name != null && contact != null && isNumberLike(name)
        ? statedNumber(name)
        : name ?? address,
    people: [...names.take(5)],
    others: others == null
        ? (shown.isEmpty ? null : shown.length)
        : others - hidden,
    isDirect: shown.length == 1 && (contact == shown.keys.single || isOfPerson),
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
