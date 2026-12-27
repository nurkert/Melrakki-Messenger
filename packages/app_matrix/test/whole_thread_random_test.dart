// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Two views of the same chat live through the same random events. One of them
// also reads threads on their own. The chat itself must be the same in both,
// and the threads what the server has.
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/thread_server.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// More of them by hand: `--dart-define=chats=200`.
const chats = int.fromEnvironment('chats', defaultValue: 8);
const first = int.fromEnvironment('first');

void main() {
  setUpAll(loadLibrary);
  for (var seed = first; seed < first + chats; seed++) {
    test('a chat is the same with and without threads, $seed', () async {
      final storage = await Storage.temporary();
      final chat = _Chat(seed, storage);
      addTearDown(() async {
        await chat.account.close();
        storage.delete();
      });
      await chat.begin();
      for (var i = 0; i < 40; i++) {
        await chat.step();
        await chat.check();
      }
    });
  }
}

final class _Chat {
  _Chat(int seed, this.storage) : _random = Random(seed);

  final Random _random;
  final Storage storage;
  final server = FakeServer();
  late final threads = ThreadServer(server);
  late MatrixAccount account;
  late ChatTimeline plain;
  late ChatTimeline reading;
  final log = <String>[];
  final roots = <String>[];
  final open = <String>{};
  var _clock = DateTime.utc(2026, 3).millisecondsSinceEpoch;
  var _count = 0;

  /// The newest message that every view must have by now.
  String? _newest;

  T _one<T>(List<T> list) => list[_random.nextInt(list.length)];
  static String _id(Map<String, Object?> event) => event['event_id']! as String;
  Map<String, Object?> _at(Map<String, Object?> event) => {
    ...event,
    'origin_server_ts': _clock += 1000,
  };

  Map<String, Object?> _relation(Map<String, Object?> event) =>
      switch (event['content']) {
        {'m.relates_to': final Map<String, Object?> relation} => relation,
        _ => const {},
      };
  bool _isMessage(Map<String, Object?> e) =>
      e['type'] == 'm.room.message' && _relation(e)['rel_type'] != 'm.replace';
  bool _isGone(Map<String, Object?> e) => (e['content']! as Map).isEmpty;

  Map<String, Object?> _say(String? root, String sender) => _at(
    event('m.room.message', {
      'msgtype': 'm.text',
      'body': 'message ${_count++}',
      if (root != null)
        'm.relates_to': {
          'rel_type': 'm.thread',
          'event_id': root,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': root},
        },
    }, sender: sender),
  );

  /// Something that happens on the server.
  Map<String, Object?> _something() {
    final messages = threads.events
        .where((e) => _isMessage(e) && !_isGone(e))
        .toList();
    final sender = _one([bob, carol]);
    switch (_random.nextInt(12)) {
      case 0 || 1 || 2:
        return _say(null, sender);
      case 3 || 4 || 5 || 6:
        return _say(_one(roots), sender);
      case 7 || 8:
        // Also by somebody who must not.
        final other = _one(messages);
        final by = _random.nextInt(4) == 0 ? sender : other['sender'] as String;
        return _at(edit(_id(other), 'changed ${_count++}', sender: by));
      case 9:
        return _at(
          reaction(_id(_one(messages)), _one(['👍', '🎉']), sender: sender),
        );
      case _:
        final goes = threads.events
            .where(
              (e) =>
                  !_isGone(e) &&
                  !roots.contains(_id(e)) &&
                  (_isMessage(e) || e['type'] == 'm.reaction'),
            )
            .toList();
        return goes.isEmpty
            ? _say(null, sender)
            : _at(threads.delete(_id(_one(goes))));
    }
  }

