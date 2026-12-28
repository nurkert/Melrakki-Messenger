// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// How far ahead a message has to be scheduled at least. The field for the time
/// knows only whole minutes.
const leastAhead = Duration(minutes: 1);

/// A server that keeps messages for less than this means it for calls.
const leastSupport = Duration(hours: 1);

/// How a moment that is offered is called.
enum ScheduleHint { thisMorning, evening, tomorrowMorning, monday }

typedef ScheduleProposal = ({ScheduleHint hint, DateTime time});

const _morning = (hour: 9, minute: 0);
const _evening = (hour: 18, minute: 0);

/// At most three moments that people often mean, the next one first. None of
/// them is over at [now] or further away than [longest].
///
/// [free] gives the next time at which the server takes one more message.
List<ScheduleProposal> proposalsAt(
  DateTime now, {
  required Duration longest,
  required DateTime Function(DateTime wish) free,
  LocalZone zone = LocalZone.system,
}) {
  final (today, _) = zone.read(now);
  final monday = today.addDays(DateTime.daysPerWeek + 1 - today.weekday);
  final found = <ScheduleProposal>[];
  for (final (hint, day, clock) in [
    (ScheduleHint.thisMorning, today, _morning),
    (ScheduleHint.evening, today, _evening),
    (ScheduleHint.tomorrowMorning, today.addDays(1), _morning),
    (ScheduleHint.monday, monday, _morning),
  ]) {
    final time = freeMinute(zone.find(day, clock).time, free);
    if (isAhead(time, now, longest) &&
        // On a Sunday tomorrow is Monday.
        !found.any((other) => other.time == time)) {
      found.add((hint: hint, time: time));
    }
  }
  return found.take(3).toList();
}

/// Whether a message can be scheduled for [time] at [now].
bool isAhead(DateTime time, DateTime now, Duration longest) =>
    !time.isBefore(now.add(leastAhead)) && !time.isAfter(now.add(longest));

/// Whether messages that go out at [times], one after the other, need more than
/// one minute.
bool needsMinutes(List<DateTime> times) =>
    times.last.difference(times.first) >= const Duration(minutes: 1);

/// [wish], or the next minute in which there is room for one more. Within a
/// minute the seconds are a matter of the account.
DateTime freeMinute(DateTime wish, DateTime Function(DateTime wish) free) {
  final next = free(wish);
  return next.difference(wish) < const Duration(minutes: 1)
      ? wish
      : next.toLocal();
}
