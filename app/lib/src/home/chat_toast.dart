// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/partings.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// What was just done with a chat, and the way back.
class ChatToastView extends ConsumerWidget {
  const ChatToastView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final toast = ref.watch(chatToastProvider);
    if (toast == null) return const SizedBox();
    void act() => unawaited(ref.read(chatToastProvider.notifier).act());
    final person = switch (toast.person) {
      final person? => texts.person(person),
      null => '',
    };
    final canUndo = switch (toast.note) {
      ChatNote.declined ||
      ChatNote.failed ||
      ChatNote.notDeleted ||
      ChatNote.notLeft ||
      ChatNote.wanted ||
      ChatNote.pinsFull ||
      ChatNote.notPossible => false,
      _ => true,
    };
    return AppActions(
      key: ValueKey(toast),
      handlers: {
        // Neither is a way back.
        if (canUndo) AppAction.undo: act,
      },
      child: AppToast(
        text: switch (toast.note) {
          ChatNote.read => texts.toastRead,
          ChatNote.unread => texts.toastUnread,
          ChatNote.muted => texts.toastMuted,
          ChatNote.unmuted => texts.toastUnmuted,
          ChatNote.onlyMentions => texts.toastUnmutedMentions,
          ChatNote.pinned => switch (toast.kept) {
            KeptPlace.top => texts.toastPinned,
            KeptPlace.end => texts.toastAtEnd,
          },
          ChatNote.unpinned => switch (toast.kept) {
            KeptPlace.top => texts.toastUnpinned,
            KeptPlace.end => texts.toastNotAtEnd,
          },
          ChatNote.quiet => switch (toast.chat!.bridge?.name) {
            final service? => texts.toastQuietOf(foreignName(service)),
            null => texts.toastQuiet,
          },
          ChatNote.notQuiet => texts.toastNotQuiet,
          ChatNote.pinMoved => texts.toastPinMoved(
            toast.place!.place,
            toast.place!.count,
          ),
          ChatNote.pinsFull => switch (toast.kept) {
            KeptPlace.top => texts.toastPinsFull(mostPins),
            KeptPlace.end => texts.toastEndsFull(mostPins),
          },
          ChatNote.declined => texts.toastDeclined,
          ChatNote.ignored => texts.toastIgnored(person),
          ChatNote.notDeleted => texts.deleteFailed,
          ChatNote.leaving => texts.leaving(
            ref.watch(partingsProvider).values.where((p) => !p.isSent),
          ),
          ChatNote.notLeft => texts.notLeft(
            texts.shortChatName(toast.chat!),
            texts.problem(toast.problem!),
          ),
          ChatNote.wanted => texts.wantedChat(texts.shortChatName(toast.chat!)),
          ChatNote.hidden => [
            switch (toast.chat!.bridge?.name) {
              final service? => texts.hiddenOf(
                texts.shortChatName(toast.chat!),
                service,
              ),
              null => texts.hidden(texts.shortChatName(toast.chat!)),
            },
            if (toast.hasScheduled) texts.hiddenScheduled,
          ].join(' '),
          ChatNote.joined => texts.toastJoined(
            texts.shortChatName(toast.chat!),
          ),
          ChatNote.separated => texts.toastSeparated(
            texts.shortChatName(toast.chat!),
          ),
          ChatNote.named => texts.mailRenamed(texts.shortChatName(toast.chat!)),
          ChatNote.unnamed => texts.renamedBack(
            texts.shortChatName(toast.chat!),
          ),
          ChatNote.notPossible => texts.notPossible,
          ChatNote.failed => texts.problem(toast.problem!),
        },
        actionLabel: switch (toast.note) {
          ChatNote.declined => texts.toastIgnore,
          ChatNote.failed ||
          ChatNote.notDeleted ||
          ChatNote.notLeft ||
          ChatNote.wanted ||
          ChatNote.pinsFull ||
          ChatNote.notPossible => texts.close,
          _ => texts.undo,
        },
        shortcut: isTouchPlatform || !canUndo
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: act,
      ),
    );
  }
}

extension PartingTexts on AppLocalizations {
  /// Somebody else may have chosen it, and the rest has to be seen too.
  String shortChatName(Chat chat) => cleanName(chatName(chat), longest: 40);

  /// What is about to happen, and what cannot be undone about it.
  String leaving(Iterable<Parting> partings) {
    final all = partings.toList();
    if (all.isEmpty) return '';
    if (all.length > 1) {
      return [
        leavingMany(all.length),
        if (all.any((p) => p.successor == Successor.asking))
          leavingAsks
        else if (all.any((p) => p.successor == Successor.none))
          leavingManyLast
        else if (all.any((p) => p.successor == Successor.unknown))
          leavingUnknown,
        if (all.any((p) => !p.canComeBack)) leavingManyDoor,
        if (all.any((p) => p.losesUnsent)) leavingUnsent,
      ].join(' ');
    }
    final Parting(:chat, :successor, :canComeBack) = all.single;
    final name = shortChatName(chat);
    final unsent = all.single.losesUnsent ? leavingUnsent : null;
    final elsewhere = switch (chat.bridge?.name) {
      null => null,
      final service => leavingService(foreignName(service)),
    };
    if (chat.isDirect) {
      return [deleting(name), ?elsewhere, ?unsent].join(' ');
    }
    return [
      leavingGroup(name),
      ?elsewhere,
      ?switch (successor) {
        Successor.exists => null,
        Successor.asking => leavingAsks,
        Successor.none => leavingLast,
        Successor.unknown => leavingUnknown,
      },
      if (!canComeBack) leavingDoor,
      ?unsent,
    ].join(' ');
  }
}
