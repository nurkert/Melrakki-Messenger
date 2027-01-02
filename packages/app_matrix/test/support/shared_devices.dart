// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/bridged_chats.dart' show LoadProfiles;
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/matrix_sharing.dart';
import 'package:app_matrix/src/shared_key.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'homeserver.dart';
import 'meddler.dart';
import 'storage.dart';

const types = SharedTypes.standard;

/// Everything that text can bring: umlauts, quotes, a sign outside of the first
/// plane, one that is put together, and one that JSON writes in its own way.
const specialText =
    'Grüße aus Köln – „später“ 🦊 e\u0301 👩‍👩‍👧 \\ " \n\u2028';

/// One of the user's own devices: our app with its files, a line to the server
/// that a test can meddle with, and a clock for sharing that runs faster.
final class SharingApp {
  SharingApp._(this.storage, this.speed, this.now, this.loadProfiles);

  /// A new device of [user].
  static Future<SharingApp> signIn(
    String user, {
    int speed = 20,
    DateTime Function() now = DateTime.now,
    bool isPlain = false,
    SharedTypes? Function(Uri server) sharedTypes = SharedTypes.forServer,
    String? server,
    LoadProfiles? loadProfiles,
  }) async {
    final app = SharingApp._(
      await Storage.temporary(isPlain: isPlain),
      speed,
      now,
      loadProfiles,
    );
    addTearDown(app.storage.delete);
    await app.open(sharedTypes: sharedTypes);
    await app.account.signInAs(user, server: server);
    await app.account.reaches(AccountState.online);
    return app;
  }

  Storage storage;
  final int speed;
  DateTime Function() now;

  /// Null where nothing about bridges is known.
  final LoadProfiles? loadProfiles;
  late MatrixAccount account;
  var line = Meddler();

  Future<void> open({
    SharedTypes? Function(Uri server) sharedTypes = SharedTypes.forServer,
  }) async {
    final opened = account = await storage.openAccount(
      httpClient: line,
      now: now,
      sharedTypes: sharedTypes,
      sharingClock: SharingClock(speed: speed),
      loadProfiles: loadProfiles,
    );
    addTearDown(opened.close);
  }

  Future<void> close() => account.close();

  /// As if the program was killed now and started again. [left] is what was on
  /// the disk at an earlier moment.
  Future<void> kill([Storage? left]) async {
    final next = left ?? storage.snapshot();
    addTearDown(next.delete);
    // What the old one still does reaches nobody.
    line.isCut = true;
    unawaited(account.close());
    storage = next;
    line = Meddler();
    await open();
  }

  MatrixClient get client => account.sdkClient! as MatrixClient;
  StateSharing get sharing => account.sharing!;
  SharingNote get note =>
      SharingNote.fromJson(client.trust.own(OwnNote.sharing));

  Future<SharingStatus> shows(
    bool Function(SharingStatus status) matches,
  ) => until(
    sharing.statuses,
    () => sharing.status,
    matches,
    describe: (s) =>
        '${s.state.name}, full ${s.full}, newer ${s.newer}, '
        'unreadable ${s.unreadable}, recoverable ${s.isRecoverable}, '
        'recovery keys ${client.recoveryKeyIds}, '
        'entry ${client.accountData.keys.where((t) => t.contains('secret_storage'))}',
  );
  Future<SharingStatus> reaches(SharingState state) =>
      shows((s) => s.state == state);

  /// Null sends or deletes it. The user turns away at once unless they [stay].
  void write(String chat, String? text, {bool stays = false}) {
    account.saveDraft(chat, text == null ? null : Draft(text)).ignore();
    if (!stays) sharing.hurry();
  }

  Map<String, String> get texts => {
    for (final MapEntry(:key, :value) in account.drafts.entries)
      key: value.text,
  };

  /// Everything that is shared, by its kind.
  Map<String, Object?> get all => {
    for (final kind in SharedKind.values) kind.name: sharing.valuesOf(kind),
  };

  /// How often it has written under names of ours.
  int get writes => line.writes('/account_data/${types.prefix}.').length;

  /// What the server has of [kind], opened with the key of this device. Null if
  /// it is for another one or damaged.
  Future<SharedState?> onServer(SharedKind kind) async {
    final entry = await RawUser.of(client).entry(types.of(kind));
    try {
      return await note.key?.open(types.of(kind), entry);
    } catch (_) {
      return null; // damaged
    }
  }
}

extension Entries on RawUser {
  /// The ID of a key can have a slash in it.
  String _address(String type) =>
      '/_matrix/client/v3/user/${Uri.encodeComponent(id)}/account_data/${Uri.encodeComponent(type)}';

  /// What the server has under the name [type], null if nothing.
  Future<Entry?> entry(String type) async {
    final response = await request('GET', _address(type));
    return response.statusCode == 404
        ? null
        : jsonDecode(response.body) as Entry;
  }

