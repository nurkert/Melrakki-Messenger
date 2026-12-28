// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Waits until [isSo], however busy the computer is. The end is only there for
/// a test with a fault, which would wait for ever.
Future<void> comes(String what, FutureOr<bool> Function() isSo) async {
  final watch = Stopwatch()..start();
  while (!await isSo()) {
    if (watch.elapsed > const Duration(seconds: 30)) {
      fail('It never came: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Says that [look] fits [matcher] now and goes on doing so for [time], and
/// fails in the moment in which it does not.
///
/// What it proves is little: that nothing else came within this time on this
/// computer. What would come later passes unseen, so
/// - never wait with it for something that has to come. That is [comes], and
///   this follows it where nothing more may come;
/// - if the same way brings something else afterwards, such as a later message
///   in the same chat, wait for that instead: it proves more, and sooner.
///
/// The time is counted in turns of this isolate, not by the clock. A computer
/// that is too busy to let the test go on makes it longer, not emptier.
Future<void> staysSo(
  Object? Function() look,
  Object? matcher, {
  required Duration time,
  String? reason,
}) async {
  const turn = Duration(milliseconds: 10);
  for (var turns = time.inMilliseconds ~/ turn.inMilliseconds; ; turns--) {
    expect(look(), matcher, reason: reason);
    if (turns <= 0) return;
    await Future<void>.delayed(turn);
  }
}

/// Lets work end that nobody tells the end of: waits until [look] gives the same
/// for [time], in turns as [staysSo]. It proves nothing. What has to be there
/// afterwards is better waited for with [comes].
Future<void> comesToRest(
  Object? Function() look, {
  Duration time = const Duration(milliseconds: 150),
}) async {
  const turn = Duration(milliseconds: 10);
  var last = look();
  for (var turns = time.inMilliseconds ~/ turn.inMilliseconds; turns > 0;) {
    await Future<void>.delayed(turn);
    final now = look();
    turns = now == last
        ? turns - 1
        : time.inMilliseconds ~/ turn.inMilliseconds;
    last = now;
  }
}
