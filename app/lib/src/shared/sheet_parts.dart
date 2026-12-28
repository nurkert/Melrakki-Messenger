// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../start/environment.dart' show deviceName;
import 'device_help.dart';
import 'key_check.dart';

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

/// Where somebody types a key, or some of its groups to show that it was kept.
class WrittenKeyField extends StatelessWidget {
  const WrittenKeyField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.onSubmitted,
    this.check,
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

  /// Which groups of the key that was just shown are asked for. Null asks for
  /// all of them, where the app does not know the key.
  final KeyCheck? check;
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
      places: check?.places,
      isRight: check?.isRight,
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

/// Which groups are asked for, such as "4, 9 and 12".
String askForGroups(AppLocalizations texts, KeyCheck check) =>
    switch (check.numbers) {
      [final first, final second, final third] => texts.keyAsk(
        first,
        second,
        third,
      ),
      _ => texts.keyAskAll,
    };

/// What is wrong with the groups in [typed], for the field.
String? saidOfKey(AppLocalizations texts, KeyCheck check, String typed) =>
    switch (check.firstWrong(typed)) {
      null => null,
      (:final number, isMissing: true) => texts.keyMissing(number),
      (:final number, isMissing: false) => texts.keyDiffers(number),
    };

/// A key that is shown only now, with a way into a password manager where the
/// system can keep a secret on its clipboard apart from the rest.
class KeyToKeep extends StatefulWidget {
  const KeyToKeep({
    super.key,
    required this.text,
    required this.label,
    this.isAsked = false,
    this.mayLeave = true,
  });

  /// Groups separated by hyphens.
  final String text;
  final String label;

  /// The page after this one asks for groups of it now. A finger can pull this
  /// page into view and let it go again, and no other groups are asked for
  /// then, so nothing can be read here.
  final bool isAsked;

  /// Whether the key still counts after the app was left. Otherwise a copy
  /// would lead to an entry with a key that opens nothing.
  final bool mayLeave;

  @override
  State<KeyToKeep> createState() => _KeyToKeepState();
}

class _KeyToKeepState extends State<KeyToKeep> {
  /// Null while nobody has pressed.
  bool? _isCopied;

  /// Until the copy is gone. Then nothing says "Copied" any more.
  Timer? _until;

  @override
  void dispose() {
    _until?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final isCopied = await DeviceHelp.copySecret(widget.text);
    if (!mounted) return;
    setState(() => _isCopied = isCopied);
    _until?.cancel();
    _until = Timer(DeviceHelp.patience, () {
      if (mounted) setState(() => _isCopied = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppKeySheet(
          text: widget.isAsked
              ? widget.text.replaceAll(RegExp('[^-]'), '·')
              : widget.text,
          label: widget.label,
        ),
        if (DeviceHelp.copiesSecrets && widget.mayLeave) ...[
          const SizedBox(height: 4),
          AppButton(
            label: _isCopied ?? false ? texts.linkCopied : texts.keyCopy,
            icon: AppIcon(_isCopied ?? false ? AppIcons.check : AppIcons.copy),
            kind: AppButtonKind.quiet,
            isWide: true,
            onPressed: () => unawaited(_copy()),
          ),
          if (_isCopied case final isCopied?) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: SheetNote(
                !isCopied
                    ? texts.keyNotCopied
                    : DeviceHelp.takesSecretsAway
                    ? texts.keyCopied
                    : texts.keyCopiedAndroid(Brand.shortName),
              ),
            ),
          ],
        ],
      ],
    );
  }
}
