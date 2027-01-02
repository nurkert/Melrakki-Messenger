// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../scheduled/scheduled_providers.dart' show hasScheduledNoteProvider;
import '../services/services_providers.dart' show servicesNoteProvider;
import '../shared/failure_text.dart';
import 'mail_accounts_dialog.dart';
import 'mail_providers.dart';
import 'mail_spam_note.dart';
import 'mail_texts.dart';

/// The account whose user has not said yet whether the notes of a server about
/// senders count. One after the other, and not while its first mails come.
final askedCheckerProvider = Provider<OwnMailAccount?>(
  (ref) => ref
      .watch(mailNowProvider.select((now) => now.accounts))
      .where((one) => !one.isFirstSync && (one.checker?.asks ?? false))
      .firstOrNull,
);

/// Above the list: one question waits. It stays one line, and closing it is
/// "later".
class MailCheckerNote extends ConsumerWidget {
  const MailCheckerNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(askedCheckerProvider);
    if (account == null ||
        // One thing after the other.
        (ref.watch(knownInSpamProvider).value?.isNotEmpty ?? false) ||
        ref.watch(hasScheduledNoteProvider) ||
        ref.watch(servicesNoteProvider) != null) {
      return const SizedBox();
    }
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: AppNoticeLine(
        icon: AppIcon(AppIcons.shield),
        text: texts.mailCheckerNote,
        onPressed: null,
        end: [
          AppTextLink(
            label: texts.mailSpamLook,
            onPressed: () =>
                unawaited(openMailAccounts(context, checkerOf: account.id)),
          ),
          AppIconButton(
            icon: AppIcon(AppIcons.close, size: AppTextSizes.body),
            label: texts.mailCheckerLater,
            touch: isTouchPlatform,
            onPressed: () => unawaited(_later(ref, account)),
          ),
        ],
      ),
    );
  }

  static Future<void> _later(WidgetRef ref, OwnMailAccount account) async {
    try {
      await ref
          .read(mailDeskProvider)
          ?.answerChecker(
            account.id,
            account.checker!.server,
            CheckerAnswer.later,
          );
    } on MailException {
      // The question stays, and can be closed again.
    }
  }
}

/// What the user has to know to say whether the notes of a server count, or what
/// that means now.
class MailCheckerText extends StatelessWidget {
  const MailCheckerText(this.account, {super.key});

  final OwnMailAccount account;

  @override
  Widget build(BuildContext context) {
    final checker = account.checker!;
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final server = foreignName(checker.server);
    final address = shownAddress(account.address);
    Widget words(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: theme.text(AppTextSizes.body)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        words(
          checker.isTrusted
              ? texts.mailCheckerCounts(server, address)
              : texts.mailCheckerAsks(server, address),
        ),
        const SizedBox(height: 14),
        AppNotice(
          icon: AppIcon(
            checker.isOfProvider ? AppIcons.info : AppIcons.warning,
          ),
          tone: checker.isOfProvider
              ? AppNoticeTone.info
              : AppNoticeTone.warning,
          text: checker.isOfProvider
              ? texts.mailCheckerOwn
              : [
                  texts.mailCheckerForeign(
                    foreignName(account.settings?.incoming.host ?? ''),
                  ),
                  if (!checker.isTrusted) texts.mailCheckerForeignAsks,
                ].join(' '),
        ),
        const SizedBox(height: 14),
        if (checker.isTrusted)
          words(texts.mailCheckerWithout)
        else ...[
          words(texts.mailCheckerIfYes),
          const SizedBox(height: 10),
          words(texts.mailCheckerIfNo),
        ],
      ],
    );
  }
}
