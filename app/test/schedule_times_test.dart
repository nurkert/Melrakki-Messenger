// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The moments that are offered to send a message later.
import 'dart:math';

import 'package:app/src/scheduled/schedule_times.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Both change their clocks in 2027.
final _berlin = LocalZone(
  (time) => Duration(
    hours:
        time.isBefore(DateTime.utc(2027, 3, 28, 1)) ||
            !time.isBefore(DateTime.utc(2027, 10, 31, 1))
        ? 1
        : 2,
  ),
);
final _newYork = LocalZone(
  (time) => Duration(
    hours:
        time.isBefore(DateTime.utc(2027, 3, 14, 7)) ||
            !time.isBefore(DateTime.utc(2027, 11, 7, 6))
        ? -5
        : -4,
  ),
);

const _long = Duration(days: 90);

void main() {
  /// What is offered in Berlin on a day of January 2027, of which the 4th is a
  /// Monday.
  List<String> offered(
    int day,
    int hour,
    int minute, {
    Duration longest = _long,
    DateTime Function(DateTime)? free,
  }) {
    final now = _berlin.find(CalendarDay(2027, 1, day), (
      hour: hour,
      minute: minute,
    )).time;
    return [
      for (final (:hint, :time) in proposalsAt(
        now,
        longest: longest,
        free: free ?? (wish) => wish,
        zone: _berlin,
      ))
        () {
          final (day, clock) = _berlin.read(time);
          return '${hint.name} ${day.day} ${clock.hour}:${clock.minute}';
        }(),
    ];
  }

  test('are three that lie ahead, the next one first', () {
    expect(offered(6, 14, 31), [
      'evening 6 18:0',
      'tomorrowMorning 7 9:0',
      'monday 11 9:0',
    ]);
    // Of the night somebody means the morning of the same day.
    expect(offered(6, 0, 10), [
      'thisMorning 6 9:0',
      'evening 6 18:0',
      'tomorrowMorning 7 9:0',
    ]);
  });

  test('leave out what is over, up to the last minute', () {
    expect(offered(6, 17, 59).first, 'evening 6 18:0');
    expect(offered(6, 18, 0).first, 'tomorrowMorning 7 9:0');
    expect(offered(6, 8, 59).first, 'thisMorning 6 9:0');
    expect(offered(6, 9, 0).first, 'evening 6 18:0');
  });

  test('name no moment twice', () {
    // On a Sunday tomorrow is Monday, and on a Monday it is the next one.
    expect(offered(10, 20, 0), ['tomorrowMorning 11 9:0']);
    expect(offered(11, 20, 0), ['tomorrowMorning 12 9:0', 'monday 18 9:0']);
  });

  test('end where the server does', () {
    expect(offered(6, 14, 31, longest: const Duration(hours: 5)), [
      'evening 6 18:0',
    ]);
    expect(offered(6, 14, 31, longest: const Duration(hours: 2)), isEmpty);
  });

  test('go on to the next minute with room for one more', () {
    DateTime after(DateTime wish) => wish.add(const Duration(minutes: 2));
    expect(offered(6, 14, 31, free: after).first, 'evening 6 18:2');
    // Some seconds later in the same minute is the same time.
    DateTime behind(DateTime wish) => wish.add(const Duration(seconds: 8));
    expect(offered(6, 14, 31, free: behind).first, 'evening 6 18:0');
  });

  test('are right around both changes of the clock', () {
    for (final (zone, day) in [
      (_berlin, CalendarDay(2027, 3, 27)),
      (_berlin, CalendarDay(2027, 10, 30)),
      (_newYork, CalendarDay(2027, 3, 13)),
      (_newYork, CalendarDay(2027, 11, 6)),
    ]) {
      final now = zone.find(day, (hour: 20, minute: 0)).time;
      final next = proposalsAt(
        now,
        longest: _long,
        free: (wish) => wish,
        zone: zone,
      ).first.time;
      expect(zone.read(next), (day.addDays(1), (hour: 9, minute: 0)));
      expect(next.difference(now).inHours, isNot(13), reason: '$day');
    }
  });

  test('never lie in the past, at any moment of a year', () {
    final random = Random(31);
    final start = DateTime.utc(2027);
    for (var i = 0; i < 20000; i++) {
      final now = start.add(Duration(seconds: random.nextInt(366 * 86400)));
      final zone = random.nextBool() ? _berlin : _newYork;
      final times = [
        for (final moment in proposalsAt(
          now,
          longest: _long,
          free: (wish) => wish,
          zone: zone,
        ))
          moment.time,
      ];
      expect(times.length, inInclusiveRange(1, 3));
      var last = now.add(const Duration(seconds: 59));
      for (final time in times) {
        expect(time.isAfter(last), isTrue, reason: '$now $times');
        last = time;
      }
    }
  });
}
