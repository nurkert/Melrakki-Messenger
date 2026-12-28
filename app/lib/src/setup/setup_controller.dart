// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/device_help.dart';
import '../shared/key_check.dart';
import '../start/app_controller.dart';
import '../start/start_parts.dart';

/// What somebody is on the way to. Each way has its own questions.
enum SetupWay {
  /// A vault with a passphrase, from the first start on.
  protected,

  /// A vault that opens by itself.
  without,

  /// A device that somebody else manages. It always needs a passphrase.
  workplace,

  /// The vault is there and gets its protection now.
  later,
}

/// The questions in their order. Which of them are asked, [SetupState.plan]
/// says.
enum SetupStep {
  welcome(null),

  /// Whether this device is protected now or later.
  choice(null),

  /// What it means to do it later.
  without(null),

  /// The first page where the vault is there already.
  protect(null),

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

  /// The groups that were asked for are not those of the key.
  keyDiffers,

  /// The key store of the system does not answer, or can do less than was said.
  keyStore,

  /// The system stored or released no key. There is no vault yet.
  deviceUnlock,
  creation,
}

@immutable
final class SetupState {
  const SetupState({
    this.step = SetupStep.welcome,
    this.way = SetupWay.protected,
    this.days = KeptDays.seven,
    this.place,
    this.recoveryKey,
    this.check,
    this.withDevice = false,
    this.isBusy = false,
    this.problem,
  });

  final SetupStep step;

  final SetupWay way;

  bool get isWorkplace => way == SetupWay.workplace;

  /// Counts only for a workplace device.
  final KeptDays days;

  /// Every question that is asked here. Any of them can be left out: the way
  /// there and back, and what counts as done, follow from this list.
  List<SetupStep> get plan => [
    ...switch (way) {
      SetupWay.protected => const [SetupStep.welcome, SetupStep.choice],
      SetupWay.without => const [
        SetupStep.welcome,
        SetupStep.choice,
        SetupStep.without,
      ],
      SetupWay.workplace => const [SetupStep.welcome, SetupStep.workplace],
      SetupWay.later => const [SetupStep.protect],
    },
    if (way != SetupWay.without) ...const [
      SetupStep.passphrase,
      SetupStep.repeat,
      SetupStep.showKey,
      SetupStep.confirmKey,
    ],
  ];

  /// The questions up to [step], the first one first.
  List<SetupStep> get path => plan.take(plan.indexOf(step) + 1).toList();

  /// What is done before [step], as soon as it is asked.
  static Set<StartPart> doneBefore(List<SetupStep> plan, SetupStep step) => {
    for (final other in plan.take(plan.indexOf(step)))
      if (other.part case final part? when part != step.part) part,
  };

  /// Where the key of a vault without protection would lie. Null until it was
  /// asked for.
  final KeyPlace? place;

  /// Exists only here until the vault is created.
  final NewRecoveryKey? recoveryKey;

  /// Which groups of it are asked for, since the last look at it.
  final KeyCheck? check;
  final bool withDevice;
  final bool isBusy;
  final SetupProblem? problem;

