// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../lock/erase_dialog.dart';
import '../shared/sheet_parts.dart';
import '../start/start_parts.dart';
import 'protection.dart';
import 'protection_texts.dart';

/// While every database gets its new key. Nobody can say how long one file
/// takes, so there is movement and no number.
class ChangingProtectionScreen extends StatelessWidget {
  const ChangingProtectionScreen({super.key, required this.isAdding});

  final bool isAdding;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('changing'),
          scene: startScene(const {}, look: AppFoxLook.ahead),
          title: isAdding ? texts.protectBusyTitle : texts.unprotectBusyTitle,
          text: texts.protectBusyText(Brand.shortName),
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

/// How the change has ended, before the chats come back.
class ProtectionSaidScreen extends StatelessWidget {
  const ProtectionSaidScreen({
    super.key,
    required this.news,
    required this.onRead,
    required this.onRetry,
  });

  final ProtectionNews news;
  final Future<void> Function() onRead;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final (title, text) = saidOf(texts, news, Brand.shortName);
    final isProtected = news.outcome == ProtectionOutcome.added;
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('said'),
          scene: startScene({
            if (isProtected) ...[StartPart.passphrase, StartPart.key],
          }, look: AppFoxLook.ahead),
          title: title,
          text: text,
          isReadFirst: true,
          children: [
            if (news.goesWithoutDevice) SheetNote(texts.protectWithoutDevice),
            if (news.hasRemains)
              SheetNotice(
                news.wasAdding
                    ? texts.protectRemains(Brand.shortName)
                    : texts.unprotectRemains(Brand.shortName),
              ),
          ],
          button: news.canRetry
              ? AppSheetButton(
                  label: texts.tryAgain,
                  onPressed: () => unawaited(onRetry()),
                )
              : AppSheetButton(
                  label: texts.next,
                  onPressed: () => unawaited(onRead()),
                ),
          below: [
            if (news.canRetry)
              SheetWay(
                texts.protectNotNow,
                onPressed: () => unawaited(onRead()),
              ),
          ],
        ),
      ],
    );
  }
}

/// The key of a vault without protection does not come out. That can pass, so
/// nothing is erased unless somebody asks for it.
class KeyNotReleasedScreen extends StatelessWidget {
  const KeyNotReleasedScreen({
    super.key,
    required this.eraseFailed,
    required this.onRetry,
    required this.onErase,
  });

  final bool eraseFailed;
  final Future<void> Function() onRetry;
  final Future<void> Function() onErase;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('not released'),
          scene: asleep,
          title: texts.keyNotReleasedTitle,
          text: texts.keyNotReleasedText(Brand.shortName),
          children: [if (eraseFailed) SheetNotice(texts.eraseFailed)],
          button: AppSheetButton(
            label: texts.tryAgain,
            onPressed: () => unawaited(onRetry()),
          ),
          below: [
            SheetWay(
              texts.lockErase,
              onPressed: () => unawaited(_askToErase(context, texts)),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _askToErase(BuildContext context, AppLocalizations texts) async {
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (_) => EraseDialog(text: texts.keyNotReleasedErase),
    );
    if (sure ?? false) await onErase();
  }
}
