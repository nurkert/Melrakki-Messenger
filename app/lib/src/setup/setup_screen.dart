// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../lock/biometry.dart';
import '../protection/protection_texts.dart';
import '../shared/action_button.dart';
import '../shared/sheet_parts.dart';
import '../start/app_controller.dart';
import '../start/environment.dart';
import '../start/last_end.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import 'setup_controller.dart';

/// From the first start to a vault, one question at a time.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  // Here and not in the steps, so that going back loses nothing.
  final _first = TextEditingController();
  final _second = TextEditingController();
  final _typedKey = TextEditingController();
  final _firstFocus = FocusNode();
  final _secondFocus = FocusNode();
  final _keyFocus = FocusNode();

  /// The passphrase can be read on the screen.
  bool _isRevealed = false;

  @override
  void initState() {
    super.initState();
    for (final field in [_first, _second]) {
      field.addListener(_onTyped);
    }
    _first.addListener(_onFirst);
  }

  @override
  void dispose() {
    for (final field in [_first, _second]) {
      field.removeListener(_onTyped);
    }
    _first.removeListener(_onFirst);
    for (final field in [_first, _second, _typedKey]) {
      field
        ..clear()
        ..dispose();
    }
    for (final focus in [_firstFocus, _secondFocus, _keyFocus]) {
      focus.dispose();
    }
    super.dispose();
  }

  SetupController get _setup => ref.read(setupProvider.notifier);

  var _isTyped = (false, false);

  /// The fox looks away from the first letter on.
  void _onTyped() {
    final isTyped = (_first.text.isNotEmpty, _second.text.isNotEmpty);
    if (isTyped != _isTyped) setState(() => _isTyped = isTyped);
  }

  void _choose() {
    _setup.choosePassphrase(_first.text);
    // What came in one piece has no slip that typing it again could find, and
    // nobody can type what a password manager has made.
    if (_isWhole) {
      _second.text = _first.text;
    } else if (_second.text != _first.text) {
      _second.clear();
    }
  }

  /// Whether the passphrase came in one piece, from a password manager or the
  /// clipboard, and was not changed since.
  bool _isWhole = false;
  var _before = '';

  void _onFirst() {
    final now = _first.text;
    if (now == _before) return;
    _isWhole =
        now.length - _before.length >= SetupController.shortestPassphrase;
    _before = now;
  }

  /// The passphrase and the key are only in the memory of the phone. After this
  /// time they do not wait for somebody else any more.
  void _onLongAway() {
    if (!ref.read(appControllerProvider.notifier).closesWhenLeft) return;
    final state = ref.read(setupProvider);
    if (state.isBusy || state.step == SetupStep.welcome) return;
    // Behind an open vault `LeftPlace` forgets it.
    if (state.way == SetupWay.later) return;
    for (final field in [_first, _second, _typedKey]) {
      field.clear();
    }
    ref.invalidate(setupProvider);
    setState(() => _wasLongAway = true);
  }

  bool _wasLongAway = false;

  /// A password manager may keep the passphrase now, but not on a device that
  /// somebody else manages.
  void _onStep(SetupStep? before, SetupStep now) {
    setState(() => _isRevealed = false);
    if (before == SetupStep.repeat && now == SetupStep.showKey) {
      TextInput.finishAutofillContext(
        shouldSave: !ref.read(setupProvider).isWorkplace,
      );
    }
  }

  /// Null keeps password managers out.
  static List<String>? _hints(SetupState state) =>
      state.isWorkplace ? null : const [AutofillHints.newPassword];

  static Widget _secret(SetupState state, Widget field) => state.isWorkplace
      ? field
      : AppSecretGroup(account: deviceName(), child: field);

  @override
  Widget build(BuildContext context) {
    // Every page begins with what is typed hidden.
    ref.listen(setupProvider.select((s) => s.step), _onStep);
    final state = ref.watch(setupProvider);
    final texts = AppLocalizations.of(context);
    return LongAway(
      uptime: ref.read(environmentProvider).uptime,
      onLongAway: _onLongAway,
      child: AppSheet(
        onBack: state.isBusy ? null : _setup.back,
        onLeave: state.way == SetupWay.later && !state.isBusy
            ? ref.read(appControllerProvider.notifier).leaveProtection
            : null,
        backCorner: (back) => BackCorner(onPressed: back),
        pages: [for (final step in state.path) _page(step, texts, state)],
      ),
    );
  }

  AppSheetPage _page(SetupStep step, AppLocalizations texts, SetupState state) {
    final scene = startScene(
      SetupState.doneBefore(state.plan, step),
      look: step == SetupStep.welcome ? AppFoxLook.ahead : AppFoxLook.sheet,
      isShy:
          !_isRevealed &&
          switch (step) {
            SetupStep.passphrase => _first.text.isNotEmpty,
            SetupStep.repeat => _second.text.isNotEmpty,
            _ => false,
          },
    );
    final key = ValueKey(step);
    final said = step.part?.say(texts);
    return switch (step) {
      SetupStep.welcome => AppSheetPage(
        key: key,
        scene: scene,
        title: texts.welcomeTitle(Brand.shortName),
        text: texts.welcomeText,
        children: [
          if (_wasLongAway) SheetNotice(texts.setupLongAway, warns: false),
        ],
        button: AppSheetButton(
          label: texts.welcomeBegin,
          onPressed: _setup.begin,
        ),
        below: [
          SheetWay(texts.workplaceBegin, onPressed: _setup.beginWorkplace),
          const LastEndWay(),
        ],
      ),
      SetupStep.choice => AppSheetPage(
        key: key,
        scene: scene,
        title: texts.choiceTitle,
        text: texts.choiceText(Brand.shortName),
        children: [
          if (state.problem == SetupProblem.keyStore)
            SheetNotice(texts.withoutKeyStore),
        ],
        button: AppSheetButton(
          label: texts.protectNow,
          onPressed: state.isBusy ? null : _setup.protectNow,
        ),
        below: [
          SheetWay(
            texts.protectNotNow,
            onPressed: state.isBusy
                ? null
                : () => unawaited(_setup.protectNotNow()),
          ),
        ],
      ),
      SetupStep.without => AppSheetPage(
        key: key,
        scene: scene,
        title: texts.withoutTitle,
        text: withoutProtectionText(texts, state.place!),
        isReadFirst: true,
        children: [
          if (state.problem == SetupProblem.creation)
            SheetNotice(texts.setupCreateFailed),
          SheetNote(texts.withoutAnyTime),
        ],
        button: AppSheetButton(
          label: texts.withoutGo,
          busy: state.isBusy,
          onPressed: () => unawaited(_setup.goWithout()),
        ),
        below: [
          SheetWay(
            texts.protectNow,
            onPressed: state.isBusy ? null : _setup.protectNow,
          ),
        ],
      ),
      SetupStep.protect => AppSheetPage(
        key: key,
        scene: scene,
        title: texts.protectTitle,
        text: texts.protectText(Brand.shortName),
        children: [SheetNote(texts.protectStay)],
        button: AppSheetButton(
          label: texts.protectNow,
          onPressed: _setup.goOnToPassphrase,
        ),
        below: [
          SheetWay(
            texts.protectNotNow,
            onPressed: ref.read(appControllerProvider.notifier).leaveProtection,
          ),
        ],
      ),
      SetupStep.workplace => AppSheetPage(
        key: key,
        scene: scene,
        title: texts.workplaceTitle,
        text: texts.workplaceText(Brand.shortName),
        isReadFirst: true,
        children: _workplace(texts, state),
        button: AppSheetButton(label: texts.next, onPressed: _setup.daysChosen),
      ),
      SetupStep.passphrase => AppSheetPage(
        key: key,
        scene: scene,
        step: said,
        focus: _firstFocus,
        title: texts.setupPassTitle,
        text: texts.setupPassText(Brand.shortName),
        children: [
          _secret(
            state,
            AppTextField(
              autofillHints: _hints(state),
              label: texts.passphrase,
              isLabelInside: true,
              controller: _first,
              focusNode: _firstFocus,
              hint: texts.setupPassAdvice,
              error: state.problem == SetupProblem.passphraseTooShort
                  ? texts.setupPassShort(SetupController.shortestPassphrase)
                  : null,
              revealLabel: texts.reveal,
              concealLabel: texts.conceal,
              onReveal: _onReveal,
              onSubmitted: (_) {
                if (_first.text.isNotEmpty) _choose();
              },
            ),
          ),
        ],
        button: AppSheetButton(label: texts.next, onPressed: _choose),
      ),
      SetupStep.repeat => AppSheetPage(
        key: key,
        scene: scene,
        step: said,
        focus: _secondFocus,
        title: texts.setupRepeatTitle,
        text: texts.setupRepeatText,
        children: [
          _secret(
            state,
            AppTextField(
              autofillHints: _hints(state),
              label: texts.setupPassRepeat,
              isLabelInside: true,
              controller: _second,
              focusNode: _secondFocus,
              error: state.problem == SetupProblem.passphrasesDiffer
                  ? texts.setupPassDiffer
                  : null,
              revealLabel: texts.reveal,
              concealLabel: texts.conceal,
              onReveal: _onReveal,
              // Enter that is still held from the page before says nothing yet,
              // also where the field was filled already.
              onSubmitted: (_) {
                if (_second.text.isNotEmpty && !_isWhole) {
                  _setup.repeatPassphrase(_second.text);
                }
              },
            ),
          ),
          if (_setup.offersDevice) ...[
            const SizedBox(height: 14),
            AppSwitchRow(
              label: texts.setupDevice(
                (ref.watch(biometryProvider).value ?? Biometry.other).name,
              ),
              hint: texts.setupDeviceHint,
              value: state.withDevice,
              onChanged: _setup.useDevice,
            ),
          ],
        ],
        button: AppSheetButton(
          label: texts.next,
          onPressed: () => _setup.repeatPassphrase(_second.text),
        ),
      ),
      SetupStep.showKey => AppSheetPage(
        key: key,
        scene: scene,
        step: said,
        title: texts.setupKeyTitle,
        text: texts.setupKeyText(Brand.shortName),
        isReadFirst: true,
        children: [
          KeyToKeep(
            text: state.recoveryKey!.text,
            label: texts.recoveryKey,
            isAsked: state.step != SetupStep.showKey,
          ),
          const SizedBox(height: 12),
          SheetNote(texts.setupKeyKeep),
        ],
        button: AppSheetButton(
          label: texts.setupKeyWritten,
          onPressed: _onKept,
        ),
      ),
      SetupStep.confirmKey => _confirm(key, scene, said, texts, state),
    };
  }

  /// Others are asked for after every look at the key.
  void _onKept() {
    _typedKey.clear();
    _setup.keyKept();
  }

  void _onReveal(bool isRevealed) => setState(() => _isRevealed = isRevealed);

  List<Widget> _workplace(AppLocalizations texts, SetupState state) => [
    // Read aloud as the name of the choices.
    ExcludeSemantics(
      child: Text(
        texts.workplaceDays,
        style: AppTheme.of(context)
            .text(AppTextSizes.body, weight: FontWeight.w600),
      ),
    ),
    const SizedBox(height: 4),
    SheetNote(texts.workplaceFixed),
    const SizedBox(height: 8),
    AppChoices<KeptDays>(
      label: texts.workplaceDays,
      value: state.days,
      onChanged: _setup.keepFor,
      choices: [
        for (final kept in KeptDays.values)
          (value: kept, title: texts.workplaceKept(kept.days), text: null),
      ],
    ),
    const SizedBox(height: 14),
    SheetNote(texts.workplaceSweep(Brand.shortName)),
    const SizedBox(height: 10),
    SheetNote(texts.workplaceLimit(Brand.shortName)),
    const SizedBox(height: 10),
    SheetNote(texts.workplaceElsewhere),
  ];

  AppSheetPage _confirm(
    LocalKey key,
    AppPlaceScene scene,
    String? said,
    AppLocalizations texts,
    SetupState state,
  ) {
    final check = state.check!;
    void confirm() => unawaited(_setup.confirm(_typedKey.text));
    return AppSheetPage(
      key: key,
      scene: scene,
      step: said,
      focus: _keyFocus,
      title: texts.setupConfirmTitle,
      text: askForGroups(texts, check),
      children: [
        ListenableBuilder(
          listenable: _typedKey,
          builder: (context, _) {
            return WrittenKeyField(
              controller: _typedKey,
              focusNode: _keyFocus,
              account: state.isWorkplace ? null : keyAccount(texts),
              label: texts.recoveryKey,
              check: check,
              enabled: !state.isBusy,
              hint: texts.keyHint,
              error: switch (state.problem) {
                SetupProblem.keyDiffers => saidOfKey(
                  texts,
                  check,
                  _typedKey.text,
                ),
                SetupProblem.deviceUnlock => texts.setupDeviceFailed,
                SetupProblem.creation =>
                  state.way == SetupWay.later
                      ? texts.lockUnexpected
                      : texts.setupCreateFailed,
                _ => null,
              },
              onSubmitted: confirm,
            );
          },
        ),
      ],
      button: AppSheetButton(
        label: state.way == SetupWay.later
            ? texts.protectDo
            : texts.setupCreate,
        busy: state.isBusy,
        onPressed: confirm,
      ),
    );
  }
}
