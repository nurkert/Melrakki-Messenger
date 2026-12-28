// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/sheet_parts.dart';
import 'app_controller.dart';

/// One quiet row on the first page after an end that nobody chose. It leads to
/// everything that is known about it, and is nothing at all otherwise.
class LastEndWay extends ConsumerWidget {
  const LastEndWay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final end = ref.watch(lastEndProvider);
    if (end == null) return const SizedBox.shrink();
    final texts = AppLocalizations.of(context);
    return SheetWay(
      texts.lastEndWay(Brand.shortName),
      onPressed: () => unawaited(showLastEnd(context, ref)),
    );
  }
}

/// Everything that is known about the last end, with the way to delete it.
Future<void> showLastEnd(BuildContext context, WidgetRef ref) async {
  final end = ref.read(lastEndProvider);
  if (end == null) return;
  final notifier = ref.read(lastEndProvider.notifier);
  final isDeleted = await showAppDialog<bool>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => _LastEndDialog(end.report),
  );
  if (isDeleted ?? false) notifier.say(null);
}

class _LastEndDialog extends StatelessWidget {
  const _LastEndDialog(this.report);

  final String report;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.lastEndTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.lastEndDelete,
          onPressed: () => Navigator.pop(context, true),
        ),
        CopyDetails(report, kind: AppButtonKind.primary),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.lastEndText,
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
          const SizedBox(height: 14),
          AppDetails(text: report, label: texts.details),
        ],
      ),
    );
  }
}

/// Copies technical lines, and says so.
class CopyDetails extends StatefulWidget {
  const CopyDetails(
    this.report, {
    super.key,
    this.kind = AppButtonKind.quiet,
    this.isWide = false,
  });

  final String report;
  final AppButtonKind kind;
  final bool isWide;

  @override
  State<CopyDetails> createState() => _CopyDetailsState();
}

class _CopyDetailsState extends State<CopyDetails> {
  bool _isCopied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.report));
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppButton(
      label: _isCopied ? texts.linkCopied : texts.copyDetails,
      kind: widget.kind,
      isWide: widget.isWide,
      onPressed: () => unawaited(_copy()),
    );
  }
}
