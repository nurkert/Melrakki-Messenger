// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'invented.dart';
import 'mail_storage.dart';
import 'talks.dart';

/// Two mailboxes without a server behind a real desk, in which everything can
/// happen that a user does with conversations. [look] says after each step
/// whether every mail is in exactly one line.
final class DeskWorld {
  DeskWorld(this.seed) : random = Random(seed);

  final int seed;
  final Random random;
  final log = <String>[];
  late final MailStorage storage;
  late VaultMailDesk desk;
  final _uids = <String, int>{};
  final _backs = <Future<void> Function()>[];
  var _delivery = 0;

  bool chance(int percent) => random.nextInt(100) < percent;
  T one<T>(List<T> of) => of[random.nextInt(of.length)];

  static const _names = ['Example', 'Lantern', 'Lea Berg', 'Hut', ''];

  /// Enough for more than a page of 50 lines, and some of one house.
  String _sender() {
    final house = one(['example.com', 'example.net', 'mail.example.com']);
    return chance(45)
        ? '${one(_names)} <${one(['info', 'news', 'lea', 'x${random.nextInt(4)}'])}@$house>'
        : 'P${random.nextInt(90)} <p${random.nextInt(90)}@example.edu>';
  }

  Future<void> begin() async {
    storage = await MailStorage.temporary(isPlain: true);
    final store = await storage.openStore();
    for (final who in ['anna', 'ben']) {
      final box = await store.box(
        (await store.addAccount(inventedAccount(who))).id,
      );
      for (final (path, role) in [
        ('INBOX', FolderRole.inbox),
        ('Trash', FolderRole.trash),
      ]) {
        await box.folder(path, role: role);
      }
    }
    await store.close();
    await storage.closeAll();
    await _open();
    for (final account in desk.accounts) {
      await _arrive(account.id, 70);
    }
  }

  Future<void> _open() async {
    // Without a password it asks no server.
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
  }

  Future<void> end() async {
    await desk.close();
    await storage.dispose();
  }

  Future<void> _arrive(String account, int count) async {
    final box = desk.boxOf(account);
    final inbox = (await box.folders()).firstWhere((f) => f.path == 'INBOX');
    await box.arrive(inbox.id, {
      for (var i = 0; i < count; i++)
        _uids[account] = (_uids[account] ?? 0) + 1: Letter(
          from: _sender(),
          id: '${random.nextInt(60)}@x',
          unsubscribe: chance(40) ? '<https://example.net/u>' : null,
          subject: '${++_delivery}',
        ).toMail(_delivery),
    }, flags: chance(50) ? MailFlags.seen : MailFlags.none);
  }

  /// One thing that can happen.
  Future<void> step() async {
    final talks = [
      for (final talk in desk.talks)
        if (talk.kind == ConversationKind.person) talk,
    ];
    final talk = one(talks);
    final account = one(desk.accounts).id;
    switch (random.nextInt(100)) {
      case < 30:
        final some = [
          for (final other in talks)
            if (other.accountId == talk.accountId && other.id != talk.id) other,
        ]..shuffle(random);
        final ids = [
          talk.id,
          for (final other in some.take(1 + random.nextInt(3))) other.id,
        ];
        if (ids.length < 2) return;
        log.add('join $ids');
        final places = {
          for (final one in talks)
            if (ids.contains(one.id)) one.kept,
        };
        _backs.add(await desk.joinTalks(ids, name: chance(30) ? 'Mine' : null));
        final now = desk.talks.where((one) => ids.contains(one.id)).single;
        expect(now.kept, switch (places) {
          _ when places.contains(KeptPlace.top) => KeptPlace.top,
          // In sight, unless all of them were put away.
          _ when places.length > 1 => null,
          _ => places.single,
        }, reason: 'the place of what was joined');
      case < 42:
        final joined = talks.where((one) => one.addresses.length > 1).toList();
        if (joined.isEmpty) return;
        final some = one(joined);
        final address = chance(50) ? one(some.addresses) : null;
        log.add('separate ${some.id} $address');
        _backs.add(await desk.separateTalk(some.id, address: address));
        if (address == null) return;
        expect(
          desk.talks
              .where(
                (one) =>
                    one.accountId == some.accountId &&
                    one.addresses.contains(address),
              )
              .single
              .addresses,
          [address],
        );
      case < 52 when _backs.isNotEmpty:
        // Not only the last one.
        final i = random.nextInt(_backs.length);
        log.add('undo $i of ${_backs.length}');
        await _backs.removeAt(i)();
      case < 66:
        final place = one(KeptPlace.values);
        log.add('keep ${talk.id} at ${place.name}');
        await desk.keep(place, {talk.id: random.nextInt(9)});
      case < 69:
        log.add('rename ${talk.id}');
        _backs.add(await desk.renameTalk(talk.id, chance(70) ? 'Hers' : null));
      case < 72:
        log.add('let go ${talk.id}');
        await desk.letGo(talk.id);
      case < 84:
        log.add('arrive in $account');
        await _arrive(account, 1 + random.nextInt(6));
      case < 92:
        final open = await desk.openTalk(talk.id);
        log.add('trash ${talk.id}');
        final back = await open.putAway(MailShelf.trash);
        if (chance(50)) _backs.add(back.takeBack);
        await open.close();
      case < 96:
        log.add('restart');
        await desk.close();
        await storage.closeAll();
        _backs.clear();
        await _open();
      case _:
        log.add('mark ${talk.id} as read');
        final open = await desk.openTalk(talk.id);
        await open.markRead();
        await open.close();
    }
  }

  /// Every mail that shows is in one line, with the right numbers.
  Future<void> look() async {
    await desk.readNow();
    while (desk.hasMoreTalks) {
      await desk.loadMoreTalks();
    }
    final ids = [for (final talk in desk.talks) talk.id];
    expect(ids.toSet(), hasLength(ids.length), reason: 'a line twice');
    for (final account in desk.accounts) {
      final box = desk.boxOf(account.id);
      final seen = <int>[];
      for (final talk in desk.talks) {
        if (talk.accountId != account.id) continue;
        final mails = await filedIn(box, int.parse(talk.id.split(':').last));
        seen.addAll([for (final one in mails) one.mail.id]);
        expect(talk.count, mails.length, reason: 'the count of ${talk.id}');
        expect(
          talk.unread,
          mails.where((one) => !one.flags.has(MailFlag.seen)).length,
          reason: 'what is unread in ${talk.id}',
        );
        expect(talk.newest.id, '${mails.first.mail.id}');
      }
      final number = desk.accounts.indexWhere((one) => one.id == account.id);
      final shown = [
        for (final row in await storage.opened['mail_${number + 1}']!.rawQuery(
          'SELECT mail_id FROM filed WHERE state = 0 ORDER BY mail_id',
        ))
          row['mail_id']! as int,
      ];
      expect(seen..sort(), shown, reason: 'every mail once');
    }
  }
}
