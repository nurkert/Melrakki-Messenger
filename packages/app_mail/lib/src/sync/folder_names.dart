// SPDX-License-Identifier: AGPL-3.0-or-later
import '../server/imap.dart' show ImapSession;
import '../store/mail_values.dart';

/// Names that folders usually have, for a server that does not say what a folder
/// is for. The languages are those in which large mail programs make folders.
const _names = {
  FolderRole.sent: [
    'sent', 'sent messages', 'sent items', 'sent mail', 'gesendet', //
    'gesendete objekte', 'gesendete elemente', 'envoyés', 'messages envoyés',
    'éléments envoyés', 'enviados', 'elementos enviados', 'itens enviados',
    'inviati', 'posta inviata', 'inviata', 'verzonden', 'verzonden items',
    'verzonden berichten', 'wysłane', 'elementy wysłane', 'skickat',
    'sendte elementer', 'sendt', 'lähetetyt', 'odeslané', 'odeslaná pošta',
    'gönderilmiş öğeler', 'отправленные', 'надіслані', '送信済み', '已发送', '寄件備份',
  ],
  FolderRole.trash: [
    'trash', 'deleted messages', 'deleted items', 'papierkorb', //
    'gelöscht', 'gelöschte objekte', 'gelöschte elemente', 'corbeille',
    'éléments supprimés', 'papelera', 'elementos eliminados', 'lixeira',
    'itens excluídos', 'lixo', 'cestino', 'posta eliminata', 'prullenbak',
    'verwijderde items', 'kosz', 'elementy usunięte', 'papperskorgen',
    'borttaget', 'papirkurv', 'slettet post', 'roskakori', 'koš',
    'odstraněná pošta', 'çöp kutusu', 'silinmiş öğeler', 'корзина', 'удаленные',
    'удалённые', 'кошик', 'ゴミ箱', '已删除', '垃圾桶',
  ],
  FolderRole.archive: [
    'archive', 'archives', 'archiv', 'archivo', 'archivio', 'arquivo', //
    'archief', 'archiwum', 'arkiv', 'arkisto', 'arşiv', 'архив', 'архів',
    'アーカイブ', '归档', '封存',
  ],
  FolderRole.junk: [
    'junk', 'spam', 'junk e-mail', 'junk-e-mail', 'junk email', //
    'spamverdacht', 'bulk mail', 'unerwünscht', 'unerwünschte werbung',
    'courrier indésirable', 'indésirables', 'pourriel', 'correo no deseado',
    'no deseado', 'lixo eletrônico', 'lixo eletrónico', 'posta indesiderata',
    'indesiderata', 'ongewenste e-mail', 'ongewenste reclame', 'niechciane',
    'wiadomości-śmieci', 'skräppost', 'søppelpost', 'uønsket post',
    'uønsket mail', 'roskaposti', 'nevyžádaná pošta', 'gereksiz e-posta',
    'спам', 'нежелательная почта', '迷惑メール', '垃圾邮件', '垃圾郵件',
  ],
  FolderRole.drafts: [
    'drafts', 'entwürfe', 'brouillons', 'borradores', 'rascunhos', 'bozze', //
    'concepten', 'wersje robocze', 'szkice', 'utkast', 'kladder',
    'luonnokset', 'koncepty', 'rozepsané', 'taslaklar', 'черновики', 'чернетки',
    '下書き', '草稿',
  ],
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
  final path = ImapSession.readablePath(folder.path).toLowerCase();
  final inbox = 'inbox${folder.delimiter ?? '/'}';
  return path.startsWith(inbox) ? path.substring(inbox.length) : path;
}
