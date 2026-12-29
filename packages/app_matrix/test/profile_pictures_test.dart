// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/whose_picture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/pictures.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';
const face = 'mxc://other.test/bobface';
const door = 'mxc://other.test/roomdoor';

/// Which picture belongs to whom, and how it comes here and goes again.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? opened;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await opened?.close();
    opened = null;
    storage.delete();
  });

  Future<MatrixAccount> open({
    DeviceProfile profile = const PersonalProfile(),
    Set<String>? chosen,
    List<Duration> pauses = const [Duration(milliseconds: 20)],
    PreparePicture? prepare,
    DateTime Function() now = DateTime.now,
    Duration Function()? uptime,
  }) async => opened = await storage.openAccount(
    httpClient: server,
    profile: profile,
    chosenChats: chosen,
    picturePauses: pauses,
    preparePicture: prepare,
    now: now,
    uptime: uptime,
  );

  Map<String, Object?> person(String id, String name, [Object? picture]) {
    final result = member(id, name: name);
    if (picture != null) {
      (result['content']! as Map<String, Object?>)['avatar_url'] = picture;
    }
    return result;
  }

  Map<String, Object?> state(String type, Map<String, Object?> content) =>
      event(type, content, stateKey: '');

  Map<String, Object?> room({
    Object? ofBob,
    Object? ofRoom,
    bool isDirect = true,
    List<Map<String, Object?>> more = const [],
    List<Map<String, Object?>> timeline = const [],
  }) => {
    'summary': {
      'm.joined_member_count': isDirect ? 2 : 3,
      'm.invited_member_count': 0,
      'm.heroes': [bob, if (!isDirect) carol],
    },
    'state': {
      'events': [
        state('m.room.create', {}),
        person(userId, 'Alice', 'mxc://example.test/alice'),
        person(bob, 'Bob', ofBob),
        if (!isDirect) person(carol, 'Carol'),
        if (ofRoom != null) state('m.room.avatar', {'url': ofRoom}),
        ...more,
      ],
    },
    'timeline': {
      'events': [text('hello'), ...timeline],
      'limited': false,
      'prev_batch': 'before',
    },
  };

  Map<String, Object?> sync(
    Map<String, Object?> rooms, {
    Set<String> direct = const {},
  }) => {
    'rooms': {'join': rooms},
    'account_data': {
      'events': [
        {
          'type': 'm.direct',
          'content': {
            bob: [...direct],
          },
        },
      ],
    },
  };

  Future<Chat> single(
    MatrixAccount account, [
    bool Function(Chat)? test,
  ]) async => (await until<List<Chat>>(
    account.chatUpdates,
    () => account.chats,
    (all) => all.length == 1 && (test?.call(all.single) ?? true),
  )).single;

  Iterable<Call> asked(String id) =>
      server.calls.where((c) => '${c.url}'.contains(id.split('/').last));

  /// Waits until [now] matches.
  Future<void> when<T>(T Function() now, bool Function(T value) matches) =>
      until<T>(
        Stream.periodic(const Duration(milliseconds: 5), (_) => now()),
        now,
        matches,
      );

  final png = base64Decode(pictureWithPlace);

  void serve(String id, Object body, {int status = 200}) {
    final path = id.substring('mxc:/'.length);
    server.overrides['/media/thumbnail$path'] = (_) => (status, body);
  }

  group('which one', () {
    Future<Chat> withRoom(
      Map<String, Object?> room, {
      bool direct = true,
    }) async {
      final account = await open();
      server.push(sync({roomId: room}, direct: {if (direct) roomId}));
      await account.signInTo(server);
      return single(account);
    }

    test('of a chat with one person that of the person', () async {
      final chat = await withRoom(room(ofBob: face, ofRoom: door));
      expect(chat.isDirect, isTrue);
      expect(chat.people, ['Bob']);
      expect(chat.pictureId, face);
      // Known, and nothing was loaded yet.
      expect(asked(face), isEmpty);
    });

    test('whatever the two are called', () async {
      const first = 'mxc://other.test/a';
      const last = 'mxc://other.test/z';
      final chat = await withRoom(room(ofBob: last, ofRoom: first));
      expect(chat.pictureId, last);
    });

    test('some bridges give it to the room and not to the person', () async {
      expect((await withRoom(room(ofRoom: door))).pictureId, door);
    });

    test('and some to the person and not to the room', () async {
      expect((await withRoom(room(ofBob: face))).pictureId, face);
    });

    test('of a group that of the room, and nobody else', () async {
      final chat = await withRoom(
        room(ofBob: face, ofRoom: door, isDirect: false),
        direct: false,
      );
      expect(chat.pictureId, door);
    });

    test('a group without one has none', () async {
      final chat = await withRoom(
        room(ofBob: face, isDirect: false),
        direct: false,
      );
      expect(chat.pictureId, isNull);
    });

    test('an address that is none counts as none', () async {
      for (final odd in [
        'https://evil.test/x.png',
        'mxc://../logout',
        'mxc://evil.test/a/b',
        'data:image/svg+xml,<svg/>',
        'mxc://evil.test/x?y',
        5,
        <String>[],
      ]) {
        final chat = await withRoom(room(ofBob: odd, ofRoom: odd));
        expect(chat.pictureId, isNull, reason: '$odd');
        await opened!.close();
        opened = null;
        storage.delete();
        storage = await Storage.temporary();
        server = FakeServer();
      }
    });

    test('a person whom the server has not named is asked for once', () async {
      final silent = room(ofBob: face, ofRoom: door);
      (silent['state']! as Map<String, Object?>)['events'] = [
        for (final e
            in (silent['state']! as Map<String, Object?>)['events']!
                as List<Map<String, Object?>>)
          if (e['state_key'] != bob) e,
      ];
      final path = '/rooms/${Uri.encodeComponent(roomId)}/state/m.room.member/';
      server.overrides[path] = (_) => (
        200,
        {'membership': 'join', 'displayname': 'Bob', 'avatar_url': face},
      );
      await withRoom(silent);
      final account = opened!;
      final chat = await single(account, (chat) => chat.pictureId == face);
      expect(chat.people, ['Bob']);
      server.pushRoom(timeline: [text('more', sender: bob)]);
      await single(account, (chat) => chat.lastMessage?.senderId == bob);
      expect(server.called(path), hasLength(1));
    });

    test('names and pictures are there at once after a restart', () async {
      await withRoom(room(ofBob: face));
      await opened!.close();
      server.isOnline = false;
      final account = await open();
      final chat = account.chats.single;
      expect(chat.people, ['Bob']);
      expect(chat.pictureId, face);
      expect(account.pictures.me?.pictureId, 'mxc://example.test/alice');
      expect(account.pictures.me?.name, 'Alice');
    });

    test('whoever wrote last in a group has a name after a restart', () async {
      // A server names nobody in a room that has a name.
      final group = room(
        isDirect: false,
        more: [
          state('m.room.name', {'name': 'Harz'}),
        ],
        timeline: [text('hi', sender: carol)],
      );
      (group['summary']! as Map<String, Object?>).remove('m.heroes');
      await withRoom(group, direct: false);
      await opened!.close();
      server.isOnline = false;
      final account = await open();
      expect(account.chats.single.lastMessage?.senderName, 'Carol');
    });

    test('follows whoever changes or removes it after a restart', () async {
      await withRoom(room(ofBob: face));
      await opened!.close();
      final account = await open();
      await account.reaches(AccountState.online);
      const next = 'mxc://other.test/next';
      for (final id in [next, face, next, null]) {
        server.push(
          sync(
            {
              roomId: {
                'timeline': {
                  'events': [person(bob, 'Bob', id)],
                },
              },
            },
            direct: {roomId},
          ),
        );
        await single(account, (chat) => chat.pictureId == id);
      }
    });

    test('follows whoever changes or removes it', () async {
      await withRoom(room(ofBob: face));
      final account = opened!;
      final timeline = await account.openTimeline(roomId);
      final theirs = text('hi', sender: bob);
      server.pushRoom(timeline: [theirs]);
      Future<void> shows(String? id) async {
        await single(account, (chat) => chat.pictureId == id);
        await timeline.shows(
          (s) => s.messages.any(
            (m) => m.id == theirs['event_id'] && m.senderPictureId == id,
          ),
        );
      }

      await shows(face);
      const next = 'mxc://other.test/next';
      server.pushRoom(timeline: [person(bob, 'Bob', next)]);
      await shows(next);
      server.pushRoom(timeline: [person(bob, 'Bob')]);
      await shows(null);
    });

    test('an ignored person shows nothing any more', () async {
      await withRoom(
        room(
          ofBob: face,
          ofRoom: door,
          timeline: [text('hi', sender: bob)],
        ),
      );
      final account = opened!;
      server.pushAccountDataOfAll('m.ignored_user_list', {
        'ignored_users': {bob: <String, Object?>{}},
      });
      await single(account, (chat) => chat.pictureId == null);
      final client = account.sdkClient! as MatrixClient;
      final sdkRoom = client.getRoomById(const RoomId(roomId))!;
      expect(client.pictureIn(sdkRoom, bob), isNull);
      expect(client.pictureOfKnown(bob), isNull);
      expect(client.pictureOfFound(bob, face), isNull);
      final settings = await account.openSettings(roomId);
      expect(
        settings.state.members
            .singleWhere((m) => m.person.id == bob)
            .person
            .pictureId,
        isNull,
      );
      server.pushAccountDataOfAll('m.ignored_user_list', {
        'ignored_users': <String, Object?>{},
      });
      await single(account, (chat) => chat.pictureId == face);
    });

    test('somebody who asks to be let in shows none', () async {
      final asking = event(
        'm.room.member',
        {'membership': 'knock', 'displayname': 'Eve', 'avatar_url': face},
        sender: '@eve:x.test',
        stateKey: '@eve:x.test',
      );
      await withRoom(room(ofBob: face, more: [asking]));
      final settings = await opened!.openSettings(roomId);
      final members = {
        for (final m in settings.state.members) m.person.id: m.person.pictureId,
      };
      expect(members['@eve:x.test'], isNull);
      expect(members, contains('@eve:x.test'));
      expect(members[bob], face);
    });

    test('a stranger who invites shows none, somebody known theirs', () async {
      await withRoom(room(ofBob: face));
      final account = opened!;
      for (final (id, chat) in [(bob, '!a:x.test'), (carol, '!b:x.test')]) {
        server.pushOther('invite', chat, {
          'invite_state': {
            'events': [
              {
                'type': 'm.room.member',
                'sender': id,
                'state_key': userId,
                'content': {'membership': 'invite'},
              },
              {
                'type': 'm.room.member',
                'sender': id,
                'state_key': id,
                'content': {
                  'membership': 'join',
                  'displayname': 'Known',
                  'avatar_url': 'mxc://evil.test/seen',
                },
              },
              {
                'type': 'm.room.avatar',
                'sender': id,
                'state_key': '',
                'content': {'url': 'mxc://evil.test/seen'},
              },
            ],
          },
        });
      }
      final entries = await until<Entries>(
        account.directory.entryUpdates,
        () => account.directory.entries,
        (e) => e.invitations.length == 2,
      );
      expect(
        {
          for (final i in entries.invitations)
            i.inviter.id: i.inviter.pictureId,
        },
        {bob: face, carol: null},
      );
      expect(asked('/seen'), isEmpty);
    });
  });

  group('loading', () {
    Future<MatrixAccount> signedIn({
      List<Duration> pauses = const [Duration(milliseconds: 20)],
    }) async {
      final account = await open(pauses: pauses);
      server.push(sync({roomId: room(ofBob: face)}, direct: {roomId}));
      await account.signInTo(server);
      await single(account);
      return account;
    }

    ProfileWish want(
      MatrixAccount account, [
      String id = face,
      ProfileSize size = ProfileSize.small,
    ]) => account.pictures.load(id, size, chatId: roomId);

    Future<void> kept(MatrixAccount account, String id) => when<bool>(
      () => account.pictures.has(id, ProfileSize.small),
      (has) => has,
    );

    test('goes to the own server alone, with the key of the session', () async {
      final account = await signedIn();
      serve(face, png);
      expect(account.pictures.has(face, ProfileSize.small), isFalse);
      expect(await want(account).picture, png);
      final call = asked(face).single;
      expect(call.url.host, server.calls.first.url.host);
      expect(
        call.url.path,
        '/_matrix/client/v1/media/thumbnail/other.test/bobface',
      );
      expect(call.url.queryParameters, {
        'width': '96',
        'height': '96',
        'method': 'crop',
        'animated': 'false',
      });
      expect(call.headers['authorization'], startsWith('Bearer '));
    });

    test('an older server is asked where it has them', () async {
      server.overrides['/_matrix/client/versions'] = (_) => (
        200,
        {
          'versions': ['v1.6'],
        },
      );
      final account = await signedIn();
      server.overrides['/_matrix/media/v3/thumbnail/other.test/bobface'] = (
        _,
      ) => (200, png);
      expect(await want(account).picture, png);
    });

    test('is kept for the next start, and gone after signing out', () async {
      var account = await signedIn();
      serve(face, png);
      await want(account).picture;
      await kept(account, face);
      await account.close();
      server.isOnline = false;
      account = await open();
      expect(account.pictures.has(face, ProfileSize.small), isTrue);
      expect(account.pictures.has(face, ProfileSize.medium), isFalse);
      expect(
        await account.pictures.read(face, ProfileSize.small, chatId: roomId),
        png,
      );
      server.isOnline = true;
      await account.reaches(AccountState.online);
      await account.signOut(loseKeys: true);
      expect(account.pictures.has(face, ProfileSize.small), isFalse);
      expect(account.pictures.me, isNull);
    });

    test('a larger one stands in for a smaller one', () async {
      final account = await signedIn();
      serve(face, png);
      await want(account, face, ProfileSize.medium).picture;
      await kept(account, face);
      expect(
        await account.pictures.read(face, ProfileSize.small, chatId: roomId),
        png,
      );
    });

    test(
      'the same picture is asked for once, however often it is shown',
      () async {
        final account = await signedIn();
        serve(face, png);
        final all = [for (var i = 0; i < 20; i++) want(account)];
        await [for (final wish in all) wish.picture].wait;
        expect(asked(face), hasLength(1));
      },
    );

    test('few at once, the last wish first, and none that is over', () async {
      final account = await signedIn();
      // Whoever asks first what the server can do also waits until that is
      // stored, and the others would overtake it.
      await account.sdkClient!.getVersions();
      final gates = <String, Completer<void>>{};
      final order = <String>[];
      var running = 0;
      var most = 0;
      server.overrides['/media/thumbnail/many.test/'] = (call) async {
        final id = call.path.split('/').last;
        order.add(id);
        most = most < ++running ? running : most;
        await (gates[id] = Completer()).future;
        running--;
        return (200, png);
      };
      String at(int i) => 'mxc://many.test/p$i';
      final wishes = [for (var i = 0; i < 30; i++) want(account, at(i))];
      Future<void> begun(int count) =>
          when<int>(() => order.length, (now) => now == count);
      await begun(4);
      expect(order, ['p29', 'p28', 'p27', 'p26']);
      // All but three are scrolled away, one of them while it was loading.
      for (var i = 0; i < 30; i++) {
        if (i != 3 && i != 9 && i != 29) wishes[i].cancel();
      }
      await begun(6);
      expect(order.skip(4), ['p9', 'p3']);
      for (final gate in gates.values) {
        gate.complete();
      }
      await [
        for (final i in [3, 9, 29]) wishes[i].picture,
      ].wait;
      expect(order, hasLength(6));
      expect(most, lessThanOrEqualTo(6));
    });

    test('is asked for again after a failure, with growing pauses', () async {
      final account = await signedIn(
        pauses: const [
          Duration(milliseconds: 50),
          Duration(milliseconds: 200),
          Duration(hours: 1),
        ],
      );
      final times = <Duration>[];
      final watch = Stopwatch()..start();
      server.overrides['/media/thumbnail/other.test/'] = (_) {
        times.add(watch.elapsed);
        return times.length < 3 ? (502, {'errcode': 'M_UNKNOWN'}) : (200, png);
      };
      server.overrides['/media/download/'] = (_) =>
          (404, {'errcode': 'M_NOT_FOUND'});
      expect(await want(account).picture, png);
      expect(
        times[1] - times[0],
        greaterThan(const Duration(milliseconds: 45)),
      );
      expect(
        times[2] - times[1],
        greaterThan(const Duration(milliseconds: 190)),
      );
    });

    test(
      'whoever scrolls back does not ask before the pause is over',
      () async {
        final account = await signedIn(pauses: const [Duration(hours: 1)]);
        serve(face, {'errcode': 'M_NOT_FOUND'}, status: 404);
        server.overrides['/media/download/'] = (_) =>
            (404, {'errcode': 'M_NOT_FOUND'});
        final first = want(account);
        await when<int>(
          () => asked(face).length,
          // The small one, and then the picture itself.
          (count) => count == 2,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        first.cancel();
        want(account);
        await staysSo(
          () => asked(face),
          hasLength(2),
          time: const Duration(milliseconds: 100),
        );
      },
    );

    test('what could not be reached comes with the connection', () async {
      final account = await signedIn(pauses: const [Duration(hours: 1)]);
      serve(face, png);
      server.goOffline();
      await account.reaches(AccountState.offline);
      final wish = want(account);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.isOnline = true;
      expect(await wish.picture, png);
    });

    test('a server that asks for a pause gets one, for all', () async {
      final account = await signedIn(pauses: const [Duration(hours: 1)]);
      var calls = 0;
      server.overrides['/media/thumbnail/many.test/'] = (_) => ++calls <= 1
          ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 300})
          : (200, png);
      final wish = want(account, 'mxc://many.test/a');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final other = want(account, 'mxc://many.test/b');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(calls, 1);
      await [wish.picture, other.picture].wait;
    });

    test('nothing too large and no other kind of file comes through', () async {
      final account = await signedIn(pauses: const [Duration(hours: 1)]);
      var sent = 0;
      Stream<List<int>> endless() async* {
        yield png;
        while (true) {
          sent += 100000;
          yield Uint8List(100000);
          await Future<void>.delayed(Duration.zero);
        }
      }

      server.overrides['/media/download/'] = (_) =>
          (404, {'errcode': 'M_NOT_FOUND'});
      serve('mxc://odd.test/endless', endless());
      serve('mxc://odd.test/svg', '<svg xmlns="http://www.w3.org/2000/svg"/>');
      serve('mxc://odd.test/page', '<!doctype html>');
      // Also not what comes along with a redirect.
      serve('mxc://odd.test/away', png, status: 302);
      final got = <String>[];
      for (final name in ['endless', 'svg', 'page', 'away']) {
        final id = 'mxc://odd.test/$name';
        unawaited(want(account, id).picture.then((_) => got.add(name)));
      }
      await when<int>(() => sent, (sent) => sent >= 2000000);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(got, isEmpty);
      expect(sent, lessThan(2500000));
      expect(server.calls.where((c) => c.url.host == 'evil.test'), isEmpty);
      for (final name in ['endless', 'svg', 'page', 'away']) {
        expect(
          account.pictures.has('mxc://odd.test/$name', ProfileSize.small),
          isFalse,
        );
      }
    });

    test('the picture itself where the server makes no small one', () async {
      final account = await signedIn();
      serve(face, {'errcode': 'M_UNKNOWN'}, status: 400);
      server.files[face] = png;
      expect(await want(account).picture, png);
    });

    test('one that cannot be decoded goes, and is left alone', () async {
      final account = await signedIn(pauses: const [Duration(hours: 1)]);
      serve(face, png);
      await want(account).picture;
      await kept(account, face);
      await account.pictures.refuse(face);
      expect(account.pictures.has(face, ProfileSize.small), isFalse);
      want(account);
      await staysSo(
        () => asked(face),
        hasLength(1),
        time: const Duration(milliseconds: 50),
      );
    });

    test('goes with the last chat in which it was seen', () async {
      final account = await signedIn();
      serve(face, png);
      await want(account).picture;
      await kept(account, face);
      await account.pictures.read(face, ProfileSize.small, chatId: null);
      server.pushLeave();
      await until<List<Chat>>(
        account.chatUpdates,
        () => account.chats,
        (all) => all.isEmpty,
      );
      // It was also seen in the search for people.
      expect(account.pictures.has(face, ProfileSize.small), isTrue);
    });
  });

  group('the shelf', () {
    Uint8List bytes(int size) => Uint8List(size)..[0] = 1;

    test('has a limit of its own, and what was not seen goes first', () async {
      final db = await storage.open('matrix_files');
      addTearDown(db.close);
      final store = await FileStore.open(db, pictureBudget: 1000);
      final shelf = store.pictures;
      var time = DateTime.utc(2030);
      shelf.now = () => time;
      Future<void> add(String id) {
        time = time.add(const Duration(hours: 2));
        return shelf.add(id, 96, bytes(200), chatId: '!a');
      }

      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        await add(id);
      }
      time = time.add(const Duration(hours: 2));
      await shelf.read('a', 96, chatId: '!a');
      await add('f');
      expect(
        [
          for (final id in ['a', 'b', 'c', 'd', 'e', 'f'])
            if (shelf.has(id, 96)) id,
        ],
        ['a', 'd', 'e', 'f'],
      );
      // One that would take most of it is not kept at all.
      await shelf.add('huge', 96, bytes(300), chatId: '!a');
      expect(shelf.has('huge', 96), isFalse);
      await store.close();
      // The same after the next start.
      final again = await FileStore.open(db, pictureBudget: 1000);
      expect(again.pictures.has('b', 96), isFalse);
      expect(again.pictures.has('f', 96), isTrue);
      await again.close();
    });

    test('chats that go at once take nothing else with them', () async {
      final db = await storage.open('matrix_files');
      addTearDown(db.close);
      final store = await FileStore.open(db, pictureBudget: 10000);
      final shelf = store.pictures;
      const stays = 40;
      for (var i = 0; i < stays; i++) {
        await shelf.add('p$i', 96, bytes(200), chatId: '!stays');
      }
      for (var i = 0; i < 5; i++) {
        await shelf.add('q$i', 96, bytes(10), chatId: '!c$i');
      }
      // The list builds meanwhile, and would show letters for a moment.
      var missing = 0;
      final asking = Timer.periodic(Duration.zero, (_) {
        if (!shelf.has('p1', 96)) missing++;
      });
      await [
        for (var i = 0; i < 5; i++) shelf.removeChat('!c$i'),
        for (var i = 0; i < 5; i++)
          shelf.add('r$i', 96, bytes(10), chatId: '!stays'),
      ].wait;
      asking.cancel();
      expect(missing, 0);
      await shelf.add('new', 96, bytes(10), chatId: '!stays');
      expect([
        for (var i = 0; i < stays; i++)
          if (shelf.has('p$i', 96)) i,
      ], hasLength(stays));
      expect([
        for (var i = 0; i < 5; i++)
          if (shelf.has('q$i', 96)) i,
      ], isEmpty);
      await store.close();
    });

    test('what is here is shown also when the disk is full', () async {
      final db = await storage.open('matrix_files');
      addTearDown(db.close);
      final store = await FileStore.open(db);
      final shelf = store.pictures;
      var time = DateTime.utc(2030);
      shelf.now = () => time;
      await shelf.add('face', 96, bytes(9), chatId: '!a');
      time = time.add(const Duration(days: 1));
      // Nothing can be written.
      await db.execute('PRAGMA query_only = 1');
      for (final chat in ['!a', '!b', '!b']) {
        expect(await shelf.read('face', 96, chatId: chat), bytes(9));
      }
      await expectLater(
        shelf.add('new', 96, bytes(9), chatId: '!a'),
        throwsA(anything),
      );
      expect(shelf.has('new', 96), isFalse);
      await shelf.settled;
      await db.execute('PRAGMA query_only = 0');
      // What could not be noted is noted the next time.
      await shelf.read('face', 96, chatId: '!b');
      await shelf.settled;
      expect(await shelf.removeChat('!a'), isFalse);
      expect(shelf.has('face', 96), isTrue);
      await store.close();
    });

    test('what nobody has looked at for months goes', () async {
      final db = await storage.open('matrix_files');
      addTearDown(db.close);
      final store = await FileStore.open(db);
      final shelf = store.pictures;
      var time = DateTime.utc(2030);
      shelf.now = () => time;
      await shelf.add('old', 96, bytes(9), chatId: '');
      await shelf.add('seen', 96, bytes(9), chatId: '');
      time = time.add(const Duration(days: 60));
      await shelf.read('seen', 96, chatId: '');
      time = time.add(const Duration(days: 60));
      expect(await shelf.dropForgotten(), isTrue);
      expect(shelf.has('old', 96), isFalse);
      expect(shelf.has('seen', 96), isTrue);
      expect(await db.query('profile_picture_chats'), hasLength(1));
      await store.close();
    });

    test(
      'a database from before gets its tables and keeps its files',
      () async {
        final db = await storage.open('matrix_files');
        addTearDown(db.close);
        var store = await FileStore.open(db);
        const key = (chatId: '!a', messageId: 'm', part: AttachmentPart.full);
        await store.add(key, Stream.value([1, 2, 3]));
        await store.close();
        await db.execute('DROP TABLE profile_pictures');
        await db.execute('DROP TABLE profile_picture_chats');
        await db.execute('PRAGMA user_version = 1');
        store = await FileStore.open(db);
        expect((await store.find(key))?.size, 3);
        await store.pictures.add('new', 96, bytes(5), chatId: '!a');
        expect(store.pictures.has('new', 96), isTrue);
        await store.close();
      },
    );
  });

  group('on a workplace device', () {
    test('only of chosen chats, and only for the days', () async {
      final start = DateTime.now();
      var now = start;
      Duration uptime() => now.difference(start);
      const week = WorkplaceProfile(KeptDays.seven);
      var account = await open(
        profile: week,
        chosen: {roomId},
        now: () => now,
        uptime: uptime,
      );
      server.push(sync({roomId: room(ofBob: face, ofRoom: door)}));
      await account.signInTo(server);
      serve(face, png);
      serve(door, png);
      final pictures = account.pictures;
      Future<void> look(String id, String? chatId) async {
        await pictures.load(id, ProfileSize.small, chatId: chatId).picture;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      // Shown, but not kept.
      await look(face, '!other:example.test');
      await look(face, null);
      expect(pictures.has(face, ProfileSize.small), isFalse);
      await look(face, roomId);
      await look(door, roomId);
      // They are put away after they were shown.
      for (final id in [face, door]) {
        await comes('$id', () => pictures.has(id, ProfileSize.small));
      }
      now = now.add(const Duration(days: 4));
      await pictures.read(door, ProfileSize.small, chatId: roomId);
      await account.close();
      now = now.add(const Duration(days: 4));
      account = await open(profile: week, now: () => now, uptime: uptime);
      expect(account.pictures.has(face, ProfileSize.small), isFalse);
      expect(account.pictures.has(door, ProfileSize.small), isTrue);
      await account.reaches(AccountState.online);
      await account.keptChats!.remove(roomId, loseUnsent: true);
      expect(account.pictures.has(door, ProfileSize.small), isFalse);
    });
  });

  group('the own one', () {
    Future<MatrixAccount> signedIn({PreparePicture? prepare}) async {
      final account = await open(prepare: prepare);
      server.overrides['/profile/${Uri.encodeComponent(userId)}'] = (call) => (
        200,
        call.method == 'PUT'
            ? <String, Object?>{}
            : {
                'displayname': 'Alice',
                'avatar_url': 'mxc://example.test/alice',
              },
      );
      server.push(sync({roomId: room()}));
      await account.signInTo(server);
      await single(account);
      return account;
    }

    Map<String, Object?> told() => server.calls
        .lastWhere((c) => c.method == 'PUT' && c.path.contains('/profile/'))
        .body;

    test('is drawn again, sent with progress, and can be put back', () async {
      final drawn = <Uint8List>[];
      final account = await signedIn(
        prepare: (file) async {
          drawn.add(file);
          return Uint8List.fromList([...png, 7]);
        },
      );
      expect(account.pictures.me?.pictureId, 'mxc://example.test/alice');
      final heard = <double>[];
      final updates = <String?>[];
      final listening = account.pictures.meUpdates.listen(
        (me) => updates.add(me?.pictureId),
      );
      addTearDown(listening.cancel);
      await account.pictures.setMine(png, onProgress: heard.add);
      expect(drawn, [png]);
      expect(heard.last, 1);
      expect(server.files.values.single, [...png, 7]);
      final id = server.files.keys.single;
      expect(told(), {'avatar_url': id});
      expect(account.pictures.me?.pictureId, id);
      await account.pictures.putMineBack('mxc://example.test/alice');
      expect(told(), {'avatar_url': 'mxc://example.test/alice'});
      await account.pictures.setMine(null);
      expect(told(), {'avatar_url': ''});
      await pumpEventQueue();
      expect(updates, [id, 'mxc://example.test/alice', null]);
      await expectLater(
        account.pictures.putMineBack('https://evil.test/x'),
        failsBecause(RefusalReason.invalidInput),
      );
    });

    test('nothing leaves that cannot be drawn', () async {
      final account = await signedIn(
        prepare: (_) =>
            throw const AccountException.refused(RefusalReason.invalidInput),
      );
      await expectLater(
        account.pictures.setMine(png),
        failsBecause(RefusalReason.invalidInput),
      );
      expect(server.files, isEmpty);
      expect(server.calls.where((c) => c.method == 'PUT'), isEmpty);
    });

    final profile = '/profile/${Uri.encodeComponent(userId)}';

    for (final tells in [true, false]) {
      test('changed with another app it changes here, whether the server '
          'tells the profile: $tells', () async {
        final account = await signedIn();
        const next = 'mxc://example.test/elsewhere';
        server.overrides[profile] = (_) => tells
            ? (200, {'displayname': 'Alice', 'avatar_url': next})
            : (403, {'errcode': 'M_FORBIDDEN'});
        server.pushRoom(timeline: [person(userId, 'Alice', next)]);
        await until<Person?>(
          account.pictures.meUpdates,
          () => account.pictures.me,
          (me) => me?.pictureId == next,
        );
      });
    }

    test(
      'what chats say late or differently does not bring back an old one',
      () async {
        final account = await signedIn();
        Object? now;
        server.overrides[profile] = (call) {
          if (call.method == 'PUT') {
            now = call.body['avatar_url'];
            return (200, <String, Object?>{});
          }
          return (200, {'displayname': 'Alice', 'avatar_url': now});
        };
        final (first, second) = (
          'mxc://example.test/b',
          'mxc://example.test/c',
        );
        final seen = <String?>[];
        final listening = account.pictures.meUpdates.listen(
          (me) => seen.add(me?.pictureId),
        );
        addTearDown(listening.cancel);
        await account.pictures.putMineBack(first);
        await account.pictures.putMineBack(second);
        final before = server.called(profile).length;
        // A server tells its chats one after the other.
        server.pushRoom(timeline: [person(userId, 'Alice', first)]);
        await when<int>(
          () => server.called(profile).length,
          (count) => count > before,
        );
        server.pushRoom(timeline: [person(userId, 'Alice', second)]);
        // Only for this chat.
        final last = person(userId, 'Alice, on call', 'mxc://example.test/d');
        server.pushRoom(timeline: [last]);
        await when<int>(
          () => server.called(profile).length,
          (count) => count > before + 1,
        );
        await pumpEventQueue();
        expect(seen, [first, second]);
        expect(account.pictures.me?.name, 'Alice');
      },
    );
  });
}
