// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';

import 'invented.dart';
import 'mail_storage.dart';

/// Not the one that [prepare] begins with.
const otherMailbox = 'imap.example.net anna';

final killedAt = start.add(const Duration(days: 20));
const _workplace = WorkplaceProfile(KeptDays.seven);

/// Opens the store as each kind of write needs it, also to look at it after.
Future<MailStore> openFor(String write, MailStorage storage) =>
    write == 'dropOld' || write == 'dropOldAtStart'
    ? storage.openStore(
        profile: _workplace,
        // From the second mail on.
        oldest: start.add(Duration(minutes: write == 'dropOld' ? 0 : 2)),
        now: () => killedAt,
      )
    : storage.openStore(now: () => killedAt);

/// What is there before each write.
Future<void> prepare(MailStorage storage) async {
  final store = await storage.openStore(now: () => killedAt);
  final account = await store.addAccount(inventedAccount());
  storage.writeSecret(account.id, 'invented');
  final box = await store.box(account.id);
  await box.belongTo('imap.example.org anna');
  await box.saveIdentity(MailIdentity(address: 'anna@example.org'));
  await box.saveIdentity(MailIdentity(address: 'anna2@example.org'));
  final inbox = await box.folder('INBOX');
  await box.folder('Archive', role: FolderRole.archive);
  final mails = {
    for (var i = 1; i <= 8; i++) i: inventedMail(i, subject: '$i'),
  };
  await box.arrive(inbox, mails);
  for (final i in [1, 2, 8]) {
    await box.saveRaw(i, _bytesOf(mails[i]!));
  }
  await box.saveContent(
    1,
    preview: 'before',
    parts: [MailPart(path: '2', type: 'image/png', size: 1)],
  );
  await box.checks.rest(3);
  await box.saveVerdict(
    6,
    SenderVerdict(VerdictResult.unverified, checked: start),
  );
  await box.conversations.joinLanes(4, 5);
  // The numbers of the entries are 1 to 5.
  await box.enqueue([
    (1, const FlagWork(add: MailFlags.seen)),
    (2, MoveWork(from: inbox, to: inbox + 1)),
    (3, const FlagWork(add: MailFlags.seen)),
    (4, const FlagWork(add: MailFlags.seen)),
  ]);
  final outgoing = inventedMail(20, subject: 'outgoing', received: killedAt);
  await box.send(outgoing, _bytesOf(outgoing), _toBob);
  await box.begin([3, 4]);
  await box.settle(3, const EntryFailed(EntryProblem.refused));
  await box.settle(4, const EntryUnknown(EntryProblem.noConnection));
  // Mail 8 is lost.
  await box.applyNews(
    FolderNews(folderId: inbox, uidValidity: 1, gone: [(8, 8)], uidNext: 9),
  );
  // Two addresses as one conversation.
  await box.arrive(inbox + 1, {
    for (final (i, local) in ['info', 'news'].indexed)
      i + 1: inventedMail(30 + i, sender: '$local@example.com'),
  });
  // Somebody has looked into the archive.
  final old = inventedMail(40, subject: 'old');
  await box.applyNews(
    FolderNews(
      folderId: inbox + 1,
      uidValidity: 1,
      arrived: [ArrivedMail(9, MailFlags.none, old)],
      isLook: true,
    ),
  );
  // One whose headers could not be read in time.
  final late = inventedMail(41, subject: 'late');
  await box.arrive(inbox, {
    41: NewMail(
      head: late.head,
      size: late.size,
      // Before all others, so that its conversation stands at the end.
      received: start,
      links: const MailLinks.late(),
    ),
  });
  await store.close();
  await storage.closeAll();
}

final _toBob = SendWork(
  sender: 'anna@example.org',
  recipients: ['bob@example.net'],
);

/// In more than one piece.
Stream<List<int>> _bytesOf(NewMail mail) =>
    Stream.fromIterable([mail.head, List.filled(100, 65)]);

FolderNews _news(int folder) => FolderNews(
  folderId: folder,
  uidValidity: 1,
  gone: [(5, 6)],
  arrived: [
    for (var i = 11; i < 14; i++)
      ArrivedMail(i, MailFlags.none, inventedMail(i, subject: '$i')),
    ArrivedCopy(14, MailFlags.none, 7),
  ],
  flags: {1: MailFlags.seen, 7: MailFlags.seen},
  uidNext: 15,
  modSeq: 99,
);

typedef MailWrite = Future<void> Function(MailStore store, MailBox box);

