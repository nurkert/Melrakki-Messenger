// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Conversations with many mails: what the user does with all of them is done
// for all or for none, also if the vault closes in the middle. How long it takes
// is measured by `benchmark/large_talk.dart`.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

void main() {
  const count = 300;
  late MailStorage storage;
  late VaultMailDesk desk;
  late MailBox box;
  var ahead = Duration.zero;

  Future<void> open() async {
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      now: () => DateTime.now().add(ahead),
    );
    box = desk.boxOf(desk.accounts.single.id);
  }

  /// Places that no list shows, because a move away from them waits.
  Future<int> leaving() async {
    final places = await box.placesOfAll([
      for (var after = 0; after < count; after += 200)
        for (final mail in await box.allMails(after: after)) mail.id,
    ]);
    return places.values.expand((all) => all).where((p) => p.isLeaving).length;
  }

  Future<void> close() async {
    await desk.close();
    await storage.closeAll();
  }

  setUp(() async {
    ahead = Duration.zero;
    // So that what the user does with all of them takes several steps.
    final before = MailBox.shownAtOnce;
    MailBox.shownAtOnce = 50;
    addTearDown(() => MailBox.shownAtOnce = before);
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX', role: FolderRole.inbox);
    await box.folder('Trash', role: FolderRole.trash);
    await box.arrive(inbox, {
      for (var i = 1; i <= count; i++)
        i: Letter(
          from: 'Bob <bob@example.com>',
          id: '$i@x',
          subject: 'Number $i',
        ).toMail(i),
    });
    await store.close();
    await storage.closeAll();
    await open();
    addTearDown(() => desk.close());
  });

  test(
    'an undo is done for all mails, however soon the vault closes',
    () async {
      for (final turns in [0, 1, 5, 25, 100]) {
        final talk = await desk.openTalk(desk.talks.single.id);
        final step = await talk.putAway(MailShelf.trash);
        expect(await box.entries(), hasLength(count));
        final back = step.takeBack().then(
          (_) => true,
          onError: (Object _) => false,
        );
        for (var i = 0; i < turns; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        await close();
        final isDone = await back;
        await open();
        expect(
          await box.entries(),
          hasLength(isDone ? 0 : count),
          reason: 'after $turns turns',
        );
        await box.regrouped;
        await box.allShown;
        await desk.readNow();
        if (isDone) {
          expect(desk.talks.single.count, count);
          expect(await leaving(), 0);
        } else {
          expect(desk.talks, isEmpty);
          await box.undo([
            for (final one in await box.entries())
              (id: one.id, mail: one.mailId, back: one.work as MoveWork),
          ]);
          await box.allShown;
          await desk.readNow();
        }
      }
    },
  );

  test(
    'the rest shows after the next start if the vault closes before',
    () async {
      final folders = {for (final f in await box.folders()) f.path: f.id};
      final work = MoveWork(from: folders['INBOX'], to: folders['Trash']);
      final mails = [
        for (var after = 0; after < count; after += 200)
          for (final mail in await box.allMails(after: after)) mail.id,
      ];

      /// What is in the vault, with nobody who works on it.
      Future<int> stored() => storage.inspect(
        'mail_1',
        (db) async =>
            (await db.query('places', where: 'is_leaving = 1')).length,
      );

      final ids = await box.enqueue([for (final id in mails) (id, work)]);
      // Nothing more begins from here on.
      await box.close();
      await close();
      // The first ones went within the step itself, and some were left.
      expect(await stored(), inInclusiveRange(50, count - 1));
      await open();
      expect(await box.entries(), hasLength(count));
      await box.regrouped;
      await box.allShown;
      await desk.readNow();
      expect(desk.talks, isEmpty);
      expect(await leaving(), count);

      await box.undo([
        for (final (i, id) in ids.indexed)
          (
            id: id,
            mail: mails[i],
            back: MoveWork(from: work.to, to: work.from, most: 1),
          ),
      ]);
      await box.close();
      await close();
      expect(await stored(), inInclusiveRange(1, count - 50));
      await open();
      expect(await box.entries(), isEmpty);
      await box.regrouped;
      await box.allShown;
      await desk.readNow();
      expect(await leaving(), 0);
      expect(desk.talks.single.count, count);
    },
  );

  test('an undo that comes before all show what it undoes', () async {
    final talk = await desk.openTalk(desk.talks.single.id);
    final step = await talk.putAway(MailShelf.trash);
    await step.takeBack();
    await box.allShown;
    await desk.readNow();
    expect(await box.entries(), isEmpty);
    expect(await leaving(), 0);
    expect((desk.talks.single.count, desk.talks.single.unread), (count, count));
  });

  test('all are marked as read once, whatever happens meanwhile', () async {
    var talk = await desk.openTalk(desk.talks.single.id);
    await talk.markRead();
    // The list changes, and the screen says again that it was seen.
    await talk.markRead();
    expect(await box.entries(), hasLength(count));
    await close();
    await open();
    talk = await desk.openTalk(desk.talks.single.id);
    await talk.markRead();
    await box.regrouped;
    await box.allShown;
    await desk.readNow();
    expect(desk.talks.single.unread, 0);
    expect(await box.entries(), hasLength(count));
    // What is unread again can be read again.
    await talk.markUnread();
    expect(desk.talks.single.unread, 1);
    await desk.openTalk(desk.talks.single.id).then((one) => one.markRead());
    expect(desk.talks.single.unread, 0);
  });

  test('a mark that waits counts before it shows', () async {
    final id = (await box.conversations.page()).conversations.single.id;
    Future<int> unread() async =>
        (await box.conversations.brief(id, isUnread: true)).length;
    expect(await unread(), count);
    final ids = [
      for (final one in await box.conversations.brief(id)) one.cursor.id,
    ];
    const seen = FlagWork(add: MailFlags.seen);
    await box.enqueue([for (final id in ids) (id, seen)]);
    // Not all of them can show it yet.
    expect(await unread(), 0);
    await box.enqueue([
      for (final id in ids) (id, const FlagWork(remove: MailFlags.seen)),
    ]);
    await box.allShown;
    expect(await unread(), count);
  });

  test('only what was seen is marked, and only of whom it is asked', () async {
    final folder = (await box.folders()).firstWhere((f) => f.path == 'INBOX');
    final talk = await desk.openTalk(desk.talks.single.id);
    await box.arrive(folder.id, {
      count + 1: const Letter(
        from: 'Bob <bob@example.com>',
        id: 'late@x',
        subject: 'Late',
      ).toMail(count + 1),
    });
    await talk.markRead(whose: (from) => from?.address != 'bob@example.com');
    expect(await box.entries(), isEmpty);
    await talk.markRead(upTo: talk.mails[1].id);
    expect(await box.entries(), hasLength(count - 1));
    await box.allShown;
    await desk.readNow();
    expect(desk.talks.single.unread, 2);
  });

  test('a long queue keeps no mail from being sent', () async {
    final talk = await desk.openTalk(desk.talks.single.id);
    await talk.markRead();
    expect(await box.nextDue(ofSending: true), isNull);
    await desk.write(
      accountId: desk.accounts.single.id,
      to: ['lena@example.net'],
      subject: 'Hut',
      text: 'Friday',
    );
    final due = (await box.nextDue(ofSending: true))!;
    expect((await box.sends()).single.due, due);
    expect(await box.nextDue(ofSending: false), isNot(due));
    await box.sendWithoutWaiting();
    final [send] = await box.readyEntries(ofSending: true, limit: 200);
    expect(send.work, isA<SendWork>());
    final others = await box.readyEntries(ofSending: false, limit: 1000);
    expect(others, isNotEmpty);
    expect(others.every((one) => one.work is FlagWork), isTrue);
  });

  test(
    'what is put away is not found any more, and after an undo it is',
    () async {
      Future<int> found() async {
        final hits = <String>{};
        MailSearchCursor? after;
        do {
          final page = await desk.search.find(
            SearchQuery('Number'),
            after: after,
          );
          hits.addAll([for (final hit in page.hits) hit.mail.id]);
          after = page.next;
        } while (after != null);
        return hits.length;
      }

      Future<void> ready() => comes('the index is ready', () async {
        if (desk.search.status.readiness != SearchReadiness.ready) return false;
        return await box.words.countDue() == 0;
      });

      // While the index learns of all these mails for the first time.
      final talk = await desk.openTalk(desk.talks.single.id);
      final step = await talk.putAway(MailShelf.trash);
      await Future.wait([box.allShown, ready()]);
      expect(await found(), 0);
      await step.takeBack();
      await Future.wait([box.allShown, ready()]);
      expect(await found(), count);
      await desk.readNow();
      // Also if the vault closes before all show it.
      await (await desk.openTalk(desk.talks.single.id))
          .putAway(MailShelf.trash);
      await close();
      await open();
      await box.regrouped;
      await Future.wait([box.allShown, ready()]);
      expect(await found(), 0);
      // The server has done it, once the time to undo is over, and then deletes
      // them for good.
      ahead = const Duration(minutes: 1);
      final inbox = (await box.folders()).firstWhere((f) => f.path == 'INBOX');
      for (final entry in await box.entries()) {
        await box.begin([entry.id]);
        final [place] = await box.placesOf(entry.mailId);
        await box.settle(
          entry.id,
          EntryDone(
            news: [
              FolderNews(
                folderId: inbox.id,
                uidValidity: place.uidValidity,
                gone: [(place.uid, place.uid)],
              ),
            ],
          ),
        );
      }
      await box.forgetLost(DateTime.now().add(const Duration(days: 1)));
      expect(await box.allMails(), isEmpty);
      await ready();
      expect(await box.words.gone(), isEmpty);
      expect(await found(), 0);
    },
  );
}
