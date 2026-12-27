// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 10))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/identity_guard.dart';
import 'package:app_matrix/src/recovery_renewal.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';

const _secrets = [
  EventTypes.CrossSigningMasterKey,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
  EventTypes.MegolmBackup,
];
const _foreign = 'org.example.other_app.secret';
const _a = '!a:example.org';

/// What a recovery key opens of the account, asked of the server alone and with
/// the unchanged functions of the SDK, as another app would do it: null for
/// what it does not open.
Future<Map<String, String?>> opens(
  RawUser server,
  String recoveryKey, {
  Iterable<String> types = _secrets,
}) async {
  final bytes = SSSS.decodeRecoveryKey(recoveryKey);
  return {
    for (final type in types)
      type: await () async {
        final all = (await server.entry(type))?['encrypted'];
        if (all is! Map) return null;
        for (final entry in all.values.cast<Map<String, Object?>>()) {
          try {
            return await SSSS.decryptAes(
              EncryptedContent(
                iv: entry['iv']! as String,
                ciphertext: entry['ciphertext']! as String,
                mac: entry['mac']! as String,
              ),
              bytes,
              type,
            );
          } catch (_) {} // for another key
        }
        return null;
      }(),
  };
}

/// The recovery key that other apps ask for.
Future<Object?> _inUse(RawUser server) async =>
    (await server.entry(EventTypes.SecretStorageDefaultKey))?['key'];

Matcher get _all => isNot(containsValue(isNull));
final _nothing = isA<Map<String, String?>>().having(
  (all) => all.values,
  'what it opens',
  everyElement(isNull),
);

/// A phone that is confirmed, with its recovery key and something shared.
Future<(String, SharingApp, String)> _phone({bool hasForeign = true}) async {
  final (user, phone, old) = await firstDevice();
  await phone.account.ownIdentity.shows((s) => s.canRenewKey);
  if (hasForeign) {
    // As another app stores a secret of its own.
    final handle = await openRecovery(phone.client, old);
    await handle.store(_foreign, 'theirs');
  }
  phone.write(_a, 'a draft');
  await agree([phone]);
  return (user, phone, old);
}

bool _isWrite(Passing request) =>
    request.method == 'PUT' && request.path.contains('/account_data/');

