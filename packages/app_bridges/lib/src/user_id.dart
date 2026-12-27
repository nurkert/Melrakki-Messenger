// SPDX-License-Identifier: AGPL-3.0-or-later

/// The two parts of the full Matrix ID [id], or null if it cannot be one. Only
/// ASCII that can be seen gets through, so that no ID looks like another one
/// because of a sign without a width or a letter of another script.
({String name, String server})? partsOfUserId(String id) {
  if (id.length > 255) return null;
  final match = _userId.firstMatch(id);
  return match == null ? null : (name: match[1]!, server: match[2]!);
}

final _userId = RegExp(
  r'^@([!-9;-~]+):((?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:.]+\])(?::[0-9]{1,5})?)$',
);
