// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show Slot;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/action_button.dart';
import '../shared/sheet_parts.dart';
import '../start/app_controller.dart';
import '../start/environment.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import 'erase_dialog.dart';
import 'unlock_controller.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key, required this.ways});

  final Set<Slot> ways;

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _passphrase = TextEditingController();
  final _passphraseFocus = FocusNode();
  final _recoveryKey = TextEditingController();
  final _keyFocus = FocusNode();
  bool _withKey = false;

  bool get _hasPassphrase => widget.ways.contains(Slot.passphrase);

  @override
  void dispose() {
    _passphrase
      ..clear()
      ..dispose();
    _recoveryKey
      ..clear()
      ..dispose();
    _passphraseFocus.dispose();
    _keyFocus.dispose();
    super.dispose();
  }

  UnlockController get _unlock => ref.read(unlockProvider.notifier);

  Future<void> _tryPassphrase() async {
    await _unlock.withPassphrase(_passphrase.text);
    if (!mounted) return;
    // Selected, so that typing replaces it and looking at it is still possible.
    _passphrase.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _passphrase.text.length,
    );
    _passphraseFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(unlockProvider);
    return LongAway(
      uptime: ref.read(environmentProvider).uptime,
      onLongAway: _onLongAway,
      child: AppSheet(
        onBack: state.isBusy ? null : () => setState(() => _withKey = false),
        backCorner: (back) => BackCorner(onPressed: back),
        pages: [
          if (_hasPassphrase) _passphrasePage(texts, state),
          if (_withKey || !_hasPassphrase) _keyPage(texts, state),
        ],
      ),
    );
  }

  /// On a phone nobody finds a passphrase that somebody typed long ago.
  void _onLongAway() {
    if (!ref.read(appControllerProvider.notifier).closesWhenLeft) return;
    _passphrase.clear();
    _recoveryKey.clear();
  }

  String? _problem(AppLocalizations texts, UnlockProblem? problem) =>
      switch (problem) {
        UnlockProblem.wrongPassphrase => texts.lockWrongPassphrase,
        UnlockProblem.wrongRecoveryKey => texts.lockWrongKey,
        UnlockProblem.deviceRefused => texts.lockDeviceRefused,
        UnlockProblem.slotUnusable => texts.lockSlotUnusable,
        UnlockProblem.unexpected => texts.lockUnexpected,
        UnlockProblem.eraseFailed || null => null,
      };

  /// Possible on both pages.
  List<Widget> _device(AppLocalizations texts, UnlockState state) => [
    if (widget.ways.contains(Slot.device))
      SheetWay(
        texts.lockOpenDevice,
        icon: AppIcon(AppIcons.fingerprint),
        onPressed: state.isBusy ? null : () => unawaited(_unlock.withDevice()),
      ),
  ];

  List<Widget> _eraseTrouble(AppLocalizations texts, UnlockState state) => [
    if (state.problem == UnlockProblem.eraseFailed)
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: SheetNotice(texts.eraseFailed),
      ),
  ];

  AppSheetPage _passphrasePage(AppLocalizations texts, UnlockState state) {
    final mustWait = state.wait > Duration.zero;
    // Rounded up: at "0:00" it goes on.
    final seconds = (state.wait.inMilliseconds / 1000).ceil();
    final time = '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
    return AppSheetPage(
      key: const ValueKey('passphrase'),
      scene: asleep,
      title: texts.lockTitle(Brand.shortName),
      text: texts.lockText,
      focus: _passphraseFocus,
      children: [
        // Never offered for keeping: nobody knows yet whether this device is one
        // that somebody else manages.
        AppSecretGroup(
          account: deviceName(),
          child: AppTextField(
            autofillHints: const [AutofillHints.password],
            label: texts.passphrase,
            isLabelInside: true,
            controller: _passphrase,
            focusNode: _passphraseFocus,
            error: mustWait
                ? texts.lockWait(time)
                : _problem(texts, state.problem),
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            action: TextInputAction.done,
            onSubmitted: (_) {
              if (!mustWait) unawaited(_tryPassphrase());
            },
          ),
        ),
        ..._eraseTrouble(texts, state),
      ],
      button: AppSheetButton(
        label: texts.lockOpen,
        busy: state.isBusy,
        onPressed: mustWait ? null : () => unawaited(_tryPassphrase()),
      ),
      below: [
        ..._device(texts, state),
        if (widget.ways.contains(Slot.recovery))
          SheetWay(
            texts.lockUseKey,
            onPressed: state.isBusy
                ? null
                : () => setState(() => _withKey = true),
          ),
      ],
    );
  }

  AppSheetPage _keyPage(AppLocalizations texts, UnlockState state) {
    void open() => unawaited(_unlock.withRecoveryKey(_recoveryKey.text));
    return AppSheetPage(
      key: const ValueKey('recovery key'),
      scene: asleep,
      title: texts.lockTitle(Brand.shortName),
      text: texts.lockKeyText,
      focus: _keyFocus,
      children: [
        WrittenKeyField(
          controller: _recoveryKey,
          focusNode: _keyFocus,
          label: texts.recoveryKey,
          account: keyAccount(texts),
          // What was wrong with the passphrase was said there.
          error: state.problem == UnlockProblem.wrongPassphrase
              ? null
              : _problem(texts, state.problem),
          onSubmitted: open,
        ),
        ..._eraseTrouble(texts, state),
      ],
      button: AppSheetButton(
        label: texts.lockOpen,
        busy: state.isBusy,
        onPressed: open,
      ),
      below: [
        ..._device(texts, state),
        if (_hasPassphrase)
          SheetWay(
            texts.lockUsePassphrase,
            onPressed: state.isBusy
                ? null
                : () => setState(() => _withKey = false),
          ),
        SheetWay(
          texts.lockErase,
          onPressed: state.isBusy
              ? null
              : () => unawaited(_askToErase(context, texts)),
        ),
      ],
    );
  }

  Future<void> _askToErase(BuildContext context, AppLocalizations texts) async {
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (_) => const EraseDialog(),
    );
    if (sure ?? false) await _unlock.erase();
  }
}
