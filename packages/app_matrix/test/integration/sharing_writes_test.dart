// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 15))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/shared_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show BasicEvent;

import '../support/homeserver.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';
import '../support/waiting.dart';

const _a = '!a:example.org';
const _b = '!b:example.org';

/// How often two devices write at once.
final _rounds = int.parse(Platform.environment['SHARING_ROUNDS'] ?? '40');

/// When, how often and how much the devices write, and what becomes of it if
/// they are cut off, full, away or wrong about the time.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test('two devices that write at once end equal, and lose no text', () async {
    // Both clocks go on by three minutes with every round. That of the second
    // device is a minute behind for eight rounds, and then a minute ahead.
    final start = DateTime.now();
    var round = 0;
    var before = Duration.zero;
    DateTime ofPhone() => start.add(Duration(minutes: 3 * round) - before);
    DateTime ofMac() =>
        ofPhone().add(Duration(minutes: (round ~/ 8).isEven ? -1 : 1));
    final (user, phone, recoveryKey) = await firstDevice(
      speed: 200,
      now: ofPhone,
    );
    final mac = await nextDevice(user, recoveryKey, speed: 200, now: ofMac);
    final devices = [phone, mac];
    final counts = <int, int>{};
    final winners = <String, int>{};
    var kept = 0;
    for (; round < _rounds; round++) {
      final chat = '!chat${round ~/ 8 % 10}:example.org';
      final own = '!own${round ~/ 8 % 10}:example.org';
      final [textA, textB] = ['Käthe $round', 'Jörg $round'];
      final kind = round ~/ 2 % 4;
      if (kind == 2 && phone.texts[chat] == null) {
        before = const Duration(minutes: 2);
        phone.write(chat, 'something to send');
        await agree(devices, reason: 'before round $round');
        before = Duration.zero;
      }
      final writes = phone.writes + mac.writes;
      if (round.isEven) {
        // Both have read before either writes.
        var waiting = 2;
        final go = Completer<void>();
        for (final device in devices) {
          device.line.holdsBefore = (request) {
            if (request.method != 'PUT' || !request.path.contains('shared.')) {
              return null;
            }
            device.line.holdsBefore = null;
            if (--waiting == 0) go.complete();
            return go.future;
          };
        }
      }
      switch (kind) {
        case 0: // different drafts
          phone.write(chat, textA);
          mac.write(own, textB);
        case 1: // the same
          phone.write(chat, textA);
          mac.write(chat, textB);
        case 2: // one is sent while the other goes on writing
          phone.write(chat, null);
          mac.write(chat, textB);
        case 3: // several
          for (var i = 0; i < 3; i++) {
            phone.write('!a$i:example.org', '$textA $i');
            mac.write('!b$i:example.org', '$textB $i');
          }
      }
      // A deletion of nothing is not written, so nobody may wait for it.
      await agree(devices, reason: 'round $round');
      for (final device in devices) {
        device.line.holdsBefore = null;
      }
      if (kind == 1 || kind == 2) {
        final isFirst = (round ~/ 8).isEven;
        expect(
          phone.texts[chat],
          isFirst ? (kind == 1 ? textA : null) : textB,
          reason: 'the later clock, round $round',
        );
        winners.update('$kind $isFirst', (n) => n + 1, ifAbsent: () => 1);
        final others = [
          for (final device in devices) device.account.otherDraftOf(chat)?.text,
        ];
        for (final text in [if (kind == 1) textA, textB]) {
          if (text == phone.texts[chat]) continue;
          expect(others, contains(text), reason: 'round $round');
          kept++;
        }
      }
      for (final device in devices) {
        while (device.account.otherDraftOf(chat) != null) {
          await device.account.dropOtherDraft(chat);
        }
      }
      counts.update(
        phone.writes + mac.writes - writes,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
    final writes = phone.writes + mac.writes;
    await staysSo(
      () => phone.writes + mac.writes,
      writes,
      time: const Duration(seconds: 5),
      reason: 'at rest',
    );
    await agree(devices);
    // ignore: avoid_print
    print('$_rounds rounds, writes in a round: $counts, kept: $kept, $winners');
    expect(winners, hasLength(4));
    expect(counts.keys.reduce(max), lessThanOrEqualTo(6));
  });

  test('an hour of ordinary writing in five chats', () async {
    const speed = 120;
    final (user, phone, recoveryKey) = await firstDevice(speed: speed);
    final mac = await nextDevice(user, recoveryKey, speed: speed);
    final before = (phone.writes, mac.writes);
    final random = Random(30);
    var chat = 0;
    var sent = 0;
    final watch = Stopwatch()..start();
    Duration now() => watch.elapsed * speed;
    Future<void> pass(int seconds) =>
        Future<void>.delayed(Duration(seconds: seconds) ~/ speed);
    while (now() < const Duration(hours: 1)) {
      final id = '!chat$chat:example.org';
      var text = phone.texts[id] ?? '';
      for (var words = 3 + random.nextInt(15); words > 0; words--) {
        text += ' später';
        phone.write(id, text, stays: true);
        await pass(1 + random.nextInt(4));
      }
      if (random.nextInt(4) != 0) {
        phone.write(id, null, stays: true);
        sent++;
      }
      await pass(1 + random.nextInt(90)); // reading
      if (random.nextInt(3) == 0) {
        phone.sharing.hurry();
        chat = random.nextInt(5);
      }
    }
    final writes = phone.writes - before.$1;
    // ignore: avoid_print
    print('$writes writes for $sent messages, the other: ${mac.writes}');
    expect(sent, greaterThan(20));
    expect(writes, inInclusiveRange(5, 30));
    expect(mac.writes, before.$2, reason: 'who only reads writes nothing');
    phone.sharing.hurry();
    await agree([phone, mac]);
  });

  test('a day of drafts, also with a full state', () async {
    final lines = [await _Line.open(), await _Line.open()];
    // With 30 writes in an hour a day would take too long.
    final (user, phone, recoveryKey) = await firstDevice(
      speed: 3000,
      server: lines[0].address,
    );
    final mac = await nextDevice(
      user,
      recoveryKey,
      speed: 3000,
      server: lines[1].address,
    );
    const words = 'Schöne Grüße, ich schreibe dir später noch ausführlicher. ';
    final text = (words * 6).substring(0, 300);
    String chat(int i) => '!${'$i'.padLeft(18, 'x')}:example.org';
    Future<void> write(String id, String? text) async {
      phone.write(id, text);
      await eventually(
        'the draft there',
        () async => mac.texts[id] == text ? true : null,
      );
    }

    Future<int> size() async => utf8
        .encode(packShared((await phone.onServer(SharedKind.drafts))!))
        .length;
    Future<void> day(int first) async {
      final start = [for (final line in lines) line.bytes];
      final writes = phone.writes + mac.writes;
      for (var i = first; i < first + 40; i++) {
        await write(chat(i), text.substring(0, 150));
        await write(chat(i), text);
        await write(chat(i), null);
      }
      final used = [
        for (final (i, line) in lines.indexed) line.bytes - start[i],
      ];
      // ignore: avoid_print
      print(
        '${phone.writes + mac.writes - writes} writes, bytes here ${used[0]}, '
        'there ${used[1]}, state ${await size()}',
      );
      expect(used, everyElement(lessThan(5000000)));
    }

    for (var i = 0; i < 10; i++) {
      phone.write(chat(i), text);
    }
    await agree([phone, mac]);
    await day(100);
    // Sent drafts fill it up.
    for (var i = 200; await size() < 12288; i++) {
      await write(chat(i), text);
      await write(chat(i), null);
    }
    await day(300);
    expect(await size(), 12288);
  });

  test(
    'a full entry keeps what is in it, and goes on when there is room',
    () async {
      final (user, phone, recoveryKey) = await firstDevice();
      final mac = await nextDevice(user, recoveryKey);
      String chat(int i) => '!chat$i:example.org';
      final text = 'ä' * 1000;
      for (var i = 0; i < 5; i++) {
        phone.write(chat(i), '$i $text');
      }
      await agree([phone, mac]);
      // The sixth has no room, but a short one has.
      phone.write(chat(5), '5 $text');
      phone.write(chat(6), 'short');
      await phone.shows((s) => s.full.contains(SharedKind.drafts));
      await eventually(
        'the short one',
        () async => mac.texts[chat(6)] == 'short' ? true : null,
      );
      expect(phone.texts, hasLength(7));
      expect(mac.texts, hasLength(6));
      final writes = phone.writes;
      // Typing on in it writes nothing, and one that grows stays as it was.
      phone
        ..write(chat(5), '5 $text!')
        ..write(chat(0), '0 $text$text$text');
      await staysSo(
        () => phone.writes,
        writes,
        time: const Duration(seconds: 2),
      );
      expect(mac.texts[chat(0)], '0 $text');
      // The same after a restart.
      await phone.close();
      await phone.open();
      await phone.shows((s) => s.full.contains(SharedKind.drafts));
      expect(phone.texts[chat(5)], '5 $text!');
      // Once others are sent, on either device, there is room.
      mac
        ..write(chat(1), null)
        ..write(chat(2), null)
        ..write(chat(3), null);
      await phone.shows((s) => s.full.isEmpty);
      await agree([phone, mac]);
      expect(mac.texts[chat(5)], '5 $text!');
      // One that is too long for everything stays alone.
      phone.write(_a, 'x' * 13000);
      phone.write(_b, 'after it');
      await eventually(
        'the one after it',
        () async => mac.texts[_b] == 'after it' ? true : null,
      );
      expect(mac.texts[_a], isNull);
      expect(phone.texts[_a], hasLength(13000));
    },
  );

  test('clocks that are wrong by years', () async {
    const years = Duration(days: 3650);
    final (user, phone, recoveryKey) = await firstDevice(
      now: () => DateTime.now().add(years),
    );
    final mac = await nextDevice(
      user,
      recoveryKey,
      now: () => DateTime.now().subtract(years),
    );
    // Whoever has seen the other's text writes after it, whatever the clock.
    for (final (i, device) in [phone, mac, phone, mac, mac, phone].indexed) {
      device.write(_a, 'text $i');
      await agree([phone, mac]);
      expect(phone.texts, {_a: 'text $i'});
    }
    mac.write(_a, null);
    await agree([phone, mac]);
    expect(phone.texts, isEmpty);
    // A new draft of the slow one is not taken for something from long ago.
    mac.write(_b, 'new');
    await agree([phone, mac]);
    expect(phone.texts, {_b: 'new'});
    expect([phone, mac].map((d) => d.account.otherDraftOf(_a)), [null, null]);
  });

  test('a device that was away for months', () async {
    var days = 0;
    DateTime now() => DateTime.now().add(Duration(days: days));
    final (user, phone, recoveryKey) = await firstDevice(now: now);
    final mac = await nextDevice(user, recoveryKey, now: now);
    for (final chat in ['sent', 'changed', 'left']) {
      phone.write('!$chat:example.org', chat);
    }
    await agree([phone, mac]);
    mac.line.answer = (_) => (502, 'nothing');
    mac.write('!changed:example.org', 'changed on the Mac');
    mac.write('!own:example.org', 'written on the Mac');
    await mac.close();
    phone.write('!sent:example.org', null);
    phone.write('!changed:example.org', null);
    await agree([phone]);
    days = 100;
    phone.write('!later:example.org', 'later');
    await agree([phone]);
    final state = (await phone.onServer(SharedKind.drafts))!;
    expect(state.horizon, greaterThan(0));
    expect(state.records.keys, isNot(contains('!sent:example.org')));
    mac.line.answer = null;
    await mac.open();
    await agree([phone, mac]);
    expect(mac.texts, {
      '!changed:example.org': 'changed on the Mac',
      '!left:example.org': 'left',
      '!later:example.org': 'later',
      '!own:example.org': 'written on the Mac',
    });
  });

  test('a field that is open keeps what is typed there', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    final chat = await phone.account.createChat(const [], name: 'Notes');
    await until(
      mac.account.chatUpdates,
      () => mac.account.chats,
      (chats) => chats.any((c) => c.id == chat),
    );
    phone.write(chat, 'begun on the phone');
    await agree([phone, mac]);
    final field = await mac.account.openTimeline(chat);
    // Nobody has typed here yet: the field follows.
    phone.write(chat, 'begun on the phone, and on');
    await agree([phone, mac]);

    // Also after somebody has typed here, if the other one knew that text.
    mac.write(chat, 'gone on with on the Mac');
    await agree([phone, mac]);
    phone.write(chat, 'and on the phone again');
    await agree([phone, mac]);
    expect(mac.texts[chat], 'and on the phone again');
    expect(mac.account.otherDraftOf(chat), isNull);

    // Both go on, without knowing of each other.
    phone.line.answer = mac.line.answer = (_) => (502, 'nothing');
    mac.write(chat, 'on the Mac', stays: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    phone.write(chat, 'on the phone');
    final shown = <String?>[];
    final news = mac.account.draftChanges.listen(
      (_) => shown.add(mac.account.draftOf(chat)?.text),
    );
    addTearDown(news.cancel);
    phone.line.answer = mac.line.answer = null;
    await eventually(
      'the other version',
      () async => mac.account.otherDraftOf(chat),
    );
    expect(mac.account.otherDraftOf(chat)!.text, 'on the phone');
    await agree([phone, mac]);
    expect(phone.texts[chat], 'on the Mac');
    expect(phone.account.otherDraftOf(chat)!.text, 'on the phone');
    expect(shown.toSet(), {'on the Mac'}, reason: 'it never changed');

    // Sent there while somebody types here: what is typed stays.
    phone.line.answer = mac.line.answer = (_) => (502, 'nothing');
    mac.write(chat, 'on the Mac, further', stays: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    phone.write(chat, null);
    phone.line.answer = mac.line.answer = null;
    await agree([phone, mac]);
    expect(mac.texts[chat], 'on the Mac, further');
    expect(phone.texts[chat], 'on the Mac, further');

    // Whoever goes on there with what stands here gets it here as well.
    phone.write(chat, 'finished on the phone');
    await agree([phone, mac]);
    expect(mac.texts[chat], 'finished on the phone');
    phone.write(chat, null);
    await agree([phone, mac]);
    expect(mac.texts[chat], isNull);

    // Leaving the chat writes at once.
    mac.write(chat, 'left behind', stays: true);
    await field.close();
    await agree([phone, mac]);
    expect(phone.texts[chat], 'left behind');
    // Exchanging twice gives back the first state, on both devices.
    final other = mac.account.otherDraftOf(chat)!;
    for (final text in [other.text, 'left behind']) {
      await mac.account.swapDraft(chat);
      expect(mac.texts[chat], text);
      mac.sharing.hurry();
      await agree([phone, mac]);
    }
    expect(mac.account.otherDraftOf(chat), other);
    await mac.account.dropOtherDraft(chat);
    expect(mac.account.otherDraftOf(chat)?.text, isNot(other.text));
  });

  test('news that come while a write is on its way', () async {
    final (_, phone, _) = await firstDevice();
    phone.write(_a, 'first');
    await agree([phone]);
    final server = RawUser.of(phone.client);
    final type = types.of(SharedKind.drafts);
    final theirs = await phone.note.key!.seal(
      type,
      SharedState(
        records: {
          _b: SharedRecord(
            _b,
            Stamp(DateTime.now().millisecondsSinceEpoch, 'MAC'),
            const {'text': 'of another device'},
          ),
        },
      ),
    );
    // The server has taken ours, then that of the other one, and the answer to
    // ours comes last. It tells of the other one only once.
    var isFirst = true;
    phone.line.holds = (request) {
      if (!isFirst || request.method != 'PUT' || !request.path.endsWith(type)) {
        return null;
      }
      isFirst = false;
      return Future(() async {
        final told = phone.client.onSync.stream.firstWhere(
          (sync) =>
              sync.accountData?.any(
                (e) => SharedKey.markOf(e.content) == SharedKey.markOf(theirs),
              ) ??
              false,
        );
        await server.setEntry(type, theirs);
        await told;
      });
    };
    phone.write(_a, 'second');
    await agree([phone]);
    expect(isFirst, isFalse);
    expect(phone.texts, {_a: 'second', _b: 'of another device'});
  });

  test(
    'what the server has lost does not wait for a pause in typing',
    () async {
      // A minute without a key takes 12 seconds here.
      final (_, phone, _) = await firstDevice(speed: 5);
      phone.write(_a, 'there');
      await agree([phone]);
      phone.write(_b, 'still being written', stays: true);
      await RawUser.of(phone.client)
          .setEntry(types.of(SharedKind.drafts), const {});
      final watch = Stopwatch()..start();
      await eventually(
        'the lost draft',
        () async => (await phone.onServer(SharedKind.drafts))?.records[_a],
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 6)));
    },
  );

  test(
    'an answer to news is shared, also while they are being stored',
    () async {
      final (user, phone, recoveryKey) = await firstDevice();
      final mac = await nextDevice(user, recoveryKey);
      for (final (chat, hurries) in [(_a, false), (_b, true)]) {
        final news = mac.account.draftChanges
            .where((id) => id == chat && mac.texts[chat] == 'there')
            .listen(null);
        addTearDown(news.cancel);
        // The merge has told it, and its rows are not in the database yet.
        news.onData((_) {
          unawaited(news.cancel());
          mac.write(chat, 'there, and here', stays: !hurries);
        });
        phone.write(chat, 'there');
        await eventually(
          'what was written on it',
          () async => phone.texts[chat] == 'there, and here' ? true : null,
        );
        expect(mac.texts[chat], 'there, and here');
        expect(phone.account.otherDraftOf(chat), isNull);
      }
    },
  );

  test('typing in both fields at once comes to rest', () async {
    final (user, phone, recoveryKey) = await firstDevice();
    final mac = await nextDevice(user, recoveryKey);
    final chat = await phone.account.createChat(const [], name: 'Notes');
    for (final device in [phone, mac]) {
      await until(
        device.account.chatUpdates,
        () => device.account.chats,
        (chats) => chats.any((c) => c.id == chat),
      );
      final field = await device.account.openTimeline(chat);
      addTearDown(field.close);
    }
    phone.write(chat, 'phone');
    mac.write(chat, 'Mac');
    await agree([phone, mac]);
    final writes = phone.writes + mac.writes;
    await staysSo(
      () => phone.writes + mac.writes,
      writes,
      time: const Duration(seconds: 4),
    );
    final texts = {
      for (final device in [phone, mac]) ...[
        device.texts[chat],
        device.account.otherDraftOf(chat)?.text,
      ],
    };
    expect(texts, containsAll(['phone', 'Mac']));
  });

  test(
    'waiting for an entry has an end, whatever another device does',
    () async {
      final (user, phone, _) = await firstDevice();
      final key = phone.note.key!;
      final other = await otherDevice(user);
      addTearDown(other.dispose);
      await eventually(
        'the key at the other device',
        () async => other.encryption!.ssss.isKeyValid(key.id) ? true : null,
      );
      final handle = other.encryption!.ssss.open(key.id);
      await handle.setPrivateKey(key.bytes);

      // As soon as the entry has come back, there is that of another device.
      const type = 'org.example.app.test';
      BasicEvent? mine;
      final news = other.onSync.stream
          .expand((sync) => sync.accountData ?? const <BasicEvent>[])
          .where((e) => e.type == type)
          .listen((e) {
            if (mine != null) return;
            mine = e;
            scheduleMicrotask(
              () => other.accountData[type] = BasicEvent(
                type: type,
                content: const {'encrypted': <String, Object?>{}},
              ),
            );
          });
      addTearDown(news.cancel);
      var isOver = false;
      final stored = handle
          .store(type, 'text')
          .whenComplete(() => isOver = true);
      await eventually('the entry', () async => mine);
      await Future<void>.delayed(const Duration(seconds: 5));
      // If this fails after an update of the SDK, the fault is repaired there.
      expect(isOver, isFalse, reason: 'the loop of the SDK has an end now');
      // Only so that the test can end. The loop looks again after a sync.
      other.accountData[type] = mine!;
      // One piece of news can go to a sync that was on its way, and the next
      // one waits half a minute for more.
      var wakes = 0;
      await comes('the end of the loop', () async {
        await other.setAccountData(other.userID!, 'org.example.app.wake', {
          'number': wakes++,
        });
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return isOver;
      });
      await stored;

      // Ours does not wait for the sync: here no news come at all.
      phone.line.holds = (request) =>
          request.path.endsWith('/sync') ? Completer<void>().future : null;
      phone.write(_a, 'without news');
      await eventually(
        'the draft',
        () async => (await phone.onServer(SharedKind.drafts))?.records[_a],
      );
      phone.write(_a, 'and once more');
      await eventually(
        'the next draft',
        () async =>
            (await phone.onServer(SharedKind.drafts))
                    ?.records[_a]
                    ?.value?['text'] ==
                'and once more'
            ? true
            : null,
      );
    },
  );
}

/// A line to the server that counts what goes through, in both directions.
final class _Line {
  _Line._(this._server);

  static Future<_Line> open() async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    final line = _Line._(server);
    addTearDown(server.close);
    server.listen(line._join);
    return line;
  }

  final ServerSocket _server;
  var bytes = 0;
  String get address => 'http://127.0.0.1:${_server.port}';

  Future<void> _join(Socket here) async {
    final to = Uri.parse(homeserver!);
    final there = await Socket.connect(to.host, to.port);
    void pass(Socket from, Socket to) {
      to.done.ignore();
      from.listen(
        (data) {
          bytes += data.length;
          to.add(data);
        },
        onError: (_) => to.destroy(),
        onDone: to.destroy,
      );
    }

    pass(here, there);
    pass(there, here);
  }
}
