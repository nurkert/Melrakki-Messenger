// SPDX-License-Identifier: AGPL-3.0-or-later
import '../store/mail_values.dart';

/// Names that folders usually have, as servers write them, for a server that
/// does not say what a folder is for.
const _names = {
  FolderRole.sent: [
    'sent', 'sent messages', 'sent items', 'sent mail', 'gesendet', //
    'gesendete objekte', 'gesendete elemente',
  ],
  FolderRole.trash: [
    'trash', 'deleted messages', 'deleted items', 'papierkorb', //
    'gel&apy-scht', 'gel&apy-schte objekte', 'gel&apy-schte elemente',
  ],
  FolderRole.archive: ['archive', 'archives', 'archiv'],
  FolderRole.junk: [
    'junk', 'spam', 'junk e-mail', 'junk-e-mail', 'spamverdacht', //
    'bulk mail',
  ],
  FolderRole.drafts: ['drafts', 'entw&apw-rfe'],
};

/// Gives each role that no folder has to the one with a usual name, if it lies
/// at the top or directly in the inbox.
List<ListedFolder> withUsualRoles(List<ListedFolder> listed) {
  final given = {for (final folder in listed) folder.role};
  final chosen = <ListedFolder, FolderRole>{};
  for (final MapEntry(key: role, value: names) in _names.entries) {
    if (given.contains(role)) continue;
    for (final name in names) {
      final found = listed.where(
        (folder) =>
            folder.role == null &&
            folder.canOpen &&
            !chosen.containsKey(folder) &&
            _nameOf(folder) == name,
      );
      if (found.isEmpty) continue;
      chosen[found.first] = role;
      break;
    }
  }
  return [
    for (final folder in listed)
      chosen[folder] == null
          ? folder
          : ListedFolder(
              path: folder.path,
              delimiter: folder.delimiter,
              role: chosen[folder],
              serverId: folder.serverId,
              canOpen: folder.canOpen,
            ),
  ];
}

String _nameOf(ListedFolder folder) {
  final path = folder.path.toLowerCase();
  final inbox = 'inbox${folder.delimiter ?? '/'}';
  return path.startsWith(inbox) ? path.substring(inbox.length) : path;
}
