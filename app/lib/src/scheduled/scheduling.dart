// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../media/file_sending.dart';
import '../shared/failure_text.dart';
import 'schedule_dialog.dart';
import 'schedule_texts.dart';
import 'scheduled_dialog.dart';
import 'scheduled_providers.dart';
import 'taking_back.dart';

/// Sends the text of the field later.
mixin Scheduling<T extends ConsumerStatefulWidget> on FileSending<T> {
  /// Whether something new can be sent later from here. While a message is
  /// changed that is not so: a change cannot wait.
  bool canSchedule(TimelineView view) {
    final target = drafts.targetOf(chatId);
    return ref.read(scheduleLimitsProvider) != null &&
        canAttach(view) &&
        (target == null || view.find(target.messageId) != null);
  }

  /// For the menu of the clip, so that a long press is not the only way.
  AppContextMenuEntry? scheduleSource(AppLocalizations texts) =>
      !canSchedule(ref.read(timelineProvider(chatId)))
      ? null
      : AppContextMenuEntry(
          texts.actionScheduleMessage,
          AppIcons.clock,
          schedule,
        );

  void openSendMenu(Rect place) {
    final texts = AppLocalizations.of(context);
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.scheduleMenu,
        closeLabel: texts.close,
        entries: [?scheduleSource(texts)],
      ),
    );
  }

  void showScheduled() => unawaited(openScheduled(context, chatId: chatId));

  void schedule() {
    final texts = AppLocalizations.of(context);
    if (drafts.of(chatId).trim().isEmpty) {
      say(texts.scheduleNeedsText);
      return composerFocus.requestFocus();
    }
    final name = chatName;
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (_) => ScheduleDialog(
          chatId: chatId,
          to: (context, ref) {
            final lanes = ref.watch(lanesProvider(chatId));
            return AppLocalizations.of(context)
                .goesTo(context, name, lanes, lanes.selected?.threadId);
          },
          onTime: _schedule,
        ),
      ),
    );
  }

  Future<AccountException?> _schedule(DateTime time) async {
    // This view may be gone when it is stored.
    final drafts = this.drafts;
    final scheduled = ref.read(accountProvider).scheduled;
    final answered = drafts.targetOf(chatId);
    // The thread can have been closed while somebody chose.
    if (answered?.use == DraftUse.edit ||
        ref.read(lanesProvider(chatId)).block != null) {
      return const AccountException(AccountFailure.wrongState);
    }
    final text = drafts.of(chatId);
    final target = drafts.sendTargetOf(chatId);
    var id = '';
    final problem = await problemIn(
      () async =>
          id = await scheduled.add(chatId, time, text.trim(), target: target),
    );
    if (problem != null) return problem;
    drafts.onSent(chatId, text, answered);
    if (!mounted) return null;
    var isTakenBack = false;
    final stored = scheduled.all.where((m) => m.id == id).firstOrNull;
    say(
      AppLocalizations.of(context).scheduledFor(
        AppLocalizations.of(
          context,
        ).ahead(context, stored?.time ?? time, ref.read(serverClockProvider)()),
      ),
      isFragile: false,
      undo: () {
        if (isTakenBack) return;
        isTakenBack = true;
        unawaited(_undo(id, text.trim(), target));
      },
    );
    return null;
  }

  Future<void> _undo(String id, String text, SendTarget target) async {
    say(null);
    final scheduled = ref.read(accountProvider).scheduled;
    final (:end, :problem) = await takeBackScheduled(
      scheduled,
      drafts,
      id,
      chatId: chatId,
      text: text,
      target: target,
    );
    if (!mounted) return;
    final texts = AppLocalizations.of(context);
    switch (end) {
      case TakenBack.done:
        // The text says it itself, where it can be seen.
        if (drafts.targetOf(chatId)?.use == DraftUse.edit) {
          say(texts.takenBack(end, drafts, chatId));
        }
      case TakenBack.unsure:
        say(texts.takenBack(end, drafts, chatId));
      case TakenBack.failed:
        return say(
          problem!.failure == AccountFailure.wrongState
              ? texts.whyNot(scheduled.all.where((m) => m.id == id).firstOrNull)
              : texts.problem(problem),
        );
    }
    composerFocus.requestFocus();
  }
}
