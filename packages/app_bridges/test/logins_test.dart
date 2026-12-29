// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

void main() {
  DateTime at(int minute) => DateTime.utc(2026, 12, 27, 12, minute);
  AccountNotice notice({String login = '1', String? name}) =>
      AccountNotice(login: login, state: '', name: name);
  const out = LoginState.signInAgain;

  test('signed out is said once, until the account was in between', () {
    final notes = LoginNotes();
    expect(notes.take(notice(name: '+1 555 0100'), out, at(1)), isTrue);
    expect(notes.all['1']!.isOut, isTrue);
    expect(notes.all['1']!.isTold, isFalse);
    expect(notes.tell('1'), isTrue);
    expect(notes.tell('1'), isFalse);
    // A bridge repeats it after a restart.
    notes.take(notice(), out, at(2));
    expect(notes.all['1']!.isTold, isTrue);
    expect(notes.all['1']!.name, '+1 555 0100');
    notes.take(notice(), LoginState.connected, at(3));
    expect(notes.all['1']!.isOut, isFalse);
    notes.take(notice(), out, at(4));
    expect(notes.all['1']!.isOut, isTrue);
    expect(notes.all['1']!.isTold, isFalse, reason: 'that is new');
    notes.take(notice(), LoginState.signedOut, at(5));
    // Nothing arrives there, but the user has done that and knows it.
    expect(notes.all['1']!.isOut, isTrue);
    expect(notes.all['1']!.isTold, isTrue);
    expect(notes.tell('1'), isFalse);
    // What was said before that can come after it, with its key.
    expect(notes.take(notice(), out, at(4)), isFalse);
    expect(notes.all['1']!.isTold, isTrue);
    // Signed in once more elsewhere, and then the service has ended that.
    final again = LoginNotes.read(notes.write())..take(notice(), out, at(6));
    expect(again.all['1']!.isOut, isTrue);
    expect(again.all['1']!.isTold, isFalse, reason: 'that is new');
  });

  test('what does not say whether it is signed in changes nothing', () {
    final notes = LoginNotes()..take(notice(), out, at(1));
    for (final state in [
      LoginState.connecting,
      LoginState.interrupted,
      LoginState.unknown,
    ]) {
      expect(notes.take(notice(), state, at(2)), isFalse);
      expect(notes.all['1']!.isOut, isTrue);
    }
  });

  test('any order ends in the same, also with a restart in between', () {
    final random = Random(3);
    for (var round = 0; round < 300; round++) {
      final said = [
        for (var i = 0; i < 12; i++)
          (
            login: '${random.nextInt(3)}',
            state: LoginState.values[random.nextInt(7)],
            time: at(i),
          ),
      ];
      final last = <String, bool>{};
      for (final (:login, :state, time: _) in said) {
        if (state == out || state == LoginState.signedOut) last[login] = true;
        if (const {
          LoginState.connected,
          LoginState.importing,
        }.contains(state)) {
          last[login] = false;
        }
      }
      var notes = LoginNotes();
      for (final (:login, :state, :time) in [...said]..shuffle(random)) {
        notes.take(notice(login: login), state, time);
        if (random.nextBool()) notes = LoginNotes.read(notes.write());
      }
      expect({
        for (final MapEntry(:key, :value) in notes.all.entries)
          key: value.isOut,
      }, last);
    }
  });

  test('endless accounts and odd names stay small', () {
    final notes = LoginNotes();
    for (var i = 0; i < 1000; i++) {
      notes.take(notice(login: '$i', name: 'x\u202E' * 5000), out, at(1));
    }
    expect(notes.all, hasLength(20));
    expect(notes.all['0']!.name, 'x' * 30);
    expect(LoginNotes.read(notes.write()).all, hasLength(20));
    for (final odd in ['', '[]', '{"1": 2}', '{"1": {"at": "x"}}', 'null']) {
      expect(LoginNotes.read(odd).all, isEmpty);
    }
    expect(
      () => LoginNotes.read('{"1": {"at": 1, "out": true, "name": 5}}'),
      returnsNormally,
    );
  });

  test('many former accounts leave room for one that is signed out', () {
    final notes = LoginNotes();
    for (var i = 0; i < 20; i++) {
      notes.take(notice(login: '$i'), LoginState.connected, at(i));
    }
    expect(notes.take(notice(login: 'new'), out, at(30)), isTrue);
    expect(notes.all['new']!.isOut, isTrue);
    expect(notes.all, hasLength(20));
    expect(notes.all, isNot(contains('0')), reason: 'the oldest');
  });

  test('a service that nothing describes uses the usual words', () async {
    final book = ProfileBook.read(bundledProfiles());
    for (final service in [whatsapp, const ServiceId('x-net')]) {
      final (registry, bridge) = await confirmedForTest(
        bot: here('xbot'),
        service: service,
        book: book,
      );
      LoginState state(String word) => registry.stateOf(bridge, word);
      expect(state('BAD_CREDENTIALS'), LoginState.signInAgain);
      expect(state('CONNECTED'), LoginState.connected);
      expect(state('odd'), LoginState.unknown);
    }
  });
}
