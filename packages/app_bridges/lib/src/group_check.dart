// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'connector.dart';
import 'fail_reason.dart';

/// Whether a service would take [name] for a group. Bridges count bytes.
bool fitsGroupName(GroupNeeds needs, String name) => switch (needs.name) {
  _ when needs.maxName != null && utf8.encode(name).length > needs.maxName! =>
    false,
  GroupName.none => name.isEmpty,
  GroupName.required => name.isNotEmpty,
  GroupName.optional => true,
};

/// Fails with [FailReason.wrongInput] if a group with [people], called [name],
/// cannot be made. All of them have to be on the server of [bot].
void checkGroup(
  GroupNeeds needs,
  Iterable<String> people,
  String name, {
  required String bot,
}) {
  final server = bot.contains(':') ? bot.substring(bot.indexOf(':')) : '';
  if (people.length < needs.minPeople ||
      server.isEmpty ||
      people.any((id) => !id.startsWith('@') || !id.endsWith(server)) ||
      !fitsGroupName(needs, name)) {
    throw const BridgeFailure(FailReason.wrongInput);
  }
}
