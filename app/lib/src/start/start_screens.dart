// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../lock/erase_dialog.dart';
import '../shared/failure_text.dart';
import '../shared/sheet_parts.dart';
import 'last_end.dart';
import 'start_parts.dart';

/// Something keeps the app from opening. There is one way on.
class StartTrouble extends StatelessWidget {
  const StartTrouble({
    super.key,
    required this.title,
    required this.text,
    required this.onRetry,
    this.children = const [],
    this.below = const [],
  });

  final String title;
  final String text;

  /// Null where trying again does not help.
  final VoidCallback? onRetry;
  final List<Widget> children;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) => AppSheet(
    onBack: null,
    pages: [
      AppSheetPage(
        key: ValueKey(title),
        scene: closed,
        title: title,
        text: text,
        children: children,
        button: onRetry == null
            ? null
            : AppSheetButton(
                label: AppLocalizations.of(context).tryAgain,
                onPressed: onRetry,
              ),
        below: below,
      ),
    ],
  );
}

class InUseScreen extends StatelessWidget {
  const InUseScreen({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return StartTrouble(
      title: texts.inUseTitle(Brand.shortName),
      text: texts.inUseText,
      onRetry: onRetry,
    );
  }
}

class StartFailedScreen extends StatelessWidget {
  const StartFailedScreen({super.key, required this.onRetry, this.onErase});

  final VoidCallback onRetry;

  /// Null where another page leads there, or where nothing is known.
  final Future<void> Function()? onErase;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return StartTrouble(
      title: texts.startFailedTitle(Brand.shortName),
      text: texts.startFailedText(Brand.shortName),
      onRetry: onRetry,
      below: [if (onErase case final onErase?) EraseWay(onErase: onErase)],
    );
  }
}

/// The vault belongs to a newer version than this one.
class NewerVaultScreen extends StatelessWidget {
  const NewerVaultScreen({super.key, required this.onRetry, this.onErase});

  final VoidCallback onRetry;

  /// Null where the lock screen leads there.
  final Future<void> Function()? onErase;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return StartTrouble(
      title: texts.newerVaultTitle,
      text: texts.newerVaultText(Brand.shortName, Brand.version),
      onRetry: onRetry,
      below: [if (onErase case final onErase?) EraseWay(onErase: onErase)],
    );
  }
}

/// Nothing could be kept safe here. Asks for nothing.
class UnsafeScreen extends StatelessWidget {
  const UnsafeScreen({
    super.key,
    required this.report,
    required this.isFull,
    required this.onRetry,
  });

  final String report;
  final bool isFull;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return StartTrouble(
      title: isFull
          ? texts.fullTitle(Brand.shortName)
          : texts.unsafeTitle(Brand.shortName),
      text: isFull ? texts.fullText : texts.unsafeText(Brand.shortName),
      onRetry: onRetry,
      children: [AppDetails(text: report, label: texts.details)],
      below: [CopyDetails(report, isWide: true)],
    );
  }
}

class AccountNotOpenedScreen extends StatelessWidget {
  const AccountNotOpenedScreen({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onLock,
    required this.onErase,
  });

  final AccountFailure failure;
  final Future<void> Function() onRetry;

  /// Null where the app cannot be locked. The lock screen leads to erasing, so
  /// without one it stands here.
  final Future<void> Function()? onLock;
  final Future<void> Function() onErase;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return StartTrouble(
      title: texts.accountFailedTitle,
      text: texts.failure(failure),
      onRetry: () => unawaited(onRetry()),
      below: [
        if (onLock case final onLock?)
          SheetWay(texts.actionLock, onPressed: () => unawaited(onLock()))
        else
          EraseWay(onErase: onErase),
      ],
    );
  }
}
