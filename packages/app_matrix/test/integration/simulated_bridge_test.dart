// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/test_accounts.dart';

const _bot = '@examplebot:matrix.test';
const _example = ServiceId('example');
const _whatsapp = ServiceId('whatsapp');

/// Finding the bot of a real bridge, started by tool/with_simulated_bridge.sh.
void main() {
  if (Platform.environment['SIMULATED_BRIDGE'] == null) {
    test('simulated bridge', () {}, skip: 'SIMULATED_BRIDGE is not set');
    return;
  }

  final accounts = TestAccounts();
  late Meddler line;

  Future<(MatrixAccount, BridgeSearch, BridgeRegistry)> open(
    String prefix, {
    bool isAdded = false,
  }) async {
    line = Meddler();
    final account = await accounts.signIn(await register(prefix), line: line);
    // The keys of the device are on their way.
    await eventually(
      'the own keys',
      () async => line.writes('/keys/upload').isEmpty ? null : true,
    );
    line.passed.clear();
    final book = simulatedBook(isAdded: isAdded);
    final registry = await BridgeRegistry.open(
      account.bridges,
      account.bridges,
      book,
    );
    return (account, BridgeSearch(account.bridges, book, registry), registry);
  }

  /// What was sent that is not a question.
  Set<String> written() => {
    for (final request in line.passed)
      if (request.method != 'GET' &&
          request.path != '/keys/query' &&
          request.path != '/keys/upload' &&
          !request.path.endsWith('/filter'))
        '${request.method} ${request.path}',
  };

  test('is found by its usual name before anybody has written to it', () async {
    final (account, search, registry) = await open('finder');
    final found = await search.find().last;
    final one = found.of(_example).single;
    expect(one.bot, _bot);
    expect(one.evidence, {Evidence.reservedName, Evidence.usualName});
    expect(one.warnings, isEmpty);
    expect(one.isUsual, isTrue);
    expect(one.displayName!.value, isNotEmpty);
    expect(one.identity, isNotNull, reason: 'the bridge signs its device');
    expect((one.use!.chats, one.use!.isAtLeast), (0, false));
    expect(found.unanswered, isEmpty);

    expect(written(), isEmpty);
    final server = RawUser.of(account.sdkClient!);
    expect(
      (await server.call('GET', '/joined_rooms'))['joined_rooms'],
      isEmpty,
    );
    expect(registry.bridges, isEmpty);

    // Nor does the choice itself: the first contact comes after it.
    final bridge = await registry.confirm(one);
    await registry.review();
    expect(registry.holds(bridge), isTrue);
    expect(written(), isEmpty);
    expect(
      (await server.call('GET', '/joined_rooms'))['joined_rooms'],
      isEmpty,
    );
  });

  test('stays visible as described by an added profile', () async {
    final (_, search, _) = await open('added', isAdded: true);
    final one = (await search.find().last).of(_example).single;
    expect(one.isAdded, isTrue);
    expect(one.isUsual, isFalse);
    expect(one.use, isNull);
  });

  test('an ordinary account in the place of a bot is seen as one', () async {
    // Strangers can register here, and nobody has installed this bridge.
    final name = await _take('whatsappbot');
    await _take('examplebot-1');
    final (_, search, registry) = await open('careful');
    final found = await search.find().last;
    final one = found.of(_whatsapp).single;
    expect(one.bot, '@$name:matrix.test');
    expect(one.warnings, {CandidateWarning.ordinaryAccount});
    expect(one.isStrong, isFalse);
    expect(one.use, isNull);
    await expectLater(registry.confirm(one), throwsA(isA<NotConfirmed>()));
    expect(found.of(_example).single.bot, _bot, reason: 'no look-alike');
    // A name that nobody has can still be a bot tomorrow. It is not one now.
    expect(found.of(const ServiceId('signal')), isEmpty);
    expect(written(), isEmpty);
  });

  test('a member names the bot in a mark and gains nothing', () async {
    final (account, search, registry) = await open('target');
    final id = account.identity!.userId;
    final mallory = await RawUser.signUp('mallory');
    final room = await mallory.createRoom(invite: [id], name: 'Example');
    await eventually(
      'the invitation',
      () async =>
          account.directory.entries.invitations.any((i) => i.chatId == room)
          ? true
          : null,
    );
    expect(await account.bridges.markedRooms(), isEmpty);
    await account.directory.accept(room);
    for (final (bot, protocol, key) in [
      (_bot, 'example', 'a'),
      (_bot, 'signal', 'b'),
      (mallory.id, 'whatsapp', 'c'),
    ]) {
      await mallory.call(
        'PUT',
        '/rooms/${Uri.encodeComponent(room)}/state/m.bridge/$key',
        {
          'bridgebot': bot,
          'protocol': {'id': protocol, 'displayname': 'Example'},
        },
      );
    }
    await eventually(
      'the marks',
      () async => (await account.bridges.markedRooms())
          .where((one) => one.marks.length == 3)
          .firstOrNull,
    );
    line.passed.clear();
    final found = await search.find().last;
    final real = found.of(_example).single;
    expect(real.evidence, isNot(contains(Evidence.markedRoom)));
    expect(real.warnings, isEmpty);
    expect(real.use!.chats, 0);
    final self = found.of(_whatsapp).firstWhere((one) => one.bot == mallory.id);
    expect(self.evidence, {Evidence.markedRoom, Evidence.existingChat});
    expect(self.warnings, contains(CandidateWarning.ordinaryAccount));
    expect(self.use, isNull);

    final bridge = await registry.confirm(real);
    await registry.review();
    expect(registry.holds(bridge), isTrue, reason: 'nobody else can stop it');
    for (final marked in await account.bridges.markedRooms()) {
      expect(marked.marks.map(registry.madeBy), everyElement(isNull));
    }
    expect(written(), isEmpty);
  });
}

/// Registers exactly [name], unless another run has done so on this server.
Future<String> _take(String name) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(
      Uri.parse('$homeserver/_matrix/client/v3/register'),
    );
    request.write(
      '{"username":"$name","password":"$testPassword",'
      '"inhibit_login":true,"auth":{"type":"m.login.dummy"}}',
    );
    final response = await request.close();
    await response.drain<void>();
    expect(response.statusCode, anyOf(200, 400));
  } finally {
    client.close();
  }
  return name;
}
