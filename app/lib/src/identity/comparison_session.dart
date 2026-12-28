// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'identity_texts.dart';
import 'owner_question.dart';

/// One comparison that somebody is led through, in a dialog or on the sheet of
/// the first start. Disposing of it ends the comparison. Leaving the question
/// whose device it is without an answer gives nothing.
class ComparisonSession extends ChangeNotifier {
  ComparisonSession(this.comparison) {
    _states = comparison.states.listen((_) {
      isBusy = false;
      notifyListeners();
    });
  }

  final IdentityComparison comparison;
  late final StreamSubscription<void> _states;
  bool _isOver = false;
  bool isBusy = false;
  AccountFailure? failure;

  /// What the user has chosen, but not said yet.
  bool? isMine;

  ComparisonState get state => comparison.state;

  bool get asksOwner =>
      state == ComparisonState.confirmed && comparison.asksOwner;

  @override
  void dispose() {
    _isOver = true;
    unawaited(_states.cancel());
    // Does nothing if it is over.
    unawaited(failureIn(comparison.cancel));
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    isBusy = true;
    failure = null;
    notifyListeners();
    final result = await failureIn(action);
    if (_isOver) return;
    failure = result;
    isBusy = isBusy && result == null;
    notifyListeners();
  }

  void accept() => unawaited(_run(comparison.accept));

  void answer({required bool isSame}) =>
      unawaited(_run(() => comparison.answer(isSame: isSame)));

  void choose({required bool isMine}) {
    this.isMine = isMine;
    notifyListeners();
  }

  /// Says whose device it is. True if that is done and nobody has left.
  Future<bool> setOwner({required bool isMine}) async {
    await _run(() => comparison.setOwner(isMine: isMine));
    return !_isOver && failure == null;
  }

  // The words for it.

  String text(AppLocalizations texts, {required bool lacksSecrets}) {
    final user = texts.personAddress(Person(comparison.userId, ''));
    final isOwn = comparison.isOwnDevice;
    return switch (state) {
      ComparisonState.asked =>
        isOwn ? texts.compareAskedDevice : texts.compareAskedPerson(user),
      ComparisonState.waiting => texts.compareWaiting,
      ComparisonState.comparing =>
        comparison.pictures.isNotEmpty
            ? texts.comparePictures
            : texts.compareNumbers,
      ComparisonState.checking => texts.compareChecking,
      ComparisonState.confirmed =>
        !isOwn
            ? texts.compareDonePerson(user)
            : asksOwner
            ? texts.ownerCompared
            : lacksSecrets
            ? texts.compareDoneWaiting
            : texts.compareDoneDevice,
      ComparisonState.cancelled => texts.compareCancelled,
      ComparisonState.mismatch => texts.compareMismatch,
    };
  }

  /// What is compared.
  Widget shown(AppLocalizations texts) => comparison.pictures.isNotEmpty
      ? AppComparedPictures(texts.pictures(comparison.pictures))
      : AppKeySheet(
          text: comparison.numbers.join('-'),
          label: texts.compareTitle,
        );

  /// Whose the other device is.
  List<Widget> ownerQuestion(AppLocalizations texts) => [
    AppFact(
      label: texts.ownerDevice,
      value: texts.device(comparison.deviceName, comparison.deviceId),
    ),
    const SizedBox(height: 14),
    OwnerQuestion(
      isMine: isMine,
      onChanged: isBusy ? null : (isMine) => choose(isMine: isMine),
    ),
  ];
}
