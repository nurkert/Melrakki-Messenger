// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../chats/drafts.dart';
import '../chats/session_providers.dart';

/// How taking a scheduled message back ended.
enum TakenBack {
  /// It does not go out.
  done,

  /// The server did not say, so it can still go out. The app goes on asking.
  unsure,

  /// It is as it was, or it was sent.
  failed,
}

/// Cancels the message [id] and puts its [text] back into the field of its chat.
///
/// If the server does not answer, the account returns no text, and the message
/// goes without a word once it is cancelled. So the text comes back then as
/// well.
Future<({TakenBack end, AccountException? problem})> takeBackScheduled(
  ScheduledMessages scheduled,
  Drafts drafts,
  String id, {
  required String chatId,
  required String text,
  required SendTarget target,
}) async {
  final problem = await problemIn(() => scheduled.cancel(id));
  if (problem != null) {
    final now = scheduled.all.where((m) => m.id == id).firstOrNull?.state;
    final isGoingOn =
        problem.failure == AccountFailure.unreachable &&
        (now == null || now == ScheduleState.cancelling);
    if (!isGoingOn) return (end: TakenBack.failed, problem: problem);
  }
  drafts.bringBack(chatId, text, target);
  return (
    end: problem == null ? TakenBack.done : TakenBack.unsure,
    problem: problem,
  );
}
