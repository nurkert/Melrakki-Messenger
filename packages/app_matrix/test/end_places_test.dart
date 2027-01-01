// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/end_places.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/pinning.dart';
import 'support/storage.dart';

String room(String name) => '!$name:example.test';

/// The chats that the user keeps at the end of the list.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  /// What the server was told, and what it has now.
  final told = <String>[];
  final tags = <String, Map<String, Object?>>{};
  var refuses = false;

  setUpAll(loadLibrary);
  setUp(() async {
    told.clear();
    tags.clear();
    refuses = false;
    server = FakeServer();
    server.overrides['/user/'] = (call) {
      if (!call.path.contains('/tags/')) return null;
      final [..., chat, _, tag] = call.url.pathSegments;
      final name = chat.substring(1, chat.indexOf(':'));
      if (refuses) return (403, {'errcode': 'M_FORBIDDEN', 'error': 'no'});
      told.add('${call.method} $name $tag');
      final now = tags[name] ??= {};
      call.method == 'PUT' ? now[tag] = call.body : now.remove(tag);
      return (200, <String, Object?>{});
    };
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<void> eventually(bool Function() test) => until<void>(
    Stream<void>.periodic(const Duration(milliseconds: 5)),
    () {},
    (_) => test(),
  );

  /// What the server tells of the tags of a chat, as after a change anywhere.
  void tell(String name, Map<String, Object?> tags) =>
      server.pushOther('join', room(name), {
        'account_data': {
          'events': [
            {
              'type': 'm.tag',
              'content': {'tags': tags},
            },
          ],
        },
      });

  Future<void> signIn(List<String> names) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    for (final name in names) {
      server.pushOther('join', room(name), {
        'state': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            member(userId, name: 'Alice'),
            event('m.room.name', {'name': name}, stateKey: ''),
          ],
        },
        'timeline': {
          'events': [text('hello from $name')],
        },
      });
    }
    await eventually(() => account!.chats.length == names.length);
  }

  List<String> at(KeptPlace place) {
    final kept =
        [
          for (final chat in account!.chats)
            if (chat.kept == place) chat,
        ]..sort(
          (a, b) =>
              compareKept((a.orderAt(place)!, a.id), (b.orderAt(place)!, b.id)),
        );
    return [for (final chat in kept) chat.name!];
  }

  test('each number has an order of its own in Matrix, and comes back', () {
    final most = KeptPlace.end.most;
    final random = math.Random(5);
    for (final number in [
      for (final edge in [-most, 0, most]) ...[
        for (var i = -3; i <= 3; i++) (edge + i).clamp(-most, most),
      ],
      for (var i = 0; i < 5000; i++)
        ((random.nextDouble() * 2 - 1) * most).round(),
    ]) {
      final share = EndPlaces.shareOf(number);
      expect(share, inInclusiveRange(0, 1));
      expect(EndPlaces.numberOf(share), number);
    }
    expect(EndPlaces.numberOf(double.infinity), most);
    expect(EndPlaces.numberOf(-7), -most);
  });

  test('has a tag of ours with the order, and no other mark', () async {
    await signIn(['a', 'b', 'c']);
    tell('a', {'m.lowpriority': <String, Object?>{}});
    await eventually(() => account!.chats.any((chat) => chat.isQuiet));
    await account!.putAtEnd(room('a'), after: null);
    await account!.putAtEnd(room('b'), after: room('a'));
    await account!.putAtEnd(room('c'), after: null);
    expect(at(KeptPlace.end), ['c', 'a', 'b']);
    expect(EndPlaces.tag, 'u.${PermanentIds.matrixTypePrefix}.end');
    expect(told, [
      for (final name in ['a', 'b', 'c']) 'PUT $name ${EndPlaces.tag}',
    ]);
    final orders = [
      for (final name in ['c', 'a', 'b'])
        (tags[name]![EndPlaces.tag]! as Map)['order'] as double,
    ];
    expect(orders, [...orders]..sort());
    expect(orders, everyElement(inInclusiveRange(0, 1)));
    // Held at the end wins over quiet, whose mark stays where it is.
    final quiet = account!.chats.firstWhere((chat) => chat.name == 'a');
    expect((quiet.isQuiet, quiet.isFolded), (true, false));

    told.clear();
    await account!.putAtEnd(room('b'), after: room('c'));
    expect(at(KeptPlace.end), ['c', 'b', 'a']);
    expect(told, ['PUT b ${EndPlaces.tag}'], reason: 'moving one tells one');
    await account!.letGo(room('a'));
    expect(told.last, 'DELETE a ${EndPlaces.tag}');
    expect(at(KeptPlace.end), ['c', 'b']);
    expect(
      account!.chats.firstWhere((chat) => chat.name == 'a').isFolded,
      isTrue,
      reason: 'it is a quiet one again',
    );
  });

  test('shows at once, and the last wish is what stays', () async {
    await signIn(['a', 'b']);
    final first = account!.putAtEnd(room('a'), after: null);
    expect(at(KeptPlace.end), ['a'], reason: 'before the server knows');
    final second = account!.putAtEnd(room('b'), after: room('a'));
    final third = account!.putAtEnd(room('a'), after: room('b'));
    final last = account!.letGo(room('b'));
    await [first, second, third, last].wait;
    expect(at(KeptPlace.end), ['a']);
    expect(tags['a'], contains(EndPlaces.tag));
    expect(tags['b'] ?? const {}, isNot(contains(EndPlaces.tag)));
  });

  test('an answer from before moves nothing, a later one counts', () async {
    await signIn(['a', 'b']);
    await account!.putAtEnd(room('a'), after: null);
    final seen = <List<String>>[];
    final listening = account!.chatUpdates.listen(
      (_) => seen.add(at(KeptPlace.end)),
    );
    addTearDown(listening.cancel);
    Future<void> quiet(bool isQuiet) => eventually(
      () =>
          account!.chats.firstWhere((chat) => chat.name == 'b').isQuiet ==
          isQuiet,
    );
    // It was on its way when the place was set.
    tell('a', const {});
    tell('b', {'m.lowpriority': <String, Object?>{}});
    await quiet(true);
    expect(seen, isNotEmpty);
    expect(seen, everyElement(['a']));
    // Now the server tells the place itself. Whatever comes then is new.
    tell('a', {EndPlaces.tag: tags['a']![EndPlaces.tag]});
    tell('b', const {});
    await quiet(false);
    expect(seen, everyElement(['a']));
    tell('a', const {});
    await eventually(() => at(KeptPlace.end).isEmpty);
  });

  test('if the server refuses, all is as it was', () async {
    await signIn(['a', 'b']);
    await account!.pin(room('a'), after: null);
    await account!.pin(room('b'), after: room('a'));
    refuses = true;
    final going = account!.putAtEnd(room('a'), after: null);
    final failing = expectLater(going, throwsA(isA<AccountException>()));
    await failing;
    expect(at(KeptPlace.end), isEmpty);
    expect(at(KeptPlace.top), ['a', 'b']);
  });

  test('top and end exclude each other', () async {
    await signIn(['a', 'b']);
    await account!.pin(room('a'), after: null);
    await account!.putAtEnd(room('a'), after: null);
    expect(at(KeptPlace.top), isEmpty);
    expect(at(KeptPlace.end), ['a']);
    await account!.pin(room('a'), after: null);
    expect(at(KeptPlace.end), isEmpty);
    expect(at(KeptPlace.top), ['a']);
    await eventually(() => told.last == 'DELETE a ${EndPlaces.tag}');
    await account!.letGo(room('a'));
    expect(at(KeptPlace.top), isEmpty);
    expect(at(KeptPlace.end), isEmpty);
  });

  test(
    'another device orders them, and the top counts if both are set',
    () async {
      await signIn(['a', 'b', 'c', 'd', 'e']);
      tell('a', {
        EndPlaces.tag: {'order': 0.7},
      });
      tell('b', {
        EndPlaces.tag: {'order': 0.2},
      });
      tell('c', {EndPlaces.tag: <String, Object?>{}});
      tell('d', {
        EndPlaces.tag: {'order': 'first'},
      });
      await eventually(() => at(KeptPlace.end).length == 4);
      expect(at(KeptPlace.end), ['b', 'a', 'c', 'd']);
      // And each can be moved everywhere.
      await account!.putAtEnd(room('e'), after: room('c'));
      expect(at(KeptPlace.end), ['b', 'a', 'c', 'e', 'd']);
      await account!.pin(room('b'), after: null);
      tell('b', {
        EndPlaces.tag: {'order': 0.3},
      });
      await eventually(
        () => account!.chats.firstWhere((c) => c.name == 'b').endOrder != null,
      );
      expect(at(KeptPlace.top), ['b']);
      expect(at(KeptPlace.end), isNot(contains('b')));
      await account!.letGo(room('b'));
      expect(account!.chats.firstWhere((c) => c.name == 'b').kept, isNull);

      await account!.close();
      server.isOnline = false;
      account = await storage.openAccount(httpClient: server);
      expect(at(KeptPlace.end), contains('a'), reason: 'after a start');
    },
  );

  test('only chats the user is in', () async {
    await signIn(['a']);
    await expectLater(
      account!.putAtEnd(room('unknown'), after: null),
      failsWith(AccountFailure.refused),
    );
    expect(told, isEmpty);
  });
}
