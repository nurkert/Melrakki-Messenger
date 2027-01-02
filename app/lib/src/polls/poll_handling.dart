// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../media/file_sending.dart';
import '../messages/poll_view.dart';
import 'end_poll_dialog.dart';
import 'poll_dialog.dart';
import 'poll_drafts.dart';
import 'poll_texts.dart';
import 'votes_dialog.dart';

/// What can be done with polls in a conversation: from the clip, in the card and
/// from the menu of a message.
mixin PollHandling<T extends ConsumerStatefulWidget> on FileSending<T> {
  /// The answer that the keyboard is at, in the poll with this key.
  ({String key, int at})? _answer;

  // Each can be about a chat whose messages stand in the one that is open.
  TimelineView _viewOf(String? chat) =>
      ref.read(timelineProvider(chat ?? chatId));

  /// Whether a new poll can go where the field writes to.
  bool canStartPoll(TimelineView view) =>
      canAttach(view) && view.state.rights.canStartPoll;

  /// For the menu of the clip. Null where the chat takes no polls.
  AppContextMenuEntry? pollSource(AppLocalizations texts) =>
      !canStartPoll(_viewOf(null))
      ? null
      : AppContextMenuEntry(
          ref.read(pollDraftsProvider).of(chatId) == null
              ? texts.actionNewPoll
              : texts.pollContinue,
          AppIcons.poll,
          startPoll,
        );

  void startPoll() => unawaited(_openForm());

  void changePoll(Message message, {String? chat}) {
    final id = chat ?? chatId;
    final barrier = message.delivery == Delivery.failed
        ? null
        : ref
              .read(timelineProvider(id).notifier)
              .polls
              ?.changeBarrier(message.id);
    if (barrier == null) {
      return unawaited(_openForm(changes: message.key, chat: id));
    }
    if (barrier != PollBarrier.unknown) {
      // Nobody could get at it any more.
      ref.read(pollDraftsProvider).keep(id, null, changes: message.key);
    }
    // Only now, or a hidden poll would tell its author that somebody voted.
    say(AppLocalizations.of(context).pollBarrierOf(barrier));
  }

  Future<void> _openForm({String? changes, String? chat}) async {
    final id = chat ?? chatId;
    final drafts = ref.read(pollDraftsProvider);
    final texts = AppLocalizations.of(context);
    final discarded = await showAppDialog<PollDraft>(
      context,
      closeLabel: texts.close,
      builder: (_) => PollDialog(
        chatId: id,
        to: chatName,
        changes: changes,
        onStored: () {
          if (mounted && id == chatId) onStored();
        },
      ),
    );
    if (!mounted) return;
    void open() {
      say(null);
      unawaited(_openForm(changes: changes, chat: id));
    }

    if (discarded != null) {
      say(
        texts.pollDiscarded,
        isFragile: false,
        undo: () {
          drafts.keep(id, discarded, changes: changes);
          open();
        },
      );
    } else if (drafts.of(id, changes: changes) != null) {
      say(texts.pollKept, way: (label: texts.pollKeptGo, go: open));
    }
  }

  /// How the card of the poll [message] reacts. Null for everything else.
  PollWays? pollWays(TimelineView view, Message message) =>
      message.content is! PollContent
      ? null
      : (
          canVote: view.canVote(message),
          lacksRight:
              view.state.isMember &&
              !(view.state.rights.canVote && view.abilities.poll.works),
          answer: _answer?.key == message.key ? _answer!.at : null,
        );

  /// Chooses an answer, or takes it back.
  void chooseAnswer(Message message, String optionId, {String? chat}) {
    // It may have changed since the card was built.
    final view = _viewOf(chat);
    final now = view.find(message.key);
    final poll = now?.content;
    if (now == null || poll is! PollContent || !view.canVote(now)) return;
    final own = poll.tally?.ownOptionIds ?? const <String>{};
    final isOwn = own.contains(optionId);
    if (!isOwn && poll.choices > 1 && own.length >= poll.choices) {
      return say(AppLocalizations.of(context).pollChoicesFull(poll.choices));
    }
    _vote(
      now,
      isOwn
          ? own.difference({optionId})
          : {if (poll.choices > 1) ...own, optionId},
      chat,
    );
  }

  void _vote(Message message, Set<String> optionIds, String? chat) => unawaited(
    ref
        .read(timelineProvider(chat ?? chatId).notifier)
        .vote(message.id, optionIds),
  );

  void showVotes(Message message, {String? chat}) =>
      _open(VotesDialog(chatId: chat ?? chatId, messageKey: message.key));

  void _open(Widget dialog) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    ),
  );

  // The keyboard goes to the message first, and with the arrows on to its
  // answers.

  /// The answer [by] places further in the poll with [key]. Up from the first
  /// one leads back to the message. False for everything else.
  bool stepAnswer(String key, int by, {String? chat}) {
    final view = _viewOf(chat);
    final message = view.find(key);
    final poll = message?.content;
    if (poll is! PollContent || !view.canVote(message!)) return false;
    final before = _answer?.key == key ? _answer!.at : -1;
    final at = (before + by).clamp(-1, poll.options.length - 1);
    if (at != before) {
      setState(() => _answer = at < 0 ? null : (key: key, at: at));
    }
    return before >= 0 || at >= 0;
  }

  /// Whether Enter or the space bar was about an answer.
  bool chooseHere(String key, {String? chat}) {
    final answer = _answer;
    final view = _viewOf(chat);
    final message = view.find(key);
    final poll = message?.content;
    if (answer?.key != key || poll is! PollContent) return false;
    // It can have ended meanwhile, or have fewer answers.
    if (!view.canVote(message!) || answer!.at >= poll.options.length) {
      setState(() => _answer = null);
      return false;
    }
    chooseAnswer(message, poll.options[answer.at].id, chat: chat);
    return true;
  }

  /// The keyboard is at the row with [key] now, null for none.
  void leaveAnswers(String? key) {
    if (_answer?.key != key) _answer = null;
  }

  /// For the menu of a message. [focus] gives the keyboard to its row.
  List<AppContextMenuEntry> pollEntries(
    AppLocalizations texts,
    Message message, {
    required VoidCallback focus,
    required ValueChanged<String> show,
    String? chat,
  }) {
    final view = _viewOf(chat);
    final content = message.content;
    if (content case PollEndedContent(:final pollId, isConfirmed: true)) {
      return [
        AppContextMenuEntry(texts.pollShow, AppIcons.poll, () => show(pollId)),
      ];
    }
    if (content is! PollContent) return const [];
    final isShown = ref.read(shownResultsProvider).contains(message.key);
    final canVote = view.canVote(message);
    return [
      if (canVote && !isTouchPlatform)
        AppContextMenuEntry(texts.pollByKeys, AppIcons.keys, () {
          final own = content.tally?.ownOptionIds ?? const {};
          final at = content.options.indexWhere((o) => own.contains(o.id));
          focus();
          // After the row has the focus.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _answer = (key: message.key, at: at < 0 ? 0 : at));
          });
        }),
      if (canVote && (content.tally?.ownOptionIds.isNotEmpty ?? false))
        AppContextMenuEntry(
          texts.pollTakeBack,
          AppIcons.retry,
          () => _vote(message, const {}, chat),
        ),
      if (canShowResult(content, isShown: isShown))
        AppContextMenuEntry(
          texts.pollShowResult,
          AppIcons.eye,
          () => ref.read(shownResultsProvider.notifier).show(message.key),
        ),
      if (hasVotesToShow(content, isShown: isShown))
        AppContextMenuEntry(
          texts.pollShowVotes,
          AppIcons.group,
          () => showVotes(message, chat: chat),
        ),
      if (view.canChangePoll(message))
        AppContextMenuEntry(
          texts.pollChange,
          AppIcons.edit,
          () => changePoll(message, chat: chat),
        ),
      if (view.canEndPoll(message))
        AppContextMenuEntry(
          texts.pollEnd,
          AppIcons.check,
          () => _open(
            EndPollDialog(chatId: chat ?? chatId, messageKey: message.key),
          ),
        ),
    ];
  }
}
