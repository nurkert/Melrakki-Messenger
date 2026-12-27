// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/failure_text.dart';
import '../shared/sheet_parts.dart';
import 'start_parts.dart';

/// Something keeps the app from opening. There is one way on.
class _Trouble extends StatelessWidget {
  const _Trouble({
    required this.title,
    required this.text,
    required this.onRetry,
    this.below = const [],
  });

  final String title;
  final String text;
  final VoidCallback onRetry;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) => AppSheet(
    onBack: null,
    pages: [
      AppSheetPage(
        key: ValueKey(title),
        scene: asleep,
        title: title,
        text: text,
        button: AppSheetButton(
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
    return _Trouble(
      title: texts.inUseTitle(Brand.shortName),
      text: texts.inUseText,
      onRetry: onRetry,
    );
  }
}

class StartFailedScreen extends StatelessWidget {
  const StartFailedScreen({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return _Trouble(
      title: texts.startFailedTitle(Brand.shortName),
      text: texts.startFailedText(Brand.shortName),
      onRetry: onRetry,
    );
  }
}

class AccountNotOpenedScreen extends StatelessWidget {
  const AccountNotOpenedScreen({
    super.key,
    required this.failure,
    required this.onRetry,
    required this.onLock,
  });

  final AccountFailure failure;
  final Future<void> Function() onRetry;
  final Future<void> Function() onLock;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return _Trouble(
      title: texts.accountFailedTitle,
      text: texts.failure(failure),
      onRetry: () => unawaited(onRetry()),
      below: [SheetWay(texts.actionLock, onPressed: () => unawaited(onLock()))],
    );
  }
}
