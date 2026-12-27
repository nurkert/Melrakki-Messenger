// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart' show VoidCallback;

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

/// Puts the [text] of the message [id] back into the field of its chat, and
/// cancels it.
///
/// In this order, because the account forgets the text as soon as the server
/// has cancelled it, also after an end of the program or of its session in
/// between. If it is not cancelled the field is as before, unless somebody has
/// written on in it.
Future<({TakenBack end, AccountException? problem})> takeBackScheduled(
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
