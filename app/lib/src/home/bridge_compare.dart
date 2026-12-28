// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show BridgeSettings;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';
import 'identity_dialog.dart' show inGroups;

/// Copies [text] and says so on the button.
class CopyButton extends StatefulWidget {
  const CopyButton({super.key, required this.label, required this.text});

  final String label;
  final String text;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  String? _copied;

  Future<void> _copy() async {
    final text = widget.text;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _copied = text);
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: AppButton(
      label: _copied == widget.text
          ? AppLocalizations.of(context).copied
          : widget.label,
      onPressed: () => unawaited(_copy()),
    ),
  );
}

/// Asks whether the key of the device of a bridge is the one that the bridge
/// keeps itself. The only yes to a device that nobody has signed.
AppDialogPage compareBridgePage(
  BuildContext context, {
  required String bot,
  required String device,
  required String fingerprint,

  /// Whether it is still there with this key. What is compared may not change
  /// below the finger.
  required bool isThere,
  required bool isBusy,
  required VoidCallback onCancel,
  required VoidCallback onSame,
  String? failure,
}) {
  final texts = AppLocalizations.of(context);
  final question = BridgeSettings.askFingerprint(bot);
  Widget words(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
  );
  return AppDialogPage(
    key: const ValueKey('compare'),
    title: texts.compareBridge,
    actions: [
      AppButton(
        label: texts.cancel,
        autofocus: true,
        onPressed: isBusy ? null : onCancel,
      ),
      AppButton(
        label: texts.compareBridgeSame,
        kind: AppButtonKind.primary,
        busy: isBusy,
        onPressed: isThere ? onSame : null,
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        words(texts.compareBridgeWhere),
        const SizedBox(height: 10),
        if (question != null)
          CopyButton(label: texts.compareBridgeCopy, text: question),
        const SizedBox(height: 16),
        words(texts.compareBridgeText),
        const SizedBox(height: 16),
        AppFact(label: texts.accountId, value: foreignId(bot)),
        const SizedBox(height: 14),
        AppFact(label: texts.compareBridgeDevice, value: foreignId(device)),
        const SizedBox(height: 10),
        AppKeySheet(text: inGroups(fingerprint), label: texts.compareBridgeKey),
        const SizedBox(height: 16),
        words(texts.compareBridgeMeans),
        if (isThere ? failure : texts.compareBridgeGone case final text?) ...[
          const SizedBox(height: 12),
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: text,
          ),
        ],
      ],
    ),
  );
}
