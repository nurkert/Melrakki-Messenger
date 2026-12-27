// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Takes a recovery key. It is left as it is typed: capitals matter, and it may
/// be a phrase. Nothing is corrected or learned.
class RecoveryKeyField extends StatelessWidget {
  const RecoveryKeyField({
    super.key,
    required this.label,
    required this.controller,
    required this.account,
    required this.isBusy,
    required this.onSubmitted,
    this.error,
    this.focusNode,
  });

  /// The ID of the user, under which a password manager keeps it.
  final String account;
  final String label;
  final TextEditingController controller;
  final bool isBusy;
  final String? error;
  final VoidCallback onSubmitted;

  /// On the sheet, which gives it the keyboard and says above it what is asked.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => AppSecretGroup(
    account: account,
    child: AppTextField(
      offersPaste: true,
      autofillHints: const [AutofillHints.password],
      label: label,
      isLabelInside: focusNode != null,
      focusNode: focusNode,
      controller: controller,
      maxLines: 3,
      autofocus: focusNode == null,
      enabled: !isBusy,
      error: error,
      keyboardType: TextInputType.visiblePassword,
      action: TextInputAction.done,
      onSubmitted: (_) => onSubmitted(),
    ),
  );
}
