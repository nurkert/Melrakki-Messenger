// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/shared_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show EventTypes;

import '../support/disk_search.dart';
import '../support/homeserver.dart';
import '../support/pinning.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';
import '../support/waiting.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';
const _c = '!c:example.org';

/// What the devices of an account share, through a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test('two devices change all kinds offline and end equal', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    phone.write(_a, specialText);
    await agree([phone]);
    // Of two changes in the same millisecond the ID of the device decides.
    final mac = await nextDevice(
      user,
      recoveryKey,
      now: () => DateTime.now().add(const Duration(minutes: 1)),
    );
    await agree([phone, mac]);
    expect(mac.texts, {_a: specialText});

    Future<void> change() async {
      // Both without a connection, and each does something to every kind.
      for (final device in [phone, mac]) {
        device.line.answer = (_) => (502, 'nothing');
      }
      phone
        ..write(_a, null)
        ..write(_b, 'Käthe')
        ..write(_c, 'from the phone');
      mac
        ..write('!d:example.org', 'Jörg')
        ..write(_c, 'from the Mac');
      for (final (device, order) in [(phone, 1), (mac, 2)]) {
        final sharing = device.sharing;
        await sharing.setValue(SharedKind.pins, _b, {'order': order});
        await sharing.setValue(SharedKind.pins, 'pin$order', {'order': 7});
        await sharing.setValue(SharedKind.shortcuts, 'macos/lock$order', {
          'combo': 'meta+ü',
        });
      }
    }

    void reconnect() {
      for (final device in [phone, mac]) {
        device.line.answer = null;
      }
    }

    await change();
    reconnect();
    await agree([phone, mac]);
    expect(phone.texts.keys, unorderedEquals([_b, _c, '!d:example.org']));
    expect(phone.texts[_c], 'from the Mac', reason: 'it was later');
    expect(phone.account.otherDraftOf(_c), const Draft('from the phone'));
    expect(phone.sharing.valuesOf(SharedKind.pins)[_b], {'order': 2});
    expect(phone.sharing.valuesOf(SharedKind.shortcuts), hasLength(2));

    // The same, and one of them is killed before it is online again.
    await change();
    await Future<void>.delayed(const Duration(seconds: 1));
    await phone.kill();
    reconnect();
    await phone.account.reaches(AccountState.online);
    await agree([phone, mac]);
    expect(phone.texts[_b], 'Käthe');
  });

  test('shortcuts: devices that want the same keys end equal', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    await agree([phone, mac]);
    const kind = SharedKind.shortcuts;
    final told = <String>[];
    phone.sharing.changes
        .where((change) => change.kind == kind)
        .listen((change) => told.add(change.key));
    Future<void> set(SharingApp device, String key, String? combo, int time) =>
        device.sharing.setValue(kind, key, {
          'combo': combo,
        }, at: DateTime.fromMillisecondsSinceEpoch(time));
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final device in [phone, mac]) {
      device.line.answer = (_) => (502, 'nothing');
    }
    // Both give the same keys to one command, and other ones have them too.
    await set(phone, 'linux/reply', 'alt+Y', now);
    await set(phone, 'linux/react', 'alt+Y', now + 5);
    await set(mac, 'linux/reply', 'alt+Y', now + 9);
    await set(mac, 'apple/reply', 'primary+J', now);
    // Older than what is there: nothing happens.
    await set(mac, 'linux/reply', 'F6', now + 8);
    for (final device in [phone, mac]) {
      device.line.answer = null;
    }
    await agree([phone, mac]);
    // Only its time is new, and that decides who has the keys.
    expect(told, contains('linux/reply'));
    for (final device in [phone, mac]) {
      final records = device.sharing.recordsOf(kind);
      expect(records['linux/reply']!.stamp, Stamp(now + 9, mac.sharing.device));
      expect(records['linux/react']!.stamp.time, now + 5);
      Keymap keymap(KeySystem system) =>
          KeyChoices(system, KeyChoices(system).meet(records).news).keymap;
      final keys = KeyCombo.tryParse('alt+Y')!;
      expect(keymap(KeySystem.linux).actionFor(keys), AppAction.reply);
      expect(
        keymap(KeySystem.apple).comboFor(AppAction.reply),
        KeyCombo.tryParse('primary+J'),
      );
    }
  });

  test(
    'chats at the top have one order, also after both have moved some',
    () async {
      final (user, phone, recoveryKey) = await firstDevice();
      final mac = await nextDevice(
        user,
        recoveryKey,
        now: () => DateTime.now().add(const Duration(minutes: 1)),
      );
      final names = <String, String>{};
      for (final name in ['a', 'b', 'c', 'd', 'e']) {
        names[await phone.account.createChat(const [], name: name)] = name;
      }
      String id(String name) =>
          names.entries.firstWhere((e) => e.value == name).key;
      final devices = [phone, mac];
      for (final device in devices) {
        await until(
          device.account.chatUpdates,
          () => device.account.chats,
          (chats) => names.keys.every((id) => chats.any((c) => c.id == id)),
        );
      }

      /// The chats at the top as the list gets them.
      String order(SharingApp device) {
        final pinned = [
          for (final chat in device.account.chats)
            if (chat.pinOrder != null) chat,
        ]..sort((a, b) => a.pinOrder!.compareTo(b.pinOrder!));
        return [for (final chat in pinned) names[chat.id]].join();
      }

      Future<void> shows(String expected) async {
        await agree(devices);
        await eventually(
          expected,
          () async => devices.every((d) => order(d) == expected) ? true : null,
        );
      }

      String? before;
      for (final name in ['a', 'b', 'c', 'd']) {
        await phone.account.pin(
          id(name),
          after: before == null ? null : id(before),
        );
        before = name;
      }
      await shows('abcd');
      await mac.account.pin(id('d'), after: null);
      await shows('dabc');
      await phone.account.unpin(id('b'));
      await shows('dac');

      // Apart, each moves another chat, and one more is new. Both get what they
      // wanted.
      for (final device in devices) {
        device.line.answer = (_) => (502, 'nothing');
      }
      await phone.account.pin(id('d'), after: id('c'));
      await phone.account.pin(id('e'), after: id('d'));
      await mac.account.pin(id('c'), after: null);
      expect([order(phone), order(mac)], ['acde', 'cda']);
      for (final device in devices) {
        device.line.answer = null;
      }
      await shows('cade');

      // The same chat: the later one counts. And the order outlasts a restart.
      for (final device in devices) {
        device.line.answer = (_) => (502, 'nothing');
      }
      await phone.account.pin(id('a'), after: null);
      await mac.account.pin(id('a'), after: id('e'));
      for (final device in devices) {
        device.line.answer = null;
      }
      await shows('cdea');
      await phone.close();
      await phone.open();
      await phone.reaches(SharingState.active);
      await shows('cdea');
    },
  );

  test('one joins with the recovery key, one by comparing while the others are '
      'away', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    phone.write(_a, specialText);
    final mac = await nextDevice(user, recoveryKey);
    await agree([phone, mac]);
    expect(mac.note.key!.bytes, phone.note.key!.bytes);

    // It is compared, but the user says whose it is only after everybody has
    // gone, and then nobody is there to give the key.
    final tablet = await SharingApp.signIn(user);
    await compareOwn(tablet, phone);
    await tablet.reaches(SharingState.active);
    await agree([phone, mac, tablet]);
    // Off and on again: it has to ask, and the others are closed.
    await tablet.sharing.turnOff(everywhere: false);
    expect(tablet.sharing.status.state, SharingState.off);
    expect(tablet.note.key, isNull);
    await phone.close();
    await mac.close();
    await tablet.sharing.turnOn();
    await tablet.reaches(SharingState.waitingForDevice);
    tablet.write(_b, 'while alone');
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(await RawUser.of(tablet.client).entry(types.key), isNotNull);
    expect(tablet.sharing.status.state, SharingState.waitingForDevice);
    await phone.open();
    await tablet.reaches(SharingState.active);
    await agree([phone, tablet]);
    expect(phone.texts, {_a: specialText, _b: 'while alone'});
  });

  test('a new identity gets a new key, and the old one opens nothing that is '
      'written later', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    phone.write(_a, 'before');
    await agree([phone, mac]);
    final old = phone.note.key!;
    final server = RawUser.of(phone.client);
    final oldEntry = (await server.entry(types.key))!;

    final next = await phone.account.createIdentity(replace: true);
    await phone.shows((s) => s.state == SharingState.active && s.isRecoverable);
    final key = phone.note.key!;
    expect(key.id, isNot(old.id));
    expect(await phone.note.wasReplaced(phone.client, old), isTrue);
    expect(await phone.note.wasReplaced(phone.client, key), isFalse);
    phone.write(_b, 'after');
    await eventually(
      'the new state',
      () async => (await phone.onServer(SharedKind.drafts))?.records[_b],
    );
    final written = (await server.entry(types.of(SharedKind.drafts)))!;
    expect(await old.open(types.of(SharedKind.drafts), written), isNull);
    final sealed = (written['encrypted']! as Map).values.single;
    await expectLater(
      old.open(types.of(SharedKind.drafts), {
        'encrypted': {old.id: sealed},
      }),
      throwsA(anything),
    );

    // The other device neither writes nor takes anything until it is confirmed.
    await mac.reaches(SharingState.notConfirmed);
    final writes = mac.writes;
    mac.write(_c, 'on the Mac');
    await staysSo(() => mac.writes, writes, time: const Duration(seconds: 1));
    expect(mac.texts.keys, unorderedEquals([_a, _c]));
    await mac.account.ownIdentity.confirmWithKey(next);
    await agree([phone, mac]);
    expect(mac.note.key!.id, key.id);
    expect(phone.texts, {_a: 'before', _b: 'after', _c: 'on the Mac'});

    // The server brings the old entry back. Nobody goes back to that key, and
    // it is put right, once.
    await server.setEntry(types.key, oldEntry);
    await eventually(
      'the entry in its place',
      () async => SharedKey.markOf(await server.entry(types.key)) == key.mark
          ? true
          : null,
    );
    int entriesOfKey() => [
      for (final device in [phone, mac])
        device.line.writes('/account_data/${types.key}').length,
    ].reduce((a, b) => a + b);
    final before = entriesOfKey();
    for (var i = 0; i < 5; i++) {
      await server.setEntry(types.key, oldEntry);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    expect(entriesOfKey() - before, lessThanOrEqualTo(1), reason: 'each once');
    mac.write(_c, 'and on');
    await agree([phone, mac]);
    expect([phone.note.key!.id, mac.note.key!.id], [key.id, key.id]);
  });

  test('a recovery key that was changed in another app', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final tablet = await SharingApp.signIn(user);
    await compareOwn(tablet, phone);
    await tablet.reaches(SharingState.active);
    phone.write(_a, 'before');
    await agree([phone, tablet]);
    final old = phone.note.key!;

    final element = await otherDevice(user);
    addTearDown(element.dispose);
    final next = await changeRecoveryKey(element, recoveryKey);
    // The devices go on, and say that a new one could not join.
    await phone.shows((s) => !s.isRecoverable);
    expect(phone.sharing.status.state, SharingState.active);
    phone.write(_b, 'meanwhile');
    await agree([phone, tablet]);
    await expectLater(
      phone.sharing.turnOn(recoveryKey: recoveryKey),
      throwsA(
        isA<AccountException>().having(
          (e) => e.failure,
          'failure',
          AccountFailure.wrongRecoveryKey,
        ),
      ),
    );

    // The new one also makes a new sharing key: the old recovery key opens the
    // old one, and somebody may have seen it.
    await phone.sharing.turnOn(recoveryKey: next);
    await phone.shows((s) => s.isRecoverable);
    final key = phone.note.key!;
    expect(key.id, isNot(old.id));
    await eventually(
      'the new key on the tablet',
      () async => tablet.note.key?.id == key.id ? true : null,
    );
    tablet.write(_c, 'after');
    await agree([phone, tablet]);
    final written = await RawUser.of(phone.client)
        .entry(types.of(SharedKind.drafts));
    expect(await old.open(types.of(SharedKind.drafts), written), isNull);
    // A new device joins with the new recovery key.
    final mac = await nextDevice(user, next);
    await agree([phone, tablet, mac]);
    expect(mac.texts, {_a: 'before', _b: 'meanwhile', _c: 'after'});
    // Giving it once more changes nothing.
    await mac.sharing.turnOn(recoveryKey: next);
    expect(mac.note.key!.id, key.id);
  });

  test('an old key that the server shows to a new device', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    phone.write(_a, 'before');
    await agree([phone]);
    final lost = phone.note.key!;
    final server = RawUser.of(phone.client);
    final oldEntry = (await server.entry(types.key))!;

    // Another key for the same recovery key: off for all, and on again.
    await phone.sharing.turnOff(everywhere: true);
    await phone.sharing.turnOn(recoveryKey: recoveryKey);
    await agree([phone]);
    // The server shows the old one just when it is turned on.
    await phone.sharing.turnOff(everywhere: true);
    await server.setEntry(types.key, oldEntry);
    await phone.reaches(SharingState.needsKey);
    await phone.sharing.turnOn(recoveryKey: recoveryKey);
    await agree([phone]);
    final next = phone.note.key!;
    expect(next.id, isNot(lost.id));
    await phone.close();
    await server.setEntry(types.key, oldEntry);
    // Nothing tells a new device that it is an old one, so this protects
    // nobody; docs/prototypes/12 says what does.
    final tablet = await nextDevice(user, recoveryKey);
    expect(tablet.note.key!.id, lost.id);
    // A device that knows better puts it right as soon as it is there, and does
    // not take what was written with the old one.
    await phone.open();
    await eventually(
      'the entry in its place',
      () async => SharedKey.markOf(await server.entry(types.key)) == next.mark
          ? true
          : null,
    );
    expect(phone.note.key!.id, next.id);
    await tablet.reaches(SharingState.needsKey);
    await tablet.sharing.turnOn(recoveryKey: recoveryKey);
    await agree([phone, tablet]);
    expect(tablet.note.key!.id, next.id);

    // With a new recovery key too, the old entry opens for nobody who has only
    // the new one.
    final element = await otherDevice(user);
    addTearDown(element.dispose);
    final newRecoveryKey = await changeRecoveryKey(element, recoveryKey);
    await phone.shows((s) => !s.isRecoverable);
    await phone.sharing.turnOn(recoveryKey: newRecoveryKey);
    await agree([phone]);
    await phone.close();
    await tablet.close();
    await server.setEntry(types.key, oldEntry);
    final mac = await nextDevice(user, newRecoveryKey);
    expect(mac.note.key!.id, isNot(lost.id));
    mac.write(_b, 'on the Mac');
    await agree([mac]);
    final written = await server.entry(types.of(SharedKind.drafts));
    expect(await lost.open(types.of(SharedKind.drafts), written), isNull);
  });

  test('what lies there for the old key goes along to the new one', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    await agree([phone, mac]);
    // The phone hears nothing while the Mac writes and is gone for good.
    // Also not from a sync that waits at the server already.
    phone.line.isCut = true;
    mac.write(_a, 'only on the server');
    await agree([mac]);
    await mac.close();
    // A new device with a new recovery key cannot open it.
    final element = await otherDevice(user);
    addTearDown(element.dispose);
    final next = await changeRecoveryKey(element, recoveryKey);
    final tablet = await nextDevice(user, next);
    expect(tablet.texts, isEmpty);
    phone.line.isCut = false;
    await phone.reaches(SharingState.needsKey);
    expect(phone.texts, isEmpty);
    await phone.sharing.turnOn(recoveryKey: next);
    await agree([phone, tablet]);
    expect(tablet.texts, {_a: 'only on the server'});
    expect(phone.note.key!.id, tablet.note.key!.id);
  });

  test('two devices that make the key at once end with the same one', () async {
    for (final isLate in [false, true]) {
      final (user, phone, recoveryKey) = await firstDevice();
      final mac = await SharingApp.signIn(user);
      await compareOwn(mac, phone);
      await mac.reaches(SharingState.active);
      await phone.sharing.turnOff(everywhere: true);
      for (final device in [phone, mac]) {
        await device.reaches(SharingState.offEverywhere);
        expect(device.note.key, isNull);
      }
      phone.write(_a, 'phone');
      mac.write(_b, 'Mac');
      // Both have looked before either writes.
      var looks = 0;
      final go = Completer<void>();
      for (final device in [phone, mac]) {
        device.line.holds = (request) {
          if (request.method != 'GET' || !request.path.endsWith(types.key)) {
            return null;
          }
          if (++looks == 2) go.complete();
          return go.future;
        };
      }
      await Future.wait([
        for (final (i, device) in [phone, mac].indexed)
          Future<void>.delayed(
            Duration(milliseconds: isLate ? 300 * i : 0),
            () => device.sharing.turnOn(recoveryKey: recoveryKey),
          ),
      ]);
      expect(looks, greaterThanOrEqualTo(2));
      for (final device in [phone, mac]) {
        device.line.holds = null;
      }
      await agree([phone, mac]);
      expect(phone.texts, {_a: 'phone', _b: 'Mac'});
      expect(phone.note.key!.id, mac.note.key!.id);
    }
  });

  test(
    'of two recovery keys that are in use, the one of the entry counts',
    () async {
      final (user, phone, recoveryKey) = await firstDevice();
      final other = await otherDevice(user);
      addTearDown(other.dispose);
      final next = await changeRecoveryKey(other, recoveryKey, keepsOld: true);
      // The entry is for the first one, and that is still in use.
      final key = phone.note.key!;
      await expectLater(
        phone.sharing.turnOn(recoveryKey: next),
        throwsA(isA<AccountException>()),
      );
      await phone.sharing.turnOn(recoveryKey: recoveryKey);
      expect(phone.note.key!.id, key.id);
    },
  );

  test('an old answer that says it was turned off', () async {
    final (_, phone, _) = await firstDevice();
    phone.write(_a, 'text');
    await agree([phone]);
    final key = phone.note.key!;
    var told = 0;
    // As if the sync had looked before the key was made.
    phone.line.change = (request, json) {
      if (told > 0 || !request.path.endsWith('/sync')) return json;
      told++;
      return {
        ...json! as Map<String, Object?>,
        'account_data': {
          'events': [
            {'type': types.key, 'content': <String, Object?>{}},
          ],
        },
      };
    };
    await RawUser.of(phone.client).setEntry('org.example.app.wake', {});
    await eventually('the answer', () async => told > 0 ? true : null);
    await staysSo(
      () => phone.note.key?.id,
      key.id,
      time: const Duration(seconds: 1),
    );
    phone.write(_a, 'goes on');
    await agree([phone]);
    expect(phone.sharing.status.state, SharingState.active);
  });

  test('off on one device, off on all, and on again', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    phone.write(_a, 'both');
    await agree([phone, mac]);
    final server = RawUser.of(phone.client);

    // On one: it keeps what it has and goes its own way.
    await mac.sharing.turnOff(everywhere: false);
    final writes = mac.writes;
    mac.write(_a, 'only here');
    phone.write(_b, 'only there');
    await agree([phone]);
    expect(mac.texts, {_a: 'only here'});
    expect(mac.writes, writes);
    // Also after a restart, and if its recovery key is needed for something.
    await mac.close();
    await mac.open();
    await mac.reaches(SharingState.off);
    await expectLater(mac.sharing.turnOn(), throwsA(isA<AccountException>()));
    await mac.sharing.turnOn(recoveryKey: recoveryKey);
    await agree([phone, mac]);
    expect(phone.texts, {_a: 'only here', _b: 'only there'});
    expect(phone.note.key!.id, mac.note.key!.id);

    // On all.
    final old = phone.note.key!;
    await mac.sharing.turnOff(everywhere: true);
    await phone.reaches(SharingState.offEverywhere);
    await mac.reaches(SharingState.offEverywhere);
    for (final type in [
      types.key,
      for (final k in SharedKind.values) types.of(k),
    ]) {
      expect(await server.entry(type), anyOf(isNull, isEmpty), reason: type);
    }
    phone.write(_c, 'alone');
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await server.entry(types.of(SharedKind.drafts)), isEmpty);
    expect(mac.texts.keys, unorderedEquals([_a, _b]));
    // A device that is confirmed now does not begin it by itself.
    final tablet = await SharingApp.signIn(user);
    await tablet.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.account.ownIdentity.confirmWithKey(recoveryKey);
    await tablet.reaches(SharingState.offEverywhere);
    await expectLater(
      tablet.sharing.turnOn(),
      throwsA(isA<AccountException>()),
    );

    // On again, with another key.
    await phone.sharing.turnOn(recoveryKey: recoveryKey);
    await phone.reaches(SharingState.active);
    expect(phone.note.key!.id, isNot(old.id));
    for (final device in [mac, tablet]) {
      await device.sharing.turnOn(recoveryKey: recoveryKey);
    }
    await agree([phone, mac, tablet]);
    expect(tablet.texts.keys, unorderedEquals([_a, _b, _c]));
  });

  test('a device that is not confirmed, or signed out', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    phone.write(_a, 'secret');
    await agree([phone]);
    final stranger = await SharingApp.signIn(user);
    await stranger.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await stranger.reaches(SharingState.notConfirmed);
    stranger.write(_b, 'mine');
    await expectLater(
      stranger.sharing.turnOn(recoveryKey: recoveryKey),
      throwsA(isA<AccountException>()),
    );
    await staysSo(() => stranger.writes, 0, time: const Duration(seconds: 1));
    expect(stranger.line.writes('/sendToDevice/'), isEmpty);
    expect(stranger.texts, {_b: 'mine'});

    // Signed out from elsewhere: the key goes at once, the texts stay for the
    // days in which the user can still see them.
    final mac = await nextDevice(user, recoveryKey);
    await agree([phone, mac]);
    final key = mac.note.key!;
    await phone.account.ownIdentity.signOutDevice(
      mac.client.deviceID!,
      approve: byPassword,
    );
    await mac.account.reaches(AccountState.ended);
    expect(mac.account.sharing, isNull);
    await mac.close();
    expect(await mac.storage.dump(), isNot(contains(key.secret)));
    // Control: that is where it was.
    await phone.close();
    expect(await phone.storage.dump(), contains(key.secret));
    await phone.open();
    await phone.account.reaches(AccountState.online);

    // Signing out here sends what was written last.
    await phone.reaches(SharingState.active);
    phone.write(_c, 'last words', stays: true);
    await phone.account.signOut(loseKeys: true);
    expect(phone.account.sharing, isNull);
    final tablet = await nextDevice(user, recoveryKey);
    await agree([tablet]);
    expect(tablet.texts, {_a: 'secret', _c: 'last words'});
  });

  test('the database of the server holds nothing of it', () async {
    const words = 'Wüstenspringmaus';
    const chat = '!Quokkakolonie:example.org';
    final (user, phone, recoveryKey) = await firstDevice(isPlain: true);
    phone.write(chat, 'Die $words schläft 🦊');
    await phone.sharing.setValue(SharedKind.pins, '!Nachtigall:example.org', {
      'order': 1,
    });
    await phone.sharing.setValue(SharedKind.shortcuts, 'macos/Zugvogel', {
      'combo': 'Murmeltier',
    });
    await phone.sharing.setValue(
      SharedKind.services,
      'yes @feldhamster:example.org rohrdommel',
      {'name': 'Eisvogel'},
    );
    await phone.account.joins.join([
      '@wanderfalke:example.org',
      '@signal_schleiereule:example.org',
    ]);
    await phone.account.joins.rename({
      '@wasseramsel:example.org',
    }, 'Zaunkönigin');
    final mac = await nextDevice(user, recoveryKey, isPlain: true);
    mac.write('!b:example.org', 'Ein Faultier');
    await agree([phone, mac]);
    phone.write(chat, null);
    phone.write('!c:example.org', 'Zwei $words');
    await agree([phone, mac]);
    // Who is the same person is so on the other device too.
    expect(mac.account.joins.now.all.single.contacts, [
      '@wanderfalke:example.org',
      '@signal_schleiereule:example.org',
    ]);

    final marks = [
      Mark('draft', words),
      Mark('other draft', 'Faultier'),
      Mark('chat', 'Quokkakolonie'),
      Mark('pin', 'Nachtigall'),
      Mark('shortcut', 'Zugvogel'),
      Mark('bot of a bridge', 'feldhamster'),
      Mark('service of a bridge', 'rohrdommel'),
      Mark('name of a bridge', 'Eisvogel'),
      Mark('person', 'wanderfalke'),
      Mark('the same person elsewhere', 'schleiereule'),
      Mark('who was named', 'wasseramsel'),
      Mark('the name by hand', 'Zaunkönigin'),
      Mark('keys of a shortcut', 'Murmeltier'),
      Mark.bytes('sharing key', phone.note.key!.bytes),
    ];
    final folder = Directory.systemTemp.createTempSync('server-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final [command, ...arguments] = Platform.environment['HOMESERVER_FILES']!
        .split(' ');
    Future<String> sealOnServer() async {
      final entry = (await RawUser.of(phone.client)
          .entry(types.of(SharedKind.drafts)))!;
      final sealed = (entry['encrypted']! as Map).values.single as Map;
      return '${sealed['mac']}';
    }

    // The server goes on working, also for other tests. Its files are copied
    // one after the other, the database before its journal, so a copy can lack
    // what is moved from the journal into the database meanwhile. That is in
    // the next copy.
    String seal;
    do {
      seal = await sealOnServer();
      for (var i = 0; i < 2; i++) {
        final copied = await Process.run(command, [
          ...arguments,
          folder.createTempSync().path,
        ]);
        expect(copied.exitCode, 0, reason: '${copied.stderr}');
      }
    } while (seal != await sealOnServer());
    expect(findOnDisk(folder, marks), isEmpty);
    // Control: the entries are in there, and the same search finds the user.
    final there = [
      Mark('user', user),
      Mark('entry', seal),
      Mark('type', types.of(SharedKind.drafts)),
    ];
    expect(missedOnDisk(folder, there), isEmpty);
    // And everything is found on the device.
    expect(missedOnDisk(phone.storage.directory, marks), isEmpty);
    expect(missedOnDisk(mac.storage.directory, marks), isEmpty);

    // What docs/prototypes/12 and the report say.
    for (final kind in SharedKind.values) {
      final all = (await RawUser.of(phone.client).entry(types.of(kind)))!;
      final size =
          ((all['encrypted']! as Map).values.single as Map)['ciphertext']
              .toString()
              .length;
      // ignore: avoid_print
      print('${kind.name}: $size characters of ciphertext');
      expect(size, 5464, reason: '4 KiB, whatever is in it');
    }
    // ignore: avoid_print
    print('writes: ${phone.writes} and ${mac.writes}');
  });

  test('nothing of it leaves a release build', () async {
    final user = await register('alice');
    final phone = await SharingApp.signIn(
      user,
      sharedTypes: (server) =>
          SharedTypes.forServer(server, isDevelopment: false, isFinal: false),
    );
    expect(phone.account.sharing, isNull);
    final recoveryKey = await phone.account.createIdentity();
    await phone.account.saveDraft(_a, const Draft('stays here'));
    await phone.close();
    await phone.open(sharedTypes: (_) => null);
    await phone.account.reaches(AccountState.online);
    await phone.account.saveDraft(_b, const Draft('this too'));
    final mac = await SharingApp.signIn(user, sharedTypes: (_) => null);
    await mac.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await mac.account.ownIdentity.confirmWithKey(recoveryKey);
    await Future<void>.delayed(const Duration(seconds: 2));
    for (final device in [phone, mac]) {
      final sent = [
        for (final request in device.line.passed)
          '${request.path} ${request.body}',
      ].join('\n');
      expect(sent, contains('signatures'), reason: 'the control');
      expect(sent, isNot(contains(PermanentIds.matrixTypePrefix)));
      expect(sent, isNot(contains('stays here')));
      // Not even if something in it tried to.
      final client = device.client;
      for (final type in [types.key, types.of(SharedKind.drafts)]) {
        await expectLater(
          client.setAccountData(client.userID!, type, {}),
          throwsA(isA<AccountException>()),
        );
      }
      await expectLater(
        client.encryption!.ssss.createKey(null, types.keyName),
        throwsA(isA<AccountException>()),
      );
    }
    final all = await RawUser.of(phone.client).call('GET', '/sync');
    final names = [
      for (final data in (all['account_data']! as Map)['events'] as List)
        '$data',
    ];
    expect(names.join(), contains(EventTypes.CrossSigningMasterKey));
    expect(names.join(), isNot(contains(PermanentIds.matrixTypePrefix)));
  });
}
