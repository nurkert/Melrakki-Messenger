// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/talks/kept_talks.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

/// The conversations that the user keeps at the top and at the end of the list.
void main() {
  late MailStorage storage;
  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
  });

  group('in the vault', () {
    late MailStore store;
    late MailBox box;
    late int inbox;
    var uid = 0;

    setUp(() async {
      store = await storage.openStore();
      addTearDown(() => store.close());
      box = await store.box((await store.addAccount(inventedAccount())).id);
      inbox = await box.folder('INBOX', role: FolderRole.inbox);
      uid = 0;
    });

    Future<void> arrive(String from) =>
        box.arrive(inbox, {++uid: Letter(from: from).toMail(uid)});
    Future<void> goAll() async {
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, uid)]),
      );
      await box.forgetLost(DateTime(2100));
    }

    Future<int> withPerson(String address) async =>
        (await box.conversations.withPerson(address))!.id;

    test('each has one place, and the last one counts', () async {
      await arrive('Bob <bob@example.net>');
      await arrive('Carol <carol@example.net>');
      final bob = await withPerson('bob@example.net');
      final carol = await withPerson('carol@example.net');
      await box.kept.keep(KeptPlace.top, {bob: 5, carol: -3, 999: 1});
      expect(await box.kept.all(), {
        bob: (place: KeptPlace.top, number: 5),
        carol: (place: KeptPlace.top, number: -3),
      });
      await box.kept.keep(KeptPlace.end, {bob: 7});
      await box.kept.letGo(carol);
      expect(await box.kept.all(), {bob: (place: KeptPlace.end, number: 7)});
      expect(await conversationsOf(box), hasLength(2));
    });

    test('a place waits for the next mail, as a name does', () async {
      await arrive('Bob <bob@example.net>');
      await arrive('Carol <carol@example.net>');
      final bob = await withPerson('bob@example.net');
      await box.kept.keep(KeptPlace.top, {bob: 5});
      await goAll();
      expect(await box.conversations.withPerson('carol@example.net'), isNull);
      expect(await conversationsOf(box), isEmpty);
      expect((await box.kept.all()).keys, [bob]);
      await arrive('Bob <bob@example.net>');
      expect(await withPerson('bob@example.net'), bob);
      await goAll();
      // A name that is taken away does not take the place along.
      await box.conversations.nameConversation(bob, 'Bobby');
      await box.conversations.nameConversation(bob, null);
      expect((await box.kept.all()).keys, [bob]);
      await box.kept.letGo(bob);
      expect(await box.conversations.conversation(bob), isNull);
    });
  });

  test('several that have become one have one place', () {
    const top = KeptPlace.top, end = KeptPlace.end;
    final rows = [
      (shown: 1, place: end, number: 1),
      (shown: 1, place: top, number: 9),
      (shown: 1, place: top, number: 4),
      (shown: 2, place: end, number: 8),
      (shown: 2, place: end, number: 3),
    ];
    final random = Random(2);
    for (var i = 0; i < 20; i++) {
      expect(KeptTalks.shown([...rows]..shuffle(random)), {
        1: (place: top, number: 4),
        2: (place: end, number: 3),
      });
    }
  });

  test('the desk shows them at once, however old they are', () async {
    final store = await storage.openStore();
    final account = await store.addAccount(inventedAccount());
    final box = await store.box(account.id);
    final inbox = await box.folder('INBOX', role: FolderRole.inbox);
    await box.arrive(inbox, {
      for (var i = 1; i <= 120; i++)
        i: Letter(from: 'P$i <p$i@example.net>').toMail(i),
    });
    await store.close();
    await storage.closeAll();

    // Without a password it asks no server.
    Future<VaultMailDesk> open() => VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    Map<String, int?> at(VaultMailDesk desk, KeptPlace place) => {
      for (final talk in desk.talks)
        if (talk.kept == place) talk.address: talk.orderAt(place),
    };
    var desk = await open();
    expect(desk.talks, hasLength(50));
    await desk.loadMoreTalks();
    await desk.loadMoreTalks();
    expect(desk.hasMoreTalks, isFalse);
    String idOf(int i) =>
        desk.talks.firstWhere((t) => t.address == 'p$i@example.net').id;
    final (oldest, newest) = (idOf(1), idOf(120));
    var told = 0;
    final hearing = desk.updates.listen((_) => told++);
    final keeping = desk.keep(KeptPlace.top, {oldest: 7, newest: 8});
    expect(at(desk, KeptPlace.top), {
      'p120@example.net': 8,
      'p1@example.net': 7,
    }, reason: 'before it is written');
    await keeping;
    expect(told, greaterThan(0));
    // Moved twice at once: the last one counts.
    await [
      desk.keep(KeptPlace.end, {oldest: 1}),
      desk.keep(KeptPlace.end, {oldest: 2}),
    ].wait;
    expect(at(desk, KeptPlace.end), {'p1@example.net': 2});
    expect(at(desk, KeptPlace.top), {'p120@example.net': 8});
    await hearing.cancel();
    await desk.close();
    await storage.closeAll();

    desk = await open();
    addTearDown(() => desk.close());
    expect(
      desk.talks,
      hasLength(51),
      reason: 'the first page, and the old one',
    );
    expect(desk.hasMoreTalks, isTrue);
    expect(at(desk, KeptPlace.end), {'p1@example.net': 2});
    await desk.letGo(oldest);
    expect(at(desk, KeptPlace.end), isEmpty);
    await expectLater(
      desk.keep(KeptPlace.top, {'mail:gone:1': 1}),
      throwsA(isA<MailException>()),
    );
  });
}
