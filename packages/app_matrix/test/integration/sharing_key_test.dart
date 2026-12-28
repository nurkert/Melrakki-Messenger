// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';
import '../support/waiting.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';
final _drafts = types.of(SharedKind.drafts);

/// When a sharing key must end, and that nothing of it is left or goes out
/// after that.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  bool isNewKey(Passing request) =>
      request.method == 'PUT' && '${request.body}'.contains(types.keyName);

  test(
    'a new identity ends the key, also if no new one could be made',
    () async {
      final (user, phone, recoveryKey) = await firstDevice();
      final mac = await nextDevice(user, recoveryKey);
      phone.write(_a, 'before');
      await agree([phone, mac]);
      final old = phone.note.key!;
      final server = RawUser.of(phone.client);
      final before = (await server.entry(_drafts))!;
      // The server helps whoever has the old key: it lets no new one be made.
      for (final device in [phone, mac]) {
        device.line.answer = (request) =>
            isNewKey(request) ? (403, {'errcode': 'M_FORBIDDEN'}) : null;
      }
      final next = await phone.account.createIdentity(replace: true);
      await phone.reaches(SharingState.needsKey);
      phone.write(_b, 'after');
      await mac.reaches(SharingState.notConfirmed);
      await mac.account.ownIdentity.confirmWithKey(next);
      await mac.reaches(SharingState.needsKey);
      mac.write(_b, 'after, on the Mac');
      await Future<void>.delayed(const Duration(seconds: 1));
      for (final device in [phone, mac]) {
        expect(device.note.key, isNull);
        expect(device.note.isFormerEntry(old.mark), isTrue);
      }
      expect(await server.entry(_drafts), before);
      // The same after a restart. The texts are all here, and go on with a new
      // key.
      await phone.close();
      await phone.open();
      await phone.reaches(SharingState.needsKey);
      phone.line.answer = mac.line.answer = null;
      // Nobody is a full device under the new identity, so each needs the key.
      await phone.sharing.turnOn(recoveryKey: next);
      await mac.sharing.turnOn(recoveryKey: next);
      await agree([phone, mac]);
      expect(phone.note.key!.bytes, isNot(old.bytes));
      expect(phone.texts, {_a: 'before', _b: 'after, on the Mac'});
    },
  );

  test(
    'a new identity ends the key, also if the program ended first',
    () async {
      final (_, phone, _) = await firstDevice();
      phone.write(_a, 'before');
      await agree([phone]);
      final old = phone.note.key!;
      // The identity is there and proven, and nothing else has happened yet.
      Storage? left;
      phone.line.cutsAfter = (request) {
        if (left != null ||
            request.method != 'PUT' ||
            !request.path.endsWith('/m.megolm_backup.v1')) {
          return false;
        }
        left = phone.storage.snapshot();
        return true;
      };
      final setup = await phone.account.ownIdentity.begin(replace: true);
      final recoveryKey = setup.recoveryKey;
      unawaited(
        setup
            .finish(recoveryKey, approve: byPassword)
            .then((_) {}, onError: (_) {}),
      );
      await eventually('the last step', () async => left);
      await phone.kill(left);
      await phone.reaches(SharingState.needsKey);
      expect(phone.note.key, isNull);
      await phone.sharing.turnOn(recoveryKey: recoveryKey);
      await agree([phone]);
      expect(phone.note.key!.bytes, isNot(old.bytes));
      expect(phone.texts, {_a: 'before'});
    },
  );

  test('a new identity from another app that keeps the recovery key', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    phone.write(_a, 'before');
    await agree([phone]);
    final old = phone.note.key!;
    final other = await otherDevice(user);
    addTearDown(other.dispose);
    await eventually(
      'the recovery key',
      () async => other.encryption!.ssss.defaultKeyId,
    );
    final bootstrap = other.encryption!.bootstrap()
      ..wipeSsss(false)
      ..useExistingSsss(true);
    await bootstrap.newSsssKey!.unlock(recoveryKey: recoveryKey);
    await bootstrap.openExistingSsss();
    await bootstrap.wipeCrossSigning(true);
    await bootstrap.askSetupCrossSigning(
      setupMasterKey: true,
      setupSelfSigningKey: true,
      setupUserSigningKey: true,
    );
    await phone.reaches(SharingState.notConfirmed);
    await phone.account.ownIdentity.confirmWithKey(recoveryKey);
    await agree([phone]);
    expect(phone.note.key!.bytes, isNot(old.bytes));
    expect(phone.texts, {_a: 'before'});
  });

  test(
    'a replaced key under another name, in an entry that looks new',
    () async {
      final (_, phone, recoveryKey) = await firstDevice();
      final old = phone.note.key!;
      final server = RawUser.of(phone.client);
      final oldEntry = (await server.entry(types.key))!;
      final described =
          phone.client.accountData['m.secret_storage.key.${old.id}']!.content;
      await phone.sharing.turnOff(everywhere: true);
      await phone.sharing.turnOn(recoveryKey: recoveryKey);
      await agree([phone]);
      final right = phone.note.key!;
      expect(right.bytes, isNot(old.bytes));

      // Everything in it is what the server has seen before.
      final id = 'A${old.id}';
      await server.setEntry('m.secret_storage.key.$id', {...described});
      await eventually(
        'the description',
        () async => phone.client.encryption!.ssss.isKeyValid(id) ? true : null,
      );
      final encrypted = oldEntry['encrypted']! as Map<String, Object?>;
      await server.setEntry(types.key, {
        'encrypted': {...encrypted, 'another': encrypted.values.single},
      });
      await phone.shows((s) => s.state != SharingState.active);
      await phone.sharing.turnOn(recoveryKey: recoveryKey);
      await agree([phone]);
      expect(phone.note.key!.bytes, isNot(old.bytes));
    },
  );

  test('a key that is replaced during a turn is not used any more', () async {
    final (_, phone, _) = await firstDevice(speed: 1);
    phone.write(_a, 'first');
    await phone.sharing.setValue(SharedKind.pins, _a, {'order': 1});
    await agree([phone]);
    final server = RawUser.of(phone.client);
    final entry = (await server.entry(types.key))!;
    // While the drafts are on their way, another device replaces the key.
    var isTold = false;
    phone.line.holds = (request) {
      if (isTold ||
          request.method != 'PUT' ||
          !request.path.endsWith(_drafts)) {
        return null;
      }
      isTold = true;
      return Future(() async {
        final told = phone.client.onSync.stream.firstWhere(
          (sync) => sync.accountData?.any((e) => e.type == types.key) ?? false,
        );
        await server.setEntry(types.key, {
          'encrypted': {
            'another':
                (entry['encrypted']! as Map<String, Object?>).values.single,
          },
        });
        await told;
      });
    };
    await phone.sharing.setValue(SharedKind.pins, _b, {'order': 2});
    phone.write(_b, 'second');
    await phone.shows((s) => s.state != SharingState.active);
    expect(isTold, isTrue);
    await Future<void>.delayed(const Duration(seconds: 3));
    final pins = await phone.onServer(SharedKind.pins);
    expect(pins!.records.keys, [_a], reason: 'nothing new with the old key');
    expect(phone.sharing.valuesOf(SharedKind.pins), hasLength(2));
  });

  test('nothing on the disk tells the key once it is off', () async {
    final (user, phone, _) = await firstDevice(isPlain: true);
    final secret = phone.note.key!.secret;
    final mac = await SharingApp.signIn(user, isPlain: true);
    await compareOwn(mac, phone);
    await mac.reaches(SharingState.active);
    // Now the answer is the last thing that the phone has sent to the Mac.
    await mac.sharing.turnOff(everywhere: false);
    await mac.sharing.turnOn();
    await mac.reaches(SharingState.active);
    for (final device in [phone, mac]) {
      expect(await device.storage.dump(), contains(secret), reason: 'control');
      await device.sharing.turnOff(everywhere: false);
      expect(await device.storage.dump(), isNot(contains(secret)));
    }
  });

  test('an answer that could not be sent does not wait', () async {
    final (user, phone, _) = await firstDevice();
    final mac = await SharingApp.signIn(user);
    await compareOwn(mac, phone);
    await mac.reaches(SharingState.active);
    // Asked again, but the line is down while the phone answers.
    final macId = mac.client.deviceID!;
    await mac.sharing.turnOff(everywhere: false);
    var isRefused = false;
    phone.line.answer = (request) {
      if (!request.path.contains('/sendToDevice/')) return null;
      isRefused = true;
      return (502, 'nothing');
    };
    await mac.sharing.turnOn();
    await eventually('the answer', () async => isRefused ? true : null);
    // The user says that it is somebody else's after all.
    await phone.account.ownIdentity.setOwner(macId, isMine: false);
    phone.line.answer = null;
    // Something else for that device takes along what waits.
    await phone.client.sendToDeviceEncrypted(
      [phone.client.userDeviceKeys[phone.client.userID]!.deviceKeys[macId]!],
      'org.example.app.last',
      {'last': 1},
    );
    await staysSo(() => mac.note.key, isNull, time: const Duration(seconds: 3));
    await mac.reaches(SharingState.waitingForDevice);
  });

  test(
    'an answer that waits behind another message is asked for again',
    () async {
      final (user, phone, _) = await firstDevice();
      final mac = await SharingApp.signIn(user);
      await compareOwn(mac, phone);
      await mac.reaches(SharingState.active);
      final macId = mac.client.deviceID!;
      await mac.sharing.turnOff(everywhere: false);
      // Messages to a device go one after the other, and this one takes long.
      final go = Completer<void>();
      var isHeld = false;
      phone.line.holdsBefore = (request) {
        if (isHeld || !request.path.contains('/sendToDevice/')) return null;
        isHeld = true;
        return go.future;
      };
      final first = phone.client.sendToDeviceEncrypted(
        [phone.client.userDeviceKeys[phone.client.userID]!.deviceKeys[macId]!],
        'org.example.app.first',
        {'first': 1},
      );
      await eventually('the first one', () async => isHeld ? true : null);
      final asked = phone.client.onToDeviceEvent.stream.firstWhere(
        (e) => e.content['name'] == types.key,
      );
      await mac.sharing.turnOn();
      await asked;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await phone.account.ownIdentity.setOwner(macId, isMine: false);
      go.complete();
      await first;
      await staysSo(
        () => mac.note.key,
        isNull,
        time: const Duration(seconds: 2),
      );
      // Control: with a yes the same question is answered.
      await mac.sharing.turnOff(everywhere: false);
      await phone.account.ownIdentity.setOwner(macId, isMine: true);
      await mac.sharing.turnOn();
      await mac.reaches(SharingState.active);
    },
  );

  test('a server that shows another entry every moment', () async {
    final (user, phone, _) = await firstDevice();
    final mac = await SharingApp.signIn(user, speed: 1);
    await compareOwn(mac, phone);
    await mac.reaches(SharingState.active);
    final server = RawUser.of(phone.client);
    final entry = (await server.entry(types.key))!;
    final part = (entry['encrypted']! as Map<String, Object?>).values.single;
    final before = mac.line.writes('/sendToDevice/').length;
    for (var i = 0; i < 25; i++) {
      final told = mac.client.onSync.stream.firstWhere(
        (sync) => sync.accountData?.any((e) => e.type == types.key) ?? false,
      );
      await server.setEntry(types.key, {
        'encrypted': {'made up $i': part},
      });
      await told;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final questions = mac.line.writes('/sendToDevice/').length - before;
    expect(questions, inInclusiveRange(2, 7));
    await server.setEntry(types.key, entry);
    await agree([phone, mac]);
  });

  test('restarts do not allow more writes', () async {
    final (_, phone, _) = await firstDevice(speed: 1);
    phone.write(_a, 'old');
    await agree([phone]);
    final server = RawUser.of(phone.client);
    final old = (await server.entry(_drafts))!;
    phone.write(_a, 'new');
    await agree([phone]);
    // Whenever the program starts, the server shows the old state.
    for (var i = 0; i < 8; i++) {
      await phone.close();
      await server.setEntry(_drafts, old);
      await phone.open();
      await phone.reaches(SharingState.active);
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    expect(phone.line.writes(_drafts).length, inInclusiveRange(4, 7));
    expect(phone.texts, {_a: 'new'});
    expect(utf8.encode(jsonEncode(old)).length, greaterThan(4096));
  });

  test('what the server took is noted before it tells so', () async {
    final (_, phone, _) = await firstDevice(isPlain: true);
    await agree([phone]);
    // No news come any more, also not of the own write.
    phone.line.holds = (request) =>
        request.path.endsWith('/sync') ? Completer<void>().future : null;
    phone.write(_a, 'taken');
    await eventually(
      'the draft',
      () async => (await phone.onServer(SharedKind.drafts))?.records[_a],
    );
    await phone.close();
    // Otherwise it would come back as new, months after it was sent elsewhere.
    final rows = await phone.storage.inspect(
      'matrix_work',
      (db) => db.query('shared'),
    );
    expect(rows.single['shared_at'], rows.single['changed_at']);
  });

  test('a message does not wait for what is shared', () async {
    final (user, phone, _) = await firstDevice();
    final mac = await SharingApp.signIn(user);
    await compareOwn(mac, phone);
    await mac.reaches(SharingState.active);
    final chat = await phone.account.createChat(const [], name: 'Notes');
    await until(
      phone.account.chatUpdates,
      () => phone.account.chats,
      (chats) => chats.any((c) => c.id == chat),
    );
    final timeline = await phone.account.openTimeline(chat);
    addTearDown(timeline.close);
    // No request of ours is ever answered.
    var held = 0;
    phone.line.holdsBefore = (request) {
      if (!request.path.contains(types.prefix)) return null;
      held++;
      return Completer<void>().future;
    };
    phone.write(chat, 'a draft that hangs');
    await eventually('the request', () async => held > 0 ? true : null);
    final watch = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      await timeline.send('message $i');
    }
    await until(
      timeline.states,
      () => timeline.state,
      (s) =>
          s.messages.length >= 5 &&
          s.messages.every((m) => m.delivery != Delivery.sending),
    );
    // ignore: avoid_print
    print('5 messages in ${watch.elapsedMilliseconds} ms');
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
