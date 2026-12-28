// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/identity_guard.dart';
import 'package:app_matrix/src/shared_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/disk_search.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';
import '../support/waiting.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';
final _drafts = types.of(SharedKind.drafts);
final _pins = types.of(SharedKind.pins);

/// What a server, another device of the user, or the end of the program at any
/// moment can do to what the devices share.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  /// The one encrypted part of [entry], after [change].
  Entry changed(Entry entry, void Function(Map<String, Object?> part) change) {
    final copy = jsonDecode(jsonEncode(entry)) as Entry;
    change(
      (copy['encrypted']! as Map<String, Object?>).values.single! as Entry,
    );
    return copy;
  }

  String flipped(Object? text) {
    final bytes = base64.decode(text! as String);
    bytes[bytes.length ~/ 2] ^= 4;
    return base64.encode(bytes);
  }

  test('a server that changes, cuts, exchanges and makes up entries', () async {
    final (user, phone, recoveryKey) = await firstDevice(speed: 50);
    phone.write(_a, specialText);
    await phone.sharing.setValue(SharedKind.pins, _b, {'order': 1});
    await agree([phone]);
    final server = RawUser.of(phone.client);
    final good = (await server.entry(_drafts))!;
    final pins = (await server.entry(_pins))!;
    final id = phone.note.key!.id;
    var nested = <String, Object?>{};
    for (var i = 0; i < 50; i++) {
      nested = {'encrypted': nested};
    }
    final attacks = <String, Entry>{
      'start value': changed(good, (p) => p['iv'] = flipped(p['iv'])),
      'text': changed(good, (p) => p['ciphertext'] = flipped(p['ciphertext'])),
      'check': changed(good, (p) => p['mac'] = flipped(p['mac'])),
      'cut': changed(
        good,
        (p) => p['ciphertext'] = '${p['ciphertext']}'.substring(0, 1000),
      ),
      'no parts': changed(good, (p) => p.clear()),
      'numbers': changed(good, (p) => p['iv'] = 7),
      'not Base64': changed(good, (p) => p['ciphertext'] = 'äöü'),
      'too long': changed(good, (p) => p['ciphertext'] = 'A' * 1000000),
      'the pins': pins,
      'gone': {},
      'nothing in it': {'encrypted': <String, Object?>{}},
      'a number': {'encrypted': 5},
      'a list': {
        'encrypted': [1, 2],
      },
      'nested': nested,
      'in the clear': {
        'v': 1,
        'horizon': 0,
        'records': [
          {
            'k': _a,
            't': 9007199254740991,
            'd': 'X',
            'v': {'text': 'made up'},
          },
        ],
      },
      'for a key nobody has': {
        'encrypted': {'invented': (good['encrypted']! as Map).values.single},
      },
    };
    for (final MapEntry(key: what, value: entry) in attacks.entries) {
      await server.setEntry(_drafts, entry);
      await agree([phone], reason: what);
      expect(phone.texts, {_a: specialText}, reason: what);
      expect(phone.sharing.status.unreadable, isEmpty, reason: what);
      // It repairs a damaged one once in a session.
      await phone.close();
      await phone.open();
      await phone.reaches(SharingState.active);
    }
    // The second time it waits for somebody who knows more.
    for (final time in [1, 2]) {
      await server.setEntry(
        _drafts,
        changed(
          good,
          (p) => p['mac'] = flipped('${p['mac']}')..replaceAll('$time', 'A'),
        ),
      );
      if (time == 1) await agree([phone]);
    }
    await phone.shows((s) => s.unreadable.contains(SharedKind.drafts));
    final writes = phone.writes;
    phone.write(_b, 'meanwhile');
    await staysSo(() => phone.writes, writes, time: const Duration(seconds: 1));
    // A new device has nothing to put in its place, and says so.
    final mac = await SharingApp.signIn(user, speed: 50);
    await mac.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await mac.account.ownIdentity.confirmWithKey(recoveryKey);
    await mac.shows((s) => s.unreadable.contains(SharedKind.drafts));
    expect(mac.sharing.valuesOf(SharedKind.pins), {
      _b: {'order': 1},
    });
    await phone.close();
    await phone.open();
    await agree([phone, mac]);
    expect(mac.texts, {_a: specialText, _b: 'meanwhile'});
    expect(id, mac.note.key!.id);
  });

  test('a server that brings back old states, once and always', () async {
    // An hour takes 12 seconds.
    final (user, phone, recoveryKey) = await firstDevice(speed: 300);
    final server = RawUser.of(phone.client);
    phone
      ..write(_a, 'old')
      ..write(_b, 'to be sent');
    await agree([phone]);
    final old = (await server.entry(_drafts))!;
    phone
      ..write(_a, 'new')
      ..write(_b, null);
    await agree([phone]);
    await server.setEntry(_drafts, old);
    await agree([phone]);
    expect(phone.texts, {_a: 'new'});

    // A device that is new cannot know better, but the first one puts it right.
    await phone.close();
    await server.setEntry(_drafts, old);
    final mac = await nextDevice(user, recoveryKey, speed: 300);
    await until(
      mac.account.draftChanges.map((_) => 1),
      () => 1,
      (_) => mac.texts.isNotEmpty,
    );
    expect(mac.texts, {_a: 'old', _b: 'to be sent'});
    await phone.open();
    await agree([phone, mac]);
    expect(mac.texts, {_a: 'new'});
    await mac.close();

    // Whatever it is given, it always shows the old one.
    var isOver = false;
    var puts = 0;
    phone.line.holds = (request) {
      if (isOver ||
          request.method != 'PUT' ||
          !request.path.endsWith(_drafts)) {
        return null;
      }
      puts++;
      return server.setEntry(_drafts, old);
    };
    await server.setEntry(_drafts, old);
    final watch = Stopwatch()..start();
    await Future<void>.delayed(const Duration(seconds: 12));
    final hours = watch.elapsed.inMilliseconds * 300 / 3600000;
    // ignore: avoid_print
    print('$puts writes in ${hours.toStringAsFixed(1)} hours');
    expect(puts, inInclusiveRange(3, 30 * hours.ceil()));
    expect(phone.texts, {_a: 'new'});
    isOver = true;
    phone.write(_a, 'newest');
    await agree([phone]);
  });

  test('a server that loses, withholds and delays', () async {
    final (user, phone, recoveryKey) = await firstDevice(speed: 50);
    final mac = await nextDevice(user, recoveryKey, speed: 50);
    // Says yes and keeps nothing.
    var lost = 0;
    phone.line.answer = (request) {
      if (request.method != 'PUT' || !request.path.endsWith(_drafts)) {
        return null;
      }
      return ++lost <= 2 ? (200, <String, Object?>{}) : null;
    };
    phone.write(_a, 'lost');
    await eventually('the lost write', () async => lost == 1 ? true : null);
    // Nothing tells of it. With the next change all of it goes out again.
    await staysSo(
      () => mac.texts,
      isEmpty,
      time: const Duration(milliseconds: 500),
    );
    phone.write(_b, 'lost too');
    await eventually('the second', () async => lost == 2 ? true : null);
    phone.write(_b, 'there');
    await agree([phone, mac]);
    expect(mac.texts, {_a: 'lost', _b: 'there'});
    phone.line.answer = null;

    // Answers come late, in the wrong order.
    final random = Random(3);
    for (final device in [phone, mac]) {
      device.line.holds = (request) => request.path.contains(types.prefix)
          ? Future.delayed(Duration(milliseconds: random.nextInt(400)))
          : null;
    }
    for (var i = 0; i < 6; i++) {
      phone.write(_a, 'phone $i');
      mac.write(_b, 'Mac $i');
      await Future<void>.delayed(Duration(milliseconds: random.nextInt(300)));
    }
    await agree([phone, mac]);
    expect(mac.texts, {_a: 'phone 5', _b: 'Mac 5'});
    phone.line.holds = mac.line.holds = null;

    // It hides everything of ours from a new device. That one makes a key of
    // its own, and the others wait for the recovery key instead of writing with
    // one that is not known to be right.
    final tablet = await SharingApp.signIn(user, speed: 50);
    Object? hide(Object? json) => switch (json) {
      final Map<String, Object?> map => {
        for (final MapEntry(:key, :value) in map.entries)
          if (!key.startsWith(types.prefix)) key: hide(value),
      },
      final List<Object?> list => [
        for (final one in list)
          if (one is! Map || !'${one['type']}'.startsWith(types.prefix))
            hide(one),
      ],
      _ => json,
    };
    await tablet.close();
    tablet.line
      ..change = ((_, json) => hide(json))
      ..answer = (request) =>
          request.method == 'GET' && request.path.contains(types.prefix)
          ? (404, {'errcode': 'M_NOT_FOUND'})
          : null;
    // As if it had just signed in: nothing is known from before.
    await tablet.open();
    await tablet.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.account.ownIdentity.confirmWithKey(recoveryKey);
    tablet.write('!c:example.org', 'on the tablet');
    await phone.reaches(SharingState.needsKey);
    tablet.line
      ..change = null
      ..answer = null;
    for (final device in [phone, mac]) {
      await device.sharing.turnOn(recoveryKey: recoveryKey);
    }
    await agree([phone, mac, tablet]);
    expect(phone.texts, hasLength(3));
  });

  test('a server that refuses for a while', () async {
    final (user, phone, recoveryKey) = await firstDevice(speed: 50);
    final mac = await nextDevice(user, recoveryKey, speed: 50);
    final tries = <Duration>[];
    final watch = Stopwatch()..start();
    void answer(Reply reply, {int times = 1}) {
      tries.clear();
      phone.line.answer = (request) {
        if (request.method != 'PUT' || !request.path.endsWith(_drafts)) {
          return null;
        }
        tries.add(watch.elapsed);
        return tries.length <= times ? reply : null;
      };
    }

    // It wants to be left alone for 100 seconds.
    answer((429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100000}));
    phone.write(_a, 'later');
    await agree([phone, mac]);
    expect(tries, hasLength(2));
    expect(
      tries[1] - tries[0],
      greaterThanOrEqualTo(const Duration(seconds: 2)),
    );

    // What stands before it answers in its own words.
    answer((503, '<html>'), times: 4);
    phone.write(_a, 'after a fault');
    await agree([phone, mac]);
    expect(tries, hasLength(5));

    // It takes less than what there is: some of it stays here.
    for (var i = 0; i < 9; i++) {
      phone.write('!$i:example.org', '$i ${'ö' * 400}');
    }
    phone.line.answer = (request) =>
        request.method == 'PUT' &&
            request.path.endsWith(_drafts) &&
            '${request.body}'.length > 8000
        ? (413, '<html>')
        : null;
    await phone.shows((s) => s.full.contains(SharedKind.drafts));
    await eventually(
      'what has room',
      () async => mac.texts.length > 2 ? true : null,
    );
    expect(phone.texts, hasLength(10));
    expect(mac.texts.length, lessThan(10));
    // After the next start it tries again with all of it.
    phone.line.answer = null;
    await phone.close();
    await phone.open();
    await agree([phone, mac]);
    expect(mac.texts, hasLength(10));
  });

  test('a newer version of the app is not written over', () async {
    final (_, phone, _) = await firstDevice(speed: 50);
    phone.write(_a, 'text');
    await agree([phone]);
    final server = RawUser.of(phone.client);
    final key = phone.note.key!;
    final newer = await key.seal(_drafts, const SharedState(version: 2));
    await server.setEntry(_drafts, newer);
    await phone.shows((s) => s.newer.contains(SharedKind.drafts));
    phone.write(_b, 'stays here');
    // Everything else goes on.
    await phone.sharing.setValue(SharedKind.pins, _a, {'order': 1});
    await eventually(
      'the pin',
      () async => (await phone.onServer(SharedKind.pins))?.records[_a],
    );
    expect(await server.entry(_drafts), newer);
    expect(phone.texts, hasLength(2));

    // Of the same version, but with fields this one does not know.
    const state = SharedState(
      records: {
        _a: SharedRecord(
          _a,
          Stamp(9000000000000, 'NEWER'),
          {'text': 'from a newer app', 'mood': 'ü'},
          unknown: {'beside': 1},
        ),
      },
      unknown: {'above': 2},
    );
    await server.setEntry(_drafts, await key.seal(_drafts, state));
    await phone.shows((s) => s.newer.isEmpty);
    phone.write(_a, 'changed here');
    await agree([phone]);
    final after = (await phone.onServer(SharedKind.drafts))!;
    expect(after.unknown, {'above': 2});
    expect(after.records[_a]!.unknown, {'beside': 1});
    expect(after.records[_a]!.value, containsPair('mood', 'ü'));
    expect(after.records[_a]!.value, containsPair('text', 'changed here'));
  });

  test('the key reaches a full device that asks for it, and never another', () async {
    final (user, phone, _) = await firstDevice(speed: 50);
    phone.write(_a, 'text');
    await agree([phone]);
    final key = phone.note.key!;
    final client = phone.client;

    // A program that does what it wants, with a database that can be searched:
    // the workplace device that was changed by somebody.
    final folder = Storage.temporary();
    final directory = (await folder).directory;
    addTearDown(() async => (await folder).delete());
    final database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/work.db',
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final work = await otherDevice(user, database: database);
    addTearDown(work.dispose);
    work.verificationMethods = {KeyVerificationMethod.emoji};
    final received = <ToDeviceEvent>[];
    work.onToDeviceEvent.stream.listen(received.add);
    final comparison = await compare(phone.account, work);
    expect(comparison.asksOwner, isTrue);
    var asked = 0;

    DeviceKeys keysOf(Client from, Client of) =>
        from.userDeviceKeys[from.userID]!.deviceKeys[of.deviceID]!;

    /// Asks in every way, and waits until all answers would be there.
    Future<String> ask() async {
      var id = '';
      final mine = keysOf(work, client);
      // The right one comes last: another one would take its place.
      for (final (name, mark) in [
        (types.key, 'another'),
        (types.key, null),
        (_drafts, key.mark),
        (types.key, key.mark),
      ]) {
        id = 'question${asked++}';
        await work.sendToDeviceEncrypted(
          [mine],
          EventTypes.SecretRequest,
          {
            'action': 'request',
            'requesting_device_id': work.deviceID,
            'request_id': id,
            'name': name,
            types.wanted: ?mark,
          },
        );
      }
      await work.encryption!.ssss.request(types.key, [mine]);
      // And one that is not encrypted.
      await work.sendToDevice(EventTypes.SecretRequest, 'plain${asked++}', {
        work.userID!: {
          client.deviceID!: {
            'action': 'request',
            'requesting_device_id': work.deviceID,
            'request_id': 'plain',
            'name': types.key,
            types.wanted: key.mark,
          },
        },
      });
      await Future<void>.delayed(const Duration(seconds: 1));
      final last = 'last${asked++}';
      await client.sendToDeviceEncrypted(
        [keysOf(client, work)],
        'org.example.app.last',
        {'last': last},
      );
      await eventually(
        'the last message',
        () async =>
            received.any((e) => e.content['last'] == last) ? true : null,
      );
      return id;
    }

    /// The SDK also asks for other secrets by itself.
    Set<Object?> answers() => {
      for (final event in received)
        if (event.type == EventTypes.SecretSend &&
            (event.content['secret'] == key.secret ||
                '${event.content['request_id']}'.startsWith('question')))
          event.content['request_id'],
    };
    Map<String, Set<String>> found() =>
        findOnDisk(directory, [Mark.bytes('key', key.bytes)]);

    await ask();
    expect(answers(), isEmpty, reason: 'the question is open');
    await comparison.setOwner(isMine: false);
    await ask();
    expect(answers(), isEmpty, reason: 'of somebody else');
    expect(found(), isEmpty);
    // Control: the yes answers the last question, which was right.
    received.clear();
    final last = await ask();
    expect(answers(), isEmpty);
    await phone.account.ownIdentity.setOwner(work.deviceID!, isMine: true);
    await eventually('the key', () async => answers().isEmpty ? null : true);
    expect(answers(), {last});
    final right = await work.encryption!.ssss.getCached(types.key);
    expect(right, isNull, reason: 'the SDK keeps nothing it did not ask for');
    expect(
      received
          .firstWhere((e) => e.content['request_id'] == last)
          .content['secret'],
      key.secret,
    );
    // Even a full device gets the key only for the entry in which it lies.
    // Otherwise it could take it for that of another one.
    received.clear();
    await work.sendToDeviceEncrypted(
      [keysOf(work, client)],
      EventTypes.SecretRequest,
      {
        'action': 'request',
        'requesting_device_id': work.deviceID,
        'request_id': 'question of another',
        'name': types.key,
        types.wanted: 'another',
      },
    );
    await staysSo(() => answers(), isEmpty, time: const Duration(seconds: 1));
    // Taken back: nothing more is sent.
    await phone.account.ownIdentity.setOwner(work.deviceID!, isMine: false);
    received.clear();
    await ask();
    expect(answers(), isEmpty);
  });

  test('a foreign key that is offered', () async {
    final (user, phone, _) = await firstDevice(speed: 50);
    final mac = await SharingApp.signIn(user, speed: 50);
    await compareOwn(mac, phone);
    await mac.reaches(SharingState.active);
    phone.write(_a, 'text');
    await agree([phone, mac]);
    final server = RawUser.of(phone.client);
    final good = (await server.entry(types.key))!;
    final right = mac.note.key!;

    // Made by the server and a device together: a key they know, described as
    // ours, and an entry for it.
    final foreign = Uint8List.fromList(List.filled(32, 7));
    final described = await SSSS.encryptAes(zeroStr, foreign, '');
    await server.setEntry('m.secret_storage.key.for/ged+', {
      'algorithm': 'm.secret_storage.v1.aes-hmac-sha2',
      'name': types.keyName,
      'iv': described.iv,
      'mac': described.mac,
    });
    expect(
      await server.entry('m.secret_storage.key.for/ged+'),
      containsPair('mac', described.mac),
    );
    // A confirmed device that is not a full one.
    final work = await otherDevice(user);
    addTearDown(work.dispose);
    work.verificationMethods = {KeyVerificationMethod.emoji};
    final asked = <ToDeviceEvent>[];
    work.onToDeviceEvent.stream.listen(asked.add);
    await compare(phone.account, work);
    await eventually(
      'the third device',
      () async =>
          mac
                  .client
                  .userDeviceKeys[work.userID]
                  ?.deviceKeys[work.deviceID]
                  ?.verified ??
              false
          ? true
          : null,
    );
    Future<void> offer(SharingApp to, String id) => work.sendToDeviceEncrypted(
      [work.userDeviceKeys[work.userID]!.deviceKeys[to.client.deviceID]!],
      EventTypes.SecretSend,
      {'request_id': id, 'secret': base64.encode(foreign)},
    );
    await offer(mac, 'invented');
    await staysSo(
      () => mac.note.key!.id,
      right.id,
      time: const Duration(milliseconds: 500),
    );

    // The server shows an entry nobody knows. Both stop and ask each other,
    // but not the third one, and take nothing from it.
    final questions = <Map<String, Object?>>[];
    phone.client.onToDeviceEvent.stream
        .where((e) => e.type == EventTypes.SecretRequest)
        .listen((e) => questions.add(e.content));
    final forged = changed(good, (p) => p['mac'] = flipped(p['mac']));
    await server.setEntry(types.key, forged);
    await mac.reaches(SharingState.waitingForDevice);
    final question = await eventually(
      'the question',
      () async => questions.where((q) => q['name'] == types.key).firstOrNull,
    );
    await offer(mac, question['request_id']! as String);
    // Nor from a full one that does not have the right one.
    await phone.client.sendToDeviceEncrypted(
      [
        phone.client.userDeviceKeys[work.userID]!.deviceKeys[mac
            .client
            .deviceID]!,
      ],
      EventTypes.SecretSend,
      {
        'request_id': question['request_id'],
        'secret': base64.encode(List.filled(32, 9)),
      },
    );
    final writes = mac.writes;
    mac.write(_b, 'not for them');
    await staysSo(() => mac.writes, writes, time: const Duration(seconds: 1));
    expect(mac.note.key!.id, right.id);
    expect(asked.where((e) => e.type == EventTypes.SecretRequest), isEmpty);
    // The right entry again, and all goes on.
    await server.setEntry(types.key, good);
    await agree([phone, mac]);
    expect(phone.texts, {_a: 'text', _b: 'not for them'});

    // Somebody who counts no more when the answer comes.
    await mac.sharing.turnOff(everywhere: false);
    phone.line.holdsBefore = (request) =>
        request.path.contains('/sendToDevice/')
        ? Future.delayed(const Duration(seconds: 2))
        : null;
    await mac.sharing.turnOn();
    await mac.reaches(SharingState.waitingForDevice);
    await mac.account.ownIdentity.setOwner(
      phone.client.deviceID!,
      isMine: false,
    );
    await staysSo(() => mac.note.key, isNull, time: const Duration(seconds: 4));
  });

  test('nothing goes out under these names but what is encrypted', () async {
    final (_, phone, _) = await firstDevice();
    phone.write(_a, 'text');
    await agree([phone]);
    final client = phone.client;
    final key = phone.note.key!;
    final good = await key.seal(_drafts, const SharedState());
    Future<void> put(IdentityPermit? permit, String type, Entry content) {
      Future<void> send() =>
          client.setAccountData(client.userID!, type, content);
      return permit == null ? send() : permit.run(send);
    }

    final refused = throwsA(isA<AccountException>());
    final description = {
      ...client.accountData['m.secret_storage.key.${key.id}']!.content,
    };
    final ours = phone.line.writes('/account_data/').length;
    // Only with the permit of sharing.
    await expectLater(put(null, _drafts, good), refused);
    final others = [
      IdentityPermit.identity(replaces: null, mayReplace: true),
      IdentityPermit.backup(mayReplace: true),
    ];
    for (final other in others) {
      other.isAgreed = true;
      await expectLater(put(other, _drafts, good), refused);
    }
    final permit = IdentityPermit.sharing();
    for (final (type, content) in <(String, Entry)>[
      (_drafts, const SharedState().toJson()),
      (_drafts, {...good, 'text': 'beside it'}),
      (_drafts, {'encrypted': <String, Object?>{}}),
      (_drafts, changed(good, (p) => p['text'] = 'in it')),
      (_drafts, changed(good, (p) => p.remove('mac'))),
      (types.key, {'key': 'x'}),
      // Nothing of the identity, and no description but a new one of ours.
      (EventTypes.CrossSigningMasterKey, good),
      (EventTypes.MegolmBackup, good),
      (EventTypes.SecretStorageDefaultKey, {'key': key.id}),
      ('m.secret_storage.key.${key.id}', description),
      ('m.secret_storage.key.new', {...description, 'name': 'another'}),
    ]) {
      await expectLater(
        put(permit, type, content),
        refused,
        reason: '$type $content',
      );
    }
    expect(phone.line.writes('/account_data/').length, ours);
    // Nor where the names may not be used yet, whatever is left from before.
    final here = client.homeserver;
    client.homeserver = Uri.parse('https://example.test');
    await expectLater(put(permit, _pins, good), refused);
    client.homeserver = here;
    expect(phone.line.writes('/account_data/').length, ours);
    // Control, and its end.
    await put(permit, _pins, await key.seal(_pins, const SharedState()));
    await put(permit, 'm.secret_storage.key.new', description);
    expect(phone.line.writes('/account_data/').length, ours + 2);
    permit.end();
    await expectLater(put(permit, _pins, good), refused);
  });

  test('a workplace device takes no part', () async {
    final (user, phone, _) = await firstDevice(speed: 50);
    phone.write(_a, 'Zeisigwort');
    await agree([phone]);
    final line = Meddler();
    final storage = await Storage.temporary(isPlain: true);
    addTearDown(storage.delete);
    final work = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      httpClient: line,
    );
    addTearDown(work.close);
    await work.signInAs(user);
    await work.reaches(AccountState.online);
    expect(work.sharing, isNull);
    final asked = phone.account.ownIdentity.requests.first;
    await work.ownIdentity.shows((s) => s.hasOtherDevices);
    final started = await work.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await started.reaches(ComparisonState.comparing);
    await request.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await request.answer(isSame: true);
    await request.reaches(ComparisonState.confirmed);
    // Even if somebody says yes by mistake, it asks for nothing and drops what
    // comes.
    await request.setOwner(isMine: true);
    await phone.client.updateUserDeviceKeys(
      additionalUsers: {phone.client.userID!},
    );
    await phone.client.sendToDeviceEncrypted(
      [
        phone.client.userDeviceKeys[phone.client.userID]!.deviceKeys[work
            .sdkClient!
            .deviceID]!,
      ],
      EventTypes.SecretSend,
      {'request_id': 'x', 'secret': phone.note.key!.secret},
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      [for (final r in line.passed) '${r.path} ${r.body}'].join(),
      isNot(contains(types.prefix)),
    );
    final marks = [
      Mark('draft', 'Zeisigwort'),
      Mark.bytes('key', phone.note.key!.bytes),
      Mark('names', '${types.prefix}.shared'),
    ];
    expect(findOnDisk(storage.directory, marks), isEmpty);
  });

  group('killed at every step', () {
    /// Counts what goes to and comes from the server for sharing, and keeps
    /// what is on the disk at the moment number [at].
    Future<Storage?> Function() killedAt(SharingApp app, int at) {
      var count = 0;
      Storage? left;
      bool isIt(Passing request) {
        final concerns =
            request.path.contains(types.prefix) ||
            '${request.body}'.contains(types.keyName);
        if (!concerns || left != null || count++ != at) return false;
        left = app.storage.snapshot();
        return true;
      }

      app.line
        ..cutsBefore = isIt
        ..cutsAfter = isIt;
      return () async => left;
    }

    test('while the key is made', () async {
      var at = 0;
      for (var isKilled = true; isKilled; at++) {
        final user = await register('alice');
        final phone = await SharingApp.signIn(user, speed: 50);
        final killed = killedAt(phone, at);
        await phone.account.ownIdentity.reaches(IdentityState.missing);
        final setup = await phone.account.ownIdentity.begin();
        final recoveryKey = setup.recoveryKey;
        await phone.account.saveDraft(
          _a,
          const Draft(specialText),
          isUrgent: true,
        );
        final finished = setup
            .finish(recoveryKey, approve: byPassword)
            .then((_) {}, onError: (_) {});
        await Future.any([
          finished,
          Future<void>.delayed(const Duration(seconds: 20)),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final left = await killed();
        isKilled = left != null;
        await phone.kill(left);
        await phone.account.ownIdentity.reaches(IdentityState.confirmed);
        await phone.shows(
          (s) => const {
            SharingState.active,
            SharingState.needsKey,
          }.contains(s.state),
        );
        if (phone.sharing.status.state == SharingState.needsKey) {
          await phone.sharing.turnOn(recoveryKey: recoveryKey);
        }
        await agree([phone], reason: 'killed at $at');
        final mac = await nextDevice(user, recoveryKey, speed: 50);
        await agree([phone, mac], reason: 'killed at $at');
        expect(mac.texts, {_a: specialText}, reason: 'killed at $at');
      }
      // ignore: avoid_print
      print('$at moments while the key is made');
      expect(at, greaterThan(6));
    });

    test(
      'while a change goes out, a key is replaced or sharing ends',
      () async {
        var (user, phone, recoveryKey) = await firstDevice(speed: 50);
        final mac = await nextDevice(user, recoveryKey, speed: 50);
        final element = await otherDevice(user);
        addTearDown(element.dispose);
        final counts = <String, int>{};
        for (final what in ['change', 'replace', 'off', 'on']) {
          var at = 0;
          for (var isKilled = true; isKilled; at++) {
            final reason = '$what, killed at $at';
            if (what != 'on' &&
                phone.sharing.status.state != SharingState.active) {
              await phone.sharing.turnOn(recoveryKey: recoveryKey);
              await mac.sharing.turnOn(recoveryKey: recoveryKey);
            }
            if (what == 'on' &&
                phone.sharing.status.state != SharingState.offEverywhere) {
              await phone.sharing.turnOff(everywhere: true);
            }
            if (what != 'on') {
              await agree([phone, mac], reason: 'before $reason');
            } else {
              await mac.reaches(SharingState.offEverywhere);
            }
            if (what == 'replace') {
              recoveryKey = await changeRecoveryKey(element, recoveryKey);
              await phone.shows((s) => !s.isRecoverable);
            }
            final killed = killedAt(phone, at);
            final chat = '!$what$at:example.org';
            await phone.account.saveDraft(
              chat,
              Draft('text $at'),
              isUrgent: true,
            );
            phone.sharing.hurry();
            mac.write('!mac$what$at:example.org', 'Mac $at');
            switch (what) {
              case 'off':
                await phone.sharing
                    .turnOff(everywhere: true)
                    .onError((_, _) {})
                    .timeout(const Duration(seconds: 5), onTimeout: () {});
              case 'on' || 'replace':
                await phone.sharing
                    .turnOn(recoveryKey: recoveryKey)
                    .onError((_, _) {})
                    .timeout(const Duration(seconds: 5), onTimeout: () {});
            }
            await Future<void>.delayed(const Duration(milliseconds: 700));
            final left = await killed();
            isKilled = left != null;
            await phone.kill(left);
            await phone.shows((s) => s.state != SharingState.unknown);
            await Future<void>.delayed(const Duration(milliseconds: 300));
            expect(phone.texts[chat], 'text $at', reason: reason);
            // It changes nothing for a device that has the right one.
            for (final device in [phone, mac]) {
              await device.sharing.turnOn(recoveryKey: recoveryKey);
            }
            await agree([phone, mac], reason: reason);
            expect(mac.texts[chat], 'text $at', reason: reason);
            expect(phone.texts, contains('!mac$what$at:example.org'));
            phone.write(chat, null);
            mac.write('!mac$what$at:example.org', null);
            await agree([phone, mac], reason: 'after $reason');
          }
          counts[what] = at;
        }
        // ignore: avoid_print
        print('moments: $counts');
        expect(counts.values, everyElement(greaterThan(1)));
      },
    );
  });
}