  /// Exchanges it behind the back of all devices.
  Future<void> setEntry(String type, Entry content) async {
    final response = await request('PUT', _address(type), content);
    if (response.statusCode != 200) throw StateError(response.body);
  }
}

/// Waits until all [devices] and the server have the same, and then that
/// nobody writes any more.
Future<void> agree(List<SharingApp> devices, {String? reason}) async {
  String of(Object? value) => jsonEncode(_sorted(value));
  String seen = '';
  try {
    await eventually('the same everywhere', () async {
      final states = {
        for (final device in devices)
          of({for (final (key, value) in _filled(device.all)) key: value}),
        of({
          for (final kind in SharedKind.values)
            if (await devices.first.onServer(kind) case final state?) ...{
              if (_alive(state) case final alive when alive.isNotEmpty)
                kind.name: alive,
            } else
              kind.name: 'not to be opened',
        }),
      };
      seen = states.join('\n');
      return states.length == 1 ? true : null;
    });
  } on StateError {
    fail('${reason ?? ''} never the same:\n$seen');
  }
}

Map<String, Object?> _alive(SharedState state) => {
  for (final record in state.records.values) record.key: ?record.value,
};

Iterable<(String, Object?)> _filled(Map<String, Object?> all) => [
  for (final MapEntry(:key, :value) in all.entries)
    if (value case final Map<Object?, Object?> map when map.isNotEmpty)
      (key, value),
];

Object? _sorted(Object? value) => switch (value) {
  final Map<Object?, Object?> map => {
    for (final key in map.keys.cast<String>().toList()..sort())
      key: _sorted(map[key]),
  },
  _ => value,
};

/// Two devices of the user are compared, both say that it is the same, and on
/// [full] that the other one is theirs.
Future<void> compareOwn(SharingApp next, SharingApp full) async {
  await next.account.ownIdentity.shows(
    (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
  );
  final asked = full.account.ownIdentity.requests.first;
  final started = await next.account.ownIdentity.compareDevice(
    full.client.deviceID,
  );
  final request = await asked;
  await request.accept();
  await started.reaches(ComparisonState.comparing);
  await request.reaches(ComparisonState.comparing);
  await started.answer(isSame: true);
  await request.answer(isSame: true);
  await request.reaches(ComparisonState.confirmed);
  await request.setOwner(isMine: true);
  await next.account.ownIdentity.shows((s) => s.isComplete);
}

/// The first device of a new account, with an identity. Returns the recovery
/// key too.
Future<(String user, SharingApp device, String recoveryKey)> firstDevice({
  int speed = 20,
  DateTime Function() now = DateTime.now,
  bool isPlain = false,
  String? server,
  LoadProfiles? loadProfiles,
}) async {
  final user = await register('alice');
  final device = await SharingApp.signIn(
    user,
    server: server,
    speed: speed,
    now: now,
    isPlain: isPlain,
    loadProfiles: loadProfiles,
  );
  final recoveryKey = await device.account.createIdentity();
  await device.reaches(SharingState.active);
  return (user, device, recoveryKey);
}

/// Another device of [user], confirmed with the recovery key.
Future<SharingApp> nextDevice(
  String user,
  String recoveryKey, {
  int speed = 20,
  DateTime Function() now = DateTime.now,
  bool isPlain = false,
  String? server,
  LoadProfiles? loadProfiles,
}) async {
  final device = await SharingApp.signIn(
    user,
    server: server,
    speed: speed,
    now: now,
    isPlain: isPlain,
    loadProfiles: loadProfiles,
  );
  await device.account.ownIdentity.reaches(IdentityState.unconfirmed);
  await device.account.ownIdentity.confirmWithKey(recoveryKey);
  await device.reaches(SharingState.active);
  return device;
}

/// Makes a new recovery key as Element does it: its own secrets are stored for
/// the new one and no longer for the old one, unless it [keepsOld], and nothing
/// else is touched.
Future<String> changeRecoveryKey(
  Client client,
  String recoveryKey, {
  bool keepsOld = false,
  String? passphrase,
}) async {
  final ssss = client.encryption!.ssss;
  await eventually(
    'the recovery key',
    () async => ssss.defaultKeyId == null ? null : true,
  );
  final old = ssss.open();
  await old.unlock(recoveryKey: recoveryKey, postUnlock: false);
  final next = await ssss.createKey(passphrase);
  for (final type in [
    EventTypes.CrossSigningMasterKey,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningUserSigning,
    EventTypes.MegolmBackup,
  ]) {
    await ssss.store(
      type,
      await old.getStored(type),
      next.keyId,
      next.privateKey!,
      add: keepsOld,
    );
  }
  await ssss.setDefaultKeyId(next.keyId);
  return next.recoveryKey!;
}

/// The recovery key [given] of the account of [client], opened.
Future<OpenSSSS> openRecovery(Client client, String given) async {
  final handle = client.encryption!.ssss.open();
  await handle.unlock(recoveryKey: given, postUnlock: false);
  return handle;
}
