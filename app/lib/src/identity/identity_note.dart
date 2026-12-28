// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../scheduled/scheduled_providers.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';

/// Whether [IdentityNote] has something to say that has not come to its end.
final hasIdentityNoteProvider = Provider<bool>((ref) {
  final status = ref.watch(identityStatusProvider);
  return status.shownKey == ShownKey.replaced ||
      status.holdsKey ||
      switch (status.state) {
        IdentityState.unknown => false,
        IdentityState.confirmed => status.lacksSecrets || lacksBackup(status),
        IdentityState.missing ||
        IdentityState.incomplete ||
        IdentityState.unconfirmed ||
        IdentityState.changed => true,
      };
});

/// Above the chats, as long as something is missing for safe messages.
class IdentityNote extends ConsumerWidget {
  const IdentityNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final status = ref.watch(identityStatusProvider);
    // One thing after the other: without a session nothing can be done here.
    if (ref.watch(accountStateProvider) == AccountState.passwordNeeded ||
        ref.watch(hasScheduledNoteProvider)) {
      return const SizedBox();
    }
    if (status.shownKey == ShownKey.replaced) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AppNoticeLine(
          icon: AppIcon(AppIcons.lock),
          text: texts.identityShownReplaced,
          // That says all of it, and is done with it.
          onPressed: ref.read(identityPageProvider.notifier).open,
        ),
      );
    }
    final text = switch (status.state) {
      IdentityState.unknown => null,
      IdentityState.missing => texts.identityNoteMissing,
      IdentityState.incomplete => texts.identityNoteIncomplete,
      IdentityState.unconfirmed => texts.identityNoteUnconfirmed,
      IdentityState.changed => texts.identityOwnTitle,
      IdentityState.confirmed when status.lacksSecrets =>
        texts.identityNoteSecrets,
      IdentityState.confirmed =>
        lacksBackup(status) ? texts.identityNoteBackup : null,
    };
    if (text != null) {
      final warns = status.state == IdentityState.changed;
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AppNotice(
          icon: AppIcon(warns ? AppIcons.warning : AppIcons.shieldOpen),
          tone: warns ? AppNoticeTone.warning : AppNoticeTone.info,
          text: text,
          actions: [
            AppButton(
              label: texts.identityNoteOpen,
              onPressed: ref.read(identityPageProvider.notifier).open,
            ),
          ],
        ),
      );
    }
    if (status.holdsKey) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AppNoticeLine(
          icon: AppIcon(AppIcons.lock),
          text: texts.keepNote,
          onPressed: ref.read(identityPageProvider.notifier).open,
        ),
      );
    }
    if (status.backup != BackupState.restoring) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Text(
        texts.backup(status),
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}