void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test(
    'a new recovery key opens everything, and the old one nothing',
    () async {
      final (user, phone, old) = await _phone();
      final mac = await SharingApp.signIn(user);
      await compareOwn(mac, phone);
      // Nobody has said on another device that this one is the user's.
      final tablet = await nextDevice(user, old);
      await agree([phone, mac, tablet]);
      final server = RawUser.of(phone.client);
      final before = await opens(server, old, types: [..._secrets, _foreign]);
      expect(before, _all);
      final sharingKey = phone.note.key!;
      final identity = phone.account.ownIdentity;
      final publicKey = phone.account.identityKey;
      final backup = await phone.client.backupOnServer();

      await expectLater(
        identity.renewKey('EsTc wrong'),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      final setup = await identity.renewKey(old);
      final next = setup.recoveryKey;
      expect(next, isNot(old));
      // Shown, but not typed back: nothing has changed.
      expect(await opens(server, next), _nothing);
      await expectLater(
        setup.finish(old, approve: byPassword),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      expect(setup.isOver, isFalse);
      expect(await opens(server, next), _nothing);
      expect(await opens(server, old), _all);

      await setup.finish(
        next.replaceAll(' ', '-'),
        approve: (_) async => fail('nothing to approve'),
      );
      expect(setup.isOver, isTrue);
      expect(() => setup.recoveryKey, throwsA(isA<AccountException>()));
      expect(await opens(server, next, types: [..._secrets, _foreign]), before);
      expect(
        await opens(server, old, types: [..._secrets, _foreign, types.key]),
        _nothing,
      );
      // The identity and the backup are what they were.
      expect(phone.account.identityKey, publicKey);
      expect((await phone.client.backupOnServer())!.version, backup!.version);
      expect(identity.status.shownKey, ShownKey.replaced);
      await identity.forgetShownKey();
      expect(identity.status.shownKey, ShownKey.none);
      await identity.shows((s) => s.canRenewKey);

      // What the devices share has a new key as well, and the other device goes
      // on without anything to do.
      await phone.shows((s) => s.isRecoverable);
      expect(phone.note.key!.bytes, isNot(sharingKey.bytes));
      // Whoever has the key from before, such as a lost device, reads no more.
      final drafts = types.of(SharedKind.drafts);
      expect(await sharingKey.open(drafts, await server.entry(drafts)), isNull);
      await mac.account.ownIdentity.shows((s) => s.canRenewKey);
      await agree([phone, mac]);
      await mac.shows((s) => s.state == SharingState.active && s.isRecoverable);
      mac.write(_a, 'from the Mac');
      await agree([phone, mac]);
      expect(phone.texts, {_a: 'from the Mac'});
      // One that was never compared keeps its secrets too, and takes the new
      // sharing key only from the recovery key.
      await tablet.account.ownIdentity.shows((s) => s.canRenewKey);
      await tablet.reaches(SharingState.needsKey);
      await tablet.sharing.turnOn(recoveryKey: next);
      await agree([phone, mac, tablet]);

      // A new device takes the new one alone.
      final third = await SharingApp.signIn(user);
      await third.account.ownIdentity.reaches(IdentityState.unconfirmed);
      await expectLater(
        third.account.ownIdentity.confirmWithKey(old),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      await third.account.ownIdentity.confirmWithKey(next);
      await third.account.ownIdentity.shows((s) => s.canRenewKey);
      await agree([phone, mac, third]);
    },
  );

  test('another app with the plain SDK goes on with the new one', () async {
    final (user, phone, old) = await _phone(hasForeign: false);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    await setup.finish(next, approve: byPassword);
    final other = await otherDevice(user);
    addTearDown(other.dispose);
    await eventually(
      'the recovery key',
      () async => other.encryption!.ssss.defaultKeyId,
    );
    final handle = await openRecovery(other, next);
    await handle.maybeCacheAll();
    await other.encryption!.crossSigning.selfSign(openSsss: handle);
    expect(await other.encryption!.crossSigning.isCached(), isTrue);
    expect(await other.encryption!.keyManager.isCached(), isTrue);
    await expectLater(openRecovery(other, old), throwsA(anything));
    // And the other way: it makes one, and this app says what it needs.
    final theirs = await changeRecoveryKey(other, next);
    await phone.shows((s) => !s.isRecoverable);
    await phone.account.ownIdentity.shows((s) => s.canRenewKey);
    await phone.sharing.turnOn(recoveryKey: theirs);
    await phone.shows((s) => s.isRecoverable);
  });

  /// Everything that is written on the way, in this order.
  const steps = [
    'm.secret_storage.key.',
    _foreign,
    EventTypes.MegolmBackup,
    EventTypes.CrossSigningUserSigning,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningMasterKey,
    EventTypes.SecretStorageDefaultKey,
    _foreign,
    EventTypes.MegolmBackup,
    EventTypes.CrossSigningUserSigning,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningMasterKey,
  ];

  test('the order of what is written', () async {
    final (_, phone, old) = await _phone();
    phone.line.passed.clear();
    final setup = await phone.account.ownIdentity.renewKey(old);
    await setup.finish(setup.recoveryKey, approve: byPassword);
    final written = [
      for (final request in phone.line.passed)
        if (_isWrite(request)) request.path.split('/account_data/').last,
    ];
    expect(written.length, greaterThanOrEqualTo(steps.length));
    for (final (i, step) in steps.indexed) {
      expect(written[i], startsWith(step));
    }
  });

  // The master key is what makes the new one count.
  const lastAdded = 5;

  /// The program ends at one step, before or after the server has it, and
  /// starts again with what was on the disk at that moment.
  Future<void> kill(int step, {required bool isAfter}) async {
    final where = '${isAfter ? 'after' : 'before'} $step ${steps[step]}';
    final (user, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final before = await opens(server, old, types: [..._secrets, _foreign]);
    var written = -1;
    Storage? left;
    bool isStep(Passing request) {
      if (left != null || !_isWrite(request)) return false;
      if (++written < step) return false;
      left = phone.storage.snapshot();
      return true;
    }

    isAfter ? phone.line.cutsAfter = isStep : phone.line.cutsBefore = isStep;
    IdentitySetup? setup;
    String? next;
    await expectLater(
      () async {
        setup = await phone.account.ownIdentity.renewKey(old);
        next = setup!.recoveryKey;
        await setup!.finish(next!, approve: byPassword);
      }(),
      throwsA(isA<AccountException>()),
      reason: where,
    );
    expect(left, isNotNull, reason: where);
    expect(written, step, reason: where);

    // At this very moment, before anything is repaired: one of the two that the
    // user has on paper opens all of it.
    Future<bool> opensAll(String? key) async =>
        key != null &&
        !(await opens(
          server,
          key,
          types: [..._secrets, _foreign],
        )).containsValue(null);
    final worksNow = (await opensAll(old), await opensAll(next));
    expect(worksNow.$1 || worksNow.$2, isTrue, reason: '$where $worksNow');

    await phone.kill(left);
    final identity = phone.account.ownIdentity;
    await identity.shows(
      (s) => s.canRenewKey && s.shownKey != ShownKey.undecided,
    );
    final isNew = step > lastAdded || step == lastAdded && isAfter;
    expect(
      identity.status.shownKey,
      next == null
          ? ShownKey.none
          : isNew
          ? ShownKey.replaced
          : ShownKey.worthless,
      reason: where,
    );
    final (valid, other) = isNew ? (next!, old) : (old, next);
    expect(
      await opens(server, valid, types: [..._secrets, _foreign]),
      before,
      reason: where,
    );
    if (other != null) {
      expect(
        await opens(server, other, types: [..._secrets, _foreign]),
        _nothing,
        reason: where,
      );
    }
    final ssss = phone.client.encryption!.ssss;
    expect(await _inUse(server), ssss.defaultKeyId, reason: where);
    expect(phone.client.recoveryKeyIds, [ssss.defaultKeyId], reason: where);

    // The sharing key could not be made anew without the recovery key.
    await phone.reaches(SharingState.active);
    await phone.shows((s) => s.isRecoverable == !isNew);
    if (isNew) await phone.sharing.turnOn(recoveryKey: valid);
    await phone.shows((s) => s.isRecoverable);
    await identity.forgetShownKey();
    expect(identity.status.shownKey, ShownKey.none, reason: where);

    // A new device gets everything with it, and it can be done again.
    final mac = await nextDevice(user, valid);
    await mac.account.ownIdentity.shows((s) => s.canRenewKey);
    await agree([phone, mac], reason: where);
    final again = await identity.renewKey(valid);
    final last = again.recoveryKey;
    await again.finish(last, approve: byPassword);
    expect(
      await opens(server, last, types: [..._secrets, _foreign]),
      before,
      reason: where,
    );
  }

  for (var i = 0; i < steps.length; i++) {
    for (final isAfter in [false, true]) {
      test(
        'ended ${isAfter ? 'after' : 'before'} step $i, ${steps[i]}',
        () => kill(i, isAfter: isAfter),
      );
    }
  }

  // The last secret but one, and in the middle of taking the old one out.
  for (final last in [4, 9]) {
    test('without a connection it goes on with the same key, $last', () async {
      final (_, phone, old) = await _phone();
      final server = RawUser.of(phone.client);
      final setup = await phone.account.ownIdentity.renewKey(old);
      final next = setup.recoveryKey;
      var writes = 0;
      phone.line.cutsBefore = (request) =>
          _isWrite(request) && ++writes == last;
      await expectLater(
        setup.finish(next, approve: byPassword),
        failsWith(AccountFailure.unreachable),
      );
      expect(setup.isOver, isFalse);
      expect(setup.recoveryKey, next);
      expect(await opens(server, last == 4 ? old : next), _all);
      expect(phone.account.ownIdentity.status.shownKey, ShownKey.none);
      phone.line
        ..cutsBefore = ((_) => false)
        ..isCut = false;
      await setup.finish(next, approve: byPassword);
      expect(await opens(server, next, types: [..._secrets, _foreign]), _all);
      expect(
        await opens(server, old, types: [..._secrets, _foreign]),
        _nothing,
      );
      expect(phone.account.ownIdentity.status.shownKey, ShownKey.replaced);
    });
  }

  test('given up in the middle, the old one stays and the new one opens '
      'nothing', () async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    var writes = 0;
    phone.line.cutsBefore = (request) => _isWrite(request) && ++writes == 4;
    await expectLater(
      setup.finish(next, approve: byPassword),
      failsWith(AccountFailure.unreachable),
    );
    expect(
      (await opens(server, next)).values.nonNulls,
      isNotEmpty,
      reason: 'control',
    );
    phone.line
      ..cutsBefore = ((_) => false)
      ..isCut = false;
    setup.cancel();
    expect(setup.isOver, isTrue);
    await phone.account.ownIdentity.shows(
      (s) => s.shownKey == ShownKey.worthless && s.canRenewKey,
    );
    expect(await opens(server, next), _nothing);
    expect(await opens(server, old), _all);
  });

  test('the app can be locked while it is not finished', () async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    var writes = 0;
    phone.line.cutsBefore = (request) => _isWrite(request) && ++writes == 4;
    await expectLater(
      setup.finish(next, approve: byPassword),
      failsWith(AccountFailure.unreachable),
    );
    phone.line
      ..cutsBefore = ((_) => false)
      ..isCut = false;
    await phone.close().timeout(const Duration(seconds: 20));
    expect(setup.isOver, isTrue);
    expect(() => setup.recoveryKey, throwsA(isA<AccountException>()));
    await phone.open();
    await phone.account.ownIdentity.shows(
      (s) => s.shownKey == ShownKey.worthless && s.canRenewKey,
    );
    expect(await opens(server, old, types: [..._secrets, _foreign]), _all);
    expect(await opens(server, next, types: [..._secrets, _foreign]), _nothing);
  });

  test('a server that refuses one step leaves the old one', () async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    const master = EventTypes.CrossSigningMasterKey;
    phone.line.answer = (request) =>
        _isWrite(request) && request.path.endsWith(master)
        ? (403, {'errcode': 'M_FORBIDDEN'})
        : null;
    await expectLater(
      setup.finish(next, approve: byPassword),
      failsWith(AccountFailure.refused),
    );
    expect(setup.isOver, isTrue);
    await phone.account.ownIdentity.shows(
      (s) => s.canRenewKey && s.shownKey == ShownKey.worthless,
    );
    expect(await opens(server, old), _all);
    expect(await opens(server, next), _nothing);
  });

  test('a server that loses an entry takes nothing else along', () async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final self = (await server.entry(EventTypes.CrossSigningSelfSigning))!;
    final inUse = await _inUse(server);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    // Right after the new key became the one in use, the server shows an old
    // state, as after its own backup was brought back.
    var isLost = false;
    phone.line.holds = (request) {
      if (isLost ||
          !_isWrite(request) ||
          !request.path.endsWith(EventTypes.SecretStorageDefaultKey)) {
        return null;
      }
      isLost = true;
      return server.setEntry(EventTypes.CrossSigningSelfSigning, self);
    };
    await expectLater(
      setup.finish(next, approve: byPassword),
      throwsA(isA<AccountException>()),
    );
    expect(isLost, isTrue);
    expect(await opens(server, old, types: [..._secrets, _foreign]), _all);
    await phone.account.ownIdentity.shows(
      (s) => s.shownKey == ShownKey.worthless && s.canRenewKey,
    );
    expect(await opens(server, next), _nothing);
    // Other apps ask for the key that the account names.
    expect(await _inUse(server), inUse);
  });

  test('a key that another app has made meanwhile is left alone', () async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    // While this device stores the last secret.
    var isTold = false;
    phone.line.holds = (request) {
      if (isTold ||
          !_isWrite(request) ||
          !request.path.endsWith(EventTypes.CrossSigningMasterKey)) {
        return null;
      }
      isTold = true;
      return server.setEntry(EventTypes.SecretStorageDefaultKey, {
        'key': 'theirs',
      });
    };
    await expectLater(
      setup.finish(next, approve: byPassword),
      failsWith(AccountFailure.identityExists),
    );
    expect(isTold, isTrue);
    expect(await _inUse(server), 'theirs');
    expect(await opens(server, old, types: [..._secrets, _foreign]), _all);
    expect(await opens(server, next, types: [..._secrets, _foreign]), _nothing);
  });

  test('a sync that is late does not keep the old sharing key', () async {
    final (_, phone, old) = await _phone(hasForeign: false);
    final before = phone.note.key!;
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    // The state in which both keys still open everything.
    final both = <Map<String, Object?>>[];
    var isLate = false;
    int? shownLate;
    phone.line
      ..holds = (request) {
        if (!request.path.endsWith(types.key) || isLate || both.length < 3) {
          return null;
        }
        // Everything is moved, and the new sharing key is about to be made.
        isLate = true;
        final told = phone.client.onSync.stream.firstWhere(
          (sync) => (sync.accountData?.length ?? 0) >= both.length,
        );
        return Future(() async {
          await RawUser.of(phone.client)
              .setEntry('org.example.anything', {'now': 1});
          await told;
          shownLate = phone.client.recoveryKeyIds.length;
        });
      }
      ..change = (request, json) {
        final answer = json! as Map<String, Object?>;
        if (request.method == 'GET' &&
            request.path.contains('/account_data/m.cross_signing.') &&
            (answer['encrypted'] as Map?)?.length == 2) {
          final type = request.path.split('/').last;
          both
            ..removeWhere((event) => event['type'] == type)
            ..add({'type': type, 'content': answer});
        }
        if (isLate && request.path.endsWith('/sync')) {
          final data = answer['account_data'] as Map<String, Object?>?;
          answer['account_data'] = {
            'events': [...?data?['events'] as List?, ...both],
          };
        }
        return answer;
      };
    await setup.finish(next, approve: byPassword);
    expect(isLate, isTrue);
    expect(shownLate, 2, reason: 'control: this is what the late sync says');
    expect(phone.note.key!.bytes, isNot(before.bytes));
    expect(
      await opens(RawUser.of(phone.client), next, types: [types.key]),
      _all,
    );
  });

  test('sharing that is off here stays off, and is not broken', () async {
    final (user, phone, old) = await _phone();
    final mac = await nextDevice(user, old);
    await agree([phone, mac]);
    await phone.sharing.turnOff(everywhere: false);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    await setup.finish(next, approve: byPassword);
    await phone.reaches(SharingState.off);
    // The other device says what is missing, and makes the new sharing key.
    await mac.shows((s) => s.state == SharingState.active && !s.isRecoverable);
    await mac.sharing.turnOn(recoveryKey: next);
    await mac.shows((s) => s.state == SharingState.active && s.isRecoverable);
    await phone.reaches(SharingState.off);
  });

  test('two devices that do it at once leave one key that opens all', () async {
    final (user, phone, old) = await _phone();
    final mac = await nextDevice(user, old);
    final server = RawUser.of(phone.client);
    final all = [..._secrets, _foreign];
    final before = await opens(server, old, types: all);
    final setups = [
      for (final device in [phone, mac])
        await device.account.ownIdentity.renewKey(old),
    ];
    final keys = [for (final setup in setups) setup.recoveryKey];
    final results = await Future.wait([
      for (final (i, setup) in setups.indexed)
        () async {
          // One can overwrite what the other has just stored. That looks like a
          // bad connection, and is tried again.
          for (var tries = 0; tries < 3 && !setup.isOver; tries++) {
            try {
              await setup.finish(keys[i], approve: byPassword);
              return 'done';
            } on AccountException catch (e) {
              if (setup.isOver) return e.failure.name;
            }
          }
          return 'open';
        }(),
    ]);
    expect(results, unorderedEquals(['done', 'identityExists']));

    for (final device in [phone, mac]) {
      await device.account.ownIdentity.shows(
        (s) => s.canRenewKey && s.shownKey != ShownKey.undecided,
      );
    }
    final working = [
      for (final key in [old, ...keys])
        if (!(await opens(server, key, types: all)).containsValue(null)) key,
    ];
    expect(working, hasLength(1), reason: '$results');
    expect(await opens(server, working.single, types: all), before);
    for (final (i, device) in [phone, mac].indexed) {
      expect(
        device.account.ownIdentity.status.shownKey,
        keys[i] == working.single ? ShownKey.replaced : ShownKey.worthless,
      );
    }
  });

  test('a secret of another app with every kind of letter moves too', () async {
    final (_, phone, old) = await _phone(hasForeign: false);
    final handle = await openRecovery(phone.client, old);
    // Its shortcut for this would wait for ever for text that is not ASCII.
    await phone.client.encryption!.ssss.store(
      _foreign,
      specialText,
      handle.keyId,
      handle.privateKey!,
    );
    final server = RawUser.of(phone.client);
    final before = await opens(server, old, types: [_foreign]);
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    await setup.finish(next, approve: byPassword);
    expect(before, _all);
    expect(await opens(server, next, types: [_foreign]), before);
  });

  test('a passphrase that another app has set can be replaced', () async {
    final (user, phone, old) = await _phone(hasForeign: false);
    final other = await otherDevice(user);
    addTearDown(other.dispose);
    const phrase = 'four odd words, ünd one';
    final theirs = await changeRecoveryKey(other, old, passphrase: phrase);
    final server = RawUser.of(phone.client);
    final before = await opens(server, theirs);
    final identity = phone.account.ownIdentity;
    final ssss = phone.client.encryption!.ssss;
    await eventually('their key', () async {
      final ids = phone.client.recoveryKeyIds;
      return ids.length == 1 && ssss.getKey(ids.single)?.passphrase != null
          ? true
          : null;
    });
    await identity.shows((s) => s.canRenewKey);
    final setup = await identity.renewKey(phrase);
    final next = setup.recoveryKey;
    await setup.finish(next, approve: byPassword);
    expect(await opens(server, next), before);
    expect(await opens(server, theirs), _nothing);
  });

  test(
    'a key that opens only a part is refused before a new one is shown',
    () async {
      final (user, phone, old) = await _phone(hasForeign: false);
      final other = await otherDevice(user);
      addTearDown(other.dispose);
      final theirs = await changeRecoveryKey(other, old, keepsOld: true);
      final server = RawUser.of(phone.client);
      final backup = (await server.entry(EventTypes.MegolmBackup))!;
      final inUse = await _inUse(server);
      await server.setEntry(EventTypes.MegolmBackup, {
        'encrypted': {inUse! as String: (backup['encrypted']! as Map)[inUse]},
      });
      final ssss = phone.client.encryption!.ssss;
      await eventually(
        'the entry of the backup',
        () async =>
            ssss.keyIdsFromType(EventTypes.MegolmBackup)?.singleOrNull == inUse
            ? true
            : null,
      );
      final identity = phone.account.ownIdentity;
      await identity.shows((s) => s.canRenewKey);
      phone.line.passed.clear();
      await expectLater(
        identity.renewKey(old),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      expect(phone.line.passed.where(_isWrite), isEmpty);
      final setup = await identity.renewKey(theirs);
      final next = setup.recoveryKey;
      await setup.finish(next, approve: byPassword);
      expect(await opens(server, next), _all);
    },
  );

  /// Ends the program in the middle of taking the old key out: it does not open
  /// the backup any more, but the identity. Also returns what the server had of
  /// one secret at the beginning.
  Future<
    ({
      SharingApp phone,
      RawUser server,
      Storage left,
      String old,
      String next,
      Map<String, Object?> self,
      Map<String, Object?> foreign,
    })
  >
  endLate() async {
    final (_, phone, old) = await _phone();
    final server = RawUser.of(phone.client);
    final self = (await server.entry(EventTypes.CrossSigningSelfSigning))!;
    final foreign = (await server.entry(_foreign))!;
    final setup = await phone.account.ownIdentity.renewKey(old);
    final next = setup.recoveryKey;
    Storage? left;
    var writes = 0;
    phone.line.cutsBefore = (request) {
      if (left != null || !_isWrite(request) || ++writes < 9) return false;
      left = phone.storage.snapshot();
      return true;
    };
    await expectLater(
      setup.finish(next, approve: byPassword),
      failsWith(AccountFailure.unreachable),
    );
    expect((await opens(server, old))[EventTypes.MegolmBackup], isNull);
    expect(await opens(server, next), _all);
    return (
      phone: phone,
      server: server,
      left: left!,
      old: old,
      next: next,
      self: self,
      foreign: foreign,
    );
  }

  for (final isDeleted in [true, false]) {
    final what = isDeleted ? 'deletes' : 'stores for the old key again';
    test('what another app $what meanwhile does not count against the new '
        'key', () async {
      final (:phone, :server, :left, :old, :next, :foreign, self: _) =
          await endLate();
      await server.setEntry(_foreign, isDeleted ? {} : foreign);
      await phone.kill(left);
      await phone.account.ownIdentity.shows(
        (s) =>
            s.canRenewKey &&
            const [ShownKey.replaced, ShownKey.worthless].contains(s.shownKey),
      );
      expect(phone.account.ownIdentity.status.shownKey, ShownKey.replaced);
      expect(await opens(server, next), _all);
      expect(await opens(server, old), _nothing);
    });
  }

  test(
    'while neither opens everything, nobody is told to throw one away',
    () async {
      final (:phone, :server, :left, old: _, :next, foreign: _, :self) =
          await endLate();
      const type = EventTypes.CrossSigningSelfSigning;
      final right = (await server.entry(type))!;
      await server.setEntry(type, self);
      await phone.kill(left);
      final identity = phone.account.ownIdentity;
      await identity.shows((s) => s.state == IdentityState.confirmed);
      await identity.refresh();
      expect(identity.status.shownKey, ShownKey.undecided);
      // It is known why, so not every sync tries again.
      final note = phone.client.trust.own(OwnNote.renewal);
      await expectLater(
        RecoveryRenewal.settle(phone.client, RenewalNote.fromJson(note)!),
        failsWith(AccountFailure.identityMismatch),
      );
      // Once the server has it again, it goes on by itself.
      await server.setEntry(type, right);
      await identity.shows((s) => s.shownKey == ShownKey.replaced);
      expect(await opens(server, next), _all);
    },
  );

  test(
    'begun again after it was interrupted late, the first one is finished',
    () async {
      final (_, phone, old) = await _phone();
      final server = RawUser.of(phone.client);
      final identity = phone.account.ownIdentity;
      final setup = await identity.renewKey(old);
      final next = setup.recoveryKey;
      var writes = 0;
      phone.line.cutsBefore = (request) => _isWrite(request) && ++writes == 9;
      await expectLater(
        setup.finish(next, approve: byPassword),
        failsWith(AccountFailure.unreachable),
      );
      phone.line
        ..cutsBefore = ((_) => false)
        ..isCut = false;
      await expectLater(
        identity.renewKey(old),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      expect(setup.isOver, isTrue);
      await identity.shows((s) => s.shownKey == ShownKey.replaced);
      expect(await opens(server, next, types: [..._secrets, _foreign]), _all);
      expect(await opens(server, old), _nothing);
    },
  );

  test(
    'a new key of another app in the middle leaves ours opening nothing',
    () async {
      final (user, phone, old) = await _phone(hasForeign: false);
      final server = RawUser.of(phone.client);
      final other = await otherDevice(user);
      addTearDown(other.dispose);
      final setup = await phone.account.ownIdentity.renewKey(old);
      final next = setup.recoveryKey;
      String? theirs;
      phone.line.holds = (request) {
        if (theirs != null ||
            !_isWrite(request) ||
            !request.path.endsWith(EventTypes.MegolmBackup)) {
          return null;
        }
        theirs = '';
        return () async {
          theirs = await changeRecoveryKey(other, old);
        }();
      };
      await expectLater(
        setup.finish(next, approve: byPassword),
        throwsA(isA<AccountException>()),
      );
      // It can look like a bad connection first.
      if (!setup.isOver) {
        await expectLater(
          setup.finish(next, approve: byPassword),
          failsWith(AccountFailure.identityExists),
        );
      }
      await phone.account.ownIdentity.shows(
        (s) => s.shownKey == ShownKey.worthless,
      );
      expect(await opens(server, theirs!), _all);
      expect(await opens(server, next), _nothing);
    },
  );

  test('only where the device is confirmed and the backup is open', () async {
    final (user, phone, old) = await firstDevice();
    final fresh = await SharingApp.signIn(user);
    await fresh.account.ownIdentity.reaches(IdentityState.unconfirmed);
    await expectLater(
      fresh.account.ownIdentity.renewKey(old),
      failsWith(AccountFailure.wrongState),
    );
    // Without the entry of the backup's key, one more key would open less.
    final server = RawUser.of(phone.client);
    await server.setEntry(EventTypes.MegolmBackup, {
      'encrypted': <String, Object?>{},
    });
    await phone.account.ownIdentity.shows((s) => !s.canRenewKey);
    await expectLater(
      phone.account.ownIdentity.renewKey(old),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('nothing but the way to the new key is allowed', () async {
    final (_, phone, old) = await _phone(hasForeign: false);
    final client = phone.client;
    final user = client.userID!;
    const master = EventTypes.CrossSigningMasterKey;
    Future<void> put(
      String type,
      Map<String, Object?> content, {
      String? id,
      bool isAgreed = true,
    }) {
      final permit = IdentityPermit.recovery(recoveryKey: id)
        ..isAgreed = isAgreed;
      return permit.run(() => client.setAccountData(user, type, content));
    }

    final refused = failsWith(AccountFailure.wrongState);
    final content = client.accountData[master]!.content;
    final entries = content['encrypted']! as Map<String, Object?>;
    final sealed = entries.values.single;
    final oldId = entries.keys.single;
    Map<String, Object?> with_(Map<String, Object?> encrypted) => {
      ...content,
      'encrypted': encrypted,
    };
    // In place of the old one, or without it.
    await expectLater(put(master, with_({'new': sealed}), id: 'new'), refused);
    await expectLater(put(master, with_({}), id: 'new'), refused);
    await expectLater(put(master, with_({}), id: oldId), refused);
    await expectLater(put(master, const {}, id: 'new'), refused);
    // Another one beside it, a changed one, or one that is not sealed.
    await expectLater(
      put(master, with_({...entries, 'x': sealed}), id: 'new'),
      refused,
    );
    await expectLater(
      put(master, with_({oldId: 'changed', 'new': sealed}), id: 'new'),
      refused,
    );
    await expectLater(
      put(master, with_({...entries, 'new': 'plain'}), id: 'new'),
      refused,
    );
    await expectLater(
      put(master, {
        ...with_({...entries, 'new': sealed}),
        'more': 1,
      }, id: 'new'),
      refused,
    );
    // Beside the old one, but not in everything: the old one has to stay.
    Future<void> store(Map<String, Object?> content) async {
      await put(master, content, id: 'new');
      client.accountData[master] = BasicEvent(type: master, content: content);
    }

    await store(with_({...entries, 'new': sealed}));
    await expectLater(put(master, with_({'new': sealed}), id: 'new'), refused);
    await store(content);
    // Not agreed, or without a key that it is for.
    await expectLater(put(master, with_({...entries, 'new': sealed})), refused);
    await expectLater(
      put(
        master,
        with_({...entries, 'new': sealed}),
        id: 'new',
        isAgreed: false,
      ),
      refused,
    );
    // In use before it opens everything.
    await expectLater(
      put(EventTypes.SecretStorageDefaultKey, {'key': 'new'}, id: 'new'),
      refused,
    );
    // The description of the old one, and a second new one.
    await expectLater(
      put(EventTypes.secretStorageKey(oldId), {'name': 'x'}),
      refused,
    );
    await expectLater(
      put(EventTypes.secretStorageKey('second'), {'name': 'x'}, id: 'new'),
      refused,
    );
    // Neither another identity nor another backup.
    final permit = IdentityPermit.recovery()..isAgreed = true;
    await expectLater(permit.run(client.uploadCrossSigningKeys), refused);
    await expectLater(
      permit.run(
        () => client.postRoomKeysVersion(
          BackupAlgorithm.mMegolmBackupV1Curve25519AesSha2,
          const {},
        ),
      ),
      refused,
    );
    expect(await opens(RawUser.of(client), old), _all);
  });

  test('a note that is damaged or empty settles nothing', () {
    expect(RenewalNote.fromJson(null), isNull);
    expect(RenewalNote.fromJson('{'), isNull);
    expect(RenewalNote.fromJson('{"id": 1}'), isNull);
    const note = RenewalNote(id: 'b', old: 'a', inUse: 'c', types: ['x']);
    final read = RenewalNote.fromJson(note.toJson())!;
    expect(
      (read.id, read.old, read.inUse, read.state),
      ('b', 'a', 'c', RenewalState.open),
    );
    expect(read.types, ['x']);
    for (final isDone in [true, false]) {
      final ended = RenewalNote.fromJson(note.ended(isDone: isDone).toJson())!;
      expect(ended.state == RenewalState.done, isDone);
    }
  });
}
