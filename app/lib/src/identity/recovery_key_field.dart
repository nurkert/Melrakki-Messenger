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
    required this.isBusy,
    required this.onSubmitted,
    this.error,
  });

  final String label;
  final TextEditingController controller;
  final bool isBusy;
  final String? error;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => AppTextField(
    label: label,
    controller: controller,
    maxLines: 3,
    autofocus: true,
    enabled: !isBusy,
    error: error,
    keyboardType: TextInputType.visiblePassword,
    action: TextInputAction.done,
    onSubmitted: (_) => onSubmitted(),
  );
}
