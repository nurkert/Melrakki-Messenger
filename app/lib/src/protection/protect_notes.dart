// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../scheduled/scheduled_providers.dart';
import '../services/services_providers.dart';
import '../shared/action_button.dart';
import '../start/app_controller.dart';
import '../start/last_end.dart';
import '../start/local_store.dart';
import 'protection.dart';
import 'unprotect_dialog.dart';

/// The lock in the head of the list. Where there is none, the way to one.
class LockPlace extends ConsumerWidget {
  const LockPlace({super.key, required this.size});

  /// As high as everything else that floats at the top.
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(protectionProvider).isProtected
      ? ActionButton.floating(
          action: AppAction.lock,
          icon: AppIcons.lock,
          size: size,
        )
      : ActionButton.floating(
          action: AppAction.protect,
          icon: AppIcons.shieldOpen,
          size: size,
        );
}

/// Whether somebody has sent the reminder away.
final _isSentAwayProvider = NotifierProvider<_SentAway, bool>(_SentAway.new);

final class _SentAway extends Notifier<bool> {
  @override
  bool build() =>
      ref.watch(localStoreProvider)[LocalStore.protectLater] != null;

  void sendAway() {
    ref.read(localStoreProvider)[LocalStore.protectLater] = 'yes';
    state = true;
  }
}

/// Above the chats of a vault without protection: an end that nobody chose,
/// which others read at the lock, and one quiet reminder.
class ProtectNotes extends ConsumerWidget {
  const ProtectNotes({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(protectionProvider).isProtected) return const SizedBox();
    final texts = AppLocalizations.of(context);
    if (ref.watch(lastEndProvider) != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: AppNoticeLine(
          icon: AppIcon(AppIcons.info),
          text: texts.lastEndWay(Brand.shortName),
          onPressed: () => unawaited(showLastEnd(context, ref)),
        ),
      );
    }
    // One thing after the other, and what is missing for safe messages first.
    if (ref.watch(_isSentAwayProvider) ||
        ref.watch(accountStateProvider) == AccountState.passwordNeeded ||
        ref.watch(hasScheduledNoteProvider) ||
        ref.watch(hasIdentityNoteProvider) ||
        ref.watch(servicesNoteProvider) != null) {
      return const SizedBox();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Row(
        children: [
          Flexible(
            child: AppNoticeLine(
              icon: AppIcon(AppIcons.shieldOpen),
              text: texts.protectNote,
              onPressed: ref.read(protectionProvider).begin,
            ),
          ),
          AppIconButton(
            icon: AppIcon(AppIcons.close),
            label: texts.protectNoteAway,
            touch: isTouchPlatform,
            onPressed: ref.read(_isSentAwayProvider.notifier).sendAway,
          ),
        ],
      ),
    );
  }
}

/// The same in the account, at any time.
class ProtectionRow extends ConsumerWidget {
  const ProtectionRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final protection = ref.watch(protectionProvider);
    if (protection.isProtected) {
      // The vault itself refuses it there.
      if (ref.watch(deviceProfileProvider) is WorkplaceProfile) {
        return const SizedBox();
      }
      return AppRow(
        icon: AppIcons.lock,
        title: texts.unprotectTitle,
        onPressed: () => unawaited(openUnprotect(context, ref)),
      );
    }
    return AppRow(
      icon: AppIcons.shieldOpen,
      title: texts.actionProtect,
      text: texts.protectRowText,
      onPressed: () {
        Navigator.pop(context);
        protection.begin();
      },
    );
  }
}
