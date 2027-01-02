// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'mail_entries.dart';
import 'mail_limits.dart';
import 'mail_values.dart';

typedef Row = Map<String, Object?>;

/// For `IN (SELECT value FROM json_each(?))`, whose length has no limit.
String idList(Iterable<int> ids) => jsonEncode([...ids]);

/// As it is in the columns `to_people`, `cc_people` and `blind_people`.
String peopleText(List<MailAddress> people) => jsonEncode([
  for (final one in people) [one.address, one.name],
]);

List<MailAddress> _peopleIn(Object? text) => [
  for (final one in jsonDecode(text! as String) as List<Object?>)
    if (one case [final String address, final String name])
      ?MailAddress.of(address, name),
];

DateTime? _timeIn(Object? millis) =>
    millis == null ? null : timeOf(millis as int);

Row rowOfMail(NewMail mail, int received) => {
  'received_at': received,
  'written_at': claimedMillisOf(mail.written),
  'size': mail.size,
  'message_id': mail.messageId,
  'provider_id': mail.providerId,
  'from_address': mail.from?.address,
  'from_name': mail.from?.name,
  'to_people': peopleText(mail.to),
  'cc_people': peopleText(mail.cc),
  'people_count': mail.peopleCount,
  'subject': mail.subject,
};

/// By which rules the header block of a mail was read. Those with an older
/// number are read once more, see `MailBox`:
///
/// 1. An address can be longer, and a `From` need not be written well to say
///    whose the mail is.
/// 2. A newsletter is from its sender and no list, and programs are known.
/// 3. Programs are known by more signs.
///
/// Below zero nobody could read it in time, and it is how often that is still
/// tried.
const headRules = 3;
const lateTries = 2;

Row rowOfLinks(int mailId, MailLinks links) => {
  'read_with': links.isLate ? -lateTries : headRules,
  'mail_id': mailId,
  'refs': jsonEncode(links.references),
  'list_id': links.listId,
  'list_name': links.listName,
  'answers_to': jsonEncode(links.answersTo),
  'is_machine_made': links.isMachineMade ? 1 : 0,
};

/// A list of texts, as it is in the columns `refs` and `answers_to`.
List<String> textsIn(Object? json) => json == null
    ? const []
    : [
        for (final one in jsonDecode(json as String) as List<Object?>)
          one! as String,
      ];

/// The addresses in `to_people` or `cc_people`.
List<MailAddress> peopleIn(Object? json) => _peopleIn(json);

/// What each folder is for, by its number. What the user has chosen counts first,
/// and no two have the same one. [rows] are all folders, by their paths.
Map<int, FolderRole?> rolesIn(List<Row> rows) {
  FolderRole? named(Object? name) => FolderRole.values.asNameMap()[name];
  final taken = {
    for (final row in rows)
      if (named(row['chosen_role']) case final role?) role,
  };
  return {
    for (final row in rows)
      row['id']! as int: switch ((
        named(row['chosen_role']),
        named(row['role']),
      )) {
        (final chosen?, _) => chosen,
        (_, final role?) when taken.add(role) => role,
        _ => null,
      },
  };
}

/// What a list shows for a mail that is in several folders at once: of two
/// places an unread one counts.
MailFlags bothFlags(MailFlags a, MailFlags b) =>
    (a + b) - MailFlags.fromBits(~(a.bits & b.bits) & MailFlags.seen.bits);

StoredMail mailIn(Row row) => StoredMail(
  id: row['id']! as int,
  received: timeOf(row['received_at']! as int),
  written: _timeIn(row['written_at']),
  size: row['size']! as int,
  messageId: row['message_id'] as String?,
  providerId: row['provider_id'] as String?,
  from: switch (row['from_address']) {
    final String address => MailAddress.of(
      address,
      row['from_name'] as String? ?? '',
    ),
    _ => null,
  },
  to: _peopleIn(row['to_people']),
  cc: _peopleIn(row['cc_people']),
  blind: row['blind_people'] == null
      ? const []
      : _peopleIn(row['blind_people']),
  peopleCount: row['people_count']! as int,
  subject: row['subject']! as String,
  preview: row['preview'] as String?,
  attachments: row['attachments'] as int?,
  verdict: switch (row['verdict']) {
    final String result => SenderVerdict(
      VerdictResult.values.byName(result),
      basis: VerdictBasis.values.asNameMap()[row['verdict_basis']],
      domain: row['verdict_domain'] as String?,
      reasons: [
        for (final name in textsIn(row['verdict_reasons']))
          ?VerdictReason.values.asNameMap()[name],
      ],
      covered: textsIn(row['verdict_covered']),
      checked: timeOf(row['verdict_at']! as int),
      wasAskedFor: row['verdict_asked_for'] == 1,
    ),
    _ => null,
  },
  wasSent: row['was_sent'] == 1,
);

