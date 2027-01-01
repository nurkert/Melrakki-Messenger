// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The logos in the vault, and when a website is asked for one.
import 'dart:async';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/desk/logo_keeper.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';

final _logo = Uint8List.fromList([1, 2, 3]);

final class _Source implements LogoSource {
  final asked = <String>[];
  Future<Uint8List?> Function(String domain) answer = (_) async => _logo;
  var isClosed = false;

  @override
  Future<Uint8List?> find(String domain) {
    asked.add(domain);
    return answer(domain);
  }

  @override
  void close() => isClosed = true;
}

void main() {
  late MailStorage storage;
  late MailStore store;
  late _Source source;
  late LogoKeeper keeper;
  late DateTime now;
  late bool isOnline;
  late int told;
  final accounts = <LogoAccount>[];
  final boxes = <MailBox>[];

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    store = await storage.openStore();
    addTearDown(() => store.close());
    accounts.clear();
    boxes.clear();
    source = _Source();
    now = start;
    isOnline = true;
    told = 0;
    keeper = LogoKeeper(
      source,
      isOnline: (_) => isOnline,
      accounts: () => accounts,
      now: () => now,
      tell: () => told++,
    );
  });

  Future<MailBox> account(String who, List<String> senders) async {
    final box = await store.box(
      (await store.addAccount(inventedAccount(who))).id,
    );
    final inbox = await box.folder('INBOX');
    await box.arrive(inbox, {
      for (final (i, sender) in senders.indexed)
        i + 1: inventedMail(i + 1, sender: sender),
    });
    accounts.add((id: box.accountId, logos: box.logos));
    boxes.add(box);
    return box;
  }

  Future<int> talk(MailBox box, String address) async =>
      (await box.conversations.withPerson(address))!.id;

  Future<void> want(MailBox box, String address, String domain) async {
    await keeper.want(
      accounts[boxes.indexOf(box)],
      await talk(box, address),
      domain,
    );
    await pumpEventQueue();
  }

  /// Until what was begun is in the vault.
  Future<void> keeps(MailBox box, String domain) async {
    while (await box.logos.fresh(domain, now) == null) {
      await pumpEventQueue();
    }
  }

  const bob = 'bob@example.net', eve = 'eve@example.net';

  test('a domain is asked once a month, for everybody there', () async {
    final box = await account('anna', [bob, eve]);
    await want(box, bob, 'example.net');
    await keeps(box, 'example.net');
    expect(await box.logos.picture('example.net'), _logo);
    await want(box, eve, 'example.net');
    await want(box, bob, 'example.net');
    expect(source.asked, ['example.net']);
    now = now.add(const Duration(days: 29));
    await want(box, bob, 'example.net');
    expect(source.asked, hasLength(1));
    // One that has none any more does not take away the one from before.
    now = now.add(const Duration(days: 2));
    source.answer = (_) async => null;
    await want(box, bob, 'example.net');
    await keeps(box, 'example.net');
    expect(source.asked, hasLength(2));
    expect(await box.logos.picture('example.net'), _logo);
  });

  test('that there is none is remembered as well', () async {
    final box = await account('anna', [bob]);
    source.answer = (_) => throw const WebPictureFailure(isSilent: false);
    await want(box, bob, 'example.net');
    await keeps(box, 'example.net');
    now = now.add(const Duration(days: 29));
    await want(box, bob, 'example.net');
    expect(source.asked, hasLength(1));
    expect(told, 0);
  });

  test('without a connection nobody is asked until it is back', () async {
    final box = await account('anna', [bob]);
    isOnline = false;
    await want(box, bob, 'example.net');
    expect(source.asked, isEmpty);
    isOnline = true;
    // It goes while the website is asked, which says nothing about that.
    source.answer = (_) async {
      isOnline = false;
      throw const WebPictureFailure();
    };
    keeper.go();
    await pumpEventQueue();
    expect(source.asked, hasLength(1));
    expect(await box.logos.fresh('example.net', now), isNull);
    isOnline = true;
    source.answer = (_) async => _logo;
    keeper.go();
    await keeps(box, 'example.net');
    expect(source.asked, hasLength(2));
  });

  test('two at a time, and nothing after the end', () async {
    final names = [for (var i = 0; i < 5; i++) 'shop$i.example'];
    final box = await account('anna', [for (final name in names) 'a@$name']);
    final doors = <Completer<Uint8List?>>[];
    source.answer = (_) => (doors..add(Completer())).last.future;
    for (final name in names) {
      await want(box, 'a@$name', name);
    }
    expect(source.asked, hasLength(2));
    doors.first.complete(_logo);
    while (source.asked.length < 3) {
      await pumpEventQueue();
    }
    keeper.close();
    doors[1].complete(_logo);
    doors[2].complete(_logo);
    await pumpEventQueue();
    expect(source.asked, hasLength(3));
    expect(source.isClosed, isTrue);
  });

  test('another account takes the logo that is here', () async {
    final anna = await account('anna', [bob]);
    final ben = await account('ben', [bob]);
    await want(anna, bob, 'example.net');
    await keeps(anna, 'example.net');
    await want(ben, bob, 'example.net');
    expect(source.asked, hasLength(1));
    expect(await ben.logos.picture('example.net'), _logo);
    // And it goes with its account, not with the other one.
    await store.removeAccount(anna.accountId);
    expect(await ben.logos.picture('example.net'), _logo);
  });

  test('a logo goes with the last conversation that shows it', () async {
    final box = await account('anna', [bob, eve]);
    await want(box, bob, 'example.net');
    await keeps(box, 'example.net');
    await want(box, eve, 'example.net');
    final inbox = await box.folder('INBOX');
    Future<void> lose(int uid) async {
      await box.applyNews(
        FolderNews(
          folderId: inbox,
          uidValidity: 1,
          gone: [(uid, uid)],
          uidNext: 9,
        ),
      );
      await box.forgetLost(DateTime.now().add(const Duration(days: 9)));
    }

    await lose(1);
    expect(await box.logos.picture('example.net'), _logo);
    await lose(2);
    expect(await box.logos.picture('example.net'), isNull);
    expect(await box.logos.fresh('example.net', now), isNull);
  });

  test('a disguise and the own domain get no logo', () async {
    final box = await account('anna', [
      bob,
      'ben@example.org',
      // One letter is a Cyrillic one.
      'post@xn--exmple-4nf.org',
    ]);
    Future<String?> owner(String address) async => (await box.logos.of(
      await talk(box, address),
      ConversationKind.person,
    ))?.domain;
    for (var id = 1; id <= 3; id++) {
      await box.checks.rest(id);
    }
    expect(await owner(bob), 'example.net');
    await box.saveIdentity(MailIdentity(address: 'anna@example.org'));
    expect(await owner('ben@example.org'), isNull);
    expect(await owner('post@xn--exmple-4nf.org'), isNull);
    // The same mails once somebody has looked and found no proof.
    await box.saveVerdict(
      1,
      SenderVerdict(
        VerdictResult.unverified,
        reasons: const [VerdictReason.noProof],
        checked: start,
      ),
    );
    expect(await owner(bob), isNull);
  });
}
