// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

final start = DateTime.utc(2026, 12, 1);

MailAccount inventedAccount([String who = 'anna']) => MailAccount(
  address: '$who@example.org',
  name: 'Name of $who',
  userName: '$who-user',
  incoming: MailServer(
    host: 'imap.$who.example.org',
    port: 993,
    security: TransportSecurity.tls,
  ),
  outgoing: MailServer(
    host: 'smtp.$who.example.org',
    port: 587,
    security: TransportSecurity.startTls,
  ),
  trustedServers: [TrustedServer('mx.$who.example.org')],
);

/// The bytes of a mail as a server has them: with the line in which it says
/// when and how it got it. [delivery] stands for that.
Uint8List inventedHead(
  int delivery, {
  String subject = 'Invented',
  String sender = 'bob@example.net',
  String? messageId,
  int filler = 0,
}) => utf8.encode(
  [
    'Received: from mail.example.net by mx.example.org with ESMTPS id $delivery',
    for (var i = 0; i < filler; i++)
      'X-Filler-$i: ${'${delivery * 31 + i}'.padRight(60, 'x')}',
    'From: Bob <$sender>',
    'To: Anna <anna@example.org>',
    'Subject: $subject',
    if (messageId != null) 'Message-ID: $messageId',
    '',
    '',
  ].join('\r\n'),
);

NewMail inventedMail(
  int delivery, {
  String subject = 'Invented',
  String sender = 'bob@example.net',
  String? messageId,
  String? providerId,
  DateTime? received,
  DateTime? written,
  int? size,
  int filler = 0,
  List<MailAddress> cc = const [],
}) {
  final head = inventedHead(
    delivery,
    subject: subject,
    sender: sender,
    messageId: messageId,
    filler: filler,
  );
  return NewMail(
    head: head,
    size: size ?? head.length + 100,
    received: received ?? start.add(Duration(minutes: delivery)),
    written: written,
    messageId: messageId,
    providerId: providerId,
    from: MailAddress.of(sender, 'Bob'),
    to: [MailAddress.of('anna@example.org', 'Anna')!],
    cc: cc,
    subject: subject,
  );
}

Matcher failsWith(AccountFailure failure, [RefusalReason? reason]) => throwsA(
  isA<AccountException>()
      .having((e) => e.failure, 'failure', failure)
      .having((e) => e.reason, 'reason', reason),
);

Matcher refuses([RefusalReason reason = RefusalReason.invalidInput]) =>
    failsWith(AccountFailure.refused, reason);

extension BoxForTests on MailBox {
  /// The number of the folder [path], which is added if it is missing. It counts
  /// as read to its end.
  Future<int> folder(
    String path, {
    FolderRole? role,
    int uidValidity = 1,
  }) async {
    final known = await folders();
    if (!known.any((folder) => folder.path == path)) {
      await setFolders([
        for (final folder in known)
          ListedFolder(path: folder.path, role: folder.role),
        ListedFolder(path: path, role: role),
      ]);
    }
    final id = (await folders()).firstWhere((f) => f.path == path).id;
    if (await openFolder(id, uidValidity)) {
      await applyNews(
        FolderNews(folderId: id, uidValidity: uidValidity, uidNext: 1),
      );
    }
    return id;
  }

  Future<void> arrive(
    int folderId,
    Map<int, NewMail> mails, {
    MailFlags flags = MailFlags.none,
    int uidValidity = 1,
  }) => applyNews(
    FolderNews(
      folderId: folderId,
      uidValidity: uidValidity,
      arrived: [
        for (final MapEntry(key: uid, value: mail) in mails.entries)
          ArrivedMail(uid, flags, mail),
      ],
    ),
  );

  /// The subjects of all pages of a folder.
  Future<List<String>> subjects(int folderId, {int limit = 50}) async {
    final result = <String>[];
    MailCursor? after;
    do {
      final page = await this.page(folderId, after: after, limit: limit);
      result.addAll(page.mails.map((one) => one.mail.subject));
      after = page.next;
    } while (after != null);
    return result;
  }
}