/// [again] is when to look once more, if something was missing.
Row rowOfVerdict(SenderVerdict verdict, {DateTime? again}) => {
  'verdict': verdict.result.name,
  'verdict_basis': verdict.basis?.name,
  'verdict_domain': verdict.domain,
  'verdict_reasons': jsonEncode([for (final one in verdict.reasons) one.name]),
  'verdict_covered': jsonEncode([...verdict.covered]),
  'verdict_at': millisOf(verdict.checked),
  'verdict_asked_for': verdict.wasAskedFor ? 1 : 0,
  'check_due': again == null ? null : millisOf(again),
};

MailPlace placeIn(Row row) => MailPlace(
  folderId: row['folder_id']! as int,
  uidValidity: row['uid_validity']! as int,
  uid: row['uid']! as int,
  flags: MailFlags.fromBits(row['flags']! as int),
  shownFlags: MailFlags.fromBits(row['shown_flags']! as int),
  isLeaving: row['is_leaving'] == 1,
);

Row rowOfPart(int mailId, int position, MailPart part) => {
  'mail_id': mailId,
  'position': position,
  'path': part.path,
  'type': part.type,
  'name': part.name,
  'size': part.size,
  'content_id': part.contentId,
  'is_inline': part.isInline ? 1 : 0,
};

MailPart partIn(Row row) => MailPart(
  path: row['path']! as String,
  type: row['type']! as String,
  name: row['name']! as String,
  size: row['size']! as int,
  contentId: row['content_id'] as String?,
  isInline: row['is_inline'] == 1,
);

Row rowOfIdentity(MailIdentity identity) => {
  'address': identity.address,
  'name': identity.name,
  'reply_to': identity.answersTo,
  'signature': identity.signature,
};

MailIdentity identityIn(Row row) => MailIdentity(
  id: row['id']! as String,
  address: row['address']! as String,
  name: row['name']! as String,
  answersTo: row['reply_to'] as String?,
  signature: row['signature']! as String,
  isDefault: row['is_default'] == 1,
);

Row rowOfAccount(MailAccount account) => {
  'address': account.address,
  'name': account.name,
  'user_name': account.userName,
  'out_user_name': account.outgoingUserName,
  for (final (place, server) in [
    ('in', account.incoming),
    ('out', account.outgoing),
  ]) ...{
    '${place}_host': server.host,
    '${place}_port': server.port,
    '${place}_security': server.security.name,
  },
  'sign_in': account.signIn.name,
  'sent_copy': account.sentCopy.name,
  'trusted_servers': jsonEncode([
    for (final server in account.trustedServers)
      [server.name, server.receivedAbove],
  ]),
  'answered_servers': jsonEncode([
    for (final MapEntry(key: name, value: until)
        in account.answeredServers.entries)
      [name, if (until != null) millisOf(until)],
  ]),
  'has_old_verdicts': account.hasOldVerdicts ? 1 : 0,
  'checks_senders': account.checksSenders ? 1 : 0,
};

