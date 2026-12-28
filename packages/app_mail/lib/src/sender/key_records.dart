// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:collection';

import 'package:app_mail_native/app_mail_native.dart';

import 'sender_limits.dart';

/// Asks for the TXT records of a name. `answer` always comes, `done` when nothing
/// of the question is left.
typedef AskForTxt = ({Future<TxtAnswer> answer, Future<void> done}) Function(
  String name, {
  required Duration limit,
});

/// The keys of signatures, from the name servers of those who sign. One for all
/// accounts: what one of them has asked for, nobody asks for again.
///
/// It only does what it is told. Whether somebody may be asked at all is decided
/// in `SenderCheck`.
final class KeyRecords {
  /// [ask] is there for tests, which never ask a real name server.
  KeyRecords({this._ask = askForTxt, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AskForTxt _ask;
  final DateTime Function() _now;

  /// The latest at the end. Only in memory, so it goes with the lock.
  final _known = <String, (DateTime, TxtAnswer)>{};
  final _asked = <String, Future<TxtAnswer>>{};
  final _waiting = Queue<Completer<void>>();
  var _running = 0;

  /// The answers for [names], at the latest after [SenderLimits.answer] each.
  Future<Map<String, TxtAnswer>> of(Iterable<String> names) async {
    final asked = {for (final name in names) name: _of(name)};
    return {
      for (final MapEntry(key: name, value: answer) in asked.entries)
        name: await answer,
    };
  }

  Future<TxtAnswer> _of(String written) {
    // Capitals make no other name, but the caller finds it as it was asked for.
    final name = written.toLowerCase();
    if (_known.remove(name) case (final time, final answer)?
        when _isFresh(time)) {
      _known[name] = (time, answer);
      return Future.value(answer);
    }
    return _asked[name] ??= _askFor(name);
  }

  bool _isFresh(DateTime time) {
    final age = _now().difference(time);
    // A clock that was set back makes nothing last longer.
    return !age.isNegative && age < SenderLimits.remembered;
  }

  Future<TxtAnswer> _askFor(String name) async {
    try {
      return await _askInTurn(name);
    } finally {
      unawaited(_asked.remove(name));
    }
  }

  Future<TxtAnswer> _askInTurn(String name) async {
    final clock = Stopwatch()..start();
    if (_running >= SenderLimits.questions) {
      final turn = Completer<void>();
      _waiting.add(turn);
      try {
        await turn.future.timeout(SenderLimits.answer);
      } on TimeoutException {
        // Its place goes to the next one, unless it came in this very moment.
        if (!_waiting.remove(turn)) _next();
        return noTxtAnswer;
      }
    } else {
      _running++;
    }
    final left = SenderLimits.answer - clock.elapsed;
    final (:answer, :done) = _ask(
      name,
      limit: left < _shortest ? _shortest : left,
    );
    // A question that hangs in the system keeps its place, so that no number of
    // mails can bring more of them.
    unawaited(done.whenComplete(_next));
    final said = await answer;
    if (said.state != TxtState.noAnswer) {
      _known[name] = (_now(), said);
      if (_known.length > SenderLimits.answers) {
        _known.remove(_known.keys.first);
      }
    }
    return said;
  }

  static const _shortest = Duration(seconds: 1);

  void _next() {
    if (_waiting.isEmpty) {
      _running--;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}