/// Every kind of write, by the method and, where it does different things, by
/// what it does. `killed_test.dart` fails if a method is missing.
final mailWrites = <String, MailWrite>{
  'hideLost': (_, box) => box.hideLost({8}),
  'showLooked': (_, box) => box.showLooked(2, [9]),
  // The steps of all three files are in these.
  'addAccount': (store, _) async {
    final added = await store.addAccount(inventedAccount('ben'));
    await store.box(added.id);
  },
  'saveAccount': (store, _) async {
    final [old] = await store.accounts();
    await store.saveAccount(
      MailAccount(
        id: old.id,
        address: 'new@example.org',
        name: 'New',
        userName: 'new',
        incoming: old.outgoing,
        outgoing: old.incoming,
      ),
    );
  },
  'removeAccount': (store, box) => store.removeAccount(box.accountId),
  'dropOld': (store, _) => store.dropOld(start.add(const Duration(minutes: 7))),
  // While it opens, see [openFor].
  'dropOldAtStart': (_, _) async {},
  'saveIdentity': (_, box) => box.saveIdentity(
    // Everything that was from him is the user's own then, which is written down
    // in another file.
    MailIdentity(address: 'bob@example.net', isDefault: true),
  ),
  'removeIdentity': (_, box) async =>
      box.removeIdentity((await box.identities()).first.id),
  'setFolders': (_, box) => box.setFolders([
    ListedFolder(path: 'INBOX', role: FolderRole.inbox),
    ListedFolder(path: 'Sent', role: FolderRole.sent),
    ListedFolder(path: 'Trash', role: FolderRole.trash),
  ]),
  'chooseRole': (_, box) => box.chooseRole(1, FolderRole.archive),
  'belongTo': (_, box) => box.belongTo(otherMailbox),
  'openFolder': (_, box) => box.openFolder(1, 2),
  'applyNews': (_, box) => box.applyNews(_news(1)),
  'saveContent': (_, box) => box.saveContent(
    1,
    preview: 'after',
    parts: [
      MailPart(path: '3', type: 'image/png', size: 1),
      MailPart(path: '4', type: 'image/png', size: 1),
    ],
  ),
  'saveVerdict': (_, box) =>
      box.saveVerdict(1, SenderVerdict(VerdictResult.failed, checked: start)),
  'saveVerdictAfter': (_, box) => box.saveVerdictAfter(
    null,
    1,
    SenderVerdict(VerdictResult.failed, checked: start),
  ),
  'forgetVerdicts': (_, box) => box.checks.forgetVerdicts(),
  'wakeResting': (_, box) => box.checks.wakeResting(),
  'rest': (_, box) => box.checks.rest(2),
  'lookAgain': (_, box) => box.checks.lookAgain(3),
  'readLate': (_, box) => box.readLate(),
  'saveRaw': (_, box) =>
      box.saveRaw(4, _bytesOf(inventedMail(4, subject: '4'))),
  'savePart': (_, box) => box.savePart(4, '1', Stream.value([1, 2, 3])),
  'enqueue': (_, box) => box.enqueue([
    (5, const FlagWork(add: MailFlags.seen)),
    (6, const MoveWork(from: 1, to: 2)),
  ]),
  'send': (_, box) {
    final mail = inventedMail(30, subject: 'new', received: killedAt);
    return box.send(mail, _bytesOf(mail), _toBob);
  },
  'sendWithoutWaiting': (_, box) => box.sendWithoutWaiting(),
  'begin': (_, box) => box.begin([1, 5]),
  'settle': (_, box) => box.settle(
    4,
    EntryDone(news: [_news(1)], next: const [UploadWork(to: 2)]),
  ),
  'retry': (_, box) => box.retry(3),
  'cancel': (_, box) => box.cancel([1, 2]),
  // One that waits, and one that is done.
  'undo': (_, box) => box.undo([
    (id: 2, mail: 2, back: const MoveWork(from: 2, to: 1, most: 1)),
    (id: 99, mail: 6, back: const MoveWork(from: 2, to: 1, most: 1)),
  ]),
  'forgetLost': (_, box) => box.forgetLost(killedAt),
  'nameConversation': (_, box) => box.conversations.nameConversation(1, 'X'),
  'nameLane': (_, box) => box.conversations.nameLane(1, 'X'),
  'joinLanes': (_, box) => box.conversations.joinLanes(1, 3),
  'separateLanes': (_, box) => box.conversations.separateLanes(4),
  'join': (_, box) async {
    final [one, other, ...] = (await box.conversations.page()).conversations;
    await box.conversations.join([one.id, other.id]);
  },
  'separate': (_, box) async => box.conversations.separate(
    (await box.conversations.page()).conversations
        .firstWhere((one) => one.addresses.length > 1)
        .id,
  ),
  'separateOne': (_, box) async {
    final one = (await box.conversations.page()).conversations.firstWhere(
      (one) => one.addresses.length > 1,
    );
    await box.conversations.separateOne(one.id, one.addresses.first);
  },
  'rename': (_, box) => box.conversations.rename(1, 'X'),
  'keepApart': (_, box) => box.conversations.keepApart({'x'}),
  'restore': (_, box) async {
    final [one, other, ...] = (await box.conversations.page()).conversations;
    final before = await box.conversations.join([one.id, other.id]);
    await box.conversations.restore(before);
  },
  'rebuildConversations': (_, box) => box.conversations.rebuildConversations(),
};