MailAccount accountIn(Row row) {
  MailServer server(String place) => MailServer(
    host: row['${place}_host']! as String,
    port: row['${place}_port']! as int,
    security: TransportSecurity.values.byName(
      row['${place}_security']! as String,
    ),
  );
  return MailAccount(
    id: row['id']! as String,
    address: row['address']! as String,
    name: row['name']! as String,
    userName: row['user_name']! as String,
    outgoingUserName: row['out_user_name'] as String?,
    incoming: server('in'),
    outgoing: server('out'),
    signIn: SignInKind.values.byName(row['sign_in']! as String),
    sentCopy: SentCopy.values.byName(row['sent_copy']! as String),
    trustedServers: [
      for (final server
          in jsonDecode(row['trusted_servers']! as String) as List<Object?>)
        if (server case [final String name, final int above])
          TrustedServer(name, receivedAbove: above),
    ],
    answeredServers: {
      for (final server
          in jsonDecode(row['answered_servers']! as String) as List<Object?>)
        ...switch (server) {
          [final String name] => {name: null},
          [final String name, final int until] => {name: timeOf(until)},
          _ => const {},
        },
    },
    hasOldVerdicts: row['has_old_verdicts'] == 1,
    checksSenders: row['checks_senders'] == 1,
  );
}

/// The names of the kinds of work in the database.
abstract final class EntryKind {
  static const flags = 'flags';
  static const move = 'move';
  static const send = 'send';
  static const upload = 'upload';

  static const all = {flags, move, send, upload};
}

Row rowOfWork(EntryWork work) => switch (work) {
  FlagWork(:final add, :final remove) => {
    'kind': EntryKind.flags,
    'add_flags': add.bits,
    'remove_flags': remove.bits,
  },
  MoveWork(:final from, :final to, :final add, :final remove, :final most) => {
    'kind': EntryKind.move,
    'most': most,
    'from_folder': from,
    'to_folder': to,
    'add_flags': add.bits,
    'remove_flags': remove.bits,
  },
  SendWork(:final sender, :final recipients, :final about) => {
    'kind': EntryKind.send,
    'sender': sender,
    'recipients': jsonEncode(recipients),
    'about_mail': about?.mailId,
    'about_flags': about?.flags.bits,
    'add_flags': 0,
    'remove_flags': 0,
  },
  UploadWork(:final to, :final flags) => {
    'kind': EntryKind.upload,
    'to_folder': to,
    'add_flags': flags.bits,
    'remove_flags': 0,
  },
};

MailEntry entryIn(Row row) {
  final add = MailFlags.fromBits(row['add_flags']! as int);
  final remove = MailFlags.fromBits(row['remove_flags']! as int);
  final to = row['to_folder'] as int?;
  return MailEntry(
    id: row['id']! as int,
    isByContent: row['by_content'] == 1,
    mailId: row['mail_id']! as int,
    work: switch (row['kind']) {
      EntryKind.flags => FlagWork(add: add, remove: remove),
      EntryKind.move => MoveWork(
        from: row['from_folder'] as int?,
        to: to,
        add: add,
        remove: remove,
        most: row['most'] as int?,
      ),
      EntryKind.send => SendWork(
        sender: row['sender']! as String,
        recipients: [
          for (final one
              in jsonDecode(row['recipients']! as String) as List<Object?>)
            one! as String,
        ],
        about: switch ((row['about_mail'], row['about_flags'])) {
          (final int mailId, final int flags) => (
            mailId: mailId,
            flags: MailFlags.fromBits(flags),
          ),
          _ => null,
        },
      ),
      EntryKind.upload => UploadWork(to: to, flags: add),
      // Of a newer version of the app, which the steps refuse before.
      _ => throw StateError('an unknown kind of entry'),
    },
    state: EntryState.values.byName(row['state']! as String),
    due: timeOf(row['due_at']! as int),
    tries: row['tries']! as int,
    problem: EntryProblem.values.asNameMap()[row['problem']],
    places: [
      if (row['places'] case final String text)
        for (final place in jsonDecode(text) as List<Object?>)
          if (place case [
            final int folderId,
            final int uidValidity,
            final int uid,
            final int flags,
          ])
            MailPlace(
              folderId: folderId,
              uidValidity: uidValidity,
              uid: uid,
              flags: MailFlags.fromBits(flags),
              shownFlags: MailFlags.fromBits(flags),
              isLeaving: false,
            ),
    ],
  );
}

String placesText(List<MailPlace> places) => jsonEncode([
  for (final place in places)
    [place.folderId, place.uidValidity, place.uid, place.flags.bits],
]);
