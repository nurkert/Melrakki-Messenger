// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/left_place.dart';

final identityStatusProvider =
    NotifierProvider<_IdentityStatus, IdentityStatus>(_IdentityStatus.new);

final class _IdentityStatus extends Notifier<IdentityStatus> {
  @override
  IdentityStatus build() {
    ref.watch(userIdProvider);
    final identity = ref.watch(accountProvider).ownIdentity;
    final updates = identity.statuses.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return identity.status;
  }
}

/// Closes what is open above the chats and begins with a new recovery key.
void openKeyRenewal(BuildContext context, WidgetRef ref) {
  final page = ref.read(identityPageProvider.notifier);
  Navigator.of(context).popUntil((route) => route.isFirst);
  page.open(forNewKey: true);
}

/// Whether the page about the user's identity stands before the chats. It
/// comes by itself while this device is not confirmed, until somebody says
/// "later", and goes only when they are done with it.
final identityPageProvider = NotifierProvider<IdentityPage, bool>(
  IdentityPage.new,
);

final class IdentityPage extends Notifier<bool> {
  /// For which state somebody said "later".
  static const _name = 'identity_later';

  @override
  bool build() {
    ref
      ..watch(userIdProvider)
      ..listen(identityStatusProvider, (_, next) {
        if (_isDue(next) || !state && _wasLeft(next)) state = true;
      });
    final status = ref.read(identityStatusProvider);
    return _isDue(status) || _wasLeft(status);
  }

  /// Whether somebody left the app on that page to fetch a key or to keep one.
  /// The one to keep can be shown only once the account knows it again.
  bool _wasLeft(IdentityStatus status) =>
      switch (ref.read(leftPlaceProvider).identityStep) {
        null => false,
        'keep' || 'keepType' => status.holdsKey,
        _ => true,
      };

  bool _isDue(IdentityStatus status) =>
      // Somebody has a paper that will not help them.
      status.shownKey == ShownKey.worthless ||
      (status.isNewAccount
          // The app does it itself, whatever the state is by now, until
          // somebody puts it off.
          ? ref.read(localStoreProvider)[_name] == null
          : _isOpen(status));

  bool _isOpen(IdentityStatus status) => switch (status.state) {
    IdentityState.missing ||
    IdentityState.incomplete ||
    IdentityState.unconfirmed =>
      ref.read(localStoreProvider)[_name] != status.state.name,
    // These have a notice above the chats, which nobody loses sight of.
    IdentityState.unknown ||
    IdentityState.changed ||
    IdentityState.confirmed => false,
  };

  /// Whether it was opened to make a new recovery key. True only once.
  bool takeRenewal() {
    final wanted = _wantsNewKey;
    _wantsNewKey = false;
    return wanted;
  }

  var _wantsNewKey = false;

  void open({bool forNewKey = false}) {
    _wantsNewKey = forNewKey;
    state = true;
  }

  void close() {
    final now = ref.read(identityStatusProvider).state;
    ref.read(localStoreProvider)[_name] = now.name;
    ref.read(leftPlaceProvider).identityStep = null;
    // What the page said about the last key was read.
    unawaited(failureIn(ref.read(accountProvider).ownIdentity.forgetShownKey));
    state = false;
  }
}
