// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/search/word_feed.dart' show WordTimes;

import 'invented.dart';
import 'mail_storage.dart';
import 'talks.dart';
import 'waiting.dart';

/// Mailboxes without a server behind a real desk, of which the words can be
/// found.
final class SearchWorld {
  SearchWorld(this.storage, this.times);

  final MailStorage storage;
  final WordTimes times;
  late VaultMailDesk desk;
  final _uids = <int, int>{};
  var _delivery = 0;

  MailSearch get search => desk.search;

  static Future<SearchWorld> begin(
    MailStorage storage, {
    List<String> people = const ['anna'],
    WordTimes times = const WordTimes(),
  }) async {
    final world = SearchWorld(storage, times);
    final store = await storage.openStore();
    for (final who in people) {
      final box = await store.box(
        (await store.addAccount(inventedAccount(who))).id,
      );
      for (final (path, role) in [
        ('INBOX', FolderRole.inbox),
        ('Trash', FolderRole.trash),
        ('Junk', FolderRole.junk),
      ]) {
        await box.folder(path, role: role);
      }
    }
    await store.close();
    await storage.closeAll();
    await world.open();
    return world;
  }

  /// Without a password it asks no server.
  Future<void> open() async => desk =
      await VaultMailDesk.open(
          databases: storage,
          profile: const PersonalProfile(),
          wordTimes: times,
          now: () => DateTime.now().add(ahead),
        )
        ..tidyWhen(() => isQuiet);

  /// Nobody uses the app.
  bool isQuiet = true;

  /// How far the clock of the desk is ahead.
  Duration ahead = Duration.zero;

  Future<void> close() async {
    await desk.close();
    await storage.closeAll();
  }

  MailBox box([int account = 0]) => desk.boxOf(desk.accounts[account].id);

  Future<int> folder(String path, {int account = 0}) async =>
      (await box(account).folders()).firstWhere((one) => one.path == path).id;

  /// A mail arrives, and its text is read.
  Future<int> mail(
    String subject, {
    String words = '',
    String from = 'Bob <bob@example.net>',
    List<String> files = const [],
    String path = 'INBOX',
    int account = 0,
    DateTime? received,
    bool isRead = true,
  }) async {
    final box = this.box(account);
    final id = await folder(path, account: account);
    final uid = _uids[id] = (_uids[id] ?? 0) + 1;
    await box.arrive(id, {
      uid: Letter(
        from: from,
        subject: subject,
      ).toMail(++_delivery, received: received),
    });
    final mail = (await box.allMails(after: _last[account] ?? 0)).last.id;
    _last[account] = mail;
    if (!isRead) return mail;
    await box.saveContent(
      mail,
      preview: words,
      words: words,
      parts: [
        for (final (i, name) in files.indexed)
          MailPart(
            path: '${i + 2}',
            type: 'application/pdf',
            name: name,
            size: 9,
          ),
      ],
    );
    return mail;
  }

  final _last = <int, int>{};

  /// It is in no folder any more, and nobody waits for it.
  Future<void> delete(Set<int> mails, {int account = 0}) async {
    final box = this.box(account);
    for (final mail in mails) {
      for (final place in await box.placesOf(mail)) {
        await box.applyNews(
          FolderNews(
            folderId: place.folderId,
            uidValidity: place.uidValidity,
            gone: [(place.uid, place.uid)],
          ),
        );
      }
    }
    await box.forgetLost(DateTime.now().add(const Duration(minutes: 1)));
  }

  /// The index knows all that there is.
  Future<void> ready() => comes('the index is ready', () async {
    if (search.status.readiness != SearchReadiness.ready) return false;
    for (final account in desk.accounts) {
      if (await desk.boxOf(account.id).words.countDue() > 0) return false;
    }
    return true;
  }, state: () => '${search.status.readiness}');

  /// The files were written anew since mails were deleted.
  Future<void> tidy([int account = 0]) => comes(
    'the files are written anew',
    () async => !await box(account).words.hasCopies(),
  );

  Future<List<MailHit>> hits(String text) async =>
      (await search.find(SearchQuery(text))).hits;

  /// The subjects of what is found.
  Future<List<String>> found(String text) async => [
    for (final hit in await hits(text)) hit.mail.subject,
  ];
}
