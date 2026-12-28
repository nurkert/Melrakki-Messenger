// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/composer_bars.dart';
import '../lanes/lanes_controller.dart';
import 'every_minute.dart';
import 'schedule_texts.dart';
import 'scheduled_dialog.dart';
import 'scheduled_note.dart';
import 'scheduled_providers.dart';

/// Something is wrong with a scheduled message of this chat. One line that
/// opens the list, where it says what and what can be done.
ComposerBar? scheduledTroubleBar(WidgetRef ref, String chatId) {
  final texts = AppLocalizations.of(ref.context);
  final said = texts.scheduledWarning(
    trouble: _here(ref.watch(scheduledTroubleProvider), chatId),
    plain: _here(ref.watch(scheduledPlainProvider), chatId),
    isShort: true,
  );
  if (said == null) return null;
  final isWide = _isAboveTabs(ref, chatId);
  return (
    rank: BarRank.notSent,
    bar: AppComposerBar(
      id: 'scheduled trouble',
      name: said,
      room: 44,
      warns: true,
      build: (context, {required isTight}) => AppNoticeLine(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        isTight: isTight,
        isWide: isWide,
        text: isTight ? texts.scheduledBarLine : said,
        onPressed: () => unawaited(openScheduled(context, chatId: chatId)),
      ),
    ),
  );
}

/// What goes out later in this chat: how many, and when the next one.
ComposerBar? scheduledBar(WidgetRef ref, String chatId) {
  final waiting = [
    for (final message in _here(ref.watch(scheduledProvider), chatId))
      if (_waits(message)) message,
  ];
  final slow = ref.watch(scheduledUnsureProvider);
  final unsure = _here(
    ref.watch(scheduledProvider),
    chatId,
  ).where((message) => slow.contains(message.id)).firstOrNull;
  if (waiting.isEmpty && unsure == null) return null;
  final isOnline = ref.watch(accountStateProvider) == AccountState.online;
  final isWide = _isAboveTabs(ref, chatId);
  return (
    rank: BarRank.scheduled,
    bar: AppComposerBar(
      id: 'scheduled',
      name: AppLocalizations.of(ref.context).scheduledBarName,
      room: 44,
      build: (context, {required isTight}) => EveryMinute(
        builder: (context, now) => AppNoticeLine(
          icon: AppIcon(AppIcons.clock),
          isTight: isTight,
          isWide: isWide,
          text: isTight
              // Beside the clock that is enough.
              ? unsure != null
                    ? AppLocalizations.of(context).scheduledShortCancelling
                    : AppLocalizations.of(context)
                          .aheadAlone(context, waiting.first.time, now)
              : unsure != null
              // Its text is in the field, and it can go out all the same.
              ? AppLocalizations.of(context).scheduledStripCancelling(
                  AppLocalizations.of(context).ahead(context, unsure.time, now),
                )
              : _line(context, waiting, now, isOnline: isOnline),
          onPressed: () => unawaited(openScheduled(context, chatId: chatId)),
        ),
      ),
    ),
  );
}

bool _isAboveTabs(WidgetRef ref, String chatId) =>
    ref.watch(lanesProvider(chatId).select((lanes) => lanes.tabs.isNotEmpty));

List<ScheduledMessage> _here(List<ScheduledMessage> all, String chatId) => [
  for (final message in all)
    if (message.chatId == chatId) message,
];

/// Not once its time has come, or while the user is taking it back.
bool _waits(ScheduledMessage message) => switch (message.state) {
  ScheduleState.waitingForServer ||
  ScheduleState.scheduled ||
  ScheduleState.unclear ||
  ScheduleState.replacing => true,
  _ => false,
};

String _line(
  BuildContext context,
  List<ScheduledMessage> waiting,
  DateTime now, {
  required bool isOnline,
}) {
  final texts = AppLocalizations.of(context);
  final next = waiting.first;
  final when = texts.ahead(context, next.time, now);
  // With a connection it takes a second or two, and nobody has to know.
  if (next.state == ScheduleState.waitingForServer &&
      (!isOnline || next.problem != null)) {
    return texts.scheduledStripWaits(when);
  }
  // A file can take longer, and the app has to stay open for it.
  final sending = waiting
      .where(
        (message) =>
            message.state == ScheduleState.waitingForServer &&
            message.content is AttachmentContent,
      )
      .firstOrNull;
  if (sending != null) {
    return texts.scheduledStripWaits(texts.ahead(context, sending.time, now));
  }
  final line = texts.scheduledStrip(waiting.length, when);
  return waiting.any((message) => message.staleRecipients.isNotEmpty)
      ? texts.scheduledStripOld(line)
      : line;
}
