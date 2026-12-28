// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

const _bot = '@whatsappbot:example.test';
const _status = 'com.beeper.message_send_status';
const _message = 'm.room.message';
const _keys = "the bridge hasn't received the decryption keys";
final _noon = DateTime.utc(2026, 12, 28, 12);

Map<Object?, Object?> _said(
  String status, {
  String? reason,
  String? message,
  Object? about = r'$one',
}) => {
  'm.relates_to': {'rel_type': 'm.reference', 'event_id': about},
  'status': status,
  'reason': ?reason,
  'message': ?message,
};

Map<Object?, Object?> _notice(String body, {Object? about = r'$one'}) => {
  'msgtype': 'm.notice',
  'body': body,
  'm.relates_to': {
    'm.in_reply_to': {'event_id': about},
  },
};

void main() {
  late InventedServer server;
  late BridgeRegistry registry;
  late ConfirmedBridge bridge;
  late RoomReader reader;

  Future<ConfirmedBridge> confirm(String name, ServiceId service) async {
    server.add(name);
    final one = await BridgeSearch(
      server,
      ProfileBook.read(bundledProfiles()),
      registry,
    ).typed(here(name), service);
    return registry.confirm(one!, accepted: one.warnings);
  }

  setUp(() async {
    server = InventedServer();
    registry = await BridgeRegistry.open(
      server,
      MemoryRecords(),
      ProfileBook.read(bundledProfiles()),
    );
    bridge = await confirm('whatsappbot', whatsapp);
    reader = RoomReader(registry);
  });

  MessageWord? read(
    Map<Object?, Object?> content, {
    String type = _status,
    String by = _bot,
    String? key,
    bool isCorrection = false,
    DateTime? time,
  }) => reader.messageWord(
    bridge,
    RoomWord(type: type, sender: by, content: content, stateKey: key),
    time: time ?? _noon,
    isCorrection: isCorrection,
  );

  ServiceReport? became(List<MessageWord?> words, {DateTime? now}) =>
      whatBecameOf(words.nonNulls, now: now ?? _noon)?.report;

  test('every recorded sentence of the pinned bridges is understood', () {
    final book = ProfileBook.read(bundledProfiles());
    final all = jsonList('test/data/refusals.json');
    expect(all.length, greaterThan(60));
    for (final row in all) {
      final rules = book[row['profile']! as String]!.delivery!;
      final (why, isCertain) = (row['why']! as String, row['isCertain']!);
      final how = isCertain == true ? 'was not' : 'may not have been';
      for (final what in ['message', 'reaction', 'redaction']) {
        final word = MessageWord.readNotice(
          RoomContent(_notice('⚠️ Your $what $how bridged: $why')),
          rules,
          _noon,
        );
        expect(word?.about, r'$one', reason: why);
        expect(word!.isCertain, isCertain, reason: why);
        expect(word.fault?.name, row['is'], reason: '${row['profile']}: $why');
        expect(word.words, why);
        expect(
          word.kind,
          why.contains('will retry')
              ? MessageWordKind.trying
              : MessageWordKind.failed,
        );
      }
      // The same words in the event.
      final word = MessageWord.readStatus(
        RoomContent(_said('FAIL_RETRIABLE', message: why)),
        rules,
        _noon,
      );
      expect(word?.fault?.name, row['is'], reason: why);
    }
  });

  test('each state of the event', () {
    expect(became([read(_said('SUCCESS'))])!.answer, ServiceAnswer.arrived);
    final trying = became([
      read(_said('PENDING', reason: 'com.beeper.undecryptable_event')),
    ])!;
    expect(trying.answer, ServiceAnswer.trying);
    expect(trying.fault, ServiceFault.noKeys);
    ServiceReport failed(String status, String? reason, [String? message]) =>
        became([read(_said(status, reason: reason, message: message))])!;
    for (final (reason, fault, answer) in [
      (
        'com.beeper.unsupported_event',
        ServiceFault.notSupported,
        ServiceAnswer.refused,
      ),
      ('m.no_permission', ServiceFault.notAllowed, ServiceAnswer.refused),
      ('m.event_too_old', ServiceFault.unreachable, ServiceAnswer.unsure),
      (
        'm.foreign_network_error',
        ServiceFault.unreachable,
        ServiceAnswer.unsure,
      ),
      ('m.event_not_handled', null, ServiceAnswer.unsure),
      ('something.else', null, ServiceAnswer.unsure),
    ]) {
      final report = failed('FAIL_RETRIABLE', reason);
      expect((report.fault, report.answer), (fault, answer), reason: reason);
    }
    expect(failed('FAIL_PERMANENT', null).answer, ServiceAnswer.refused);
    // The sentence says more than the code.
    expect(
      failed(
        'FAIL_RETRIABLE',
        'com.beeper.unsupported_event',
        'media too large: 9 MiB is larger than the maximum of 1 MiB',
      ).fault,
      ServiceFault.tooLarge,
    );
  });

  test(
    'only the bot of this bridge is heard, and only while it holds',
    () async {
      final signalBridge = await confirm('signalbot', signal);
      final notice = _notice('⚠️ Your message was not bridged: $_keys');
      for (final by in [
        '@whatsapp_1:example.test',
        '@signalbot:example.test',
        '@carol:example.test',
        '@whatsappbot:elsewhere.test',
        '',
      ]) {
        expect(read(_said('SUCCESS'), by: by), isNull);
        expect(read(notice, type: _message, by: by), isNull);
        expect(reader.receiptWord(bridge, by, _noon), isNull);
      }
      expect(read(notice, type: _message), isNotNull);
      expect(reader.receiptWord(bridge, _bot, _noon), isNotNull);
      expect(
        read(_said('SUCCESS'), key: ''),
        isNull,
        reason: 'state is another',
      );
      await registry.remove(bridge.id);
      expect(read(notice, type: _message), isNull);
      expect(read(_said('SUCCESS')), isNull);
      expect(reader.receiptWord(bridge, _bot, _noon), isNull);
      expect(registry.holds(signalBridge), isTrue);
    },
  );

  test('what is no word about a message stays one of the bot', () {
    MessageWord? notice(Map<Object?, Object?> content) =>
        read(content, type: _message);
    for (final body in [
      'You were logged out of WhatsApp',
      'Your message was not bridged: x',
      'Hello\n⚠️ Your message was not bridged: x',
      '⚠️ Your money was not bridged: x',
      '⚠️ Your message was bridged: x',
      '',
    ]) {
      expect(notice(_notice(body)), isNull, reason: body);
    }
    const body = '⚠️ Your message was not bridged: x';
    expect(notice({..._notice(body), 'msgtype': 'm.text'}), isNull);
    expect(notice({..._notice(body), 'body': 7}), isNull);
    for (final about in [null, 7, '', 'a\nb', 'x' * 300]) {
      expect(notice(_notice(body, about: about))?.about, isNull);
      expect(read(_said('SUCCESS', about: about)), isNull);
    }
    for (final status in ['success', 'DONE', '']) {
      expect(read(_said(status)), isNull);
    }
    expect(read({'status': 7, 'm.relates_to': 'x'}), isNull);
    expect(read(const {}), isNull);
    // Long and hidden words are cut and cleaned.
    final word = notice(_notice('$body\u202E${'y' * 100000}'))!;
    expect(word.words!.length, lessThanOrEqualTo(300));
    expect(word.words, isNot(contains('\u202E')));
  });

  test('a new version of a notice is read from its new words', () {
    final edit = {
      ..._notice('* old'),
      'm.new_content': _notice('⚠️ Your message was not bridged: $_keys'),
    };
    expect(
      read(edit, type: _message, isCorrection: true)!.fault,
      ServiceFault.noKeys,
    );
    expect(read(edit, type: _message), isNull);
    expect(read(_said('SUCCESS'), isCorrection: true), isNull);
    expect(read(_notice('x'), type: _message, isCorrection: true), isNull);
  });

  test('a bridge that falls silent does not try for ever', () {
    final trying = read(_said('PENDING'));
    final (:report, :until) = whatBecameOf([trying!], now: _noon)!;
    expect(report.answer, ServiceAnswer.trying);
    expect(until, _noon.add(bridgePatience));
    final over = whatBecameOf([trying], now: until!)!;
    expect(over.report.answer, ServiceAnswer.unsure);
    expect(over.until, isNull);
    // Nor one that is dated into the future.
    final later = read(
      _said('PENDING'),
      time: _noon.add(const Duration(days: 300)),
    );
    expect(became([later])!.answer, ServiceAnswer.unsure);
  });

  test('whoever says that it may have arrived counts', () {
    final certain = read(
      _notice('⚠️ Your message was not bridged: x'),
      type: _message,
    );
    final open = read(
      _notice('⚠️ Your message may not have been bridged: x'),
      type: _message,
    );
    final event = read(_said('FAIL_RETRIABLE'));
    expect(became([certain])!.answer, ServiceAnswer.refused);
    expect(became([certain, event])!.answer, ServiceAnswer.refused);
    expect(became([open, event])!.answer, ServiceAnswer.unsure);
    expect(became([certain, open])!.answer, ServiceAnswer.unsure);
  });

  test('5,000 mixtures: order and doubles change nothing', () {
    final random = Random(6);
    final pool = [
      for (final status in [
        'SUCCESS',
        'PENDING',
        'FAIL_RETRIABLE',
        'FAIL_PERMANENT',
      ])
        for (final reason in [null, 'm.event_too_old', 'm.no_permission'])
          for (final message in [null, _keys, 'x', 'rate limited by WhatsApp'])
            read(
              _said(status, reason: reason, message: message),
              time: _noon.add(Duration(seconds: random.nextInt(300) - 150)),
            )!,
      for (final how in ['was not', 'may not have been'])
        for (final why in [
          _keys,
          '$_keys. The bridge will retry for 22 seconds',
          'z',
        ])
          read(_notice('⚠️ Your message $how bridged: $why'), type: _message)!,
      MessageWord.taken(_noon),
    ];
    final seen = <ServiceAnswer>{};
    for (var i = 0; i < 5000; i++) {
      final words = [
        for (var n = random.nextInt(5) + 1; n > 0; n--)
          pool[(random.nextDouble() * random.nextDouble() * pool.length)
              .floor()],
      ]..shuffle(random);
      if (random.nextBool()) {
        words.removeWhere((w) => w.kind == MessageWordKind.taken);
      }
      if (words.isEmpty) continue;
      final result = whatBecameOf(words, now: _noon)!;
      final mixed = [...words, ...words.take(2)]..shuffle(random);
      expect(whatBecameOf(mixed, now: _noon), result);
      final kinds = {for (final word in words) word.kind};
      final answer = result.report.answer;
      seen.add(answer);
      expect(
        answer == ServiceAnswer.arrived,
        kinds.contains(MessageWordKind.taken),
      );
      if (answer == ServiceAnswer.trying) {
        expect(kinds, {MessageWordKind.trying});
        expect(result.until!.isAfter(_noon), isTrue);
      } else {
        expect(result.until, isNull);
      }
      if (answer == ServiceAnswer.refused) {
        expect(
          (result.report.fault?.neverLeft ?? false) ||
              words.any((w) => w.isCertain ?? false),
          isTrue,
        );
      }
    }
    expect(seen, ServiceAnswer.values.toSet());
  });
}
