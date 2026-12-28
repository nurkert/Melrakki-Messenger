// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart' show VoiceRecording;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../media/chosen_files.dart';
import '../media/file_sending.dart';
import '../media/recording.dart';
import '../media/send_dialog.dart' show ScheduleFiles;
import '../shared/failure_text.dart';
import 'schedule_dialog.dart';
import 'schedule_texts.dart';
import 'scheduled_dialog.dart';
import 'scheduled_providers.dart';
import 'taking_back.dart';

/// Sends the text of the field, chosen files or a recording later.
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

  /// Says why [text] cannot go out yet, if the message that it comes from can
  /// still go out by itself. Null if it can.
  @override
  Future<String?> whyHeld(String text) async {
    final held = await ref
        .read(takingBackProvider)
        .holds(ref.read(accountProvider).scheduled, chatId, text);
    if (held == null || !mounted) return null;
    final texts = AppLocalizations.of(context);
    return held == TakenBack.failed
        ? texts.scheduledTooLate
        : texts.scheduledUnsure;
  }

  /// The same for the recording above the field, see
  /// [ComposerActions.whyVoiceHeld].
  Future<String?> whyVoiceHeld() async {
    final held = await ref
        .read(takingBackProvider)
        .holds(ref.read(accountProvider).scheduled, chatId, null);
    if (held == null || !mounted) return null;
    final texts = AppLocalizations.of(context);
    return held == TakenBack.failed
        ? texts.scheduledTooLate
        : texts.scheduledFilesUnsure;
  }

  void schedule() => unawaited(_openSchedule());

  Future<void> _openSchedule() async {
    final texts = AppLocalizations.of(context);
    final text = drafts.of(chatId);
    final recording = ref.read(recordingProvider);
    final isLive = recording.live?.chatId == chatId;
    final isVoice =
        isLive || text.trim().isEmpty && recording.kept.containsKey(chatId);
    if (!isVoice && text.trim().isEmpty) {
      say(texts.scheduleNeedsText);
      return composerFocus.requestFocus();
    }
    if (isLive) {
      // Nothing more is recorded while somebody chooses.
      ref.read(recordingProvider.notifier)
        ..lock()
        ..pause();
    }
    if (!isLive) {
      final held = await (isVoice ? whyVoiceHeld() : whyHeld(text));
      if (!mounted) return;
      if (held != null) return say(held);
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
          onTime: isVoice ? _scheduleVoice : _schedule,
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
    _sayScheduled(id, time, () => _undo(id, text.trim(), target));
    return null;
  }

  void _sayScheduled(String id, DateTime time, Future<void> Function() undo) {
    if (!mounted) return;
    var isTakenBack = false;
    final stored = ref
        .read(accountProvider)
        .scheduled
        .all
        .where((m) => m.id == id)
        .firstOrNull;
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
        unawaited(undo());
      },
    );
  }

  @override
  ScheduleFiles? get laterFiles =>
      canSchedule(ref.read(timelineProvider(chatId))) ? _scheduleFiles : null;

  Future<AccountException?> _scheduleFiles(
    List<NewAttachment> files,
    String caption,
    Destination to,
    DateTime time,
    ChosenFiles chosen,
  ) async {
    // This view may be gone when they are stored.
    final drafts = this.drafts;
    final scheduled = ref.read(accountProvider).scheduled;
    var ids = const <String>[];
    final problem = await problemIn(
      () async => ids = await scheduled.addFiles(
        chatId,
        time,
        files,
        target: to.target,
      ),
    );
    if (problem != null) return problem;
    drafts.onSent(chatId, caption, to.answer);
    _sayScheduled(
      ids.first,
      time,
      () => _undoFiles(ids, chosen, caption.trim(), to.target),
    );
    return null;
  }

  /// Shows the files again as they were chosen, once none of them can go out by
  /// itself any more.
  Future<void> _undoFiles(
    List<String> ids,
    ChosenFiles chosen,
    String caption,
    SendTarget target,
  ) async {
    say(null);
    // This view may be gone meanwhile.
    final (drafts, waiting) = (this.drafts, waitingFiles);
    final (:kept, :problem) = await _cancelAll(
      ref.read(accountProvider).scheduled,
      ids,
    );
    final back = chosen.without([
      for (final (i, file) in chosen.files.indexed)
        if (kept.contains(ids[i])) file,
    ]);
    void show() {
      if (caption.isNotEmpty && !kept.contains(ids.first)) {
        drafts.bringBack(chatId, caption, target).ignore();
      }
      final others = waiting.of(back.userId, chatId);
      // Somebody can have chosen more while the server was asked.
      others == null
          ? waiting.change(back)
          : waiting.put(back.userId, chatId, PickedFiles(back.files));
    }

    // Without this view nobody could say that they are to be had again.
    if (problem == null || !mounted) return show();
    final texts = AppLocalizations.of(context);
    _sayNotCancelled(
      problem,
      way: back.files.isEmpty
          ? null
          : (
              label: texts.scheduledFilesAgain,
              go: () {
                say(null);
                show();
              },
            ),
    );
  }

  void _sayNotCancelled(
    AccountException problem, {
    ({String label, VoidCallback go})? way,
  }) {
    final texts = AppLocalizations.of(context);
    say(switch (problem.failure) {
      AccountFailure.unreachable => texts.scheduledFilesUnsure,
      AccountFailure.wrongState => texts.scheduledTooLate,
      _ => texts.problem(problem),
    }, way: way);
  }

  /// Cancels [ids], and returns those that were not cancelled, with the reason.
  static Future<({Set<String> kept, AccountException? problem})> _cancelAll(
    ScheduledMessages scheduled,
    List<String> ids,
  ) async {
    final kept = <String>{};
    AccountException? why;
    for (final id in ids) {
      final problem = await problemIn(() => scheduled.cancel(id));
      if (problem == null) continue;
      kept.add(id);
      why ??= problem;
    }
    return (kept: kept, problem: why);
  }

  Future<AccountException?> _scheduleVoice(DateTime time) async {
    final recording = ref.read(recordingProvider.notifier);
    final scheduled = ref.read(accountProvider).scheduled;
    AccountException? problem;
    var id = '';
    VoiceRecording? voice;
    final isStored = await recording.send(
      chatId,
      name: AppLocalizations.of(context).attachmentVoice,
      store: (file, to, recorded) async {
        voice = recorded;
        problem = await problemIn(
          () async => id = (await scheduled.addFiles(chatId, time, [
            file,
          ], target: to.target)).first,
        );
        if (problem == null) drafts.onSent(chatId, '', to.answer);
        return problem == null;
      },
    );
    if (isStored != true) {
      return problem ?? const AccountException(AccountFailure.wrongState);
    }
    _sayScheduled(id, time, () => _undoVoice(id, voice!));
    return null;
  }

  /// The recording is nowhere else, so it is stored before it is cancelled.
  Future<void> _undoVoice(String id, VoiceRecording voice) async {
    say(null);
    // This view may be gone meanwhile.
    final scheduled = ref.read(accountProvider).scheduled;
    final recording = ref.read(recordingProvider.notifier);
    // Before it stands above the field: until the server has answered, it could
    // be there twice.
    final end = Completer<TakenBack>();
    ref.read(takingBackProvider).begin(chatId, id, end.future, isVoice: true);
    final takeOut = await recording.restore(chatId, voice);
    if (takeOut == null) {
      end.complete(TakenBack.done);
      // Another one has taken its place meanwhile. It stays scheduled.
      return mounted ? showScheduled() : null;
    }
    final (kept: _, :problem) = await _cancelAll(scheduled, [id]);
    if (problem == null) return end.complete(TakenBack.done);
    final isUnsure = problem.failure == AccountFailure.unreachable;
    if (!isUnsure) takeOut();
    end.complete(isUnsure ? TakenBack.unsure : TakenBack.failed);
    if (mounted) _sayNotCancelled(problem);
  }

  Future<void> _undo(String id, String text, SendTarget target) async {
    say(null);
    final scheduled = ref.read(accountProvider).scheduled;
    final (:end, :problem) = await takeBackScheduled(
      scheduled,
      drafts,
      id,
      takingBack: ref.read(takingBackProvider),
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
