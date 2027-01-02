// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../home/link_dialog.dart';
import 'newer_version.dart';

/// Asks for the newest version. Only [NewerDialog] calls it, after a press.
final newestVersionProvider = Provider<Future<String?> Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Says who would be asked for a newer version and what they learn, and asks
/// only then. Nothing is loaded or installed.
class NewerDialog extends ConsumerStatefulWidget {
  const NewerDialog({super.key});

  @override
  ConsumerState<NewerDialog> createState() => _NewerDialogState();
}

enum _Step { before, asking, answered, failed }

class _NewerDialogState extends ConsumerState<NewerDialog> {
  _Step _step = _Step.before;

  /// The newest one, if it is newer than this.
  String? _newer;

  Future<void> _ask() async {
    setState(() => _step = _Step.asking);
    var step = _Step.answered;
    String? newest;
    try {
      newest = await ref.read(newestVersionProvider)();
    } on NotLooked {
      step = _Step.failed;
    }
    if (!mounted) return;
    setState(() {
      _step = step;
      _newer =
          newest != null && NewerVersion.isNewer(newest, than: Brand.version)
          ? newest
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final host = NewerVersion.host ?? '';
    final newer = _newer;
    final hasAnswer = _step == _Step.answered;
    final isApart =
        newer != null &&
        NewerVersion.isPreview(Brand.version) &&
        !NewerVersion.isPreview(newer);
    return AppDialog(
      title: texts.newerLook,
      closeLabel: texts.close,
      actions: [
        if (_step == _Step.failed || newer != null)
          AppButton(
            label: texts.newerPage,
            kind: newer == null
                ? AppButtonKind.secondary
                : AppButtonKind.primary,
            onPressed: () => unawaited(
              showAppDialog<void>(
                context,
                closeLabel: texts.close,
                builder: (_) => LinkDialog(
                  address: NewerVersion.page(newer),
                  title: texts.newerPage,
                  text: texts.newerPageText,
                ),
              ),
            ),
          ),
        if (!hasAnswer)
          AppButton(
            label: _step == _Step.failed
                ? texts.tryAgain
                : texts.newerAsk(host),
            kind: AppButtonKind.primary,
            busy: _step == _Step.asking,
            onPressed: () => unawaited(_ask()),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_step == _Step.failed) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.newerFailed(host),
            ),
            const SizedBox(height: 14),
          ],
          if (!hasAnswer)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                texts.newerText(host, Brand.shortName),
                style: theme.text(AppTextSizes.body),
              ),
            )
          else if (newer == null)
            AppNotice(
              icon: AppIcon(AppIcons.check),
              isNews: true,
              text: texts.newerNone(Brand.version),
            )
          else
            AppNotice(
              icon: AppIcon(AppIcons.info),
              isNews: true,
              title: texts.newerFound(newer),
              text: (isApart ? texts.newerApart : texts.newerFoundText)(
                Brand.version,
              ),
            ),
        ],
      ),
    );
  }
}
