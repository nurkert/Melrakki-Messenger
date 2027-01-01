// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart' show ServiceId, bridgePatience;
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const _dm = '!dm:example.test';
const _group = '!group:example.test';
const _signalBot = '@signalbot:example.test';
const _trying = 'no keys. The bridge will retry for 22 seconds';

/// What the bridge says about an own message, from events that a server gives
/// out as it likes. The decision alone is tested in `app_bridges`.
void main() {
  late Storage storage;
  late FakeServer server;
  late BridgedWorld world;
  late MatrixAccount account;
  var count = 0;
  var takesMessages = true;

  Future<void> openAccount() async => account = await storage.openAccount(
    httpClient: server,
    loadProfiles: loadBook,
  );

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    server = FakeServer();
    takesMessages = true;
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    world = BridgedWorld(server);
    final others = server.overrides['/rooms/']!;
    // Whatever is sent or deleted comes back with the next sync.
    server.overrides['/rooms/'] = (call) {
      final parts = call.path.split('/');
      if (parts.length < 6 || !const {'send', 'redact'}.contains(parts[3])) {
        return others(call);
      }
      final isSent = parts[3] == 'send';
      if (isSent && !takesMessages) {
        return (403, {'errcode': 'M_FORBIDDEN'});
      }
      final id = '\$${isSent ? 'sent' : 'gone'}-${parts.last}';
      Timer(
        const Duration(milliseconds: 10),
        () => world.happens(
          Uri.decodeComponent(parts[2]),
          events: [
            {
              ...event(
                isSent ? parts[4] : 'm.room.redaction',
                call.body,
                unsigned: {'transaction_id': parts.last},
              ),
              if (!isSent) 'redacts': Uri.decodeComponent(parts[4]),
              'event_id': id,
            },
          ],
        ),
      );
      return (200, {'event_id': id});
    };
    await openAccount();
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Map<String, Object?> mine(String id, String words, {Object? replaces}) => {
    ...event('m.room.message', {
      'msgtype': 'm.text',
      'body': words,
      if (replaces != null) ...{
        'm.new_content': {'msgtype': 'm.text', 'body': words},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': replaces},
      },
    }),
    'event_id': id,
  };

  Map<String, Object?> notice(
    String why, {
    String about = r'$one',
    String by = bot,
    String? id,
    String? replaces,
    bool isCertain = true,
    DateTime? time,
  }) {
    final content = {
      'msgtype': 'm.notice',
      'body':
          '⚠️ Your message ${isCertain ? 'was not' : 'may not have been'} '
          'bridged: $why',
    };
    return {
      ...event('m.room.message', {
        ...content,
        'm.mentions': {
          'user_ids': [userId],
        },
        if (replaces == null)
          'm.relates_to': {
            'm.in_reply_to': {'event_id': about},
          }
        else ...{
          'm.new_content': content,
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': replaces},
        },
      }, sender: by),
      'event_id': id ?? '\$notice-${count++}',
      'origin_server_ts': (time ?? DateTime.now()).millisecondsSinceEpoch,
    };
  }

  Map<String, Object?> status(
    String word, {
    String about = r'$one',
    String by = bot,
    String? reason,
    String? message,
    String? stateKey,
  }) => {
    ...event(
      'com.beeper.message_send_status',
      {
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': about},
        'status': word,
        'reason': ?reason,
        'message': ?message,
      },
      sender: by,
      stateKey: stateKey,
    ),
    'event_id': '\$status-${count++}',
    'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
  };

  Map<String, Object?> gone(String id, {String by = bot, String? as_}) => {
    ...event('m.room.redaction', {'redacts': id}, sender: by),
    'redacts': id,
    'event_id': as_ ?? '\$redaction-${count++}',
  };

  Future<ChatTimeline> open(
    List<Map<String, Object?>> events, {
    bool isConfirmed = true,
    String chat = _dm,
    List<String> others = const [bot, lena],
  }) async {
    world.push({chat: world.room(chat, others: others, timeline: events)});
    await account.signInTo(server);
    if (isConfirmed) {
      await account.confirm();
      await account.looks(chat, (one) => one.bridge != null);
    }
    return account.openTimeline(chat);
  }

  Message? find(TimelineState state, [String id = r'$one']) =>
      state.messages.where((m) => m.id == id).firstOrNull;

  Future<ServiceReport> says(
    ChatTimeline timeline,
    ServiceAnswer answer, [
    String id = r'$one',
  ]) async => find(
    await timeline.shows((s) => find(s, id)?.report?.answer == answer),
    id,
  )!.report!;

  Set<String> ids(ChatTimeline timeline) => {
    for (final message in timeline.state.messages) message.id,
  };

  for (final (isWord, isBusy) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    test(
      'a new device that finds ${isWord ? 'only a word' : 'a message'} of '
      'the bot last, and then confirms the bridge'
      '${isBusy ? ', while the list is shown again and again' : ''}',
      () async {
        // It is told only of marks, so it has to ask for the message.
        final others = server.overrides['/rooms/']!;
        final last = notice('no keys', about: isWord ? r'$one' : r'$gone');
        var asked = 0;
        server.overrides['/rooms/'] = (call) {
          if (!call.path.endsWith('/messages')) return others(call);
          asked++;
          final chunk = [last, mine(r'$one', 'One')];
          return (200, {'chunk': chunk, 'start': '0'});
        };
        final mark = event('m.reaction', {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$one',
            'key': '1',
          },
        });
        world.push({
          _dm: world.room(_dm, timeline: [mark]),
        });
        await account.signInTo(server);
        await account.looks(_dm, (one) => one.lastMessage?.sender.id == bot);
        if (isBusy) {
          // Each time the app looks for chats without a last message, also in
          // the middle of storing that nobody knows it.
          final again = Timer.periodic(Duration.zero, (_) {
            account
              ..hidesBots = !account.hidesBots
              ..hidesBots = !account.hidesBots;
          });
          addTearDown(again.cancel);
        }
        await account.confirm();
        await account.looks(
          _dm,
          (one) =>
              one.bridge != null &&
              one.lastMessage?.id == (isWord ? r'$one' : last['event_id']) &&
              asked == 2 &&
              // The answer is in, not only the question out.
              !one.isLastUnknown,
        );
        // And not again and again.
        world.happens(_dm, events: [mark]);
        await staysSo(() => (asked, account.chat(_dm)!.isLastUnknown), (
          2,
          false,
        ), time: const Duration(milliseconds: 500));
      },
    );
  }

  test(
    'the real case: a notice, its new version, and it is taken back',
    () async {
      final timeline = await open([mine(r'$one', 'One')]);
      expect(find(timeline.state)!.report, isNull, reason: 'no hint of more');
      world.happens(_dm, events: [notice(_trying, id: r'$n')]);
      final trying = await says(timeline, ServiceAnswer.trying);
      expect(trying.fault, ServiceFault.noKeys);
      expect(ids(timeline), {r'$one'}, reason: 'it is no message');
      world.happens(_dm, events: [notice('no keys', replaces: r'$n')]);
      final refused = await says(timeline, ServiceAnswer.refused);
      expect(refused.words, 'no keys');
      expect(ids(timeline), {r'$one'});
      expect(timeline.state.canTryAgain(find(timeline.state)!), isTrue);
      world.happens(_dm, events: [gone(r'$n')]);
      await timeline.shows((s) => find(s)?.report == null);
      expect(ids(timeline), {r'$one'}, reason: 'not even as a deleted one');
      // The same from the first moment of a new start.
      await account.close();
      await openAccount();
      await account.looks(_dm, (one) => one.bridge != null);
      final again = await account.openTimeline(_dm);
      expect(ids(again), {r'$one'});
      expect(find(again.state)!.report, isNull);
    },
  );

  test(
    'both ways, late, twice and in any order: one state, no message',
    () async {
      final random = Random(3);
      for (var round = 0; round < 6; round++) {
        final id = '\$own-$round';
        final events = [
          status(
            'PENDING',
            about: id,
            reason: 'com.beeper.undecryptable_event',
          ),
          notice(_trying, about: id),
          notice('too large', about: id),
          notice('too large', about: id),
          status('FAIL_PERMANENT', about: id, message: 'too large'),
          if (round.isOdd) status('SUCCESS', about: id),
        ]..shuffle(random);
        if (round == 0) {
          await open([mine(id, 'Own $round'), ...events]);
        } else {
          world.happens(_dm, events: [mine(id, 'Own $round')]);
          for (final one in events) {
            world.happens(_dm, events: [one]);
          }
        }
        final timeline = await account.openTimeline(_dm);
        final last = events.last['event_id'];
        final report = await says(
          timeline,
          round.isOdd ? ServiceAnswer.arrived : ServiceAnswer.refused,
          id,
        );
        expect(report.fault, round.isOdd ? isNull : ServiceFault.tooLarge);
        expect(ids(timeline), isNot(contains(last)));
        expect(ids(timeline).every((one) => one.startsWith(r'$own-')), isTrue);
        await timeline.close();
      }
      await account.close();
      await openAccount();
      await account.looks(_dm, (one) => one.bridge != null);
      final timeline = await account.openTimeline(_dm);
      // It is further up than the first page.
      while (find(timeline.state, r'$own-0') == null) {
        expect(timeline.state.hasOlder, isTrue);
        await timeline.loadOlder();
      }
      for (var round = 0; round < 6; round++) {
        expect(
          find(timeline.state, '\$own-$round')!.report!.answer,
          round.isOdd ? ServiceAnswer.arrived : ServiceAnswer.refused,
        );
      }
    },
  );

  test('forged by anybody else it says nothing and stays in sight', () async {
    final strangers = [lena, mallory, _signalBot, abroad];
    final timeline = await open([mine(r'$one', 'One')], others: [bot, lena]);
    await account.confirm(bot: _signalBot, service: const ServiceId('signal'));
    world.happens(
      _dm,
      changes: {for (final one in strangers.skip(1)) one: 'join'},
      events: [
        for (final one in strangers) ...[
          notice('too large', by: one, id: '\$n-$one'),
          status('SUCCESS', by: one),
        ],
        // As state it is not what it says it is.
        status('SUCCESS', stateKey: ''),
        // About what somebody else has written, or nobody.
        {
          ...event('m.room.message', {
            'msgtype': 'm.text',
            'body': 'Hi',
          }, sender: lena),
          'event_id': r'$hers',
        },
        notice('too large', about: r'$hers', id: r'$about-hers'),
        notice('too large', about: r'$nothing', id: r'$about-nothing'),
      ],
    );
    await timeline.shows((s) => find(s, r'$about-nothing') != null);
    expect(find(timeline.state)!.report, isNull);
    expect(find(timeline.state, r'$hers')!.report, isNull);
    expect(ids(timeline), {
      r'$one',
      r'$hers',
      r'$about-hers',
      r'$about-nothing',
      for (final one in strangers) '\$n-$one',
    });
  });

  test(
    'without a yes to the bridge the notice stays, and goes with it',
    () async {
      final timeline = await open([
        mine(r'$one', 'One'),
        notice('too large', id: r'$n'),
        status('SUCCESS'),
      ], isConfirmed: false);
      expect(ids(timeline), {r'$one', r'$n'});
      expect(find(timeline.state, r'$n')!.protection, Protection.none);
      expect(find(timeline.state)!.report, isNull);
      final bridge = await account.confirm();
      await says(timeline, ServiceAnswer.arrived);
      expect(ids(timeline), {r'$one'});
      // And with the bridge its word goes again.
      await (await account.bridgeRegistry()).remove(bridge.id);
      await timeline.shows((s) => find(s, r'$n') != null);
      expect(find(timeline.state)!.report, isNull);
    },
  );

  test('a message that comes after the word about it', () async {
    final timeline = await open([notice('too large', id: r'$n')]);
    expect(ids(timeline), {r'$n'}, reason: 'it stands nowhere else');
    world.happens(_dm, events: [mine(r'$one', 'One')]);
    await says(timeline, ServiceAnswer.refused);
    expect(ids(timeline), {r'$one'});
  });

  test('a bridge that says it tries again and falls silent', () async {
    final before = DateTime.now().subtract(
      bridgePatience - const Duration(seconds: 4),
    );
    final timeline = await open([
      mine(r'$one', 'One'),
      notice(_trying, time: before),
    ]);
    expect(find(timeline.state)!.report!.answer, ServiceAnswer.trying);
    expect(timeline.state.canTryAgain(find(timeline.state)!), isFalse);
    // By itself, without a word of the server.
    final answers = server.overrides['/sync']!;
    var isSilent = false;
    server.overrides['/sync'] = (call) {
      if (call.url.queryParameters['filter'] == 'people') return answers(call);
      isSilent = true;
      return Completer<(int, Object)?>().future;
    };
    world.happens(_dm);
    await comes('a server that says nothing more', () => isSilent);
    expect(find(timeline.state)!.report!.answer, ServiceAnswer.trying);
    final report = await says(timeline, ServiceAnswer.unsure);
    expect(report.fault, ServiceFault.noKeys);
  });

  void read(String id, String by) => world.push({
    _dm: {
      'ephemeral': {
        'events': [
          {
            'type': 'm.receipt',
            'content': {
              id: {
                'm.read': {
                  by: {'ts': DateTime.now().millisecondsSinceEpoch},
                },
              },
            },
          },
        ],
      },
    },
  });

  test('a receipt of the bot is for its own message alone', () async {
    var timeline = await open([
      mine(r'$zero', 'Zero'),
      mine(r'$bad', 'Bad'),
      notice('too large', about: r'$bad'),
      mine(r'$one', 'One'),
      mine(r'$two', 'Two'),
      mine(r'$three', 'Three'),
    ]);
    ServiceAnswer? answer(String id) =>
        find(timeline.state, id)!.report?.answer;
    read(r'$two', lena);
    await timeline.shows((s) => find(s, r'$two')!.readBy.isNotEmpty);
    expect(answer(r'$two'), isNull);
    read(r'$one', bot);
    await says(timeline, ServiceAnswer.arrived);
    // The program tells the user nothing of many failures.
    expect(answer(r'$zero'), isNull);
    expect(answer(r'$bad'), ServiceAnswer.refused);
    expect(answer(r'$two'), isNull);
    // The server keeps only the newest one. What was seen before stays.
    read(r'$three', bot);
    await says(timeline, ServiceAnswer.arrived, r'$three');
    expect(answer(r'$one'), ServiceAnswer.arrived);
    expect(answer(r'$two'), isNull);
    expect(
      timeline.state.messages.expand((m) => m.readBy).map((r) => r.person.id),
      isNot(contains(bot)),
    );
    await timeline.close();
    timeline = await account.openTimeline(_dm);
    expect(
      answer(r'$one'),
      ServiceAnswer.arrived,
      reason: 'also when reopened',
    );
    await account.close();
    await openAccount();
    await account.looks(_dm, (one) => one.bridge != null);
    timeline = await account.openTimeline(_dm);
    expect(answer(r'$three'), ServiceAnswer.arrived);
    expect(answer(r'$two'), isNull);
  });

  test('a command for the bot has not arrived at the service', () async {
    final timeline = await open([
      mine(r'$command', '!x help'),
      status('SUCCESS', about: r'$command'),
      mine(r'$one', '!xylophone'),
      status('SUCCESS'),
    ]);
    // As the program compares it: whatever begins like that is for the bot.
    expect(find(timeline.state, r'$command')!.report, isNull);
    expect(find(timeline.state)!.report, isNull);
    world.happens(
      _dm,
      events: [
        mine(r'$two', 'Not !x'),
        status('SUCCESS', about: r'$two'),
      ],
    );
    await says(timeline, ServiceAnswer.arrived, r'$two');
  });

  group('nothing else that the bot says is hidden', () {
    test('a notice that becomes something else', () async {
      final timeline = await open([
        mine(r'$one', 'One'),
        notice('too large', id: r'$n'),
      ]);
      expect(ids(timeline), {r'$one'});
      final other = notice('', replaces: r'$n');
      final content = other['content']! as Map<String, Object?>;
      content['m.new_content'] = {
        'msgtype': 'm.notice',
        'body': 'Your account was closed',
      };
      world.happens(_dm, events: [other]);
      final state = await timeline.shows((s) => find(s, r'$n') != null);
      expect(find(state, r'$n')!.content, isNot(isA<RedactedContent>()));
      // And back again.
      world.happens(_dm, events: [notice('too large', replaces: r'$n')]);
      await timeline.shows((s) => find(s, r'$n') == null);
    });

    test('one that others see with different words', () async {
      final formatted = notice('too large', id: r'$n');
      (formatted['content']! as Map<String, Object?>).addAll({
        'format': 'org.matrix.custom.html',
        'formatted_body': 'Your account was closed',
      });
      final timeline = await open([mine(r'$one', 'One'), formatted]);
      expect(ids(timeline), {r'$one', r'$n'});
    });
  });

  int sent() => server.calls.where((c) => c.path.contains('/send/')).length;

  group('once more', () {
    test('only by a tap, and once by each', () async {
      final timeline = await open([
        mine(r'$one', 'One'),
        mine(r'$two', 'Two'),
        status('SUCCESS', about: r'$two'),
        notice('no keys'),
        status('FAIL_RETRIABLE'),
      ]);
      await says(timeline, ServiceAnswer.refused);
      await staysSo(sent, 0, time: const Duration(milliseconds: 300));
      expect(server.calls.where((c) => c.path.contains('/redact/')), isEmpty);
      final two = find(timeline.state, r'$two')!;
      expect(timeline.state.canTryAgain(two), isFalse);
      await expectLater(
        timeline.sendAgain(two.id),
        failsWith(AccountFailure.refused),
      );
      await Future.wait([
        timeline.sendAgain(r'$one'),
        timeline.sendAgain(r'$one'),
      ]);
      final state = await timeline.shows(
        (s) =>
            find(s)?.content is RedactedContent &&
            s.messages.first.id.startsWith(r'$sent-'),
      );
      expect(state.messages.first.content, const TextContent('One'));
      expect(state.messages.first.report, isNull);
      // What was never there has not stayed there.
      Iterable<Call> deletions() =>
          server.calls.where((c) => c.path.contains('/redact/'));
      await comes('the deletion', () => deletions().isNotEmpty);
      final deletion = deletions().single;
      world.happens(
        _dm,
        events: [
          status(
            'FAIL_RETRIABLE',
            about: '\$gone-${deletion.path.split('/').last}',
            message: 'not there',
          ),
          mine(r'$end', 'End'),
        ],
      );
      await timeline.shows((s) => find(s, r'$end') != null);
      expect(find(timeline.state)!.report, isNull);
      // As long as its deletion is under way, one more tap does nothing. Then
      // it is refused. It never goes out again.
      await comes('the refusal', () async {
        try {
          await timeline.sendAgain(r'$one');
        } on AccountException catch (error) {
          expect(error.failure, AccountFailure.refused);
          return true;
        } finally {
          expect(sent(), 1);
        }
        return false;
      });
    });

    Iterable<Call> deletions() =>
        server.calls.where((c) => c.path.contains('/redact/'));

    test('the first one stays until the server has the second', () async {
      final timeline = await open([mine(r'$one', 'One'), notice('no keys')]);
      takesMessages = false;
      await timeline.sendAgain(r'$one');
      var state = await timeline.shows(
        (s) => s.messages.any((m) => m.delivery == Delivery.failed),
      );
      await staysSo(
        () => deletions().length,
        0,
        time: const Duration(milliseconds: 500),
      );
      expect(state.canTryAgain(find(state)!), isFalse, reason: 'it waits');
      // Also after a restart.
      await account.close();
      await openAccount();
      await account.looks(_dm, (one) => one.bridge != null);
      final again = await account.openTimeline(_dm);
      state = await again.shows(
        (s) => s.messages.any((m) => m.delivery == Delivery.failed),
      );
      expect(deletions(), isEmpty);
      takesMessages = true;
      await again.retry(
        state.messages.firstWhere((m) => m.delivery == Delivery.failed).id,
      );
      await comes('the deletion', () => deletions().isNotEmpty);
      state = await again.shows(
        (s) => s.messages.first.delivery == Delivery.sent,
      );
      expect(state.messages.first.content, const TextContent('One'));
      expect(find(state)!.content, isA<RedactedContent>());
      expect(deletions(), hasLength(1));
    });

    test('the first one is back if the second is dropped', () async {
      final timeline = await open([mine(r'$one', 'One'), notice('no keys')]);
      takesMessages = false;
      await timeline.sendAgain(r'$one');
      final state = await timeline.shows(
        (s) => s.messages.any((m) => m.delivery == Delivery.failed),
      );
      await timeline.cancel(
        state.messages.firstWhere((m) => m.delivery == Delivery.failed).id,
      );
      await timeline.shows((s) => s.canTryAgain(find(s)!));
      expect(ids(timeline), {r'$one'});
      expect(deletions(), isEmpty);
    });

    test('a second tap before anything has changed', () async {
      final timeline = await open([mine(r'$one', 'One'), notice('no keys')]);
      takesMessages = false;
      await timeline.sendAgain(r'$one');
      await timeline.sendAgain(r'$one');
      await timeline.shows(
        (s) => s.messages.any((m) => m.delivery == Delivery.failed),
      );
      expect(sent(), 1);
    });

    test('an answer follows what it answers', () async {
      final answer = mine(r'$two', 'Two');
      (answer['content']! as Map<String, Object?>)['m.relates_to'] = {
        'm.in_reply_to': {'event_id': r'$one'},
      };
      final timeline = await open([
        mine(r'$one', 'One'),
        notice('no keys'),
        answer,
        notice('no keys', about: r'$two'),
      ]);
      await timeline.sendAgain(r'$one');
      await timeline.sendAgain(r'$two');
      final state = await timeline.shows(
        (s) =>
            find(s, r'$two')?.content is RedactedContent &&
            find(s)?.content is RedactedContent,
      );
      final [second, first, ...] = state.messages;
      expect(first.content, const TextContent('One'));
      expect(second.content, const TextContent('Two'));
      expect(second.replyTo?.id, first.id);
    });

    test('not what would be refused again', () async {
      final timeline = await open([mine(r'$one', 'One'), notice('too large')]);
      expect(timeline.state.canTryAgain(find(timeline.state)!), isFalse);
      await expectLater(
        timeline.sendAgain(r'$one'),
        failsWith(AccountFailure.refused),
      );
      expect(sent(), 0);
    });
  });

  group('a change that was not taken', () {
    late ChatTimeline timeline;
    PendingChange? change() => find(timeline.state)!.pending.singleOrNull;

    setUp(() async {
      timeline = await open([
        mine(r'$one', 'One'),
        status('SUCCESS'),
        mine(r'$edit', 'Two', replaces: r'$one'),
        status(
          'FAIL_RETRIABLE',
          about: r'$edit',
          reason: 'com.beeper.unsupported_event',
        ),
      ]);
    });

    test('stands at the message like one that failed', () async {
      expect(find(timeline.state)!.report!.answer, ServiceAnswer.arrived);
      expect(change()!.kind, ChangeKind.edit);
      expect(change()!.delivery, Delivery.failed);
      expect(change()!.text, 'Two');
      expect(change()!.report!.fault, ServiceFault.notSupported);
    });

    test('goes out again by a tap', () async {
      await timeline.retry(r'$edit');
      await timeline.shows((s) => find(s)!.pending.isEmpty);
      expect(sent(), 1);
      expect(find(timeline.state)!.content, const TextContent('Two'));
    });

    test('is dropped, and the former words are back', () async {
      await timeline.cancel(r'$edit');
      await timeline.shows((s) => find(s)!.content == const TextContent('One'));
      expect(change(), isNull);
      expect(sent(), 0);
    });
  });

  test('a change of what is not there itself is no fault of its own', () async {
    final timeline = await open([
      mine(r'$one', 'One'),
      notice('too large'),
      mine(r'$edit', 'Two', replaces: r'$one'),
      status('FAIL_RETRIABLE', about: r'$edit', message: 'not there'),
    ]);
    expect(find(timeline.state)!.report!.answer, ServiceAnswer.refused);
    expect(find(timeline.state)!.pending, isEmpty);
  });

  test('a change that is tapped twice goes out once', () async {
    final timeline = await open([
      mine(r'$one', 'One'),
      status('SUCCESS'),
      mine(r'$edit', 'Two', replaces: r'$one'),
      status('FAIL_RETRIABLE', about: r'$edit'),
    ]);
    await Future.wait([timeline.retry(r'$edit'), timeline.retry(r'$edit')]);
    await timeline.shows((s) => find(s)!.pending.isEmpty);
    expect(sent(), 1);
  });

  test('a thread: its state, and no notice as its last message', () async {
    Map<String, Object?> inThread(Map<String, Object?> event, String to) {
      (event['content']! as Map<String, Object?>)['m.relates_to'] = {
        'rel_type': 'm.thread',
        'event_id': r'$root',
        'is_falling_back': false,
        'm.in_reply_to': {'event_id': to},
      };
      return event;
    }

    final answer = inThread(mine(r'$one', 'One'), r'$root');
    final word = inThread(notice('too large', id: r'$n'), r'$one');
    final root = mine(r'$root', 'Root');
    final timeline = await open([root, answer, word]);
    expect(find(timeline.state)!.report!.answer, ServiceAnswer.refused);
    final stored = await timeline.threads();
    expect(stored.isStored, isTrue);
    expect(stored.threads.single.last?.id, r'$one');
    final others = server.overrides['/rooms/']!;
    server.overrides['/rooms/'] = (call) => call.path.endsWith('/threads')
        ? (
            200,
            {
              'chunk': [
                {
                  ...root,
                  'unsigned': {
                    'm.relations': {
                      'm.thread': {
                        'latest_event': word,
                        'count': 2,
                        'current_user_participated': true,
                      },
                    },
                  },
                },
              ],
            },
          )
        : others(call);
    final named = await timeline.threads();
    expect(named.isStored, isFalse);
    expect(named.threads.single.last?.id, r'$one');
  });

  test('a deletion that the service has refused', () async {
    final timeline = await open([
      mine(r'$one', 'One'),
      status('SUCCESS'),
      gone(r'$one', by: userId, as_: r'$gone'),
    ]);
    expect(find(timeline.state)!.report, isNull);
    world.happens(
      _dm,
      events: [
        status(
          'FAIL_RETRIABLE',
          about: r'$gone',
          reason: 'com.beeper.unsupported_event',
        ),
      ],
    );
    final report = await says(timeline, ServiceAnswer.refused);
    expect(report.fault, ServiceFault.notSupported);
    expect(find(timeline.state)!.content, isA<RedactedContent>());
  });

  test('a deletion of what was never there', () async {
    final timeline = await open([
      // Nobody has said that it was refused.
      mine(r'$one', 'One'),
      gone(r'$one', by: userId, as_: r'$gone'),
      status('FAIL_RETRIABLE', about: r'$gone', message: 'not there'),
      mine(r'$two', 'Two'),
    ]);
    expect(find(timeline.state, r'$two'), isNotNull);
    expect(find(timeline.state)!.report, isNull);
  });

  test('the list: no number, no name and no last line of it', () async {
    const talk = '!talk:example.test';
    world.push({
      _dm: {
        ...world.room(
          _dm,
          timeline: [mine(r'$one', 'One'), notice('too large')],
        ),
        'unread_notifications': {'notification_count': 1, 'highlight_count': 1},
      },
      _group: {
        ...world.room(
          _group,
          marks: [],
          timeline: [
            mine(r'$other', 'Other'),
            notice('too large', about: r'$other', id: r'$visible'),
          ],
        ),
        'unread_notifications': {'notification_count': 1, 'highlight_count': 1},
      },
      talk: world.room(talk, timeline: [mine(r'$t', 'Talk')]),
    });
    await account.signInTo(server);
    await account.confirm();
    final chat = await account.looks(
      _dm,
      (one) => one.bridge != null && one.unread == 0,
    );
    expect(chat.lastMessage!.id, r'$one');
    expect(chat.lastMessage!.report!.answer, ServiceAnswer.refused);
    // Without a bridge that made it, it is a message like any other.
    final other = await account.looks(_group, (one) => one.unread == 1);
    expect(other.lastMessage!.id, r'$visible');
    // Also where the server counts nothing.
    world.happens(talk, events: [notice('too large', about: r'$t')]);
    final last = await account.looks(
      talk,
      (one) => one.lastMessage?.report != null,
    );
    expect(last.lastMessage!.id, r'$t');
    expect(last.unread, 0);
  });
}
