// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'schedule_times.dart';

/// Moments ahead, and what became of a scheduled message, in words.
extension ScheduleTexts on AppLocalizations {
  String proposal(ScheduleHint hint) => switch (hint) {
    ScheduleHint.thisMorning => scheduleThisMorning,
    ScheduleHint.evening => scheduleEvening,
    ScheduleHint.tomorrowMorning => scheduleTomorrowMorning,
    ScheduleHint.monday => scheduleMonday,
  };

  /// Inside a sentence: "tomorrow, 09:00". One that is over has its day as a
  /// message in the chat would.
  String ahead(BuildContext context, DateTime time, DateTime now) {
    final (day, _) = LocalZone.system.read(time);
    final (today, _) = LocalZone.system.read(now);
    final date = switch (day.daysSince(today)) {
      < 0 => this.day(time, now),
      0 => scheduleToday,
      1 => scheduleTomorrow,
      < DateTime.daysPerWeek => DateFormat.EEEE(localeName).format(day.asUtc),
      _ when day.year == today.year => DateFormat.MMMEd(
        localeName,
      ).format(day.asUtc),
      _ => DateFormat.yMMMEd(localeName).format(day.asUtc),
    };
    return '$date, ${clock(context, time)}';
  }

  /// The same alone on its line.
  String aheadAlone(BuildContext context, DateTime time, DateTime now) =>
      toBeginningOfSentenceCase(ahead(context, time, now), localeName);

  /// With the date, to compare it with a calendar.
  String dated(BuildContext context, DateTime time) {
    final (day, _) = LocalZone.system.read(time);
    return '${DateFormat.MMMEd(localeName).format(day.asUtc)}, '
        '${clock(context, time)}';
  }

  /// That the clocks here show another time for [message] than those with which
  /// it was chosen. Null if they do not.
  String? otherZone(BuildContext context, ScheduledMessage message) {
    final chosen = message.chosenOffset;
    final time = message.time;
    if (chosen == null || chosen == LocalZone.system.offsetAt(time)) {
      return null;
    }
    // A date format writes the numbers it gets, whatever the zone is.
    final there = time.toUtc().add(chosen);
    final here = CalendarDay.of(time.toLocal());
    final format = countsTo24(context)
        ? DateFormat.Hm(localeName)
        : DateFormat.jm(localeName);
    return scheduledZone(
      [
        if (CalendarDay.of(there) != here)
          DateFormat.MMMEd(localeName).format(there),
        format.format(there),
      ].join(', '),
      clock(context, time),
    );
  }

  /// What [message] says, for a list. That it cannot be read is said as well.
  String scheduledContent(ScheduledMessage message) =>
      switch (message.content) {
        null => scheduledUnreadable,
        final content => this.content(content),
      };

  /// A few words where something is not as it should be. Null while it simply
  /// waits.
  String? scheduledShort(ScheduledMessage message) => switch (message.state) {
    ScheduleState.waitingForServer => scheduledShortWaits,
    ScheduleState.scheduled =>
      message.isStillPlain ? scheduledShortPlain : null,
    ScheduleState.unclear => scheduledShortUnclear,
    ScheduleState.replacing => scheduledShortReplacing,
    ScheduleState.sending => scheduledShortSending,
    ScheduleState.cancelling => scheduledShortCancelling,
    ScheduleState.checking => scheduledShortChecking,
    ScheduleState.missed => scheduledShortMissed,
    ScheduleState.notSent when message.isChangeLost => scheduledShortChangeLost,
    ScheduleState.notSent
        when message.problem?.failure == AccountFailure.unreachable =>
      scheduledShortUnknown,
    ScheduleState.notSent => scheduledShortMissed,
    ScheduleState.gone => scheduledShortGone,
    ScheduleState.sentEarly => scheduledShortEarly,
  };

  /// The same in full, and no more than is known. Null while it simply waits.
  String? scheduledState(ScheduledMessage message) => switch (message.state) {
    ScheduleState.waitingForServer => [
      message.content is AttachmentContent && message.problem == null
          ? scheduledStateUploading
          : scheduledStateWaits,
      if (message.problem case final why?) problem(why),
    ].join(' '),
    ScheduleState.scheduled => null,
    ScheduleState.unclear => scheduledStateUnclear,
    ScheduleState.replacing => scheduledStateReplacing,
    ScheduleState.sending => scheduledStateSending,
    ScheduleState.cancelling => scheduledStateCancelling,
    ScheduleState.checking => scheduledStateChecking,
    ScheduleState.missed => scheduledStateMissed,
    ScheduleState.notSent when message.isChangeLost => scheduledStateChangeLost,
    ScheduleState.notSent
        when message.content is AttachmentContent &&
            message.problem?.reason == RefusalReason.tooLong =>
      scheduledStateTooLarge,
    ScheduleState.notSent => _whyNotSent(message.problem),
    ScheduleState.gone => scheduledStateGone,
    ScheduleState.sentEarly => scheduledStateEarly,
  };

  String _whyNotSent(AccountException? problem) => switch (problem) {
    null => scheduledStateNotSent,
    AccountException(failure: AccountFailure.unreachable) =>
      scheduledStateUnknown,
    AccountException(failure: AccountFailure.identityChanged) =>
      scheduledStateIdentity,
    AccountException(reason: RefusalReason.notAllowed) => scheduledStateNoRight,
    AccountException(reason: RefusalReason.notFound) => scheduledStateNoChat,
    AccountException(failure: AccountFailure.refused, reason: null) =>
      scheduledStateRefused,
    _ => '$scheduledStateRefused ${this.problem(problem)}',
  };

  /// Why nothing could be done to [now], as it is after that. Null if it does not
  /// wait any more.
  String whyNot(ScheduledMessage? now) => switch (now?.state) {
    // Without a list nobody can say whether the server has it.
    ScheduleState.waitingForServer ||
    ScheduleState.unclear => scheduledStateUnclear,
    _ => scheduledTooLate,
  };

  /// For whom [message] was not encrypted as it would be now, a sentence for
  /// each reason.
  List<String> stale(ScheduledMessage message) => [
    for (final reason in StaleReason.values)
      if ([
            for (final stale in message.staleRecipients)
              if (stale.reason == reason) stale.person,
          ]
          case final people when people.isNotEmpty)
        switch (reason) {
          StaleReason.identityChanged => scheduledStaleIdentity(
            personNames(people),
          ),
          StaleReason.joined => scheduledStaleJoined(personNames(people)),
          StaleReason.left => scheduledStaleLeft(personNames(people)),
          StaleReason.newDevice => scheduledStaleDevice(personNames(people)),
        },
  ];
}
