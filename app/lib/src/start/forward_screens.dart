// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../lock/erase_dialog.dart';
import '../media/attachment_texts.dart';
import '../shared/sheet_parts.dart';
import 'start_parts.dart';
import 'start_screens.dart';

/// A new version changes how things are stored. Nothing can be pressed.
class BringingForwardScreen extends StatelessWidget {
  const BringingForwardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('bringing forward'),
          scene: closed,
          title: texts.bringForwardTitle,
          text: texts.bringForwardText(Brand.shortName),
          children: const [
            Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: AppProgressLine(isRunning: true),
            ),
          ],
        ),
      ],
    );
  }
}

/// It did not work, and what is the case now.
class NotForwardScreen extends StatelessWidget {
  const NotForwardScreen({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onWithoutCopy,
    required this.onLock,
    required this.onErase,
  });

  final VaultNotForward failure;
  final Future<void> Function() onRetry;
  final Future<void> Function() onWithoutCopy;

  /// Null where the app cannot be locked. The lock screen leads to erasing, so
  /// without one it stands here.
  final Future<void> Function()? onLock;
  final Future<void> Function() onErase;

  Future<void> _goWithout(BuildContext context) async {
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => const _WithoutCopyDialog(),
    );
    if (sure ?? false) await onWithoutCopy();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    const name = Brand.shortName;
    final (title, text) = switch (failure.reason) {
      NotForward.noRoom => (
        texts.noRoomTitle,
        switch (failure.missing) {
          final missing? => texts.noRoomText(name, texts.fileSize(missing)),
          null => texts.noRoomTextUnknown(name),
        },
      ),
      NotForward.notCopied => (texts.notCopiedTitle, texts.notCopiedText(name)),
      NotForward.putBack => (texts.putBackTitle, texts.putBackText(name)),
      NotForward.givenUp => (texts.putBackTitle, texts.givenUpText(name)),
      NotForward.unfinished => (
        texts.unfinishedTitle,
        texts.unfinishedText(name),
      ),
      NotForward.copyStays => (texts.copyStaysTitle, texts.copyStaysText(name)),
    };
    final mayGoWithout = const {
      NotForward.noRoom,
      NotForward.notCopied,
    }.contains(failure.reason);
    return StartTrouble(
      title: title,
      text: text,
      onRetry: () => unawaited(onRetry()),
      below: [
        if (mayGoWithout)
          SheetWay(
            texts.withoutCopyWay,
            onPressed: () => unawaited(_goWithout(context)),
          ),
        if (onLock case final onLock?)
          SheetWay(texts.actionLock, onPressed: () => unawaited(onLock()))
        else
          EraseWay(onErase: onErase),
      ],
    );
  }
}

/// The app ended in the middle, and the copy from before is not back.
class CopyLeftScreen extends StatelessWidget {
  const CopyLeftScreen({
    super.key,
    required this.isDamaged,
    required this.onRetry,
    this.onErase,
  });

  final bool isDamaged;
  final VoidCallback onRetry;

  /// Null where the lock screen leads there.
  final Future<void> Function()? onErase;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    const name = Brand.shortName;
    return StartTrouble(
      title: isDamaged ? texts.bothDamagedTitle : texts.unfinishedTitle,
      text: isDamaged
          ? texts.bothDamagedText(name)
          : texts.unfinishedText(name),
      onRetry: isDamaged ? null : onRetry,
      below: [if (onErase case final onErase?) EraseWay(onErase: onErase)],
    );
  }
}

/// Says what it means, and takes a press of its own.
class _WithoutCopyDialog extends StatelessWidget {
  const _WithoutCopyDialog();

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.withoutCopyTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.cancel,
          onPressed: () => Navigator.pop(context, false),
        ),
        AppButton(
          label: texts.withoutCopyGo,
          kind: AppButtonKind.danger,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          texts.withoutCopyText(Brand.shortName),
          style: AppTheme.of(context).text(AppTextSizes.body),
        ),
      ),
    );
  }
}
