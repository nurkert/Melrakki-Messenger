// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';

import 'package:test/test.dart';

import 'support.dart';

/// What the programs of the bridges say about calls, as their sources have it.
void main() {
  final book = ProfileBook.read(bundledProfiles());
  List<CallRule> rulesOf(String service) =>
      book.profiles.firstWhere((p) => p.service?.value == service).calls;

  (CallKind?, bool, String?)? read(
    String service,
    String body, {
    String type = 'm.notice',
    Map<String, Object?>? mark,
  }) {
    final word = CallWord.read(
      RoomContent({'msgtype': type, 'body': body, CallWord.markKey: ?mark}),
      rulesOf(service),
    );
    return word == null ? null : (word.kind, word.isVideo, word.length);
  }

  const call = {'type': 'call'};
  const video = {'type': 'call', 'call_type': 'video'};

  test('the sentences of each program are known', () {
    const waiting = 'Use the WhatsApp app to answer.';
    for (final (service, body, type, mark, wanted) in [
      (
        'whatsapp',
        'Incoming call. $waiting',
        'm.text',
        call,
        CallKind.incoming,
      ),
      // An earlier version has no mark.
      (
        'whatsapp',
        'Incoming call. $waiting',
        'm.text',
        null,
        CallKind.incoming,
      ),
      ('instagram', 'Missed audio call', 'm.text', call, CallKind.missed),
      ('messenger', 'Audio call', 'm.text', call, CallKind.ended),
      ('signal', 'Started a call', 'm.text', call, CallKind.started),
      ('signal', 'Incoming call', 'm.text', call, CallKind.incoming),
      ('signal', 'Call ended', 'm.notice', null, CallKind.ended),
      ('telegram', 'Started a call', 'm.notice', call, CallKind.started),
      ('telegram', 'Call missed', 'm.notice', null, CallKind.missed),
      ('telegram', 'Call rejected', 'm.notice', null, CallKind.ended),
      ('linkedin', 'Missed call', 'm.notice', null, CallKind.missed),
      ('discord', 'started a call', 'm.emote', null, CallKind.started),
    ]) {
      expect(read(service, body, type: type, mark: mark), (
        wanted,
        false,
        null,
      ), reason: '$service: $body');
    }
  });

  test('pictures and the length are told', () {
    expect(
      read('whatsapp', 'Incoming video call. Use the WhatsApp app to answer.'),
      (CallKind.incoming, true, null),
    );
    expect(read('messenger', 'Video call (1:02:03)', mark: video), (
      CallKind.ended,
      true,
      '1:02:03',
    ));
    expect(read('instagram', 'Audio call (9:99)', mark: call), (
      CallKind.ended,
      false,
      null,
    ));
    expect(read('telegram', 'Video call ended (2 minutes)'), (
      CallKind.ended,
      true,
      null,
    ));
    // In the language of the service: the mark alone says what it is.
    expect(read('instagram', 'Anrufversuch', type: 'm.text', mark: video), (
      null,
      true,
      null,
    ));
  });

  test('what somebody has written stays their words', () {
    for (final (service, body) in [
      ('signal', 'Incoming call'),
      ('instagram', 'Missed video call'),
      ('linkedin', 'Call'),
      ('whatsapp', 'Incoming call'),
      ('whatsapp', 'He said: Incoming call. Use the WhatsApp app to answer.'),
    ]) {
      expect(read(service, body, type: 'm.text'), isNull, reason: body);
    }
    expect(
      read('signal', 'Call me', type: 'm.text', mark: {'type': 'other'}),
      isNull,
    );
    expect(read('signal', 'Call ended.'), isNull);
  });
}
