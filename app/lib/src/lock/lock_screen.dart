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
import '../start/last_end.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import 'biometry.dart';
import 'erase_dialog.dart';
import 'unlock_controller.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({
    super.key,
    required this.ways,
    this.wasOpen = false,
    this.isInterrupted = false,
  });

  final Set<Slot> ways;

  /// Whether the app was in front when it locked.
  final bool wasOpen;

  /// See [Locked.isInterrupted].
  final bool isInterrupted;

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _passphrase = TextEditingController();
  final _passphraseFocus = FocusNode();
  final _recoveryKey = TextEditingController();
  final _keyFocus = FocusNode();
  bool _withPassphrase = false;
  bool _withKey = false;
  late final AppLifecycleListener _lifecycle;

  /// Whether the system is still to be asked, once for each time that the app
  /// comes to the front.
  late bool _mayAsk = _hasDevice && !widget.wasOpen && !widget.isInterrupted;

  /// Whether somebody has pressed for it. A refusal of what was asked by
  /// itself needs no words: the ways in stand there.
  bool _wasPressed = false;

  /// While the system asks for the owner of a phone.
  bool _isAsking = false;
  bool _isAskedByItself = false;

  /// The sign of the app is alone from before the question until it is
  /// answered. The system covers the app in the same way.
  bool _isAlone(UnlockState state) =>
      isTouchPlatform && (_isAsking && state.isBusy || _isAboutToAsk);

  bool get _isAboutToAsk => _mayAsk && !_withPassphrase && !_withKey;

  /// Whether the cover lies on the page. What somebody has pressed goes softly
  /// instead.
  bool _isCovered(UnlockState state) =>
      _isAlone(state) && (_isAboutToAsk || _isAskedByItself);

  bool get _hasDevice => widget.ways.contains(Slot.device);
  bool get _hasPassphrase => widget.ways.contains(Slot.passphrase);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      // The question of the system itself only makes the app inactive.
      onHide: () => setState(() => _mayAsk = _hasDevice),
      onResume: _askAtOnce,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _askAtOnce());
  }

  /// Whoever opens the app wants to come in: no press is needed. After a
  /// refusal nothing asks again by itself.
  void _askAtOnce() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final isInFront =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (!mounted || !_mayAsk || !isInFront) return;
    _mayAsk = false;
    if (_withPassphrase || _withKey) return;
    _isAskedByItself = true;
    unawaited(_askDevice());
  }

  Future<void> _askDevice() async {
    setState(() => _isAsking = true);
    await _unlock.withDevice();
    // It may have been asked again meanwhile.
    if (mounted && !ref.read(unlockProvider).isBusy) {
      setState(() => _isAsking = false);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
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
    final sheet = AppSheet(
      onBack: state.isBusy
          ? null
          : () => setState(
              () => _withKey ? _withKey = false : _withPassphrase = false,
            ),
      backCorner: (back) => BackCorner(onPressed: back),
      pages: [
        if (_hasDevice) _devicePage(texts, state),
        if (_hasPassphrase && (_withPassphrase || !_hasDevice))
          _passphrasePage(texts, state),
        if (_withKey || !_hasPassphrase && !_hasDevice) _keyPage(texts, state),
      ],
    );
    return LongAway(
      uptime: ref.read(environmentProvider).uptime,
      onLongAway: _onLongAway,
      child: Stack(
        fit: StackFit.expand,
        children: [
          sheet,
          // Below it the sign stands at the same place.
          if (_isCovered(state)) const AppCover(),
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

  /// Without a field: while the system asks, there is nothing to do here.
  AppSheetPage _devicePage(AppLocalizations texts, UnlockState state) {
    final biometry = ref.watch(biometryProvider).value ?? Biometry.other;
    // After a press on a phone they go together with all other words.
    final showsWays = !state.isBusy || _isAlone(state) && !_isCovered(state);
    return AppSheetPage(
      key: const ValueKey('device'),
      scene: AppPlaceScene.sign(isAlone: _isAlone(state)),
      title: texts.lockTitle(Brand.shortName),
      children: [
        if (!state.isBusy &&
            (_wasPressed || state.problem != UnlockProblem.deviceRefused))
          if (_problem(texts, state.problem) case final problem?)
            SheetNotice(problem),
        ..._interruption(texts, state),
        ..._eraseTrouble(texts, state),
      ],
      button: AppSheetButton(
        label: texts.lockOpenDevice(biometry.name),
        busy: state.isBusy,
        onPressed: () {
          _wasPressed = true;
          _isAskedByItself = false;
          unawaited(_askDevice());
        },
      ),
      below: [
        if (showsWays)
          if (_hasPassphrase)
            SheetWay(
              texts.lockUsePassphrase,
              onPressed: () => setState(() => _withPassphrase = true),
            )
          else if (widget.ways.contains(Slot.recovery))
            SheetWay(
              texts.lockUseRecovery,
              onPressed: () => setState(() => _withKey = true),
            ),
        // Not while the system asks: a row that comes and goes would only
        // distract.
        if (showsWays) const LastEndWay(),
      ],
    );
  }

  /// Until the next try says something else.
  List<Widget> _interruption(AppLocalizations texts, UnlockState state) => [
    if (widget.isInterrupted &&
        !state.isBusy &&
        state.problem == null &&
        state.wait == Duration.zero)
      SheetNotice(texts.lockInterrupted, warns: false),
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
      scene: closed,
      title: texts.lockTitle(Brand.shortName),
      text: texts.lockText,
      focus: _passphraseFocus,
      children: [
        // Above the field, which is what a small screen shows.
        ..._interruption(texts, state),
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
        if (widget.ways.contains(Slot.recovery))
          SheetWay(
            texts.lockUseKey,
            onPressed: state.isBusy
                ? null
                : () => setState(() => _withKey = true),
          ),
        const LastEndWay(),
      ],
    );
  }

  AppSheetPage _keyPage(AppLocalizations texts, UnlockState state) {
    void open() => unawaited(_unlock.withRecoveryKey(_recoveryKey.text));
    return AppSheetPage(
      key: const ValueKey('recovery key'),
      scene: closed,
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
        ..._interruption(texts, state),
        ..._eraseTrouble(texts, state),
      ],
      button: AppSheetButton(
        label: texts.lockOpen,
        busy: state.isBusy,
        onPressed: open,
      ),
      below: [
        if (_hasPassphrase)
          SheetWay(
            texts.lockUsePassphrase,
            onPressed: state.isBusy
                ? null
                : () => setState(() {
                    _withPassphrase = true;
                    _withKey = false;
                  }),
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
