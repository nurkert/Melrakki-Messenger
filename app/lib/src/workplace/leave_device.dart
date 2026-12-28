// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../lock/erase_dialog.dart';
import '../scheduled/before_ending.dart';
import '../scheduled/scheduled_providers.dart';
import '../shared/failure_text.dart';
import 'kept_chats.dart';

/// The usual way to leave a workplace device: signs out, so that the account
/// no longer lists it, and erases everything here. If signing out fails, the
/// dialog says why, and the next press goes on without it.
class LeaveDeviceDialog extends ConsumerStatefulWidget {
  const LeaveDeviceDialog({super.key});

  @override
  ConsumerState<LeaveDeviceDialog> createState() => _LeaveDeviceDialogState();
}

class _LeaveDeviceDialogState extends ConsumerState<LeaveDeviceDialog> {
  AccountFailure? _failure;
  bool _isBusy = false;
  bool _cancelsScheduled = false;

  Future<void> _leave() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    // Goes on when this dialog is gone, as it is after signing out.
    final erase = ref.read(eraseDeviceProvider);
    final account = ref.read(accountProvider);
    final known = _failure;
    if (known == null || known == AccountFailure.keysNotBackedUp) {
      final failure = await failureIn(
        () => account.signOut(
          loseKeys: known != null,
          cancelsScheduled: _cancelsScheduled,
        ),
      );
      // Without the page nobody knows what is left to decide.
      if (failure != null) {
        if (!mounted) return;
        return setState(() {
          _isBusy = false;
          // Then nothing goes on without it.
          _isNotCancelled = _isWaiting(failure);
          if (!_isNotCancelled) _failure = failure;
        });
      }
    }
    await erase();
  }

  /// The server has not confirmed that everything is cancelled.
  bool _isNotCancelled = false;

  bool _isWaiting(AccountFailure failure) =>
      _cancelsScheduled &&
      failure == AccountFailure.unreachable &&
      scheduledFromHere(ref.read(scheduledProvider)).atServer > 0;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // Once that has failed, the dialog no longer promises it.
    final signsOut =
        _failure == null || _failure == AccountFailure.keysNotBackedUp;
    final (:atServer, :notThere, cancelling: _, changing: _) =
        scheduledFromHere(ref.watch(scheduledProvider));
    return EraseDialog(
      text: signsOut
          ? '${texts.leaveDeviceSignOut} ${texts.leaveDeviceText}'
          : texts.leaveDeviceText,
      label: signsOut ? texts.leaveDevice : texts.lockErase,
      warning: switch (_failure) {
        null => null,
        AccountFailure.keysNotBackedUp =>
          ref.read(identityStatusProvider).holdsKey
              ? texts.signOutHeldText
              : texts.signOutKeysText,
        final failure => '${texts.failure(failure)} ${texts.leaveDeviceListed}',
      },
      choice: signsOut && atServer + notThere > 0
          ? ScheduledBeforeEnding(
              cancels: _cancelsScheduled,
              hasFailed: _isNotCancelled,
              onChanged: _isBusy
                  ? null
                  : (cancels) => setState(() => _cancelsScheduled = cancels),
            )
          : null,
      isBusy: _isBusy,
      onErase: () => unawaited(_leave()),
    );
  }
}