  SetupState _with({
    SetupStep? step,
    SetupWay? way,
    KeptDays? days,
    KeyPlace? place,
    NewRecoveryKey? recoveryKey,
    KeyCheck? check,
    bool isBusy = false,
    bool? withDevice,
    SetupProblem? problem,
  }) => SetupState(
    step: step ?? this.step,
    way: way ?? this.way,
    days: days ?? this.days,
    place: place ?? this.place,
    recoveryKey: recoveryKey ?? this.recoveryKey,
    check: check ?? this.check,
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

  void begin() => _begin(SetupWay.protected);

  void beginWorkplace() => _begin(SetupWay.workplace);

  void _begin(SetupWay way) {
    if (state.step != SetupStep.welcome) return;
    state = SetupState(way: way, days: state.days, withDevice: offersDevice);
    _goOn(SetupStep.welcome);
  }

  /// The vault is open already, and the first page is another one.
  void beginLater() => state = SetupState(
    step: SetupStep.protect,
    way: SetupWay.later,
    withDevice: offersDevice,
  );

  void goOnToPassphrase() => _goOn(SetupStep.protect);

  void protectNow() {
    if (state.isBusy) return;
    if (state.step == SetupStep.without) {
      // Whoever changes their mind on that page has read enough.
      state = state._with(way: SetupWay.protected, step: SetupStep.passphrase);
      return;
    }
    if (state.step != SetupStep.choice) return;
    state = state._with(way: SetupWay.protected);
    _goOn(SetupStep.choice);
  }

  /// To the page that says what it means. That depends on the system, which on
  /// Linux may ask for the password of the keyring here.
  Future<void> protectNotNow() async {
    if (state.step != SetupStep.choice || state.isBusy) return;
    state = state._with(isBusy: true);
    KeyPlace? place;
    try {
      place = await _app.newKeyPlace();
    } catch (_) {
      // It has held something and does not answer.
    }
    if (!ref.mounted || state.step != SetupStep.choice) return;
    state = place == null
        ? state._with(problem: SetupProblem.keyStore)
        : state._with(
            way: SetupWay.without,
            step: SetupStep.without,
            place: place,
          );
  }

  /// Creates a vault that opens by itself.
  Future<void> goWithout() async {
    if (state.isBusy || state.step != SetupStep.without) return;
    state = state._with(isBusy: true);
    try {
      await _app.createWithoutProtection(state.place!);
    } on KeyStoreUnavailable {
      if (!ref.mounted) return;
      // What the page says is not true any more, so it is asked again.
      state = state._with(
        way: SetupWay.protected,
        step: SetupStep.choice,
        problem: SetupProblem.keyStore,
      );
    } catch (_) {
      if (ref.mounted) state = state._with(problem: SetupProblem.creation);
    }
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
    state = state._with(
      // The same one after going back: it may be on paper already.
      recoveryKey: state.recoveryKey ?? _app.vault.newRecoveryKey(),
    );
    _goOn(SetupStep.repeat);
  }

  /// Chooses the groups in place of [Random.secure].
  @visibleForTesting
  Random? chance;

  void keyKept() {
    if (state.step != SetupStep.showKey) return;
    // From here on it has to come from where it was kept.
    unawaited(DeviceHelp.forgetSecret());
    state = state._with(
      check:
          state.check?.again(random: chance) ??
          KeyCheck(
            state.recoveryKey!.text.split('-'),
            read: NewRecoveryKey.read,
            random: chance,
          ),
    );
    _goOn(SetupStep.showKey);
  }

  void back() {
    final path = state.path;
    if (path.length < 2 || state.isBusy) return;
    state = state._with(
      step: path[path.length - 2],
      way: state.way == SetupWay.without ? SetupWay.protected : null,
    );
  }

  /// Creates the vault, or protects the one that is there, if [typed] shows that
  /// somebody has kept the recovery key.
  Future<void> confirm(String typed) async {
    if (state.isBusy || state.step != SetupStep.confirmKey) return;
    final check = state.check!;
    final confirmed = check.passes(typed)
        ? state.recoveryKey!.confirmGroups(check.byPlace(typed))
        : null;
    if (confirmed == null) {
      state = state._with(problem: SetupProblem.keyDiffers);
      return;
    }
    final withDevice = state.withDevice && offersDevice;
    state = state._with(isBusy: true);
    try {
      if (state.way == SetupWay.later) {
        return await _app.addProtection(
          recoveryKey: confirmed,
          passphrase: _passphrase,
          deviceSlot: withDevice,
        );
      }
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
      state = withDevice && state.way != SetupWay.later
          // The passphrase is enough. The person can try again with the switch.
          ? state._with(withDevice: false, problem: SetupProblem.deviceUnlock)
          : state._with(problem: SetupProblem.creation);
    }
  }
}
