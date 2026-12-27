// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../start/environment.dart' show deviceName;

/// Quiet words on a sheet.
class SheetNote extends StatelessWidget {
  const SheetNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Text(
      text,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
  }
}

/// Another way below the one that most people take.
class SheetWay extends StatelessWidget {
  const SheetWay(this.label, {super.key, required this.onPressed, this.icon});

  final String label;
  final VoidCallback? onPressed;

  /// With one it stands out more.
  final Widget? icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: icon == null ? 0 : 4),
    child: AppButton(
      label: label,
      icon: icon,
      kind: icon == null ? AppButtonKind.quiet : AppButtonKind.secondary,
      isWide: true,
      onPressed: onPressed,
    ),
  );
}

/// Something went wrong, or has to be known before going on.
class SheetNotice extends StatelessWidget {
  const SheetNotice(this.text, {super.key, this.warns = true});

  final String text;
  final bool warns;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: AppNotice(
      icon: AppIcon(warns ? AppIcons.warning : AppIcons.info),
      tone: warns ? AppNoticeTone.warning : AppNoticeTone.info,
      text: text,
    ),
  );
}

/// Where somebody types a key from paper.
class WrittenKeyField extends StatelessWidget {
  const WrittenKeyField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.onSubmitted,
    this.shown,
    this.read = _asTyped,
    this.count = 13,
    this.keepsCase = false,
    this.hint,
    this.error,
    this.enabled = true,
    this.account,
  });

  /// What a password manager files the key under. Null keeps managers out.
  final String? account;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final VoidCallback onSubmitted;

  /// The groups of the key that was just shown, to compare each at once. Null
  /// where the app does not know the key.
  final List<String>? shown;

  /// What a typed group counts as, where letters can be mistaken for others.
  final String Function(String typed) read;
  final int count;
  final bool keepsCase;
  final String? hint;
  final String? error;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final field = AppKeyField(
      autofillHints: account == null ? null : const [AutofillHints.password],
      controller: controller,
      focusNode: focusNode,
      label: label,
      count: count,
      keepsCase: keepsCase,
      isRight: switch (shown) {
        null => null,
        final groups => (i, group) => groups[i] == read(group),
      },
      describe: (number, letters, state) => switch (state) {
        AppKeyGroup.empty => texts.keyGroupEmpty(number),
        AppKeyGroup.right => texts.keyGroupRight(number, letters),
        AppKeyGroup.wrong => texts.keyGroupWrong(number, letters),
        AppKeyGroup.unfinished ||
        AppKeyGroup.finished => texts.keyGroup(number, letters),
      },
      hint: hint,
      error: error,
      enabled: enabled,
      onSubmitted: onSubmitted,
    );
    return account == null
        ? field
        : AppSecretGroup(account: account, child: field);
  }
}

/// Under which name a password manager finds the key that opens the app here.
/// The passphrase stands under [deviceName] alone.
String keyAccount(AppLocalizations texts) =>
    '${deviceName()}, ${texts.recoveryKey}';

String _asTyped(String group) => group;

/// The first group in [typed] that is not the one in [shown], beginning with 1.
/// Null if all are right.
int? firstWrongGroup(String typed, List<String> shown) {
  final groups = AppKeyFormatter.groupsOf(typed, shown.length);
  for (final (i, group) in shown.indexed) {
    if (groups.elementAtOrNull(i) != group) return i + 1;
  }
  return groups.length > shown.length ? shown.length : null;
}

/// Whether something is missing in [typed], rather than wrong.
bool isUnfinishedKey(String typed, List<String> shown) {
  final groups = AppKeyFormatter.groupsOf(typed, shown.length);
  return [
    for (final (i, group) in shown.indexed)
      if (groups.elementAtOrNull(i) case final typed?
          when typed.length == group.length)
        typed == group,
  ].every((isRight) => isRight);
}
