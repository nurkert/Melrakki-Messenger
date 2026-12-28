// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/drafts.dart';
import '../chats/session_providers.dart';

/// How taking a scheduled message back ended.
enum TakenBack {
  /// It does not go out.
  done,

  /// The server did not say, so it can still go out.
  unsure,

  /// It is as it was, or it was sent.
  failed,
}

/// What is being taken back, as long as the app is unlocked.
final takingBackProvider = Provider<TakingBack>((ref) {
  ref.watch(userIdProvider);
  return TakingBack();
});

/// Keeps a text or a recording that has come back to the field from being sent
/// from there while the scheduled message can still go out by itself.
final class TakingBack {
  /// By their chats, and whether it is a recording.
  final _running =
      <(String chatId, bool isVoice), ({String id, Future<TakenBack> end})>{};

  /// Messages of which the user knows that they may still go out.
  final _known = <String>{};

  void begin(
    String chatId,
    String id,
    Future<TakenBack> end, {
    bool isVoice = false,
  }) {
    final place = (chatId, isVoice);
    final one = _running[place] = (id: id, end: end);
    unawaited(
      end.whenComplete(() {
        if (_running[place] == one) _running.remove(place);
      }),
    );
  }

  /// Whether [text], or without it the recording, may not leave the field of [chatId] yet, as it could be
  /// there twice then. Waits a moment for the server, and gives how that ended.
  /// Null once it may, which is also so when the user was told of it before.
  Future<TakenBack?> holds(
    ScheduledMessages scheduled,
    String chatId,
    String? text,
  ) async {
    if (_running[(chatId, text == null)] case (:final id, :final end)?) {
      final now = await end.timeout(
        AppDurations.linger,
        onTimeout: () => TakenBack.unsure,
      );
      if (now == TakenBack.failed) return now;
      if (now == TakenBack.unsure && _known.add(id)) return now;
    }
    // Also one from before the app was locked or ended.
    for (final message in scheduled.all) {
      if (message.chatId == chatId &&
          message.state == ScheduleState.cancelling &&
          switch (message.content) {
            TextContent(text: final words) =>
              text != null && text.contains(words.trim()),
            AttachmentContent(kind: AttachmentKind.voice) => text == null,
            _ => false,
          } &&
          _known.add(message.id)) {
        return TakenBack.unsure;
      }
    }
    return null;
  }
}

/// Puts the [text] of the message [id] back into the field of its chat, and
/// cancels it. Until that has ended [takingBack] holds the text there.
///
/// In this order, because the account forgets the text as soon as the server
/// has cancelled it, also after an end of the program or of its session in
/// between. If it is not cancelled the field is as before, unless somebody has
/// written on in it.
Future<({TakenBack end, AccountException? problem})> takeBackScheduled(
  ScheduledMessages scheduled,
  Drafts drafts,
  String id, {
  required TakingBack takingBack,
  required String chatId,
  required String text,
  required SendTarget target,
}) {
  final all = _takeBack(
    scheduled,
    drafts,
    id,
    chatId: chatId,
    text: text,
    target: target,
  );
  takingBack.begin(chatId, id, all.then((result) => result.end));
  return all;
}

Future<({TakenBack end, AccountException? problem})> _takeBack(
  ScheduledMessages scheduled,
  Drafts drafts,
  String id, {
  required String chatId,
  required String text,
  required SendTarget target,
}) async {
  final VoidCallback takeOut;
  try {
    takeOut = await drafts.bringBack(chatId, text, target);
  } on AccountException {
    // It still waits, with its text.
    const problem = AccountException(AccountFailure.unexpected);
    return (end: TakenBack.failed, problem: problem);
  }
  final problem = await problemIn(() => scheduled.cancel(id));
  if (problem == null) return (end: TakenBack.done, problem: null);
  final now = scheduled.all.where((m) => m.id == id).firstOrNull;
  final isUnsure =
      now?.state == ScheduleState.cancelling ||
      // The account does not go on with one of another device, but the request
      // may have arrived.
      !(now?.isFromHere ?? false) &&
          problem.failure == AccountFailure.unreachable;
  if (isUnsure) return (end: TakenBack.unsure, problem: problem);
  takeOut();
  return (end: TakenBack.failed, problem: problem);
}

/// Where the text is now. While a message is changed in the field, it waits
/// behind that.
extension TakenBackTexts on AppLocalizations {
  String takenBack(TakenBack end, Drafts drafts, String chatId) {
    final isBehind = _isBehindEdit(drafts, chatId);
    return switch (end) {
      TakenBack.unsure when isBehind =>
        '$scheduledStateCancelling $scheduledBehind',
      TakenBack.unsure => scheduledUnsure,
      _ when isBehind => '$scheduledCancelled $scheduledBehind',
      _ => scheduledReturned,
    };
  }

  String inField(Drafts drafts, String chatId) =>
      _isBehindEdit(drafts, chatId) ? scheduledBehind : scheduledInField;

  static bool _isBehindEdit(Drafts drafts, String chatId) =>
      drafts.targetOf(chatId)?.use == DraftUse.edit;
}