  Future<void> begin() async {
    for (var i = 0; i < 3; i++) {
      final root = _say(null, bob);
      threads.events.add(root);
      roots.add(_id(root));
    }
    for (var i = 0; i < 90; i++) {
      threads.events.add(_something());
    }
    threads.events.add(_say(null, bob));
    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
    server.pushRoom(
      state: [
        event('m.room.create', {}, stateKey: ''),
        member(userId, name: 'Alice'),
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        event('m.room.power_levels', {
          'users': {userId: 100, bob: 100, carol: 100},
        }, stateKey: ''),
      ],
      timeline: threads.events.skip(threads.events.length - 5).toList(),
      gapFrom: 'm5',
    );
    await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.isNotEmpty,
    );
    plain = await account.openTimeline(roomId);
    reading = await account.openTimeline(roomId);
  }

  Future<void> step() async {
    switch (_random.nextInt(12)) {
      case 0 || 1:
        final root = _one(roots);
        log.add('open $root');
        open.add(root);
        final loading = reading.loadThread(root);
        if (_random.nextBool()) await loading;
      case 2:
        if (open.isEmpty) return;
        final root = _one(open.toList());
        log.add('close $root');
        open.remove(root);
        reading.closeThread(root);
      case 3:
        final hidden = [
          for (var i = _random.nextInt(4); i >= 0; i--) _something(),
        ];
        final seen = [
          for (var i = _random.nextInt(3); i >= 0; i--) _something(),
        ];
        log.add('gap of ${hidden.length}, then ${seen.map(_id)}');
        threads.events
          ..addAll(hidden)
          ..addAll(seen);
        server.pushRoom(timeline: seen, gapFrom: 'm${seen.length}');
        _newest = seen.where(_isMessage).map(_id).lastOrNull;
      case 4:
        log.add('older');
        await plain.loadOlder();
        await reading.loadOlder();
      case 5:
        final root = _random.nextBool() ? _one(roots) : null;
        final words = 'own ${_count++}';
        log.add('send $words in $root');
        await reading.send(words, target: SendTarget(threadId: root));
        await reading.message(words, Delivery.sent);
        final call = server.calls.lastWhere(
          (c) => c.path.contains('/send/m.room.message/'),
        );
        final transaction = call.path.split('/').last;
        final sent = _at({
          ...event('m.room.message', call.body, sender: userId),
          'event_id': '\$$transaction',
          'unsigned': {'transaction_id': transaction},
        });
        threads.events.add({...sent}..remove('unsigned'));
        server.pushRoom(timeline: [sent]);
        _newest = _id(sent);
      case 6:
        final message = _one(threads.events.where(_isMessage).toList());
        final root = _relation(message)['event_id'];
        log.add('read ${_id(message)}');
        server.pushEphemeral('m.receipt', {
          _id(message): {
            'm.read': {
              _one([userId, bob, carol]): {
                'ts': _clock,
                if (_random.nextBool()) 'thread_id': root ?? 'main',
              },
            },
          },
        });
      case _:
        final events = [
          for (var i = _random.nextInt(3); i >= 0; i--) _something(),
        ];
        log.add('arrives ${events.map(_id)}');
        threads.events.addAll(events);
        server.pushRoom(timeline: events);
        _newest = events.where(_isMessage).map(_id).lastOrNull ?? _newest;
    }
  }

  static String _words(Message? message) => switch (message?.content) {
    null => 'nothing',
    TextContent(:final text) => text,
    RedactedContent() => 'deleted',
    final other => '${other.runtimeType}',
  };

  /// The server forgets the thread of a deleted one. Whoever has seen it before
  /// still knows. Reactions keep the order in which somebody saw them.
  static String _whole(Message m) =>
      '${m.id} ${_words(m)} '
      'in ${m.content is RedactedContent ? '?' : m.threadId} ${m.delivery} '
      '${[for (final r in m.reactions) '${r.symbol} ${r.people.map((p) => p.id)}'].sorted} '
      'read ${m.readBy.map((r) => r.person.id)}';

  List<String> _expected(String root) => [
    for (final e in threads.events.reversed)
      if (_isMessage(e) && !_isGone(e) && _relation(e)['event_id'] == root)
        '${_id(e)} ${_now(e)} ${_liked(e)}',
  ];

  String _now(Map<String, Object?> message) {
    final last = threads.events
        .where(
          (e) =>
              _relation(e)['rel_type'] == 'm.replace' &&
              _relation(e)['event_id'] == _id(message) &&
              e['sender'] == message['sender'],
        )
        .lastOrNull;
    final content = (last?['content'] ?? message['content'])! as Map;
    return ((content['m.new_content'] ?? content) as Map)['body'] as String;
  }

  Set<String> _liked(Map<String, Object?> message) => {
    for (final e in threads.events)
      if (_relation(e)['rel_type'] == 'm.annotation' &&
          _relation(e)['event_id'] == _id(message))
        '${_relation(e)['key']} ${e['sender']}',
  }.toList().sorted;

  Future<void> check() async {
    String? wrong;
    // Everything needs a moment to arrive, but not long.
    for (var i = 0; i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      wrong = _wrong();
      if (wrong == null) return;
    }
    fail('$wrong\nafter\n${log.join('\n')}');
  }

  String? _wrong() {
    final (a, b) = (plain.state, reading.state);
    final (left, right) = (
      a.messages.map(_whole).toList(),
      b.messages.map(_whole).toList(),
    );
    if ('$left' != '$right') {
      return 'the chat\n${left.join('\n')}\nis\n${right.join('\n')}';
    }
    for (final (name, one, other) in [
      ('unread', a.unreadOf, b.unreadOf),
      ('read', a.readUpTo, b.readUpTo),
      ('read of', a.readUpToOf, b.readUpToOf),
      ('older', a.hasOlder, b.hasOlder),
    ]) {
      if ('$one' != '$other') return '$name $one is $other';
    }
    if (_newest != null && b.messages.firstOrNull?.id != _newest) {
      return 'the newest $_newest is missing';
    }
    final places = [
      for (final m in b.messages)
        threads.events.indexWhere((e) => _id(e) == m.id),
    ];
    for (var i = 1; i < places.length; i++) {
      if (places[i] >= places[i - 1]) {
        return 'order of the chat at $i: ${b.messages.map((m) => m.id)}';
      }
    }
    final ids = {for (final m in b.messages) m.id};
    if (ids.length != b.messages.length) return 'twice in the chat';
    if (b.threads.keys.toSet().difference(open).isNotEmpty) return 'not closed';
    for (final root in open) {
      final thread = b.threads[root];
      if (thread?.reach != ThreadReach.whole) return '${thread?.reach}';
      if (thread!.root?.id != root) return 'no root';
      final shown = [for (final m in thread.messages) m.id];
      if (shown.toSet().length != shown.length) {
        return 'twice in a thread: $shown';
      }
      final here = [
        for (final m in thread.messages)
          if (m.content is! RedactedContent)
            '${m.id} ${_words(m)} ${{for (final r in m.reactions)
              for (final p in r.people) '${r.symbol} ${p.id}'}.toList().sorted}',
      ];
      final wanted = _expected(root);
      if ('$here' != '$wanted') {
        return 'thread $root\n${wanted.join('\n')}\nis\n${here.join('\n')}';
      }
    }
    return null;
  }
}

extension on List<String> {
  Set<String> get sorted => {...(this..sort())};
}
