// SPDX-License-Identifier: AGPL-3.0-or-later
import 'connector.dart';

/// The accounts that a bridge has listed.
final class AccountList {
  const AccountList(this.logins, {required this.isComplete});

  final List<BridgeLogin> logins;

  /// Whether every account in the list was understood.
  final bool isComplete;

  BridgeLogin? operator [](LoginId id) {
    for (final login in logins) {
      if (login.id == id) return login;
    }
    return null;
  }
}

/// Tells from the list before a sign-in and the one after it whether it has
/// worked. Nothing that a bridge says counts instead.
final class AccountProof {
  const AccountProof(this.before, {this.renew});

  final AccountList before;
  final LoginId? renew;

  /// The account that is connected in [now] and was not before. [isClaimed]
  /// says that the bridge has called the sign-in successful. If it has named
  /// the account, only this [one] counts.
  BridgeLogin? newIn(AccountList now, {required bool isClaimed, LoginId? one}) {
    BridgeLogin? again;
    for (final login in now.logins) {
      if (login.state != LoginState.connected) continue;
      if (one != null && login.id != one) continue;
      final old = before[login.id];
      if (old == null) return login;
      final wasOut = switch (old.state) {
        LoginState.signInAgain || LoginState.signedOut => true,
        // These come back by themselves, so only together with a word of the
        // bridge.
        LoginState.interrupted || LoginState.unknown => isClaimed,
        LoginState.connected ||
        LoginState.connecting ||
        LoginState.importing => false,
      };
      if (wasOut && (again == null || login.id == renew)) again = login;
    }
    return again;
  }

  /// Whether [now] shows a new account that still has to connect.
  bool isComingIn(AccountList now, {LoginId? one}) => now.logins.any((login) {
    if (one != null && login.id != one) return false;
    final isOnItsWay =
        login.state == LoginState.connecting ||
        login.state == LoginState.importing;
    final old = before[login.id]?.state;
    return isOnItsWay &&
        (old == null ||
            old == LoginState.signInAgain ||
            old == LoginState.signedOut);
  });
}
