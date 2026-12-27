// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

const _second = Duration(seconds: 1);
const _minute = Duration(minutes: 1);
final _aFewSeconds = inInclusiveRange(1000, 5000);

/// Lets [times] write whenever something is due until [end], and returns when.
List<Duration> _run(
  WriteTimes times,
  Duration end, {
  Map<Duration, void Function(Duration now)> events = const {},
  void Function(Duration now)? onWrite,
}) {
  final left = events.keys.toList()..sort();
  final writes = <Duration>[];
  var now = Duration.zero;
  while (true) {
    final due = times.due;
    final event = left.firstOrNull;
    final next = [
      ?due,
      ?event,
    ].fold<Duration?>(null, (a, b) => a == null || b < a ? b : a);
    if (next == null || next > end) return writes;
    now = next > now ? next : now;
    if (event == next) {
      left.removeAt(0);
      events[event]!(now);
      continue;
    }
    expect(times.isDue(now), isTrue);
    times.begin(now);
    writes.add(now);
    onWrite?.call(now);
    if (writes.length > 10000) fail('It never ends');
  }
}

/// The most of [writes] in any hour.
int _mostInAnHour(List<Duration> writes) => writes
    .map(
      (from) => writes
          .where((w) => w >= from && w <= from + const Duration(hours: 1))
          .length,
    )
    .fold(0, max);

void main() {
  test('waits for a minute without a key', () {
    final times = WriteTimes(quiet: _minute);
    final writes = _run(
      times,
      const Duration(hours: 1),
      events: {for (var i = 0; i < 300; i++) _second * i: times.changed},
    );
    expect(writes, [_second * 299 + _minute]);
  });

  test('goes at once when the user turns away, and only with news', () {
    final times = WriteTimes(quiet: _minute);
    times.hurry(_second);
    expect(times.due, isNull);
    times
      ..changed(_second)
      ..hurry(_second * 3);
    expect(times.due, _second * 3);
    times.begin(_second * 3);
    expect(times.due, isNull);
  });

  test('a new session goes on counting', () {
    final random = Random(7);
    var now = Duration.zero;
    var rest = Duration.zero;
    final writes = <Duration>[];
    // A new one every few seconds, and each has something to write.
    while (now < const Duration(hours: 3)) {
      final times = WriteTimes(quiet: _second)..goOn(now, rest);
      times.soon(now);
      if (times.isDue(now)) {
        times.begin(now);
        writes.add(now);
      }
      rest = times.restAt(now);
      final pause = _second * (1 + random.nextInt(30));
      now += pause;
      rest -= pause;
    }
    expect(_mostInAnHour(writes), inInclusiveRange(20, WriteTimes.most));
    // A clock that was set does not stop it for long.
    final times = WriteTimes(quiet: _second)
      ..goOn(now, const Duration(days: 3000))
      ..soon(now);
    expect(times.due! - now, lessThan(_minute * 15));
  });

  test('nothing is due once the server has everything', () {
    final times = WriteTimes(quiet: _minute)
      ..changed(_second)
      ..lost(_second)
      ..settled();
    expect(times.due, isNull);
  });

  test('never more than 30 writes in an hour, whatever happens', () {
    for (var seed = 0; seed < 200; seed++) {
      final random = Random(seed);
      final times = WriteTimes(quiet: _second * 2, random: random);
      Duration any(Duration most) => most * random.nextDouble();
      final writes = _run(
        times,
        const Duration(hours: 8),
        events: {
          for (var i = 0; i < 3000; i++)
            any(const Duration(hours: 8)): [
              times.changed,
              times.soon,
              times.lost,
              times.online,
              (Duration now) => times
                ..changed(now)
                ..hurry(now),
            ][random.nextInt(5)],
        },
      );
      expect(_mostInAnHour(writes), lessThanOrEqualTo(WriteTimes.most));
      expect(writes.length, greaterThan(100), reason: 'it goes on');
    }
    expect(WriteTimes.most, 30);
  });

  test('a server that loses every write hears of it less and less', () {
    final times = WriteTimes(quiet: _minute, random: Random(1))
      ..changed(Duration.zero);
    final writes = _run(times, const Duration(hours: 24), onWrite: times.lost);
    expect(_mostInAnHour(writes), lessThan(14));
    expect(writes.length, lessThan(45), reason: 'a day');
    expect((writes[1] - writes[0]).inMilliseconds, _aFewSeconds);
  });

  test('a collision now and then costs a few seconds each time', () {
    final times = WriteTimes(quiet: _minute, random: Random(1));
    for (var i = 1; i < 50; i++) {
      final now = const Duration(minutes: 15) * i;
      times.lost(now);
      expect((times.due! - now).inMilliseconds, _aFewSeconds);
      times.begin(times.due!);
    }
  });

  test('after a failure it waits longer each time, or as the server says', () {
    final times = WriteTimes(quiet: _minute)..soon(Duration.zero);
    final waits = <int>[];
    var now = Duration.zero;
    for (var i = 0; i < 12; i++) {
      times.failed(now);
      waits.add((times.due! - now).inSeconds);
      now = times.due!;
    }
    expect(waits.take(5), [1, 2, 4, 8, 16]);
    expect(waits.last, 300);
    // With a connection again it does not wait.
    times
      ..failed(now)
      ..online(now + _second);
    expect(times.due, now + _second);
    // But that is no reason to ask a server that wants to be left alone.
    times
      ..failed(now, asked: _minute * 10)
      ..online(now + _second);
    expect(times.due, now + _minute * 10);
    times
      ..succeeded()
      ..failed(now);
    expect(times.due, now + _second);
  });

  test('an hour of ordinary writing in five chats', () {
    // Texts of 10 to 90 seconds with pauses, most of them sent. Then the same
    // chat or another one, or away from the app for a while.
    var most = 0;
    for (var seed = 0; seed < 1000; seed++) {
      final random = Random(seed);
      final times = WriteTimes(quiet: _minute, random: Random(seed));
      final events = <Duration, void Function(Duration now)>{};
      var now = Duration.zero;
      var chat = 0;
      while (now < const Duration(hours: 1)) {
        final keys = 10 + random.nextInt(60);
        for (var i = 0; i < keys; i++) {
          now += Duration(milliseconds: 150 + random.nextInt(2000));
          events[now] = times.changed;
        }
        now += _second * (1 + random.nextInt(90)); // reading
        final next = random.nextInt(3) == 0 ? random.nextInt(5) : chat;
        if (next != chat || random.nextInt(6) == 0) events[now] = times.hurry;
        chat = next;
      }
      final writes = _run(times, const Duration(hours: 1), events: events);
      most = max(most, writes.length);
    }
    // ignore: avoid_print
    print('at most $most writes');
    expect(most, inInclusiveRange(10, 30));
  });
}
