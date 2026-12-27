// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../start/app_controller.dart';
import '../start/start_parts.dart';

/// The questions in their order. Which of them are asked, [SetupState.plan]
/// says.
enum SetupStep {
  welcome(null),

  /// Only for a device that somebody else manages.
  workplace(null),
  passphrase(StartPart.passphrase),
  repeat(StartPart.passphrase),
  showKey(StartPart.key),
  confirmKey(StartPart.key);

  const SetupStep(this.part);

  /// What is done once every question of the same part was answered.
  final StartPart? part;
}

enum SetupProblem {
  passphraseTooShort,
  passphrasesDiffer,
  keyDiffers,

  /// The system stored or released no key. There is no vault yet.
  deviceUnlock,
  creation,
}

@immutable
final class SetupState {
  const SetupState({
    this.step = SetupStep.welcome,
    this.isWorkplace = false,
    this.days = KeptDays.seven,
    this.recoveryKey,
    this.withDevice = false,
    this.isBusy = false,
    this.problem,
  });

  final SetupStep step;

  final bool isWorkplace;

  /// Counts only for a workplace device.
  final KeptDays days;

  /// Every question that is asked here. Any of them can be left out: the way
  /// there and back, and what counts as done, follow from this list.
  List<SetupStep> get plan => [
    for (final other in SetupStep.values)
      if (isWorkplace || other != SetupStep.workplace) other,
  ];

  /// The questions up to [step], the first one first.
  List<SetupStep> get path => plan.take(plan.indexOf(step) + 1).toList();

  /// What is done before [step], as soon as it is asked.
  static Set<StartPart> doneBefore(List<SetupStep> plan, SetupStep step) => {
    for (final other in plan.take(plan.indexOf(step)))
      if (other.part case final part? when part != step.part) part,
  };

  /// Exists only here until the vault is created.
  final NewRecoveryKey? recoveryKey;
  final bool withDevice;
  final bool isBusy;
  final SetupProblem? problem;

  SetupState _with({
    SetupStep? step,
    KeptDays? days,
    bool isBusy = false,
    bool? withDevice,
    SetupProblem? problem,
  }) => SetupState(
    step: step ?? this.step,
    isWorkplace: isWorkplace,
    days: days ?? this.days,
    recoveryKey: recoveryKey,
    withDevice: withDevice ?? this.withDevice,
    isBusy: isBusy,
    problem: problem,
  );
}

final setupProvider = NotifierProvider.autoDispose<SetupController, SetupState>(
  SetupController.new,
);

/// Leads to a vault. Everything stays in memory until the last step, so
/// closing the app before leaves nothing behind.
final class SetupController extends Notifier<SetupState> {
  /// Shorter ones are guessed too soon where the slot is only a file. Longer is
  /// up to the person; the screen says what helps.
  static const shortestPassphrase = 8;

  String _passphrase = '';

  AppController get _app => ref.read(appControllerProvider.notifier);

  bool get offersDevice => _app.offersDeviceUnlock;

  @override
  SetupState build() {
    ref.onDispose(() => _passphrase = '');
    return const SetupState();
  }

  void begin() => _begin(isWorkplace: false);

  void beginWorkplace() => _begin(isWorkplace: true);

  void _begin({required bool isWorkplace}) {
    if (state.step != SetupStep.welcome) return;
    state = SetupState(
      isWorkplace: isWorkplace,
      days: state.days,
      withDevice: offersDevice,
    );
    _goOn(SetupStep.welcome);
  }

  /// From [answered] to the next question of the plan. A second press can come
  /// before the next question is drawn, and must not answer that one too.
  void _goOn(SetupStep answered) {
    if (state.step != answered) return;
    final plan = state.plan;
    state = state._with(step: plan[plan.indexOf(answered) + 1]);
  }

  void keepFor(KeptDays days) => state = state._with(days: days);

  void daysChosen() => _goOn(SetupStep.workplace);

  void useDevice(bool value) => state = state._with(withDevice: value);

  void choosePassphrase(String passphrase) {
    if (state.step != SetupStep.passphrase) return;
    if (passphrase.runes.length < shortestPassphrase) {
      state = state._with(problem: SetupProblem.passphraseTooShort);
      return;
    }
    _passphrase = passphrase;
    _goOn(SetupStep.passphrase);
  }

  void repeatPassphrase(String passphrase) {
    if (state.step != SetupStep.repeat) return;
    if (passphrase != _passphrase) {
      state = state._with(problem: SetupProblem.passphrasesDiffer);
      return;
    }
    state = SetupState(
      step: state.step,
      isWorkplace: state.isWorkplace,
      days: state.days,
      withDevice: state.withDevice,
      // The same one after going back: it may be on paper already.
      recoveryKey: state.recoveryKey ?? _app.vault.newRecoveryKey(),
    );
    _goOn(SetupStep.repeat);
  }

  void keyWritten() => _goOn(SetupStep.showKey);

  void back() {
    final path = state.path;
    if (path.length < 2) return;
    state = state._with(step: path[path.length - 2]);
  }

  /// Creates the vault if [typed] is the recovery key.
  Future<void> confirm(String typed) async {
    if (state.isBusy || state.step != SetupStep.confirmKey) return;
    final confirmed = state.recoveryKey!.confirm(typed);
    if (confirmed == null) {
      state = state._with(problem: SetupProblem.keyDiffers);
      return;
    }
    final withDevice = state.withDevice && offersDevice;
    state = state._with(isBusy: true);
    try {
      await _app.create(
        recoveryKey: confirmed,
        passphrase: _passphrase,
        deviceSlot: withDevice,
        profile: state.isWorkplace
            ? WorkplaceProfile(state.days)
            : const PersonalProfile(),
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = withDevice
          // The passphrase is enough. The person can try again with the switch.
          ? state._with(withDevice: false, problem: SetupProblem.deviceUnlock)
          : state._with(problem: SetupProblem.creation);
    }
  }
}
