// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bridge_book.dart';
import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _inner = '!inner:example.test';
const _plain = '!plain:example.test';
const _group = '!group:example.test';
const _lid = '@whatsapp_lid-91827364551234:example.test';
const _phone = '@whatsapp_4915550100900:example.test';
const _number = '+4915550100200';

/// The telephone number that a bridge names for somebody whose ID is none. When
/// it is asked is tested in `app_bridges`.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  late _Way way;
  String? kept;

  final profiles = appBook();
  setUpAll(loadLibrary);

  Future<MatrixAccount> open() => storage.openAccount(
    httpClient: server,
    loadProfiles: () async => profiles,
    openBridgeApi: (bridge) async {
      way.opened++;
      return way..bridge = bridge;
    },
  );

  setUp(() async {
    // Its files show what somebody with the key could find.
    storage = await Storage.temporary(isPlain: true);
    server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    way = _Way();
    kept = null;
    account = await open();
    server.push({
      'rooms': {
        'join': {
          _inner: world.room(_inner, others: [bot, _lid], name: null),
          _plain: world.room(_plain, others: [bot, _phone], name: null),
          _group: world.room(
            _group,
            others: [bot, _lid, _phone, ben],
            marks: [markBy(bot, type: 'group')],
          ),
        },
      },
    });
    await account.signInTo(server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  void begin() => account.numbers!
    ..use(kept, keep: (text) => kept = text)
    ..ask();

  test('the chat has it, and nobody else learns of it', () async {
    await account.confirm();
    await account.looks(_inner, (chat) => chat.isDirect);
    expect(account.chat(_inner)!.number, isNull);
    expect(way.opened, 0);

    begin();
    await account.looks(_inner, (chat) => chat.number == _number);
    expect(way.opened, 1);
    expect(account.chat(_plain)!.number, '+4915550100900');
    expect(account.chat(_group)!.number, isNull);
    // Only those whom nothing else gives a number.
    expect(kept, contains(_lid));
    expect(kept, isNot(contains('0100900')));

    // Neither the server nor the files of the account.
    for (final call in server.calls) {
      expect(
        Uri.decodeComponent('${call.url} ${jsonEncode(call.body)}'),
        isNot(contains('15550100200')),
      );
    }
    for (final file in storage.directory.listSync().whereType<File>()) {
      expect(
        latin1.decode(file.readAsBytesSync()),
        isNot(contains('15550100200')),
        reason: file.path,
      );
    }
  });

  test('what was kept is there at once, and goes with the end', () async {
    await account.confirm();
    begin();
    await account.looks(_inner, (chat) => chat.number == _number);
    await account.close();
    expect(kept, isNotNull, reason: 'the lock deletes nothing');

    account = await open();
    expect(account.chat(_inner)!.number, isNull);
    account.numbers!.use(kept, keep: (text) => kept = text);
    expect(account.chat(_inner)!.number, _number, reason: 'without waiting');
    account.numbers!.forget();
    expect(account.chat(_inner)!.number, isNull);
  });

  test('it goes with the bridge', () async {
    final bridge = await account.confirm();
    begin();
    await account.looks(_inner, (chat) => chat.number == _number);
    await (await account.bridgeRegistry()).remove(bridge.id);
    await account.looks(_inner, (chat) => chat.number == null);
    expect(kept, isNull);
  });

  for (final (what, end) in [
    ('the lock', () => account.close()),
    ('a sign-out', () => account.signOut()),
  ]) {
    test('after $what nobody is asked', () async {
      await account.confirm();
      await account.looks(_inner, (chat) => chat.isDirect);
      begin();
      await end();
      // Longer than it waits for more chats.
      const time = Duration(seconds: 4);
      await staysSo(() => way.opened, 0, time: time);
    });
  }

  test('a device at work has no such thing', () async {
    await account.close();
    final work = await Storage.temporary();
    addTearDown(work.delete);
    account = await work.openAccount(
      profile: const WorkplaceProfile(KeptDays.one),
      httpClient: server,
      loadProfiles: () async => profiles,
    );
    expect(account.numbers, isNull);
  });
}

/// The API of a bridge with one contact.
final class _Way implements BridgeConnector, PeopleSearch {
  @override
  late ConfirmedBridge bridge;
  var opened = 0;

  @override
  SecretTrail get secretTrail => SecretTrail.none;
  @override
  Set<String> get actions => const {BridgeAbility.contacts};
  @override
  PeopleSearch get people => this;
  @override
  Stream<BridgeStatus> get status => Stream.value(
    BridgeStatus(
      isReachable: true,
      logins: [
        BridgeLogin(
          id: const LoginId('1'),
          name: BridgeText('Anna'),
          state: LoginState.connected,
        ),
      ],
      asOf: DateTime(2026),
    ),
  );
  @override
  Future<List<BridgePerson>> contacts(LoginId login) async => [
    for (final (user, number) in [(_lid, _number), (_phone, '+4915550100300')])
      BridgePerson(
        id: user,
        name: BridgeText('Lena'),
        user: user,
        numbers: [number],
      ),
  ];
  @override
  Future<void> close() async {}
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
