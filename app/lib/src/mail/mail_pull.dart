// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Looks for new mail because somebody pulled the list down, and says in one
/// line what came of it.
Future<AppPullNews> lookForMail(WidgetRef ref, AppLocalizations texts) async {
  final desk = ref.read(mailDeskProvider)!;
  int unread() => desk.talks.fold(0, (sum, talk) => sum + talk.unread);
  final before = unread();
  try {
    await desk.refresh().timeout(AppDurations.wait);
  } on TimeoutException {
    // It goes on, only nobody waits for it any more.
    return (text: texts.pullFailed, isTrouble: true);
  } on MailException catch (problem) {
    return (
      text: texts.mailFailureWith(problem.failure, problem.code),
      isTrouble: true,
    );
  }
  // An account that cannot look ends its look as well.
  final accounts = desk.accounts;
  for (final account in accounts) {
    if (account.state
        case MailAccountState.offline || MailAccountState.stopped) {
      final what = texts.mailAccountState(account);
      return (
        text: accounts.length == 1
            ? what
            : '${shownAddress(account.address)}: $what',
        isTrouble: true,
      );
    }
  }
  final arrived = math.max(0, unread() - before);
  return (
    text: arrived == 0 ? texts.pullDone : texts.mailsArrived(arrived),
    isTrouble: false,
  );
}
